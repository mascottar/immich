import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_timeline_prefs.provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum StackSortField {
  defaultOrder,
  name,
  createdAt,
  updatedAt,
}

class StackSortPrefs {
  final StackSortField field;
  final bool ascending;

  const StackSortPrefs({
    this.field = StackSortField.defaultOrder,
    this.ascending = true,
  });

  StackSortPrefs copyWith({
    StackSortField? field,
    bool? ascending,
  }) {
    return StackSortPrefs(
      field: field ?? this.field,
      ascending: ascending ?? this.ascending,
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
  static const _kField = 'immich_multi_stack_sort_field';
  static const _kAsc = 'immich_multi_stack_sort_asc';

  StackSortPrefsNotifier() : super(const StackSortPrefs()) {
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final fieldIdx = prefs.getInt(_kField) ?? 0;
      final asc = prefs.getBool(_kAsc) ?? true;
      final field = StackSortField.values[fieldIdx.clamp(0, StackSortField.values.length - 1)];
      if (mounted) {
        state = StackSortPrefs(field: field, ascending: asc);
      }
    } catch (_) {
      // Fall back to default sort preferences
    }
  }

  Future<void> _save(StackSortPrefs next) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kField, next.field.index);
      await prefs.setBool(_kAsc, next.ascending);
    } catch (_) {}
  }

  void setField(StackSortField field) {
    final bool defaultAsc = field == StackSortField.name || field == StackSortField.defaultOrder;
    final next = state.field == field
        ? state
        : StackSortPrefs(field: field, ascending: defaultAsc);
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
        break;
      case StackSortField.name:
        cmp = compareNatural(a.name, b.name);
        break;
      case StackSortField.createdAt:
        cmp = a.createdAt.compareTo(b.createdAt);
        if (cmp == 0) {
          cmp = compareNatural(a.name, b.name);
        }
        break;
      case StackSortField.updatedAt:
        cmp = a.updatedAt.compareTo(b.updatedAt);
        if (cmp == 0) {
          cmp = compareNatural(a.name, b.name);
        }
        break;
    }
    return cmp * dir;
  });

  return sorted;
}
