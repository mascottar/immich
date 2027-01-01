import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/datetime_extensions.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_stack.provider.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_viewer.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/stack_sort.provider.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/general_bottom_sheet.widget.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_timeline_prefs.provider.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:intl/intl.dart';

class StackFolderPage extends ConsumerStatefulWidget {
  final RemoteAsset rootAsset;
  final List<RemoteAsset>? initialStack;
  final bool openedFromViewer;

  const StackFolderPage({
    super.key,
    required this.rootAsset,
    this.initialStack,
    this.openedFromViewer = false,
  });

  @override
  ConsumerState<StackFolderPage> createState() => _StackFolderPageState();
}

class _StackFolderPageState extends ConsumerState<StackFolderPage> {
  bool _manualSelectMode = false;

  void _openAsset(BuildContext context, List<RemoteAsset> assets, int index) {
    final asset = assets[index];
    final isViewerOnTop = widget.openedFromViewer || context.router.current.name == AssetViewerRoute.name;
    if (isViewerOnTop) {
      final viewerNotifier = ref.read(assetViewerProvider.notifier);
      viewerNotifier.setAsset(asset);
      viewerNotifier.setStackIndex(index);
      Navigator.of(context).pop();
      return;
    }

    AssetViewer.setAsset(ref, asset);
    unawaited(
      context.pushRoute(
        AssetViewerRoute(
          initialIndex: index,
          timelineService: ref.read(timelineFactoryProvider).fromAssets(assets, TimelineOrigin.folder),
        ),
      ),
    );
  }

  void _toggleSelection(RemoteAsset asset) {
    unawaited(HapticFeedback.selectionClick());
    if (!_manualSelectMode) {
      setState(() => _manualSelectMode = true);
    }
    ref.read(multiSelectProvider.notifier).toggleAssetSelection(asset);
  }

