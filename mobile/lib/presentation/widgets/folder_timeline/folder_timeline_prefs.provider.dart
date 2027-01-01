import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/extensions/asset_extensions.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/repositories/folder_api.repository.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum PhotosViewMode { timeline, folder, stacks }

enum FolderSortMode { nameAsc, nameDesc }

enum FolderAssetSortMode { fileNameAsc, fileNameDesc, dateDesc, dateAsc }

enum FolderAssetDisplayMode { grid, gridWithName, list }

class FolderTimelinePrefs {
  final PhotosViewMode viewMode;
  final FolderSortMode folderSortMode;
  final FolderAssetSortMode assetSortMode;
  final FolderAssetDisplayMode displayMode;
  final bool collapseStacksInFolder;

  const FolderTimelinePrefs({
    this.viewMode = PhotosViewMode.timeline,
    this.folderSortMode = FolderSortMode.nameAsc,
    this.assetSortMode = FolderAssetSortMode.fileNameAsc,
    this.displayMode = FolderAssetDisplayMode.gridWithName,
    this.collapseStacksInFolder = true,
  });

  FolderTimelinePrefs copyWith({
    PhotosViewMode? viewMode,
    FolderSortMode? folderSortMode,
    FolderAssetSortMode? assetSortMode,
    FolderAssetDisplayMode? displayMode,
    bool? collapseStacksInFolder,
  }) {
    return FolderTimelinePrefs(
      viewMode: viewMode ?? this.viewMode,
      folderSortMode: folderSortMode ?? this.folderSortMode,
      assetSortMode: assetSortMode ?? this.assetSortMode,
      displayMode: displayMode ?? this.displayMode,
      collapseStacksInFolder: collapseStacksInFolder ?? this.collapseStacksInFolder,
    );
  }

  Map<String, dynamic> toJson() => {
    'viewMode': viewMode.name,
    'folderSortMode': folderSortMode.name,
    'assetSortMode': assetSortMode.name,
    'displayMode': displayMode.name,
    'collapseStacksInFolder': collapseStacksInFolder,
  };

  factory FolderTimelinePrefs.fromJson(Map<String, dynamic> json) {
    T parseEnum<T extends Enum>(List<T> values, Object? raw, T fallback) {
      if (raw is String) {
        for (final v in values) {
          if (v.name == raw) {
            return v;
          }
        }
      }
      return fallback;
    }

    return FolderTimelinePrefs(
      viewMode: parseEnum(PhotosViewMode.values, json['viewMode'], PhotosViewMode.timeline),
      folderSortMode: parseEnum(FolderSortMode.values, json['folderSortMode'], FolderSortMode.nameAsc),
      assetSortMode: parseEnum(FolderAssetSortMode.values, json['assetSortMode'], FolderAssetSortMode.fileNameAsc),
      displayMode: parseEnum(FolderAssetDisplayMode.values, json['displayMode'], FolderAssetDisplayMode.gridWithName),
      collapseStacksInFolder: (json['collapseStacksInFolder'] as bool?) ?? true,
    );
  }
}

class FolderTimelinePrefsNotifier extends StateNotifier<FolderTimelinePrefs> {
  static const _fileName = 'mimich_folder_timeline_prefs.json';
  static final _log = Logger('FolderTimelinePrefsNotifier');

  FolderTimelinePrefsNotifier() : super(const FolderTimelinePrefs()) {
    unawaited(_load());
  }

  Future<File> _prefsFile() async {
    final docsDir = await getApplicationDocumentsDirectory();
    return File(p.join(docsDir.path, _fileName));
  }

  Future<void> _load() async {
    try {
      final file = await _prefsFile();
      if (!file.existsSync()) {
        return;
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        state = FolderTimelinePrefs.fromJson(decoded);
      }
    } catch (e, stack) {
      _log.warning('Failed to load folder timeline prefs', e, stack);
    }
  }

  Future<void> _save(FolderTimelinePrefs prefs) async {
    try {
      final file = await _prefsFile();
      await file.writeAsString(jsonEncode(prefs.toJson()));
    } catch (e, stack) {
      _log.warning('Failed to save folder timeline prefs', e, stack);
    }
  }

  void setViewMode(PhotosViewMode mode) {
    if (state.viewMode == mode) {
      return;
    }
    state = state.copyWith(viewMode: mode);
    unawaited(_save(state));
  }

  void setFolderSortMode(FolderSortMode mode) {
    if (state.folderSortMode == mode) {
      return;
    }
    state = state.copyWith(folderSortMode: mode);
    unawaited(_save(state));
  }

  void setAssetSortMode(FolderAssetSortMode mode) {
    if (state.assetSortMode == mode) {
      return;
    }
    state = state.copyWith(assetSortMode: mode);
    unawaited(_save(state));
  }

  void setDisplayMode(FolderAssetDisplayMode mode) {
    if (state.displayMode == mode) {
      return;
    }
    state = state.copyWith(displayMode: mode);
    unawaited(_save(state));
  }

