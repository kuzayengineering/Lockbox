import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lockbox/core/black_frame.dart';

void main() {
  test('pure black frames are spotted, anything visible is not', () async {
    final black = img.Image(width: 64, height: 36);
    expect(isBlackImage(black), isTrue);

    // Compression noise near black still counts as black.
    black.setPixelRgb(10, 10, 12, 9, 14);
    expect(isBlackImage(black), isTrue);

    // A single visible spot means it is not pure black.
    final dark = img.Image(width: 64, height: 36)..setPixelRgb(40, 20, 90, 90, 90);
    expect(isBlackImage(dark), isFalse);

    // Works on encoded JPEGs too (what the players hand back).
    expect(await isBlackPicture(img.encodeJpg(img.Image(width: 64, height: 36))), isTrue);
    final grey = img.Image(width: 64, height: 36)..clear(img.ColorRgb8(120, 120, 120));
    expect(await isBlackPicture(img.encodeJpg(grey)), isFalse);
  });
}
