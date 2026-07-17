import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

import 'crop_format.dart';

/// Background painted under the image when encoding JPEG, which has no alpha
/// channel. Transparent pixels would otherwise encode as black.
const Color kJpegBackground = Color(0xFFFFFFFF);

/// Decodes [bytes] into a [ui.Image], downscaling so neither side exceeds
/// [maxDimension].
///
/// The size is read from the encoded header first ([ui.ImageDescriptor]), so a
/// very large photo is downscaled *during* decode rather than being fully
/// expanded in memory and shrunk afterwards. Images already within the limit are
/// decoded at their natural size — never upscaled.
Future<ui.Image> decodeBoundedImage(
  Uint8List bytes, {
  int maxDimension = 2160,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final longest = math.max(descriptor.width, descriptor.height);
  ui.Codec codec;
  try {
    if (longest > maxDimension) {
      final scale = maxDimension / longest;
      codec = await descriptor.instantiateCodec(
        targetWidth: (descriptor.width * scale).round().clamp(1, maxDimension),
        targetHeight: (descriptor.height * scale).round().clamp(1, maxDimension),
      );
    } else {
      codec = await descriptor.instantiateCodec();
    }
  } finally {
    descriptor.dispose();
  }
  try {
    final frame = await codec.getNextFrame();
    return frame.image;
  } finally {
    codec.dispose();
  }
}

/// Returns [source] turned clockwise by [quarterTurns] × 90°.
///
/// Rotation is baked into the image rather than carried in the view transform,
/// which keeps the crop maths (see [cropRectFor]) a pure pan/zoom problem.
/// Returns the same image for a zero rotation; the caller owns disposal of any
/// new image.
Future<ui.Image> rotateImage(ui.Image source, int quarterTurns) async {
  final turns = quarterTurns % 4;
  if (turns == 0) return source;
  final swapsAxes = turns.isOdd;
  final width = swapsAxes ? source.height : source.width;
  final height = swapsAxes ? source.width : source.height;

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas
    ..translate(width / 2, height / 2)
    ..rotate(turns * math.pi / 2)
    ..translate(-source.width / 2, -source.height / 2)
    ..drawImage(source, ui.Offset.zero, ui.Paint());
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// Maps the crop [window] (view coordinates) back to a rect in [image] pixels.
///
/// [transform] maps child coordinates to view coordinates, and [imageRect] is
/// where the image sits inside that child — the image is laid out to *contain*,
/// so the child also holds the letterbox around it.
///
/// The result is clamped to the image bounds: drift in the inverse transform can
/// otherwise leave the rect a fraction of a pixel outside, which `drawImageRect`
/// renders as a smeared edge.
Rect cropRectFor({
  required Matrix4 transform,
  required Rect window,
  required Rect imageRect,
  required ui.Image image,
}) {
  final inChild = MatrixUtils.inverseTransformRect(transform, window);
  final scaleX = image.width / imageRect.width;
  final scaleY = image.height / imageRect.height;
  final raw = Rect.fromLTRB(
    (inChild.left - imageRect.left) * scaleX,
    (inChild.top - imageRect.top) * scaleY,
    (inChild.right - imageRect.left) * scaleX,
    (inChild.bottom - imageRect.top) * scaleY,
  );
  final bounds = Rect.fromLTWH(
    0,
    0,
    image.width.toDouble(),
    image.height.toDouble(),
  );
  return raw.intersect(bounds);
}

/// Where an image of [imageSize] sits inside [box] when laid out to contain it
/// (centred, aspect preserved, letterboxed).
Rect containRect(Size box, Size imageSize) {
  if (box.isEmpty || imageSize.isEmpty) return Rect.zero;
  final scale = math.min(
    box.width / imageSize.width,
    box.height / imageSize.height,
  );
  final width = imageSize.width * scale;
  final height = imageSize.height * scale;
  return Rect.fromLTWH(
    (box.width - width) / 2,
    (box.height - height) / 2,
    width,
    height,
  );
}

/// Renders [srcRect] of [image] into a new image whose longest side is
/// [maxEdge], preserving the source rect's aspect ratio.
///
/// The output is never upscaled beyond the cropped region's own resolution, so
/// cropping a small region of a small image does not fabricate pixels.
Future<ui.Image> renderCrop({
  required ui.Image image,
  required Rect srcRect,
  required int maxEdge,
  Color? background,
}) async {
  final longest = math.max(srcRect.width, srcRect.height);
  final scale = math.min(maxEdge / longest, 1.0);
  final width = (srcRect.width * scale).round().clamp(1, maxEdge);
  final height = (srcRect.height * scale).round().clamp(1, maxEdge);
  final dst = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, dst);
  if (background != null) {
    canvas.drawRect(dst, ui.Paint()..color = background);
  }
  canvas.drawImageRect(
    image,
    srcRect,
    dst,
    ui.Paint()..filterQuality = FilterQuality.high,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// Encodes [image] in [format].
///
/// PNG goes through the engine's own encoder, which handles alpha correctly and
/// runs natively. JPEG has no engine encoder, so the raw pixels are handed to
/// `package:image`; `rawRgba` is premultiplied, which is lossless to convert
/// only because the caller has already composited onto an opaque background.
Future<Uint8List> encodeCrop(ui.Image image, CropFormat format) async {
  switch (format) {
    case PngCropFormat():
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw StateError('Encoding the cropped image as PNG failed.');
      }
      return data.buffer.asUint8List();
    case JpegCropFormat(:final quality):
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        throw StateError('Reading the cropped image pixels failed.');
      }
      final raw = img.Image.fromBytes(
        width: image.width,
        height: image.height,
        bytes: data.buffer,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      );
      return img.encodeJpg(raw, quality: quality);
  }
}