  void setCollapseStacksInFolder(bool value) {
    if (state.collapseStacksInFolder == value) {
      return;
    }
    state = state.copyWith(collapseStacksInFolder: value);
    unawaited(_save(state));
  }
}

final folderTimelinePrefsProvider = StateNotifierProvider<FolderTimelinePrefsNotifier, FolderTimelinePrefs>(
  (ref) => FolderTimelinePrefsNotifier(),
);

/// Case-insensitive natural string comparison so "2.jpg" comes before "10.jpg".
int compareNatural(String a, String b) {
  final reg = RegExp(r'(\d+|\D+)');
  final aParts = reg.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final bParts = reg.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  final minLen = aParts.length < bParts.length ? aParts.length : bParts.length;

  for (int i = 0; i < minLen; i++) {
    final pa = aParts[i];
    final pb = bParts[i];
    if (pa == pb) {
      continue;
    }

    final na = int.tryParse(pa);
    final nb = int.tryParse(pb);
    if (na != null && nb != null) {
      final cmp = na.compareTo(nb);
      if (cmp != 0) {
        return cmp;
      }
    } else {
      final cmp = pa.compareTo(pb);
      if (cmp != 0) {
        return cmp;
      }
    }
  }
  return aParts.length.compareTo(bParts.length);
}

class FolderTimelineGroup {
  /// Exact path string to pass to `FolderApiRepository.getAssetsForPath`.
  final String originalPath;

  /// Top-level Main Folder name (after stripping any common wrapper prefix).
  final String mainFolderName;

  /// Human-friendly folder display title (e.g. "2026-ทริปเชียงใหม่ / ดอยอินทนนท์").
  final String displayName;

  /// Normalized full path starting with '/'.
  final String fullPath;

  const FolderTimelineGroup({
    required this.originalPath,
    required this.mainFolderName,
    required this.displayName,
    required this.fullPath,
  });
}

List<FolderTimelineGroup> buildFolderTimelineGroups(List<String> rawPaths, FolderSortMode sortMode) {
  final uniquePaths = <String>{};
  final cleaned = <String>[];

  for (final raw in rawPaths) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    if (uniquePaths.add(trimmed)) {
      cleaned.add(trimmed);
    }
  }

  if (cleaned.isEmpty) {
    return const [];
  }

  final segmented = <(String original, List<String> segments)>[];
  for (final path in cleaned) {
    final segs = path.split('/').where((s) => s.isNotEmpty).toList();
    if (segs.isEmpty) {
      segmented.add((path, const ['/']));
    } else {
      segmented.add((path, segs));
    }
  }

  // Peel off any single shared wrapper prefix (e.g. /mnt/external/) while keeping
  // at least 1 segment for every folder so Main Folder names are meaningful.
  int prefixLen = 0;
  if (segmented.length > 1) {
    final minSegments = segmented.map((e) => e.$2.length).reduce((a, b) => a < b ? a : b);
    while (prefixLen < minSegments - 1) {
      final candidate = segmented.first.$2[prefixLen];
      final allMatch = segmented.every((e) => e.$2[prefixLen] == candidate);
      if (!allMatch) {
        break;
      }
      prefixLen++;
    }
  }

  final groups = <FolderTimelineGroup>[];
  for (final entry in segmented) {
    final original = entry.$1;
    final segs = entry.$2;
    final visibleSegs = prefixLen > 0 && segs.length > prefixLen ? segs.sublist(prefixLen) : segs;
    final mainName = visibleSegs.first;
    final displayName = visibleSegs.join(' / ');
    final normalizedFullPath = original.startsWith('/') ? original : '/$original';

    groups.add(
      FolderTimelineGroup(
        originalPath: original,
        mainFolderName: mainName,
        displayName: displayName,
        fullPath: normalizedFullPath,
      ),
    );
  }

  groups.sort((a, b) {
    final cmp = compareNatural(a.displayName, b.displayName);
    return sortMode == FolderSortMode.nameDesc ? -cmp : cmp;
  });

  return groups;
}

List<String> extractMainFolderNames(List<FolderTimelineGroup> groups, FolderSortMode sortMode) {
  final names = groups.map((g) => g.mainFolderName).toSet().toList();
  names.sort((a, b) {
    final cmp = compareNatural(a, b);
    return sortMode == FolderSortMode.nameDesc ? -cmp : cmp;
  });
  return names;
}

List<RemoteAssetExif> sortFolderAssets(List<RemoteAssetExif> assets, FolderAssetSortMode sortMode) {
  final sorted = List<RemoteAssetExif>.from(assets);
  switch (sortMode) {
    case FolderAssetSortMode.fileNameAsc:
      sorted.sort((a, b) => compareNatural(a.name, b.name));
    case FolderAssetSortMode.fileNameDesc:
      sorted.sort((a, b) => compareNatural(b.name, a.name));
    case FolderAssetSortMode.dateDesc:
      sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    case FolderAssetSortMode.dateAsc:
      sorted.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }
  return sorted;
}

final folderTimelinePathsProvider = FutureProvider<List<String>>((ref) async {
  return ref.watch(folderApiRepositoryProvider).getAllUniquePaths();
});

