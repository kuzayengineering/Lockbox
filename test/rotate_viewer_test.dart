// Rotate button in the viewer: turns the photo at once and saves the file
// turned (JPEG orientation), with a new thumbnail and size.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lockbox/core/crypto.dart';
import 'package:lockbox/core/models.dart';
import 'package:lockbox/core/photo_rotate.dart';
import 'package:lockbox/core/vault.dart';
import 'package:lockbox/state/app_state.dart';
import 'package:lockbox/ui/viewer_screen.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('lockbox_rotate_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<AppState> vaultWithPhoto(WidgetTester tester) async {
    late AppState app;
    await tester.runAsync(() async {
      final dir = p.join(tmp.path, 'v');
      final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
      final jpg = File(p.join(tmp.path, 'a.jpg'))
        ..writeAsBytesSync(img.encodeJpg(img.Image(width: 400, height: 300)));
      v.data.items.add(MediaItem(
        id: 'p0',
        blobId: await v.storeFile(jpg.path),
        thumbId: await v.storeThumbnail(jpg.readAsBytesSync()),
        name: 'photo.jpg',
        kind: MediaKind.photo,
        mimeType: 'image/jpeg',
        sizeBytes: jpg.lengthSync(),
        addedAt: DateTime(2024),
        width: 400,
        height: 300,
      ));
      await v.save();
      await v.lock();
      app = AppState()..vaultDir = dir;
      await app.unlock('pw');
      await app.backgroundDone();
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(home: ViewerScreen(items: [...app.vault.data.items], initialIndex: 0)),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    return app;
  }

  Future<void> waitSaved(WidgetTester tester, AppState app) async {
    await tester.pump(const Duration(seconds: 1)); // taps have stopped
    for (var i = 0; i < 100 && app.pendingTurns.value.isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.pump();
  }

  /// Locks while letting both clocks of the test run.
  Future<void> lockNow(WidgetTester tester, AppState app) async {
    // In the app, locking closes the viewer (the test has no lock screen).
    await tester.pumpWidget(const SizedBox());
    var finished = false;
    app.lock().then((_) => finished = true);
    for (var i = 0; i < 200 && !finished; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finished, isTrue);
    await tester.pump(const Duration(seconds: 1));
  }

  int shownTurns(WidgetTester tester) =>
      tester.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns;

  testWidgets('rotate turns the photo and saves it turned', (tester) async {
    final app = await vaultWithPhoto(tester);
    final item = app.vault.data.items.single;
    final oldThumb = item.thumbId;

    await tester.tap(find.text('Rotate'));
    await tester.pump();
    expect(shownTurns(tester), 1, reason: 'turns on screen straight away');
    await tester.tap(find.text('Rotate'));
    await tester.tap(find.text('Rotate'));
    await tester.pump();
    expect(shownTurns(tester), 3);

    await waitSaved(tester, app);
    expect(app.pendingTurns.value, isEmpty);
    expect(shownTurns(tester), 0, reason: 'the file itself is turned now');
    expect((item.width, item.height), (300, 400));
    expect(item.thumbId, isNot(oldThumb));
    final bytes = (await tester.runAsync(() => app.vault.readOriginal(item)))!;
    expect(jpegOrientation(bytes), 8, reason: 'three turns clockwise = one anticlockwise');

    // Four turns = back where it was: nothing to save.
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Rotate'));
    }
    final blob = item.blobId;
    await waitSaved(tester, app);
    expect(item.blobId, blob);
    await lockNow(tester, app);
  });

  testWidgets('locking straight after rotating still saves it', (tester) async {
    final app = await vaultWithPhoto(tester);
    final dir = app.vaultDir!;
    await tester.tap(find.text('Rotate'));
    await tester.pump();
    await lockNow(tester, app);
    final v = (await tester.runAsync(() => Vault.open(dir, 'pw')))!;
    final item = v.data.items.single;
    expect((item.width, item.height), (300, 400));
    expect(jpegOrientation((await tester.runAsync(() => v.readOriginal(item)))!), 6);
    await tester.runAsync(() => v.lock());
  });
}
