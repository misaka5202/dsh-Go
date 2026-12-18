import 'package:dsh_app/pets/pet_overlay_actions.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/session_modes.dart';
import 'package:dsh_app/ui/chat/widgets/plus_panel.dart';
import 'package:dsh_app/ui/features/permission_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../plugins/support/fake_plugin_host.dart';

void main() {
  for (final surface in ['settings', 'session']) {
    for (final scenario in ['same remote']) {
      testWidgets('permission default confirmation: $surface / $scenario', (tester) async {
        SharedPreferences.setMockInitialValues({});
        usePhoneView(tester);
        final remoteCarrier = FakePluginCarrier();
        final remote = DshClient.withCarrier(remoteCarrier);
        addTearDown(remote.close);
        for (final carrier in [remoteCarrier]) {
          carrier.handlers['settings/describe'] = (_) => {
            'writable': true,
            'namespaces': [
              {'ns': 'permission', 'value': <String, Object?>{}, 'revision': 4},
            ],
          };
          carrier.handlers['permissionPresets/catalog'] = (_) => {
            'options': [
              {'value': 'workspace-write', 'name': 'workspace-write'},
              {'value': 'danger-full-access', 'name': 'danger-full-access'},
            ],
            'defaultPreset': 'workspace-write',
          };
          carrier.handlers['session/projections'] = (_) => {
            'kind': 'sequenced',
            'asOfSeq': 1,
            'values': {
              'permissions': {'currentValue': 'danger-full-access'},
            },
          };
          carrier.handlers['settings/mutate'] = (_) => {
            'ns': 'permission',
            'value': {'defaultPreset': 'danger-full-access'},
            'revision': 5,
          };
        }
        await tester.pumpWidget(
          testApp(
            surface == 'settings'
                ? const PermissionPage()
                : const Scaffold(body: SessionPermissionPage(sessionId: 's1')),
            overrides: [
              sessionModesProvider.overrideWith((ref, id) => const SessionModes(preset: 'danger-full-access')),
              activeConnectionProvider.overrideWith(
                (ref) => AsyncData(HostConnection(client: remote, isLocal: false, kind: HostKind.ssh, hostId: 'pc')),
              ),
              petHostChoicesProvider.overrideWithValue(const [PetHostChoice(HostRef.ssh('pc'), '电脑')]),
            ],
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(surface == 'settings' ? PermissionPage : SessionPermissionPage)),
        );
        container.read(activeHostProvider.notifier).select(const HostRef.ssh('pc'));
        await tester.pumpAndSettle();
        expect(container.read(settingsProvider).autoApproveCommands, isFalse);
        await tester.tap(find.text(surface == 'settings' ? '完全权限' : '设为新对话默认').last);
        await tester.pumpAndSettle();
        expect(find.text('开启完全权限？'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, '开启完全权限'));
        await tester.pumpAndSettle();
        final prefs = await SharedPreferences.getInstance();
        expect(
          [container.read(settingsProvider).autoApproveCommands, prefs.getBool('auto_approve_commands') ?? false],
          [false, false],
        );
        expect(remoteCarrier.argsOf('settings/mutate').length, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
