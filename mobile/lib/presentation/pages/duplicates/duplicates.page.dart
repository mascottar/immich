import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/presentation/pages/duplicates/duplicates.provider.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:openapi/api.dart';

/// Compact AppBar action button showing live duplicate group count.
class DuplicatesEntryButton extends ConsumerWidget {
  final String? folderFilter;
  final bool compact;

  const DuplicatesEntryButton({
    super.key,
    this.folderFilter,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groupsAsync = ref.watch(duplicatesProvider);
    final count = groupsAsync.maybeWhen(
      data: (groups) {
        if (folderFilter == null || folderFilter!.trim().isEmpty) {
          return groups.length;
        }
        return groups.where((g) => g.matchesFolder(folderFilter)).length;
      },
      orElse: () => 0,
    );

    final cs = Theme.of(context).colorScheme;
    final hasDuplicates = count > 0;

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Material(
        color: hasDuplicates
            ? Colors.amber.withValues(alpha: 0.16)
            : cs.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () => unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DuplicatesPage(initialFolderFilter: folderFilter),
              ),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.filter_none_rounded,
                  size: 15,
                  color: hasDuplicates ? Colors.amber.shade400 : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Text(
                  folderFilter != null && folderFilter!.isNotEmpty ? 'ภาพซ้ำในโฟลเดอร์' : 'ภาพซ้ำ',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: hasDuplicates ? Colors.amber.shade300 : cs.onSurfaceVariant,
                  ),
                ),
                if (hasDuplicates) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade400,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$count',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DuplicatesPage extends ConsumerStatefulWidget {
  final String? initialFolderFilter;

  const DuplicatesPage({super.key, this.initialFolderFilter});

  @override
  ConsumerState<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends ConsumerState<DuplicatesPage> {
  DuplicateScopeFilter _scopeFilter = DuplicateScopeFilter.all;
  DuplicateMediaFilter _mediaFilter = DuplicateMediaFilter.all;
  DuplicateKeepRule _keepRule = DuplicateKeepRule.serverSuggested;
  String? _folderFilter;

  /// Manual per-group keep selection overrides: duplicateId -> set of kept assetIds.
  final Map<String, Set<String>> _manualKeepByGroup = {};
  final Set<String> _busyGroupIds = {};
  bool _isBulkBusy = false;

  @override
  void initState() {
    super.initState();
    _folderFilter = widget.initialFolderFilter;
    if (_folderFilter != null && _folderFilter!.trim().isNotEmpty) {
      _keepRule = DuplicateKeepRule.preferFolder;
    }
  }

  Set<String> _effectiveKeepIds(DuplicateGroupItem group) {
    final manual = _manualKeepByGroup[group.duplicateId];
    if (manual != null) {
      return manual;
    }
    return group.computeRecommendedKeepIds(_keepRule, preferredFolder: _folderFilter);
  }

  void _toggleKeepAsset(DuplicateGroupItem group, String assetId) {
    final current = Set<String>.of(_effectiveKeepIds(group));
    if (current.contains(assetId)) {
      if (current.length <= 1) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ต้องเลือกเก็บไว้อย่างน้อย 1 ภาพ')),
        );
        return;
      }
      current.remove(assetId);
    } else {
      current.add(assetId);
    }
    setState(() {
      _manualKeepByGroup[group.duplicateId] = current;
    });
  }

  Future<void> _resolveSingle(DuplicateGroupItem group) async {
    if (_busyGroupIds.contains(group.duplicateId)) {
      return;
    }
    final keepIds = _effectiveKeepIds(group).toList(growable: false);
    final trashIds = group.assets.where((a) => !keepIds.contains(a.id)).map((a) => a.id).toList(growable: false);

    setState(() => _busyGroupIds.add(group.duplicateId));
    try {
      await ref.read(duplicatesProvider.notifier).resolveGroup(
            duplicateId: group.duplicateId,
            keepIds: keepIds,
            trashIds: trashIds,
          );
      _manualKeepByGroup.remove(group.duplicateId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              trashIds.isEmpty
                  ? 'เก็บไว้ทั้งหมดแล้ว'
                  : 'เก็บ ${keepIds.length} รูป และย้าย ${trashIds.length} รูปลงถังขยะแล้ว',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('จัดการภาพซ้ำไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busyGroupIds.remove(group.duplicateId));
      }
    }
  }

  Future<void> _stackSingle(DuplicateGroupItem group) async {
    if (_busyGroupIds.contains(group.duplicateId)) {
      return;
    }
    final keepIds = _effectiveKeepIds(group);
    final ordered = [
      ...group.assets.where((a) => keepIds.contains(a.id)).map((a) => a.id),
      ...group.assets.where((a) => !keepIds.contains(a.id)).map((a) => a.id),
    ];

    setState(() => _busyGroupIds.add(group.duplicateId));
    try {
      await ref.read(duplicatesProvider.notifier).stackGroup(
            duplicateId: group.duplicateId,
            orderedAssetIds: ordered,
          );
      _manualKeepByGroup.remove(group.duplicateId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ซ้อน ${ordered.length} รูปเป็น Stack เรียบร้อยแล้ว')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('สร้าง Stack ไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busyGroupIds.remove(group.duplicateId));
      }
    }
  }

