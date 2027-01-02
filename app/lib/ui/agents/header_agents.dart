// The chat header's subagent pieces: in a subagent conversation the header
// swaps the drawer key for a breadcrumb back to the parent and names the child
// by its task. The agents capsule used to sit here; the 子代理 tab of 对话详情
// carries the subagents and the team now.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agents_state.dart';
import '../../state/sessions_state.dart';
import '../common/fluid_bits.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// What the header shows for the conversation on screen; null for a new chat.
final _currentAgentsProvider = Provider.autoDispose<(String, HeaderAgents)?>((ref) {
  final sessionId = ref.watch(currentSessionProvider);
  if (sessionId == null) return null;
  return (sessionId, ref.watch(headerAgentsProvider(sessionId)));
});

/// The left key: [menu] (the drawer), or 「‹ 上级对话」 in a subagent
/// conversation.
class HeaderLeadSlot extends ConsumerWidget {
  const HeaderLeadSlot({super.key, required this.menu});

  final Widget menu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parent = ref.watch(_currentAgentsProvider)?.$2.parent;
    if (parent == null) return menu;
    return HeaderBackKey(parent: parent);
  }
}

/// The title pill's first line: a subagent conversation is named by the task
/// its parent gave it (its creation label, as DSH Web's breadcrumb does).
class HeaderTitleText extends ConsumerWidget {
  const HeaderTitleText(this.title, {super.key, this.style});

  final String title;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parent = ref.watch(_currentAgentsProvider)?.$2.parent;
    final shown = parent?.label ?? title;
    return FluidTextSwap(
      value: shown,
      child: Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
    );
  }
}

/// The right side: [trailing] (the model chip) except in a subagent
/// conversation, whose model belongs to its parent's routing.
class HeaderTrailingSlot extends ConsumerWidget {
  const HeaderTrailingSlot({super.key, this.trailing});

  /// Null on a phone, where the model chip gives its room to the title.
  final Widget? trailing;

  /// Between the header's pieces.
  static const gap = 8.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agents = ref.watch(_currentAgentsProvider)?.$2;
    if (trailing case final trailing? when !(agents?.isChild ?? false)) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: gap),
          trailing,
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

/// 「‹ 上级对话标题」:回到派出这个子代理的对话。
class HeaderBackKey extends ConsumerWidget {
  const HeaderBackKey({super.key, required this.parent});

  final SubagentParent parent;

  static const height = 44.0;
  static const padding = 12.0;
  static const maxWidth = 132.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: l10n.botsBackToParent(parent.parentTitle),
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        stadium: true,
        grouped: true,
        onTap: () => selectConversation(ref, parent.address.parentSessionId),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: height, minWidth: height, maxWidth: maxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: padding),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.back, size: 20, color: theme.colorScheme.onSurface),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    parent.parentTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
