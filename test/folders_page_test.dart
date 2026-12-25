// Folders page (grid of folders, can be the start screen) and the
// Google Photos–style fast scroller on long lists.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockbox/core/crypto.dart';
import 'package:lockbox/core/models.dart';
import 'package:lockbox/core/vault.dart';
import 'package:lockbox/state/app_state.dart';
import 'package:lockbox/ui/folders_page.dart';
import 'package:lockbox/ui/library_screen.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('lockbox_folders_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<AppState> vaultWith(int items, {bool startOnFolders = false}) async {
    late AppState app;
    final dir = p.join(tmp.path, 'v$items');
    final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
    final family = v.createFolder('Family');
    v.createFolder('Work');
    v.createFolder('Italy', parentId: family.id);
    for (var i = 0; i < items; i++) {
      v.data.items.add(MediaItem(
          id: 'i$i',
          blobId: 'x',
          name: 'IMG_$i.jpg',
          kind: MediaKind.photo,
          mimeType: 'image/jpeg',
          sizeBytes: 1000,
          addedAt: DateTime(2026, 11, 20).subtract(Duration(days: i ~/ 4)),
          folderId: family.id));
    }
    if (startOnFolders) v.data.settings.startFolderId = kStartFoldersPage;
    await v.save();
    await v.lock();
    app = AppState()..vaultDir = dir;
    await app.unlock('pw');
    await app.backgroundDone();
    // Let the one-time inbox set-up after unlocking finish.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return app;
  }

  Future<void> show(WidgetTester tester, AppState app) async {
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app, child: const MaterialApp(home: LibraryScreen())));
    await tester.pump();
  }

  test('folder order: recently added to (default), name, most items', () {
    final a = Folder(id: 'a', name: 'Alpha'), b = Folder(id: 'b', name: 'beta'),
        c = Folder(id: 'c', name: 'Charlie'), empty = Folder(id: 'e', name: 'Aardvark');
    final counts = {'a': 5, 'b': 9, 'c': 1};
    final last = {'a': DateTime(2026, 1, 1), 'b': DateTime(2026, 3, 1), 'c': DateTime(2026, 6, 1)};
    List<String> order(FolderSort s) =>
        [for (final f in sortFolders([a, b, c, empty], s, counts: counts, lastAdded: last)) f.name];
    expect(VaultSettings().foldersSort, FolderSort.recent, reason: 'default');
    expect(order(FolderSort.recent), ['Charlie', 'beta', 'Alpha', 'Aardvark']);
    expect(order(FolderSort.name), ['Aardvark', 'Alpha', 'beta', 'Charlie']);
    expect(order(FolderSort.items), ['beta', 'Alpha', 'Charlie', 'Aardvark']);
  });

  testWidgets('Folders page: pinch for 2–4 per row, remembered', (tester) async {
    late AppState app;
    await tester.runAsync(() async => app = await vaultWith(3, startOnFolders: true));
    await show(tester, app);
    expect(app.settings.foldersColumns, 2, reason: 'default');
    final centre = tester.getCenter(find.byType(GridView));
    Future<void> pinch(double from, double to) async {
      final g1 = await tester.startGesture(centre - Offset(from, 0));
      final g2 = await tester.startGesture(centre + Offset(from, 0));
      for (var i = 1; i <= 5; i++) {
        final d = from + (to - from) * i / 5;
        await g1.moveTo(centre - Offset(d, 0));
        await g2.moveTo(centre + Offset(d, 0));
        await tester.pump();
      }
      await g1.up();
      await g2.up();
      await tester.pump();
    }

    await pinch(150, 40); // pinch in: smaller, more per row
    expect(app.settings.foldersColumns, 4);
    await pinch(40, 200); // pinch out: bigger
    expect(app.settings.foldersColumns, 2);
    await pinch(150, 100);
    expect(app.settings.foldersColumns, 3);

    // Saved with the library's settings.
    expect(VaultSettings.fromJson(app.settings.toJson()).foldersColumns, 3, reason: 'remembered');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Folders page as start screen; open a folder and come back', (tester) async {
    late AppState app;
    await tester.runAsync(() async => app = await vaultWith(5, startOnFolders: true));
    await show(tester, app);
    expect(app.showingFolders, isTrue);
    expect(find.text('Family'), findsOneWidget);
    expect(find.text('Italy'), findsOneWidget);
    expect(find.text('in Family · 0 items'), findsOneWidget);
    expect(find.text('5 items'), findsOneWidget); // Family

    await tester.tap(find.text('Family'));
    await tester.pump();
    expect(app.showingFolders, isFalse);
    expect(app.query.folderId, isNotNull);

    // The back arrow (and Android's back button) return to the Folders page.
    await tester.tap(find.byTooltip('Folders'));
    await tester.pump();
    expect(app.showingFolders, isTrue);
    await tester.tap(find.text('Family'));
    await tester.pump();
    final handled = await tester.binding.handlePopRoute();
    await tester.pump();
    expect(handled, isTrue);
    expect(app.showingFolders, isTrue);

    await tester.runAsync(() => app.lock());
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('handle stops above the navigation buttons; Add is on the left', (tester) async {
    // Phone with a 48-point navigation bar at the bottom.
    tester.view.padding = FakeViewPadding(bottom: 48 * tester.view.devicePixelRatio);
    addTearDown(tester.view.reset);
    late AppState app;
    await tester.runAsync(() async => app = await vaultWith(800));
    await show(tester, app);
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -150));
    await tester.pump();
    final handle = find.byKey(const ValueKey('fast-scroll-handle'));
    await tester.drag(handle, const Offset(0, 5000)); // all the way down
    await tester.pump();
    expect(tester.getRect(handle).bottom, lessThanOrEqualTo(screen - 48));

    final add = tester.getRect(find.widgetWithText(FloatingActionButton, 'Add'));
    expect(add.center.dx, lessThan(tester.view.physicalSize.width / tester.view.devicePixelRatio / 2));

    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(() => app.lock());
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('fast scroller appears only on long lists', (tester) async {
    final handle = find.byKey(const ValueKey('fast-scroll-handle'));
    for (final (count, expectHandle) in [(12, false), (800, true)]) {
      late AppState app;
      await tester.runAsync(() async => app = await vaultWith(count));
      await show(tester, app);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -150));
      await tester.pump();
      expect(handle, expectHandle ? findsOneWidget : findsNothing, reason: '$count items');
      if (expectHandle) {
        // Dragging the handle down jumps far through the list.
        final controller = tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!;
        final before = controller.offset;
        await tester.drag(handle, const Offset(0, 300));
        await tester.pump();
        expect(controller.offset, greaterThan(before + 2000));
      }
      await tester.pump(const Duration(seconds: 2)); // handle fades away
      await tester.runAsync(() => app.lock());
      await tester.pumpWidget(const SizedBox());
    }
  });
}
