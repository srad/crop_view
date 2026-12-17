import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'crop_controller.dart';
import 'crop_geometry.dart';
import 'crop_image.dart';

/// An image cropper with a draggable crop box.
///
/// The image is laid out to fit the view and can be panned and zoomed; the crop
/// box is dragged and resized over it and is always kept inside the image, so a
/// crop can never include anything that is not part of the picture. Give
/// [CropController.aspectRatio] a value to lock the box's shape, or leave it
/// null for a free crop.
///
/// The widget draws only the image, the box and its handles. Toolbars belong to
/// the host, which drives them through [CropController] — that keeps this
/// package free of icons, strings and any design system.
///
/// ```dart
/// CropView(imageBytes: bytes, controller: controller)
/// ```
class CropView extends StatefulWidget {
  /// Creates a crop view over [imageBytes].
  const CropView({
    super.key,
    required this.imageBytes,
    required this.controller,
    this.backgroundColor = const Color(0xFF1B1B1B),
    this.scrimColor = const Color(0x99000000),
    this.boxColor = const Color(0xFFFFFFFF),
    this.gridColor = const Color(0x66FFFFFF),
    this.maxDecodedDimension = 2160,
    this.padding = const EdgeInsets.all(16),
    this.decoder,
    this.loadingBuilder,
    this.errorBuilder,
  });

  /// The encoded image (JPEG, PNG, …) to crop.
  final Uint8List imageBytes;

  /// Turns [imageBytes] into a [ui.Image]. Defaults to [decodeBoundedImage],
  /// which decodes and downscales to [maxDecodedDimension].
  ///
  /// Override it to decode differently, or to supply an image the host already
  /// has in hand. (It is also the seam tests use, since the engine's decode of
  /// encoded bytes does not run under `flutter_test`.) The view takes ownership
  /// of the returned image.
  final Future<ui.Image> Function(Uint8List bytes)? decoder;

  /// Holds the crop box and the pan/zoom/rotate state, and does the cropping.
  final CropController controller;

  /// Painted behind the image.
  final Color backgroundColor;

  /// Painted over the image outside the crop box.
  final Color scrimColor;

  /// Outlines the crop box and fills its handles.
  final Color boxColor;

  /// The thirds guides inside the crop box.
  final Color gridColor;

  /// Longest side the source is decoded at. Bounds memory for large photos
  /// while staying well above any sensible output size.
  final int maxDecodedDimension;

  /// Space between the view's edges and the image, so the box's border and
  /// handles are drawn in full when the box reaches the image's edge. The box
  /// also stays this far inside the view when the image is zoomed.
  final EdgeInsets padding;

  /// Shown while the image decodes.
  final WidgetBuilder? loadingBuilder;

  /// Shown when the image cannot be decoded.
  final WidgetBuilder? errorBuilder;

  @override
  State<CropView> createState() => _CropViewState();
}

class _CropViewState extends State<CropView> {
  /// Hit area of a handle. Larger than it looks, so the corners stay grabbable.
  static const double _handleTouchSize = 36;
  static const double _handleVisualSize = 14;

