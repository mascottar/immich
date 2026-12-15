import 'dart:convert';
import 'dart:io';

import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/multi_account/account_profile.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Persists the list of Immich accounts and tracks which isolated SQLite
/// database is currently active across foreground and background isolates.
class AccountRegistry {
  static const _fileName = 'immich_accounts_registry.json';
  static final _log = Logger('AccountRegistry');
  static const _uuid = Uuid();

  String activeAccountId;
  final List<AccountProfile> accounts;

  AccountRegistry({required this.activeAccountId, required this.accounts});

  static Future<File> _registryFile() async {
    final docsDir = await getApplicationDocumentsDirectory();
    return File(p.join(docsDir.path, _fileName));
  }

  static Future<AccountRegistry> load() async {
    try {
      final file = await _registryFile();
      if (file.existsSync()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final activeId = (decoded['activeAccountId'] as String?) ?? 'default';
        final rawList = (decoded['accounts'] as List<dynamic>?) ?? const [];
        final parsed = rawList
            .whereType<Map<String, dynamic>>()
            .map(AccountProfile.fromJson)
            .toList();

        if (parsed.isNotEmpty) {
          final resolvedActive = parsed.any((a) => a.id == activeId) ? activeId : parsed.first.id;
          return AccountRegistry(activeAccountId: resolvedActive, accounts: parsed);
        }
      }
    } catch (error, stack) {
      _log.warning('Failed to read accounts registry, falling back to default', error, stack);
    }

    final fallback = AccountProfile.defaultSlot();
    final registry = AccountRegistry(activeAccountId: fallback.id, accounts: [fallback]);
    await registry.save();
    return registry;
  }

  /// Resolves the SQLite database file stem (e.g. `immich` or `immich_acc_a1b2c3d4`)
  /// for the currently active account.
  static Future<String> resolveActiveDbName() async {
    final registry = await load();
    return registry.activeAccount.dbName;
  }

  /// Records or updates the currently active account after authentication succeeds.
  static Future<AccountRegistry> recordSignedInAccount({
    required String userId,
    required String name,
    required String email,
    required String serverUrl,
    required String serverEndpoint,
  }) async {
    final registry = await load();
    final now = DateTime.now();
    final activeIdx = registry.accounts.indexWhere((a) => a.id == registry.activeAccountId);
    final wasAlreadySignedIn = activeIdx >= 0 && registry.accounts[activeIdx].isSignedIn;

    if (activeIdx >= 0) {
      final existing = registry.accounts[activeIdx];
      // Safety guard: never overwrite an existing signed-in slot with a different userId
      if (existing.isSignedIn && existing.userId != null && existing.userId!.isNotEmpty && existing.userId != userId) {
        _log.warning(
          'Ignoring mismatched userId ($userId) for active account slot ${existing.id} (${existing.userId})',
        );
        return registry;
      }
      registry.accounts[activeIdx] = existing.copyWith(
        userId: userId,
        name: name,
        email: email,
        serverUrl: serverUrl,
        serverEndpoint: serverEndpoint,
        isSignedIn: true,
        lastUsedAt: now,
      );
    } else {
      final created = AccountProfile.defaultSlot().copyWith(
        userId: userId,
        name: name,
        email: email,
        serverUrl: serverUrl,
        serverEndpoint: serverEndpoint,
        isSignedIn: true,
        lastUsedAt: now,
      );
      registry.accounts.add(created);
      registry.activeAccountId = created.id;
    }

    // Only deduplicate when a freshly added (previously unsigned) slot logs into an already-saved account
    if (!wasAlreadySignedIn) {
      final normalizedEndpoint = serverEndpoint.trim().toLowerCase();
      final duplicates = registry.accounts
          .where(
            (a) =>
                a.id != registry.activeAccountId &&
                a.isSignedIn &&
                a.userId == userId &&
                a.serverEndpoint.trim().toLowerCase() == normalizedEndpoint,
          )
          .toList();

      for (final dup in duplicates) {
        registry.accounts.removeWhere((a) => a.id == dup.id);
        if (dup.dbName != registry.activeAccount.dbName) {
          try {
            await deleteSqliteDatabase(name: dup.dbName);
          } catch (error) {
            _log.warning('Could not delete duplicate account DB ${dup.dbName}: $error');
          }
        }
      }
    }

    await registry.save();
    return registry;
  }

  AccountProfile get activeAccount {
    return accounts.firstWhere(
      (a) => a.id == activeAccountId,
      orElse: () => accounts.isNotEmpty ? accounts.first : AccountProfile.defaultSlot(),
    );
  }

  List<AccountProfile> get signedInAccounts {
    final list = accounts.where((a) => a.isSignedIn).toList();
    list.sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));
    return list;
  }

  List<AccountProfile> get otherSignedInAccounts {
    return signedInAccounts.where((a) => a.id != activeAccountId).toList();
  }

  Future<void> save() async {
    final file = await _registryFile();
    final payload = jsonEncode({
      'activeAccountId': activeAccountId,
      'accounts': accounts.map((a) => a.toJson()).toList(),
    });
    await file.writeAsString(payload, flush: true);
  }

  Future<AccountProfile> createPendingAccountSlot() async {
    final id = _uuid.v4();
    final shortId = id.replaceAll('-', '').substring(0, 10);
    final slot = AccountProfile(
      id: id,
      dbName: 'immich_acc_$shortId',
      name: '',
      email: '',
      serverUrl: '',
      serverEndpoint: '',
      isSignedIn: false,
      lastUsedAt: DateTime.now(),
    );
    accounts.add(slot);
    activeAccountId = slot.id;
    await save();
    return slot;
  }

  Future<void> setActiveAccount(String accountId) async {
    final idx = accounts.indexWhere((a) => a.id == accountId);
    if (idx < 0) {
      return;
    }
    activeAccountId = accountId;
    accounts[idx] = accounts[idx].copyWith(lastUsedAt: DateTime.now());
    await save();
  }

  /// Removes unused unsigned pending slots (e.g. if user cancelled adding a new account).
  Future<void> cleanupPendingEmptySlots({String? keepAccountId}) async {
    final stale = accounts.where((a) => !a.isSignedIn && a.id != keepAccountId && a.id != 'default').toList();
    for (final slot in stale) {
      accounts.removeWhere((a) => a.id == slot.id);
      try {
        await deleteSqliteDatabase(name: slot.dbName);
      } catch (error) {
        _log.warning('Failed to delete stale DB ${slot.dbName}: $error');
      }
    }
    if (stale.isNotEmpty) {
      await save();
    }
  }

  /// Removes an account after sign-out, deletes its isolated DB file, and switches
  /// activeAccountId to another signed-in account if one exists.
  /// Returns true if another signed-in account was activated.
  Future<bool> removeSignedOutAccount(String accountId) async {
    final idx = accounts.indexWhere((a) => a.id == accountId);
    AccountProfile? removed;
    if (idx >= 0) {
      removed = accounts[idx];
      accounts.removeAt(idx);
    }

    if (removed != null) {
      try {
        await deleteSqliteDatabase(name: removed.dbName);
      } catch (error) {
        _log.warning('Failed to remove DB ${removed.dbName} on sign out: $error');
      }
    }

    final remainingSignedIn = signedInAccounts;
    if (remainingSignedIn.isNotEmpty) {
      activeAccountId = remainingSignedIn.first.id;
      await save();
      return true;
    }

    // No signed-in accounts remain: reset cleanly to the default slot
    accounts.clear();
    final fallback = AccountProfile.defaultSlot();
    accounts.add(fallback);
    activeAccountId = fallback.id;
    await save();
    return false;
  }
}
