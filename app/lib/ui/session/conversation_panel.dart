// The side panel with a conversation open: 信息, and the shortcuts at its foot.
// Everything else about a conversation is on the page behind its title.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/quick_panel_state.dart';
import '../shell/drawer/drawer_destination.dart';
import '../shell/quick_panel.dart';
import '../theme/app_icons.dart';
import 'conversation_panes.dart';
import 'session_detail_page.dart';

class ConversationPanel extends ConsumerWidget {
  const ConversationPanel({super.key, required this.sessionId, required this.onOpen});

  final String sessionId;
  final ValueChanged<DrawerDestination> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final destinations = ref.watch(quickPanelProvider.select((p) => p.items));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    l10n.shellPanelOverview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
              _Key(
                key: const ValueKey('pane-open-full'),
                icon: AppIcons.openExternal,
                label: l10n.shellPanelOpenFull,
                onTap: () => SessionDetailPage.open(context, sessionId),
              ),
            ],
          ),
        ),
        Expanded(
          // Not the chat's scroll controller, which a tap on the status bar goes to.
          child: PrimaryScrollController.none(child: ConversationPane.overview.build(sessionId)),
        ),
        if (destinations.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            // Every shortcut ticked on a narrow phone doesn't fit on one line.
            child: Wrap(
              alignment: WrapAlignment.spaceEvenly,
              children: [
                for (final destination in destinations)
                  _Key(
                    key: ValueKey('quick-panel-${destination.name}'),
                    icon: destination.icon,
                    label: destination.label(l10n),
                    onTap: () => onOpen(destination),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: label,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: SizedBox.square(dimension: 40, child: Icon(icon, size: 20, color: colors.onSurfaceVariant)),
        ),
      ),
    );
  }
}
