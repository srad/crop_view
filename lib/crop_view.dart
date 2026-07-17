/// An image cropper for Flutter with a draggable crop box.
///
/// The crop box can be locked to an aspect ratio or left free, is always kept
/// inside the image, and crops to JPEG (with a quality factor) or PNG.
///
/// Pure Dart and Flutter: no platform channels and no JavaScript, so it behaves
/// identically on every platform including web — and, unlike a cropper built on
/// a browser library, it can be unit-tested.
library;

export 'src/crop_controller.dart' show CropController;
export 'src/crop_format.dart' show CropFormat, JpegCropFormat, PngCropFormat;
export 'src/crop_geometry.dart' show CropGeometry, CropHandle;
export 'src/crop_image.dart'
    show
        containRect,
        cropRectFor,
        decodeBoundedImage,
        encodeCrop,
        kJpegBackground,
        renderCrop,
        rotateImage;
export 'src/crop_view.dart' show CropView;
