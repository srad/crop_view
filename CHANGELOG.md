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
