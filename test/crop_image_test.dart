import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crop_view/crop_view.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

/// Builds a solid [width]x[height] image of [color].
Future<ui.Image> _solid(int width, int height, Color color) {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = color,
  );
  return recorder.endRecording().toImage(width, height);
}

/// A 2x2 image with a distinct colour per quadrant, for corner assertions.
Future<ui.Image> _quadrants() {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas
    ..drawRect(const Rect.fromLTWH(0, 0, 1, 1),
        ui.Paint()..color = const Color(0xFFFF0000))
    ..drawRect(const Rect.fromLTWH(1, 0, 1, 1),
        ui.Paint()..color = const Color(0xFF00FF00))
    ..drawRect(const Rect.fromLTWH(0, 1, 1, 1),
        ui.Paint()..color = const Color(0xFF0000FF))
    ..drawRect(const Rect.fromLTWH(1, 1, 1, 1),
        ui.Paint()..color = const Color(0xFFFFFF00));
  return recorder.endRecording().toImage(2, 2);
}

/// The RGBA channels (0-255) of the pixel at [x],[y].
Future<({int r, int g, int b, int a})> _pixel(
  ui.Image image,
  int x,
  int y,
) async {
  final data = (await image.toByteData())!;
  final i = (y * image.width + x) * 4;
  return (
    r: data.getUint8(i),
    g: data.getUint8(i + 1),
    b: data.getUint8(i + 2),
    a: data.getUint8(i + 3),
  );
}

void main() {
  test('cropRectFor maps the window through the image rect (identity)',
      () async {
    final image = await _solid(100, 100, const Color(0xFF808080));
    // Image contained in a 200x100 child => sits at x:50..150, full height.
    final rect = cropRectFor(
      transform: Matrix4.identity(),
      window: const Rect.fromLTWH(50, 0, 100, 100), // exactly the image
      imageRect: const Rect.fromLTWH(50, 0, 100, 100),
      image: image,
    );
    expect(rect.left, closeTo(0, 0.001));
    expect(rect.top, closeTo(0, 0.001));
    expect(rect.width, closeTo(100, 0.001));
    expect(rect.height, closeTo(100, 0.001));
  });

  test('cropRectFor accounts for a scaled transform', () async {
    final image = await _solid(100, 100, const Color(0xFF808080));
    // Image drawn 100px wide, zoomed 2x => 200px on screen; a 100px window over
    // the left is the left 50px of the image.
    final rect = cropRectFor(
      transform: Matrix4.identity()..scaleByDouble(2, 2, 1, 1),
      window: const Rect.fromLTWH(0, 0, 100, 100),
      imageRect: const Rect.fromLTWH(0, 0, 100, 100),
      image: image,
    );
    expect(rect.left, closeTo(0, 0.001));
    expect(rect.width, closeTo(50, 0.001));
  });

  test('renderCrop caps the long side at maxEdge without upscaling', () async {
    final image = await _solid(400, 200, const Color(0xFF123456));
    final cropped = await renderCrop(
      image: image,
      srcRect: const Rect.fromLTWH(0, 0, 400, 200),
      maxEdge: 100,
    );
    addTearDown(cropped.dispose);
    expect(cropped.width, 100);
    expect(cropped.height, 50);
  });

  test('renderCrop extracts the requested quadrant', () async {
    final image = await _quadrants();
    // Bottom-right quadrant of the 2x2 => yellow.
    final cropped = await renderCrop(
      image: image,
      srcRect: const Rect.fromLTWH(1, 1, 1, 1),
      maxEdge: 1,
    );
    addTearDown(cropped.dispose);
    final px = await _pixel(cropped, 0, 0);
    expect(px.r, greaterThan(200));
    expect(px.g, greaterThan(200));
    expect(px.b, lessThan(60));
  });

  test('rotateImage swaps the axes for a quarter turn', () async {
    final image = await _solid(40, 20, const Color(0xFF808080));
    final rotated = await rotateImage(image, 1);
    addTearDown(rotated.dispose);
    expect(rotated.width, 20);
    expect(rotated.height, 40);
  });

  test('rotateImage returns the same image for a zero turn', () async {
    final image = await _solid(10, 10, const Color(0xFF808080));
    expect(identical(await rotateImage(image, 0), image), isTrue);
  });

  group('encodeCrop', () {
    test('PNG output has the PNG signature', () async {
      final image = await _solid(8, 8, const Color(0xFF204060));
      final bytes = await encodeCrop(image, const CropFormat.png());
      expect(
        bytes.sublist(0, 8),
        [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      );
    });

    test('JPEG output has the SOI signature', () async {
      final image = await _solid(8, 8, const Color(0xFF204060));
      final bytes = await encodeCrop(image, const CropFormat.jpeg());
      expect(bytes[0], 0xFF);
      expect(bytes[1], 0xD8);
    });

    test('lower JPEG quality produces fewer bytes', () async {
      final image = await _quadrants();
      final big = await encodeCrop(image, const CropFormat.jpeg(quality: 95));
      final small = await encodeCrop(image, const CropFormat.jpeg(quality: 20));
      expect(small.length, lessThan(big.length));
    });

    test('JPEG composites transparency onto white, not black', () async {
      // A fully transparent image: JPEG can't store alpha, so the background
      // shows through. It must be white (the fix), not black.
      final transparent = await _solid(4, 4, const Color(0x00000000));
      final bytes = await encodeCrop(
        transparent,
        const CropFormat.jpeg(quality: 100),
      );
      final decoded = await _decode(bytes);
      addTearDown(decoded.dispose);
      final px = await _pixel(decoded, 0, 0);
      expect(px.r, greaterThan(240));
      expect(px.g, greaterThan(240));
      expect(px.b, greaterThan(240));
    });
  });
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  return frame.image;
}
