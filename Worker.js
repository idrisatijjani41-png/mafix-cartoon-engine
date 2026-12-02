PART 1/4

```javascript
/**
 * MAFIX Cartoon Engine
 * Cloudflare Worker + SQLite-backed Durable Object. Free tier only.
 */

const VERSION = "1.0.0";
const HF_API = "https://huggingface.co/api";
const DEFAULT_VIDEO_SPACE = "amisima/LTX-2.3-Studio";
const DEFAULT_CLIP_SECONDS = 8;
const MAX_CLIP_SECONDS = 20;
const POLL_TIMEOUT_MS = 20000;
const MAX_CLIP_ATTEMPTS = 3;
const QUOTA_COOLDOWN_MINUTES = 60;
const PROVIDER_BACKOFF_MS = 60000;
const JOB_STALL_TIMEOUT_MINUTES = 20;

const nowISO = () => new Date().toISOString();
const uid = (p) => p + "_" + crypto.randomUUID().replace(/-/g, "").slice(0, 20);
const clamp = (n, a, b) => Math.min(b, Math.max(a, n));

function json(data, status = 200, headers = {}) {
  const h = { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" };
  for (const k of Object.keys(headers)) h[k] = headers[k];
  return new Response(JSON.stringify(data, null, 2), { status, headers: h });
}

function fail(status, code, message, extra = {}) {
  const err = { code: code, message: message };
  for (const k of Object.keys(extra)) err[k] = extra[k];
  return json({ ok: false, error: err }, status);
}

function safeJSON(s) { try { return JSON.parse(s); } catch (e) { return null; } }

function constantTimeEqual(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

const norm = (s) => String(s || "").toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_|_$/g, "");

class GradioError extends Error {
  constructor(message, opts = {}) {
    super(message);
    this.name = "GradioError";
    this.status = opts.status || 0;
    this.quota = !!opts.quota;
    this.retryable = !!opts.retryable;
    this.notReady = !!opts.notReady;
  }
}

function spaceBaseUrl(space) {
  return "https://" + String(space).toLowerCase().replace(/[./]/g, "-") + ".hf.space";
}

function classifySpaceError(status, text) {
  const t = String(text || "").toLowerCase();
  const quota = status === 402 || t.indexOf("quota") !== -1 || t.indexOf("exceeded your gpu") !== -1 ||
    t.indexOf("zerogpu") !== -1 || t.indexOf("out of credits") !== -1 || t.indexOf("insufficient") !== -1 ||
    t.indexOf("too many requests") !== -1;
  const notReady = t.indexOf("is building") !== -1 || t.indexOf("is starting") !== -1 ||
    t.indexOf("runtime error") !== -1 || t.indexOf("sleeping") !== -1 || status === 503;
  return new GradioError("Space error (HTTP " + status + "): " + String(text || "").slice(0, 400), {
    status: status, quota: quota, retryable: status >= 500 || status === 429, notReady: notReady
  });
}

class GradioClient {
  constructor(space, token) {
    this.space = space;
    this.token = token || null;
    this.base = spaceBaseUrl(space);
    this._info = null;
  }
  headers(extra) {
    const h = {};
    if (extra) for (const k of Object.keys(extra)) h[k] = extra[k];
    if (this.token) h.authorization = "Bearer " + this.token;
    return h;
  }
  async info(force) {
    if (this._info && !force) return this._info;
    const res = await fetch(this.base + "/gradio_api/info", { headers: this.headers() });
    if (!res.ok) { const body = await res.text().catch(() => ""); throw classifySpaceError(res.status, body); }
    const data = await res.json();
    if (!data || typeof data !== "object") throw new GradioError("Space returned an unreadable schema");
    this._info = data;
    return data;
  }
  async submit(endpoint, data) {
    const res = await fetch(this.base + "/gradio_api/call" + endpoint, {
      method: "POST",
      headers: this.headers({ "content-type": "application/json" }),
      body: JSON.stringify({ data: data })
    });
    const text = await res.text().catch(() => "");
    if (!res.ok) throw classifySpaceError(res.status, text);
    const parsed = safeJSON(text);
    if (!parsed || !parsed.event_id) throw new GradioError("Space did not return an event id", { retryable: true });
    return parsed.event_id;
  }
  async poll(endpoint, eventId, timeoutMs) {
    const limit = timeoutMs || POLL_TIMEOUT_MS;
    const res = await fetch(this.base + "/gradio_api/call" + endpoint + "/" + eventId, {
      headers: this.headers({ accept: "text/event-stream" })
    });
    if (!res.ok) { const body = await res.text().catch(() => ""); throw classifySpaceError(res.status, body); }
    if (!res.body) throw new GradioError("Space returned an empty stream", { retryable: true });
    const reader = res.body.getReader();
    const decoder = new TextDecoder();
    const deadline = Date.now() + limit;
    let buffer = "";
    let progress = 0;
    try {
      for (;;) {
        const remaining = deadline - Date.now();
        if (remaining <= 0) return { done: false, timeout: true, progress: progress };
        const read = reader.read();
        let timer;
        const timeoutPromise = new Promise((resolve) => { timer = setTimeout(() => resolve({ __timeout: true }), remaining); });
        const chunk = await Promise.race([read, timeoutPromise]);
        clearTimeout(timer);
        if (chunk.__timeout) return { done: false, timeout: true, progress: progress };
        if (chunk.done) break;
        buffer += decoder.decode(chunk.value, { stream: true });
        let idx;
        while ((idx = buffer.indexOf("\n\n")) !== -1) {
          const block = buffer.slice(0, idx);
          buffer = buffer.slice(idx + 2);
          let event = "message";
          const dataLines = [];
          for (const line of block.split("\n")) {
            if (line.indexOf("event:") === 0) event = line.slice(6).trim();
            else if (line.indexOf("data:") === 0) dataLines.push(line.slice(5).trim());
          }
          const raw = dataLines.join("\n");
          if (event === "complete") return { done: true, data: safeJSON(raw), progress: 100 };
          if (event === "error") {
            throw new GradioError("Space job failed: " + raw.slice(0, 400), { quota: /quota|gpu|credit/i.test(raw), retryable: true });
          }
          if (event === "generating" || event === "progress") {
            const p = safeJSON(raw);
            if (Array.isArray(p) && typeof p[0] === "number") progress = p[0];
          }
        }
      }
    } finally {
      try { await reader.cancel(); } catch (e) {}
    }
    return { done: false, timeout: true, progress: progress };
  }
  async upload(bytes, filename, mime) {
    const form = new FormData();
    form.append("files", new Blob([bytes], { type: mime || "application/octet-stream" }), filename);
    const res = await fetch(this.base + "/gradio_api/upload?upload_id=" + uid("u"), {
      method: "POST", headers: this.headers(), body: form
    });
    const text = await res.text().catch(() => "");
    if (!res.ok) throw classifySpaceError(res.status, text);
    const paths = safeJSON(text);
    if (!Array.isArray(paths) || !paths.length) throw new GradioError("Space upload returned no path");
    return paths[0];
  }
}
```

