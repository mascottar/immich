import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/datetime_extensions.dart';
import 'package:immich_mobile/presentation/pages/duplicates/duplicates.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_viewer.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/stack_folder.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/stack_sort.provider.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/general_bottom_sheet.widget.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_timeline_prefs.provider.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/utils/bytes_units.dart';
import 'package:immich_mobile/widgets/common/immich_sliver_app_bar.dart';
import 'package:intl/intl.dart';

/// Segmented pill toggle placed in the Photos AppBar to switch between
/// Timeline and Folder-grouped view.
class PhotosViewModeToggle extends ConsumerWidget {
  const PhotosViewModeToggle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(folderTimelinePrefsProvider.select((p) => p.viewMode));
    final cs = context.colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 400;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ModePillItem(
              label: compact ? null : 'Timeline',
              icon: Icons.photo_library_outlined,
              selected: mode == PhotosViewMode.timeline,
              onTap: () => ref.read(folderTimelinePrefsProvider.notifier).setViewMode(PhotosViewMode.timeline),
            ),
            _ModePillItem(
              label: compact ? null : 'Folder',
              icon: Icons.folder_outlined,
              selected: mode == PhotosViewMode.folder,
              onTap: () => ref.read(folderTimelinePrefsProvider.notifier).setViewMode(PhotosViewMode.folder),
            ),
            _ModePillItem(
              label: compact ? null : 'Stack',
              icon: Icons.layers_outlined,
              selected: mode == PhotosViewMode.stacks,
              onTap: () => ref.read(folderTimelinePrefsProvider.notifier).setViewMode(PhotosViewMode.stacks),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModePillItem extends StatelessWidget {
  final String? label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ModePillItem({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Material(
      color: selected ? cs.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: label != null ? 10 : 8, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: selected ? cs.onPrimary : cs.onSurfaceVariant),
              if (label != null) ...[
                const SizedBox(width: 4),
                Text(
                  label!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? cs.onPrimary : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Main Folder-grouped Photos view: displays all folders continuously like a timeline,
/// grouped and sorted by folder name, with Main Folder picker, collapse/expand,
/// asset sort (default: filename A–Z), and 3 display modes (Grid / Grid+Name / List).
class FolderGroupedTimelineView extends ConsumerStatefulWidget {
  const FolderGroupedTimelineView({super.key});

  @override
  ConsumerState<FolderGroupedTimelineView> createState() => _FolderGroupedTimelineViewState();
}

class _FolderGroupedTimelineViewState extends ConsumerState<FolderGroupedTimelineView> {
  String? _selectedMainFolder;
  bool _isPickerOpen = false;
  bool _allCollapsed = false;
  bool _manualSelectMode = false;
  final Set<String> _toggledPaths = <String>{};
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  bool _isExpanded(String originalPath) {
    return _allCollapsed ? _toggledPaths.contains(originalPath) : !_toggledPaths.contains(originalPath);
  }

  void _toggleFolder(String originalPath) {
    setState(() {
      if (_toggledPaths.contains(originalPath)) {
        _toggledPaths.remove(originalPath);
      } else {
        _toggledPaths.add(originalPath);
      }
    });
  }

  void _toggleCollapseAll() {
    setState(() {
      _allCollapsed = !_allCollapsed;
      _toggledPaths.clear();
    });
  }

  Future<void> _onRefresh() async {
    ref.invalidate(allStacksIndexProvider);
    ref.invalidate(folderTimelinePathsProvider);
    ref.invalidate(folderTimelineAssetsProvider);
    ref.invalidate(folderTimelineAssetsDataProvider);
    await ref.read(folderTimelinePathsProvider.future);
  }

  String _assetSortLabel(FolderAssetSortMode mode) {
    switch (mode) {
      case FolderAssetSortMode.fileNameAsc:
        return 'ชื่อไฟล์ A–Z';
      case FolderAssetSortMode.fileNameDesc:
        return 'ชื่อไฟล์ Z–A';
      case FolderAssetSortMode.dateDesc:
        return 'วันที่ (ใหม่สุด)';
      case FolderAssetSortMode.dateAsc:
        return 'วันที่ (เก่าสุด)';
    }
  }

  void _showSortBottomSheet(BuildContext context, FolderTimelinePrefs prefs) {
    final notifier = ref.read(folderTimelinePrefsProvider.notifier);
    unawaited(
      showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ตัวเลือกการเรียงลำดับ',
                  style: sheetCtx.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Text(
                  'เรียงโฟลเดอร์',
                  style: sheetCtx.textTheme.labelMedium?.copyWith(color: sheetCtx.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                _SortSheetTile(
                  title: 'ชื่อโฟลเดอร์ A–Z',
                  selected: prefs.folderSortMode == FolderSortMode.nameAsc,
                  onTap: () {
                    notifier.setFolderSortMode(FolderSortMode.nameAsc);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
                _SortSheetTile(
                  title: 'ชื่อโฟลเดอร์ Z–A',
                  selected: prefs.folderSortMode == FolderSortMode.nameDesc,
                  onTap: () {
                    notifier.setFolderSortMode(FolderSortMode.nameDesc);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
                const Divider(height: 20),
                Text(
                  'เรียงรูปภายในโฟลเดอร์',
                  style: sheetCtx.textTheme.labelMedium?.copyWith(color: sheetCtx.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                _SortSheetTile(
                  title: 'ชื่อไฟล์ A–Z (ค่าหลัก)',
                  selected: prefs.assetSortMode == FolderAssetSortMode.fileNameAsc,
                  onTap: () {
                    notifier.setAssetSortMode(FolderAssetSortMode.fileNameAsc);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
                _SortSheetTile(
                  title: 'ชื่อไฟล์ Z–A',
                  selected: prefs.assetSortMode == FolderAssetSortMode.fileNameDesc,
                  onTap: () {
                    notifier.setAssetSortMode(FolderAssetSortMode.fileNameDesc);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
                _SortSheetTile(
                  title: 'วันที่ถ่าย (ใหม่สุด)',
                  selected: prefs.assetSortMode == FolderAssetSortMode.dateDesc,
                  onTap: () {
                    notifier.setAssetSortMode(FolderAssetSortMode.dateDesc);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
                _SortSheetTile(
                  title: 'วันที่ถ่าย (เก่าสุด)',
                  selected: prefs.assetSortMode == FolderAssetSortMode.dateAsc,
                  onTap: () {
                    notifier.setAssetSortMode(FolderAssetSortMode.dateAsc);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
                const Divider(height: 20),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('ยุบรวมภาพใน Stack', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                  subtitle: const Text(
                    'แสดงเฉพาะภาพหน้าปกพร้อมป้ายจำนวนรูปแทนการแสดงซ้ำทุกใบ',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: prefs.collapseStacksInFolder,
                  onChanged: (val) {
                    notifier.setCollapseStacksInFolder(val);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
              ],
            ),
          ),
        );
      },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(folderTimelinePrefsProvider);
    final pathsAsync = ref.watch(folderTimelinePathsProvider);
    final multiSelectState = ref.watch(multiSelectProvider);
    final isMultiSelectEnabled = multiSelectState.isEnabled;
    final isSelectionActive = _manualSelectMode || isMultiSelectEnabled;
    final cs = context.colorScheme;

    ref.listen<bool>(
      multiSelectProvider.select((s) => s.isEnabled),
      (prev, next) {
        if (prev == true && !next) {
          if (_manualSelectMode && mounted) {
            setState(() => _manualSelectMode = false);
          }
          ref.invalidate(allStacksIndexProvider);
          ref.invalidate(folderTimelineAssetsProvider);
          ref.invalidate(folderTimelineAssetsDataProvider);
        }
      },
    );

    void exitSelectionMode() {
      ref.read(multiSelectProvider.notifier).reset();
      if (_manualSelectMode && mounted) {
        setState(() => _manualSelectMode = false);
      }
    }

    final List<FolderTimelineGroup> scrubberGroups = pathsAsync.maybeWhen(
      data: (rawPaths) {
        final allGroups = buildFolderTimelineGroups(rawPaths, prefs.folderSortMode);
        final mainFolders = extractMainFolderNames(allGroups, prefs.folderSortMode);
        final activeMainFolder =
            _selectedMainFolder != null && mainFolders.contains(_selectedMainFolder) ? _selectedMainFolder : null;
        return activeMainFolder == null
            ? allGroups
            : allGroups.where((g) => g.mainFolderName == activeMainFolder).toList();
      },
      orElse: () => const [],
    );

    return PopScope(
      canPop: !isSelectionActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isSelectionActive) {
          exitSelectionMode();
        }
      },
      child: BackButtonListener(
        onBackButtonPressed: () async {
          if (!isSelectionActive) {
            return false;
          }
          exitSelectionMode();
          return true;
        },
        child: Stack(
          children: [
            RefreshIndicator(
              onRefresh: _onRefresh,
              child: CustomScrollView(
                controller: _scrollController,
                slivers: [
                  const ImmichSliverAppBar(floating: true, pinned: true, snap: false, actions: [PhotosViewModeToggle()]),
                  if (isSelectionActive)
                    SliverToBoxAdapter(
                      child: _SelectionBannerBar(
                        selectedCount: multiSelectState.selectedAssets.length,
                        onCancel: exitSelectionMode,
                        onClear: () => ref.read(multiSelectProvider.notifier).reset(),
                      ),
                    ),
          pathsAsync.when(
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
                      Icon(Icons.folder_off_outlined, size: 48, color: cs.onSurfaceVariant),
                      const SizedBox(height: 12),
                      Text('ไม่สามารถโหลดรายการโฟลเดอร์ได้', style: context.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: () => ref.invalidate(folderTimelinePathsProvider),
                        child: const Text('ลองใหม่'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            data: (rawPaths) {
              final allGroups = buildFolderTimelineGroups(rawPaths, prefs.folderSortMode);
              if (allGroups.isEmpty) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_open_rounded, size: 52, color: cs.onSurfaceVariant),
                          const SizedBox(height: 12),
                          Text('ยังไม่พบโฟลเดอร์ในบัญชีนี้', style: context.textTheme.titleMedium),
                          const SizedBox(height: 6),
                          Text(
                            'ตรวจสอบว่าเปิดใช้งานฟีเจอร์ Folders ใน Account Settings > Features บนเซิร์ฟเวอร์ Immich แล้ว',
                            textAlign: TextAlign.center,
                            style: context.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              final mainFolders = extractMainFolderNames(allGroups, prefs.folderSortMode);
              final activeMainFolder =
                  _selectedMainFolder != null && mainFolders.contains(_selectedMainFolder) ? _selectedMainFolder : null;
              final visibleGroups = activeMainFolder == null
                  ? allGroups
                  : allGroups.where((g) => g.mainFolderName == activeMainFolder).toList();

              return SliverMainAxisGroup(
                slivers: [
                  // Single Clean Control Bar
                  SliverToBoxAdapter(
                    child: _ControlBar(
                      mainFolderCount: mainFolders.length,
                      selectedMainFolder: activeMainFolder,
                      isPickerOpen: _isPickerOpen,
                      allCollapsed: _allCollapsed,
                      isSelectionActive: isSelectionActive,
                      sortLabel: _assetSortLabel(prefs.assetSortMode),
                      displayMode: prefs.displayMode,
                      onTogglePicker: () => setState(() => _isPickerOpen = !_isPickerOpen),
                      onClearMainFolder: () => setState(() {
                        _selectedMainFolder = null;
                        _isPickerOpen = false;
                      }),
                      onToggleCollapseAll: _toggleCollapseAll,
                      onToggleSelectMode: () {
                        if (isSelectionActive) {
                          exitSelectionMode();
                        } else {
                          setState(() => _manualSelectMode = true);
                        }
                      },
                      onTapSort: () => _showSortBottomSheet(context, prefs),
                      onChangeDisplayMode: (m) => ref.read(folderTimelinePrefsProvider.notifier).setDisplayMode(m),
                    ),
                  ),

                  // Expandable Main Folder Picker Drawer (only when tapped)
                  if (_isPickerOpen)
                    SliverToBoxAdapter(
                      child: _MainFolderPickerDrawer(
                        mainFolders: mainFolders,
                        selectedMainFolder: activeMainFolder,
                        searchController: _searchController,
                        searchQuery: _searchQuery,
                        onSearchChanged: (q) => setState(() => _searchQuery = q),
                        onSelectMainFolder: (name) {
                          setState(() {
                            _selectedMainFolder = name;
                            _isPickerOpen = false;
                            _searchController.clear();
                            _searchQuery = '';
                          });
                        },
                      ),
                    ),

                  // Folder Accordion Sections
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(12, 10, 12, isMultiSelectEnabled ? 180 : 24),
                    sliver: SliverList.separated(
                      itemCount: visibleGroups.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final group = visibleGroups[index];
                        final expanded = _isExpanded(group.originalPath);
                        return _FolderAccordionCard(
                          key: ValueKey(group.originalPath),
                          group: group,
                          expanded: expanded,
                          isSelectionActive: isSelectionActive,
                          collapseStacks: prefs.collapseStacksInFolder,
                          assetSortMode: prefs.assetSortMode,
                          displayMode: prefs.displayMode,
                          onToggleExpanded: () => _toggleFolder(group.originalPath),
                          onEnterSelectMode: () {
                            if (!_manualSelectMode) {
                              setState(() => _manualSelectMode = true);
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
            ),
            if (scrubberGroups.isNotEmpty && !isMultiSelectEnabled)
              Positioned.fill(
                child: _FolderScrollbarOverlay(
                  controller: _scrollController,
                  groups: scrubberGroups,
                ),
              ),
            if (isMultiSelectEnabled)
              const Positioned.fill(
                child: GeneralBottomSheet(minChildSize: 0.23),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectionBannerBar extends StatelessWidget {
  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback onClear;

  const _SelectionBannerBar({
    required this.selectedCount,
    required this.onCancel,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.35),
        border: Border(bottom: BorderSide(color: cs.primary.withValues(alpha: 0.4))),
      ),
      child: Row(
        children: [
          _SmallActionPill(
            icon: Icons.close_rounded,
            label: 'ยกเลิก',
            onTap: onCancel,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              selectedCount > 0 ? 'เลือกแล้ว $selectedCount รูป' : 'แตะที่รูปเพื่อเลือกหลายรายการ',
              style: context.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (selectedCount > 0)
            TextButton(
              onPressed: onClear,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              child: const Text('ล้างที่เลือก'),
            ),
        ],
      ),
    );
  }
}

class _ControlBar extends StatelessWidget {
  final int mainFolderCount;
  final String? selectedMainFolder;
  final bool isPickerOpen;
  final bool allCollapsed;
  final bool isSelectionActive;
  final String sortLabel;
  final FolderAssetDisplayMode displayMode;
  final VoidCallback onTogglePicker;
  final VoidCallback onClearMainFolder;
  final VoidCallback onToggleCollapseAll;
  final VoidCallback onToggleSelectMode;
  final VoidCallback onTapSort;
  final ValueChanged<FolderAssetDisplayMode> onChangeDisplayMode;

  const _ControlBar({
    required this.mainFolderCount,
    required this.selectedMainFolder,
    required this.isPickerOpen,
    required this.allCollapsed,
    required this.isSelectionActive,
    required this.sortLabel,
    required this.displayMode,
    required this.onTogglePicker,
    required this.onClearMainFolder,
    required this.onToggleCollapseAll,
    required this.onToggleSelectMode,
    required this.onTapSort,
    required this.onChangeDisplayMode,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final pickerText = selectedMainFolder ?? 'ทุกโฟลเดอร์ ($mainFolderCount)';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          // Left group: Main Folder dropdown + clear + Collapse/Expand All
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onTogglePicker,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.folder_rounded, size: 16, color: cs.onPrimaryContainer),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(
                            pickerText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          isPickerOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: cs.onPrimaryContainer,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (selectedMainFolder != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'แสดงทุกโฟลเดอร์',
                  onPressed: onClearMainFolder,
                  icon: Icon(Icons.close_rounded, size: 18, color: cs.onSurfaceVariant),
                ),
              ],
              const SizedBox(width: 6),
              _SmallActionPill(
                icon: allCollapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded,
                label: allCollapsed ? 'กางทั้งหมด' : 'ย่อทั้งหมด',
                onTap: onToggleCollapseAll,
              ),
              const SizedBox(width: 6),
              DuplicatesEntryButton(
                folderFilter: selectedMainFolder,
                compact: true,
              ),
              const SizedBox(width: 4),
              _SmallActionPill(
                icon: isSelectionActive ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                label: isSelectionActive ? 'เสร็จสิ้น' : 'เลือก',
                highlighted: isSelectionActive,
                onTap: onToggleSelectMode,
              ),
            ],
          ),

          // Right group: Sort button + 3-way View Mode switcher
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SmallActionPill(
                icon: Icons.swap_vert_rounded,
                label: sortLabel,
                trailing: Icons.arrow_drop_down_rounded,
                highlighted: true,
                onTap: onTapSort,
              ),
              const SizedBox(width: 6),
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
                    _ViewModeIconBtn(
                      icon: Icons.grid_view_rounded,
                      tooltip: 'ตารางรูป',
                      selected: displayMode == FolderAssetDisplayMode.grid,
                      onTap: () => onChangeDisplayMode(FolderAssetDisplayMode.grid),
                    ),
                    _ViewModeIconBtn(
                      icon: Icons.view_module_rounded,
                      tooltip: 'ตาราง + ชื่อไฟล์',
                      selected: displayMode == FolderAssetDisplayMode.gridWithName,
                      onTap: () => onChangeDisplayMode(FolderAssetDisplayMode.gridWithName),
                    ),
                    _ViewModeIconBtn(
                      icon: Icons.view_list_rounded,
                      tooltip: 'รายการ',
                      selected: displayMode == FolderAssetDisplayMode.list,
                      onTap: () => onChangeDisplayMode(FolderAssetDisplayMode.list),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SmallActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final IconData? trailing;
  final bool highlighted;
  final VoidCallback onTap;

  const _SmallActionPill({
    required this.icon,
    required this.label,
    this.trailing,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Material(
      color: highlighted ? cs.secondaryContainer : cs.surfaceContainerHighest.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: highlighted ? cs.onSecondaryContainer : cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: highlighted ? cs.onSecondaryContainer : cs.onSurface,
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 2),
                Icon(trailing, size: 16, color: highlighted ? cs.onSecondaryContainer : cs.onSurfaceVariant),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewModeIconBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  const _ViewModeIconBtn({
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
      child: Material(
        color: selected ? cs.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Icon(icon, size: 16, color: selected ? cs.onPrimary : cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

class _MainFolderPickerDrawer extends StatelessWidget {
  final List<String> mainFolders;
  final String? selectedMainFolder;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String?> onSelectMainFolder;

  const _MainFolderPickerDrawer({
    required this.mainFolders,
    required this.selectedMainFolder,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
    required this.onSelectMainFolder,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final q = searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? mainFolders
        : mainFolders.where((name) => name.toLowerCase().contains(q)).toList();

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: cs.primary.withValues(alpha: 0.45), width: 1.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (mainFolders.length > 8) ...[
            SizedBox(
              height: 40,
              child: TextField(
                controller: searchController,
                onChanged: onSearchChanged,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'ค้นหาชื่อ Main Folder (${mainFolders.length} โฟลเดอร์)...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 16),
                          onPressed: () {
                            searchController.clear();
                            onSearchChanged('');
                          },
                        )
                      : null,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(999)),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text('ทุกโฟลเดอร์ (${mainFolders.length})'),
                    selected: selectedMainFolder == null,
                    onSelected: (_) => onSelectMainFolder(null),
                    visualDensity: VisualDensity.compact,
                  ),
                  ...filtered.map(
                    (name) => ChoiceChip(
                      label: Text(name),
                      selected: selectedMainFolder == name,
                      onSelected: (_) => onSelectMainFolder(name),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'ไม่พบ Main Folder ที่ตรงกับ "$searchQuery"',
                        style: context.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderAccordionCard extends ConsumerWidget {
  final FolderTimelineGroup group;
  final bool expanded;
  final bool isSelectionActive;
  final bool collapseStacks;
  final FolderAssetSortMode assetSortMode;
  final FolderAssetDisplayMode displayMode;
  final VoidCallback onToggleExpanded;
  final VoidCallback onEnterSelectMode;

  const _FolderAccordionCard({
    super.key,
    required this.group,
    required this.expanded,
    required this.isSelectionActive,
    required this.collapseStacks,
    required this.assetSortMode,
    required this.displayMode,
    required this.onToggleExpanded,
    required this.onEnterSelectMode,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = context.colorScheme;
    final assetsAsync = expanded ? ref.watch(folderTimelineAssetsDataProvider(group.originalPath)) : null;
    final assetsData = assetsAsync?.valueOrNull;
    final loadedAssets = assetsData == null
        ? null
        : (collapseStacks
              ? collapseFolderStackedAssets(sortFolderAssets(assetsData.assets, assetSortMode), assetsData)
              : sortFolderAssets(assetsData.assets, assetSortMode));
    final loadedCount = loadedAssets?.length;
    final selectedAssets = ref.watch(multiSelectProvider.select((s) => s.selectedAssets));
    final allFolderSelected = loadedAssets != null &&
        loadedAssets.isNotEmpty &&
        loadedAssets.every((a) => selectedAssets.contains(a));

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggleExpanded,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    expanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
                    size: 20,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.folder_rounded, size: 17, color: cs.onPrimaryContainer),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (group.fullPath != '/${group.displayName}')
                          Text(
                            group.fullPath,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (isSelectionActive && loadedAssets != null && loadedAssets.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    _SmallActionPill(
                      icon: allFolderSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
                      label: allFolderSelected ? 'ยกเลิกโฟลเดอร์' : 'เลือกทั้งโฟลเดอร์',
                      highlighted: allFolderSelected,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        ref.read(multiSelectProvider.notifier).toggleBucketSelectionByAssets(loadedAssets);
                      },
                    ),
                  ] else if (loadedCount != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$loadedCount รายการ',
                        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (expanded && assetsAsync != null)
            assetsAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2))),
              ),
              error: (_, _) => Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Row(
                  children: [
                    Text(
                      'โหลดรูปในโฟลเดอร์นี้ไม่สำเร็จ',
                      style: context.textTheme.bodySmall?.copyWith(color: cs.error),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => ref.invalidate(folderTimelineAssetsProvider(group.originalPath)),
                      child: const Text('ลองใหม่'),
                    ),
                  ],
                ),
              ),
              data: (data) {
                if (data.assets.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Text(
                      'ไม่มีรูปภาพในโฟลเดอร์นี้โดยตรง',
                      style: context.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  );
                }

                final sorted = sortFolderAssets(data.assets, assetSortMode);
                final visible = collapseStacks ? collapseFolderStackedAssets(sorted, data) : sorted;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  child: _FolderAssetsGridOrList(
                    assets: visible,
                    stackCounts: collapseStacks ? data.stackCounts : const {},
                    displayMode: displayMode,
                    isSelectionActive: isSelectionActive,
                    onEnterSelectMode: onEnterSelectMode,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _FolderAssetsGridOrList extends ConsumerWidget {
  final List<RemoteAssetExif> assets;
  final Map<String, int> stackCounts;
  final FolderAssetDisplayMode displayMode;
  final bool isSelectionActive;
  final VoidCallback onEnterSelectMode;

  const _FolderAssetsGridOrList({
    required this.assets,
    required this.stackCounts,
    required this.displayMode,
    required this.isSelectionActive,
    required this.onEnterSelectMode,
  });

  void _openAsset(BuildContext context, WidgetRef ref, int index) {
    final asset = assets[index];
    if (ref.read(stackSortProvider).openStackAsFolder && asset.stackId != null) {
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => StackFolderPage(rootAsset: asset),
          ),
        ),
      );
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

  void _toggleSelection(WidgetRef ref, RemoteAssetExif asset) {
    unawaited(HapticFeedback.selectionClick());
    onEnterSelectMode();
    ref.read(multiSelectProvider.notifier).toggleAssetSelection(asset);
  }

  Widget _buildSelectionOverlay(BuildContext context, bool isSelected) {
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

  Widget _buildStackCountBadge(RemoteAssetExif asset) {
    final stackId = asset.stackId;
    if (stackId == null) {
      return const SizedBox.shrink();
    }
    final count = stackCounts[stackId];
    if (count == null || count < 2) {
      return const SizedBox.shrink();
    }
    return Positioned(
      top: 4,
      right: 4,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        decoration: BoxDecoration(
          color: const Color(0xDD141020),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xAAD8B4FE)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.layers_rounded, size: 10, color: Color(0xFFD8B4FE)),
            const SizedBox(width: 2),
            Text(
              '$count',
              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFFD8B4FE)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = context.colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final selectedAssets = ref.watch(multiSelectProvider.select((s) => s.selectedAssets));

    if (displayMode == FolderAssetDisplayMode.list) {
      return Column(
        children: List.generate(assets.length, (index) {
          final asset = assets[index];
          final isSelected = selectedAssets.contains(asset);
          final sizeStr = asset.exifInfo.fileSize != null ? '${formatBytes(asset.exifInfo.fileSize ?? 0)} • ' : '';
          final dateStr = DateFormat.yMMMd(resolvedDateTimeLocale()).format(asset.createdAt.toLocal());
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: isSelected ? cs.primaryContainer.withValues(alpha: 0.35) : cs.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: isSelected ? BorderSide(color: cs.primary, width: 1.6) : BorderSide.none,
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => isSelectionActive ? _toggleSelection(ref, asset) : _openAsset(context, ref, index),
                onLongPress: () => _toggleSelection(ref, asset),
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
                              _buildStackCountBadge(asset),
                              _buildSelectionOverlay(context, isSelected),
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
                              '$sizeStr$dateStr',
                              style: context.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      );
    }

    if (displayMode == FolderAssetDisplayMode.gridWithName) {
      final crossAxisCount = width >= 900
          ? 6
          : width >= 650
          ? 4
          : 3;
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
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
              onTap: () => isSelectionActive ? _toggleSelection(ref, asset) : _openAsset(context, ref, index),
              onLongPress: () => _toggleSelection(ref, asset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ThumbnailTile(asset, lockSelection: true),
                        _buildStackCountBadge(asset),
                        _buildSelectionOverlay(context, isSelected),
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
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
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
          onTap: () => isSelectionActive ? _toggleSelection(ref, asset) : _openAsset(context, ref, index),
          onLongPress: () => _toggleSelection(ref, asset),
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
                _buildStackCountBadge(asset),
                _buildSelectionOverlay(context, isSelected),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SortSheetTile extends StatelessWidget {
  final String title;
  final bool selected;
  final VoidCallback onTap;

  const _SortSheetTile({required this.title, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      tileColor: selected ? cs.primaryContainer.withValues(alpha: 0.5) : null,
      title: Text(
        title,
        style: TextStyle(fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
      ),
      trailing: selected ? Icon(Icons.check_rounded, color: cs.primary, size: 20) : null,
      onTap: onTap,
    );
  }
}

/// Timeline-style right-side draggable scrollbar / scrubber for Folder mode.
/// Appears while scrolling, fades out after inactivity, and shows a floating
/// folder name pill with index while dragging.
class _FolderScrollbarOverlay extends StatefulWidget {
  final ScrollController controller;
  final List<FolderTimelineGroup> groups;

  const _FolderScrollbarOverlay({required this.controller, required this.groups});

  @override
  State<_FolderScrollbarOverlay> createState() => _FolderScrollbarOverlayState();
}

class _FolderScrollbarOverlayState extends State<_FolderScrollbarOverlay> {
  static const double _thumbHeight = 46.0;
  static const double _thumbWidth = 36.0;
  static const Duration _fadeDelay = Duration(milliseconds: 1600);

  double _fraction = 0.0;
  bool _canScroll = false;
  bool _isVisible = false;
  bool _isDragging = false;
  int _lastHapticIndex = -1;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScrollChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncMetrics(showThumb: false));
  }

  @override
  void didUpdateWidget(covariant _FolderScrollbarOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScrollChanged);
      widget.controller.addListener(_onScrollChanged);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncMetrics(showThumb: false));
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScrollChanged);
    _hideTimer?.cancel();
    super.dispose();
  }

  void _onScrollChanged() {
    _syncMetrics(showThumb: true);
  }

  void _syncMetrics({required bool showThumb}) {
    if (!mounted || !widget.controller.hasClients) {
      return;
    }
    final position = widget.controller.position;
    final maxExtent = position.maxScrollExtent;
    final canScroll = maxExtent > 24.0;
    final fraction = canScroll ? (position.pixels / maxExtent).clamp(0.0, 1.0) : 0.0;

    if (showThumb && canScroll) {
      _scheduleHide();
    }

    if (canScroll != _canScroll || (fraction - _fraction).abs() > 0.001 || (showThumb && canScroll && !_isVisible)) {
      setState(() {
        _canScroll = canScroll;
        _fraction = fraction;
        if (showThumb && canScroll) {
          _isVisible = true;
        }
      });
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_isDragging) {
      return;
    }
    _hideTimer = Timer(_fadeDelay, () {
      if (mounted && !_isDragging) {
        setState(() => _isVisible = false);
      }
    });
  }

  void _handleDragStart(DragStartDetails details) {
    _hideTimer?.cancel();
    setState(() {
      _isDragging = true;
      _isVisible = true;
    });
  }

  void _handleDragUpdate(DragUpdateDetails details, double trackHeight) {
    if (!widget.controller.hasClients || trackHeight <= 0) {
      return;
    }
    final maxExtent = widget.controller.position.maxScrollExtent;
    if (maxExtent <= 0) {
      return;
    }

    final nextFraction = (_fraction + details.delta.dy / trackHeight).clamp(0.0, 1.0);
    widget.controller.jumpTo(nextFraction * maxExtent);

    final activeIdx = _activeFolderIndex(nextFraction);
    if (activeIdx != _lastHapticIndex) {
      _lastHapticIndex = activeIdx;
      unawaited(HapticFeedback.selectionClick());
    }

    setState(() => _fraction = nextFraction);
  }

  void _handleDragEnd() {
    setState(() => _isDragging = false);
    _scheduleHide();
  }

  int _activeFolderIndex(double fraction) {
    if (widget.groups.isEmpty) {
      return 0;
    }
    return (fraction * (widget.groups.length - 1)).round().clamp(0, widget.groups.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    if (!_canScroll || widget.groups.isEmpty) {
      return const SizedBox.shrink();
    }

    final cs = context.colorScheme;
    final topPadding = MediaQuery.paddingOf(context).top + 116.0;
    const bottomPadding = 24.0;
    final activeIdx = _activeFolderIndex(_fraction);
    final activeGroup = widget.groups[activeIdx];
    final thumbBg = context.isDarkTheme ? cs.primaryContainer : cs.primary;
    final thumbFg = context.isDarkTheme ? cs.onPrimaryContainer : cs.onPrimary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final usableHeight = (constraints.maxHeight - topPadding - bottomPadding - _thumbHeight).clamp(
          1.0,
          double.infinity,
        );
        final thumbTop = topPadding + usableHeight * _fraction;

        return Stack(
          children: [
            // Subtle right-edge track
            Positioned(
              top: topPadding,
              bottom: bottomPadding,
              right: 6,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _isVisible ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 220),
                  child: Container(
                    width: 4,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
            ),

            // Draggable Thumb + Floating Folder Name Pill
            Positioned(
              top: thumbTop,
              right: 0,
              child: AnimatedOpacity(
                opacity: _isVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                child: IgnorePointer(
                  ignoring: !_isVisible,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (_isDragging)
                        IgnorePointer(
                          child: Container(
                            margin: const EdgeInsets.only(right: 10),
                            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.65),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: thumbBg,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.folder_rounded, size: 15, color: thumbFg),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    activeGroup.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: thumbFg,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '${activeIdx + 1} / ${widget.groups.length}',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w500,
                                      color: thumbFg,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: _handleDragStart,
                        onVerticalDragUpdate: (d) => _handleDragUpdate(d, usableHeight),
                        onVerticalDragEnd: (_) => _handleDragEnd(),
                        onVerticalDragCancel: _handleDragEnd,
                        child: Container(
                          width: _thumbWidth,
                          height: _thumbHeight,
                          decoration: BoxDecoration(
                            color: thumbBg,
                            borderRadius: const BorderRadius.horizontal(left: Radius.circular(23)),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                blurRadius: 6,
                                offset: const Offset(-1, 2),
                              ),
                            ],
                          ),
                          child: Icon(Icons.unfold_more_rounded, size: 20, color: thumbFg),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