  void _exitSelectionMode() {
    ref.read(multiSelectProvider.notifier).reset();
    if (_manualSelectMode && mounted) {
      setState(() => _manualSelectMode = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final sortPrefs = ref.watch(stackSortProvider);
    final stackAsync = ref.watch(stackChildrenNotifier(widget.rootAsset));
    final multiSelectState = ref.watch(multiSelectProvider);
    final isMultiSelectEnabled = multiSelectState.isEnabled;
    final isSelectionActive = _manualSelectMode || isMultiSelectEnabled;

    ref.listen<bool>(
      multiSelectProvider.select((s) => s.isEnabled),
      (prev, next) {
        if (prev == true && !next) {
          if (_manualSelectMode && mounted) {
            setState(() => _manualSelectMode = false);
          }
          ref.invalidate(stackChildrenNotifier(widget.rootAsset));
        }
      },
    );

    final List<RemoteAsset> displayAssets = stackAsync.maybeWhen(
      data: (list) {
        if (list.isNotEmpty) {
          return list;
        }
        final fallback = widget.initialStack;
        if (fallback != null && fallback.isNotEmpty) {
          return sortStackAssets(fallback, sortPrefs);
        }
        return [widget.rootAsset];
      },
      orElse: () {
        final fallback = widget.initialStack;
        if (fallback != null && fallback.isNotEmpty) {
          return sortStackAssets(fallback, sortPrefs);
        }
        return const [];
      },
    );

    final selectedAssets = multiSelectState.selectedAssets;
    final allSelected =
        displayAssets.isNotEmpty && displayAssets.every((a) => selectedAssets.contains(a));

    return PopScope(
      canPop: !isSelectionActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isSelectionActive) {
          _exitSelectionMode();
        }
      },
      child: BackButtonListener(
        onBackButtonPressed: () async {
          if (!isSelectionActive) {
            return false;
          }
          _exitSelectionMode();
          return true;
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              isSelectionActive
                  ? (selectedAssets.isNotEmpty ? 'เลือกแล้ว ${selectedAssets.length} รูป' : 'เลือกรูปใน Stack')
                  : 'Stack (${displayAssets.length} รายการ)',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            leading: isSelectionActive
                ? IconButton(
                    tooltip: 'ยกเลิกการเลือก',
                    onPressed: _exitSelectionMode,
                    icon: const Icon(Icons.close_rounded),
                  )
                : null,
            actions: [
              if (isSelectionActive && displayAssets.isNotEmpty)
                TextButton.icon(
                  onPressed: () {
                    unawaited(HapticFeedback.selectionClick());
                    ref.read(multiSelectProvider.notifier).toggleBucketSelectionByAssets(displayAssets);
                  },
                  icon: Icon(allSelected ? Icons.deselect_rounded : Icons.select_all_rounded, size: 18),
                  label: Text(allSelected ? 'ยกเลิกทั้งหมด' : 'เลือกทั้งหมด'),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ActionChip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      sortPrefs.openStackAsFolder ? Icons.folder_open_rounded : Icons.photo_outlined,
                      size: 15,
                      color: sortPrefs.openStackAsFolder ? Colors.green.shade400 : cs.onSurfaceVariant,
                    ),
                    label: Text(
                      sortPrefs.openStackAsFolder ? 'เปิดอัตโนมัติ: ON' : 'เปิดอัตโนมัติ: OFF',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: sortPrefs.openStackAsFolder ? Colors.green.shade400 : cs.onSurfaceVariant,
                      ),
                    ),
                    onPressed: () => ref
                        .read(stackSortProvider.notifier)
                        .setOpenStackAsFolder(!sortPrefs.openStackAsFolder),
                  ),
                ),
                IconButton(
                  tooltip: 'เลือกหลายรูป',
                  onPressed: () => setState(() => _manualSelectMode = true),
                  icon: const Icon(Icons.check_box_outline_blank_rounded, size: 20),
                ),
              ],
            ],
          ),
          body: Stack(
            children: [
              Column(
                children: [
                  // Sort + 3-way Display Mode Control Bar
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      border: Border(bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
                    ),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          children: [
                            ChoiceChip(
                              label: const Text('ค่าเดิม', style: TextStyle(fontSize: 11.5)),
                              visualDensity: VisualDensity.compact,
                              selected: sortPrefs.field == StackSortField.defaultOrder,
                              onSelected: (_) =>
                                  ref.read(stackSortProvider.notifier).setField(StackSortField.defaultOrder),
                            ),
                            ChoiceChip(
                              label: const Text('ชื่อ', style: TextStyle(fontSize: 11.5)),
                              visualDensity: VisualDensity.compact,
                              selected: sortPrefs.field == StackSortField.name,
                              onSelected: (_) =>
                                  ref.read(stackSortProvider.notifier).setField(StackSortField.name),
                            ),
                            ChoiceChip(
                              label: const Text('วันที่ถ่าย', style: TextStyle(fontSize: 11.5)),
                              visualDensity: VisualDensity.compact,
                              selected: sortPrefs.field == StackSortField.createdAt,
                              onSelected: (_) =>
                                  ref.read(stackSortProvider.notifier).setField(StackSortField.createdAt),
                            ),
                            ChoiceChip(
                              label: const Text('วันที่แก้ไข', style: TextStyle(fontSize: 11.5)),
                              visualDensity: VisualDensity.compact,
                              selected: sortPrefs.field == StackSortField.updatedAt,
                              onSelected: (_) =>
                                  ref.read(stackSortProvider.notifier).setField(StackSortField.updatedAt),
                            ),
                            if (sortPrefs.field != StackSortField.defaultOrder)
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  sortPrefs.directionLabel,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.green.shade400,
                                  ),
                                ),
                                onPressed: () => ref.read(stackSortProvider.notifier).toggleDirection(),
                              ),
                          ],
                        ),
                        // 3-way View Mode switcher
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
                              _ModeIconBtn(
                                icon: Icons.grid_view_rounded,
                                tooltip: 'ตาราง',
                                selected: sortPrefs.stackDisplayMode == FolderAssetDisplayMode.grid,
                                onTap: () => ref
                                    .read(stackSortProvider.notifier)
                                    .setStackDisplayMode(FolderAssetDisplayMode.grid),
                              ),
                              _ModeIconBtn(
                                icon: Icons.view_module_rounded,
                                tooltip: 'ตารางพร้อมชื่อ',
                                selected: sortPrefs.stackDisplayMode == FolderAssetDisplayMode.gridWithName,
                                onTap: () => ref
                                    .read(stackSortProvider.notifier)
                                    .setStackDisplayMode(FolderAssetDisplayMode.gridWithName),
                              ),
                              _ModeIconBtn(
                                icon: Icons.view_list_rounded,
                                tooltip: 'รายการ',
                                selected: sortPrefs.stackDisplayMode == FolderAssetDisplayMode.list,
                                onTap: () => ref
                                    .read(stackSortProvider.notifier)
                                    .setStackDisplayMode(FolderAssetDisplayMode.list),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Body grid/list
                  Expanded(
                    child: stackAsync.isLoading && displayAssets.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : displayAssets.isEmpty
                        ? const Center(child: Text('ไม่พบรายการใน Stack นี้'))
                        : _buildAssetsBody(
                            context: context,
                            assets: displayAssets,
                            displayMode: sortPrefs.stackDisplayMode,
                            isSelectionActive: isSelectionActive,
                            selectedAssets: selectedAssets,
                            bottomPadding: isMultiSelectEnabled ? 180 : 24,
                          ),
                  ),
                ],
              ),
              if (isMultiSelectEnabled)
                const Positioned.fill(
                  child: GeneralBottomSheet(minChildSize: 0.23),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionOverlay(BuildContext context, bool isSelectionActive, bool isSelected) {
    final cs = context.colorScheme;
    if (!isSelectionActive && !isSelected) {
      return const SizedBox.shrink();
    }
    return Positioned(
      top: 5,
      left: 5,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isSelected ? cs.primary : Colors.black.withValues(alpha: 0.45),
          border: Border.all(
            color: isSelected ? cs.primary : Colors.white.withValues(alpha: 0.85),
            width: 1.6,
          ),
        ),
        child: isSelected ? Icon(Icons.check_rounded, size: 15, color: cs.onPrimary) : null,
      ),
    );
  }

  Widget _buildAssetsBody({
    required BuildContext context,
    required List<RemoteAsset> assets,
    required FolderAssetDisplayMode displayMode,
    required bool isSelectionActive,
    required Set<BaseAsset> selectedAssets,
    required double bottomPadding,
  }) {
    final cs = context.colorScheme;
    final width = MediaQuery.sizeOf(context).width;

    if (displayMode == FolderAssetDisplayMode.list) {
      return ListView.separated(
        padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPadding),
        itemCount: assets.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final asset = assets[index];
          final isSelected = selectedAssets.contains(asset);
          final createdStr = DateFormat.yMMMd(resolvedDateTimeLocale()).add_Hm().format(asset.createdAt.toLocal());
          return Material(
            color: isSelected ? cs.primaryContainer.withValues(alpha: 0.35) : cs.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: isSelected ? BorderSide(color: cs.primary, width: 1.6) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => isSelectionActive ? _toggleSelection(asset) : _openAsset(context, assets, index),
              onLongPress: () => _toggleSelection(asset),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ThumbnailTile(asset, lockSelection: true),
                            _buildSelectionOverlay(context, isSelectionActive, isSelected),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            asset.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            createdStr,
                            style: context.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    if (displayMode == FolderAssetDisplayMode.gridWithName) {
      final crossAxisCount = width >= 900
          ? 6
          : width >= 650
          ? 4
          : 3;
      return GridView.builder(
        padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPadding),
        itemCount: assets.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          childAspectRatio: 0.86,
        ),
        itemBuilder: (context, index) {
          final asset = assets[index];
          final isSelected = selectedAssets.contains(asset);
          return Material(
            color: isSelected ? cs.primaryContainer.withValues(alpha: 0.35) : cs.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: isSelected ? BorderSide(color: cs.primary, width: 2) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => isSelectionActive ? _toggleSelection(asset) : _openAsset(context, assets, index),
              onLongPress: () => _toggleSelection(asset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ThumbnailTile(asset, lockSelection: true),
                        _buildSelectionOverlay(context, isSelectionActive, isSelected),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
                    child: Text(
                      asset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    // Pure Grid
    final crossAxisCount = width >= 900
        ? 7
        : width >= 650
        ? 5
        : 4;
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPadding),
      itemCount: assets.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemBuilder: (context, index) {
        final asset = assets[index];
        final isSelected = selectedAssets.contains(asset);
        return GestureDetector(
          onTap: () => isSelectionActive ? _toggleSelection(asset) : _openAsset(context, assets, index),
          onLongPress: () => _toggleSelection(asset),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: isSelected ? Border.all(color: cs.primary, width: 2.2) : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ThumbnailTile(asset, lockSelection: true),
                _buildSelectionOverlay(context, isSelectionActive, isSelected),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ModeIconBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  const _ModeIconBtn({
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
