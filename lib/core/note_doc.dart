// A note written in Lockbox: rich text (Quill "Delta" format) plus an
// optional page colour.
//
// Stored as a normal Word document (.docx), so a restored note opens in
// Word, Google Docs, LibreOffice, WPS and other word processors. Lockbox
// also keeps its own exact copy of the note inside the .docx
// ("lockbox/note.json"), so adding the file back gives the same note,
// formatting included. If another app changed the document since, the
// copy no longer matches and the file is treated as an ordinary document.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

const kDocxMime =
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

class NoteDoc {
  NoteDoc({List<dynamic>? ops, this.bg}) : ops = ops ?? [{'insert': '\n'}];

  /// The text and its formatting (Quill Delta operations).
  final List<dynamic> ops;

  /// Page colour (ARGB), or null for the system theme (light/dark).
  int? bg;

  static const version = 1;
  static const _jsonPart = 'lockbox/note.json';

  // ------------------------------------------------------------ encoding

  /// The note as a .docx file.
  Uint8List encode() {
    final document = utf8.encode(_documentXml());
    final json = utf8.encode(jsonEncode({
      'lockboxNote': version,
      if (bg != null) 'bg': bg,
      'docCrc': getCrc32(document),
      'doc': ops,
    }));
    final a = Archive()
      ..addFile(ArchiveFile.string('[Content_Types].xml', _contentTypes))
      ..addFile(ArchiveFile.string('_rels/.rels', _rootRels))
      ..addFile(ArchiveFile.bytes('word/document.xml', document))
      ..addFile(ArchiveFile.string('word/_rels/document.xml.rels', _documentRels))
      ..addFile(ArchiveFile.string('word/styles.xml', _styles))
      ..addFile(ArchiveFile.string('word/settings.xml', _settings))
      ..addFile(ArchiveFile.string('word/numbering.xml', _numberingXml()))
      ..addFile(ArchiveFile.bytes(_jsonPart, json));
    return ZipEncoder().encodeBytes(a);
  }

  /// Reads a note made by Lockbox (a .docx, or the plain JSON used by the
  /// first test version). Throws if [bytes] isn't one.
  static NoteDoc decode(Uint8List bytes) {
    final n = tryDecode(bytes);
    if (n == null) throw const FormatException('not a Lockbox note');
    return n;
  }

