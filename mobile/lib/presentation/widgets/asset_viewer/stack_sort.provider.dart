import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_timeline_prefs.provider.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum StackSortField {
  defaultOrder,
  name,
  createdAt,
  updatedAt,
}

class StackSortPrefs {
  final StackSortField field;
  final bool ascending;
  final bool openStackAsFolder;
  final FolderAssetDisplayMode stackDisplayMode;

  const StackSortPrefs({
    this.field = StackSortField.defaultOrder,
    this.ascending = true,
    this.openStackAsFolder = false,
    this.stackDisplayMode = FolderAssetDisplayMode.gridWithName,
  });

  StackSortPrefs copyWith({
    StackSortField? field,
    bool? ascending,
    bool? openStackAsFolder,
    FolderAssetDisplayMode? stackDisplayMode,
  }) {
    return StackSortPrefs(
      field: field ?? this.field,
      ascending: ascending ?? this.ascending,
      openStackAsFolder: openStackAsFolder ?? this.openStackAsFolder,
      stackDisplayMode: stackDisplayMode ?? this.stackDisplayMode,
    );
  }

  String get shortLabel {
    switch (field) {
      case StackSortField.defaultOrder:
        return 'ค่าเดิม';
      case StackSortField.name:
        return ascending ? 'ชื่อ A→Z' : 'ชื่อ Z→A';
      case StackSortField.createdAt:
        return ascending ? 'ถ่าย เก่า→ใหม่' : 'ถ่าย ใหม่→เก่า';
      case StackSortField.updatedAt:
        return ascending ? 'แก้ไข เก่า→ใหม่' : 'แก้ไข ใหม่→เก่า';
    }
  }

  String get directionLabel {
    if (field == StackSortField.name) {
      return ascending ? 'A→Z ↑' : 'Z→A ↓';
    }
    return ascending ? 'เก่า→ใหม่ ↑' : 'ใหม่→เก่า ↓';
  }
}

class StackSortPrefsNotifier extends StateNotifier<StackSortPrefs> {
  static const _fileName = 'immich_multi_stack_sort_prefs.json';

  StackSortPrefsNotifier() : super(const StackSortPrefs()) {
    unawaited(_load());
  }

  Future<File> _prefsFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File(p.join(dir.path, _fileName));
  }

  Future<void> _load() async {
    try {
      final file = await _prefsFile();
      if (!file.existsSync()) {
        return;
      }
      final raw = await file.readAsString();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final fieldIdx = (json['field'] as int?) ?? 0;
      final asc = (json['ascending'] as bool?) ?? true;
      final openAsFolder = (json['openStackAsFolder'] as bool?) ?? false;
      final displayIdx = (json['stackDisplayMode'] as int?) ?? FolderAssetDisplayMode.gridWithName.index;
      final field = StackSortField.values[fieldIdx.clamp(0, StackSortField.values.length - 1)];
      final displayMode =
          FolderAssetDisplayMode.values[displayIdx.clamp(0, FolderAssetDisplayMode.values.length - 1)];
      if (mounted) {
        state = StackSortPrefs(
          field: field,
          ascending: asc,
          openStackAsFolder: openAsFolder,
          stackDisplayMode: displayMode,
        );
      }
    } catch (_) {
      // Fall back to default sort preferences
    }
  }

  Future<void> _save(StackSortPrefs next) async {
    try {
      final file = await _prefsFile();
      await file.writeAsString(
        jsonEncode({
          'field': next.field.index,
          'ascending': next.ascending,
          'openStackAsFolder': next.openStackAsFolder,
          'stackDisplayMode': next.stackDisplayMode.index,
        }),
        flush: true,
      );
    } catch (_) {}
  }

  void setField(StackSortField field) {
    final bool defaultAsc = field == StackSortField.name || field == StackSortField.defaultOrder;
    final next = state.field == field
        ? state
        : state.copyWith(field: field, ascending: defaultAsc);
    state = next;
    unawaited(_save(next));
  }

  void toggleDirection() {
    if (state.field == StackSortField.defaultOrder) {
      return;
    }
    final next = state.copyWith(ascending: !state.ascending);
    state = next;
    unawaited(_save(next));
  }

  void setOpenStackAsFolder(bool value) {
    if (state.openStackAsFolder == value) {
      return;
    }
    final next = state.copyWith(openStackAsFolder: value);
    state = next;
    unawaited(_save(next));
  }

  void setStackDisplayMode(FolderAssetDisplayMode mode) {
    if (state.stackDisplayMode == mode) {
      return;
    }
    final next = state.copyWith(stackDisplayMode: mode);
    state = next;
    unawaited(_save(next));
  }
}

final stackSortProvider = StateNotifierProvider<StackSortPrefsNotifier, StackSortPrefs>(
  (ref) => StackSortPrefsNotifier(),
);

List<RemoteAsset> sortStackAssets(List<RemoteAsset> assets, StackSortPrefs prefs) {
  if (assets.length <= 1 || prefs.field == StackSortField.defaultOrder) {
    return assets;
  }

  final sorted = List<RemoteAsset>.of(assets);
  final dir = prefs.ascending ? 1 : -1;

  sorted.sort((a, b) {
    int cmp;
    switch (prefs.field) {
      case StackSortField.defaultOrder:
        cmp = 0;
      case StackSortField.name:
        cmp = compareNatural(a.name, b.name);
      case StackSortField.createdAt:
        cmp = a.createdAt.compareTo(b.createdAt);
        if (cmp == 0) {
          cmp = compareNatural(a.name, b.name);
        }
      case StackSortField.updatedAt:
        cmp = a.updatedAt.compareTo(b.updatedAt);
        if (cmp == 0) {
          cmp = compareNatural(a.name, b.name);
        }
    }
    return cmp * dir;
  });

  return sorted;
}
