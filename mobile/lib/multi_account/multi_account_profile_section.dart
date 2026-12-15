import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/multi_account/account_profile.dart';
import 'package:immich_mobile/multi_account/account_session_host.dart';
import 'package:immich_mobile/widgets/common/app_bar_dialog/app_bar_profile_info.dart';

/// Wraps Immich's original [AppBarProfileInfoBox] and adds a subtle Google Photos-style
/// expandable account switcher right underneath it without altering Immich's core UI.
class MultiAccountProfileSection extends HookConsumerWidget {
  const MultiAccountProfileSection({super.key});

  static const _avatarColors = [
    Color(0xFF4F46E5),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFF0284C7),
    Color(0xFFDB2777),
    Color(0xFF7C3AED),
  ];

  Color _colorForAccount(AccountProfile account) {
    final hash = account.id.codeUnits.fold<int>(0, (acc, code) => acc + code);
    return _avatarColors[hash % _avatarColors.length];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final registryAsync = ref.watch(accountRegistryProvider);
    final isExpanded = useState(true);

    final otherAccounts = registryAsync.maybeWhen(
      data: (reg) => reg.otherSignedInAccounts,
      orElse: () => const <AccountProfile>[],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Expanded(child: AppBarProfileInfoBox()),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton(
                tooltip: isExpanded.value ? 'ซ่อนรายการบัญชี' : 'สลับบัญชี',
                onPressed: () => isExpanded.value = !isExpanded.value,
                style: IconButton.styleFrom(
                  side: BorderSide(color: context.colorScheme.outlineVariant),
                  minimumSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                ),
                icon: Icon(
                  isExpanded.value ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                  size: 20,
                ),
              ),
            ),
          ],
        ),
        AnimatedCrossFade(
          duration: const Duration(milliseconds: 180),
          crossFadeState: isExpanded.value ? CrossFadeState.showFirst : CrossFadeState.showSecond,
          secondChild: const SizedBox.shrink(),
          firstChild: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.colorScheme.surfaceContainer, width: 1.5)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final account in otherAccounts)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                    leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: _colorForAccount(account),
                      child: Text(
                        account.initialLetter,
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    title: Text(
                      account.displayLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                    ),
                    subtitle: Text(
                      '${account.email} • ${account.shortServerHost}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.bodySmall?.copyWith(color: context.colorScheme.onSurfaceSecondary),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      unawaited(MultiAccountController.instance.switchToAccount(ref, account.id));
                    },
                  ),
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: context.primaryColor.withAlpha(32),
                    child: Icon(Icons.person_add_alt_1_outlined, size: 17, color: context.primaryColor),
                  ),
                  title: Text(
                    'เพิ่มบัญชีอื่น',
                    style: context.textTheme.bodyMedium?.copyWith(
                      color: context.primaryColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    unawaited(MultiAccountController.instance.addNewAccount(ref));
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
