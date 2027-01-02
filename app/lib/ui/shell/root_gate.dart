import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../launch/launch_state.dart';
import '../../state/hosts_state.dart';
import '../../state/settings_state.dart';
import '../remote/remote_screen.dart';
import '../theme/theme.dart';
import '../web/mode_home.dart';
import 'brand_mark.dart';
import 'usage_upgrade_notice.dart';

/// Whether a launch still has no way to reach DSH: no saved SSH host. A
/// fresh app opens the SSH host setup.
bool needsHostSetup({required bool hasSshHost}) => !hasSshHost;

/// App root: waits for settings and saved hosts to load, then shows first-run
/// host setup (the SSH configuration) or the home shell.
class RootGate extends ConsumerStatefulWidget {
  const RootGate({super.key, this.home});

  /// Stands in for [ModeHome] (tests).
  @visibleForTesting
  final Widget? home;

  @override
  ConsumerState<RootGate> createState() => _RootGateState();
}

class _RootGateState extends ConsumerState<RootGate> {
  bool _decided = false;
  bool _launchReady = false;

  /// First run: the SSH host setup stands in for the shell.
  bool _setupHost = false;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final hosts = ref.watch(hostsProvider);
    final active = ref.watch(activeHostProvider);
    // A host picked in the setup takes over at once.
    ref.listen(activeHostProvider, (prev, next) {
      if (!_setupHost || next.isLocal) return;
      setState(() => _setupHost = false);
    });

    final Widget child;
    if (!settings.loaded || !hosts.loaded) {
      child = const _Splash();
    } else {
      if (!_decided) {
        _decided = true;
        _setupHost = needsHostSetup(hasSshHost: hosts.ssh.isNotEmpty);
      }
      // The sentinel local host is not a working chat host: keep the picker.
      if (active.isLocal) _setupHost = true;
      // The native shell or the web page, by 界面 (ui_mode_state.dart); an
      // install from before usage statistics is told about them there, once.
      child = _setupHost
          ? const RemoteScreen()
          : UsageUpgradeNotice(child: widget.home ?? const ModeHome());
    }
    if (child is! _Splash && !_launchReady) {
      // 启动画面: the first page is up. A warm start's launch screen goes now; a cold start of
      // this phone's engine finishes its motion first (or goes when the engine is up).
      _launchReady = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => LaunchController.active.value?.ready(waitsForEngine: false),
      );
    }
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.page),
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      child: KeyedSubtree(
        key: ValueKey(child is _Splash ? 'splash' : (_setupHost ? 'setup' : 'home')),
        child: child,
      ),
    );
  }
}

/// Shown for the few hundred ms before settings and saved hosts arrive. Same
/// colour as the Android launch window; the mark fades in only if loading is slow.
class _Splash extends StatefulWidget {
  const _Splash();

  @override
  State<_Splash> createState() => _SplashState();
}

class _SplashState extends State<_Splash> {
  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(Theme.of(context).brightness),
      child: AppBackdrop(
        child: Center(
          child: AnimatedOpacity(
            opacity: _visible ? 1 : 0,
            duration: AppMotion.of(context, AppMotion.slow),
            child: const BrandMark(size: 64, tile: true),
          ),
        ),
      ),
    );
  }
}
