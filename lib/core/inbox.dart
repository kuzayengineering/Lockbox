// The vault's send-only inbox: files can be added to Lockbox while it is
// LOCKED (Share › Lockbox, the camera widget) without the passcode, and
// without being able to read anything that is already inside.
//
// It works like a letterbox. The vault has an inbox key pair (ECDH P-256):
//
//   inbox.pub            the public half, unencrypted, next to index.lbx.
//                        Anyone can use it to encrypt files *to* the vault.
//   private half         kept only inside the encrypted library (index.lbx),
//                        so it is available only after unlocking.
//
// Adding a file while locked writes, under inbox/:
//
//   <id>.blob   the file, in the normal blob format (blob_format.dart), but
//               with its file key wrapped by an inbox key instead of the
//               master key
//   <id>.thumb  its thumbnail, the same way (optional)
//   <id>.entry  "LBXN", version, an ephemeral public key, then the item's
//               details (name, dates, size, tags…) encrypted with the same
//               inbox key. Written last: an entry without one is ignored.
//
// The inbox key for each file is
//   HKDF-SHA256(ECDH(ephemeral private, inbox public),
//               salt = ephemeral public || inbox public,
//               info = "Lockbox inbox v1")
// so only the holder of the inbox private key (the unlocked vault) can
// recompute it. On unlock, each file key is re-wrapped with the master key
// (only the 80-byte header changes; the file is not re-encrypted), the file
// moves into blobs/ and the item is added to the Unsorted folder.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:webcrypto/webcrypto.dart';

import 'blob_format.dart';
import 'crypto.dart';

const kInboxPubFile = 'inbox.pub';
const kInboxDir = 'inbox';
const _entryMagic = [0x4C, 0x42, 0x58, 0x4E]; // "LBXN"
const _entryVersion = 1;
const _pubLen = 65; // uncompressed P-256 point
const _info = 'Lockbox inbox v1';

/// A new inbox key pair: (private key PKCS#8, public key raw).
Future<(Uint8List, Uint8List)> newInboxKeyPair() async {
  final kp = await EcdhPrivateKey.generateKey(EllipticCurve.p256);
  return (await kp.privateKey.exportPkcs8Key(), await kp.publicKey.exportRawKey());
}

Future<Uint8List> _kek(Uint8List shared, Uint8List ephPub, Uint8List inboxPub) async {
  final hkdf = await HkdfSecretKey.importRawKey(shared);
  return hkdf.deriveBits(256, Hash.sha256, [...ephPub, ...inboxPub], utf8.encode(_info));
}

/// Whether files can be sent to the vault in [vaultDir] while it is locked.
bool inboxAvailable(String vaultDir) => File(p.join(vaultDir, kInboxPubFile)).existsSync();

/// Number of files waiting in the inbox.
int inboxCount(String vaultDir) {
  final d = Directory(p.join(vaultDir, kInboxDir));
  if (!d.existsSync()) return 0;
  return d.listSync().where((e) => e.path.endsWith('.entry')).length;
}

/// Encrypts [sourcePath] into the inbox of the (locked) vault in [vaultDir].
/// [item] is the item's JSON (MediaItem.toJson, without blob/thumb ids);
/// [tags] are tag names to give it.
Future<void> addToInbox(
  String vaultDir, {
  required String sourcePath,
  required Map<String, dynamic> item,
  Uint8List? thumbnail,
  List<String> tags = const [],
}) async {
  final inboxPub = await File(p.join(vaultDir, kInboxPubFile)).readAsBytes();
  final eph = await EcdhPrivateKey.generateKey(EllipticCurve.p256);
  final ephPub = await eph.publicKey.exportRawKey();
  final shared = await eph.privateKey
      .deriveBits(256, await EcdhPublicKey.importRawKey(inboxPub, EllipticCurve.p256));
  final kekBytes = await _kek(shared, ephPub, inboxPub);

  final dir = Directory(p.join(vaultDir, kInboxDir));
  await dir.create(recursive: true);
  final id = randomId();
  final base = p.join(dir.path, id);
  final keyCopy = Uint8List.fromList(kekBytes);
  await Isolate.run(() async {
    final k = await AesKey.fromBytes(keyCopy);
    await encryptFileToBlob(sourcePath: sourcePath, destPath: '$base.blob', masterKey: k);
    k.wipe();
  });
  final kek = await AesKey.fromBytes(kekBytes);
  try {
    if (thumbnail != null) {
      await encryptBytesToBlob(bytes: thumbnail, destPath: '$base.thumb', masterKey: kek);
    }
    final head = Uint8List(8 + _pubLen)
      ..setRange(0, 4, _entryMagic)
      ..[4] = _entryVersion
      ..setRange(8, 8 + _pubLen, ephPub);
    final nonce = randomBytes(kNonceLength);
    final body = await kek.encrypt(
        utf8.encode(jsonEncode({'item': item, 'tags': tags, 'thumb': thumbnail != null})),
        nonce,
        aad: head);
    final tmp = File('$base.entry.tmp');
    await tmp.writeAsBytes([...head, ...nonce, ...body], flush: true);
    await tmp.rename('$base.entry');
  } finally {
    kek.wipe();
    kekBytes.fillRange(0, kekBytes.length, 0);
    keyCopy.fillRange(0, keyCopy.length, 0);
  }
}

