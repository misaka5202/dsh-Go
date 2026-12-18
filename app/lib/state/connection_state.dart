import 'dart:async';
import 'dart:collection';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../remote/link_status.dart';
import '../remote/network_watch.dart';
import '../remote/ssh/ssh_link.dart';
import '../remote/ssh/ssh_transport.dart';
import 'hosts_state.dart';

/// A connected DSH host: the on-device engine or an SSH host.
class HostConnection {
  const HostConnection({
    required this.client,
    this._label,
    required this.isLocal,
    this.kind = HostKind.local,
    this.hostId,
    this.name,
    this.workingDirectory,
  });

  final DshClient client;

  /// A fixed label (tests); null builds it from [kind] and [name].
  final String? _label;

  /// The host's own name (SSH); null for 本机 or when not known.
  final String? name;

  /// Shown in the chat header: "本机", "电脑 · SSH", "家里的 Mac · 远程".
  /// Built on read, so it follows a language switch on a live connection.
  String get label => _label ?? hostLabel(kind, name);
  final bool isLocal;
  final HostKind kind;
  final String? hostId;

  /// Default cwd for new sessions on a remote host (absolute, `~` resolved);
  /// null lets the remote DSH pick.
  final String? workingDirectory;
}


/// Connects to the local `dsh web` once the native runtime reports it running.


// ── Remote links ─────────────────────────────────────────────────────────────

/// Network changes and app resumes; remote links re-check on each.
final networkKicksProvider = Provider<Stream<void>>((ref) => networkKicks());

/// Opens SSH connections (dartssh2); tests swap in a fake server.
final sshTransportFactoryProvider = Provider<SshTransportFactory>((ref) => DartSshTransport.connect);

/// Builds the link for one remote host. Overridable so tests can inject fake
/// transports.
typedef SshLinkFactory = SshHostLink Function(Ref ref, SshHostConfig config);

final sshLinkFactoryProvider = Provider<SshLinkFactory>(
  (ref) => (ref, config) {
    final hosts = ref.read(hostsProvider.notifier);
    return SshHostLink(
      config: config,
      loadSecrets: () => hosts.loadSecrets(config.id),
      pinHostKey: (key) => hosts.pinHostKey(config.id, key),
      transportFactory: ref.read(sshTransportFactoryProvider),
      // No prompt here: a host becomes active only after its key was
      // confirmed in the UI (test connection / host sheet), so an unknown key
      // at this point fails closed.
      kicks: ref.read(networkKicksProvider),
    );
  },
);

/// The live link to a remote host; null for 本机 or an unknown host. Kept while
/// something watches it (the active connection, a status row); closed after.
final hostLinkProvider = Provider.autoDispose.family<HostLink?, HostRef>((ref, host) {
  switch (host.kind) {
    case HostKind.local:
      return null;
    case HostKind.ssh:
      // Reconnect only for changes that matter to the session (not a rename
      // or a freshly pinned key).
      final key = ref.watch(hostsProvider.select((s) => s.sshById(host.id)?.connectionKey));
      if (key == null) return null;
      final config = ref.read(hostsProvider).sshById(host.id)!;
      final link = ref.read(sshLinkFactoryProvider)(ref, config);
      // Renames, cwd and re-pinned keys apply in place.
      ref.listen(hostsProvider.select((s) => s.sshById(host.id)), (_, next) {
        if (next != null && next.connectionKey == link.config.connectionKey) link.updateConfig(next);
      });
      ref.onDispose(() => unawaited(link.close()));
      return link;
  }
});

/// Status of a host's link for the UI (idle for 本机).
final hostLinkStatusProvider = StreamProvider.autoDispose.family<HostLinkStatus, HostRef>((ref, host) async* {
  final link = ref.watch(hostLinkProvider(host));
  if (link == null) {
    yield HostLinkStatus.idle;
    return;
  }
  yield link.status;
  yield* link.statuses;
});

/// Display name of a host as currently known.
final hostNameProvider = Provider.autoDispose.family<String?, HostRef>((ref, host) {
  return switch (host.kind) {
    HostKind.local => appL10n.commonThisPhone,
    HostKind.ssh => ref.watch(hostsProvider.select((s) => s.sshById(host.id)?.name)),
  };
});

/// Connection to a remote host, following its link through reconnects.
class RemoteConnectionController extends AsyncNotifier<HostConnection?> {
  RemoteConnectionController(this.host);

  final HostRef host;