PART 2/4

```javascript
const PARAM_ALIASES = {
  prompt: ["prompt", "text", "positive_prompt", "description", "caption", "input_text", "instruction"],
  negative_prompt: ["negative_prompt", "negative", "neg_prompt", "negative_text"],
  image: ["image", "init_image", "input_image", "first_frame", "start_image", "image_path", "source_image", "image_input"],
  video: ["video", "init_video", "input_video", "source_video", "video_path", "continuation_video"],
  duration: ["duration", "seconds", "video_length", "length", "clip_length", "duration_seconds"],
  num_frames: ["num_frames", "frames", "frame_count", "n_frames"],
  fps: ["fps", "frame_rate", "framerate"],
  width: ["width", "resolution_width"],
  height: ["height", "resolution_height"],
  seed: ["seed", "random_seed", "noise_seed"],
  audio: ["audio", "enable_audio", "with_audio", "sound", "generate_audio", "audio_enabled"],
  steps: ["steps", "num_inference_steps", "inference_steps"],
  guidance: ["guidance_scale", "cfg", "guidance", "cfg_scale"]
};

function paramKeyOf(param) { return norm((param && (param.parameter_name || param.label)) || ""); }

function matchDesiredKey(paramName) {
  const n = norm(paramName);
  const keys = Object.keys(PARAM_ALIASES);
  for (const key of keys) { if (PARAM_ALIASES[key].indexOf(n) !== -1) return key; }
  for (const key of keys) {
    const aliases = PARAM_ALIASES[key];
    for (const a of aliases) { if (n.indexOf(a) !== -1 || a.indexOf(n) !== -1) return key; }
  }
  return null;
}

function schemaHas(schema, desiredKey) {
  const params = (schema && schema.parameters) || [];
  return params.some((p) => matchDesiredKey(paramKeyOf(p)) === desiredKey);
}

function zeroFor(param) {
  const t = String((param && ((param.type && param.type.type) || (param.python_type && param.python_type.type))) || "").toLowerCase();
  if (t.indexOf("number") !== -1 || t.indexOf("int") !== -1 || t.indexOf("float") !== -1) return 0;
  if (t.indexOf("bool") !== -1) return false;
  return "";
}

function buildArgs(schema, desired) {
  const params = (schema && schema.parameters) || [];
  const args = [];
  const used = [];
  for (const param of params) {
    const key = matchDesiredKey(paramKeyOf(param));
    const has = key && Object.prototype.hasOwnProperty.call(desired, key) && desired[key] !== undefined && desired[key] !== null;
    if (has) { args.push(desired[key]); used.push(key); }
    else if (param.parameter_has_default) { args.push(param.parameter_default); }
    else { args.push(zeroFor(param)); }
  }
  return { args: args, used: used };
}

function scoreEndpoint(name, schema) {
  const l = String(name).toLowerCase();
  let score = 0;
  if (/generate|predict|run|infer|create|render|video/.test(l)) score += 10;
  if (/queue|status|cancel|check/.test(l)) score -= 20;
  const params = ((schema && schema.parameters) || []).map((p) => norm(paramKeyOf(p)));
  if (params.some((p) => p.indexOf("prompt") !== -1)) score += 5;
  if (params.some((p) => p.indexOf("image") !== -1)) score += 2;
  if (params.some((p) => p.indexOf("video") !== -1)) score += 2;
  return score;
}

function pickEndpoint(info, preferred) {
  const named = (info && info.named_endpoints) || {};
  const names = Object.keys(named);
  if (!names.length) return null;
  if (preferred && names.indexOf(preferred) !== -1) return preferred;
  const ranked = names.map((n) => ({ n: n, s: scoreEndpoint(n, named[n]) })).sort((a, b) => b.s - a.s);
  return ranked[0].s > 0 ? ranked[0].n : names[0];
}

const MEDIA_RE = /\.(mp4|webm|mov|mkv|gif|png|jpe?g|webp|wav|mp3|m4a|ogg|srt|vtt)(\?|$)/i;

function extractMedia(data) {
  const urls = new Set();
  const walk = (v, depth) => {
    const d = depth || 0;
    if (v == null || d > 6) return;
    if (typeof v === "string") {
      if (/^https?:\/\//i.test(v) || v.indexOf("/tmp/gradio/") === 0 || v.indexOf("/gradio_api/") === 0) urls.add(v);
      return;
    }
    if (Array.isArray(v)) { for (const x of v) walk(x, d + 1); return; }
    if (typeof v === "object") {
      for (const k of ["url", "path", "video", "name", "data", "file", "value"]) { if (k in v) walk(v[k], d + 1); }
    }
  };
  walk(data, 0);
  const all = [...urls];
  return { media: all.filter((u) => MEDIA_RE.test(u)), all: all };
}

async function spaceRuntime(space, token) {
  try {
    const res = await fetch(HF_API + "/spaces/" + space, { headers: token ? { authorization: "Bearer " + token } : {} });
    if (!res.ok) return { ok: false, status: res.status };
    const j = await res.json();
    const rt = j.runtime || {};
    const hw = rt.hardware || {};
    return {
      ok: true, id: j.id, sdk: j.sdk, private: !!j.private, stage: rt.stage || "UNKNOWN",
      hardware: hw.current || null, requested_hardware: hw.requested || null,
      hardware_stage: hw.stage || null, last_modified: j.lastModified || null
    };
  } catch (e) { return { ok: false, error: String((e && e.message) || e) }; }
}

const BEATS = [
  "establishing wide shot", "medium shot of the main character", "close-up reaction shot",
  "action beat with clear motion", "dialogue moment with expressive faces",
  "transition shot moving the story forward", "comedic beat", "resolution shot"
];

function templatePlan(opts) {
  const prompt = opts.prompt;
  const targetSeconds = opts.targetSeconds;
  const style = opts.style;
  const beats = clamp(Math.round(targetSeconds / DEFAULT_CLIP_SECONDS), 3, 16);
  const sentences = String(prompt).split(/(?<=[.!?])\s+/).map((s) => s.trim()).filter(Boolean);
  const perClip = clamp(Math.round(targetSeconds / beats), 4, MAX_CLIP_SECONDS);
  const scenes = [];
  for (let i = 0; i < beats; i++) {
    const source = sentences.length ? sentences[i % sentences.length] : prompt;
    const beat = BEATS[i % BEATS.length];
    scenes.push({
      index: i, seconds: perClip, narration: source,
      visual_prompt: style + " cartoon animation, " + beat + ", " + source +
        ", consistent character design, clean line art, vibrant flat colors, 2D animation, cinematic framing",
      negative_prompt: "blurry, low quality, watermark, text artifacts, distorted faces, extra limbs, photorealistic, jitter"
    });
  }
  return { scenes: scenes, source: "builtin_template", target_seconds: targetSeconds, planned_seconds: perClip * beats };
}

export class JobStore {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
    this.sql = ctx.storage.sql;
    ctx.blockConcurrencyWhile(async () => {
      this.sql.exec("CREATE TABLE IF NOT EXISTS jobs (id TEXT PRIMARY KEY, title TEXT, prompt TEXT, style TEXT, target_seconds INTEGER, status TEXT, stage TEXT, progress REAL DEFAULT 0, plan_json TEXT, error TEXT, pause_reason TEXT, clip_total INTEGER DEFAULT 0, clip_done INTEGER DEFAULT 0, source_image TEXT, created_at TEXT, updated_at TEXT, completed_at TEXT)");
      this.sql.exec("CREATE TABLE IF NOT EXISTS clips (id TEXT PRIMARY KEY, job_id TEXT, idx INTEGER, narration TEXT, visual_prompt TEXT, negative_prompt TEXT, seconds REAL, status TEXT, provider_id TEXT, space TEXT, endpoint TEXT, event_id TEXT, media_url TEXT, attempts INTEGER DEFAULT 0, error TEXT, created_at TEXT, updated_at TEXT)");
      this.sql.exec("CREATE TABLE IF NOT EXISTS providers (id TEXT PRIMARY KEY, kind TEXT, space TEXT, hf_account TEXT, endpoint TEXT, enabled INTEGER DEFAULT 1, local INTEGER DEFAULT 0, status TEXT DEFAULT 'unknown', last_error TEXT, last_checked TEXT, cooldown_until TEXT, priority INTEGER DEFAULT 100, notes TEXT)");
      this.sql.exec("CREATE TABLE IF NOT EXISTS quota (hf_account TEXT PRIMARY KEY, status TEXT, last_error TEXT, cooldown_until TEXT, updated_at TEXT)");
      this.sql.exec("CREATE TABLE IF NOT EXISTS rate_limits (key TEXT PRIMARY KEY, window_start INTEGER, count INTEGER)");
      this.sql.exec("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)");
      this.seedProviders();
    });
  }

  rows(sql, ...params) { return [...this.sql.exec(sql, ...params)]; }
  one(sql, ...params) { const r = this.rows(sql, ...params); return r.length ? r[0] : null; }
  run(sql, ...params) { this.sql.exec(sql, ...params); }

  seedProviders() {
    if (this.one("SELECT value FROM meta WHERE key='providers_seeded'")) return;
    const videoSpace = this.env.DEFAULT_VIDEO_SPACE || DEFAULT_VIDEO_SPACE;
    const insert = "INSERT OR IGNORE INTO providers (id, kind, space, hf_account, endpoint, enabled, local, status, priority, notes) VALUES (?,?,?,?,?,?,?,?,?,?)";
    this.run(insert, "video_ltx_studio", "video", videoSpace, videoSpace.split("/")[0], null, 1, 0, "unknown", 10, "Primary LTX-2.3 video Space. Endpoint resolved from the live schema.");
    this.run(insert, "local_subtitles", "subtitles", null, "local", null, 1, 1, "ok", 10, "SRT/VTT built in the Worker from scene narration and clip durations.");
    this.run(insert, "android_tts", "tts", null, "local", null, 1, 1, "ok", 10, "Offline Android TextToSpeech. The Worker returns narration text per clip; the app speaks it.");
    this.run(insert, "builtin_planner", "text", null, "local", null, 1, 1, "ok", 50, "Deterministic scene/story planner inside the Worker. Always available, no GPU.");
    this.run("INSERT OR REPLACE INTO meta (key, value) VALUES ('providers_seeded', ?)", nowISO());
  }

  authenticate(request) {
    const expected = this.env.MAFIX_OWNER_KEY;
    if (!expected) {
      return { ok: false, response: fail(503, "owner_key_missing", "MAFIX_OWNER_KEY is not configured on this Worker.") };
    }
    const auth = request.headers.get("authorization") || "";
    const bearer = auth.toLowerCase().indexOf("bearer ") === 0 ? auth.slice(7).trim() : "";
    const key = request.headers.get("x-mafix-key") || bearer;
    if (!constantTimeEqual(key, expected)) {
      return { ok: false, response: fail(401, "unauthorized", "Missing or invalid owner key. Send x-mafix-key or Authorization: Bearer <key>.") };
    }
    return { ok: true };
  }

  rateLimit(request, path, method) {
    const ip = request.headers.get("cf-connecting-ip") || "unknown";
    const minute = Math.floor(Date.now() / 60000);
    const key = "rl:" + ip + ":" + minute;
    const row = this.one("SELECT count FROM rate_limits WHERE key=?", key);
    const count = (row ? row.count : 0) + 1;
    if (row) this.run("UPDATE rate_limits SET count=? WHERE key=?", count, key);
    else this.run("INSERT INTO rate_limits (key, window_start, count) VALUES (?,?,?)", key, minute, 1);
    if (count > 120) return { ok: false, response: fail(429, "rate_limited", "Too many requests from this client.", { retry_after_seconds: 60 }) };
    if (path === "/v1/jobs" && method === "POST") {
      const hour = Math.floor(Date.now() / 3600000);
      const hkey = "job:" + hour;
      const hrow = this.one("SELECT count FROM rate_limits WHERE key=?", hkey);
      const hcount = (hrow ? hrow.count : 0) + 1;
      if (hrow) this.run("UPDATE rate_limits SET count=? WHERE key=?", hcount, hkey);
      else this.run("INSERT INTO rate_limits (key, window_start, count) VALUES (?,?,?)", hkey, hour, 1);
      if (hcount > 20) return { ok: false, response: fail(429, "job_rate_limited", "Job creation limit reached for this hour.", { retry_after_seconds: 3600 }) };
    }
    return { ok: true };
  }

  listProviders(kind) {
    if (kind) return this.rows("SELECT * FROM providers WHERE kind=? ORDER BY priority ASC", kind);
    return this.rows("SELECT * FROM providers ORDER BY kind ASC, priority ASC");
  }

  accountQuota(hfAccount) { return this.one("SELECT * FROM quota WHERE hf_account=?", hfAccount); }

  accountBlocked(hfAccount) {
    const q = this.accountQuota(hfAccount);
    if (!q) return false;
    if (q.status !== "exhausted") return false;
    if (!q.cooldown_until) return true;
    return new Date(q.cooldown_until).getTime() > Date.now();
  }

  markAccountExhausted(hfAccount, message) {
    const until = new Date(Date.now() + QUOTA_COOLDOWN_MINUTES * 60000).toISOString();
    this.run("INSERT INTO quota (hf_account, status, last_error, cooldown_until, updated_at) VALUES (?,?,?,?,?) ON CONFLICT(hf_account) DO UPDATE SET status=excluded.status, last_error=excluded.last_error, cooldown_until=excluded.cooldown_until, updated_at=excluded.updated_at",
      hfAccount, "exhausted", String(message || "").slice(0, 500), until, nowISO());
    this.run("UPDATE providers SET status='exhausted', cooldown_until=? WHERE hf_account=?", until, hfAccount);
  }

  markProviderOk(providerId) {
    this.run("UPDATE providers SET status='ok', last_error=NULL, last_checked=?, cooldown_until=NULL WHERE id=?", nowISO(), providerId);
  }

  markProviderError(providerId, message) {
    this.run("UPDATE providers SET status='error', last_error=?, last_checked=? WHERE id=?", String(message || "").slice(0, 500), nowISO(), providerId);
  }

  hasBackingOffProvider(kind) {
    const now = Date.now();
    return this.listProviders(kind).some((p) => {
      if (!p.enabled || p.local || p.status !== "error" || !p.last_checked) return false;
      const checked = new Date(p.last_checked).getTime();
      return Number.isFinite(checked) && now - checked < PROVIDER_BACKOFF_MS;
    });
  }

  failClip(clipId, message) {
    this.run("UPDATE clips SET status='failed', attempts=attempts+1, error=?, updated_at=? WHERE id=?",
      String(message || "unknown provider failure").slice(0, 500), nowISO(), clipId);
  }

  pickProvider(kind) {
    const candidates = this.listProviders(kind).filter((p) => p.enabled);
    for (const p of candidates) {
      if (p.local) return p;
      if (p.cooldown_until && new Date(p.cooldown_until).getTime() > Date.now()) continue;
      if (this.accountBlocked(p.hf_account)) continue;
      if (p.status === "error" && p.last_checked) {
        const checked = new Date(p.last_checked).getTime();
        if (Number.isFinite(checked) && Date.now() - checked < PROVIDER_BACKOFF_MS) continue;
      }
      return p;
    }
    return null;
  }
```

