import 'dart:async';

import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/session_search.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../remote/support/ready_mux.dart';


class _Mux extends ReadyMux {
  _Mux(this.gate);
  final Completer<MuxGeneration>? gate;
  @override
  Future<MuxGeneration> ready({Duration? timeout}) => gate?.future ?? super.ready(timeout: timeout);
}

class _Client extends DshClient {
  _Client({Completer<MuxGeneration>? readyGate})
    : _ready = _Mux(readyGate),
      super(DshConnection(Uri.parse('http://127.0.0.1:9')));
  final _Mux _ready;
  @override
  DshMux get mux => _ready;
  final queries = <String>[];
  final response = Completer<({List<ContentHit> items, bool hasMore})>();
  bool closed = false;

  @override
  Future<({List<ContentHit> items, bool hasMore})> searchSessionsPage(String query) {
    queries.add(query);
    if (closed) return Future.error(const DshTransportException('closed client'));
    return response.future;
  }

  @override
  Future<void> close() async {
    closed = true;
    await super.close();
  }
}

const _remoteHost = HostRef.ssh('metadata-fixture');

class _Hosts extends HostsController {
  @override
  HostsState build() => const HostsState(
    loaded: true,
    ssh: [
      SshHostConfig(
        id: 'metadata-fixture',
        name: 'Metadata fixture',
        host: 'example.invalid',
        user: 'user',
      ),
    ],
  );
}

class _RemoteHost extends ActiveHostController {
  @override
  HostRef build() => _remoteHost;
}

class _Link extends HostLink {
  _Link(this.currentClient, {this.openGate});
  final Completer<DshClient>? openGate;
  @override
  final _Client currentClient;
  @override
  HostLinkStatus get status => const HostLinkStatus(HostLinkPhase.connected);
  @override
  Stream<HostLinkStatus> get statuses => const Stream.empty();
  @override
  Stream<DshClient> get clients => const Stream.empty();
  @override
  Future<DshClient> open() async => openGate == null ? currentClient : await openGate!.future;

  @override
  void kick() {}
  @override
  void retry() {}
  @override
  Future<void> close() => currentClient.close();
}

class _RetryLink extends HostLink {
  final firstOpen = Completer<DshClient>();
  final retryOpen = Completer<DshClient>();
  int opens = 0;
  DshClient? _client;

  @override
  DshClient? get currentClient => _client;
  @override
  HostLinkStatus get status => const HostLinkStatus(HostLinkPhase.connecting);
  @override
  Stream<HostLinkStatus> get statuses => const Stream.empty();
  @override
  Stream<DshClient> get clients => const Stream.empty();
  @override
  Future<DshClient> open() async {
    final gate = ++opens == 1 ? firstOpen : retryOpen;
    return _client = await gate.future;
  }

