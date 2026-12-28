# PORTA changes to office_viewer

This is `office_viewer` 0.0.11 (MIT, see `LICENSE`). It is copied here from pub.dev so PORTA can add a continuous reading mode. PORTA depends on it through a path dependency in the root `pubspec.yaml`. The upstream `test/`, `example/` and screenshot folders are not included. The root `analysis_options.yaml` excludes `third_party/**`.

Changed files, each marked `PORTA` in comments:

| File | Change | Why |
| --- | --- | --- |
| `lib/src/view_options.dart` | `OfficeViewOptions.continuous` (default `false`), with `copyWith`, equality and hash. | Let the viewer read pages and slides as one continuous list. |
| `lib/src/view.dart` | `OfficeDocumentView.continuous` override, and `_ContinuousPartsDocument`: a vertical `ListView` of parts at fit width, up to `tileZoom`, with horizontal scroll when zoomed in. Scrolling keeps the controller's current part in step, and `goToPart` scrolls to that part. Sheets stay on the snap view. | PORTA's shared "Continuous" paging option for Word and slides. Pinch stays on the page-by-page view, so a pinch never fights the vertical scroll. |