PART 3/4

```javascript
  createJob(body) {
    const prompt = String((body && body.prompt) || "").trim();
    if (prompt.length < 8) return fail(400, "invalid_prompt", "prompt must be at least 8 characters.");
    if (prompt.length > 4000) return fail(400, "invalid_prompt", "prompt must be 4000 characters or fewer.");
    const targetSeconds = clamp(Number(body && body.target_seconds) || 90, 15, 120);
    const style = String((body && body.style) || "cartoon").slice(0, 60);
    const sourceImage = body && body.source_image ? String(body.source_image) : null;
    if (sourceImage && !/^https?:\/\//i.test(sourceImage)) return fail(400, "invalid_source_image", "source_image must be an absolute http(s) URL.");
    const plan = templatePlan({ prompt: prompt, targetSeconds: targetSeconds, style: style });
    const id = uid("job");
    const ts = nowISO();
    this.run("INSERT INTO jobs (id, title, prompt, style, target_seconds, status, stage, progress, plan_json, error, pause_reason, clip_total, clip_done, source_image, created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
      id, String((body && body.title) || prompt.slice(0, 60)), prompt, style, targetSeconds,
      "queued", "planned", 0, JSON.stringify(plan), null, null, plan.scenes.length, 0, sourceImage, ts, ts);
    for (const scene of plan.scenes) {
      this.run("INSERT INTO clips (id, job_id, idx, narration, visual_prompt, negative_prompt, seconds, status, provider_id, space, endpoint, event_id, media_url, attempts, error, created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
        uid("clip"), id, scene.index, scene.narration, scene.visual_prompt, scene.negative_prompt,
        scene.seconds, "pending", null, null, null, null, null, 0, null, ts, ts);
    }
    this.ctx.storage.setAlarm(Date.now() + 500);
    return json({ ok: true, job: this.jobView(id) }, 201);
  }

  jobView(id) {
    const job = this.one("SELECT * FROM jobs WHERE id=?", id);
    if (!job) return null;
    const clips = this.rows("SELECT * FROM clips WHERE job_id=? ORDER BY idx ASC", id);
    let planned = 0;
    let completed = 0;
    for (const c of clips) {
      planned += c.seconds || 0;
      if (c.status === "done") completed += c.seconds || 0;
    }
    return {
      id: job.id, title: job.title, status: job.status, stage: job.stage,
      progress: Math.round((job.progress || 0) * 100) / 100,
      target_seconds: job.target_seconds, planned_seconds: planned, completed_seconds: completed,
      clip_total: job.clip_total, clip_done: job.clip_done, error: job.error, pause_reason: job.pause_reason,
      created_at: job.created_at, updated_at: job.updated_at, completed_at: job.completed_at,
      clips: clips.map((c) => ({
        index: c.idx, status: c.status, seconds: c.seconds, narration: c.narration,
        media_url: c.media_url, provider: c.provider_id, space: c.space, endpoint: c.endpoint,
        attempts: c.attempts, error: c.error
      }))
    };
  }

  async advanceJob(jobId) {
    const job = this.one("SELECT * FROM jobs WHERE id=?", jobId);
    if (!job) return;
    if (job.status !== "queued" && job.status !== "running") return;
    const lastProgress = new Date(job.updated_at || job.created_at || nowISO()).getTime();
    if (Number.isFinite(lastProgress) && Date.now() - lastProgress > JOB_STALL_TIMEOUT_MINUTES * 60000) {
      console.error(JSON.stringify({ event: "job_stalled", job_id: jobId, last_progress_at: job.updated_at, timeout_minutes: JOB_STALL_TIMEOUT_MINUTES }));
      this.run("UPDATE jobs SET status='failed', stage='failed', error=?, completed_at=?, updated_at=? WHERE id=?",
        "Timed out: no progress for " + JOB_STALL_TIMEOUT_MINUTES + " minutes.", nowISO(), nowISO(), jobId);
      return;
    }
    if (job.status === "queued") {
      this.run("UPDATE jobs SET status='running', stage='generating', updated_at=? WHERE id=?", nowISO(), jobId);
      console.log(JSON.stringify({ event: "job_started", job_id: jobId, clip_total: job.clip_total }));
    }
    const clips = this.rows("SELECT * FROM clips WHERE job_id=? ORDER BY idx ASC", jobId);
    for (const clip of clips.filter((c) => c.status === "submitted")) {
      const finished = await this.pollClip(job, clip);
      if (!finished) return;
    }
    const fresh = this.rows("SELECT * FROM clips WHERE job_id=? ORDER BY idx ASC", jobId);
    const next = fresh.find((c) => c.status === "pending");
    if (next) { await this.submitClip(job, next); return; }
    const retryable = fresh.find((c) => c.status === "failed" && (c.attempts || 0) < MAX_CLIP_ATTEMPTS);
    if (retryable) {
      console.log(JSON.stringify({ event: "clip_retry", job_id: jobId, clip_id: retryable.id, clip_index: retryable.idx, attempts: retryable.attempts || 0, max_attempts: MAX_CLIP_ATTEMPTS }));
      this.run("UPDATE clips SET status='pending', error=NULL, updated_at=? WHERE id=?", nowISO(), retryable.id);
      await this.submitClip(job, this.one("SELECT * FROM clips WHERE id=?", retryable.id));
      return;
    }
    this.finaliseJob(jobId);
  }

  async submitClip(job, clip) {
    const provider = this.pickProvider("video");
    if (!provider) {
      if (this.hasBackingOffProvider("video")) {
        console.log(JSON.stringify({ event: "provider_backoff_wait", job_id: job.id, clip_id: clip.id, clip_index: clip.idx }));
        return;
      }
      console.error(JSON.stringify({ event: "no_video_provider", job_id: job.id, clip_id: clip.id, clip_index: clip.idx }));
      this.pauseJob(job.id, "no_free_video_provider", "No verified free video provider is currently available. All free GPU quotas are exhausted or cooling down.");
      return;
    }
    const client = new GradioClient(provider.space, this.env.HF_TOKEN);
    let info;
    try { info = await client.info(); }
    catch (e) {
      if (e.quota) this.markAccountExhausted(provider.hf_account, e.message);
      else this.markProviderError(provider.id, e.message);
      console.error(JSON.stringify({ event: "provider_info_failed", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, provider_id: provider.id, space: provider.space, quota: !!e.quota, status: e.status || 0, error: String(e.message).slice(0, 400) }));
      this.failClip(clip.id, "provider_info_failed: " + e.message);
      return;
    }
    const endpoint = pickEndpoint(info, provider.endpoint);
    if (!endpoint) {
      this.markProviderError(provider.id, "Space exposes no callable endpoints");
      console.error(JSON.stringify({ event: "no_callable_endpoint", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, provider_id: provider.id, space: provider.space }));
      this.failClip(clip.id, "no_callable_endpoint: the Space exposed no callable endpoints");
      return;
    }
    const schema = info.named_endpoints[endpoint];
    const desired = {
      prompt: clip.visual_prompt,
      negative_prompt: clip.negative_prompt,
      duration: clip.seconds,
      seed: Math.floor(Math.random() * 2147483647)
    };
    const prev = this.one("SELECT * FROM clips WHERE job_id=? AND idx=? AND status='done'", job.id, clip.idx - 1);
    try {
      if (prev && prev.media_url && schemaHas(schema, "video")) {
        desired.video = prev.media_url;
      } else if (job.source_image && schemaHas(schema, "image")) {
        const res = await fetch(job.source_image);
        if (res.ok) {
          const bytes = await res.arrayBuffer();
          const mime = res.headers.get("content-type") || "image/png";
          const ext = mime.indexOf("jpeg") !== -1 ? "jpg" : mime.indexOf("webp") !== -1 ? "webp" : "png";
          desired.image = await client.upload(bytes, "source." + ext, mime);
        }
      } else if (prev && prev.media_url && schemaHas(schema, "image")) {
        desired.image = prev.media_url;
      }
    } catch (e) {
      console.error(JSON.stringify({ event: "input_prep_failed", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, error: String(e.message).slice(0, 400) }));
      this.failClip(clip.id, "input_prep_failed: " + e.message);
      return;
    }
    const built = buildArgs(schema, desired);
    try {
      const eventId = await client.submit(endpoint, built.args);
      this.run("UPDATE clips SET status='submitted', provider_id=?, space=?, endpoint=?, event_id=?, error=NULL, updated_at=? WHERE id=?",
        provider.id, provider.space, endpoint, eventId, nowISO(), clip.id);
      this.markProviderOk(provider.id);
      this.run("UPDATE jobs SET stage='generating', updated_at=? WHERE id=?", nowISO(), job.id);
      console.log(JSON.stringify({ event: "clip_submitted", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, provider_id: provider.id, space: provider.space, endpoint: endpoint, event_id: eventId, attempt: (clip.attempts || 0) + 1 }));
    } catch (e) {
      if (e.quota) this.markAccountExhausted(provider.hf_account, e.message);
      else this.markProviderError(provider.id, e.message);
      console.error(JSON.stringify({ event: "clip_submit_failed", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, provider_id: provider.id, space: provider.space, endpoint: endpoint, quota: !!e.quota, status: e.status || 0, error: String(e.message).slice(0, 400) }));
      this.failClip(clip.id, "submit_failed: " + e.message);
    }
  }

  async pollClip(job, clip) {
    const client = new GradioClient(clip.space, this.env.HF_TOKEN);
    try {
      const result = await client.poll(clip.endpoint, clip.event_id, POLL_TIMEOUT_MS);
      if (!result.done) {
        this.run("UPDATE clips SET updated_at=? WHERE id=?", nowISO(), clip.id);
        this.run("UPDATE jobs SET updated_at=? WHERE id=?", nowISO(), job.id);
        return false;
      }
      const found = extractMedia(result.data);
      const video = found.media.find((u) => /\.(mp4|webm|mov|mkv)/i.test(u)) || found.media[0] || null;
      if (!video) {
        console.error(JSON.stringify({ event: "clip_no_media", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, endpoint: clip.endpoint }));
        this.run("UPDATE clips SET status='failed', attempts=attempts+1, error=?, updated_at=? WHERE id=?", "Space completed without returning media", nowISO(), clip.id);
        return true;
      }
      const url = video.charAt(0) === "/" ? spaceBaseUrl(clip.space) + video : video;
      this.run("UPDATE clips SET status='done', media_url=?, error=NULL, updated_at=? WHERE id=?", url, nowISO(), clip.id);
      console.log(JSON.stringify({ event: "clip_done", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, media_url: url }));
      this.recount(job.id);
      return true;
    } catch (e) {
      if (e.quota) this.markAccountExhausted(clip.space.split("/")[0], e.message);
      console.error(JSON.stringify({ event: "clip_poll_failed", job_id: job.id, clip_id: clip.id, clip_index: clip.idx, endpoint: clip.endpoint, quota: !!e.quota, status: e.status || 0, error: String(e.message).slice(0, 400) }));
      this.run("UPDATE clips SET status='failed', attempts=attempts+1, error=?, updated_at=? WHERE id=?", String(e.message).slice(0, 500), nowISO(), clip.id);
      return true;
    }
  }
```

