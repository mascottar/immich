import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:openapi/api.dart';

enum DuplicateScopeFilter {
  all,
  sameFolder,
  crossFolder,
}

enum DuplicateMediaFilter {
  all,
  image,
  video,
}

enum DuplicateKeepRule {
  serverSuggested,
  preferFolder,
}

String extractAssetFolderDir(String originalPath) {
  final normalized = originalPath.replaceAll('\\', '/').trim();
  if (normalized.isEmpty) {
    return '/';
  }
  final lastSlash = normalized.lastIndexOf('/');
  if (lastSlash <= 0) {
    return '/';
  }
  return normalized.substring(0, lastSlash);
}

String shortFolderDisplay(String originalPath) {
  final dir = extractAssetFolderDir(originalPath);
  if (dir == '/' || dir.isEmpty) {
    return '/';
  }
  final segments = dir.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.length <= 2) {
    return '/${segments.join('/')}';
  }
  return '.../${segments[segments.length - 2]}/${segments.last}';
}

bool assetMatchesFolderQuery(AssetResponseDto asset, String folderQuery) {
  final q = folderQuery.trim().toLowerCase();
  if (q.isEmpty) {
    return true;
  }
  final dir = extractAssetFolderDir(asset.originalPath).toLowerCase();
  final segments = dir.split('/').where((s) => s.isNotEmpty);
  return dir.contains(q) || segments.any((s) => s == q);
}

int assetFileSizeBytes(AssetResponseDto asset) {
  return asset.exifInfo.orElse(null)?.fileSizeInByte.orElse(null) ?? 0;
}

int assetPixelCount(AssetResponseDto asset) {
  final exif = asset.exifInfo.orElse(null);
  final w = exif?.exifImageWidth.orElse(null) ?? asset.width ?? 0;
  final h = exif?.exifImageHeight.orElse(null) ?? asset.height ?? 0;
  return w * h;
}

String assetResolutionLabel(AssetResponseDto asset) {
  final exif = asset.exifInfo.orElse(null);
  final w = exif?.exifImageWidth.orElse(null) ?? asset.width;
  final h = exif?.exifImageHeight.orElse(null) ?? asset.height;
  if (w == null || h == null || w <= 0 || h <= 0) {
    return '—';
  }
  return '$w×$h';
}

String formatBytesCompact(int bytes) {
  if (bytes <= 0) {
    return '0 B';
  }
  const units = ['B', 'KB', 'MB', 'GB'];
  double size = bytes.toDouble();
  int unitIndex = 0;
  while (size >= 1024 && unitIndex < units.length - 1) {
    size /= 1024;
    unitIndex++;
  }
  return unitIndex == 0 ? '${size.round()} B' : '${size.toStringAsFixed(1)} ${units[unitIndex]}';
}

class DuplicateGroupItem {
  final String duplicateId;
  final List<AssetResponseDto> assets;
  final Set<String> suggestedKeepIds;

  const DuplicateGroupItem({
    required this.duplicateId,
    required this.assets,
    required this.suggestedKeepIds,
  });

  factory DuplicateGroupItem.fromDto(DuplicateResponseDto dto) {
    final suggested = dto.suggestedKeepAssetIds.toSet();
    if (suggested.isEmpty && dto.assets.isNotEmpty) {
      final best = List<AssetResponseDto>.of(dto.assets)
        ..sort((a, b) {
          final sizeCmp = assetFileSizeBytes(b).compareTo(assetFileSizeBytes(a));
          if (sizeCmp != 0) {
            return sizeCmp;
          }
          return assetPixelCount(b).compareTo(assetPixelCount(a));
        });
      suggested.add(best.first.id);
    }
    return DuplicateGroupItem(
      duplicateId: dto.duplicateId,
      assets: dto.assets,
      suggestedKeepIds: suggested,
    );
  }

  Set<String> get distinctFolders => assets.map((a) => extractAssetFolderDir(a.originalPath)).toSet();

  bool get isCrossFolder => distinctFolders.length > 1;

  bool get hasVideo => assets.any((a) => a.type == AssetTypeEnum.VIDEO);

  bool get hasImage => assets.any((a) => a.type == AssetTypeEnum.IMAGE);

  bool matchesScope(DuplicateScopeFilter scope) {
    switch (scope) {
      case DuplicateScopeFilter.all:
        return true;
      case DuplicateScopeFilter.sameFolder:
        return !isCrossFolder;
      case DuplicateScopeFilter.crossFolder:
        return isCrossFolder;
    }
  }

