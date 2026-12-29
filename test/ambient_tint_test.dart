import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/theme/ambient_tint.dart';

Uint8List _solidRgba(int r, int g, int b, {int a = 255, int w = 8, int h = 8}) {
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    final o = i * 4;
    out[o] = r;
    out[o + 1] = g;
    out[o + 2] = b;
    out[o + 3] = a;
  }
  return out;
}

void main() {
  group('AmbientTint', () {
    test('clampAmbientTint restrains vivid colors to cinema low-saturation band', () {
      final vividRed = AmbientTint.clampAmbientTint(const Color(0xFFFF0000));
      final hsl = HSLColor.fromColor(vividRed);
      expect(hsl.saturation, lessThanOrEqualTo(0.35));
      expect(hsl.saturation, greaterThanOrEqualTo(0.13));
      expect(hsl.lightness, inInclusiveRange(0.37, 0.55));
    });

    test('extractFromRgba picks dominant warm hue while clamping saturation', () {
      // 8x8 image: half near-black letterbox, half vivid cinema amber/gold
      final buf = _solidRgba(10, 10, 10, w: 8, h: 8);
      for (var i = 32; i < 64; i++) {
        final o = i * 4;
        buf[o] = 235;
        buf[o + 1] = 165;
        buf[o + 2] = 40;
        buf[o + 3] = 255;
      }
      final color = AmbientTint.extractFromRgba(buf, 8, 8);
      expect(color, isNotNull);
      final hsl = HSLColor.fromColor(color!);
      expect(hsl.hue, inInclusiveRange(25, 55));
      expect(hsl.saturation, lessThanOrEqualTo(0.35));
    });

    test('extractFromRgba returns null for pure black, pure white, or transparent', () {
      expect(AmbientTint.extractFromRgba(_solidRgba(0, 0, 0), 8, 8), isNull);
      expect(AmbientTint.extractFromRgba(_solidRgba(255, 255, 255), 8, 8), isNull);
      expect(AmbientTint.extractFromRgba(_solidRgba(200, 100, 50, a: 0), 8, 8), isNull);
    });

    test('extractFromRgba falls back gracefully for mid-gray monochrome images', () {
      final color = AmbientTint.extractFromRgba(_solidRgba(128, 128, 128), 8, 8);
      expect(color, isNotNull);
      final hsl = HSLColor.fromColor(color!);
      expect(hsl.saturation, lessThan(0.05));
    });
  });
}
