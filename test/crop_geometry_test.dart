import 'package:crop_view/crop_view.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// The image's on-screen rect in every test: a 200x100 landscape picture.
const bounds = Rect.fromLTWH(0, 0, 200, 100);

void main() {
  group('initialBox', () {
    test('free crop starts as the whole image', () {
      expect(CropGeometry.initialBox(bounds, null), bounds);
    });

    test('a locked ratio starts centred and as large as fits', () {
      // A square in a 200x100 landscape image is limited by the height.
      expect(
        CropGeometry.initialBox(bounds, 1),
        const Rect.fromLTWH(50, 0, 100, 100),
      );
    });
  });

  group('move', () {
    test('slides the box without resizing it', () {
      final box = CropGeometry.move(
        const Rect.fromLTWH(10, 10, 50, 50),
        const Offset(20, 5),
        bounds,
      );
      expect(box, const Rect.fromLTWH(30, 15, 50, 50));
    });

    test('stops at the edge instead of squashing the box', () {
      final box = CropGeometry.move(
        const Rect.fromLTWH(150, 50, 50, 50),
        const Offset(999, 999),
        bounds,
      );
      // Pinned to the bottom-right corner, still 50x50.
      expect(box, const Rect.fromLTWH(150, 50, 50, 50));
    });
  });

  group('resize (free)', () {
    test('a corner follows the drag', () {
      final box = CropGeometry.resize(
        const Rect.fromLTWH(50, 20, 100, 60),
        CropHandle.bottomRight,
        const Offset(10, 10),
        bounds,
        null,
      );
      expect(box, const Rect.fromLTWH(50, 20, 110, 70));
    });

    test('an edge moves only its own axis', () {
      final box = CropGeometry.resize(
        const Rect.fromLTWH(50, 20, 100, 60),
        CropHandle.left,
        const Offset(-20, 40),
        bounds,
        null,
      );
      expect(box, const Rect.fromLTWH(30, 20, 120, 60));
    });

    test('cannot be dragged outside the image', () {
      final box = CropGeometry.resize(
        const Rect.fromLTWH(50, 20, 100, 60),
        CropHandle.topLeft,
        const Offset(-999, -999),
        bounds,
        null,
      );
      expect(box.left, 0);
      expect(box.top, 0);
      expect(bounds.contains(box.topLeft), isTrue);
    });

    test('cannot be collapsed below the minimum', () {
      final box = CropGeometry.resize(
        const Rect.fromLTWH(50, 20, 100, 60),
        CropHandle.right,
        const Offset(-999, 0),
        bounds,
        null,
      );
      expect(box.width, CropGeometry.minSide);
    });
  });

  group('resize (locked ratio)', () {
    test('keeps the ratio when a corner is dragged', () {
      final box = CropGeometry.resize(
        const Rect.fromLTWH(50, 0, 100, 100),
        CropHandle.bottomRight,
        const Offset(-40, 0),
        bounds,
        1,
      );
      expect(box.width, closeTo(box.height, 0.001));
      // The dragged corner leads; the anchored top-left stays put.
      expect(box.topLeft, const Offset(50, 0));
    });

    test('keeps the ratio when an edge is dragged', () {
      final box = CropGeometry.resize(
        const Rect.fromLTWH(50, 20, 60, 60),
        CropHandle.right,
        const Offset(-20, 0),
        bounds,
        1,
      );
      expect(box.width, closeTo(box.height, 0.001));
      expect(box.width, closeTo(40, 0.001));
      // A side handle grows about the centre on the free axis.
      expect(box.center.dy, closeTo(50, 0.001));
    });

    test('a ratio correction never pushes the box out of the image', () {
      // Dragging the top-right corner up hard: a square would need more height
      // than the image has, so it must be limited rather than overflow.
      final box = CropGeometry.resize(
        const Rect.fromLTWH(50, 40, 60, 60),
        CropHandle.topRight,
        const Offset(90, -999),
        bounds,
        1,
      );
      expect(box.width, closeTo(box.height, 0.001));
      expect(box.top, greaterThanOrEqualTo(-0.01));
      expect(box.bottom, lessThanOrEqualTo(bounds.bottom + 0.01));
      expect(box.right, lessThanOrEqualTo(bounds.right + 0.01));
    });
  });

  group('clamp', () {
    test('pulls a box back inside shrunken bounds', () {
      // The image zoomed out to half the size the box was drawn against.
      const smaller = Rect.fromLTWH(0, 0, 80, 80);
      final box = CropGeometry.clamp(
        const Rect.fromLTWH(50, 50, 100, 100),
        smaller,
        null,
      );
      expect(smaller.contains(box.topLeft), isTrue);
      expect(box.right, lessThanOrEqualTo(smaller.right + 0.01));
      expect(box.bottom, lessThanOrEqualTo(smaller.bottom + 0.01));
    });

    test('keeps the ratio while shrinking', () {
      final box = CropGeometry.clamp(
        const Rect.fromLTWH(0, 0, 200, 200),
        bounds,
        1,
      );
      expect(box.width, closeTo(box.height, 0.001));
      expect(box.height, closeTo(100, 0.001));
    });

    test('leaves a box that already fits alone', () {
      const box = Rect.fromLTWH(10, 10, 50, 50);
      expect(CropGeometry.clamp(box, bounds, null), box);
    });
  });
}