  Future<void> _dismissSingle(DuplicateGroupItem group) async {
    if (_busyGroupIds.contains(group.duplicateId)) {
      return;
    }
    setState(() => _busyGroupIds.add(group.duplicateId));
    try {
      await ref.read(duplicatesProvider.notifier).dismissGroup(group.duplicateId);
      _manualKeepByGroup.remove(group.duplicateId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('เก็บไว้ทั้งหมดและซ่อนจากรายการภาพซ้ำแล้ว')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ดำเนินการไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busyGroupIds.remove(group.duplicateId));
      }
    }
  }

  Future<void> _resolveAllVisible(List<DuplicateGroupItem> visibleGroups) async {
    if (_isBulkBusy || visibleGroups.isEmpty) {
      return;
    }

    int totalTrashCount = 0;
    int totalTrashBytes = 0;
    final resolveDtos = <DuplicateResolveGroupDto>[];

    for (final group in visibleGroups) {
      final keepIds = _effectiveKeepIds(group);
      final trashIds = group.assets.where((a) => !keepIds.contains(a.id)).map((a) => a.id).toList();
      if (trashIds.isEmpty) {
        continue;
      }
      totalTrashCount += trashIds.length;
      totalTrashBytes += group.estimatedTrashBytes(keepIds);
      resolveDtos.add(
        DuplicateResolveGroupDto(
          duplicateId: group.duplicateId,
          keepAssetIds: keepIds.toList(growable: false),
          trashAssetIds: trashIds,
        ),
      );
    }

    if (resolveDtos.isEmpty) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ยืนยันจัดการภาพซ้ำทั้งหมด'),
        content: Text(
          'จะจัดการ ${resolveDtos.length} กลุ่ม โดยย้ายภาพซ้ำ $totalTrashCount ไฟล์ลงถังขยะ '
          '(ประหยัดพื้นที่ประมาณ ${formatBytesCompact(totalTrashBytes)})\n\n'
          'สามารถกู้คืนจากถังขยะได้ภายหลัง',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('ยกเลิก'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('ยืนยันย้ายลงถังขยะ'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _isBulkBusy = true);
    try {
      await ref.read(duplicatesProvider.notifier).resolveGroups(resolveDtos);
      for (final dto in resolveDtos) {
        _manualKeepByGroup.remove(dto.duplicateId);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'จัดการแล้ว ${resolveDtos.length} กลุ่ม (ย้าย $totalTrashCount ไฟล์ลงถังขยะ • ~${formatBytesCompact(totalTrashBytes)})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('จัดการทั้งหมดไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isBulkBusy = false);
      }
    }
  }

  Future<void> _openQuickCompare(DuplicateGroupItem group, int initialIndex) async {
    final result = await Navigator.of(context).push<_CompareActionResult>(
      MaterialPageRoute<_CompareActionResult>(
        builder: (_) => _QuickComparePage(
          group: group,
          initialKeepIds: _effectiveKeepIds(group),
          initialIndex: initialIndex,
        ),
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    setState(() {
      _manualKeepByGroup[group.duplicateId] = result.keepIds;
    });
    if (result.action == _CompareAction.resolve) {
      await _resolveSingle(group);
    } else if (result.action == _CompareAction.stack) {
      await _stackSingle(group);
    }
  }

  @override
  Widget build(BuildContext context) {
    final groupsAsync = ref.watch(duplicatesProvider);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('จัดการภาพซ้ำ'),
        actions: [
          PopupMenuButton<DuplicateKeepRule>(
            tooltip: 'กฎเลือกเก็บอัตโนมัติ',
            initialValue: _keepRule,
            onSelected: (rule) {
              setState(() {
                _keepRule = rule;
                _manualKeepByGroup.clear();
              });
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: DuplicateKeepRule.serverSuggested,
                child: Text('กฎเก็บ: เซิร์ฟเวอร์แนะนำ (คุณภาพสูงสุด)'),
              ),
              PopupMenuItem(
                value: DuplicateKeepRule.preferFolder,
                enabled: _folderFilter != null && _folderFilter!.isNotEmpty,
                child: Text(
                  _folderFilter != null && _folderFilter!.isNotEmpty
                      ? 'กฎเก็บ: เก็บใบในโฟลเดอร์ "$_folderFilter"'
                      : 'กฎเก็บ: เก็บในโฟลเดอร์หลัก (เปิดจากหน้าโฟลเดอร์)',
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.auto_fix_high_rounded, size: 17, color: cs.primary),
                  const SizedBox(width: 4),
                  Text(
                    _keepRule == DuplicateKeepRule.preferFolder ? 'เก็บในโฟลเดอร์' : 'แนะนำอัตโนมัติ',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.primary),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'รีเฟรช',
            onPressed: () => unawaited(ref.read(duplicatesProvider.notifier).refresh()),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: groupsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, size: 48, color: cs.error),
                const SizedBox(height: 12),
                Text('โหลดรายการภาพซ้ำไม่สำเร็จ\n$err', textAlign: TextAlign.center),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () => unawaited(ref.read(duplicatesProvider.notifier).refresh()),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('ลองใหม่'),
                ),
              ],
            ),
          ),
        ),
        data: (allGroups) {
          final folderScoped = allGroups.where((g) => g.matchesFolder(_folderFilter)).toList(growable: false);
          final sameFolderCount = folderScoped.where((g) => !g.isCrossFolder).length;
          final crossFolderCount = folderScoped.where((g) => g.isCrossFolder).length;

          final visibleGroups = folderScoped
              .where((g) => g.matchesScope(_scopeFilter) && g.matchesMedia(_mediaFilter))
              .toList(growable: false);

          return Column(
            children: [
              // Filter bar
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                decoration: BoxDecoration(
                  color: cs.surface,
                  border: Border(bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
                ),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_folderFilter != null && _folderFilter!.isNotEmpty)
                      InputChip(
                        avatar: const Icon(Icons.folder_rounded, size: 16),
                        label: Text('โฟลเดอร์: $_folderFilter', style: const TextStyle(fontSize: 12)),
                        onDeleted: () {
                          setState(() {
                            _folderFilter = null;
                            if (_keepRule == DuplicateKeepRule.preferFolder) {
                              _keepRule = DuplicateKeepRule.serverSuggested;
                            }
                          });
                        },
                      ),
                    ChoiceChip(
                      label: Text('ทั้งหมด (${folderScoped.length})', style: const TextStyle(fontSize: 12)),
                      selected: _scopeFilter == DuplicateScopeFilter.all,
                      onSelected: (_) => setState(() => _scopeFilter = DuplicateScopeFilter.all),
                    ),
                    ChoiceChip(
                      label: Text('ในโฟลเดอร์ ($sameFolderCount)', style: const TextStyle(fontSize: 12)),
                      selected: _scopeFilter == DuplicateScopeFilter.sameFolder,
                      onSelected: (_) => setState(() => _scopeFilter = DuplicateScopeFilter.sameFolder),
                    ),
                    ChoiceChip(
                      label: Text('ข้ามโฟลเดอร์ ($crossFolderCount)', style: const TextStyle(fontSize: 12)),
                      selected: _scopeFilter == DuplicateScopeFilter.crossFolder,
                      onSelected: (_) => setState(() => _scopeFilter = DuplicateScopeFilter.crossFolder),
                    ),
                    ChoiceChip(
                      label: const Text('รูปภาพ', style: TextStyle(fontSize: 12)),
                      selected: _mediaFilter == DuplicateMediaFilter.image,
                      onSelected: (sel) => setState(
                        () => _mediaFilter = sel ? DuplicateMediaFilter.image : DuplicateMediaFilter.all,
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('วิดีโอ', style: TextStyle(fontSize: 12)),
                      selected: _mediaFilter == DuplicateMediaFilter.video,
                      onSelected: (sel) => setState(
                        () => _mediaFilter = sel ? DuplicateMediaFilter.video : DuplicateMediaFilter.all,
                      ),
                    ),
                  ],
                ),
              ),

              // Groups list
              Expanded(
                child: visibleGroups.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle_outline_rounded, size: 56, color: Colors.green.shade400),
                              const SizedBox(height: 12),
                              Text(
                                allGroups.isEmpty
                                    ? 'ไม่พบภาพซ้ำในบัญชีนี้'
                                    : 'ไม่พบภาพซ้ำที่ตรงกับตัวกรองที่เลือก',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              if (_folderFilter != null) ...[
                                const SizedBox(height: 10),
                                OutlinedButton(
                                  onPressed: () => setState(() => _folderFilter = null),
                                  child: const Text('ดูภาพซ้ำทั้งหมดในบัญชี'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () => ref.read(duplicatesProvider.notifier).refresh(),
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
                          itemCount: visibleGroups.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 12),
                          itemBuilder: (context, index) {
                            final group = visibleGroups[index];
                            final keepIds = _effectiveKeepIds(group);
                            final isBusy = _busyGroupIds.contains(group.duplicateId) || _isBulkBusy;
                            return _DuplicateGroupCard(
                              index: index + 1,
                              group: group,
                              keepIds: keepIds,
                              isBusy: isBusy,
                              onToggleKeep: (assetId) => _toggleKeepAsset(group, assetId),
                              onTapCompare: (assetIdx) => unawaited(_openQuickCompare(group, assetIdx)),
                              onResolve: () => unawaited(_resolveSingle(group)),
                              onStack: () => unawaited(_stackSingle(group)),
                              onDismiss: () => unawaited(_dismissSingle(group)),
                            );
                          },
                        ),
                      ),
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: groupsAsync.maybeWhen(
        data: (allGroups) {
          final visibleGroups = allGroups
              .where(
                (g) =>
                    g.matchesFolder(_folderFilter) &&
                    g.matchesScope(_scopeFilter) &&
                    g.matchesMedia(_mediaFilter),
              )
              .toList(growable: false);
          if (visibleGroups.isEmpty) {
            return null;
          }
          int totalTrashFiles = 0;
          int totalTrashBytes = 0;
          for (final g in visibleGroups) {
            final keep = _effectiveKeepIds(g);
            totalTrashFiles += g.assets.where((a) => !keep.contains(a.id)).length;
            totalTrashBytes += g.estimatedTrashBytes(keep);
          }
          if (totalTrashFiles == 0) {
            return null;
          }
          return SafeArea(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: BoxDecoration(
                color: cs.surface,
                border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
              ),
              child: FilledButton.icon(
                onPressed: _isBulkBusy ? null : () => unawaited(_resolveAllVisible(visibleGroups)),
                icon: _isBulkBusy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cleaning_services_rounded, size: 18),
                label: Text(
                  'จัดการทั้งหมด (${visibleGroups.length} กลุ่ม) • ลบ $totalTrashFiles รูป • ประหยัด ~${formatBytesCompact(totalTrashBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          );
        },
        orElse: () => null,
      ),
    );
  }
}

class _DuplicateGroupCard extends StatelessWidget {
  final int index;
  final DuplicateGroupItem group;
  final Set<String> keepIds;
  final bool isBusy;
  final ValueChanged<String> onToggleKeep;
  final ValueChanged<int> onTapCompare;
  final VoidCallback onResolve;
  final VoidCallback onStack;
  final VoidCallback onDismiss;

  const _DuplicateGroupCard({
    required this.index,
    required this.group,
    required this.keepIds,
    required this.isBusy,
    required this.onToggleKeep,
    required this.onTapCompare,
    required this.onResolve,
    required this.onStack,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final trashCount = group.assets.where((a) => !keepIds.contains(a.id)).length;
    final savedBytes = group.estimatedTrashBytes(keepIds);

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'กลุ่ม #$index • ${group.assets.length} ไฟล์',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: group.isCrossFolder
                        ? Colors.amber.withValues(alpha: 0.18)
                        : cs.primaryContainer.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    group.isCrossFolder ? 'ซ้ำข้ามโฟลเดอร์' : 'ซ้ำในโฟลเดอร์เดียวกัน',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: group.isCrossFolder ? Colors.amber.shade300 : cs.onPrimaryContainer,
                    ),
                  ),
                ),
                const Spacer(),
                if (savedBytes > 0)
                  Text(
                    'ประหยัด ~${formatBytesCompact(savedBytes)}',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.green.shade400),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 680 ? 3 : 2;
                final itemWidth = (constraints.maxWidth - (cols - 1) * 10) / cols;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: List.generate(group.assets.length, (i) {
                    final asset = group.assets[i];
                    final isKeep = keepIds.contains(asset.id);
                    final isSuggested = group.suggestedKeepIds.contains(asset.id);
                    return SizedBox(
                      width: itemWidth,
                      child: _DuplicateAssetTile(
                        asset: asset,
                        isKeep: isKeep,
                        isSuggested: isSuggested,
                        isCrossFolder: group.isCrossFolder,
                        onToggleKeep: () => onToggleKeep(asset.id),
                        onTapCompare: () => onTapCompare(i),
                      ),
                    );
                  }),
                );
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: isBusy ? null : onResolve,
                  icon: const Icon(Icons.check_rounded, size: 17),
                  label: Text(trashCount > 0 ? 'เก็บที่เลือก & ลบ $trashCount ใบ' : 'เก็บไว้ทั้งหมด'),
                ),
                OutlinedButton.icon(
                  onPressed: isBusy ? null : onStack,
                  icon: const Icon(Icons.layers_rounded, size: 17),
                  label: const Text('ซ้อนเป็น Stack'),
                ),
                TextButton(
                  onPressed: isBusy ? null : onDismiss,
                  child: const Text('เก็บไว้ทั้งหมด'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DuplicateAssetTile extends StatelessWidget {
  final AssetResponseDto asset;
  final bool isKeep;
  final bool isSuggested;
  final bool isCrossFolder;
  final VoidCallback onToggleKeep;
  final VoidCallback onTapCompare;

  const _DuplicateAssetTile({
    required this.asset,
    required this.isKeep,
    required this.isSuggested,
    required this.isCrossFolder,
    required this.onToggleKeep,
    required this.onTapCompare,
  });

  String _formatVideoDuration(int? durationMs) {
    if (durationMs == null || durationMs <= 0) {
      return 'VIDEO';
    }
    final totalSec = durationMs >= 1000 ? (durationMs ~/ 1000) : durationMs;
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final borderColor = isKeep ? Colors.green.shade400 : Colors.red.shade400.withValues(alpha: 0.65);

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: isKeep ? 2 : 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: onTapCompare,
            child: SizedBox(
              height: 132,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image(
                    image: RemoteImageProvider.thumbnail(
                      assetId: asset.id,
                      thumbhash: asset.thumbhash ?? '',
                    ),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      color: cs.surfaceContainerHighest,
                      alignment: Alignment.center,
                      child: const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                  Positioned(
                    top: 6,
                    left: 6,
                    child: GestureDetector(
                      onTap: onToggleKeep,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: isKeep ? Colors.green.shade700 : Colors.red.shade700,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          isKeep ? (isSuggested ? '✓ เก็บ (แนะนำ)' : '✓ เก็บไว้') : '🗑 ย้ายลงถังขยะ',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                  if (asset.type == AssetTypeEnum.VIDEO)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _formatVideoDuration(asset.duration),
                          style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  Positioned(
                    bottom: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.zoom_in_rounded, size: 12, color: Colors.white),
                          SizedBox(width: 2),
                          Text('เทียบ', style: TextStyle(fontSize: 10, color: Colors.white)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: onToggleKeep,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    asset.originalFileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        assetResolutionLabel(asset),
                        style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
                      ),
                      Text(
                        formatBytesCompact(assetFileSizeBytes(asset)),
                        style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '📁 ${shortFolderDisplay(asset.originalPath)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: isCrossFolder && !isKeep ? Colors.amber.shade300 : cs.primary,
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

enum _CompareAction { none, resolve, stack }

class _CompareActionResult {
  final Set<String> keepIds;
  final _CompareAction action;

  const _CompareActionResult({required this.keepIds, required this.action});
}

class _QuickComparePage extends StatefulWidget {
  final DuplicateGroupItem group;
  final Set<String> initialKeepIds;
  final int initialIndex;

  const _QuickComparePage({
    required this.group,
    required this.initialKeepIds,
    required this.initialIndex,
  });

  @override
  State<_QuickComparePage> createState() => _QuickComparePageState();
}

class _QuickComparePageState extends State<_QuickComparePage> {
  late Set<String> _keepIds;
  bool _sideBySide = true;
  late int _leftIndex;
  late int _rightIndex;
  late PageController _pageController;

  @override
  void initState() {
    super.initState();
    _keepIds = Set<String>.of(widget.initialKeepIds);
    _leftIndex = widget.initialIndex.clamp(0, widget.group.assets.length - 1);
    _rightIndex = (_leftIndex + 1) % widget.group.assets.length;
    _pageController = PageController(initialPage: _leftIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _toggleKeep(String assetId) {
    setState(() {
      if (_keepIds.contains(assetId)) {
        if (_keepIds.length <= 1) {
          return;
        }
        _keepIds.remove(assetId);
      } else {
        _keepIds.add(assetId);
      }
    });
  }

  Widget _buildZoomPane(AssetResponseDto asset, int index) {
    final isKeep = _keepIds.contains(asset.id);
    final previewUrl = getThumbnailUrlForRemoteId(
      asset.id,
      type: AssetMediaSize.preview,
      thumbhash: asset.thumbhash,
    );
    final exif = asset.exifInfo.orElse(null);
    final fNumber = exif?.fNumber.orElse(null);
    final iso = exif?.iso.orElse(null);
    final exifLine = [
      assetResolutionLabel(asset),
      formatBytesCompact(assetFileSizeBytes(asset)),
      if (fNumber != null) 'f/$fNumber',
      if (iso != null) 'ISO $iso',
    ].join(' • ');

    return Container(
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isKeep ? Colors.green.shade400 : Colors.red.shade400.withValues(alpha: 0.7),
          width: 2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            minScale: 1.0,
            maxScale: 5.0,
            child: Image(
              image: RemoteImageProvider(url: previewUrl),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Center(
                child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 40),
              ),
            ),
          ),
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                GestureDetector(
                  onTap: () => _toggleKeep(asset.id),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: isKeep ? Colors.green.shade700 : Colors.red.shade700,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isKeep ? '✓ เลือกเก็บ' : '🗑 ลบออก',
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${index + 1}/${widget.group.assets.length}',
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 18, 10, 8),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    asset.originalFileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    exifLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                  Text(
                    '📁 ${shortFolderDisplay(asset.originalPath)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.lightBlueAccent, fontSize: 10.5),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final assets = widget.group.assets;
    final trashCount = assets.where((a) => !_keepIds.contains(a.id)).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(
            _CompareActionResult(keepIds: _keepIds, action: _CompareAction.none),
          );
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('เทียบภาพเต็มจอ (ซูมได้)', style: TextStyle(fontSize: 15)),
          actions: [
            TextButton.icon(
              onPressed: () => setState(() => _sideBySide = !_sideBySide),
              icon: Icon(
                _sideBySide ? Icons.view_carousel_rounded : Icons.compare_rounded,
                size: 18,
                color: Colors.lightBlueAccent,
              ),
              label: Text(
                _sideBySide ? 'สลับเต็มจอ' : 'เทียบคู่',
                style: const TextStyle(color: Colors.lightBlueAccent, fontSize: 12.5),
              ),
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.all(8),
          child: _sideBySide && assets.length >= 2
              ? Row(
                  children: [
                    Expanded(child: _buildZoomPane(assets[_leftIndex], _leftIndex)),
                    const SizedBox(width: 8),
                    Expanded(child: _buildZoomPane(assets[_rightIndex], _rightIndex)),
                  ],
                )
              : PageView.builder(
                  controller: _pageController,
                  itemCount: assets.length,
                  onPageChanged: (i) => setState(() => _leftIndex = i),
                  itemBuilder: (_, i) => _buildZoomPane(assets[i], i),
                ),
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            color: const Color(0xFF12151C),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.of(context).pop(
                      _CompareActionResult(keepIds: _keepIds, action: _CompareAction.resolve),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(
                      trashCount > 0
                          ? 'ยืนยันเก็บ ${_keepIds.length} ลบ $trashCount'
                          : 'เก็บไว้ทั้งหมด',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).pop(
                    _CompareActionResult(keepIds: _keepIds, action: _CompareAction.stack),
                  ),
                  icon: const Icon(Icons.layers_rounded, size: 18),
                  label: const Text('ซ้อนเป็น Stack'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