  @override
  Future<HostConnection?> build() async {
    final link = ref.watch(hostLinkProvider(host));
    if (link == null) return null;
    var name = ref.read(hostNameProvider(host));

    HostConnection wrap(DshClient client) => HostConnection(
      client: client,
      name: name,
      isLocal: false,
      kind: host.kind,
      hostId: host.id,
      workingDirectory: link is SshHostLink ? link.resolvedWorkingDirectory : null,
    );

    ref.listen(hostNameProvider(host), (_, next) {
      name = next;
      // A label change keeps the current client; it must not revive a previous one.
      if (!state.isLoading && !state.hasError) {
        if (state.value case final connection?) state = AsyncData(wrap(connection.client));
      }
    });

    if (link is SshHostLink) {
      ref.listen(hostsProvider.select((s) => s.sshById(host.id)), (previous, next) {
        if (next == null || next.connectionKey != link.config.connectionKey) return;
        // hostLinkProvider does this too; doing it here first keeps wrap() current.
        link.updateConfig(next);
        if (next.workingDirectory != previous?.workingDirectory) {
          if (link.currentClient case final client?) state = AsyncData(wrap(client));
        }
        // A reset and re-pinned key: connect again instead of staying failed.
        if (next.hostKeyFingerprint != previous?.hostKeyFingerprint &&
            (state.hasError || link.status.phase == HostLinkPhase.failed)) {
          ref.invalidateSelf();
        }
      });
    }
    final clients = link.clients.listen((client) => state = AsyncData(wrap(client)));
    // After a failed first open, the link may still come back on its own
    // (network kick, "重试"): pick the client up then.
    final statuses = link.statuses.listen((s) {
      if (s.isConnected && state.hasError && !state.isLoading) ref.invalidateSelf();
    });
    ref.onDispose(() {
      unawaited(clients.cancel());
      unawaited(statuses.cancel());
    });
    return wrap(await link.open());
  }

  /// Gives up any backoff and connects again now.
  void retry() {
    final link = ref.read(hostLinkProvider(host));
    if (link == null) return;
    final phase = link.status.phase;
    // A link still retrying on its own just skips its wait.
    if (phase != HostLinkPhase.reconnecting && (phase == HostLinkPhase.failed || state.hasError)) {
      ref.invalidateSelf();
    } else {
      link.retry();
    }
  }
}

final remoteConnectionProvider = AsyncNotifierProvider.autoDispose
    .family<RemoteConnectionController, HostConnection?, HostRef>(RemoteConnectionController.new);

/// Passive observations of the active connection. Exported values contain
/// enum names, booleans and numbers, never host identifiers or raw errors.
/// Reading a snapshot does not observe or rebuild any connection provider.
class ConnectionDiagnostics {
  static const _unobserved = <String, Object?>{'host': 'not_observed', 'state': 'not_observed'};
  static const _historyLimit = 40;
  Map<String, Object?> _value = _unobserved;
  final _changes = StreamController<void>.broadcast();
  final _history = Queue<Map<String, Object?>>();
  final _historyClock = Stopwatch();
  HostRef? _historyHost;
  HostLink? _historyLink;
  Object? _historyOwner;
  Object? _lastEvent;
  StreamSubscription<HostLinkStatus>? _linkSubscription;
  ProviderSubscription<HostRef>? _hostSubscription;
  Map<String, Object?>? _activeRemoteValue;
  int _sequence = 0;
  int _dropped = 0;

  Map<String, Object?> get snapshot => Map.unmodifiable(_value);

  /// Passive notifications from connections already observed by their normal
  /// callers. Subscribing never creates or retries a connection.
  Stream<void> get changes => _changes.stream;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void dispose() {
    _value = _unobserved;
    _releaseHistory();
    _hostSubscription?.close();
    _hostSubscription = null;
    unawaited(_changes.close());
  }

  void _releaseHistory() {
    _historyOwner = null;
    _historyHost = null;
    _historyLink = null;
    _activeRemoteValue = null;
    final subscription = _linkSubscription;
    _linkSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    _history.clear();
    _historyClock
      ..stop()
      ..reset();
    _lastEvent = null;
    _sequence = 0;
    _dropped = 0;
  }

  void _observe(Ref ref, HostRef host, AsyncValue<HostConnection?> connection) {
    // Install only from a normal observation, after activeHost is already in
    // use. Keep ownership changes visible across coalesced rebuilds and gaps;
    // reading a diagnostics snapshot alone never installs this listener.
    _hostSubscription ??= ref.container.listen(activeHostProvider, (previous, next) {
      if (previous == next) return;
      _releaseHistory();
      _value = _unobserved;
      _changed();
    });
    final error = connection.error;
    final value = <String, Object?>{
      'host': host.kind.name,
      'state': switch (connection) {
        AsyncData(:final value) => value == null ? 'disconnected' : 'connected',
        AsyncError() => 'failed',
        _ => 'connecting',
      },
      'observedAtEpochMs': DateTime.now().millisecondsSinceEpoch,
      if (error is HostLinkError) ...{
        'errorKind': error.kind.name,
        'retryable': error.retryable,
        if (error.diagnosticCode case final code?) 'reasonCode': code.name,
      },
    };
    _value = value;
    _changed();
    ref.onDispose(() {
      if (!identical(_value, value)) return;
      _value = _unobserved;
      if (identical(_activeRemoteValue, value)) _activeRemoteValue = null;
      _changed();
    });
    if (host.isLocal) {
      _releaseHistory();
      return;
    }

    // Called only by the normal active-connection flow, never by export.
    // Follow link identity even when its connection stays AsyncLoading.
    final link = ref.watch(hostLinkProvider(host));
    if (link == null) {
      _releaseHistory();
      return;
    }
    if (_historyHost != host || !identical(_historyLink, link)) {
      _releaseHistory();
      final owner = Object();
      _historyOwner = owner;
      _historyHost = host;
      _historyLink = link;
      _historyClock.start();
      // Keep this already-open source's done notification across provider
      // rebuilds. While unobserved, data is ignored and no history is exported.
      _linkSubscription = link.statuses.listen(
        (status) {
          if (identical(_historyOwner, owner)) _record(status);
        },
        onDone: () {
          if (!identical(_historyOwner, owner)) return;
          _releaseHistory();
          _value = _unobserved;
          _changed();
        },
      );
    }
    _activeRemoteValue = value;
    _record(link.status);
  }

