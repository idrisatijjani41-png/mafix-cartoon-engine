# mafix-cartoon-engine

## Local lip-sync positioning

The Android renderer overlays a mouth shape on each speaking character. Worker
character or animation data can provide `mouth_position` (or `mouthPosition`)
with normalized `center_x`, `center_y`, `width`, and `height` values from 0 to
1; the center coordinates and dimensions are relative to that character image.
If metadata is absent, Android locally detects face eye landmarks and derives
mouth coordinates from that character's eye spacing and image dimensions. It
does not guess from image aspect ratio; rendering fails clearly if no face can
be located for a speaking character. This uses Android's on-device face
detector and requires no external or paid service.