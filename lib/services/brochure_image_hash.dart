import 'dart:typed_data';
import 'dart:ui' as ui;

/// A difference hash of the whole image, using horizontal and vertical
/// luminance gradients. Each byte holds eight comparisons.
class BrochureImageHash {
  BrochureImageHash._(this._bits, this._colors);

  final Uint8List _bits;
  final Uint8List _colors;
  static const _gridSize = 9;
  static const _cellSize = 8;
  static const _sampleSize = _gridSize * _cellSize;

  static Future<BrochureImageHash> fromBytes(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        return await _sample(frame.image);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  static Future<BrochureImageHash> _sample(ui.Image source) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      source,
      ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, _sampleSize.toDouble(), _sampleSize.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      final sample = await picture.toImage(_sampleSize, _sampleSize);
      try {
        final pixels = (await sample.toByteData())!;
        final colors = Uint8List(_gridSize * _gridSize * 3);
        for (var y = 0; y < _gridSize; y++) {
          for (var x = 0; x < _gridSize; x++) {
            final colorOffset = (y * _gridSize + x) * 3;
            for (var channel = 0; channel < 3; channel++) {
              var sum = 0;
              for (var dy = 0; dy < _cellSize; dy++) {
                for (var dx = 0; dx < _cellSize; dx++) {
                  final row = y * _cellSize + dy;
                  final column = x * _cellSize + dx;
                  sum += pixels.getUint8(
                    (row * _sampleSize + column) * 4 + channel,
                  );
                }
              }
              colors[colorOffset + channel] = sum ~/ (_cellSize * _cellSize);
            }
          }
        }

        int luminance(int x, int y) {
          final offset = (y * _gridSize + x) * 3;
          return 299 * colors[offset] +
              587 * colors[offset + 1] +
              114 * colors[offset + 2];
        }

        final bits = Uint8List(16);
        for (var y = 0; y < 8; y++) {
          for (var x = 0; x < 8; x++) {
            final current = luminance(x, y);
            if (current > luminance(x + 1, y)) bits[y] |= 1 << x;
            if (current > luminance(x, y + 1)) bits[y + 8] |= 1 << x;
          }
        }
        return BrochureImageHash._(bits, colors);
      } finally {
        sample.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  double meanColorDifference(BrochureImageHash other) {
    var difference = 0;
    for (var i = 0; i < _colors.length; i++) {
      difference += (_colors[i] - other._colors[i]).abs();
    }
    return difference / _colors.length;
  }

  int distanceTo(BrochureImageHash other) {
    var distance = 0;
    for (var i = 0; i < _bits.length; i++) {
      var difference = _bits[i] ^ other._bits[i];
      while (difference != 0) {
        difference &= difference - 1;
        distance++;
      }
    }
    return distance;
  }
}
