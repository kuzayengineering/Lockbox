// Spots video frames that are pure black (e.g. a fade-in), so a video's
// thumbnail can be taken from two seconds in instead.

import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// True when no pixel is brighter than 16 out of 255 (a little allowance for
/// compression noise). Unreadable pictures count as not black.
bool isBlackImage(img.Image im) {
  for (final px in im) {
    if (px.r > 16 || px.g > 16 || px.b > 16) return false;
  }
  return true;
}

/// [isBlackImage] for an encoded picture (JPEG/PNG), run in the background.
Future<bool> isBlackPicture(Uint8List encoded) => Isolate.run(() {
      final im = img.decodeImage(encoded);
      return im != null && isBlackImage(im);
    });
