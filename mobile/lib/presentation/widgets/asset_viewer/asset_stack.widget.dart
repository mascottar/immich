import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/stack_folder.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/stack_sort.provider.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';

class AssetStackRow extends ConsumerStatefulWidget {
  final List<RemoteAsset> stack;

  const AssetStackRow({super.key, required this.stack});

  @override
  ConsumerState<AssetStackRow> createState() => _AssetStackRowState();
}

class _AssetStackRowState extends ConsumerState<AssetStackRow> {
  bool _sortExpanded = false;

  void _applySortChange(VoidCallback mutateSort) {
    final stack = widget.stack;
    final currentIndex = ref.read(assetViewerProvider).stackIndex;
    final activeAssetId = stack.isNotEmpty
        ? stack[currentIndex.clamp(0, stack.length - 1)].id
        : null;

    mutateSort();

    if (activeAssetId != null && stack.length > 1) {
      final nextPrefs = ref.read(stackSortProvider);
      final nextOrder = sortStackAssets(stack, nextPrefs);
      final nextIdx = nextOrder.indexWhere((a) => a.id == activeAssetId);
      if (nextIdx >= 0 && nextIdx != currentIndex) {
        ref.read(assetViewerProvider.notifier).setStackIndex(nextIdx);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final stack = widget.stack;
    if (stack.isEmpty) {
      return const SizedBox.shrink();
    }

    final hideAssetStack = ref.watch(timelineServiceProvider).origin == TimelineOrigin.trash;
    if (hideAssetStack) {
      return const SizedBox.shrink();
    }

    final showingDetails = ref.watch(assetViewerProvider.select((s) => s.showingDetails));
    if (showingDetails) {
      return const SizedBox.shrink();
    }

    final showingControls = ref.watch(assetViewerProvider.select((s) => s.showingControls));
    final double opacity =
        ref.watch(assetViewerProvider.select((s) => s.backgroundOpacity)) * (showingControls ? 1 : 0);

    final sortPrefs = ref.watch(stackSortProvider);
    final isCustomSort = sortPrefs.field != StackSortField.defaultOrder;

    return IgnorePointer(
      ignoring: opacity < 1.0,
      child: AnimatedOpacity(
        opacity: opacity,
        duration: Durations.short2,
        child: Padding(
          padding: const EdgeInsets.only(left: 10.0, right: 10.0, bottom: 20.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_sortExpanded)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xCC0D1017),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 5,
                        children: [
                          _StackSortChip(
                            label: 'ค่าเดิม',
                            selected: sortPrefs.field == StackSortField.defaultOrder,
                            onTap: () => _applySortChange(
                              () => ref.read(stackSortProvider.notifier).setField(StackSortField.defaultOrder),
                            ),
                          ),
                          _StackSortChip(
                            label: 'ชื่อ',
                            selected: sortPrefs.field == StackSortField.name,
                            onTap: () => _applySortChange(
                              () => ref.read(stackSortProvider.notifier).setField(StackSortField.name),
                            ),
                          ),
                          _StackSortChip(
                            label: 'วันที่ถ่าย',
                            selected: sortPrefs.field == StackSortField.createdAt,
                            onTap: () => _applySortChange(
                              () => ref.read(stackSortProvider.notifier).setField(StackSortField.createdAt),
                            ),
                          ),
                          _StackSortChip(
                            label: 'วันที่แก้ไข',
                            selected: sortPrefs.field == StackSortField.updatedAt,
                            onTap: () => _applySortChange(
                              () => ref.read(stackSortProvider.notifier).setField(StackSortField.updatedAt),
                            ),
                          ),
                          if (isCustomSort)
                            _StackSortChip(
                              label: sortPrefs.directionLabel,
                              selected: true,
                              accentGreen: true,
                              onTap: () => _applySortChange(
                                () => ref.read(stackSortProvider.notifier).toggleDirection(),
                              ),
                            ),
                          _StackSortChip(
                            label: sortPrefs.openStackAsFolder ? 'แตะเปิดโฟลเดอร์: ON' : 'แตะเปิดโฟลเดอร์: OFF',
                            selected: sortPrefs.openStackAsFolder,
                            accentGreen: sortPrefs.openStackAsFolder,
                            onTap: () => ref
                                .read(stackSortProvider.notifier)
                                .setOpenStackAsFolder(!sortPrefs.openStackAsFolder),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 5.0,
                    children: [
                      Tooltip(
                        message: _sortExpanded ? 'ย่อตัวเลือกเรียงลำดับ' : 'เรียงลำดับภาพใน Stack (${sortPrefs.shortLabel})',
                        child: GestureDetector(
                          onTap: () => setState(() => _sortExpanded = !_sortExpanded),
                          child: Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: (_sortExpanded || isCustomSort)
                                  ? const Color(0xCC1E3A5F)
                                  : const Color(0xAA0D1017),
                              borderRadius: const BorderRadius.all(Radius.circular(10)),
                              border: Border.all(
                                color: (_sortExpanded || isCustomSort)
                                    ? const Color(0xFF8AB4F8)
                                    : Colors.white.withValues(alpha: 0.28),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.swap_vert_rounded,
                              size: 18,
                              color: (_sortExpanded || isCustomSort)
                                  ? const Color(0xFF8AB4F8)
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'ดูภาพใน Stack แบบโฟลเดอร์ (${stack.length} รายการ)',
                        child: GestureDetector(
                          onTap: () => unawaited(
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => StackFolderPage(
                                  rootAsset: stack.first,
                                  initialStack: stack,
                                  openedFromViewer: true,
                                ),
                              ),
                            ),
                          ),
                          child: Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 9),
                            decoration: BoxDecoration(
                              color: const Color(0xCC2A1F3D),
                              borderRadius: const BorderRadius.all(Radius.circular(10)),
                              border: Border.all(color: const Color(0xFFD8B4FE).withValues(alpha: 0.65)),
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.grid_view_rounded, size: 15, color: Color(0xFFD8B4FE)),
                                const SizedBox(width: 4),
                                Text(
                                  '${stack.length}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFD8B4FE),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      ...List.generate(stack.length, (i) {
                        final asset = stack[i];
                        return _StackItem(key: ValueKey(asset.heroTag), asset: asset, index: i);
                      }),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StackSortChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool accentGreen;
  final VoidCallback onTap;

  const _StackSortChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentGreen = false,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = selected
        ? (accentGreen ? Colors.green.withValues(alpha: 0.24) : const Color(0x338AB4F8))
        : Colors.white.withValues(alpha: 0.08);
    final borderColor = selected
        ? (accentGreen ? Colors.green.shade400 : const Color(0xFF8AB4F8))
        : Colors.white.withValues(alpha: 0.14);
    final textColor = selected
        ? (accentGreen ? Colors.green.shade300 : const Color(0xFF8AB4F8))
        : Colors.white70;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: borderColor),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: textColor,
          ),
        ),
      ),
    );
  }
}

class _StackItem extends ConsumerStatefulWidget {
  final RemoteAsset asset;
  final int index;

  const _StackItem({super.key, required this.asset, required this.index});

  @override
  ConsumerState<_StackItem> createState() => _StackItemState();
}

class _StackItemState extends ConsumerState<_StackItem> {
  void _onTap() {
    final notifier = ref.read(assetViewerProvider.notifier);
    notifier.setAsset(widget.asset);
    notifier.setStackIndex(widget.index);
  }

  @override
  Widget build(BuildContext context) {
    const playIcon = Center(
      child: Icon(
        Icons.play_circle_outline_rounded,
        color: Colors.white,
        size: 16,
        shadows: [Shadow(blurRadius: 5.0, color: Color.fromRGBO(0, 0, 0, 0.6), offset: Offset.zero)],
      ),
    );
    const selectedDecoration = BoxDecoration(
      border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 2)),
      borderRadius: BorderRadius.all(Radius.circular(10)),
    );
    const unselectedDecoration = BoxDecoration(
      border: Border.fromBorderSide(BorderSide(color: Colors.grey, width: 0.5)),
      borderRadius: BorderRadius.all(Radius.circular(10)),
    );

    Widget thumbnail = Thumbnail.fromAsset(asset: widget.asset, size: const Size(60, 40));
    if (widget.asset.isVideo) {
      thumbnail = Stack(children: [thumbnail, playIcon]);
    }
    thumbnail = ClipRRect(borderRadius: const BorderRadius.all(Radius.circular(10)), child: thumbnail);
    final isSelected = ref.watch(assetViewerProvider.select((s) => s.stackIndex == widget.index));
    return SizedBox(
      width: 60,
      height: 40,
      child: GestureDetector(
        onTap: _onTap,
        child: DecoratedBox(
          decoration: isSelected ? selectedDecoration : unselectedDecoration,
          position: DecorationPosition.foreground,
          child: thumbnail,
        ),
      ),
    );
  }
}