final folderTimelineAssetsProvider = FutureProvider.family<List<RemoteAssetExif>, String>((ref, originalPath) async {
  return ref.watch(folderApiRepositoryProvider).getAssetsForPath(originalPath);
});

class FolderAssetsData {
  final List<RemoteAssetExif> assets;
  final Map<String, String> stackPrimaryIds;
  final Map<String, int> stackCounts;

  const FolderAssetsData({
    required this.assets,
    required this.stackPrimaryIds,
    required this.stackCounts,
  });
}

List<RemoteAssetExif> collapseFolderStackedAssets(
  List<RemoteAssetExif> sortedAssets,
  FolderAssetsData data,
) {
  if (sortedAssets.isEmpty) {
    return sortedAssets;
  }

  // Group assets by stackId to find the best representative (primaryAssetId first)
  final Map<String, RemoteAssetExif> representativeByStack = {};
  for (final asset in sortedAssets) {
    final stackId = asset.stackId;
    if (stackId == null) {
      continue;
    }
    final primaryId = data.stackPrimaryIds[stackId];
    if (!representativeByStack.containsKey(stackId) || (primaryId != null && asset.id == primaryId)) {
      representativeByStack[stackId] = asset;
    }
  }

  final emittedStacks = <String>{};
  final result = <RemoteAssetExif>[];
  for (final asset in sortedAssets) {
    final stackId = asset.stackId;
    if (stackId == null) {
      result.add(asset);
      continue;
    }
    if (emittedStacks.add(stackId)) {
      result.add(representativeByStack[stackId]!);
    }
  }
  return result;
}

class AllStacksIndex {
  final Map<String, String> assetIdToStackId;
  final Map<String, String> stackPrimaryIds;
  final Map<String, int> stackCounts;

  const AllStacksIndex({
    required this.assetIdToStackId,
    required this.stackPrimaryIds,
    required this.stackCounts,
  });

  static const empty = AllStacksIndex(
    assetIdToStackId: {},
    stackPrimaryIds: {},
    stackCounts: {},
  );
}

final allStacksIndexProvider = FutureProvider<AllStacksIndex>((ref) async {
  try {
    final stacksApi = StacksApi(ref.watch(apiServiceProvider).apiClient);
    final stacks = await stacksApi.searchStacks();
    if (stacks == null || stacks.isEmpty) {
      return AllStacksIndex.empty;
    }

    final assetIdToStackId = <String, String>{};
    final stackPrimaryIds = <String, String>{};
    final stackCounts = <String, int>{};

    for (final stack in stacks) {
      stackPrimaryIds[stack.id] = stack.primaryAssetId;
      stackCounts[stack.id] = stack.assets.length;
      for (final asset in stack.assets) {
        assetIdToStackId[asset.id] = stack.id;
      }
    }

    return AllStacksIndex(
      assetIdToStackId: assetIdToStackId,
      stackPrimaryIds: stackPrimaryIds,
      stackCounts: stackCounts,
    );
  } catch (_) {
    return AllStacksIndex.empty;
  }
});

final folderTimelineAssetsDataProvider = FutureProvider.family<FolderAssetsData, String>((ref, originalPath) async {
  final viewApi = ref.watch(apiServiceProvider).viewApi;
  final stacksIndex = await ref.watch(allStacksIndexProvider.future);
  final rawList = await viewApi.getAssetsByOriginalPath(originalPath);
  if (rawList == null || rawList.isEmpty) {
    return const FolderAssetsData(assets: [], stackPrimaryIds: {}, stackCounts: {});
  }

  final assets = <RemoteAssetExif>[];
  final stackPrimaryIds = Map<String, String>.of(stacksIndex.stackPrimaryIds);
  final stackCounts = Map<String, int>.of(stacksIndex.stackCounts);
  final localCounts = <String, int>{};

  for (final dto in rawList) {
    final dtoStack = dto.stack.orElse(null);
    final resolvedStackId = dtoStack?.id ?? stacksIndex.assetIdToStackId[dto.id];
    var mapped = dto.toDtoWithExif();
    if (resolvedStackId != null && mapped.stackId != resolvedStackId) {
      mapped = mapped.copyWith(stackId: resolvedStackId);
    }
    assets.add(mapped);

    if (dtoStack != null) {
      stackPrimaryIds[dtoStack.id] = dtoStack.primaryAssetId;
      stackCounts[dtoStack.id] = dtoStack.assetCount;
      localCounts[dtoStack.id] = (localCounts[dtoStack.id] ?? 0) + 1;
    } else if (resolvedStackId != null) {
      localCounts[resolvedStackId] = (localCounts[resolvedStackId] ?? 0) + 1;
    }
  }

  for (final entry in localCounts.entries) {
    stackCounts.putIfAbsent(entry.key, () => entry.value);
  }

  return FolderAssetsData(
    assets: assets,
    stackPrimaryIds: stackPrimaryIds,
    stackCounts: stackCounts,
  );
});
