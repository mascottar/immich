import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/extensions/asset_extensions.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/datetime_extensions.dart';
import 'package:immich_mobile/presentation/pages/duplicates/duplicates.page.dart';
import 'package:immich_mobile/presentation/pages/duplicates/duplicates.provider.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/stack_folder.page.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_grouped_timeline.widget.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_timeline_prefs.provider.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/widgets/common/immich_sliver_app_bar.dart';
import 'package:intl/intl.dart';
import 'package:openapi/api.dart';

enum StacksGallerySortMode {
  dateDesc,
  dateAsc,
  nameAsc,
  countDesc,
}

class StackGalleryItem {
  final String stackId;
  final RemoteAssetExif primaryAsset;
  final List<RemoteAssetExif> assets;
  final String folderLabel;

  const StackGalleryItem({
    required this.stackId,
    required this.primaryAsset,
    required this.assets,
    required this.folderLabel,
  });

  int get count => assets.length;
}

final allStacksGalleryProvider = FutureProvider.autoDispose<List<StackGalleryItem>>((ref) async {
  final stacksApi = StacksApi(ref.watch(apiServiceProvider).apiClient);
  final rawStacks = await stacksApi.searchStacks();
  if (rawStacks == null || rawStacks.isEmpty) {
    return const [];
  }

  final items = <StackGalleryItem>[];
  for (final stack in rawStacks) {
    if (stack.assets.isEmpty) {
      continue;
    }
    final mapped = stack.assets
        .map((a) => a.toDtoWithExif().copyWith(stackId: stack.id))
        .toList(growable: false);
    final primaryDto = stack.assets.firstWhere(
      (a) => a.id == stack.primaryAssetId,
      orElse: () => stack.assets.first,
    );
    final primaryAsset = mapped.firstWhere(
      (a) => a.id == stack.primaryAssetId,
      orElse: () => mapped.first,
    );
    items.add(
      StackGalleryItem(
        stackId: stack.id,
        primaryAsset: primaryAsset,
        assets: mapped,
        folderLabel: shortFolderDisplay(primaryDto.originalPath),
      ),
    );
  }
  return items;
});

class StacksTimelineView extends ConsumerStatefulWidget {
  const StacksTimelineView({super.key});

  @override
  ConsumerState<StacksTimelineView> createState() => _StacksTimelineViewState();
}

