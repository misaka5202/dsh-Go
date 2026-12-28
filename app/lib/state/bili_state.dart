import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';

/// Compressed blocks of one session, from the `billion-context` plugin.
///
/// The blocks live behind the Host's `dsh-go-gate` proxy (`bili/segments`), so
/// a plain DSH Host answers 404 and the plugin itself is unreachable from the
/// phone. Null then means "no gateway / not indexed", and the sheet hides the
/// section instead of showing an error for a normal configuration.
final biliSegmentsProvider = FutureProvider.autoDispose.family<BiliSegmentsPage?, String>((ref, sessionId) async {
  final conn = ref.watch(activeConnectionProvider).value;
  if (conn == null || sessionId.isEmpty) return null;
  try {
    return await conn.client.biliSegments(sessionId);
  } catch (_) {
    return null;
  }
});
