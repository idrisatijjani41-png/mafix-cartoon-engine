// MAFIX Stickman Engine - Worker v3.0.0 (STICKMAN ONLY, FREE ONLY)
// -----------------------------------------------------------------------------
// One prompt -> a complete plan: cast (with clothes and held objects), scenes,
// backgrounds, camera, per-character movement beats and dialogue.
// The phone draws, speaks (Android local TTS) and encodes the MP4.
//
// Bindings kept exactly as they were: AI, JOBS (Durable Object), MAFIX_OWNER_KEY.
// Cartoon routes were removed earlier and still answer 410.
// No paid API, no cloud TTS.
// -----------------------------------------------------------------------------

const JSON_HEADERS = {
  "content-type": "application/json; charset=utf-8",
  "cache-control": "no-store"
};

const IMAGE_MODEL = "@cf/black-forest-labs/flux-1-schnell";
const LLM_MODEL = "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
const VERSION = "3.0.0";

/* ------------------------------------------------------------------ */
/* helpers                                                             */
/* ------------------------------------------------------------------ */

function json(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: JSON_HEADERS });
}

function fail(code, message, status) {
  return json({ ok: false, error: { code, message } }, status);
}

function cleanText(value, maxLength = 4000) {
  return String(value ?? "").trim().slice(0, maxLength);
}

