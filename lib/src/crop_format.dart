/// The encoding of a cropped image.
///
/// JPEG is the right default for photos: it is a fraction of the size of PNG and
/// photos have no transparency to preserve. Choose [CropFormat.png] when the
/// source has an alpha channel that must survive the crop, or when the output
/// must be lossless.
sealed class CropFormat {
  const CropFormat._();

  /// Encode as JPEG at [quality] (1-100, higher is better and larger).
  ///
  /// JPEG cannot store transparency, so any transparent pixels are composited
  /// onto [CropFormat.jpegBackground] before encoding — without that they would
  /// come out black.
  const factory CropFormat.jpeg({int quality}) = JpegCropFormat;

  /// Encode as PNG. Lossless, keeps transparency, and typically several times
  /// larger than JPEG for a photograph.
  const factory CropFormat.png() = PngCropFormat;
}

/// JPEG output. See [CropFormat.jpeg].
final class JpegCropFormat extends CropFormat {
  /// Creates a JPEG format with the given [quality] (1-100).
  const JpegCropFormat({this.quality = 85})
    : assert(quality >= 1 && quality <= 100, 'quality must be 1-100'),
      super._();

  /// JPEG quality, 1-100. Defaults to 85 — visually close to lossless for
  /// photographs at a fraction of the bytes.
  final int quality;
}

/// PNG output. See [CropFormat.png].
final class PngCropFormat extends CropFormat {
  /// Creates a PNG format.
  const PngCropFormat() : super._();
}
