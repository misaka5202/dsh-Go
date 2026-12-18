// Older app versions could save the session-only Auto preset as the default
// for new chats (`permission.defaultPreset: auto`; #26 stopped offering it).
// The helper below takes that value out of a `cordis.patch.yml` text.

import 'package:yaml/yaml.dart';

/// [patch] without `defaultPreset: auto` in its `permission` rows (the whole
/// `config` when that is all it holds), or null when there is none or it is
/// not laid out one field per line, as DSH writes it.
String? withoutAutoDefaultPreset(String patch) {
  final Object? rows;
  try {
    rows = loadYaml(patch);
  } on YamlException {
    return null;
  }
  if (rows is! YamlList) return null;
  final cuts = <(int, int)>[];
  for (final row in rows.nodes) {
    if (row is! YamlMap || row['id'] != 'permission' || row.containsKey('insert')) continue;
    final config = row.nodes['config'];
    if (config is! YamlMap || config['defaultPreset'] != 'auto') continue;
    final (owner, field) = config.length == 1 ? (row, 'config') : (config, 'defaultPreset');
    final key = owner.nodes.keys.cast<YamlNode>().firstWhere((k) => k.value == field).span.start.offset;
    final value = config.nodes['defaultPreset']!.span.end.offset;
    final start = patch.lastIndexOf('\n', key) + 1;
    final newline = patch.indexOf('\n', value);
    final end = newline < 0 ? patch.length : newline + 1;
    final rest = patch.substring(value, end).trim();
    if (patch.substring(start, key).trim().isNotEmpty || rest.isNotEmpty && !rest.startsWith('#')) return null;
    cuts.add((start, end));
  }
  if (cuts.isEmpty) return null;
  var out = patch;
  for (final (start, end) in cuts.reversed) {
    out = out.replaceRange(start, end, '');
  }
  return out;
}
