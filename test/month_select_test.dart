// Long-pressing a month heading selects that whole month; tapping it again
// unselects it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockbox/core/crypto.dart';
import 'package:lockbox/core/models.dart';
import 'package:lockbox/core/vault.dart';
import 'package:lockbox/state/app_state.dart';
import 'package:lockbox/ui/library_screen.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('lockbox_month_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('long press a month selects it, tap unselects it', (tester) async {
    late AppState app;
    await tester.runAsync(() async {
      final dir = p.join(tmp.path, 'v');
      final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
      MediaItem photo(String id, DateTime added) => MediaItem(
          id: id, blobId: 'none', name: '$id.jpg', kind: MediaKind.photo,
          mimeType: 'image/jpeg', sizeBytes: 1, addedAt: added);
      v.data.items
        ..add(photo('a', DateTime(2026, 4, 10)))
        ..add(photo('b', DateTime(2026, 3, 20)))
        ..add(photo('c', DateTime(2026, 3, 2)));
      v.data.settings.defaultView = ViewPrefs(columns: 5);
      await v.save();
      await v.lock();
      app = AppState()..vaultDir = dir;
      await app.unlock('pw');
      await app.backgroundDone();
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app, child: const MaterialApp(home: LibraryScreen())));
    await tester.pump();
    expect(find.text('March 2026'), findsOneWidget);

    // Tapping a month heading does nothing while nothing is selected.
    await tester.tap(find.text('March 2026'));
    await tester.pump();
    expect(app.selection, isEmpty);

    // Long press: the whole month is selected.
    await tester.longPress(find.text('March 2026'));
    await tester.pump();
    expect(app.selection, {'b', 'c'});

    // Tap another month: it is added.
    await tester.tap(find.text('April 2026'));
    await tester.pump();
    expect(app.selection, {'a', 'b', 'c'});

    // Tap March again: only March is unselected.
    await tester.tap(find.text('March 2026'));
    await tester.pump();
    expect(app.selection, {'a'});

    // A partly selected month: tap selects the rest of it.
    app.toggleSelect('b');
    await tester.pump();
    await tester.tap(find.text('March 2026'));
    await tester.pump();
    expect(app.selection, {'a', 'b', 'c'});
  });
}
