// Send-only inbox: files are encrypted into a LOCKED vault without the
// passcode, and join the Unsorted folder on the next unlock.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lockbox/core/crypto.dart';
import 'package:lockbox/core/inbox.dart';
import 'package:lockbox/core/vault.dart';
import 'package:lockbox/platform/native.dart';
import 'package:lockbox/state/app_state.dart';
import 'package:path/path.dart' as p;

Uint8List data(int n) {
  final r = Random(7);
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

bool hasBytes(Uint8List hay, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= hay.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (hay[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('lockbox_inbox_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('encrypt without the passcode; joins Unsorted on unlock, intact', () async {
    final dir = p.join(tmp.path, 'v');
    final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
    await v.ensureInbox();
    await v.lock();
    expect(inboxAvailable(dir), isTrue);

    // Locked: add a 700 KB "video" with a thumbnail and a tag.
    final content = data(700 * 1024);
    final src = File(p.join(tmp.path, 'Secret beach.mp4'))..writeAsBytesSync(content);
    await addToInbox(dir,
        sourcePath: src.path,
        item: {
          'id': 'x', 'blob': '', 'name': 'Secret beach.mp4', 'kind': 'video',
          'mime': 'video/mp4', 'size': content.length,
          'added': DateTime(2026, 12, 1).millisecondsSinceEpoch,
        },
        thumbnail: Uint8List.fromList(List.filled(500, 9)),
        tags: ['Beach']);
    expect(inboxCount(dir), 1);

    // Nothing readable in the inbox: not the name, not the contents.
    for (final f in Directory(p.join(dir, kInboxDir)).listSync().whereType<File>()) {
      final b = f.readAsBytesSync();
      expect(hasBytes(b, utf8.encode('Secret beach')), isFalse, reason: f.path);
      expect(hasBytes(b, content.sublist(1000, 1032)), isFalse, reason: f.path);
    }

    // Unlock: the item joins Unsorted with its tag, contents intact.
    final v2 = await Vault.open(dir, 'pw');
    final added = await v2.adoptInbox();
    expect(added.length, 1);
    final item = added.single;
    expect(item.name, 'Secret beach.mp4');
    expect(v2.data.folders.singleWhere((f) => f.id == item.folderId).name, 'Unsorted');
    expect(item.tagIds.map((id) => v2.data.tags.firstWhere((t) => t.id == id).name), ['Beach']);
    expect(await v2.readOriginal(item), content);
    expect(await v2.readThumbnail(item), List.filled(500, 9));
    expect(inboxCount(dir), 0);
    expect(Directory(p.join(dir, kInboxDir)).listSync(), isEmpty);

    // Saved in the library: still there after reopening.
    await v2.lock();
    final v3 = await Vault.open(dir, 'pw');
    expect(v3.data.items.single.name, 'Secret beach.mp4');
    expect(await v3.adoptInbox(), isEmpty);
    await v3.lock();
  });

  test('another vault cannot read the inbox; damaged entries are dropped', () async {
    final a = p.join(tmp.path, 'a'), b = p.join(tmp.path, 'b');
    final va = await Vault.create(a, 'pw', params: KdfParams.testing);
    await va.ensureInbox();
    final vb = await Vault.create(b, 'pw', params: KdfParams.testing);
    await vb.ensureInbox();
    final src = File(p.join(tmp.path, 'x.jpg'))..writeAsBytesSync(data(5000));
    await addToInbox(a, sourcePath: src.path, item: {
      'id': 'x', 'blob': '', 'name': 'x.jpg', 'kind': 'photo', 'mime': 'image/jpeg',
      'size': 5000, 'added': 0,
    });
    // Copy A's inbox into B: B's key can't open it, so it is discarded.
    final bInbox = Directory(p.join(b, kInboxDir))..createSync();
    for (final f in Directory(p.join(a, kInboxDir)).listSync().whereType<File>()) {
      f.copySync(p.join(bInbox.path, p.basename(f.path)));
    }
    expect(await vb.adoptInbox(), isEmpty);
    expect(vb.data.items, isEmpty);
    expect(bInbox.listSync(), isEmpty);
    // A can.
    expect((await va.adoptInbox()).single.name, 'x.jpg');
    await va.lock();
    await vb.lock();
  });

  testWidgets('share while locked: no passcode, then in Unsorted after unlocking',
      (tester) async => tester.runAsync(() async {
    final dir = p.join(tmp.path, 's');
    final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
    await v.lock();
    final app = AppState()..vaultDir = dir;
    await app.init();
    await app.unlock('pw'); // first unlock after the update sets up the inbox
    await app.backgroundDone();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await app.lock();

    final f = File(p.join(tmp.path, 'Holiday 2026.jpg'))..writeAsBytesSync(data(3000));
    Native.debugShared = [PickedFile(name: 'Holiday 2026.jpg', path: f.path, size: 3000)];
    await app.addSharedFiles();
    expect(app.isUnlocked, isFalse, reason: 'no passcode was needed');
    expect(inboxCount(dir), 1);
    expect(app.notice.value, contains('encrypted into Lockbox'));
    expect(f.existsSync(), isFalse, reason: 'original removed once encrypted');

    await app.unlock('pw');

    await app.backgroundDone();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final unsorted = app.vault.data.folders.singleWhere((x) => x.name == 'Unsorted');
    expect(app.vault.data.items.single.name, 'Holiday 2026.jpg');
    expect(app.vault.data.items.single.folderId, unsorted.id);
    expect(app.vault.data.items.single.tagIds, isEmpty);
    expect(app.query.folderId, unsorted.id);
    expect(app.notice.value, contains('in Unsorted'));
    await app.lock();
  }));
}