  void _record(HostLinkStatus status) {
    final value = _activeRemoteValue;
    if (value == null || !identical(_value, value)) return;
    final at = DateTime.now().millisecondsSinceEpoch;
    value['observedAtEpochMs'] = at;
    value['link'] = Map<String, Object?>.unmodifiable({
      'phase': status.phase.name,
      if (status.step != null) 'step': status.step!.name,
      'attempt': status.attempt,
      if (status.path case final path?) 'transport': path.name,
      if (status.network case final network?) ...{
        if (network.connectDuration case final duration?) 'connectDurationMs': duration.inMilliseconds,
        if (network.roundTripTime case final duration?) 'roundTripTimeMs': duration.inMilliseconds,
        'fallbackReason': ?network.safeFallbackReason,
        if (network.localIpVersion case final version?) 'localIpVersion': version.name,
        if (network.remoteIpVersion case final version?) 'remoteIpVersion': version.name,
        if (network.iceProtocol case final protocol?) 'iceProtocol': protocol.name,
      },
      if (status.error case final error?) ...{
        'errorKind': error.kind.name,
        'retryable': error.retryable,
        if (error.diagnosticCode case final code?) 'reasonCode': code.name,
      },
    });
    // Measurements such as RTT can refresh the current snapshot without
    // evicting the transition that explains the last failure.
    final signature = (
      status.phase,
      status.step,
      status.attempt,
      status.path,
      status.network?.safeFallbackReason,
      status.error?.kind,
      status.error?.retryable,
      status.error?.diagnosticCode,
    );
    if (_lastEvent != signature) {
      _lastEvent = signature;
      if (_history.length == _historyLimit) {
        _history.removeFirst();
        _dropped++;
      }
      _history.add(
        Map<String, Object?>.unmodifiable({
          'sequence': ++_sequence,
          'observedAtEpochMs': at,
          'elapsedMs': _historyClock.elapsedMilliseconds,
          'phase': status.phase.name,
          if (status.step case final step?) 'step': step.name,
          'attempt': status.attempt,
          if (status.path case final path?) 'transport': path.name,
          'fallbackReason': ?status.network?.safeFallbackReason,
          if (status.error case final error?) ...{
            'errorKind': error.kind.name,
            'retryable': error.retryable,
            if (error.diagnosticCode case final code?) 'reasonCode': code.name,
          },
        }),
      );
    }
    value['history'] = Map<String, Object?>.unmodifiable({
      'events': List<Map<String, Object?>>.unmodifiable(_history),
      'dropped': _dropped,
    });
    _changed();
  }
}

final connectionDiagnosticsProvider = Provider((ref) {
  final diagnostics = ConnectionDiagnostics();
  ref.onDispose(diagnostics.dispose);
  return diagnostics;
});

/// The host the chat UI talks to: the one picked in the host switcher.
///
/// `AsyncData(null)` while not connected, loading while connecting, the
/// [HostConnection] once ready.
final activeConnectionProvider = Provider<AsyncValue<HostConnection?>>((ref) {
  final host = ref.watch(activeHostProvider);
  final connection = _connectionForHost(ref, host);
  ref.read(connectionDiagnosticsProvider)._observe(ref, host, connection);
  // Rebuilds can retain the previous value after its client has been disposed.
  return connection;
});

AsyncValue<HostConnection?> _connectionForHost(Ref ref, HostRef host) {
  switch (host.kind) {
    case HostKind.local:
      // Legacy placeholder with no engine behind it: nothing is connected.
      return const AsyncData(null);
    case HostKind.ssh:
      final loaded = ref.watch(hostsProvider.select((s) => s.loaded));
      if (!loaded) return const AsyncLoading();
      // A host that no longer exists has nothing to connect to.
      final exists = ref.watch(hostsProvider.select((s) => s.sshById(host.id) != null));
      if (!exists) return const AsyncData(null);
      return ref.watch(remoteConnectionProvider(host));
  }
}
