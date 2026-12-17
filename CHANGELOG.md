## 0.2.0

- `CropView.padding` (16 px by default) insets the image from the view's
  edges, so the box's border and handles are no longer cut off when the box
  reaches the image's edge. While zoomed, the box stays inside the visible,
  padded part of the image.
- A crop at full size copies the pixels unchanged: the crop rect is snapped
  to whole pixels, and the cubic filter, which softened edges even at 1:1, is
  no longer used. Smaller crops are filtered with mipmaps.
- `CropController.imageCropRect` gives the crop in image pixels, so a host can
  cut it from its own copy of the image.
- `CropController.boxBounds` gives the rect the box is kept inside.

## 0.1.0

- Initial release. MIT licensed.
- `CropView` widget with a draggable crop box over a pannable, zoomable,
  rotatable image; the box is always kept inside the image.
- `CropController` for rotate / zoom / reset and cropping, with no built-in UI
  so the host supplies its own toolbar.
- Optional locked aspect ratio, or a free-form crop.
- Crops to JPEG (with a quality factor) or PNG.
- Pure Dart and Flutter — no platform channels, works on every platform
  including web.
