/// Compressed-block inventory of one conversation, for the context sheet.
///
/// The data belongs to the `billion-context` plugin, not to the DSH engine:
/// the plugin owns its block ledger and the HTTP surface is a loopback admin
/// port with an origin guard, so a remote phone cannot read it. The
/// `dsh-go-gate` proxy on the Host therefore serves one endpoint,
/// `bili/segments`, and projects the plugin's session detail down to
/// metadata (`blockId`, `tier`, `topic`, refs, token counts). Block summaries
/// never leave the Host.
///
/// Verified against the running gate (`dsh-go-gate.cjs`, bili 0.1.219):
/// `bili/segments` answers `{ok, reason, segments, session}`.
library;

import 'json.dart';
import 'session_api.dart';

/// One compressed block: what was folded, which messages it spans and how
/// much context it costs.
class BiliSegment {
  const BiliSegment({
    required this.blockId,
    required this.tier,
    required this.topic,
    required this.startRef,
    required this.endRef,
    required this.compressedTokens,
    required this.summaryTokens,
    required this.directMessageCount,
    required this.active,
  });

  static BiliSegment? fromJson(Object? json) {
    final map = asMap(json);
    final blockId = asString(map?['blockId']);
    if (map == null || blockId == null || blockId.isEmpty) return null;
    return BiliSegment(
      blockId: blockId,
      tier: asInt(map['tier']) ?? 1,
      topic: asString(map['topic']) ?? '',
      startRef: asString(map['startRef']) ?? '',
      endRef: asString(map['endRef']) ?? '',
      compressedTokens: asInt(map['compressedTokens']) ?? 0,
      summaryTokens: asInt(map['summaryTokens']) ?? 0,
      directMessageCount: asInt(map['directMessageCount']) ?? 0,
      active: map['active'] == true,
    );
  }

  final String blockId;
  final int tier;
  final String topic;
  final String startRef;
  final String endRef;
  final int compressedTokens;
  final int summaryTokens;
  final int directMessageCount;
  final bool active;

  /// `b1: m00003–m00206`.
  String get refs => endRef.isEmpty ? startRef : '$startRef–$endRef';

  double get savingsRatio =>
      compressedTokens <= 0 ? 0 : (compressedTokens - summaryTokens) / compressedTokens;
}

/// Session-level totals the sheet shows above the block list.
class BiliContextStats {
  const BiliContextStats({
    required this.foldCount,
    required this.tokensSaved,
    required this.cacheHitPct,
    required this.blocks,
    required this.live,
    this.contextBestTokens,
    this.contextWindow,
    this.contextCalibrated = false,
  });

  static BiliContextStats fromJson(Object? json) {
    final map = asMap(json);
    final best = asMap(map?['contextBest']);
    return BiliContextStats(
      foldCount: asInt(map?['foldCount']) ?? 0,
      tokensSaved: asInt(map?['tokensSaved']) ?? 0,
      cacheHitPct: asInt(map?['cacheHitPct']) ?? 0,
      blocks: asInt(map?['blocks']) ?? 0,
      live: map?['live'] == true,
      contextBestTokens: asInt(best?['tokens']),
      contextWindow: asInt(map?['contextWindow']),
      contextCalibrated: best?['calibrated'] == true,
    );
  }

  final int foldCount;
  final int tokensSaved;
  final int cacheHitPct;
  final int blocks;
  final bool live;
  final int? contextBestTokens;
  final int? contextWindow;
  final bool contextCalibrated;

  /// `78.4 %` of the window filled by the best measurement.
  double? get contextFill {
    final tokens = contextBestTokens;
    final window = contextWindow;
    if (tokens == null || window == null || window <= 0) return null;
    return tokens / window;
  }
}

/// `bili/segments` result. [available] is false when the Host has no
/// billion-context plugin (or no gateway) — the sheet then hides the section
/// instead of showing an empty list.
class BiliSegmentsPage {
  const BiliSegmentsPage({
    required this.available,
    required this.segments,
    required this.stats,
    this.reason = '',
  });

  static BiliSegmentsPage fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final ok = map['ok'] == true;
    final rawSegments = asListOrEmpty(map['segments']);
    return BiliSegmentsPage(
      available: ok,
      segments: [for (final raw in rawSegments) ?BiliSegment.fromJson(raw)],
      stats: BiliContextStats.fromJson(map['session']),
      reason: asString(map['reason']) ?? (ok ? '' : 'unavailable'),
    );
  }

  final bool available;
  final List<BiliSegment> segments;
  final BiliContextStats stats;
  final String reason;
}

extension BiliApi on DshClient {
  /// Compressed blocks of [sessionId]. Null when the Host has no gateway for
  /// the plugin (older gate), so callers can hide the section rather than
  /// report an error for a normal configuration.
  Future<BiliSegmentsPage?> biliSegments(String sessionId) async {
    if (sessionId.isEmpty) return null;
    final result = await rpc.call('bili/segments', {'sessionId': sessionId});
    final page = BiliSegmentsPage.fromJson(result);
    if (!page.available && page.reason == 'unavailable') return null;
    return page;
  }
}
