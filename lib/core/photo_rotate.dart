// Rotating photos without losing quality.
//
// JPEG: only the photo's EXIF "Orientation" setting is changed (the same
// thing phones and Google Photos do), so the picture data, Ultra HDR
// gain map and all other details stay exactly as they were. Every photo
// app, computer and website shows the photo turned.
// PNG: the pixels are turned and saved again (PNG is lossless).

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Whether a photo of this type can be rotated.
bool canRotate(String mime, Uint8List? head) =>
    mime == 'image/jpeg' || mime == 'image/png' || (head != null && (_isJpeg(head) || _isPng(head)));

bool _isJpeg(Uint8List b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8;
bool _isPng(Uint8List b) => b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;

/// EXIF orientation after turning the photo 90° clockwise once.
const _clockwise = {1: 6, 6: 3, 3: 8, 8: 1, 2: 7, 7: 4, 4: 5, 5: 2};

int turnOrientation(int orientation, int quarterTurns) {
  var o = (orientation >= 1 && orientation <= 8) ? orientation : 1;
  for (var i = 0; i < quarterTurns % 4; i++) {
    o = _clockwise[o]!;
  }
  return o;
}

/// [bytes] turned [quarterTurns] × 90° clockwise, or null if this kind of
/// file can't be rotated.
Uint8List? rotatePhoto(Uint8List bytes, int quarterTurns) {
  final q = quarterTurns % 4;
  if (q == 0) return bytes;
  if (_isJpeg(bytes)) {
    final o = jpegOrientation(bytes) ?? 1;
    return setJpegOrientation(bytes, turnOrientation(o, q));
  }
  if (_isPng(bytes)) {
    final im = img.decodePng(bytes);
    if (im == null) return null;
    return Uint8List.fromList(img.encodePng(img.copyRotate(im, angle: 90 * q)));
  }
  return null;
}

// ------------------------------------------------------------------ JPEG

/// Where the EXIF block is: the APP1 segment's start (at its FF E1
/// marker), and the TIFF data inside it.
({int seg, int tiff, int end})? _exif(Uint8List b) {
  var i = 2;
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) return null;
    final marker = b[i + 1];
    if (marker == 0xD8 || (marker >= 0xD0 && marker <= 0xD7) || marker == 0x01) {
      i += 2;
      continue;
    }
    if (marker == 0xDA || marker == 0xD9) return null; // picture data: no EXIF before it
    final len = (b[i + 2] << 8) | b[i + 3];
    if (marker == 0xE1 &&
        i + 10 <= b.length &&
        b[i + 4] == 0x45 && b[i + 5] == 0x78 && b[i + 6] == 0x69 && b[i + 7] == 0x66 && // "Exif"
        b[i + 8] == 0 && b[i + 9] == 0) {
      return (seg: i, tiff: i + 10, end: i + 2 + len);
    }
    i += 2 + len;
  }
  return null;
}

class _Tiff {
  _Tiff(this.b, this.start, this.end) : little = b[start] == 0x49;
  final Uint8List b;
  final int start, end;
  final bool little;

  int u16(int at) => little ? b[start + at] | (b[start + at + 1] << 8) : (b[start + at] << 8) | b[start + at + 1];
  int u32(int at) => little
      ? b[start + at] | (b[start + at + 1] << 8) | (b[start + at + 2] << 16) | (b[start + at + 3] << 24)
      : (b[start + at] << 24) | (b[start + at + 1] << 16) | (b[start + at + 2] << 8) | b[start + at + 3];
  void set16(int at, int v) {
    if (little) {
      b[start + at] = v & 0xFF;
      b[start + at + 1] = v >> 8;
    } else {
      b[start + at] = v >> 8;
      b[start + at + 1] = v & 0xFF;
    }
  }

  bool get valid =>
      end - start >= 8 && (b[start] == 0x49 || b[start] == 0x4D) && u16(2) == 42 && u32(4) + 2 <= end - start;
}

/// The photo's EXIF orientation (1–8), or null if it has none.
int? jpegOrientation(Uint8List b) {
  final e = _exif(b);
  if (e == null) return null;
  final t = _Tiff(b, e.tiff, e.end);
  if (!t.valid) return null;
  final ifd = t.u32(4);
  final n = t.u16(ifd);
  for (var k = 0; k < n; k++) {
    final at = ifd + 2 + k * 12;
    if (at + 12 > e.end - e.tiff) break;
    if (t.u16(at) == 0x0112) return t.u16(at + 8);
  }
  return null;
}