function validOwnerKey(request, env) {
  const key = request.headers.get("x-mafix-key") ||
    (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  return Boolean(env.MAFIX_OWNER_KEY && key === env.MAFIX_OWNER_KEY);
}

function extractJson(text) {
  // Workers AI may return `response` as an already parsed object.
  if (text && typeof text === "object") return text;

  const source = typeof text === "string" ? text : "";
  const start = source.indexOf("{");
  const end = source.lastIndexOf("}");
  if (start < 0 || end <= start) return null;
  try {
    return JSON.parse(source.slice(start, end + 1));
  } catch {
    return null;
  }
}

/* ------------------------------------------------------------------ */
/* prompt reading: cast size and duration                              */
/* ------------------------------------------------------------------ */

const NUMBER_WORDS = {
  one: 1, two: 2, three: 3, four: 4, five: 5, six: 6,
  daya: 1, "ɗaya": 1, biyu: 2, uku: 3, "huɗu": 4, hudu: 4, biyar: 5, shida: 6
};

const COUNT_TOKEN = "(\\d|one|two|three|four|five|six|daya|ɗaya|biyu|uku|huɗu|hudu|biyar|shida)";
const COUNT_NOUN = "(?:stick[\\s-]?men|stick[\\s-]?man|characters?|people|persons?|speakers?|friends?|students?|teachers?|mutane|mutum)";

function promptCharacterCount(prompt) {
  const p = String(prompt || "").toLowerCase();

  // "three Stickmen", "3 characters", "three-person"
  const explicit = p.match(new RegExp("\\b" + COUNT_TOKEN + "[\\s-]+" + COUNT_NOUN + "\\b"));
  if (explicit) {
    const value = NUMBER_WORDS[explicit[1]] || Number(explicit[1]);
    if (value >= 1 && value <= 6) return value;
  }

  // "characters: 3" / "mutane uku"
  const reverse = p.match(new RegExp("\\b" + COUNT_NOUN + "\\s+" + COUNT_TOKEN + "\\b"));
  if (reverse) {
    const value = NUMBER_WORDS[reverse[1]] || Number(reverse[1]);
    if (value >= 1 && value <= 6) return value;
  }

  const cast = p.match(/\bcharacters?\s*:\s*([^\n.;]+)/);
  if (cast) {
    const names = cast[1].split(/,|\band\b|\bwith\b/).map(x => x.trim()).filter(Boolean);
    if (names.length >= 1 && names.length <= 6) return names.length;
  }

  return null;
}

function promptDurationSeconds(prompt) {
  const p = String(prompt || "").toLowerCase().replace(/ɗ/g, "d");
  const MIN = "minutes?|mins?|min|minti|mintuna|dakika|dakiku";
  const SEC = "seconds?|secs?|sec|s";
  const clamp = n => Math.max(5, Math.min(300, n));

  // "2 minutes", "2-minute", "minutes 2"
  const minutes = p.match(new RegExp("\\b(\\d{1,3})[\\s-]*(?:" + MIN + ")\\b|\\b(?:" + MIN + ")\\s*(\\d{1,3})\\b"));
  if (minutes) return clamp(Number(minutes[1] || minutes[2]) * 60);

  // "15 seconds", "15-second", "30s"
  const seconds = p.match(new RegExp("\\b(\\d{1,3})[\\s-]*(?:" + SEC + ")\\b"));
  if (seconds) return clamp(Number(seconds[1]));

  const words = "one|two|three|four|five|six|daya|biyu|uku|hudu|biyar|shida|goma";
  const wordMinutes = p.match(new RegExp("\\b(" + words + ")[\\s-]+(?:" + MIN + ")\\b"));
  if (wordMinutes) {
    const map = { ...NUMBER_WORDS, goma: 10 };
    return clamp((map[wordMinutes[1]] || 1) * 60);
  }

  const wordSeconds = p.match(/\b(one|two|three|four|five|six|daya|biyu|uku|hudu|biyar|shida)[\s-]+(?:seconds?|secs?|sec)\b/);
  if (wordSeconds) return clamp(NUMBER_WORDS[wordSeconds[1]] || 1);

  return null;
}

/* ------------------------------------------------------------------ */
/* movement beats                                                      */
/* ------------------------------------------------------------------ */

const STICKMAN_ACTIONS = ["idle", "walk", "run", "jump", "sit", "wave", "point", "clap", "shrug", "think", "dance", "fall", "sleep", "work", "talk", "fight", "turn", "spin", "crouch", "kick", "punch", "crawl", "climb", "push", "pull", "hug", "kneel", "salute", "laugh", "cry", "eat", "drink", "read", "phone"];

function stickmanActionName(value) {
  const v = String(value || "").toLowerCase();
  for (const a of STICKMAN_ACTIONS) if (v.includes(a)) return a;
  if (v.includes("stand") || v.includes("breathe")) return "idle";
  if (v.includes("speak") || v.includes("say")) return "talk";
  return "idle";
}

function clampX(value, fallback) {
  if (value === null || value === undefined || value === "") return fallback;
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(0.08, Math.min(0.92, n));
}

function xFromPosition(text, fallback) {
  const v = String(text || "").toLowerCase();
  if (v.includes("far left")) return 0.12;
  if (v.includes("far right")) return 0.88;
  if (v.includes("left")) return 0.25;
  if (v.includes("right")) return 0.75;
  if (v.includes("center") || v.includes("middle")) return 0.5;
  return fallback;
}

// Turns whatever the LLM produced into a valid, always-animated timeline.
function normalizeBeats(rawBeats, mainAction, startX, sceneSeconds, emotion, castSlot) {
  const maxT = Math.max(0.5, sceneSeconds - 0.8);
  let beats = (Array.isArray(rawBeats) ? rawBeats : [])
    .map((b) => ({
      t: Math.max(0, Math.min(maxT, Number(b?.t ?? b?.start ?? b?.time) || 0)),
      action: stickmanActionName(b?.action),
      to_x: b?.to_x === undefined || b?.to_x === null || b?.to_x === "" ? null : clampX(b.to_x, null),
      emotion: cleanText(b?.emotion || emotion, 80)
    }))
    .sort((a, b) => a.t - b.t);

  const spaced = [];
  for (const b of beats) {
    if (!spaced.length || b.t - spaced[spaced.length - 1].t >= 1) spaced.push(b);
  }
  beats = spaced;

  if (!beats.length) {
    const main = stickmanActionName(mainAction);
    const other = castSlot % 2 === 0 ? 0.62 : 0.38;
    if (main === "walk" || main === "run") {
      beats = [
        { t: 0, action: main, to_x: other, emotion },
        { t: Math.max(1, sceneSeconds * 0.6), action: "idle", to_x: null, emotion }
      ];
    } else {
      beats = [
        { t: 0, action: main, to_x: null, emotion },
        { t: Math.max(1, sceneSeconds * 0.5), action: main === "idle" ? "shrug" : "idle", to_x: null, emotion }
      ];
    }
  }
  beats[0].t = 0;

  // One beat means a character that moves once and then freezes. Always end
  // the scene with a second, different action so the figure keeps living.
  if (beats.length < 2) {
    beats.push({
      t: Math.max(1, Math.min(maxT, sceneSeconds * 0.5)),
      action: beats[0].action === "idle" ? "shrug" : "idle",
      to_x: null,
      emotion
    });
  }

  let x = startX;
  for (const b of beats) {
    if ((b.action === "walk" || b.action === "run") && (b.to_x === null || Math.abs(b.to_x - x) < 0.05)) {
      b.to_x = x < 0.5 ? Math.min(0.88, x + 0.3) : Math.max(0.12, x - 0.3);
    }
    if (b.to_x !== null) x = b.to_x;
  }
  return beats;
}

/* ------------------------------------------------------------------ */
/* the AI story director                                               */
/* ------------------------------------------------------------------ */

async function generateStickmanPlan(env, input) {
  const prompt = cleanText(input.prompt, 4000);
  const requestedDuration = promptDurationSeconds(prompt);
  const inferredCount = promptCharacterCount(prompt);
  const style = "expressive 2D stickman characters with cinematic 3D environment";
  const sceneCountHint = requestedDuration ? Math.max(1, Math.min(8, Math.ceil(requestedDuration / 12))) : 4;

  const system = [
    "You are a professional animation director for a STICKMAN-ONLY video maker. The user gives one prompt; you plan the whole video: story, cast, backgrounds, timing, every movement, and every spoken line (spoken lines are also shown as subtitles).",
    "Return valid JSON only, no markdown.",
    "Cast: infer the exact cast from the prompt, 1 to 6 stickmen; never add background people. Keep each character's look consistent in every scene.",
    "For each character also return outfit and props. outfit = clothing only if the prompt asks for it, for example 'blue shirt', otherwise an empty string. props = objects held in the hands only if the prompt asks for them, for example 'smartphone' or 'flag of Iran', otherwise an empty string. The prompt decides everything; add nothing it does not ask for.",
    "Duration: if the prompt states one, follow it exactly. Otherwise choose 15 to 180 seconds that fits the story and dialogue.",
    "Scenes: scene durations must add up exactly to duration_seconds. Each scene has its own background_prompt that describes only the environment (no people, no text, no watermark), plus camera and lighting. If the prompt gives no background, use a plain white background.",
    "MOVEMENT IS THE MOST IMPORTANT PART. Stickmen must act like people, not stand still. For every character in every scene give start_x (0.1 = far left, 0.5 = center, 0.9 = far right) and a beats list. Each beat is {t, action, to_x, emotion}: t = seconds from the start of the scene (first beat t=0, ascending, at least 1.5 seconds apart), action = one of idle, walk, run, jump, sit, wave, point, clap, shrug, think, dance, fall, sleep, work, talk, fight, turn, spin, crouch, kick, punch, crawl, climb, push, pull, hug, kneel, salute, laugh, cry, eat, drink, read, phone; to_x = where the character is by the end of that beat (required for walk and run, a different place than before so the character really travels across the screen; omit for other actions); emotion = happy, sad, angry, surprised, scared, excited, tired, or neutral.",
    "Use at least 3 beats per character in any scene of 6 seconds or more. Characters should enter, walk to each other, turn to face the speaker, gesture (point, wave, shrug, clap), react (jump, fall, think) and exit when the story needs it. Different characters must start at different start_x values and never stand on the same spot.",
    "Dialogue: natural, short lines in the language the prompt is written in. Each line has speaker_id, text, delivery. Lines are spoken one after another inside the scene, so keep the total spoken text of a scene short enough to fit its duration (about 2.5 words per second). Every speaker_id must be the id of a character in the cast.",
    "Every character's voice_style must start with the word male, female or child, followed by a short tone, for example: male, deep and slow.",
    "No graphic violence.",
    "JSON schema: {title:string,duration_seconds:number,characters:[{id:string,name:string,appearance:string,voice_style:string,outfit:string,props:string}],scenes:[{index:number,duration_seconds:number,location:string,background_prompt:string,camera:string,lighting:string,characters:[{character_id:string,start_x:number,emotion:string,beats:[{t:number,action:string,to_x:number,emotion:string}]}],dialogue:[{speaker_id:string,text:string,delivery:string}]}]}"
  ].join(" ");

  const user = "USER PROMPT: " + prompt +
    "\nCAST SIZE: " + (inferredCount ? inferredCount + " explicitly requested" : "infer only the people who participate in the described story; do not invent extras") +
    "\nDURATION: " + (requestedDuration ? requestedDuration + " seconds explicitly requested; preserve exactly" : "not specified; choose a sensible duration and return it as duration_seconds") +
    "\nCreate up to " + sceneCountHint + " connected scenes, with scene durations adding up exactly to duration_seconds. Give every character real movement beats, positions, emotions, and dialogue.";

  const result = await env.AI.run(LLM_MODEL, {
    messages: [{ role: "system", content: system }, { role: "user", content: user }],
    max_tokens: 6000,
    temperature: 0.5
  });
  const parsed = extractJson(typeof result === "string" ? result : result?.response);
  if (!parsed || !Array.isArray(parsed.characters) || !Array.isArray(parsed.scenes)) {
    throw new Error("Stickman director returned invalid JSON");
  }

  const modelDuration = Number(parsed.duration_seconds);
  const finalDuration = requestedDuration ??
    (Number.isFinite(modelDuration) && modelDuration >= 5 && modelDuration <= 300 ? Math.round(modelDuration) : null);
  if (!finalDuration) throw new Error("AI bai bayyana duration_seconds mai inganci ba; sake gwada prompt.");
  if (!parsed.characters.length) throw new Error("AI bai gano characters na labarin ba.");

  const finalCount = Math.max(1, Math.min(6, inferredCount || parsed.characters.length));
  const characters = parsed.characters.slice(0, finalCount).map((c, i) => ({
    id: cleanText(c?.id || ("stickman_" + (i + 1)), 50) || ("stickman_" + (i + 1)),
    name: cleanText(c?.name || ("Stickman " + (i + 1)), 80),
    appearance: cleanText(c?.appearance || "simple expressive stickman with consistent colored head and body", 500),
    voice_style: cleanText(c?.voice_style || "clear natural voice", 100),
    outfit: cleanText(c?.outfit || c?.clothing || "", 160),
    props: cleanText(c?.props || c?.objects || "", 160)
  }));
  while (characters.length < finalCount) {
    characters.push({
      id: "stickman_" + (characters.length + 1),
      name: "Stickman " + (characters.length + 1),
      appearance: "simple expressive stickman with consistent colored head and body",
      voice_style: "clear natural voice",
      outfit: "",
      props: ""
    });
  }
  const validIds = new Set(characters.map((c) => c.id));

  const rawScenes = parsed.scenes.slice(0, Math.min(8, finalDuration));
  const scenes = rawScenes.map((s, i) => ({
    index: i,
    duration_seconds: Math.max(1, Math.floor(Number(s?.duration_seconds) || Math.floor(finalDuration / Math.max(1, rawScenes.length)))),
    location: cleanText(s?.location || "story location", 120),
    background_prompt: cleanText(s?.background_prompt || (style + ", cinematic 3D environment at " + (s?.location || "story location") + ", detailed depth and perspective, no characters, no text"), 900),
    camera: cleanText(s?.camera || "slow cinematic dolly", 160),
    lighting: cleanText(s?.lighting || "soft cinematic lighting", 160),
    rawCharacters: Array.isArray(s?.characters) ? s.characters : [],
    dialogue: (Array.isArray(s?.dialogue) ? s.dialogue : [])
      .map((d) => ({
        speaker_id: validIds.has(d?.speaker_id) ? d.speaker_id : characters[0].id,
        text: cleanText(d?.text, 240),
        delivery: cleanText(d?.delivery || "natural conversational voice", 100)
      }))
      .filter((d) => d.text)
  }));
  if (!scenes.length) throw new Error("Stickman director returned no scenes");

  // Scene lengths always add up to the video length, minimum 1 second each.
  let remaining = finalDuration;
  const timed = scenes.map((s, i) => {
    const d = i === scenes.length - 1
      ? remaining
      : Math.max(1, Math.min(remaining - (scenes.length - i - 1), s.duration_seconds));
    remaining -= d;
    return { ...s, duration_seconds: d };
  });

  const normalized = timed.map((s) => {
    const spread = (slot) => (characters.length === 1 ? 0.5 : 0.18 + (0.64 * slot) / (characters.length - 1));
    const sceneCharacters = characters.map((character, slot) => {
      const raw = s.rawCharacters.find((c) => c?.character_id === character.id) || {};
      const emotion = cleanText(raw.emotion || "neutral", 80);
      const startX = clampX(raw.start_x, xFromPosition(raw.position, spread(slot)));
      const beats = normalizeBeats(raw.beats, raw.action, startX, s.duration_seconds, emotion, slot);
      return {
        character_id: character.id,
        action: beats[0].action,
        emotion,
        position: startX < 0.35 ? "left" : startX > 0.65 ? "right" : "center",
        start_x: startX,
        beats
      };
    });
    const { rawCharacters, ...scene } = s;
    return { ...scene, characters: sceneCharacters };
  });

  return {
    title: cleanText(parsed.title || prompt, 120),
    duration_seconds: finalDuration,
    character_count: characters.length,
    style,
    characters,
    scenes: normalized,
    render: {
      fps: 30,
      width: 1080,
      height: 1920,
      aspect_ratio: "9:16",
      background_mode: "generated_3d_style_images_with_camera_motion",
      character_mode: "procedural_2d_stickman_skeletal_animation",
      movement_mode: "timed_beats_with_travel",
      lip_sync_mode: "dialogue_timed_mouth_shapes",
      subtitles: "from_dialogue",
      video_encoding: "android_media_codec"
    }
  };
}

/* ------------------------------------------------------------------ */
/* router                                                              */
/* ------------------------------------------------------------------ */

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method === "GET" && path === "/health") {
      return json({ ok: true, service: "MAFIX Stickman Engine", version: VERSION });
    }

    if (!validOwnerKey(request, env)) {
      return fail("unauthorized", "Missing or invalid x-mafix-key", 401);
    }

    if (request.method === "GET" && path === "/v1/status") {
      return json({
        ok: true,
        service: "MAFIX Stickman Engine",
        version: VERSION,
        features: {
          stickman_prompt_plan: true,
          stickman_3d_style_backgrounds: Boolean(env.AI),
          character_outfit_and_props: true,
          render_fps: 30,
          server_side_mp4: false,
          mp4_reason: "Workers cannot run FFmpeg. Android renders with MediaCodec.",
          voice: "android_local_tts"
        },
        models: { llm: LLM_MODEL, image: IMAGE_MODEL, tts: null }
      });
    }

    if (request.method === "POST" && path === "/v1/stickman/plan") {
      if (!env.AI) return fail("ai_binding_missing", "Workers AI binding is unavailable", 503);
      let input;
      try { input = await request.json(); } catch { return fail("bad_request", "Send JSON request body", 400); }
      const prompt = cleanText(input?.prompt, 4000);
      if (prompt.length < 8) return fail("invalid_prompt", "A clear Stickman story prompt is required", 400);
      try {
        return json({
          ok: true,
          engine: "MAFIX Stickman Engine",
          version: "1.0.0",
          plan: await generateStickmanPlan(env, input)
        });
      } catch (error) {
        return fail("stickman_plan_failed", cleanText(error?.message || error, 300), 502);
      }
    }

    if (request.method === "POST" && path === "/v1/stickman/voice") {
      return fail("cloud_tts_disabled", "Cloud voice generation is disabled. Use free Android local TTS.", 410);
    }

    if (request.method === "POST" && path === "/v1/stickman/background") {
      if (!env.AI) return fail("ai_binding_missing", "Workers AI binding is unavailable", 503);
      let input;
      try { input = await request.json(); } catch { return fail("bad_request", "Send JSON request body", 400); }
      const prompt = cleanText(input?.prompt, 1200);
      if (prompt.length < 12) return fail("invalid_background_prompt", "A detailed 3D environment prompt is required", 400);
      try {
        const result = await env.AI.run(IMAGE_MODEL, {
          prompt: prompt + " Cinematic 3D environment, strong depth, perspective, detailed lighting, no people, no characters, no text, no watermark.",
          steps: 4
        });
        if (!result?.image) return fail("background_image_missing", "Image model returned no image", 502);
        return json({ ok: true, mime: "image/png", model: IMAGE_MODEL, image_base64: result.image });
      } catch (error) {
        return fail("background_generation_failed", cleanText(error?.message || error, 300), 502);
      }
    }

    if (path === "/v1/jobs" || path.startsWith("/v1/jobs/")) {
      return fail("cartoon_removed", "Cartoon mode was removed. This Worker is Stickman-only.", 410);
    }

    return fail("not_found", "Route not found", 404);
  }
};

/* ------------------------------------------------------------------ */
/* Durable Object                                                      */
/* ------------------------------------------------------------------ */

// The JOBS binding still points at this class, so the class must stay
// exported. Nothing routes to it any more (cartoon jobs were removed).
export class MafixJobs {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
  }

  async fetch() {
    return fail("cartoon_removed", "Cartoon mode was removed. This Worker is Stickman-only.", 410);
  }
}

// The Durable Object namespace bound as JOBS is registered under "JobStore".
export { MafixJobs as JobStore };
