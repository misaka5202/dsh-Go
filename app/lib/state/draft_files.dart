import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'attachments.dart';

/// One conversation's unsent composer content, as it rests on disk.
class StoredDraft {
  const StoredDraft({required this.text, required this.updatedAt, required this.attachments});

  final String text;
  final DateTime updatedAt;
  final List<DraftAttachment> attachments;
}

/// Where unsent drafts wait out an app restart, one folder per conversation.
///
/// Text alone used to be all that survived, which lost the files the user had
/// already picked: the picker's selection is bytes in the draft tray, and a
/// restart is exactly when the tray is rebuilt.
abstract class DraftFiles {
  /// Every stored draft, by conversation key.
  Future<Map<String, StoredDraft>> load();

  /// Replaces what [key] holds; `null` (or an empty draft) removes it.
  Future<void> write(String key, StoredDraft? draft);
}

/// Disk layout: `<app support>/drafts/<encoded key>/draft.json` plus one
/// `attN.bin` per attachment, so typing never rewrites a picked file.
class DiskDraftFiles implements DraftFiles {
  /// Keeps the folder from growing without bound on a phone that accumulates
  /// conversations; the oldest drafts go first.
  static const maxStoredBytes = 1024 * 1024 * 1024;

  static const _manifest = 'draft.json';

  Future<Directory> _root() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}drafts');
  }

  static String _folder(String key) => Uri.encodeComponent(key);

  static File _file(Directory dir, String name) =>
      File('${dir.path}${Platform.pathSeparator}$name');

  @override
  Future<Map<String, StoredDraft>> load() async {
    final stored = <String, StoredDraft>{};
    final root = await _root();
    if (!await root.exists()) return stored;
    await for (final entity in root.list()) {
      if (entity is! Directory) continue;
      final key = Uri.decodeComponent(entity.path.split(Platform.pathSeparator).last);
      final draft = await _read(entity);
      if (draft != null) stored[key] = draft;
    }
    return stored;
  }

  @override
  Future<void> write(String key, StoredDraft? draft) async {
    final root = await _root();
    final dir = Directory('${root.path}${Platform.pathSeparator}${_folder(key)}');
    if (draft == null || (draft.text.isEmpty && draft.attachments.isEmpty)) {
      if (await dir.exists()) await dir.delete(recursive: true);
      return;
    }
    await dir.create(recursive: true);
    final previous = await _entries(dir);
    final entries = <Map<String, Object?>>[];
    for (var i = 0; i < draft.attachments.length; i++) {
      final attachment = draft.attachments[i];
      final name = 'att$i.bin';
      final file = _file(dir, name);
      final before = previous.length > i ? previous[i] : null;
      // Same name and size at the same slot: the file on disk is already it.
      final reused = before != null &&
          before['n'] == attachment.name &&
          before['s'] == attachment.size &&
          await file.exists();
      if (!reused) await file.writeAsBytes(attachment.bytes, flush: false);
      entries.add({
        'n': attachment.name,
        'm': attachment.mediaType,
        's': attachment.size,
        'f': name,
      });
    }
    for (var i = draft.attachments.length; i < previous.length; i++) {
      final stale = _file(dir, 'att$i.bin');
      if (await stale.exists()) await stale.delete();
    }
    await _file(dir, _manifest).writeAsString(jsonEncode({
      't': draft.text,
      'at': draft.updatedAt.millisecondsSinceEpoch,
      'a': entries,
    }));
    await _prune(root, keep: key);
  }

  Future<StoredDraft?> _read(Directory dir) async {
    final manifest = _file(dir, _manifest);
    if (!await manifest.exists()) return null;
    final decoded = jsonDecode(await manifest.readAsString());
    if (decoded is! Map) return null;
    final attachments = <DraftAttachment>[];
    final listed = decoded['a'] as List? ?? const [];
    for (final Object? entry in listed) {
      if (entry is! Map) continue;
      final name = entry['f'] as String?;
      if (name == null) continue;
      final file = _file(dir, name);
      final size = entry['s'] as int? ?? -1;
      // A half-written file is a file the user never picked.
      if (!await file.exists() || await file.length() != size) continue;
      attachments.add(DraftAttachment(
        name: entry['n'] as String? ?? 'file',
        bytes: await file.readAsBytes(),
        mediaType: entry['m'] as String?,
      ));
    }
    return StoredDraft(
      text: decoded['t'] as String? ?? '',
      updatedAt: DateTime.fromMillisecondsSinceEpoch(decoded['at'] as int? ?? 0),
      attachments: List.unmodifiable(attachments),
    );
  }

  Future<List<Map<String, Object?>>> _entries(Directory dir) async {
    final manifest = _file(dir, _manifest);
    if (!await manifest.exists()) return const [];
    try {
      final decoded = jsonDecode(await manifest.readAsString());
      final listed = decoded is Map ? decoded['a'] as List? : null;
      return [
        for (final Object? e in listed ?? const [])
          if (e is Map) e.cast<String, Object?>(),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Drops the least recently touched drafts until the folder fits the budget.
  Future<void> _prune(Directory root, {required String keep}) async {
    if (!await root.exists()) return;
    final folders = <(Directory, int, DateTime)>[];
    var total = 0;
    await for (final entity in root.list()) {
      if (entity is! Directory) continue;
      var size = 0;
      DateTime touched = DateTime.fromMillisecondsSinceEpoch(0);
      await for (final child in entity.list()) {
        if (child is! File) continue;
        size += await child.length();
        if (child.path.endsWith(_manifest)) {
          try {
            final decoded = jsonDecode(await child.readAsString());
            final at = decoded is Map ? decoded['at'] as int? : null;
            if (at != null) touched = DateTime.fromMillisecondsSinceEpoch(at);
          } catch (_) {
            // An unreadable manifest makes the folder the oldest candidate.
          }
        }
      }
      total += size;
      folders.add((entity, size, touched));
    }
    if (total <= maxStoredBytes) return;
    folders.sort((a, b) => a.$3.compareTo(b.$3));
    for (final (dir, size, _) in folders) {
      if (total <= maxStoredBytes) break;
      if (dir.path == '${root.path}${Platform.pathSeparator}${_folder(keep)}') continue;
      try {
        await dir.delete(recursive: true);
        total -= size;
      } catch (_) {
        // Something else holds it; the next write tries again.
      }
    }
  }
}

/// Keeps drafts for the lifetime of the container (tests, and a platform with
/// no support directory).
@visibleForTesting
class MemoryDraftFiles implements DraftFiles {
  final Map<String, StoredDraft> saved = {};

  @override
  Future<Map<String, StoredDraft>> load() async => Map.of(saved);

  @override
  Future<void> write(String key, StoredDraft? draft) async {
    if (draft == null || (draft.text.isEmpty && draft.attachments.isEmpty)) {
      saved.remove(key);
    } else {
      saved[key] = draft;
    }
  }
}

final draftFilesProvider = Provider<DraftFiles>((ref) => DiskDraftFiles());
