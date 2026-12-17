import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/widgets.dart';

import 'crop_format.dart';
import 'crop_geometry.dart';
import 'crop_image.dart';

/// Drives a [CropView]: holds the image, the crop box and the pan/zoom/rotate
/// state, and performs the crop.
///
/// The controller deliberately renders nothing and owns no strings — the host
/// supplies its own toolbar, icons and labels, so this package needs no
/// localization and cannot drift into an app's design system.
///
/// Create one per [CropView] and [dispose] it with the surrounding widget.
///
/// ```dart
/// final controller = CropController(aspectRatio: 1); // square; null = free
/// // ...
/// CropView(imageBytes: bytes, controller: controller);
/// // ...
/// final jpeg = await controller.crop(
///   maxEdge: 1080,
///   format: const CropFormat.jpeg(quality: 85),
/// );
/// ```
class CropController extends ChangeNotifier {
  /// Creates a controller.
  ///
  /// [aspectRatio] is width / height. Pass null — the default — for a free crop
  /// the user can drag to any shape; pass 1 for a square, 16 / 9 for widescreen,
  /// and so on. It cannot be changed afterwards: create a new controller (and a
  /// new [CropView]) for a different ratio.
  CropController({this.aspectRatio})
    : assert(
        aspectRatio == null || aspectRatio > 0,
        'aspectRatio must be > 0, or null for a free crop',
      );

  /// How much one [zoomIn]/[zoomOut] step scales the image.
  static const double zoomStep = 1.4;

  /// Largest zoom allowed. `InteractiveViewer` defaults to 2.5, which is too
  /// tight for cropping a detail out of a large photo.
  static const double maxScale = 5;

  /// Width / height the crop box is locked to, or null for a free crop.
  final double? aspectRatio;

  /// The transform of the image behind the crop box. Wired to the view's
  /// `InteractiveViewer`; exposed for tests and advanced hosts.
  final TransformationController transformation = TransformationController();

  ui.Image? _source;
  ui.Image? _display;
  int _quarterTurns = 0;
  Size _viewport = Size.zero;
  Rect _imageRectInChild = Rect.zero;
  EdgeInsets _padding = EdgeInsets.zero;
  Rect _cropRect = Rect.zero;
  bool _cropping = false;

  /// Whether the image has decoded and the view has been laid out, so a crop
  /// would produce something. False while a crop is running.
  bool get isReady =>
      _display != null && !_cropping && !_cropRect.isEmpty;

  /// Whether anything has been rotated, zoomed, or the box moved from its
  /// initial position — i.e. whether [reset] would do anything.
  bool get isTransformed =>
      _quarterTurns != 0 ||
      transformation.value != Matrix4.identity() ||
      _cropRect != _initialBox();

  /// Quarter turns clockwise currently applied.
  int get quarterTurns => _quarterTurns;

  /// The image being cropped, already rotated. Null until decoding finishes.
  ui.Image? get displayImage => _display;

  /// The crop box, in the view's coordinates.
  Rect get cropRect => _cropRect;

  /// The image's on-screen rect. It may reach past the view when zoomed.
  Rect get imageRectInView =>
      MatrixUtils.transformRect(transformation.value, _imageRectInChild);

  /// The bounds the crop box is kept inside: the part of the image that is in
  /// view, at least the view's padding away from its edges.
  Rect get boxBounds {
    final image = imageRectInView;
    final visible = image.intersect(_padding.deflateRect(Offset.zero & _viewport));
    return visible.isEmpty || visible.width <= 0 || visible.height <= 0
        ? image
        : visible;
  }

  /// What the box covers, in pixels of [displayImage] (the decoded image,
  /// turned by [quarterTurns]); whole pixels, as [crop] copies them. Null
  /// until the view is laid out. Lets a host cut the crop from its own copy of
  /// the image, such as a larger original.
  Rect? get imageCropRect {
    final image = _display;
    if (image == null || _cropRect.isEmpty) return null;
    final rect = snapToPixels(cropRectFor(
      transform: transformation.value,
      window: _cropRect,
      imageRect: _imageRectInChild,
      image: image,
    ));
    return rect.isEmpty ? null : rect;
  }

  /// Turns the image 90° counter-clockwise.
  Future<void> rotateLeft() => _setRotation(_quarterTurns - 1);

  /// Turns the image 90° clockwise.
  Future<void> rotateRight() => _setRotation(_quarterTurns + 1);

  /// Zooms in one step about the centre of the view.
  void zoomIn() => _zoomBy(zoomStep);

  /// Zooms out one step, stopping at the point where the image fits the view.
  void zoomOut() => _zoomBy(1 / zoomStep);

  /// Restores the initial rotation, zoom and crop box.
  Future<void> reset() async {
    transformation.value = Matrix4.identity();
    if (_quarterTurns != 0) {
      await _setRotation(0);
      return;
    }
    _cropRect = _initialBox();
    notifyListeners();
  }

  /// Crops what the box currently covers and encodes it.
  ///
  /// The result's longest side is at most [maxEdge], and it is never upscaled
  /// past the cropped region's own resolution. Returns null when not [isReady].
  Future<Uint8List?> crop({
    required int maxEdge,
    CropFormat format = const CropFormat.jpeg(),
  }) async {
    final cropped = await cropToImage(maxEdge: maxEdge, format: format);
    if (cropped == null) return null;
    try {
      return await encodeCrop(cropped, format);
    } finally {
      cropped.dispose();
    }
  }

