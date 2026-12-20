# Putting worker.js on Cloudflare (Worker: mafix-cartoon-engine)

`worker/worker.js` is the complete Stickman-only Worker (v3.0.0). It replaces the
whole code of the existing Worker, so no small edits are needed.

## What it keeps
- Binding `AI`, Durable Object binding `JOBS` (class `MafixJobs`, alias `JobStore`),
  secret `MAFIX_OWNER_KEY`, the `x-mafix-key` check.
- Routes `/health`, `/v1/status`, `/v1/stickman/plan`, `/v1/stickman/background`,
  `/v1/stickman/voice` (410, voice is Android local TTS) and `/v1/jobs*` (410).

## What it fixes or adds
- "15-second", "45-second", "2-minute" are now read (the old code ignored the hyphen).
- The plan returns `outfit` and `props` for every character, so phones, flags and
  coloured clothes can be drawn.
- Every character gets at least two movement beats in every scene.
- `render.fps` is 30.
- Cartoon audio-job code (about 1000 lines that nothing could reach) is removed.

## How to deploy (pick one)
1. Dashboard: Workers & Pages > mafix-cartoon-engine > Edit code, select everything,
   paste the content of `worker.js`, press Deploy. Do not touch Settings or Bindings.
2. Or give this exact message and the file to the Cloudflare AI assistant:
   "Replace the code of the Worker mafix-cartoon-engine with the attached worker.js.
   Do not change, add or remove any binding, variable or secret. Keep the Durable
   Object class export names MafixJobs and JobStore. Deploy and show me the result of
   GET /health."

## Check after deploying
1. `GET /health` shows version 3.0.0.
2. `POST /v1/stickman/plan` with header `x-mafix-key` and body
   `{"prompt":"Create a 15-second video of one Stickman walking and waving."}`
   returns `plan.duration_seconds` 15.

## Tested here
`worker.test.mjs` (run with `node worker.test.mjs`) ran 28 checks against a fake AI
binding and all passed: auth, 410 routes, durations 15/30/45/120 seconds, scene
lengths adding up exactly, speaker ids, outfit/props, 30 FPS. It did not call the real
Workers AI models, so a real prompt on the deployed Worker is still the final check.
