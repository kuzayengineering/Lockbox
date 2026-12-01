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
      await settle();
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
      await settle();
      expect(app.vault.data.items.length, 3);
      expect(app.vault.data.folders.where((f) => f.name == 'Unsorted').length, 1);
      await app.lock();
    });
  });
}