  /// The cropped image without encoding — useful for previews and tests. The
  /// caller owns the returned image. Returns null when not [isReady].
  Future<ui.Image?> cropToImage({
    required int maxEdge,
    CropFormat format = const CropFormat.jpeg(),
  }) async {
    final image = _display;
    if (image == null || !isReady) return null;
    _cropping = true;
    notifyListeners();
    try {
      final srcRect = cropRectFor(
        transform: transformation.value,
        window: _cropRect,
        imageRect: _imageRectInChild,
        image: image,
      );
      if (srcRect.isEmpty) return null;
      return await renderCrop(
        image: image,
        srcRect: srcRect,
        maxEdge: maxEdge,
        // JPEG has no alpha; compositing here keeps transparent source pixels
        // from encoding as black.
        background: format is JpegCropFormat ? kJpegBackground : null,
      );
    } finally {
      _cropping = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    transformation.dispose();
    _disposeImages();
    super.dispose();
  }

  // --- View wiring --------------------------------------------------------
  //
  // Called by CropView. Public because a host writing its own view on top of
  // this controller needs them; not part of the everyday API.

  /// Adopts a freshly decoded [image]; the controller takes ownership.
  void adoptImage(ui.Image image) {
    _disposeImages();
    _source = image;
    _display = image;
    _quarterTurns = 0;
    transformation.value = Matrix4.identity();
    _cropRect = Rect.zero; // re-derived once the view reports its layout
    notifyListeners();
  }

  /// Reports the laid-out viewport and where the image sits inside it.
  ///
  /// [padding] is the view's inset that the box keeps clear of (see
  /// [boxBounds]).
  void updateLayout({
    required Size viewport,
    required Rect imageRectInChild,
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    final layoutChanged = _viewport != viewport ||
        _imageRectInChild != imageRectInChild ||
        _padding != padding;
    _padding = padding;
    // The box still needs deriving after a rotation clears it even when the
    // layout is identical (a square image keeps its rect across a turn), so an
    // empty box always falls through.
    if (!layoutChanged && !_cropRect.isEmpty) return;
    _viewport = viewport;
    _imageRectInChild = imageRectInChild;
    _cropRect = _cropRect.isEmpty
        ? _initialBox()
        : CropGeometry.clamp(_cropRect, boxBounds, aspectRatio);
    notifyListeners();
  }

  /// Applies a drag of [handle] by [delta] to the crop box.
  void dragBox(CropHandle handle, Offset delta) {
    if (_cropRect.isEmpty) return;
    _cropRect = CropGeometry.resize(
      _cropRect,
      handle,
      delta,
      boxBounds,
      aspectRatio,
    );
    notifyListeners();
  }

  /// Re-clamps the box after the image moved under it (a pan or a fling).
  void syncBoxToImage() {
    if (_cropRect.isEmpty) return;
    final clamped = CropGeometry.clamp(_cropRect, boxBounds, aspectRatio);
    if (clamped == _cropRect) return;
    _cropRect = clamped;
    notifyListeners();
  }

  Rect _initialBox() => CropGeometry.initialBox(boxBounds, aspectRatio);

  void _disposeImages() {
    if (!identical(_display, _source)) _display?.dispose();
    _source?.dispose();
    _display = null;
    _source = null;
  }

  Future<void> _setRotation(int quarterTurns) async {
    final source = _source;
    if (source == null) return;
    final turns = quarterTurns % 4;
    final rotated = await rotateImage(source, turns);
    if (!identical(_display, _source)) _display?.dispose();
    _display = rotated;
    _quarterTurns = turns;
    // The image's shape changed, so any pan/zoom and the box are meaningless;
    // start the new orientation clean. The view reports the new layout next
    // frame, which re-derives the box.
    transformation.value = Matrix4.identity();
    _cropRect = Rect.zero;
    notifyListeners();
  }

  /// Scales about the view centre. The box is then pulled back inside the
  /// image, which may have shrunk away from it.
  void _zoomBy(double factor) {
    if (_viewport.isEmpty) return;
    final centre = Offset(_viewport.width / 2, _viewport.height / 2);
    final current = transformation.value.clone();
    final scale = current.getMaxScaleOnAxis();
    final next = clampDouble(scale * factor, 1, maxScale);
    if ((next - scale).abs() < 1e-6) return;
    final applied = next / scale;
    final zoomed = Matrix4.identity()
      ..translateByDouble(centre.dx, centre.dy, 0, 1)
      ..scaleByDouble(applied, applied, 1, 1)
      ..translateByDouble(-centre.dx, -centre.dy, 0, 1);
    transformation.value = zoomed.multiplied(current);
    _clampPan();
    _cropRect = CropGeometry.clamp(_cropRect, boxBounds, aspectRatio);
    notifyListeners();
  }

  /// Keeps the child inside the viewport after a programmatic zoom.
  /// `InteractiveViewer` enforces this for gestures but not for transforms set
  /// from code.
  void _clampPan() {
    final m = transformation.value.clone();
    final scale = m.getMaxScaleOnAxis();
    final translation = m.getTranslation();
    // Translation is negative-left: the visible window is [-dx, -dx + w].
    final dx = clampDouble(
      translation.x,
      math.min(_viewport.width - _viewport.width * scale, 0),
      0,
    );
    final dy = clampDouble(
      translation.y,
      math.min(_viewport.height - _viewport.height * scale, 0),
      0,
    );
    m.setTranslationRaw(dx, dy, 0);
    transformation.value = m;
  }
}
