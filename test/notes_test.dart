// Notes: written and formatted in Lockbox, saved encrypted as you type,
// shown as a tile, and saved when Lockbox locks.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockbox/core/crypto.dart';
import 'package:lockbox/core/note_doc.dart';
import 'package:lockbox/core/vault.dart';
import 'package:lockbox/state/app_state.dart';
import 'package:lockbox/state/importer.dart';
import 'package:lockbox/platform/native.dart' show PickedFile;
import 'package:lockbox/ui/library_screen.dart';
import 'package:lockbox/ui/note_editor.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('lockbox_notes_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('note file format: text, formatting and page colour round-trip', () {
    final doc = NoteDoc(ops: [
      {'insert': 'Shopping', 'attributes': {'bold': true}},
      {'insert': '\n'},
      {'insert': 'Milk'},
      {'insert': '\n', 'attributes': {'list': 'unchecked'}},
    ], bg: 0xFFFFF59D);
    final back = NoteDoc.decode(doc.encode());
    expect(back.ops, doc.ops);
    expect(back.bg, 0xFFFFF59D);
    expect(back.title, 'Shopping');
    expect(back.plainText, 'Shopping\nMilk\n');
  });

  Future<AppState> vault(WidgetTester tester) async {
    late AppState app;
    await tester.runAsync(() async {
      final dir = p.join(tmp.path, 'v');
      final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
      await v.lock();
      app = AppState()..vaultDir = dir;
      await app.unlock('pw');
      await app.backgroundDone();
    });
    return app;
  }

  Widget host(AppState app) => ChangeNotifierProvider.value(
      value: app,
      child: const MaterialApp(
        localizationsDelegates: [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          FlutterQuillLocalizations.delegate,
        ],
        home: LibraryScreen(),
      ));

  testWidgets('new note: type, format, autosave, reopen', (tester) async {
    final app = await vault(tester);
    await tester.pumpWidget(host(app));
    await tester.pump();

    // "New note" button opens an empty note.
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Show menu'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('New note'));
      for (var i = 0; i < 200 && find.byType(QuillEditor).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.byType(QuillEditor), findsOneWidget);

    final state = tester.state<NoteEditorScreenState>(find.byType(NoteEditorScreen));
    final c = state.debugController!;
    c.replaceText(0, 0, 'Trip ideas\nBeach\nMountains\n', null);
    c.formatText(0, 10, Attribute.bold);
    c.formatText(0, 10, Attribute.fromKeyValue('size', '28')!);
    c.formatText(11, 1, Attribute.ul); // "Beach" → bullet
    c.formatText(17, 1, Attribute.unchecked); // "Mountains" → checkbox
    await tester.pump();
    expect(find.text('Trip ideas'), findsWidgets, reason: 'title in the top bar');

    // Saves by itself shortly after typing stops.
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 200 && app.vault.data.items.single.displayName != 'Trip ideas'; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    final item = app.vault.data.items.single;
    expect(item.isNote, isTrue);
    expect(item.displayName, 'Trip ideas');
    expect(item.notePreview, contains('Mountains'));
    final saved = await tester.runAsync(() => app.readNote(item));
    expect(saved!.ops.toString(), contains('bold: true'));
    expect(saved.ops.toString(), contains('list: unchecked'));

    // Back in the gallery, the note shows as a tile with its title.
    await tester.pageBack();
    await tester.pumpAndSettle();
    // The tile updates when the save finishes (real disk time).
    for (var i = 0; i < 100 && find.text('Trip ideas').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(find.text('Trip ideas'), findsWidgets);
    expect(find.byType(NoteTile), findsOneWidget);
    // Search finds words inside the note.
    app.setQuery(app.query.copyWith(text: 'mountain'));
    await tester.pump();
    expect(find.byType(NoteTile), findsOneWidget);
  });

  testWidgets('locking saves what was just typed', (tester) async {
    final app = await vault(tester);
    final item = await tester.runAsync(() => app.createNote());
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            FlutterQuillLocalizations.delegate,
          ],
          home: NoteEditorScreen(item: item!),
        )));
    await tester.runAsync(() async {
      for (var i = 0; i < 200 && find.byType(QuillEditor).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    final c = tester.state<NoteEditorScreenState>(find.byType(NoteEditorScreen)).debugController!;
    c.replaceText(0, 0, 'Secret plan', null);
    await tester.pump(const Duration(milliseconds: 100)); // before the autosave
    final dir = app.vaultDir;
    await tester.runAsync(() => app.lock());
    final reopened = await tester.runAsync(() => Vault.open(dir!, 'pw'));
    final note = reopened!.data.items.single;
    expect(note.displayName, 'Secret plan');
    final doc = NoteDoc.decode((await tester.runAsync(() => reopened.readContents(note)))!);
    expect(doc.plainText, startsWith('Secret plan'));
    await tester.runAsync(() => reopened.lock());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a note left empty is not kept', (tester) async {
    final app = await vault(tester);
    await tester.pumpWidget(host(app));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Show menu'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('New note'));
      for (var i = 0; i < 200 && find.byType(QuillEditor).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(app.vault.data.items, hasLength(1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    for (var i = 0; i < 200 && app.vault.data.items.isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(app.vault.data.items, isEmpty);
  });

  test('a restored note (.docx) added back becomes a note again', () async {
    final dir = p.join(tmp.path, 'imp');
    final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
    final note = File(p.join(tmp.path, 'Packing.docx'))
      ..writeAsBytesSync(NoteDoc(ops: [{'insert': 'Packing\nSocks\n'}], bg: 0xFFBBDEFB).encode());
    final other = File(p.join(tmp.path, 'Report.docx'))..writeAsBytesSync([80, 75, 3, 4, 0, 0]);
    await Importer(v).run([
      PickedFile(name: 'Packing.docx', path: note.path, size: note.lengthSync()),
      PickedFile(name: 'Report.docx', path: other.path, size: other.lengthSync()),
    ], deleteOriginals: false);
    final byName = {for (final i in v.data.items) i.name: i};
    expect(byName['Packing.docx']!.isNote, isTrue);
    expect(byName['Packing.docx']!.displayName, 'Packing');
    expect(byName['Packing.docx']!.notePreview, contains('Socks'));
    expect(byName['Packing.docx']!.noteBg, 0xFFBBDEFB);
    expect(byName['Report.docx']!.isNote, isFalse, reason: 'other documents stay files');
    await v.lock();
  });
}
