import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/data_controller.dart';
import 'package:immich_mobile/data/store.dart';
import 'package:immich_mobile/domain/services/log.service.dart';
// ignore: library_prefixes
import 'package:immich_mobile/entities/store.entity.dart' as dbStore;
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/multi_account/account_profile.dart';
import 'package:immich_mobile/multi_account/account_registry.dart';
import 'package:immich_mobile/platform/background_worker_api.g.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:immich_mobile/platform/permission_api.g.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/websocket.provider.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/utils/bootstrap.dart';
import 'package:immich_mobile/utils/migration.dart';
import 'package:logging/logging.dart';

/// Provider exposing the current [AccountRegistry] snapshot for UI widgets.
final accountRegistryProvider = FutureProvider.autoDispose<AccountRegistry>((ref) {
  return AccountRegistry.load();
});

/// Singleton controller wired to [MultiAccountAppHost] so any screen can trigger
/// a clean DB-per-Account switch, add-account flow, or single-account sign-out.
class MultiAccountController {
  MultiAccountController._();

  static final MultiAccountController instance = MultiAccountController._();

  _MultiAccountAppHostState? _hostState;
  bool _isBusy = false;

  bool get isSwitching => _isBusy;

  void _attach(_MultiAccountAppHostState state) {
    _hostState = state;
  }

  void _detach(_MultiAccountAppHostState state) {
    if (identical(_hostState, state)) {
      _hostState = null;
    }
  }

  Future<void> switchToAccount(WidgetRef ref, String targetAccountId) async {
    final host = _hostState;
    if (host == null || _isBusy) {
      return;
    }
    _isBusy = true;
    try {
      await host._performSessionTransition(
        ref: ref,
        statusLabel: 'กำลังสลับบัญชี...',
        mutateRegistry: (registry) async {
          if (registry.activeAccountId == targetAccountId) {
            return;
          }
          await registry.setActiveAccount(targetAccountId);
          await registry.cleanupPendingEmptySlots(keepAccountId: targetAccountId);
        },
      );
    } finally {
      _isBusy = false;
    }
  }

  Future<void> addNewAccount(WidgetRef ref) async {
    final host = _hostState;
    if (host == null || _isBusy) {
      return;
    }
    _isBusy = true;
    try {
      await host._performSessionTransition(
        ref: ref,
        statusLabel: 'กำลังเตรียมพื้นที่สำหรับบัญชีใหม่...',
        mutateRegistry: (registry) async {
          await registry.createPendingAccountSlot();
        },
      );
    } finally {
      _isBusy = false;
    }
  }

  Future<void> signOutCurrentAccount(WidgetRef ref) async {
    final host = _hostState;
    if (host == null || _isBusy) {
      return;
    }
    _isBusy = true;
    try {
      // Logout from the remote server & clear local credentials for the active account first.
      await ref.read(authProvider.notifier).logout();

      await host._performSessionTransition(
        ref: ref,
        statusLabel: 'กำลังออกจากระบบบัญชีนี้...',
        mutateRegistry: (registry) async {
          final currentId = registry.activeAccountId;
          await registry.removeSignedOutAccount(currentId);
        },
      );
    } finally {
      _isBusy = false;
    }
  }

  Future<List<AccountProfile>> getOtherSignedInAccounts() async {
    final registry = await AccountRegistry.load();
    return registry.otherSignedInAccounts;
  }
}

/// Top-level host widget wrapping Immich's [ProviderScope] so switching between
/// isolated account SQLite databases cleanly disposes and remounts all Riverpod
/// providers, Drift streams, and AutoRoute navigation state.
class MultiAccountAppHost extends StatefulWidget {
  final DataController initialDataController;
  final ApiService initialApiService;
  final Widget child;

  const MultiAccountAppHost({
    super.key,
    required this.initialDataController,
    required this.initialApiService,
    required this.child,
  });

  @override
  State<MultiAccountAppHost> createState() => _MultiAccountAppHostState();
}

class _MultiAccountAppHostState extends State<MultiAccountAppHost> {
  final _log = Logger('MultiAccountAppHost');

  late DataController _dataController;
  late ApiService _apiService;
  int _sessionEpoch = 0;
  bool _isSwitching = false;
  String _statusLabel = '';

  @override
  void initState() {
    super.initState();
    _dataController = widget.initialDataController;
    _apiService = widget.initialApiService;
    MultiAccountController.instance._attach(this);
  }

  @override
  void dispose() {
    MultiAccountController.instance._detach(this);
    super.dispose();
  }

  Future<void> _performSessionTransition({
    required WidgetRef ref,
    required String statusLabel,
    required Future<void> Function(AccountRegistry registry) mutateRegistry,
  }) async {
    // 1. Gracefully stop live network / background activity of the outgoing account
    try {
      ref.read(websocketProvider.notifier).disconnect();
    } catch (_) {}
    try {
      await ref.read(backgroundSyncProvider).cancel();
    } catch (_) {}
    try {
      await ref.read(backgroundUploadServiceProvider).cancel();
    } catch (_) {}
    try {
      ref.read(foregroundUploadServiceProvider).cancel();
    } catch (_) {}

    // 2. Unmount old ProviderScope first so all Drift stream queries and Riverpod
    //    subscriptions are disposed before closing the outgoing SQLite database.
    if (mounted) {
      setState(() {
        _isSwitching = true;
        _statusLabel = statusLabel;
      });
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));

    // 3. Clear shared HTTP headers/token & Flutter image cache so nothing leaks across accounts
    try {
      await networkApi.setRequestHeaders(const {}, const [], null);
    } catch (_) {}
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    // 4. Dispose outgoing singletons & close outgoing SQLite DB
    try {
      await dbStore.Store.dispose();
    } catch (_) {}
    try {
      await LogService.I.dispose();
    } catch (_) {}
    SettingsRepository.detach();

    final oldController = _dataController;
    try {
      await oldController.close();
    } catch (error, stack) {
      _log.warning('Error closing previous DataController', error, stack);
    }

    // 5. Mutate AccountRegistry to select/create/remove the target account DB
    final registry = await AccountRegistry.load();
    await mutateRegistry(registry);

    // 6. Re-initialize domain stack for the newly active account's SQLite DB
    final (newController, newApiService) = await Bootstrap.initDomain();
    await migrateDatabaseIfNeeded(newController.db, NativeSyncApi(), PermissionApi(), BackgroundWorkerFgHostApi());

    // 7. Remount a fresh ProviderScope with a new ValueKey so every provider resets
    if (mounted) {
      setState(() {
        _dataController = newController;
        _apiService = newApiService;
        _sessionEpoch += 1;
        _isSwitching = false;
        _statusLabel = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isSwitching) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Image(image: AssetImage('assets/immich-logo.png'), width: 64),
                const SizedBox(height: 20),
                const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
                if (_statusLabel.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(_statusLabel, style: const TextStyle(fontSize: 14)),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return ProviderScope(
      key: ValueKey('immich_account_session_$_sessionEpoch'),
      overrides: Store.overrideWith(dataController: _dataController, apiService: _apiService),
      child: widget.child,
    );
  }
}
