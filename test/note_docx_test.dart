// Notes are stored as Word documents (.docx) that other apps can open, with
// Lockbox's own exact copy inside for adding them back.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockbox/core/note_doc.dart';
import 'package:xml/xml.dart';

final sample = NoteDoc(ops: [
  {'insert': 'Trip ideas', 'attributes': {'bold': true, 'size': '28'}},
  {'insert': '\n'},
  {'insert': 'Places we could go, '},
  {'insert': 'cheapest first', 'attributes': {'background': '#FFFFEB3B', 'color': '#FF000000'}},
  {'insert': ' & <soon>.\n'},
  {'insert': 'Beach week'},
  {'insert': '\n', 'attributes': {'list': 'bullet'}},
  {'insert': 'Mountain cabin', 'attributes': {'italic': true}},
  {'insert': '\n', 'attributes': {'list': 'bullet'}},
  {'insert': 'Book flights', 'attributes': {'underline': true}},
  {'insert': '\n', 'attributes': {'list': 'ordered'}},
  {'insert': 'Pack', 'attributes': {'color': '#FFE53935'}},
  {'insert': '\n', 'attributes': {'list': 'ordered'}},
  {'insert': 'Passport'},
  {'insert': '\n', 'attributes': {'list': 'checked'}},
  {'insert': 'Sunscreen'},
  {'insert': '\n', 'attributes': {'list': 'unchecked'}},
  {'insert': 'Second list'},
  {'insert': '\n'},
  {'insert': 'Restarts at one'},
  {'insert': '\n', 'attributes': {'list': 'ordered'}},
], bg: 0xFFFFF59D);

void main() {
  test('a note is a valid Word document with its formatting', () {
    final bytes = sample.encode();
    final zip = ZipDecoder().decodeBytes(bytes);
    for (final part in [
      '[Content_Types].xml', '_rels/.rels', 'word/document.xml',
      'word/_rels/document.xml.rels', 'word/styles.xml', 'word/numbering.xml', 'word/settings.xml',
    ]) {
      final f = zip.find(part);
      expect(f, isNotNull, reason: part);
      XmlDocument.parse(utf8.decode(f!.content)); // well-formed
    }
    final doc = XmlDocument.parse(utf8.decode(zip.find('word/document.xml')!.content));
    final text = doc.findAllElements('w:t').map((e) => e.innerText).join();
    expect(text, contains('Places we could go, cheapest first & <soon>.'));
    expect(text, contains('\u2611 Passport'));
    expect(text, contains('\u2610 Sunscreen'));
    final xml = doc.toXmlString();
    expect(xml, contains('<w:background w:color="FFF59D"/>'));
    expect(xml, contains('<w:b/>'));
    expect(xml, contains('<w:i/>'));
    expect(xml, contains('<w:u w:val="single"/>'));
    expect(xml, contains('<w:sz w:val="42"/>'), reason: '28 in Lockbox = 21 pt');
    expect(xml, contains('<w:color w:val="E53935"/>'));
    expect(xml, contains('w:fill="FFEB3B"'));
    // Two separate numbered lists, each starting at 1.
    final numbering = utf8.decode(zip.find('word/numbering.xml')!.content);
    expect('<w:startOverride'.allMatches(numbering).length, 2);
  });

  test('Lockbox reads its notes back exactly', () {
    final back = NoteDoc.decode(sample.encode());
    expect(back.ops, sample.ops);
    expect(back.bg, sample.bg);
    expect(back.title, 'Trip ideas');
  });

  test('a document changed by another app is not taken as a note', () {
    final zip = ZipDecoder().decodeBytes(sample.encode());
    final edited = Archive();
    for (final f in zip.files) {
      edited.addFile(f.name == 'word/document.xml'
          ? ArchiveFile.string(f.name, utf8.decode(f.content).replaceFirst('Beach', 'Lake'))
          : ArchiveFile.bytes(f.name, f.content));
    }
    expect(NoteDoc.tryDecode(ZipEncoder().encodeBytes(edited)), isNull);
    expect(NoteDoc.tryDecode(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test('write a sample for checking in word processors', () {
    final dir = Platform.environment['NOTE_SAMPLE_DIR'];
    if (dir != null) File('$dir/Trip ideas.docx').writeAsBytesSync(sample.encode());
  });
}
