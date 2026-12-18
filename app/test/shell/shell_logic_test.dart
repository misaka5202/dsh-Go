// Behaviour of the startup gate, onboarding helpers and small formatters.

import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/onboarding/api_key_page.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_harness.dart';

void main() {
  group('API key helpers', () {
    test('normalize strips whitespace from pastes', () {
      expect(normalizeApiKey('  sk-abc\n def \t'), 'sk-abcdef');
    });

    test('warnings are light and non-blocking', () {
      expect(apiKeyWarning(''), isNull);
      expect(apiKeyWarning('sk-0123456789abcdef0123'), isNull);
      expect(apiKeyWarning('sk-short'), isNotNull);
      expect(apiKeyWarning('or-0123456789abcdef0123'), isNotNull);
    });

    test('mask keeps only the prefix and last four', () {
      expect(maskApiKey('sk-4c1f0e7b9a2d4e6f8a1b3c5d7e9fa3f9'), 'sk-…a3f9');
      expect(maskApiKey(''), '');
      expect(maskApiKey('abc'), '••••');
    });
  });

  group('formatters', () {
    test('sessions group by local calendar day', () {
      final now = DateTime(2026, 10, 23, 9);
      expect(sessionDayOf(DateTime(2026, 10, 23, 0, 1), now), SessionDay.today);
      expect(sessionDayOf(DateTime(2026, 10, 22, 23, 59), now), SessionDay.yesterday);
      // 23 Oct 2026 is a Friday; the week starts on Monday the 19th.
      expect(sessionDayOf(DateTime(2026, 10, 20), now), SessionDay.thisWeek);
      expect(sessionDayOf(DateTime(2026, 10, 19, 0, 1), now), SessionDay.thisWeek);
      expect(sessionDayOf(DateTime(2026, 10, 18, 23, 59), now), SessionDay.earlier);
      // On a Monday, Sunday is 昨天 and nothing is 本周 before it.
      final monday = DateTime(2026, 10, 19, 9);
      expect(sessionDayOf(DateTime(2026, 10, 18, 12), monday), SessionDay.yesterday);
      expect(sessionDayOf(DateTime(2026, 10, 17, 12), monday), SessionDay.earlier);
    });




  });

  group('small screen, large text: nothing overflows', () {
    final screens = <String, Widget Function()>{
      'api key': () => ApiKeyPage(onDone: () {}),
      'settings': () => const SettingsScreen(),
      'remote': () => const RemoteScreen(),
      'drawer': () => HomeShell(chatBuilder: (_) => const SizedBox.expand(), initiallyOpen: true),
    };
    for (final MapEntry(key: name, value: build) in screens.entries) {
      testWidgets(name, (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(320 * 2, 568 * 2);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          goldenApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
                child: build(),
              ),
            ),
            brightness: Brightness.light,
            overrides: [
              settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
              sessionsProvider.overrideWith(() => FakeSessions(sampleSessions())),
            ],
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
