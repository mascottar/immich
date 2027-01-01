import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/stack_sort.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';

class StackChildrenNotifier extends AutoDisposeFamilyAsyncNotifier<List<RemoteAsset>, BaseAsset> {
  @override
  Future<List<RemoteAsset>> build(BaseAsset asset) async {
    if (asset is! RemoteAsset || asset.stackId == null) {
      return const [];
    }

    final sortPrefs = ref.watch(stackSortProvider);
    final raw = await ref.watch(assetServiceProvider).getStack(asset);
    return sortStackAssets(raw, sortPrefs);
  }
}

final stackChildrenNotifier = AsyncNotifierProvider.autoDispose
    .family<StackChildrenNotifier, List<RemoteAsset>, BaseAsset>(StackChildrenNotifier.new);