  static NoteDoc? tryDecode(Uint8List bytes) {
    try {
      if (bytes.isNotEmpty && bytes[0] == 0x7B /* { */) {
        return _fromJson(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
      }
      final a = ZipDecoder().decodeBytes(bytes);
      final part = a.find(_jsonPart);
      final doc = a.find('word/document.xml');
      if (part == null || doc == null) return null;
      final j = jsonDecode(utf8.decode(part.content)) as Map<String, dynamic>;
      // Changed by another app since Lockbox saved it: not ours any more.
      if (j['docCrc'] != getCrc32(doc.content)) return null;
      return _fromJson(j);
    } catch (_) {
      return null;
    }
  }

  static NoteDoc _fromJson(Map<String, dynamic> j) {
    if (j['lockboxNote'] == null) throw const FormatException('not a note');
    final ops = (j['doc'] as List?) ?? const [];
    return NoteDoc(ops: ops.isEmpty ? null : List.of(ops), bg: (j['bg'] as num?)?.toInt());
  }

  // ------------------------------------------------------------ text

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

  // ------------------------------------------------------------ Word XML

  /// Splits the note into paragraphs: runs of text + the paragraph's list
  /// type (bullet / ordered / checked / unchecked).
  List<({List<(String, Map)> runs, String? list})> get _lines {
    final lines = <({List<(String, Map)> runs, String? list})>[];
    var runs = <(String, Map)>[];
    for (final op in ops) {
      if (op is! Map) continue;
      final ins = op['insert'];
      if (ins is! String) continue;
      final attrs = (op['attributes'] as Map?) ?? const {};
      final parts = ins.split('\n');
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].isNotEmpty) runs.add((parts[i], attrs));
        if (i < parts.length - 1) {
          // A line break ends the paragraph; its attributes are the line's.
          lines.add((runs: runs, list: attrs['list'] as String?));
          runs = [];
        }
      }
    }
    if (runs.isNotEmpty) lines.add((runs: runs, list: null));
    return lines;
  }

  /// numId for each numbered list: every separate numbered list starts at 1.
  List<int> _orderedStarts() {
    final ids = <int>[];
    String? prev;
    var next = 2;
    for (final l in _lines) {
      if (l.list == 'ordered' && prev != 'ordered') ids.add(next++);
      prev = l.list;
    }
    return ids;
  }

  String _documentXml() {
    final b = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<w:document xmlns:w="$_w">');
    if (bg != null) b.write('<w:background w:color="${_hex(bg!)}"/>');
    b.write('<w:body>');
    final starts = _orderedStarts();
    var ordered = -1;
    String? prev;
    for (final l in _lines) {
      b.write('<w:p><w:pPr>');
      if (l.list == 'bullet') {
        b.write('<w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr>');
      } else if (l.list == 'ordered') {
        if (prev != 'ordered') ordered++;
        b.write('<w:numPr><w:ilvl w:val="0"/><w:numId w:val="${starts[ordered]}"/></w:numPr>');
      } else if (l.list == 'checked' || l.list == 'unchecked') {
        b.write('<w:ind w:left="720" w:hanging="360"/>');
      }
      b.write('</w:pPr>');
      if (l.list == 'checked' || l.list == 'unchecked') {
        // Word processors have no shared checkbox list: a box symbol works everywhere.
        b.write(_run(l.list == 'checked' ? '\u2611 ' : '\u2610 ', const {}));
      }
      for (final (text, attrs) in l.runs) {
        b.write(_run(text, attrs));
      }
      b.write('</w:p>');
      prev = l.list;
    }
    b.write('<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" '
        'w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>');
    b.write('</w:body></w:document>');
    return b.toString();
  }

  static String _run(String text, Map attrs) {
    final p = StringBuffer();
    if (attrs['bold'] == true) p.write('<w:b/>');
    if (attrs['italic'] == true) p.write('<w:i/>');
    if (attrs['underline'] == true) p.write('<w:u w:val="single"/>');
    if (attrs['strike'] == true) p.write('<w:strike/>');
    final color = _cssColor(attrs['color']);
    if (color != null) p.write('<w:color w:val="$color"/>');
    final size = _points(attrs['size']);
    if (size != null) p.write('<w:sz w:val="${(size * 2).round()}"/><w:szCs w:val="${(size * 2).round()}"/>');
    final hi = _cssColor(attrs['background']);
    if (hi != null) p.write('<w:shd w:val="clear" w:color="auto" w:fill="$hi"/>');
    final props = p.isEmpty ? '' : '<w:rPr>$p</w:rPr>';
    return '<w:r>$props<w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';
  }

  /// Text size in points. In Lockbox the normal size is 16, which is 12 pt
  /// in a word processor; other sizes keep the same proportion.
  static double? _points(Object? size) {
    final px = switch (size) {
      'small' => 12.0,
      'large' => 24.0,
      'huge' => 36.0,
      num n => n.toDouble(),
      String s => double.tryParse(s),
      _ => null,
    };
    if (px == null || px <= 0) return null;
    return px * 0.75;
  }

  /// "#FFE53935" / "#E53935" / "#e53935" → "E53935".
  static String? _cssColor(Object? v) {
    if (v is! String) return null;
    var h = v.trim().replaceFirst('#', '');
    if (h.length == 8) h = h.substring(2);
    if (h.length != 6 || int.tryParse(h, radix: 16) == null) return null;
    return h.toUpperCase();
  }

  static String _hex(int argb) => (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll(RegExp('[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '');

  String _numberingXml() {
    final b = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<w:numbering xmlns:w="$_w">')
      ..write('<w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="singleLevel"/>'
          '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
          '<w:lvlText w:val="\u2022"/><w:lvlJc w:val="left"/>'
          '<w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>')
      ..write('<w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="singleLevel"/>'
          '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/>'
          '<w:lvlText w:val="%1."/><w:lvlJc w:val="left"/>'
          '<w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>')
      ..write('<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>');
    for (final id in _orderedStarts()) {
      b.write('<w:num w:numId="$id"><w:abstractNumId w:val="1"/>'
          '<w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>');
    }
    b.write('</w:numbering>');
    return b.toString();
  }

  static const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

  static const _contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="json" ContentType="application/json"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>'
      '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
      '</Types>';

  static const _rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

  static const _documentRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>'
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>'
      '</Relationships>';

  static const _styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="$_w">'
      '<w:docDefaults><w:rPrDefault><w:rPr>'
      '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Calibri" w:cs="Calibri"/>'
      '<w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="80" w:line="264" w:lineRule="auto"/></w:pPr></w:pPrDefault>'
      '</w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
      '</w:styles>';

  /// displayBackgroundShape: Word shows the page colour.
  static const _settings = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:settings xmlns:w="$_w"><w:displayBackgroundShape/></w:settings>';
}
