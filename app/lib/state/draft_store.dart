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
  late Future<void> _restored;

  @override
  DraftState build() {
    ref.onDispose(() => _write?.cancel());
    _restored = _restore();
    return const DraftState();
  }

  Future<void> _restore() async {
    final restored = <String, ChatDraft>{};
    try {
      final stored = await ref.read(draftFilesProvider).load();
      for (final MapEntry(:key, :value) in stored.entries) {
        restored[key] = ChatDraft(
          text: value.text,
          attachments: value.attachments,
          updatedAt: value.updatedAt,
        );
      }
      _persisted.addAll(stored.keys);
    } catch (_) {
      // No support directory (tests, a locked store): start empty.
    }
    // Drafts written by a build that saved text alone still arrive.
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(preferenceKey);
      if (raw != null) {
        for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map).entries) {
          final text = value['t'] as String? ?? '';
          if (text.isEmpty || restored.containsKey(key)) continue;
          restored[key as String] = ChatDraft(
            text: text,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(value['at'] as int? ?? 0),
          );
        }
      }
    } catch (_) {
      // No preferences backend: the disk copy is the only record.
    }
    if (!ref.mounted) return;
    // Anything typed before the load finished wins.
    state = DraftState(
      drafts: _latest({...restored, ...state.drafts}..removeWhere((key, _) => _forgotten.contains(key))),
      loaded: true,
    );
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
    } catch (_) {
      // A full disk must not cost the draft that is still in memory.
    }
  }
}

final draftStoreProvider = NotifierProvider<DraftStore, DraftState>(DraftStore.new);
