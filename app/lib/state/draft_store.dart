import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'attachments.dart';
import 'draft_files.dart';

/// What is in the composer of one conversation and not sent yet.
class ChatDraft {
  const ChatDraft({this.text = '', this.attachments = const [], required this.updatedAt});

  final String text;
  final List<DraftAttachment> attachments;
  final DateTime updatedAt;
}

class DraftState {
  const DraftState({this.drafts = const {}, this.loaded = false});

  /// By session id; `new` is the new-chat screen.
  final Map<String, ChatDraft> drafts;

  /// The saved texts are in (they arrive a moment after launch).
  final bool loaded;
}

/// Composer drafts per conversation. The latest 30 survive a restart, picked
/// files included: they sit in [DraftFiles] so the tray comes back whole.
class DraftStore extends Notifier<DraftState> {
  static const preferenceKey = 'chat_drafts_v1';
  static const limit = 30;

  Timer? _write;
  final _forgotten = <String>{};
  final _persisted = <String>{};
  /// Drafts the person touched since launch: their text outranks the disk copy
  /// that lands a moment later.
  final _touched = <String>{};
  bool _legacyCleared = false;
  late Future<void> _restored;
  late Future<void> _files;

  @override
  DraftState build() {
    ref.onDispose(() => _write?.cancel());
    _restored = _restore();
    _files = _restoreFiles();
    return const DraftState();
  }

  Future<void> _restore() async {
    // Text first: the composer is usable while the picked files are read back.
    final restored = <String, ChatDraft>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(preferenceKey);
      if (raw != null) {
        for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map).entries) {
          final text = value['t'] as String? ?? '';
          if (text.isEmpty) continue;
          restored[key as String] = ChatDraft(
            text: text,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(value['at'] as int? ?? 0),
          );
        }
      }
    } catch (_) {
      // No preferences backend (tests): the disk copy is the only record.
    }
    _publish(restored, markLoaded: true);
  }

  /// The picked files, which can be hundreds of megabytes: they land after the
  /// composer is already usable, and never override what was typed since.
  Future<void> _restoreFiles() async {
    final Map<String, StoredDraft> stored;
    try {
      stored = await ref.read(draftFilesProvider).load();
    } catch (_) {
      // No support directory (tests, a locked store): keep the text.
      return;
    }
    _persisted.addAll(stored.keys);
    if (!ref.mounted || stored.isEmpty) return;
    final merged = {
      ...state.drafts,
      for (final MapEntry(:key, :value) in stored.entries)
        if (!_touched.contains(key))
          key: ChatDraft(
            text: value.text,
            attachments: value.attachments,
            updatedAt: value.updatedAt,
          ),
    };
    state = DraftState(drafts: _latest(merged), loaded: state.loaded);
  }

  /// Both halves of the saved drafts are in.
  Future<void> settled() async {
    await _restored;
    await _files;
  }

  void _publish(Map<String, ChatDraft> restored, {bool markLoaded = false}) {
    if (!ref.mounted) return;
    final merged = {...restored, ...state.drafts}..removeWhere((key, _) => _forgotten.contains(key));
    state = DraftState(drafts: _latest(merged), loaded: markLoaded || state.loaded);
  }

  Map<String, ChatDraft> _latest(Map<String, ChatDraft> drafts) {
    final entries = drafts.entries.toList()..sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
    return Map.unmodifiable(Map.fromEntries(entries.take(limit)));
  }

  /// Empty text and no attachments drops the slot.
  void save(String key, String text, List<DraftAttachment> attachments) {
    if (_forgotten.contains(key)) return;
    final current = state.drafts[key];
    if ((current?.text ?? '') == text && listEquals(current?.attachments ?? const [], attachments)) {
      return;
    }
    _touched.add(key);
    final next = {...state.drafts};
    if (text.isEmpty && attachments.isEmpty) {
      next.remove(key);
    } else {
      next[key] = ChatDraft(text: text, attachments: List.unmodifiable(attachments), updatedAt: DateTime.now());
    }
    state = DraftState(drafts: _latest(next), loaded: state.loaded);
    _write?.cancel();
    _write = Timer(const Duration(milliseconds: 400), () => unawaited(flush()));
  }

  void clear(String key) => save(key, '', const []);

  /// A deleted session cannot regain a draft through a late preferences load
  /// or the outgoing chat screen's save-on-selection/dispose callback.
  void forget(String key) {
    _forgotten.add(key);
    state = DraftState(drafts: Map.unmodifiable({...state.drafts}..remove(key)), loaded: state.loaded);
    _write?.cancel();
    _write = Timer(const Duration(milliseconds: 400), () => unawaited(flush()));
  }

  /// Writes the drafts now (also done 400 ms after the last change).
  Future<void> flush() async {
    _write?.cancel();
    _write = null;
    // Writing before the saved drafts are in would drop them.
    await _restored;
    if (!ref.mounted) return;
    final files = ref.read(draftFilesProvider);
    final drafts = state.drafts;
    try {
      for (final MapEntry(:key, :value) in drafts.entries) {
        await files.write(
          key,
          StoredDraft(text: value.text, updatedAt: value.updatedAt, attachments: value.attachments),
        );
        _persisted.add(key);
      }
      // A slot that emptied (sent, cleared, deleted session) leaves no folder.
      for (final key in _persisted.toList()) {
        if (drafts.containsKey(key)) continue;
        await files.write(key, null);
        _persisted.remove(key);
      }
      // A draft written by the build that saved text alone must not come back
      // from the preferences copy once the disk copy holds it.
      if (!_legacyCleared) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(preferenceKey);
          _legacyCleared = true;
        } catch (_) {
          // Read-only store: the merge still skips what the disk already has.
        }
      }
    } catch (_) {
      // A full disk must not cost the draft that is still in memory.
    }
  }
}

final draftStoreProvider = NotifierProvider<DraftStore, DraftState>(DraftStore.new);