/// A copy of the JPEG with its EXIF orientation set to [o].
Uint8List? setJpegOrientation(Uint8List src, int o) {
  final b = Uint8List.fromList(src);
  final e = _exif(b);
  if (e == null) return _withNewExif(b, o);
  final t = _Tiff(b, e.tiff, e.end);
  if (!t.valid) return null;
  final ifd = t.u32(4);
  final n = t.u16(ifd);
  if (ifd + 2 + n * 12 + 4 > e.end - e.tiff) return null;
  for (var k = 0; k < n; k++) {
    final at = ifd + 2 + k * 12;
    if (t.u16(at) == 0x0112) {
      t.set16(at + 8, o); // a SHORT stored right in the entry
      return b;
    }
  }
  // EXIF without an orientation entry: write a new copy of the first
  // directory, with the entry added, at the end of the EXIF block and
  // point to it. Nothing else moves, so every other offset stays right.
  final tiffLen = e.end - e.tiff;
  final pad = tiffLen.isOdd ? 1 : 0;
  final newIfd = tiffLen + pad;
  final add = pad + 2 + (n + 1) * 12 + 4;
  if (e.end - e.seg + add > 0xFFFF) return null;
  final out = BytesBuilder(copy: false)..add(Uint8List.sublistView(b, 0, e.end));
  final extra = Uint8List(add);
  // Written in the photo's own byte order.
  void put16(int at, int v) {
    if (t.little) {
      extra[at] = v & 0xFF;
      extra[at + 1] = v >> 8;
    } else {
      extra[at] = v >> 8;
      extra[at + 1] = v & 0xFF;
    }
  }

  void put32(int at, int v) {
    if (t.little) {
      for (var i = 0; i < 4; i++) {
        extra[at + i] = (v >> (8 * i)) & 0xFF;
      }
    } else {
      for (var i = 0; i < 4; i++) {
        extra[at + i] = (v >> (8 * (3 - i))) & 0xFF;
      }
    }
  }

  var at = pad;
  put16(at, n + 1);
  at += 2;
  var inserted = false;
  void orientationEntry() {
    put16(at, 0x0112);
    put16(at + 2, 3); // SHORT
    put32(at + 4, 1);
    put16(at + 8, o);
    at += 12;
    inserted = true;
  }

  for (var k = 0; k < n; k++) {
    final from = e.tiff + ifd + 2 + k * 12;
    if (!inserted && t.u16(ifd + 2 + k * 12) > 0x0112) orientationEntry();
    extra.setRange(at, at + 12, b, from);
    at += 12;
  }
  if (!inserted) orientationEntry();
  put32(at, t.u32(ifd + 2 + n * 12)); // next directory, unchanged
  out.add(extra);
  out.add(Uint8List.sublistView(b, e.end));
  final r = out.toBytes();
  // New segment length and the pointer to the new first directory.
  final len = e.end - e.seg - 2 + add;
  r[e.seg + 2] = len >> 8;
  r[e.seg + 3] = len & 0xFF;
  t.little ? _put32le(r, e.tiff + 4, newIfd) : _put32be(r, e.tiff + 4, newIfd);
  return r;
}

void _put32le(Uint8List b, int at, int v) {
  for (var i = 0; i < 4; i++) {
    b[at + i] = (v >> (8 * i)) & 0xFF;
  }
}

void _put32be(Uint8List b, int at, int v) {
  for (var i = 0; i < 4; i++) {
    b[at + i] = (v >> (8 * (3 - i))) & 0xFF;
  }
}

/// A JPEG without EXIF: add a small EXIF block holding just the orientation.
Uint8List _withNewExif(Uint8List b, int o) {
  // After SOI and a JFIF APP0 segment, if there is one.
  var at = 2;
  if (b.length > 6 && b[2] == 0xFF && b[3] == 0xE0) at = 4 + ((b[4] << 8) | b[5]);
  final seg = <int>[
    0xFF, 0xE1, 0x00, 34, // APP1, length 34
    0x45, 0x78, 0x69, 0x66, 0, 0, // "Exif\0\0"
    0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08, // big-endian TIFF, IFD0 at 8
    0x00, 0x01, // one entry
    0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x00, o, 0x00, 0x00, // Orientation
    0x00, 0x00, 0x00, 0x00, // no next directory
  ];
  return Uint8List.fromList([...b.sublist(0, at), ...seg, ...b.sublist(at)]);
}
