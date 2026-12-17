import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crop_view/crop_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a solid image directly, WITHOUT decoding encoded bytes.
///
/// The engine's decode of JPEG/PNG bytes does not run under `flutter_test`, so
/// these tests inject this through [CropView.decoder] instead — the same seam a
/// host uses to supply an already-decoded image. `PictureRecorder.toImage`
/// *does* run under the test binding (inside `runAsync`).
Future<ui.Image> _solid(int w, int h, [Color color = const Color(0xFF3366AA)]) {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = color,
  );
  return recorder.endRecording().toImage(w, h);
}

/// Pumps a [CropView] whose decoder yields a [w]x[h] synthetic image, then
/// advances the real-async decode until the controller is ready.
///
/// `pumpWidget` runs inside `runAsync` so the decoder future (a real
/// `toImage`) resolves; the alternating pump applies the resulting setState and
/// the layout post-frame.
Future<void> _pumpView(
  WidgetTester tester,
  CropController controller, {
  required int w,
  required int h,
  Size size = const Size(400, 300),
  bool failDecode = false,
  Widget Function(BuildContext)? errorBuilder,
  EdgeInsets padding = const EdgeInsets.all(16),
  Future<ui.Image> Function()? image,
}) async {
  final app = MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: CropView(
            imageBytes: Uint8List(0),
            controller: controller,
            errorBuilder: errorBuilder,
            padding: padding,
            decoder: (_) => failDecode
                ? Future.error('bad')
                : (image?.call() ?? _solid(w, h)),
          ),
        ),
      ),
    ),
  );
  await tester.runAsync(() => tester.pumpWidget(app));
  for (var i = 0; i < 20 && !controller.isReady; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('becomes ready and produces a JPEG once laid out', (tester) async {
    final controller = CropController(aspectRatio: 1);
    addTearDown(controller.dispose);

    await _pumpView(tester, controller, w: 200, h: 200);

    expect(controller.isReady, isTrue);
    expect(controller.cropRect.isEmpty, isFalse);

    Uint8List? jpeg;
    await tester.runAsync(() async => jpeg = await controller.crop(maxEdge: 100));
    expect(jpeg, isNotNull);
    expect(jpeg!.sublist(0, 2), [0xFF, 0xD8]); // JPEG SOI
  });

  testWidgets('a square ratio yields a square crop from a landscape image',
      (tester) async {
    final controller = CropController(aspectRatio: 1);
    addTearDown(controller.dispose);

    await _pumpView(tester, controller, w: 400, h: 200);

    ui.Image? cropped;
    await tester.runAsync(
      () async => cropped = await controller.cropToImage(maxEdge: 500),
    );
    addTearDown(() => cropped?.dispose());
    expect(cropped, isNotNull);
    expect(cropped!.width, cropped!.height); // square
  });

  testWidgets('rotateRight swaps the reported orientation', (tester) async {
    final controller = CropController();
    addTearDown(controller.dispose);
    await _pumpView(tester, controller, w: 200, h: 200);

    expect(controller.quarterTurns, 0);
    await tester.runAsync(() async => controller.rotateRight());
    await tester.pump();
    await tester.pump();
    expect(controller.quarterTurns, 1);
    expect(controller.isReady, isTrue);
  });

  testWidgets('reset clears rotation and zoom', (tester) async {
    final controller = CropController(aspectRatio: 1);
    addTearDown(controller.dispose);
    await _pumpView(tester, controller, w: 200, h: 200);

    await tester.runAsync(() async {
      controller.zoomIn();
      controller.rotateRight();
    });
    await tester.pump();
    expect(controller.isTransformed, isTrue);

    await tester.runAsync(() async => controller.reset());
    await tester.pump();
    await tester.pump();
    expect(controller.quarterTurns, 0);
    expect(controller.isTransformed, isFalse);
  });

  testWidgets('the padding keeps the box and its handles inside the view',
      (tester) async {
    final controller = CropController();
    addTearDown(controller.dispose);
    // A wide view: the image fills the height, where the handles would be cut.
    await _pumpView(tester, controller, w: 200, h: 200);

    final view = tester.getRect(find.byType(CropView));
    final box = controller.cropRect;
    expect(box.top, 16);
    expect(box.bottom, view.height - 16);
    expect(box, controller.imageRectInView);

    // Zoomed in, the image passes the view's edges but the box stays clear.
    controller.zoomIn();
    controller.zoomIn();
    await tester.pump();
    expect(controller.imageRectInView.top, lessThan(0));
    expect(controller.cropRect.top, greaterThanOrEqualTo(16));
    expect(controller.cropRect.bottom, lessThanOrEqualTo(view.height - 16));
  });

  testWidgets('a full-size crop copies the pixels unchanged', (tester) async {
    // One-pixel stripes: any resampling or half-pixel shift blends them.
    Future<ui.Image> stripes() {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      for (var x = 0; x < 100; x++) {
        canvas.drawRect(
          Rect.fromLTWH(x.toDouble(), 0, 1, 80),
          ui.Paint()
            ..color = x.isEven ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        );
      }
      return recorder.endRecording().toImage(100, 80);
    }

    final controller = CropController();
    addTearDown(controller.dispose);
    await _pumpView(tester, controller, w: 100, h: 80, image: stripes);
    // Pull the left edge in by a fraction of an image pixel.
    controller.dragBox(CropHandle.left, const Offset(13.3, 0));
    final area = controller.imageCropRect!;
    expect(area.left, area.left.roundToDouble());
    expect(area.width, area.width.roundToDouble());

    ui.Image? cropped;
    await tester.runAsync(
      () async => cropped = await controller.cropToImage(maxEdge: 1000),
    );
    addTearDown(() => cropped?.dispose());
    expect(cropped!.width, area.width.toInt());
    expect(cropped!.height, 80);
    final pixels = await tester.runAsync(
      () => cropped!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    for (var x = 0; x < cropped!.width; x++) {
      final red = pixels!.getUint8(x * 4);
      final expected = (area.left.toInt() + x).isEven ? 0 : 255;
      expect(red, expected, reason: 'column $x');
    }
  });

  testWidgets('crop returns null before the image is ready', (tester) async {
    final controller = CropController();
    addTearDown(controller.dispose);
    expect(await controller.crop(maxEdge: 100), isNull);
  });

  testWidgets('a failed decode shows the error builder', (tester) async {
    final controller = CropController();
    addTearDown(controller.dispose);
    await _pumpView(
      tester,
      controller,
      w: 1,
      h: 1,
      failDecode: true,
      errorBuilder: (_) => const Text('bad image'),
    );
    expect(find.text('bad image'), findsOneWidget);
    expect(controller.isReady, isFalse);
  });
}
