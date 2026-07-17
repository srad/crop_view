import 'dart:math' as math;

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/painting.dart';

/// The part of a crop box a drag is acting on.
enum CropHandle {
  /// Moving the whole box.
  move,

  /// Top-left corner.
  topLeft,

  /// Top edge.
  top,

  /// Top-right corner.
  topRight,

  /// Right edge.
  right,

  /// Bottom-right corner.
  bottomRight,

  /// Bottom edge.
  bottom,

  /// Bottom-left corner.
  bottomLeft,

  /// Left edge.
  left;

  /// Whether this handle moves the box's left edge.
  bool get movesLeft =>
      this == topLeft || this == left || this == bottomLeft;

  /// Whether this handle moves the box's right edge.
  bool get movesRight =>
      this == topRight || this == right || this == bottomRight;

  /// Whether this handle moves the box's top edge.
  bool get movesTop => this == topLeft || this == top || this == topRight;

  /// Whether this handle moves the box's bottom edge.
  bool get movesBottom =>
      this == bottomLeft || this == bottom || this == bottomRight;
}

/// Pure geometry for the crop box. Kept free of widgets so the fiddly parts —
/// ratio-locked resizing and staying inside the image — are directly testable.
abstract final class CropGeometry {
  /// Smallest crop box, in view pixels. Small enough not to fight the user,
  /// large enough to stay grabbable.
  static const double minSide = 32;

  /// The starting crop box for [bounds]: the whole image, or the largest
  /// [aspectRatio] rect centred in it.
  static Rect initialBox(Rect bounds, double? aspectRatio) {
    if (aspectRatio == null) return bounds;
    return _fitRatio(bounds, aspectRatio);
  }

  /// The largest [aspectRatio] rect centred inside [bounds].
  static Rect _fitRatio(Rect bounds, double aspectRatio) {
    var width = bounds.width;
    var height = width / aspectRatio;
    if (height > bounds.height) {
      height = bounds.height;
      width = height * aspectRatio;
    }
    return Rect.fromLTWH(
      bounds.left + (bounds.width - width) / 2,
      bounds.top + (bounds.height - height) / 2,
      width,
      height,
    );
  }

  /// Moves [box] by [delta], stopping at the edges of [bounds].
  ///
  /// Moving never resizes: the box slides until it hits a side, rather than
  /// being squashed against it.
  static Rect move(Rect box, Offset delta, Rect bounds) {
    final width = math.min(box.width, bounds.width);
    final height = math.min(box.height, bounds.height);
    final left = clampDouble(
      box.left + delta.dx,
      bounds.left,
      math.max(bounds.left, bounds.right - width),
    );
    final top = clampDouble(
      box.top + delta.dy,
      bounds.top,
      math.max(bounds.top, bounds.bottom - height),
    );
    return Rect.fromLTWH(left, top, width, height);
  }

  /// Applies a [delta] drag of [handle] to [box].
  ///
  /// With an [aspectRatio] the box keeps its shape: the dragged edge leads and
  /// the other axis follows, anchored so the opposite corner/edge stays put.
  /// The result never leaves [bounds] and never shrinks below [minSide].
  static Rect resize(
    Rect box,
    CropHandle handle,
    Offset delta,
    Rect bounds,
    double? aspectRatio,
  ) {
    if (handle == CropHandle.move) return move(box, delta, bounds);

    var left = box.left;
    var top = box.top;
    var right = box.right;
    var bottom = box.bottom;

    if (handle.movesLeft) {
      left = clampDouble(box.left + delta.dx, bounds.left, box.right - minSide);
    }
    if (handle.movesRight) {
      right = clampDouble(
        box.right + delta.dx,
        box.left + minSide,
        bounds.right,
      );
    }
    if (handle.movesTop) {
      top = clampDouble(box.top + delta.dy, bounds.top, box.bottom - minSide);
    }
    if (handle.movesBottom) {
      bottom = clampDouble(
        box.bottom + delta.dy,
        box.top + minSide,
        bounds.bottom,
      );
    }

    var next = Rect.fromLTRB(left, top, right, bottom);
    if (aspectRatio != null) {
      next = _applyRatio(next, box, handle, bounds, aspectRatio);
    }
    return next;
  }

