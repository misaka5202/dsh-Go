// Idea after PiPilot (https://github.com/CikeSeven/pi_pilot), MIT, Copyright (c) 2026 CikeSeven. See THIRD_PARTY_NOTICES.md.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../diagnostics/diagnostics_publish.dart';
import '../../diagnostics/redact.dart';
import '../../diagnostics/system_ime_diagnostics.dart';
import '../../state/app_info.dart';
import '../../state/connection_state.dart';
import '../../state/settings_state.dart';
import '../common/list_page_row.dart';
import '../shell/page_frame.dart';
import '../phone/phone_control_screen.dart';
import '../theme/app_icons.dart';
import 'settings_widgets.dart';
import '../common/brief_notice.dart';

/// Self-service diagnostics: what the app knows about the runtime and the
/// connection, plus a copyable report with every secret redacted.
class DiagnosticsPage extends ConsumerWidget {
  const DiagnosticsPage({super.key});

  static Map<String, Object?> report({
    required AppSettings settings,
    required String connection,
  }) {
    return {
      'app': AppInfo.version,
      'connection': connection,
      'settings': {
        'hasApiKey': settings.hasApiKey,
        'themeMode': settings.themeMode.name,
        'autoStartLocal': settings.autoStartLocal,
        'autoApproveCommands': settings.autoApproveCommands,
      },
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(settingsProvider);
    final conn = ref.watch(activeConnectionProvider);
    final connection = switch (conn) {
      AsyncData(:final value) => value == null ? l10n.commonNotConnected : l10n.pluginsConnectedHost(value.label),
      AsyncError(:final error) => l10n.pluginsConnectionError('$error'),
      _ => l10n.pluginsConnecting,
    };
    Future<void> copyReport() async {
      final json = const JsonEncoder.withIndent('  ').convert(
        redactJson(
          report(
            settings: settings,
            connection: connection,
          ),
        ),
      );
      await Clipboard.setData(ClipboardData(text: json));
      if (context.mounted) {
        showBriefNotice(context, l10n.pluginsDiagnosticsCopied);
      }
    }

    Future<void> publishForAi() async {
      final published = await ref.read(diagnosticsPublisherProvider).publish(includeSystemIme: true);
      if (!context.mounted) return;
      showBriefNotice(context, published == null ? l10n.diagnosticsForAiFailed : l10n.diagnosticsForAiDone);
    }

    return AppPage.list(
      title: l10n.pluginsDiagnostics,
      subtitle: Text(l10n.pluginsDiagnosticsDescription),
      children: [
        SettingsSection(
          title: l10n.pluginsConnection,
          children: [
            InfoRow(label: l10n.pluginsClient, value: connection),
            InfoRow(label: 'API Key', value: settings.hasApiKey ? l10n.pluginsConfigured : l10n.commonNotSet),
          ],
        ),
        const SystemImeDiagnosticsSection(),
        SettingsSection(
          title: l10n.pluginsExport,
          children: [
            ListPageRow(
              icon: AppIcons.copy,
              title: l10n.pluginsCopyDiagnostics,
              subtitle: l10n.pluginsDiagnosticsContents,
              onTap: copyReport,
            ),
            ListPageRow(
              icon: AppIcons.bot,
              title: l10n.diagnosticsForAi,
              subtitle: l10n.diagnosticsForAiHint,
              onTap: publishForAi,
            ),
          ],
        ),
      ],
    );
  }
}

/// Only this visible, user-owned section can start a native consent request.
class SystemImeDiagnosticsSection extends ConsumerStatefulWidget {
  const SystemImeDiagnosticsSection({super.key});

  @override
  ConsumerState<SystemImeDiagnosticsSection> createState() => _SystemImeDiagnosticsSectionState();
}

class _SystemImeDiagnosticsSectionState extends ConsumerState<SystemImeDiagnosticsSection> with WidgetsBindingObserver {
  late final SystemImeDiagnostics _diagnostics;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    _diagnostics = ref.read(systemImeDiagnosticsProvider);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_route?.isCurrent == false) _diagnostics.cancelPending(notify: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A native consent dialog makes Flutter inactive without leaving the Activity.
    // Native onActivityPaused also revokes consent when the user actually leaves.
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _diagnostics.cancelPending();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _diagnostics.cancelPending(notify: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _diagnostics,
    builder: (context, _) {
      final l10n = context.l10n;
      final evidence = _diagnostics.evidence;
      final status = _diagnostics.collecting
          ? l10n.systemImeCollecting
          : switch (evidence?.code) {
              null => l10n.systemImeNotCollected,
              'ok' => l10n.systemImeRetained,
              'noEvents' => l10n.systemImeNoEvents,
              'unavailable' => l10n.systemImeUnavailable,
              'unsupported' => l10n.systemImeUnsupported,
              'denied' => l10n.systemImeDenied,
              'cancelled' => l10n.systemImeCancelled,
              'busy' => l10n.systemImeBusy,
              'timeout' => l10n.systemImeTimeout,
              'limitExceeded' => l10n.systemImeLimitExceeded,
              _ => l10n.systemImeFailed,
            };
      return SettingsSection(
        title: l10n.systemImeTitle,
        children: [
          SettingsTile(
            icon: AppIcons.exportLog,
            title: l10n.systemImeCollect,
            subtitle: l10n.systemImePrivacy,
            onTap: _diagnostics.collecting
                ? null
                : () => _diagnostics.collect(isCurrent: () => mounted && (_route?.isCurrent ?? true)),
            tinted: false,
          ),
          SettingsTile(title: status, subtitle: l10n.systemImeEvidenceLimits),
          InfoRow(label: l10n.systemImeEventCount, value: '${evidence?.events.length ?? 0} / 64'),
          if (evidence != null)
            InfoRow(
              label: l10n.systemImeCapturedAt,
              value: DateTime.fromMillisecondsSinceEpoch(evidence.capturedAt).toString().split('.').first,
            ),
          if (evidence?.code == 'unavailable')
            SettingsTile(
              icon: AppIcons.permissions,
              title: l10n.systemImePermissions,
              subtitle: l10n.systemImePermissionsHint,
              onTap: () {
                _diagnostics.cancelPending();
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PhoneControlScreen()));
              },
              tinted: false,
            ),
          SettingsTile(
            icon: AppIcons.clearAll,
            title: l10n.systemImeClear,
            subtitle: l10n.systemImeMemory,
            onTap: evidence != null || _diagnostics.collecting ? _diagnostics.clear : null,
            tinted: false,
          ),
        ],
      );
    },
  );
}
