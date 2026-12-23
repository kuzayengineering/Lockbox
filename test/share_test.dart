// "Share › Lockbox": shared files wait until the vault is unlocked, then go
// into the Unsorted folder without tags from their names.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lockbox/core/crypto.dart';
import 'package:lockbox/core/vault.dart';
import 'package:lockbox/platform/native.dart';
import 'package:lockbox/state/app_state.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('lockbox_share_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  PickedFile file(String name) {
    final f = File(p.join(tmp.path, name))..writeAsStringSync('hello');
    return PickedFile(name: name, path: f.path, size: 5, originalLocation: tmp.path);
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 300));

  /// Waits (up to 10 s) for [done]; slow test machines need more than 300 ms.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await settle();
  }

  testWidgets('shared while locked: added to Unsorted after unlocking, no tags', (tester) async {
    await tester.runAsync(() async {
      final dir = p.join(tmp.path, 'v');
      final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
      await v.lock();
      final app = AppState()..vaultDir = dir;

      // Shared while locked: nothing happens yet.
      Native.debugShared = [file('Beach trip with Sam.jpg'), file('Tax return 2025.pdf')];
      Native.simulateShared();
      await settle();
      expect(app.isUnlocked, isFalse);

      await app.unlock('pw');

      await app.backgroundDone();
      await until(() => app.vault.data.items.length >= 2 && app.notice.value != null);
      final unsorted = app.vault.data.folders.singleWhere((f) => f.name == 'Unsorted');
      expect(app.vault.data.items.map((i) => i.name).toSet(),
          {'Beach trip with Sam.jpg', 'Tax return 2025.pdf'});
      expect(app.vault.data.items.every((i) => i.folderId == unsorted.id), isTrue);
      expect(app.vault.data.items.every((i) => i.tagIds.isEmpty), isTrue, reason: 'no name tags');
      expect(app.vault.data.tags, isEmpty);
      expect(app.query.folderId, unsorted.id, reason: 'Unsorted is opened');
      expect(app.notice.value, startsWith('Added 2 to Unsorted'));

      // Another share while unlocked goes straight in, same folder.
      Native.debugShared = [file('Receipt.png')];
      Native.simulateShared();
      await until(() => app.vault.data.items.length >= 3);
      expect(app.vault.data.items.length, 3);
      expect(app.vault.data.folders.where((f) => f.name == 'Unsorted').length, 1);
      await app.lock();
    });
  });
}
