/// In-place conversation rewind through the Host's dsh-rewind plugin.
///
/// The plugin used to run as the `/rewind-plugin` engine command; that command
/// is retired (the current client offers `/rewind` and `/undo`) and the work
/// goes through an HTTP contract instead. Sending the old command is not an
/// error on the Host: an unknown command resolves to nothing, so the caller
/// saw a silent failure. These calls are the contract the plugin serves:
///
/// ```text
/// POST /api/dsh-rewind/candidates          {sessionId}
/// POST /api/dsh-rewind/v1/preview          {sessionId, seq | messageId}
/// POST /api/dsh-rewind/v1/commit           {sessionId, seq | messageId, headSeq,
///                                          mode: conversation | files | both}
/// ```
///
/// Both routes answer `{ok: true, value}` or `{ok: false, error: {code, message}}`
/// with a status code chosen by the code (404 target-missing, 409 head-changed /
/// turn-running / commit-in-flight, 400 bad-request).
library;

import 'carrier.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

const rewindCandidatesPath = '/api/dsh-rewind/candidates';
const rewindPreviewPath = '/api/dsh-rewind/v1/preview';
const rewindCommitPath = '/api/dsh-rewind/v1/commit';

/// One user message a session can be rewound to (`seq` is its log position).
typedef RewindCandidate = ({int seq, int time, String preview});

/// What a commit would withdraw, as read before it runs.
typedef RewindPreview = ({int headSeq, String text, List<Object?> attachments});

extension RewindApi on DshClient {
  /// The user messages of [sessionId] a rewind may target, newest first.
  Future<List<RewindCandidate>> rewindCandidates(String sessionId) async {
    final value = asMap(await _rewindCall(rewindCandidatesPath, {'sessionId': sessionId}));
    return asListOrEmpty(value?['candidates'])
        .map((raw) {
          final map = asMapOrEmpty(raw);
          return (seq: asInt(map['seq']) ?? -1, time: asInt(map['time']) ?? 0, preview: asString(map['preview']) ?? '');
        })
        .where((candidate) => candidate.seq >= 0)
        .toList(growable: false);
  }

  /// Describes what rewinding to [seq] would withdraw; read-only.
  Future<RewindPreview> previewRewind(String sessionId, int seq) async {
    final value = asMap(await _rewindCall(rewindPreviewPath, {'sessionId': sessionId, 'seq': seq}));
    final headSeq = asInt(value?['headSeq']);
    if (headSeq == null) throw const DshProtocolException('rewind preview carried no headSeq');
    final withdraw = asMapOrEmpty(value?['withdraw']);
    return (
      headSeq: headSeq,
      text: asString(withdraw['text']) ?? '',
      attachments: asListOrEmpty(withdraw['attachments']),
    );
  }

  /// Withdraws [seq] and everything after it from the conversation, keeping
  /// the workspace files. The Host appends a replacement marker to the log;
  /// nothing is deleted. A running turn is cancelled first. Returns whether
  /// the Host confirmed the rewind.
  Future<bool> rewindConversation(String sessionId, int seq) async {
    final preview = await previewRewind(sessionId, seq);
    final value = asMap(
      await _rewindCall(rewindCommitPath, {
        'sessionId': sessionId,
        'seq': seq,
        'headSeq': preview.headSeq,
        'mode': 'conversation',
      }),
    );
    return asMap(value?['conversation'])?['rewound'] == true;
  }

  Future<Object?> _rewindCall(String path, Map<String, Object?> body) async {
    final transport = carrier;
    if (transport is! DshHttpCarrier) {
      throw const DshRemoteException('unavailable', 'this carrier cannot rewind a conversation');
    }
    final response = await transport.connection.postJson(path, body, timeout: const Duration(seconds: 60));
    final decoded = asMap(tryDecodeJson(response.text));
    if (response.statusCode != 200 || decoded?['ok'] != true) {
      final error = asMap(decoded?['error']);
      throw DshRemoteException(
        asString(error?['code']) ?? 'rewind/failed',
        asString(error?['message']) ?? 'rewind request failed (${response.statusCode})',
      );
    }
    return decoded?['value'];
  }
}