class _StacksTimelineViewState extends ConsumerState<StacksTimelineView> {
  StacksGallerySortMode _sortMode = StacksGallerySortMode.dateDesc;
  bool _showSearch = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    ref.invalidate(allStacksGalleryProvider);
    await ref.read(allStacksGalleryProvider.future);
  }

  String _sortLabel(StacksGallerySortMode mode) {
    switch (mode) {
      case StacksGallerySortMode.dateDesc:
        return 'ใหม่สุด';
      case StacksGallerySortMode.dateAsc:
        return 'เก่าสุด';
      case StacksGallerySortMode.nameAsc:
        return 'ชื่อ A→Z';
      case StacksGallerySortMode.countDesc:
        return 'รูปมากสุด';
    }
  }

  List<StackGalleryItem> _filterAndSort(List<StackGalleryItem> items) {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<StackGalleryItem>.of(items)
        : items
              .where(
                (item) =>
                    item.primaryAsset.name.toLowerCase().contains(q) ||
                    item.folderLabel.toLowerCase().contains(q),
              )
              .toList();

    switch (_sortMode) {
      case StacksGallerySortMode.dateDesc:
        filtered.sort((a, b) => b.primaryAsset.createdAt.compareTo(a.primaryAsset.createdAt));
      case StacksGallerySortMode.dateAsc:
        filtered.sort((a, b) => a.primaryAsset.createdAt.compareTo(b.primaryAsset.createdAt));
      case StacksGallerySortMode.nameAsc:
        filtered.sort((a, b) => compareNatural(a.primaryAsset.name, b.primaryAsset.name));
      case StacksGallerySortMode.countDesc:
        filtered.sort((a, b) {
          final cmp = b.count.compareTo(a.count);
          return cmp != 0 ? cmp : b.primaryAsset.createdAt.compareTo(a.primaryAsset.createdAt);
        });
    }
    return filtered;
  }

  void _openStack(StackGalleryItem item) {
    unawaited(
      Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => StackFolderPage(
                rootAsset: item.primaryAsset,
                initialStack: item.assets,
              ),
            ),
          )
          .then((_) {
            if (mounted) {
              ref.invalidate(allStacksGalleryProvider);
            }
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final stacksAsync = ref.watch(allStacksGalleryProvider);
    final displayMode = ref.watch(folderTimelinePrefsProvider.select((p) => p.displayMode));

    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: CustomScrollView(
        slivers: [
          const ImmichSliverAppBar(
            floating: true,
            pinned: true,
            snap: false,
            actions: [DuplicatesEntryButton(), PhotosViewModeToggle()],
          ),
          stacksAsync.when(
            loading: () => const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (err, _) => SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.layers_clear_outlined, size: 48, color: cs.onSurfaceVariant),
                      const SizedBox(height: 12),
                      Text('โหลดรายการ Stack ไม่สำเร็จ\n$err', textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      FilledButton.tonal(
                        onPressed: () => ref.invalidate(allStacksGalleryProvider),
                        child: const Text('ลองใหม่'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            data: (allItems) {
              final visibleItems = _filterAndSort(allItems);

              return SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: cs.surface,
                        border: Border(bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: const Color(0x28C084FC),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: const Color(0x66D8B4FE)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.layers_rounded, size: 14, color: Color(0xFFD8B4FE)),
                                        const SizedBox(width: 5),
                                        Text(
                                          '${visibleItems.length} Stack',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFFD8B4FE),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  PopupMenuButton<StacksGallerySortMode>(
                                    initialValue: _sortMode,
                                    onSelected: (mode) => setState(() => _sortMode = mode),
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(value: StacksGallerySortMode.dateDesc, child: Text('วันที่ถ่าย (ใหม่สุด)')),
                                      PopupMenuItem(value: StacksGallerySortMode.dateAsc, child: Text('วันที่ถ่าย (เก่าสุด)')),
                                      PopupMenuItem(value: StacksGallerySortMode.nameAsc, child: Text('ชื่อไฟล์ (A → Z)')),
                                      PopupMenuItem(value: StacksGallerySortMode.countDesc, child: Text('จำนวนรูป (มาก → น้อย)')),
                                    ],
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: cs.primaryContainer.withValues(alpha: 0.7),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.swap_vert_rounded, size: 15, color: cs.onPrimaryContainer),
                                          const SizedBox(width: 4),
                                          Text(
                                            _sortLabel(_sortMode),
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: cs.onPrimaryContainer,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'ค้นหา Stack',
                                    onPressed: () {
                                      setState(() {
                                        _showSearch = !_showSearch;
                                        if (!_showSearch) {
                                          _searchController.clear();
                                          _searchQuery = '';
                                        }
                                      });
                                    },
                                    icon: Icon(
                                      _showSearch ? Icons.search_off_rounded : Icons.search_rounded,
                                      size: 20,
                                    ),
                                  ),
                                ],
                              ),
                              // 3-way Display Mode switcher
                              Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _StackDisplayBtn(
                                      icon: Icons.grid_view_rounded,
                                      tooltip: 'ตาราง',
                                      selected: displayMode == FolderAssetDisplayMode.grid,
                                      onTap: () => ref
                                          .read(folderTimelinePrefsProvider.notifier)
                                          .setDisplayMode(FolderAssetDisplayMode.grid),
                                    ),
                                    _StackDisplayBtn(
                                      icon: Icons.view_module_rounded,
                                      tooltip: 'ตารางพร้อมชื่อ',
                                      selected: displayMode == FolderAssetDisplayMode.gridWithName,
                                      onTap: () => ref
                                          .read(folderTimelinePrefsProvider.notifier)
                                          .setDisplayMode(FolderAssetDisplayMode.gridWithName),
                                    ),
                                    _StackDisplayBtn(
                                      icon: Icons.view_list_rounded,
                                      tooltip: 'รายการ',
                                      selected: displayMode == FolderAssetDisplayMode.list,
                                      onTap: () => ref
                                          .read(folderTimelinePrefsProvider.notifier)
                                          .setDisplayMode(FolderAssetDisplayMode.list),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (_showSearch) ...[
                            const SizedBox(height: 8),
                            TextField(
                              controller: _searchController,
                              autofocus: true,
                              onChanged: (v) => setState(() => _searchQuery = v),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'ค้นหาชื่อไฟล์หรือโฟลเดอร์ของ Stack...',
                                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.close_rounded, size: 18),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (visibleItems.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.layers_outlined, size: 52, color: cs.onSurfaceVariant),
                              const SizedBox(height: 12),
                              Text(
                                allItems.isEmpty ? 'ยังไม่มี Stack ในบัญชีนี้' : 'ไม่พบ Stack ที่ตรงกับคำค้นหา',
                                style: context.textTheme.titleSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    _buildSliverContent(context, visibleItems, displayMode),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStackBadge(int count) {
    return Positioned(
      top: 5,
      right: 5,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xDD141020),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: const Color(0xAAD8B4FE)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.layers_rounded, size: 11, color: Color(0xFFD8B4FE)),
            const SizedBox(width: 3),
            Text(
              '$count',
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFD8B4FE)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSliverContent(
    BuildContext context,
    List<StackGalleryItem> items,
    FolderAssetDisplayMode displayMode,
  ) {
    final cs = context.colorScheme;
    final width = MediaQuery.sizeOf(context).width;

    if (displayMode == FolderAssetDisplayMode.list) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        sliver: SliverList.separated(
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final item = items[index];
            final dateStr = DateFormat.yMMMd(resolvedDateTimeLocale()).format(item.primaryAsset.createdAt.toLocal());
            return Material(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _openStack(item),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 64,
                          height: 64,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ThumbnailTile(item.primaryAsset, lockSelection: true),
                              _buildStackBadge(item.count),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.primaryAsset.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${item.count} รูป • $dateStr',
                              style: context.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontSize: 11.5),
                            ),
                            Text(
                              '📁 ${item.folderLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: cs.primary),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    if (displayMode == FolderAssetDisplayMode.gridWithName) {
      final crossAxisCount = width >= 900
          ? 5
          : width >= 650
          ? 4
          : 3;
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        sliver: SliverGrid.builder(
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: 0.78,
          ),
          itemBuilder: (context, index) {
            final item = items[index];
            return Material(
              color: cs.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: const Color(0x55D8B4FE).withValues(alpha: 0.35)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _openStack(item),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ThumbnailTile(item.primaryAsset, lockSelection: true),
                          _buildStackBadge(item.count),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(7, 5, 7, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.primaryAsset.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '📁 ${item.folderLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10, color: cs.primary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }

    // Pure Grid
    final crossAxisCount = width >= 900
        ? 6
        : width >= 650
        ? 5
        : 3;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      sliver: SliverGrid.builder(
        itemCount: items.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
        ),
        itemBuilder: (context, index) {
          final item = items[index];
          return GestureDetector(
            onTap: () => _openStack(item),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x66D8B4FE)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ThumbnailTile(item.primaryAsset, lockSelection: true),
                  _buildStackBadge(item.count),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StackDisplayBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  const _StackDisplayBtn({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Icon(
            icon,
            size: 16,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
