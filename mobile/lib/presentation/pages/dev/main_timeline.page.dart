import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/presentation/pages/duplicates/duplicates.page.dart';
import 'package:immich_mobile/presentation/widgets/feature_message/feature_message_dialog.widget.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_grouped_timeline.widget.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/folder_timeline_prefs.provider.dart';
import 'package:immich_mobile/presentation/widgets/folder_timeline/stacks_timeline.widget.dart';
import 'package:immich_mobile/presentation/widgets/memory/memory_lane.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/feature_message.provider.dart';
import 'package:immich_mobile/widgets/common/immich_sliver_app_bar.dart';

@RoutePage()
class MainTimelinePage extends ConsumerStatefulWidget {
  const MainTimelinePage({super.key});

  @override
  ConsumerState<MainTimelinePage> createState() => _MainTimelinePageState();
}

class _MainTimelinePageState extends ConsumerState<MainTimelinePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        return;
      }
      final service = ref.read(featureMessageServiceProvider);
      if (!service.shouldShow()) {
        return;
      }

      await service.markSeen();
      if (!mounted) {
        return;
      }

      await showFeatureMessageDialog(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final viewMode = ref.watch(folderTimelinePrefsProvider.select((p) => p.viewMode));
    if (viewMode == PhotosViewMode.folder) {
      return const FolderGroupedTimelineView();
    }
    if (viewMode == PhotosViewMode.stacks) {
      return const StacksTimelineView();
    }

    return const Timeline(
      appBar: ImmichSliverAppBar(
        floating: true,
        pinned: false,
        snap: false,
        actions: [DuplicatesEntryButton(), PhotosViewModeToggle()],
      ),
      topSliverWidget: SliverToBoxAdapter(child: MemoryLane()),
      showStorageIndicator: true,
    );
  }
}