  ui.Image? _image;
  Object? _error;
  int _decodeToken = 0;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(CropView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.imageBytes, widget.imageBytes)) _decode();
  }

  Future<void> _decode() async {
    final token = ++_decodeToken;
    setState(() {
      _image = null;
      _error = null;
    });
    try {
      final decode = widget.decoder ??
          (bytes) => decodeBoundedImage(
                bytes,
                maxDimension: widget.maxDecodedDimension,
              );
      final image = await decode(widget.imageBytes);
      // A newer decode started, or the view went away: drop this result rather
      // than handing the controller an image nobody will dispose.
      if (!mounted || token != _decodeToken) {
        image.dispose();
        return;
      }
      widget.controller.adoptImage(image);
      setState(() => _image = image);
    } catch (error) {
      if (!mounted || token != _decodeToken) return;
      setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return ColoredBox(
        color: widget.backgroundColor,
        child: widget.errorBuilder?.call(context) ??
            const Center(
              child: Icon(Icons.broken_image_outlined, size: 48),
            ),
      );
    }
    if (_image == null) {
      return ColoredBox(
        color: widget.backgroundColor,
        child: widget.loadingBuilder?.call(context) ??
            const Center(child: CircularProgressIndicator()),
      );
    }
    return ColoredBox(
      color: widget.backgroundColor,
      child: LayoutBuilder(
        builder: (context, constraints) => _build(constraints.biggest),
      ),
    );
  }

  Widget _build(Size viewport) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final image = widget.controller.displayImage ?? _image!;
        final padding = widget.padding;
        final imageRect = containRect(
          padding.deflateSize(viewport),
          Size(image.width.toDouble(), image.height.toDouble()),
        ).shift(padding.topLeft);
        // Report after the frame: updateLayout notifies, and notifying during a
        // build would rebuild this very builder.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            widget.controller.updateLayout(
              viewport: viewport,
              imageRectInChild: imageRect,
              padding: padding,
            );
          }
        });
        final box = widget.controller.cropRect;
        return Stack(
          fit: StackFit.expand,
          children: [
            // The child is viewport-sized with the image contained inside it, so
            // InteractiveViewer's own bounds keep the picture from being pushed
            // out of view, and the letterbox travels with it.
            InteractiveViewer(
              transformationController: widget.controller.transformation,
              constrained: false,
              boundaryMargin: EdgeInsets.zero,
              minScale: 1,
              maxScale: CropController.maxScale,
              onInteractionEnd: (_) => widget.controller.syncBoxToImage(),
              child: SizedBox.fromSize(
                size: viewport,
                // BoxFit.contain centres and letterboxes the image inside the
                // padded viewport-sized box, which is exactly what
                // `containRect` (`imageRect`) computes for the crop maths.
                child: Padding(
                  padding: padding,
                  child: RawImage(
                    image: image,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
            ),
            if (!box.isEmpty) ...[
              IgnorePointer(
                child: CustomPaint(
                  painter: _BoxPainter(
                    box: box,
                    scrim: widget.scrimColor,
                    border: widget.boxColor,
                    grid: widget.gridColor,
                  ),
                ),
              ),
              // Dragging inside the box moves it; the handles resize it.
              // Everything else falls through to the viewer above, so the image
              // still pans and zooms.
              Positioned.fromRect(
                rect: box,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanUpdate: (details) => widget.controller.dragBox(
                    CropHandle.move,
                    details.delta,
                  ),
                ),
              ),
              for (final handle in CropHandle.values)
                if (handle != CropHandle.move) _handle(handle, box),
            ],
          ],
        );
      },
    );
  }

  Widget _handle(CropHandle handle, Rect box) {
    final centre = _handleCentre(handle, box);
    return Positioned(
      left: centre.dx - _handleTouchSize / 2,
      top: centre.dy - _handleTouchSize / 2,
      width: _handleTouchSize,
      height: _handleTouchSize,
      child: MouseRegion(
        cursor: _cursorFor(handle),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanUpdate: (details) =>
              widget.controller.dragBox(handle, details.delta),
          child: Center(
            child: _HandleDot(
              size: _handleVisualSize,
              color: widget.boxColor,
              isCorner: _isCorner(handle),
            ),
          ),
        ),
      ),
    );
  }

  static bool _isCorner(CropHandle handle) => switch (handle) {
    CropHandle.topLeft ||
    CropHandle.topRight ||
    CropHandle.bottomLeft ||
    CropHandle.bottomRight => true,
    _ => false,
  };

  static Offset _handleCentre(CropHandle handle, Rect box) => switch (handle) {
    CropHandle.topLeft => box.topLeft,
    CropHandle.top => box.topCenter,
    CropHandle.topRight => box.topRight,
    CropHandle.right => box.centerRight,
    CropHandle.bottomRight => box.bottomRight,
    CropHandle.bottom => box.bottomCenter,
    CropHandle.bottomLeft => box.bottomLeft,
    CropHandle.left => box.centerLeft,
    CropHandle.move => box.center,
  };

  static MouseCursor _cursorFor(CropHandle handle) => switch (handle) {
    CropHandle.topLeft ||
    CropHandle.bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
    CropHandle.topRight ||
    CropHandle.bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
    CropHandle.top || CropHandle.bottom => SystemMouseCursors.resizeUpDown,
    CropHandle.left || CropHandle.right => SystemMouseCursors.resizeLeftRight,
    CropHandle.move => SystemMouseCursors.move,
  };
}

/// Dims everything outside the crop box, outlines it and draws thirds guides.
class _BoxPainter extends CustomPainter {
  const _BoxPainter({
    required this.box,
    required this.scrim,
    required this.border,
    required this.grid,
  });

  final Rect box;
  final Color scrim;
  final Color border;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRect(box),
    );
    canvas.drawPath(outside, Paint()..color = scrim);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final dx = box.left + box.width * i / 3;
      final dy = box.top + box.height * i / 3;
      canvas
        ..drawLine(Offset(dx, box.top), Offset(dx, box.bottom), gridPaint)
        ..drawLine(Offset(box.left, dy), Offset(box.right, dy), gridPaint);
    }

    canvas.drawRect(
      box,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_BoxPainter old) =>
      old.box != box ||
      old.scrim != scrim ||
      old.border != border ||
      old.grid != grid;
}

/// The visual dot for a resize handle.
class _HandleDot extends StatelessWidget {
  const _HandleDot({
    required this.size,
    required this.color,
    required this.isCorner,
  });

  final double size;
  final Color color;
  final bool isCorner;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: isCorner ? size : size * 0.75,
      height: isCorner ? size : size * 0.75,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 3),
        ],
      ),
    );
  }
}
