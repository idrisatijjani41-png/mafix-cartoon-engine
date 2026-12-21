import worker, { MafixJobs, JobStore } from './worker.js';
let failures = 0;
const check = (name, ok) => { console.log((ok ? 'PASS ' : 'FAIL ') + name); if (!ok) failures++; };

// fake AI: echoes a plan with props and one bad speaker id
const env = {
  MAFIX_OWNER_KEY: 'secret',
  AI: {
    async run(model, input) {
      if (model.includes('flux')) return { image: 'AAAA' };
      const prompt = input.messages[1].content;
      const m = prompt.match(/(\d+) seconds explicitly/);
      const d = m ? Number(m[1]) : 20;
      return { response: {
        title: 'T', duration_seconds: d,
        characters: [
          { id: 'a', name: 'American', appearance: 'x', voice_style: 'male, calm', outfit: 'blue shirt', props: 'smartphone' },
          { id: 'b', name: 'Iranian', appearance: 'y', voice_style: 'male, warm', outfit: 'green shirt', props: 'smartphone' }
        ],
        scenes: [
          { index: 0, duration_seconds: 99, location: 'room', background_prompt: 'a room', camera: 'c', lighting: 'l',
            characters: [], dialogue: [{ speaker_id: 'zzz', text: 'Hello' }] },
          { index: 1, duration_seconds: 5, location: 'street', background_prompt: 'a street', camera: 'c', lighting: 'l',
            characters: [{ character_id: 'a', start_x: 0.2, beats: [{ t: 0, action: 'walk' }] }], dialogue: [] }
        ]
      }};
    }
  }
};
const call = (path, method = 'GET', body, key = 'secret') => worker.fetch(new Request('https://x' + path, {
  method, headers: { 'x-mafix-key': key, 'content-type': 'application/json' }, body: body ? JSON.stringify(body) : undefined }), env);

check('health open', (await (await call('/health', 'GET', null, '')).json()).ok === true);
check('401 without key', (await call('/v1/status', 'GET', null, 'bad')).status === 401);
check('jobs 410', (await call('/v1/jobs/abc')).status === 410);
check('voice 410', (await call('/v1/stickman/voice', 'POST', {})).status === 410);
const status = await (await call('/v1/status')).json();
check('status declares silent-only output', status.features.audio === 'silent_mp4_only' && status.features.tts === 'external_only' && !('voice' in status.features));

for (const [prompt, seconds] of [
  ['Create a 15-second video of one Stickman walking, stopping, turning around, and waving.', 15],
  ['Create a 30-second video with two Stickmen. The American character wears blue and holds a smartphone.', 30],
  ['Create a 45-second video with three Stickmen discussing a business idea around a table.', 45],
  ['Create a 2-minute video with six Stickmen in different scenes.', 120],
]) {
  const r = await (await call('/v1/stickman/plan', 'POST', { prompt })).json();
  const plan = r.plan;
  check('  plan version matches Worker', r.version === '3.1.1');
  const sum = plan?.scenes?.reduce((a, s) => a + s.duration_seconds, 0);
  check(`${seconds}s duration kept (${prompt.slice(0, 28)}...)`, plan?.duration_seconds === seconds && sum === seconds);
  check('  every scene has every character with beats', plan.scenes.every(s => s.characters.length === plan.characters.length && s.characters.every(c => c.beats.length >= (s.duration_seconds >= 6 ? 3 : 2))));
  check('  silent visual plan has no dialogue', plan.scenes.every(s => Array.isArray(s.dialogue) && s.dialogue.length === 0));
  check('  no voice metadata in cast', plan.characters.every(c => !('voice_style' in c)));
  check('  silent render contract', plan.render.audio === 'silent_mp4_only' && plan.render.subtitles === 'disabled');
  check('  fps 30, 1080x1920', plan.render.fps === 30 && plan.render.width === 1080 && plan.render.height === 1920);
}
const two = (await (await call('/v1/stickman/plan', 'POST', { prompt: 'Create a 30-second video with two Stickmen holding smartphones.' })).json()).plan;
check('outfit and props returned', two.characters[0].outfit === 'blue shirt' && two.characters[0].props === 'smartphone');
check('character count follows prompt', two.character_count === 2);
check('background route', (await (await call('/v1/stickman/background', 'POST', { prompt: 'a bright office with desks' })).json()).image_base64 === 'AAAA');
check('JobStore alias exported', JobStore === MafixJobs);
console.log(failures ? failures + ' FAILED' : 'ALL PASSED');
process.exit(failures ? 1 : 0);
