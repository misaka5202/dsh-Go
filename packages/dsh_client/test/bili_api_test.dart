// Parsing of the `bili/segments` projection served by the dsh-go gate: the
// sheet only shows metadata, so the shapes must survive a lossy Host response
// (missing fields, a block without an id) without throwing.

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  test('page keeps the blocks and the session totals', () {
    final page = BiliSegmentsPage.fromJson({
      'ok': true,
      'segments': [
        {
          'blockId': 'b62',
          'tier': 2,
          'topic': 'Auth flow',
          'startRef': 'm00003',
          'endRef': 'm00206',
          'compressedTokens': 40000,
          'summaryTokens': 2000,
          'directMessageCount': 12,
          'active': true,
        },
        {'blockId': 'b63', 'tier': 1, 'startRef': 'm00210'},
        {'tier': 3},
      ],
      'session': {
        'foldCount': 2,
        'tokensSaved': 38000,
        'cacheHitPct': 78,
        'blocks': 62,
        'live': true,
        'contextBest': {'tokens': 153233, 'calibrated': true},
        'contextWindow': 1048576,
      },
    });

    expect(page.available, isTrue);
    expect(page.reason, isEmpty);
    expect(page.segments, hasLength(2));

    final first = page.segments.first;
    expect(first.blockId, 'b62');
    expect(first.tier, 2);
    expect(first.refs, 'm00003–m00206');
    expect(first.savingsRatio, closeTo(0.95, 1e-9));
    expect(first.active, isTrue);

    final partial = page.segments.last;
    expect(partial.tier, 1);
    expect(partial.refs, 'm00210');
    expect(partial.savingsRatio, 0);
    expect(partial.topic, isEmpty);

    expect(page.stats.foldCount, 2);
    expect(page.stats.tokensSaved, 38000);
    expect(page.stats.cacheHitPct, 78);
    expect(page.stats.live, isTrue);
    expect(page.stats.contextFill, closeTo(153233 / 1048576, 1e-9));
    expect(page.stats.contextCalibrated, isTrue);
  });

  test('a Host without the plugin reports unavailable instead of failing', () {
    final page = BiliSegmentsPage.fromJson({'ok': false, 'reason': 'plugin-not-installed'});

    expect(page.available, isFalse);
    expect(page.reason, 'plugin-not-installed');
    expect(page.segments, isEmpty);
    expect(page.stats.foldCount, 0);
  });

  test('an empty payload stays a valid empty page', () {
    final page = BiliSegmentsPage.fromJson(null);

    expect(page.available, isFalse);
    expect(page.reason, 'unavailable');
    expect(page.segments, isEmpty);
    expect(page.stats.contextFill, isNull);
  });
}
