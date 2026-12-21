MAFIX v3.1.1 — FOLLOW-UP FIXES ONLY

If you have already installed the 3.1.0 changed-files ZIP, replace ONLY these five files using the paths shown:

- PROJECT_STATUS.txt
- lib/stickman_engine/stickman_screen.dart
- worker/worker.js
- worker/worker.test.mjs
- worker/CLOUDFLARE_AI_INSTRUCTIONS.md

Fixes: remove the 8-background ceiling (supports the 40-scene limit), align Worker version metadata, and ensure Worker status/voice route describe external TTS and silent-only MP4 accurately.

Worker validation: node --check passed; worker.test.mjs passed all checks. Flutter analyze/build, Android export and Cloudflare deployment have not been run or verified.