  @override
  void kick() {}
  @override
  void retry() {}
  @override
  Future<void> close() async => await _client?.close();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });


  testWidgets('HTTP search remains available before this client mux is ready', (tester) async {
    final ready = Completer<MuxGeneration>();
    final client = _Client(readyGate: ready);
    final link = _Link(client);
    final c = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_RemoteHost.new),
        hostsProvider.overrideWith(_Hosts.new),
        hostLinkProvider(_remoteHost).overrideWithValue(link),
        hostNameProvider(_remoteHost).overrideWithValue('Metadata fixture'),
      ],
    );
    addTearDown(() async {
      if (!ready.isCompleted) ready.complete(const MuxGeneration(1, 'fixture', '/tmp'));
      if (!client.response.isCompleted) client.response.complete((items: <ContentHit>[], hasMore: false));
      c.dispose();
      await client.close();
    });
    c.listen(sessionSearchProvider, (_, _) {});
    await tester.pump(Duration.zero);
    expect(ready.isCompleted, isFalse);
    expect(c.read(activeConnectionProvider).value?.client, same(client));
    c.read(sessionSearchProvider.notifier).setInput(const TextEditingValue(text: 'http ready'));
    await tester.pump(SessionSearchController.debounce);
    expect(client.queries, ['http ready']);
    client.response.complete((items: [(sessionId: 'http', snippet: 'http ready')], hasMore: false));
    await tester.pump(Duration.zero);
    expect(c.read(sessionSearchProvider).hits.single.sessionId, 'http');
    ready.complete(const MuxGeneration(1, 'fixture', '/tmp'));
    await tester.pump(Duration.zero);
    expect(client.queries, ['http ready']);
  });

  testWidgets('remote name update preserves the pending same-client search', (tester) async {
    final client = _Client();
    final link = _Link(client);
    overrides(String name) => [
      activeHostProvider.overrideWith(_RemoteHost.new),
      hostsProvider.overrideWith(_Hosts.new),
      hostLinkProvider(_remoteHost).overrideWithValue(link),
      hostNameProvider(_remoteHost).overrideWithValue(name),
    ];
    final c = ProviderContainer(overrides: overrides('first'));
    addTearDown(() async {
      if (!client.response.isCompleted) client.response.complete((items: <ContentHit>[], hasMore: false));
      c.dispose();
      await client.close();
    });
    c.listen(sessionSearchProvider, (_, _) {});
    await tester.pump(Duration.zero);
    final backend = c.read(sessionContentSearchProvider);
    c.read(sessionSearchProvider.notifier).setInput(const TextEditingValue(text: 'same client'));
    await tester.pump(SessionSearchController.debounce);
    c.updateOverrides(overrides('renamed'));
    // Read immediately, including any async rebuild caused solely by the name.
    expect(c.read(sessionContentSearchProvider), same(backend));
    await tester.pump(SessionSearchController.debounce);
    expect(c.read(activeConnectionProvider).value?.name, 'renamed');
    expect(c.read(sessionContentSearchProvider), same(backend));
    expect(client.queries, ['same client']);
    client.response.complete((items: [(sessionId: 'same', snippet: 'same client')], hasMore: false));
    await tester.pump(Duration.zero);
    expect(c.read(sessionSearchProvider).hits.single.sessionId, 'same');
  });
  testWidgets('remote name update while opening appears on the eventual connection', (tester) async {
    final client = _Client();
    final opening = Completer<DshClient>();
    final link = _Link(client, openGate: opening);
    overrides(String name) => [
      activeHostProvider.overrideWith(_RemoteHost.new),
      hostsProvider.overrideWith(_Hosts.new),
      hostLinkProvider(_remoteHost).overrideWithValue(link),
      hostNameProvider(_remoteHost).overrideWithValue(name),
    ];
    final c = ProviderContainer(overrides: overrides('first'));
    addTearDown(() async {
      if (!opening.isCompleted) opening.complete(client);
      c.dispose();
      await client.close();
    });
    c.listen(activeConnectionProvider, (_, _) {});
    await tester.pump(Duration.zero);
    expect(c.read(activeConnectionProvider).isLoading, isTrue);
    expect(c.read(activeConnectionProvider).value, isNull);
    c.updateOverrides(overrides('renamed while opening'));
    await tester.pump(Duration.zero);
    expect(c.read(activeConnectionProvider).isLoading, isTrue);
    expect(c.read(activeConnectionProvider).value, isNull);
    opening.complete(client);
    await tester.pump(Duration.zero);
    expect(c.read(activeConnectionProvider).value?.client, same(client));
    expect(c.read(activeConnectionProvider).value?.name, 'renamed while opening');
  });
  for (final withPrevious in [false, true]) {
    testWidgets('remote retry preserves raw error ${withPrevious ? 'with previous client' : 'on first open'}', (
      tester,
    ) async {
      final old = _Client();
      final next = _Client();
      final retryLink = _RetryLink();
      final initialLink = _Link(old);
      const error = HostLinkError(HostLinkErrorKind.authFailed, 'retry fixture');
      final errorStack = StackTrace.current;
      HostLink selectedLink = withPrevious ? initialLink : retryLink;
      final overrides = [
        activeHostProvider.overrideWith(_RemoteHost.new),
        hostsProvider.overrideWith(_Hosts.new),
        hostNameProvider(_remoteHost).overrideWithValue('retry fixture'),
        hostLinkProvider(_remoteHost).overrideWith((ref) {
          final link = selectedLink;
          ref.onDispose(() => unawaited(link.close()));
          return link;
        }),
      ];
      // Keep Riverpod's normal automatic retry enabled.
      final c = ProviderContainer(overrides: overrides);
      addTearDown(() async {
        c.dispose();
        if (!retryLink.firstOpen.isCompleted) retryLink.firstOpen.complete(next);
        if (!retryLink.retryOpen.isCompleted) retryLink.retryOpen.complete(next);
        for (final client in [old, next]) {
          if (!client.response.isCompleted) client.response.complete((items: <ContentHit>[], hasMore: false));
          await client.close();
        }
      });
      c.listen(sessionSearchProvider, (_, _) {});
      await tester.pump(Duration.zero);
      if (withPrevious) {
        expect(c.read(remoteConnectionProvider(_remoteHost)).value?.client, same(old));
        selectedLink = retryLink;
        c.invalidate(hostLinkProvider(_remoteHost));
        await tester.pump(Duration.zero);
        expect(old.closed, isTrue);
        expect(c.read(remoteConnectionProvider(_remoteHost)).isLoading, isTrue);
        expect(c.read(remoteConnectionProvider(_remoteHost)).value?.client, same(old));
      }
      expect(c.read(hostLinkProvider(_remoteHost)), same(retryLink));
      expect(retryLink.opens, 1);
      retryLink.firstOpen.completeError(error, errorStack);
      await tester.pump(Duration.zero);
      final raw = c.read(remoteConnectionProvider(_remoteHost));
      expect(raw.isLoading, isTrue);
      expect(raw.hasError, isTrue);
      expect(raw.retrying, isTrue);
      expect(raw.error, same(error));
      expect(raw.stackTrace, same(errorStack));
      expect(raw.value?.client, withPrevious ? same(old) : isNull);
      final active = c.read(activeConnectionProvider);
      expect(active, same(raw));
      expect(active.isLoading, isTrue);
      expect(active.hasError, isTrue);
      expect(active.retrying, isTrue);
      expect(active.stackTrace, same(errorStack));
      expect(active.progress, raw.progress);
      expect(c.read(sessionContentSearchProvider), isNull);
      c.read(sessionSearchProvider.notifier).setInput(const TextEditingValue(text: 'retry query'));
      await tester.pump(ProviderContainer.defaultRetry(0, error)!);
      expect(retryLink.opens, 2);
      await tester.pump(SessionSearchController.debounce);
      expect(c.read(sessionContentSearchProvider), isNull);
      expect(old.queries, isEmpty);
      expect(next.queries, isEmpty);
      retryLink.retryOpen.complete(next);
      await tester.pump(Duration.zero);
      await tester.pump(SessionSearchController.debounce);
      expect(c.read(activeConnectionProvider), same(c.read(remoteConnectionProvider(_remoteHost))));
      expect(c.read(activeConnectionProvider).value?.client, same(next));
      expect(next.queries, ['retry query']);
      next.response.complete((items: [(sessionId: 'retry', snippet: 'retry query')], hasMore: false));
      await tester.pump(Duration.zero);
      expect(c.read(sessionSearchProvider).hits.single.sessionId, 'retry');
      expect(old.queries, isEmpty);
    });
  }
}
