// A note written in Lockbox: rich text (Quill "Delta" format) plus an
// optional page colour. Stored encrypted like any other file, as JSON:
//   {"lockboxNote": 1, "bg": 4294967295, "doc": [ {"insert": "Hello\n"} ]}

import 'dart:convert';
import 'dart:typed_data';

class NoteDoc {
  NoteDoc({List<dynamic>? ops, this.bg}) : ops = ops ?? [{'insert': '\n'}];

  /// The text and its formatting (Quill Delta operations).
  final List<dynamic> ops;

  /// Page colour (ARGB), or null for the system theme (light/dark).
  int? bg;

  static const version = 1;

  Uint8List encode() => Uint8List.fromList(
      utf8.encode(jsonEncode({'lockboxNote': version, if (bg != null) 'bg': bg, 'doc': ops})));

  static NoteDoc decode(Uint8List bytes) {
    final j = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final ops = (j['doc'] as List?) ?? const [];
    return NoteDoc(ops: ops.isEmpty ? null : List.of(ops), bg: (j['bg'] as num?)?.toInt());
  }

  /// The note as plain text (no formatting).
  String get plainText {
    final b = StringBuffer();
    for (final op in ops) {
      final ins = op is Map ? op['insert'] : null;
      if (ins is String) b.write(ins);
    }
    return b.toString();
  }

  /// First non-empty line, for the note's name.
  String get title {
    for (final line in plainText.split('\n')) {
      final t = line.trim();
      if (t.isNotEmpty) return t.length > 60 ? '${t.substring(0, 60).trimRight()}…' : t;
    }
    return '';
  }

  /// Text kept in the (encrypted) index for the tile and for search.
  String get preview {
    final t = plainText.trim();
    return t.length > 4000 ? t.substring(0, 4000) : t;
  }
}