  bool matchesMedia(DuplicateMediaFilter media) {
    switch (media) {
      case DuplicateMediaFilter.all:
        return true;
      case DuplicateMediaFilter.image:
        return hasImage;
      case DuplicateMediaFilter.video:
        return hasVideo;
    }
  }

  bool matchesFolder(String? folderQuery) {
    if (folderQuery == null || folderQuery.trim().isEmpty) {
      return true;
    }
    return assets.any((a) => assetMatchesFolderQuery(a, folderQuery));
  }

  Set<String> computeRecommendedKeepIds(DuplicateKeepRule rule, {String? preferredFolder}) {
    if (rule == DuplicateKeepRule.preferFolder &&
        preferredFolder != null &&
        preferredFolder.trim().isNotEmpty) {
      final inPreferred = assets.where((a) => assetMatchesFolderQuery(a, preferredFolder)).toList();
      if (inPreferred.isNotEmpty) {
        inPreferred.sort((a, b) => assetFileSizeBytes(b).compareTo(assetFileSizeBytes(a)));
        return {inPreferred.first.id};
      }
    }
    if (suggestedKeepIds.isNotEmpty) {
      return Set<String>.of(suggestedKeepIds);
    }
    return assets.isNotEmpty ? {assets.first.id} : <String>{};
  }

  int estimatedTrashBytes(Set<String> keepIds) {
    int total = 0;
    for (final asset in assets) {
      if (!keepIds.contains(asset.id)) {
        total += assetFileSizeBytes(asset);
      }
    }
    return total;
  }
}

class DuplicatesNotifier extends AutoDisposeAsyncNotifier<List<DuplicateGroupItem>> {
  DuplicatesApi get _duplicatesApi => DuplicatesApi(ref.read(apiServiceProvider).apiClient);

  StacksApi get _stacksApi => StacksApi(ref.read(apiServiceProvider).apiClient);

  @override
  Future<List<DuplicateGroupItem>> build() async {
    return _fetch();
  }

  Future<List<DuplicateGroupItem>> _fetch() async {
    final result = await _duplicatesApi.getAssetDuplicates();
    if (result == null) {
      return const [];
    }
    return result
        .where((dto) => dto.assets.length >= 2)
        .map(DuplicateGroupItem.fromDto)
        .toList(growable: false);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_fetch);
  }

  Future<void> resolveGroup({
    required String duplicateId,
    required List<String> keepIds,
    required List<String> trashIds,
  }) async {
    if (trashIds.isEmpty) {
      await dismissGroup(duplicateId);
      return;
    }
    await _duplicatesApi.resolveDuplicates(
      DuplicateResolveDto(
        groups: [
          DuplicateResolveGroupDto(
            duplicateId: duplicateId,
            keepAssetIds: keepIds,
            trashAssetIds: trashIds,
          ),
        ],
      ),
    );
    _removeLocalGroup(duplicateId);
  }

  Future<void> resolveGroups(List<DuplicateResolveGroupDto> groups) async {
    if (groups.isEmpty) {
      return;
    }
    await _duplicatesApi.resolveDuplicates(DuplicateResolveDto(groups: groups));
    final resolvedIds = groups.map((g) => g.duplicateId).toSet();
    final current = state.valueOrNull ?? const [];
    state = AsyncData(current.where((g) => !resolvedIds.contains(g.duplicateId)).toList(growable: false));
  }

  Future<void> dismissGroup(String duplicateId) async {
    await _duplicatesApi.deleteDuplicate(duplicateId);
    _removeLocalGroup(duplicateId);
  }

  Future<void> stackGroup({
    required String duplicateId,
    required List<String> orderedAssetIds,
  }) async {
    if (orderedAssetIds.length < 2) {
      return;
    }
    await _stacksApi.createStack(StackCreateDto(assetIds: orderedAssetIds));
    try {
      await _duplicatesApi.deleteDuplicate(duplicateId);
    } catch (_) {
      // Stacking succeeded; ignore if server already cleared the duplicate group
    }
    _removeLocalGroup(duplicateId);
  }

  void _removeLocalGroup(String duplicateId) {
    final current = state.valueOrNull ?? const [];
    state = AsyncData(current.where((g) => g.duplicateId != duplicateId).toList(growable: false));
  }
}

final duplicatesProvider = AsyncNotifierProvider.autoDispose<DuplicatesNotifier, List<DuplicateGroupItem>>(
  DuplicatesNotifier.new,
);
