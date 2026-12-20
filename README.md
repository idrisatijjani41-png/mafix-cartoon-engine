# MAFIX Stickman

Android (Flutter) app that makes a complete stickman video from **one prompt**.

The prompt goes to the Cloudflare Worker (`/v1/stickman/plan`). The AI director
returns the whole video as JSON: cast, scenes, backgrounds, camera, lighting,
spoken lines (shown as subtitles) and, for every character, a timeline of
movement beats (`start_x`, then `{t, action, to_x, emotion}` steps).

The phone does the rest:

1. `StickmanAiSceneEngine` parses scenes and beats.
2. `StickmanFrameGenerator` draws 24 fps frames: each stickman walks or runs
   across the scene, gestures, nods and moves its mouth while speaking.
3. `StickmanVideoRenderer` (Kotlin, MediaCodec) encodes the frames, with
   optional voices, into an MP4.

Build: push to `main`; GitHub Actions produces the ARM64 APK.
