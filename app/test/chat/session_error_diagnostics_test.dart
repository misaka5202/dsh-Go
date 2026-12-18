import 'dart:async';

import 'package:dsh_app/diagnostics/app_error_log.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../remote/support/ready_mux.dart';

class _Client extends DshClient {
  _Client() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));
  final _ready = ReadyMux();
  final watches = <StreamController<DshEvent>>[];

  @override
  DshMux get mux => _ready;

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) {
    final stream = StreamController<DshEvent>.broadcast();
    watches.add(stream);
    return stream.stream;
  }
}

ProviderContainer _start(_Client client) {
  final container = ProviderContainer(
    overrides: [
      activeConnectionProvider.overrideWithValue(
        AsyncData(HostConnection(client: client, label: 'synthetic host', isLocal: false)),
      ),
    ],
  );
  container.listen(chatProvider('S'), (_, _) {});
  addTearDown(() async {
    container.dispose();
    for (final stream in client.watches) {
      await stream.close();
    }
    await client.close();
  });
  return container;
}

List<AppErrorRecord> _sessionErrors() =>
    appErrorLog.snapshot().where((record) => record.source.name == 'session').toList();

void main() {
    testWidgets('terminal follow failure records the actual remote code and stack', (tester) async {
    final client = _Client();
    final container = _start(client);
    client.watches.single.addError(
      const DshRemoteException('gateway/internal', 'synthetic follow failure token=fixture-follow-secret'),
      StackTrace.fromString('synthetic-follow.dart:41'),
    );
    await tester.pump();

    final records = _sessionErrors();
    expect(records, isNotEmpty);
    expect(records.last.message, contains('DshRemoteException(gateway/internal)'));
    expect(records.last.message, isNot(contains('fixture-follow-secret')));
    expect(records.last.stack, contains('synthetic-follow.dart:41'));
    final state = container.read(chatProvider('S'));
    expect(state.streamLost, isTrue);
    expect(state.loading, isFalse);
    expect(state.error, isNot(contains('synthetic follow failure')));
  });

  testWidgets('a deleted session is ordinary navigation, not a captured failure', (tester) async {
    final client = _Client();
    _start(client);
    final before = _sessionErrors();
    client.watches.single.addError(const DshRemoteException('session/not-found', 'synthetic deleted session'));
    await tester.pump();
    expect(_sessionErrors(), before);
  });

  testWidgets('unsupported history is readable in the UI and retains its diagnostic', (tester) async {
    final client = _Client();
    final container = _start(client);
    client.watches.single.addError(
      const DshRemoteException(
        'session/format-unsupported',
        'synthetic unknown event permissionRules/decision; token=fixture-format-secret',
      ),
      StackTrace.fromString('synthetic-format.dart:12'),
    );
    await tester.pump();
    final state = container.read(chatProvider('S'));
    expect(state.error, '对话同步中断：当前引擎无法读取此对话的日志格式，请导出诊断包排查');
    expect(state.streamLost, isTrue);
    expect(state.loading, isFalse);
    expect(_sessionErrors().last.message, contains('session/format-unsupported'));
    expect(_sessionErrors().last.message, contains('permissionRules/decision'));
    expect(_sessionErrors().last.message, isNot(contains('fixture-format-secret')));
  });

  testWidgets('a retired follow cannot add errors after the controller was invalidated', (tester) async {
    final client = _Client();
    final container = _start(client);
    final old = client.watches.single;
    final before = _sessionErrors();
    old.add(const SessionErrorEvent('S', 'synthetic stale host failure'));
    old.addError(const DshRemoteException('gateway/internal', 'synthetic stale follow failure'));
    container.invalidate(chatProvider('S'));
    container.read(chatProvider('S'));
    await tester.pump(Duration.zero);
    expect(client.watches, hasLength(2));
    expect(_sessionErrors(), before);
  });
}
