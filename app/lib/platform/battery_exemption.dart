import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'platform_bridge.dart';

/// Whether Android leaves DSH out of battery optimization; null without the
/// native side.
final batteryExemptProvider = FutureProvider<bool?>(
  (ref) => ref.watch(platformBridgeProvider).batteryExempt(),
);
