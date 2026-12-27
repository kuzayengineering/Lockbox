// Rotating photos: JPEG by its EXIF orientation (lossless), PNG by pixels.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lockbox/core/photo_rotate.dart';

/// A 40×20 JPEG (wide), with or without EXIF.
Uint8List wide({bool exif = false, bool exifWithoutOrientation = false}) {
  final im = img.Image(width: 40, height: 20)..clear(img.ColorRgb8(200, 30, 30));
  img.fillRect(im, x1: 0, y1: 0, x2: 9, y2: 19, color: img.ColorRgb8(0, 0, 255)); // blue left edge
  if (exif) im.exif.imageIfd.orientation = 1;
  if (exifWithoutOrientation) {
    im.exif.imageIfd['Make'] = img.IfdValueAscii('Pixel');
    im.exif.imageIfd['Model'] = img.IfdValueAscii('Test');
  }
  return img.encodeJpg(im, quality: 90);
}

Future<Size> shownSize(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final f = await codec.getNextFrame();
  return Size(f.image.width.toDouble(), f.image.height.toDouble());
}

void main() {
  test('orientation arithmetic', () {
    expect(turnOrientation(1, 1), 6);
    expect(turnOrientation(1, 2), 3);
    expect(turnOrientation(1, 3), 8);
    expect(turnOrientation(1, 4), 1);
    expect(turnOrientation(6, 3), 1, reason: 'three more turns back to upright');
    for (var o = 1; o <= 8; o++) {
      expect(turnOrientation(o, 4), o);
    }
  });

  for (final (label, src) in [
    ('with orientation', wide(exif: true)),
    ('without EXIF', wide()),
    ('EXIF without orientation', wide(exifWithoutOrientation: true)),
  ]) {
    test('JPEG $label: turned losslessly, other details kept', () async {
      final out = rotatePhoto(src, 1)!;
      expect(jpegOrientation(out), 6);
      // An independent reader agrees, and the camera details survive.
      final decoded = img.decodeJpg(out)!;
      expect((decoded.width, decoded.height), (20, 40), reason: 'applies the orientation');
      if (label.startsWith('EXIF without')) {
        expect(decoded.exif.imageIfd['Make']?.toString(), contains('Pixel'));
      }
      // Flutter (like other apps) shows it turned: 20 wide, 40 tall.
      expect(await shownSize(out), const Size(20, 40));
      // The picture data itself is untouched.
      expect(out.length - src.length, lessThan(80));
      final back = rotatePhoto(out, 3)!;
      expect(jpegOrientation(back), 1);
      expect(await shownSize(back), const Size(40, 20));
      final dir = Platform.environment['ROTATE_SAMPLE_DIR'];
      if (dir != null) {
        File('$dir/rot_${label.replaceAll(' ', '_')}.jpg').writeAsBytesSync(out);
      }
    });
  }

  test('PNG: pixels turned', () async {
    final im = img.Image(width: 40, height: 20)..clear(img.ColorRgb8(10, 200, 10));
    final out = rotatePhoto(img.encodePng(im), 1)!;
    expect(await shownSize(out), const Size(20, 40));
  });

  test('other formats are left alone', () {
    expect(rotatePhoto(Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]), 1), isNull);
    expect(canRotate('image/heic', null), isFalse);
    expect(canRotate('image/jpeg', null), isTrue);
  });
}