  /// Forces [next] to [aspectRatio], anchored at the fixed corner implied by
  /// [handle], then pulls it back inside [bounds] if the correction pushed it
  /// out.
  static Rect _applyRatio(
    Rect next,
    Rect previous,
    CropHandle handle,
    Rect bounds,
    double aspectRatio,
  ) {
    // Side handles drive one axis; corners drive whichever moved more, so the
    // box follows the pointer instead of jumping.
    final drivesWidth = switch (handle) {
      CropHandle.left || CropHandle.right => true,
      CropHandle.top || CropHandle.bottom => false,
      _ => (next.width - previous.width).abs() >=
          (next.height - previous.height).abs(),
    };

    var width = next.width;
    var height = next.height;
    if (drivesWidth) {
      height = width / aspectRatio;
    } else {
      width = height * aspectRatio;
    }

    // Anchor: the edges the handle does NOT move stay put.
    final anchorLeft = !handle.movesLeft;
    final anchorTop = !handle.movesTop;
    // A pure side handle has no fixed axis on the other dimension, so it grows
    // symmetrically about the centre there.
    final centresVertically =
        handle == CropHandle.left || handle == CropHandle.right;
    final centresHorizontally =
        handle == CropHandle.top || handle == CropHandle.bottom;

    var left = anchorLeft ? next.left : next.right - width;
    var top = anchorTop ? next.top : next.bottom - height;
    if (centresVertically) top = previous.center.dy - height / 2;
    if (centresHorizontally) left = previous.center.dx - width / 2;

    var rect = Rect.fromLTWH(left, top, width, height);
    if (bounds.containsRect(rect)) return rect;

    // The ratio correction pushed it out: shrink to the largest ratio-correct
    // box that fits, keeping the anchor.
    final maxWidth = anchorLeft ? bounds.right - rect.left : rect.right - bounds.left;
    final maxHeight = anchorTop ? bounds.bottom - rect.top : rect.bottom - bounds.top;
    final limited = math.min(
      math.min(maxWidth, bounds.width),
      math.min(maxHeight, bounds.height) * aspectRatio,
    );
    width = math.max(limited, minSide);
    height = width / aspectRatio;
    left = anchorLeft ? rect.left : rect.right - width;
    top = anchorTop ? rect.top : rect.bottom - height;
    if (centresVertically) top = previous.center.dy - height / 2;
    if (centresHorizontally) left = previous.center.dx - width / 2;
    rect = Rect.fromLTWH(left, top, width, height);
    return move(rect, Offset.zero, bounds);
  }

  /// Pulls [box] back inside [bounds], shrinking it (on ratio, if given) only if
  /// it no longer fits.
  ///
  /// Called whenever the image moves under a fixed box — a zoom, a rotate, or a
  /// resize of the view — so the crop can never include anything outside the
  /// image.
  static Rect clamp(Rect box, Rect bounds, double? aspectRatio) {
    if (bounds.isEmpty) return bounds;
    var width = math.min(box.width, bounds.width);
    var height = math.min(box.height, bounds.height);
    if (aspectRatio != null) {
      if (width / height > aspectRatio) {
        width = height * aspectRatio;
      } else {
        height = width / aspectRatio;
      }
      if (width > bounds.width) {
        width = bounds.width;
        height = width / aspectRatio;
      }
      if (height > bounds.height) {
        height = bounds.height;
        width = height * aspectRatio;
      }
    }
    final resized = Rect.fromLTWH(box.left, box.top, width, height);
    return move(resized, Offset.zero, bounds);
  }
}

/// Rect helpers used by [CropGeometry].
extension on Rect {
  /// Whether [other] lies entirely within this rect, within a pixel of slack for
  /// floating-point drift.
  bool containsRect(Rect other) =>
      other.left >= left - 0.01 &&
      other.top >= top - 0.01 &&
      other.right <= right + 0.01 &&
      other.bottom <= bottom + 0.01;
}