/// One file waiting in the inbox, opened with the inbox private key.
class InboxEntry {
  InboxEntry._(this.base, this.item, this.tags, this.hasThumb, this._kek);
  final String base;
  final Map<String, dynamic> item;
  final List<String> tags;
  final bool hasThumb;
  final AesKey _kek;

  String get blobPath => '$base.blob';
  String get thumbPath => '$base.thumb';

  /// Re-wraps the file (and thumbnail) keys with [masterKey] and moves the
  /// files to [blobDest] / [thumbDest].
  Future<void> moveInto(AesKey masterKey, String blobDest, String? thumbDest) async {
    await rewrapBlobKey(blobPath, _kek, masterKey);
    await Directory(p.dirname(blobDest)).create(recursive: true);
    await File(blobPath).rename(blobDest);
    if (hasThumb && thumbDest != null && File(thumbPath).existsSync()) {
      await rewrapBlobKey(thumbPath, _kek, masterKey);
      await Directory(p.dirname(thumbDest)).create(recursive: true);
      await File(thumbPath).rename(thumbDest);
    }
  }

  /// Removes what is left of this entry.
  Future<void> discard() async {
    _kek.wipe();
    for (final ext in ['.entry', '.blob', '.thumb']) {
      try {
        await File('$base$ext').delete();
      } catch (_) {}
    }
  }
}

/// Entries in the inbox, oldest first. Broken entries are deleted.
Future<List<InboxEntry>> readInbox(String vaultDir, Uint8List privateKeyPkcs8) async {
  final dir = Directory(p.join(vaultDir, kInboxDir));
  if (!dir.existsSync()) return const [];
  final priv = await EcdhPrivateKey.importPkcs8Key(privateKeyPkcs8, EllipticCurve.p256);
  final inboxPub = await File(p.join(vaultDir, kInboxPubFile)).readAsBytes();
  final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.entry')).toList()
    ..sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
  final out = <InboxEntry>[];
  for (final f in files) {
    final base = f.path.substring(0, f.path.length - '.entry'.length);
    try {
      final raw = await f.readAsBytes();
      final headLen = 8 + _pubLen;
      for (var i = 0; i < 4; i++) {
        if (raw[i] != _entryMagic[i]) throw const FormatException('not an inbox entry');
      }
      if (raw[4] != _entryVersion) throw const FormatException('unknown inbox version');
      final head = Uint8List.sublistView(raw, 0, headLen);
      final ephPub = Uint8List.sublistView(raw, 8, headLen);
      final nonce = Uint8List.sublistView(raw, headLen, headLen + kNonceLength);
      final shared =
          await priv.deriveBits(256, await EcdhPublicKey.importRawKey(ephPub, EllipticCurve.p256));
      final kek = await AesKey.fromBytes(await _kek(shared, Uint8List.fromList(ephPub), inboxPub));
      final json = jsonDecode(utf8.decode(
              await kek.decrypt(Uint8List.sublistView(raw, headLen + kNonceLength), nonce, aad: head)))
          as Map<String, dynamic>;
      if (!File('$base.blob').existsSync()) {
        // Already moved into the vault (interrupted clean-up).
        await f.delete();
        continue;
      }
      out.add(InboxEntry._(base, (json['item'] as Map).cast<String, dynamic>(),
          [for (final t in (json['tags'] as List? ?? const [])) t as String], json['thumb'] == true, kek));
    } catch (_) {
      // Unreadable (damaged, or for another vault): drop it.
      for (final ext in ['.entry', '.blob', '.thumb']) {
        try {
          await File('$base$ext').delete();
        } catch (_) {}
      }
    }
  }
  // Leftovers from an add that never finished.
  for (final f in dir.listSync().whereType<File>()) {
    final base = f.path.replaceFirst(RegExp(r'\.(blob|thumb|entry\.tmp)$'), '');
    if (base != f.path && !File('$base.entry').existsSync() &&
        DateTime.now().difference(f.statSync().modified) > const Duration(hours: 1)) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }
  return out;
}