PART 4/4

```javascript
  recount(jobId) {
    const doneRow = this.one("SELECT COUNT(*) AS c FROM clips WHERE job_id=? AND status='done'", jobId);
    const totalRow = this.one("SELECT COUNT(*) AS c FROM clips WHERE job_id=?", jobId);
    const done = (doneRow && doneRow.c) || 0;
    const total = (totalRow && totalRow.c) || 0;
    const progress = total ? (done / total) * 100 : 0;
    this.run("UPDATE jobs SET clip_done=?, clip_total=?, progress=?, updated_at=? WHERE id=?", done, total, progress, nowISO(), jobId);
  }

  pauseJob(jobId, code, message) {
    this.run("UPDATE jobs SET status='paused', stage='paused', pause_reason=?, updated_at=? WHERE id=?", code + ": " + message, nowISO(), jobId);
  }

  finaliseJob(jobId) {
    const clips = this.rows("SELECT * FROM clips WHERE job_id=? ORDER BY idx ASC", jobId);
    const done = clips.filter((c) => c.status === "done");
    this.recount(jobId);
    if (!done.length) {
      const firstErr = clips.find((c) => c.error);
      const reason = firstErr
        ? "No clips were generated. Last provider error: " + String(firstErr.error).slice(0, 400)
        : "No clips were generated.";
      console.error(JSON.stringify({ event: "job_failed", job_id: jobId, clip_total: clips.length, reason: reason.slice(0, 400) }));
      this.run("UPDATE jobs SET status='failed', stage='failed', error=?, completed_at=?, updated_at=? WHERE id=?", reason, nowISO(), nowISO(), jobId);
      return;
    }
    const partial = done.length < clips.length;
    this.run("UPDATE jobs SET status=?, stage=?, progress=?, completed_at=?, updated_at=? WHERE id=?",
      partial ? "completed_partial" : "completed", partial ? "completed_partial" : "completed",
      (done.length / clips.length) * 100, nowISO(), nowISO(), jobId);
    console.log(JSON.stringify({ event: partial ? "job_completed_partial" : "job_completed", job_id: jobId, clip_done: done.length, clip_total: clips.length }));
  }

  manifest(jobId) {
    const job = this.one("SELECT * FROM jobs WHERE id=?", jobId);
    if (!job) return null;
    const clips = this.rows("SELECT * FROM clips WHERE job_id=? AND status='done' ORDER BY idx ASC", jobId);
    let cursor = 0;
    const timeline = clips.map((c) => {
      const start = cursor;
      cursor += c.seconds || 0;
      return { index: c.idx, url: c.media_url, seconds: c.seconds, start_seconds: start, end_seconds: cursor, narration: c.narration, audio: "native" };
    });
    return {
      job_id: job.id, title: job.title, status: job.status, total_seconds: cursor, target_seconds: job.target_seconds,
      clips: timeline,
      audio: { mode: "native", note: "LTX output audio is preserved; clips are not re-encoded." },
      join: {
        method: "android_local_concat",
        reason: "Cloudflare Workers cannot run ffmpeg and R2 is intentionally unused, so clips are joined on-device.",
        ffmpeg_concat_list: timeline.map((c) => "file '" + c.url + "'").join("\n"),
        android_hint: "Download each clip, then MediaMuxer/ffmpeg-kit concat in the order given by clips."
      },
      subtitles: { srt: "/v1/jobs/" + job.id + "/subtitles?format=srt", vtt: "/v1/jobs/" + job.id + "/subtitles?format=vtt" },
      tts: { provider: "android_offline", lines: timeline.map((c) => ({ index: c.index, start_seconds: c.start_seconds, text: c.narration })) }
    };
  }

  subtitles(jobId, format) {
    const m = this.manifest(jobId);
    if (!m) return null;
    const isVtt = format === "vtt";
    const fmt = (s) => {
      const ms = Math.round((s % 1) * 1000);
      const total = Math.floor(s);
      const hh = String(Math.floor(total / 3600)).padStart(2, "0");
      const mm = String(Math.floor((total % 3600) / 60)).padStart(2, "0");
      const ss = String(total % 60).padStart(2, "0");
      const tail = String(ms).padStart(3, "0");
      return isVtt ? hh + ":" + mm + ":" + ss + "." + tail : hh + ":" + mm + ":" + ss + "," + tail;
    };
    const lines = m.clips.map((c, i) => (i + 1) + "\n" + fmt(c.start_seconds) + " --> " + fmt(c.end_seconds) + "\n" + c.narration + "\n");
    return { text: isVtt ? "WEBVTT\n\n" + lines.join("\n") : lines.join("\n"), content_type: isVtt ? "text/vtt; charset=utf-8" : "application/x-subrip; charset=utf-8" };
  }

  health() {
    const row = this.one("SELECT COUNT(*) AS c FROM jobs");
    return json({
      ok: true, service: "mafix-cartoon-engine", version: VERSION, status: "healthy",
      storage: "durable_object_sqlite", r2: "not_used", time: nowISO(), jobs_total: (row && row.c) || 0,
      secrets: {
        HF_TOKEN: this.env.HF_TOKEN ? "present" : "missing",
        MAFIX_OWNER_KEY: this.env.MAFIX_OWNER_KEY ? "present" : "missing",
        FB_PAGE_ID: this.env.FB_PAGE_ID ? "present" : "missing",
        FB_PAGE_TOKEN: this.env.FB_PAGE_TOKEN ? "present" : "missing"
      }
    });
  }

  async status() {
    const providers = this.listProviders();
    const videoSpace = this.env.DEFAULT_VIDEO_SPACE || DEFAULT_VIDEO_SPACE;
    const runtime = await spaceRuntime(videoSpace, this.env.HF_TOKEN);
    return json({
      ok: true, version: VERSION, time: nowISO(), gpu_runtime: runtime,
      quota: this.rows("SELECT * FROM quota"),
      providers: providers.map((p) => ({
        id: p.id, kind: p.kind, space: p.space, hf_account: p.hf_account, local: !!p.local,
        enabled: !!p.enabled, status: p.status, cooldown_until: p.cooldown_until, last_error: p.last_error, notes: p.notes
      })),
      quota_policy: "All Spaces owned by the same Hugging Face account share one free GPU quota and are treated as a single pool.",
      active_jobs: this.rows("SELECT id, status, progress FROM jobs WHERE status IN ('queued','running','paused')")
    });
  }

  async spaceSchema(space) {
    const target = space || this.env.DEFAULT_VIDEO_SPACE || DEFAULT_VIDEO_SPACE;
    const client = new GradioClient(target, this.env.HF_TOKEN);
    try {
      const info = await client.info(true);
      const named = info.named_endpoints || {};
      const chosen = pickEndpoint(info, null);
      const params = (named[chosen] && named[chosen].parameters) || [];
      const returns = (named[chosen] && named[chosen].returns) || [];
      return json({
        ok: true, space: target, base_url: spaceBaseUrl(target),
        endpoints: Object.keys(named), selected_endpoint: chosen,
        parameters: params.map((p) => ({
          name: p.parameter_name || p.label, component: p.component,
          has_default: !!p.parameter_has_default, default: p.parameter_default,
          mapped_to: matchDesiredKey(paramKeyOf(p))
        })),
        returns: returns.map((r) => ({ component: r.component, label: r.label })),
        runtime: await spaceRuntime(target, this.env.HF_TOKEN)
      });
    } catch (e) {
      return fail(502, "space_unreachable", "Could not read the live schema for " + target + ".", {
        detail: String((e && e.message) || e),
        hint: "The Space may be sleeping, private, or renamed. Start it on huggingface.co, then retry."
      });
    }
  }

  async handle(request) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    const method = request.method;
    if (path === "/" || path === "/health") return this.health();
    const auth = this.authenticate(request);
    if (!auth.ok) return auth.response;
    const rl = this.rateLimit(request, path, method);
    if (!rl.ok) return rl.response;
    if (path === "/_alarm" && method === "POST") { await this.runAlarm(); return json({ ok: true }); }
    if (path === "/v1/status" && method === "GET") return this.status();
    if (path === "/v1/space/schema" && method === "GET") return this.spaceSchema(url.searchParams.get("space"));
    if (path === "/v1/providers" && method === "GET") return json({ ok: true, providers: this.listProviders(url.searchParams.get("kind")) });
    if (path === "/v1/providers" && method === "POST") {
      let body;
      try { body = await request.json(); } catch (e) { return fail(400, "invalid_json", "Request body must be JSON."); }
      const kind = String(body.kind || "");
      const kinds = ["text", "image", "video", "tts", "stt", "subtitles", "translate"];
      if (kinds.indexOf(kind) === -1) return fail(400, "invalid_kind", "kind must be one of " + kinds.join(", ") + ".");
      const space = body.space ? String(body.space) : null;
      if (!space && !body.local) return fail(400, "invalid_space", "space is required for remote providers (owner/name).");
      if (space && !/^[\w.-]+\/[\w.-]+$/.test(space)) return fail(400, "invalid_space", "space must look like owner/name.");
      const id = body.id ? String(body.id) : uid("prov");
      this.run("INSERT OR REPLACE INTO providers (id, kind, space, hf_account, endpoint, enabled, local, status, priority, notes) VALUES (?,?,?,?,?,?,?,?,?,?)",
        id, kind, space, space ? space.split("/")[0] : "local",
        body.endpoint ? String(body.endpoint) : null,
        body.enabled === false ? 0 : 1, body.local ? 1 : 0, "unknown",
        Number(body.priority) || 100, body.notes ? String(body.notes).slice(0, 300) : null);
      return json({ ok: true, provider: this.one("SELECT * FROM providers WHERE id=?", id) }, 201);
    }
    const providerMatch = path.match(/^\/v1\/providers\/([\w.-]+)$/);
    if (providerMatch && method === "DELETE") {
      this.run("DELETE FROM providers WHERE id=?", providerMatch[1]);
      return json({ ok: true, deleted: providerMatch[1] });
    }
    if (path === "/v1/providers/probe" && method === "POST") {
      const results = [];
      const remote = this.listProviders().filter((x) => !x.local && x.space);
      for (const p of remote) {
        const client = new GradioClient(p.space, this.env.HF_TOKEN);
        try {
          const info = await client.info(true);
          const ep = pickEndpoint(info, p.endpoint);
          this.markProviderOk(p.id);
          results.push({ id: p.id, space: p.space, ok: true, endpoints: Object.keys(info.named_endpoints || {}), selected_endpoint: ep });
        } catch (e) {
          if (e.quota) this.markAccountExhausted(p.hf_account, e.message);
          else this.markProviderError(p.id, e.message);
          results.push({ id: p.id, space: p.space, ok: false, error: String(e.message) });
        }
      }
      return json({ ok: true, probed: results });
    }
    if (path === "/v1/jobs" && method === "POST") {
      let body;
      try { body = await request.json(); } catch (e) { return fail(400, "invalid_json", "Request body must be JSON."); }
      return this.createJob(body);
    }
    if (path === "/v1/jobs" && method === "GET") {
      const status = url.searchParams.get("status");
      const limit = clamp(Number(url.searchParams.get("limit")) || 25, 1, 100);
      const rows = status
        ? this.rows("SELECT * FROM jobs WHERE status=? ORDER BY created_at DESC LIMIT ?", status, limit)
        : this.rows("SELECT * FROM jobs ORDER BY created_at DESC LIMIT ?", limit);
      return json({
        ok: true, count: rows.length,
        jobs: rows.map((j) => ({
          id: j.id, title: j.title, status: j.status, stage: j.stage, progress: j.progress,
          clip_done: j.clip_done, clip_total: j.clip_total, created_at: j.created_at, updated_at: j.updated_at
        }))
      });
    }
    const jobMatch = path.match(/^\/v1\/jobs\/([\w-]+)(?:\/([a-z]+))?$/);
    if (jobMatch) {
      const id = jobMatch[1];
      const action = jobMatch[2];
      const job = this.one("SELECT * FROM jobs WHERE id=?", id);
      if (!job) return fail(404, "job_not_found", "No job with id " + id + ".");
      if (!action && method === "GET") return json({ ok: true, job: this.jobView(id) });
      if (action === "cancel" && method === "POST") {
        this.run("UPDATE jobs SET status='cancelled', stage='cancelled', updated_at=? WHERE id=?", nowISO(), id);
        return json({ ok: true, job: this.jobView(id) });
      }
      if (action === "retry" && method === "POST") {
        this.run("UPDATE clips SET status='pending', attempts=0, error=NULL, event_id=NULL, updated_at=? WHERE job_id=? AND status IN ('failed','submitted')", nowISO(), id);
        this.run("UPDATE jobs SET status='queued', stage='planned', error=NULL, pause_reason=NULL, updated_at=? WHERE id=?", nowISO(), id);
        this.ctx.storage.setAlarm(Date.now() + 500);
        return json({ ok: true, job: this.jobView(id) });
      }
      if (action === "tick" && method === "POST") {
        await this.advanceJob(id);
        return json({ ok: true, job: this.jobView(id) });
      }
      if ((action === "media" || action === "manifest") && method === "GET") {
        return json({ ok: true, manifest: this.manifest(id) });
      }
      if (action === "subtitles" && method === "GET") {
        const format = url.searchParams.get("format") === "vtt" ? "vtt" : "srt";
        const sub = this.subtitles(id, format);
        if (!sub) return fail(404, "job_not_found", "Job not found.");
        return new Response(sub.text, { headers: { "content-type": sub.content_type, "cache-control": "no-store" } });
      }
    }
    if (path === "/v1/publish/facebook" && method === "POST") return this.publishFacebook(request);
    return fail(404, "not_found", "No route for " + method + " " + path + ".");
  }

  async publishFacebook(request) {
    const pageId = this.env.FB_PAGE_ID;
    const token = this.env.FB_PAGE_TOKEN;
    if (!pageId || !token) {
      return fail(501, "facebook_not_configured", "Facebook publishing is wired but not configured.", {
        required_secrets: ["FB_PAGE_ID", "FB_PAGE_TOKEN"],
        required_permissions: ["pages_show_list", "pages_read_engagement", "pages_manage_posts"],
        steps: [
          "Create a Meta app at developers.facebook.com (free).",
          "Add Facebook Login for Business and request pages_manage_posts.",
          "Exchange for a long-lived Page access token for the target Page.",
          "Store it with: wrangler secret put FB_PAGE_TOKEN (and FB_PAGE_ID)."
        ]
      });
    }
    let body;
    try { body = await request.json(); } catch (e) { return fail(400, "invalid_json", "Request body must be JSON."); }
    const message = String(body.message || "").slice(0, 5000);
    const videoUrl = body.video_url ? String(body.video_url) : null;
    if (!videoUrl) return fail(400, "missing_video_url", "video_url must be a publicly reachable URL to the finished video.");
    const form = new URLSearchParams({ access_token: token, file_url: videoUrl, description: message });
    const res = await fetch("https://graph-video.facebook.com/v21.0/" + pageId + "/videos", { method: "POST", body: form });
    const data = await res.json().catch(() => ({}));
    if (!res.ok || data.error) return fail(502, "facebook_publish_failed", "Facebook rejected the upload.", { detail: data.error || data });
    return json({ ok: true, facebook_video_id: data.id });
  }

  async runAlarm() {
    const active = this.rows("SELECT id FROM jobs WHERE status IN ('queued','running')");
    for (const j of active) {
      try { await this.advanceJob(j.id); }
      catch (e) {
        console.error(JSON.stringify({ event: "advance_job_threw", job_id: j.id, error: String((e && e.message) || e).slice(0, 400) }));
        this.run("UPDATE jobs SET error=?, updated_at=? WHERE id=?", String((e && e.message) || e).slice(0, 500), nowISO(), j.id);
      }
    }
    const stillRow = this.one("SELECT COUNT(*) AS c FROM jobs WHERE status IN ('queued','running')");
    if (((stillRow && stillRow.c) || 0) > 0) this.ctx.storage.setAlarm(Date.now() + 15000);
  }

  async fetch(request) {
    try { return await this.handle(request); }
    catch (e) { return fail(500, "internal_error", "Unhandled error in the cartoon engine.", { detail: String((e && e.message) || e) }); }
  }

  async alarm() { await this.runAlarm(); }
}

export default {
  async fetch(request, env) {
    const stub = env.JOBS.get(env.JOBS.idFromName("global"));
    return stub.fetch(request);
  },
  async scheduled(event, env, ctx) {
    const stub = env.JOBS.get(env.JOBS.idFromName("global"));
    ctx.waitUntil(stub.fetch("https://do.internal/_alarm", { method: "POST" }));
  }
};
```

---

**All four parts posted: PART 1/4, PART 2/4, PART 3/4, PART 4/4 — complete, in original order, no lines skipped.**

Source: deployed Version 6 (`911f802d-8dfd-48a6-9e5d-11cec1d4a824`), 48,217 bytes. The same file is also in the cloneable repo card from my previous message (expires 2026-12-04T08:16:21Z) — use that for the independent review if you want a byte-exact copy rather than a chat copy.

No secrets appear in the code — `HF_TOKEN` and `MAFIX_OWNER_KEY` are referenced only as environment bindings, and `health()` reports them as `"present"` / `"missing"`. Nothing was edited or deployed.
