# mafix-cartoon-engine

## Local lip-sync positioning

The Android renderer overlays a mouth shape on each speaking character. Worker
character or animation data can provide `mouth_position` (or `mouthPosition`)
with normalized `center_x`, `center_y`, `width`, and `height` values from 0 to
1; the center coordinates and dimensions are relative to that character image.
When the Worker does not provide these values, the renderer estimates a mouth
center from the image aspect ratio (portrait/full-body, square, or landscape)
and uses a conservative normalized mouth size. This fallback is configurable
per character by returning the metadata above.