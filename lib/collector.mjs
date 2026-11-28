import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import net from 'node:net';
import { fileURLToPath } from 'node:url';
import { DatabaseSync } from 'node:sqlite';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PLUGIN_ROOT = path.resolve(__dirname, '..');
const SETTINGS_PATH = path.join(PLUGIN_ROOT, 'hud_settings.json');
const LOCALES_PATH = path.join(__dirname, 'locales.json');
const AGY_DIR = path.join(os.homedir(), '.gemini', 'antigravity');
const BRAIN_DIR = path.join(AGY_DIR, 'brain');
const SUMMARIES_DB = path.join(AGY_DIR, 'conversation_summaries.db');
const STARTUP_LNK = path.join(
  process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming'),
  'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup', 'TokenHUD.lnk'
);

const fileCache = new Map(); // filePath -> { key, mtimeMs, convId, events, hints }
let cachedNetwork = { status: 'excellent', latencyMs: 0, color: '#46A758', checkedAt: 0 };
let lastOnlineSnapshot = null;

function probeTcp(host, port, timeoutMs = 1400) {
  return new Promise((resolve) => {
    const start = Date.now();
    const sock = net.createConnection({ host, port });
    let done = false;
    const finish = (ok) => {
      if (done) return;
      done = true;
      try { sock.destroy(); } catch {}
      resolve(ok ? (Date.now() - start) : null);
    };
    sock.setTimeout(timeoutMs);
    sock.once('connect', () => finish(true));
    sock.once('timeout', () => finish(false));
    sock.once('error', () => finish(false));
  });
}

export async function checkNetworkStatus(force = false) {
  const now = Date.now();
  if (!force && now - cachedNetwork.checkedAt < 4500) {
    return cachedNetwork;
  }
  const results = await Promise.all([
    probeTcp('223.5.5.5', 443, 1400),
    probeTcp('1.1.1.1', 443, 1400),
    probeTcp('8.8.8.8', 443, 1400),
  ]);
  const valid = results.filter(r => r !== null);
  if (valid.length === 0) {
    cachedNetwork = { status: 'offline', latencyMs: null, color: '#78788C', checkedAt: now };
  } else {
    const ms = Math.min(...valid);
    let status = 'excellent';
    let color = '#46A758';
    if (ms >= 350) { status = 'congested'; color = '#E54D66'; }
    else if (ms >= 120) { status = 'fair'; color = '#E59A24'; }
    cachedNetwork = { status, latencyMs: ms, color, checkedAt: now };
  }
  return cachedNetwork;
}

const TASK_CATEGORIES = [
  { id: 'code', label: '程序代码', color: '#4da6ff' },
  { id: 'design', label: '策划文档', color: '#f0b429' },
  { id: 'art', label: '美术图像', color: '#ff6b9d' },
  { id: 'model3d', label: '3D模型', color: '#9b6bff' },
  { id: 'video', label: '视频制作', color: '#ff7a45' },
  { id: 'audio', label: '音乐音效', color: '#36cfc9' },
  { id: 'other', label: '其他综合', color: '#8e8ea6' },
];

function classifyModel(model = '') {
  const m = String(model).toLowerCase();
  if (m.includes('gemini')) return 'gemini';
  if (m.includes('claude') || m.includes('gpt') || /\bo[134]\b/.test(m) || m.includes('openai') || m.includes('anthropic')) {
    return 'claude_gpt';
  }
  return 'other';
}

function classifyTask(title = '', preview = '', workspace = '', hints = '') {
  const text = `${title} ${preview} ${workspace} ${hints}`.toLowerCase();
  const scores = {
    code: 0,
    design: 0,
    art: 0,
    model3d: 0,
    video: 0,
    audio: 0,
  };

  const addMatches = (cat, regex, weight = 1) => {
    const m = text.match(regex);
    if (m) scores[cat] += m.length * weight;
  };

  // 音乐音效
  addMatches('audio', /音乐|音效|配乐|bgm|sfx|拟音|foley|comfyui-game-audio|ace-step|stable audio|声音|音频|\.wav|\.mp3|\.ogg|声音设计/g, 4);
  // 视频制作
  addMatches('video', /视频|剪辑|分镜|宣传片|预告片|pv|动画片|ffmpeg|mp4|mov|运镜|转场|片头|video|movie|cinema|remotion/g, 4);
  // 3D模型
  addMatches('model3d', /3d|模型|glb|gltf|fbx|obj|blender|maya|vegetation-studio|植被|树木|岩石|地形|网格|mesh|骨骼|rig|lod|场景搭建|建模|three\.?js|unity|unreal/g, 3.5);
  // 美术图像
  addMatches('art', /美术|原画|立绘|贴图|纹理|材质|图标|logo|海报|概念图|插画|像素画|sprite|texture|image-generator|generate_image|ui设计|界面设计|配色|抠图|头像|形象/g, 3);
  // 策划文档
  addMatches('design', /策划|数值|系统设计|关卡|剧情|世界观|文案|玩法|战斗设计|技能设计|平衡性|gdd|需求文档|prd|方案设计|任务系统|经济系统|设计文档/g, 3.5);
  // 程序代码
  addMatches('code', /代码|程序|开发|脚本|插件|hud|bug|报错|修复|重构|编译|构建|测试|api|前端|后端|函数|类|shader|c#|csharp|typescript|javascript|python|powershell|\.ts|\.js|\.mjs|\.py|\.ps1|\.cs|\.cpp|\.json|edit_file|write_file|run_command/g, 1.6);

  let bestCat = 'other';
  let bestScore = 0;
  for (const [cat, score] of Object.entries(scores)) {
    if (score > bestScore) {
      bestScore = score;
      bestCat = cat;
    }
  }
  const meta = TASK_CATEGORIES.find(c => c.id === bestCat) || TASK_CATEGORIES[TASK_CATEGORIES.length - 1];
  return meta;
}

function emptyBucket() {
  return {
    input: 0,
    cacheRead: 0,
    output: 0,
    total: 0,
    calls: 0,
    cacheHitRate: 0,
  };
}

function addEvent(bucket, ev) {
  bucket.input += ev.input;
  bucket.cacheRead += ev.cacheRead;
  bucket.output += ev.output;
  bucket.total += ev.input + ev.output;
  bucket.calls += 1;
}

function finalizeBucket(bucket) {
  const denom = bucket.input + bucket.cacheRead;
  if (bucket.input > 0 && bucket.cacheRead > 0) {
    const base = bucket.input >= bucket.cacheRead ? bucket.input : denom;
    bucket.cacheHitRate = Math.min(100, Math.round((bucket.cacheRead / base) * 100));
  } else {
    bucket.cacheHitRate = 0;
  }
  return bucket;
}

export function detectSystemLocale() {
  const raw = (Intl.DateTimeFormat().resolvedOptions().locale || process.env.LANG || 'en').toLowerCase();
  if (raw.startsWith('zh')) {
    if (raw.includes('tw') || raw.includes('hk') || raw.includes('mo') || raw.includes('hant')) return 'zh-TW';
    return 'zh-CN';
  }
  if (raw.startsWith('ja')) return 'ja';
  if (raw.startsWith('ko')) return 'ko';
  return 'en';
}

export function resolveLocale(langSetting = 'auto') {
  const valid = new Set(['zh-CN', 'zh-TW', 'en', 'ja', 'ko']);
  if (langSetting && langSetting !== 'auto' && valid.has(langSetting)) return langSetting;
  return detectSystemLocale();
}

export function loadSettings() {
  const defaults = {
    language: 'auto',
    showMascot: true,
    mascotStyle: 'chibi',
    layoutMode: 'card',
    cardWidth: 268,
    uiScale: 1.0,
    budgets: {
      gemini5h: 15000000,
      gemini7d: 80000000,
      claude5h: 5000000,
      claude7d: 30000000,
      warnPercent: 80,
    },
    subscription: {
      tier: '',
      renewDate: '',
    },
    opacity: 0.94,
    compact: true,
    topmost: true,
  };
  try {
    if (fs.existsSync(SETTINGS_PATH)) {
      const raw = JSON.parse(fs.readFileSync(SETTINGS_PATH, 'utf8'));
      return {
        ...defaults,
        ...raw,
        budgets: { ...defaults.budgets, ...(raw.budgets || {}) },
        subscription: { ...defaults.subscription, ...(raw.subscription || {}) },
      };
    }
  } catch {}
  return defaults;
}

export function saveSettings(patch) {
  const current = loadSettings();
  const next = {
    ...current,
    ...patch,
    budgets: { ...current.budgets, ...(patch.budgets || {}) },
    subscription: { ...current.subscription, ...(patch.subscription || {}) },
  };
  fs.writeFileSync(SETTINGS_PATH, JSON.stringify(next, null, 2), 'utf8');
  return next;
}

function computeSubscriptionInfo(sub) {
  const tier = (sub && sub.tier ? String(sub.tier).trim() : '') || '未设置挡位';
  const renewDate = sub && sub.renewDate ? String(sub.renewDate).trim() : '';
  let daysRemaining = null;
  let status = 'unset';
  if (renewDate && /^\d{4}-\d{2}-\d{2}$/.test(renewDate)) {
    const now = new Date();
    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    const [y, m, d] = renewDate.split('-').map(Number);
    const target = new Date(y, m - 1, d);
    daysRemaining = Math.ceil((target.getTime() - today.getTime()) / (24 * 3600 * 1000));
    if (daysRemaining < 0) status = 'expired';
    else if (daysRemaining <= 3) status = 'soon';
    else status = 'ok';
  }
  return { tier, renewDate, daysRemaining, status };
}

function computeAlert(used, budget, warnPercent) {
  const b = Number(budget || 0);
  if (b <= 0) return { budget: 0, percent: null, level: 'none' };
  const pct = Math.round((used / b) * 100);
  const warn = Math.max(10, Math.min(99, Number(warnPercent || 80)));
  let level = 'ok';
  if (pct >= 100) level = 'danger';
  else if (pct >= warn) level = 'warn';
  return { budget: b, percent: pct, level };
}

function loadConversationMeta() {
  const metaMap = new Map();
  if (!fs.existsSync(SUMMARIES_DB)) return metaMap;
  let db;
  try {
    db = new DatabaseSync(SUMMARIES_DB, { readOnly: true });
    const rows = db.prepare('SELECT conversation_id, title, preview, workspace_uris FROM conversation_summaries').all();
    for (const row of rows) {
      if (row.conversation_id) {
        metaMap.set(row.conversation_id, {
          title: row.title || '',
          preview: row.preview || '',
          workspace: row.workspace_uris || '',
        });
      }
    }
  } catch {
    // ignore busy DB
  } finally {
    try { db?.close(); } catch {}
  }
  return metaMap;
}

function readTranscriptEvents(convId, filePath) {
  let stat;
  try {
    stat = fs.statSync(filePath);
  } catch {
    return null;
  }
  const key = `${stat.mtimeMs}:${stat.size}`;
  const cached = fileCache.get(filePath);
  if (cached && cached.key === key) {
    return cached;
  }

  const events = [];
  const hintParts = [];
  let userSnippets = 0;
  try {
    const content = fs.readFileSync(filePath, 'utf8');
    const lines = content.split('\n');
    for (const line of lines) {
      if (!line.trim()) continue;
      let obj;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      if (obj.source === 'user' && obj.content && userSnippets < 4) {
        hintParts.push(String(obj.content).slice(0, 180));
        userSnippets++;
      }
      if (Array.isArray(obj.tool_calls)) {
        for (const tc of obj.tool_calls.slice(0, 6)) {
          if (tc && tc.name) hintParts.push(String(tc.name));
        }
      }
      const input = Number(obj.input_tokens || 0);
      const cacheRead = Number(obj.cache_read_tokens || 0);
      const output = Number(obj.output_tokens || 0);
      if (input === 0 && output === 0 && cacheRead === 0) continue;
      const ts = obj.created_at ? Date.parse(obj.created_at) : stat.mtimeMs;
      events.push({
        ts: Number.isFinite(ts) ? ts : stat.mtimeMs,
        model: obj.model || 'unknown',
        group: classifyModel(obj.model),
        input,
        cacheRead,
        output,
      });
    }
  } catch {
    return cached || { key, mtimeMs: stat.mtimeMs, convId, events: [], hints: '' };
  }

  const entry = {
    key,
    mtimeMs: stat.mtimeMs,
    convId,
    events,
    hints: hintParts.join(' ').slice(0, 1200),
  };
  fileCache.set(filePath, entry);
  return entry;
}

export function collectStats(activeConversationId = '') {
  const now = Date.now();
  const nowDate = new Date(now);
  const currentHourIdx = nowDate.getHours();
  const cutoff1h = now - 3600 * 1000;
  const cutoff5h = now - 5 * 3600 * 1000;
  const cutoff24h = now - 24 * 3600 * 1000;
  const cutoff7d = now - 7 * 24 * 3600 * 1000;
  const cutoff10m = now - 10 * 60 * 1000;
  const midnight = new Date(nowDate.getFullYear(), nowDate.getMonth(), nowDate.getDate());
  const cutoffToday = midnight.getTime();

  const w1h = { gemini: emptyBucket(), claude_gpt: emptyBucket(), other: emptyBucket(), all: emptyBucket() };
  const w5h = { gemini: emptyBucket(), claude_gpt: emptyBucket(), other: emptyBucket(), all: emptyBucket() };
  const w24h = { gemini: emptyBucket(), claude_gpt: emptyBucket(), other: emptyBucket(), all: emptyBucket() };
  const w7d = { gemini: emptyBucket(), claude_gpt: emptyBucket(), other: emptyBucket(), all: emptyBucket() };
  const today = emptyBucket();

  // Today hourly breakdown (0..currentHourIdx)
  const hourlySlots = Array.from({ length: 24 }, (_, h) => ({
    hour: h,
    label: `${String(h).padStart(2, '0')}:00`,
    total: 0,
    calls: 0,
  }));

  let tokens10m = 0;
  let earliest7dTs = Infinity;
  let earliest5hTs = Infinity;
  const modelMap7d = new Map();
  const convMeta = loadConversationMeta();

  // Category accumulators for 24h & 7d
  const cat24h = new Map(TASK_CATEGORIES.map(c => [c.id, { ...c, total: 0, calls: 0, tasks: 0 }]));
  const cat7d = new Map(TASK_CATEGORIES.map(c => [c.id, { ...c, total: 0, calls: 0, tasks: 0 }]));
  const taskList24h = [];
  const taskList7d = [];

  let latestConv = null;
  let explicitConv = null;
  const seenFiles = new Set();

  if (fs.existsSync(BRAIN_DIR)) {
    let dirs = [];
    try { dirs = fs.readdirSync(BRAIN_DIR); } catch {}

    for (const convId of dirs) {
      const logPath = path.join(BRAIN_DIR, convId, '.system_generated', 'logs', 'transcript.jsonl');
      if (!fs.existsSync(logPath)) continue;
      seenFiles.add(logPath);
      const entry = readTranscriptEvents(convId, logPath);
      if (!entry || entry.events.length === 0) continue;

      const meta = convMeta.get(convId) || { title: '', preview: '', workspace: '' };
      const taskTitle = meta.title || (meta.preview ? meta.preview.slice(0, 24) : convId.slice(0, 8));
      const cat = classifyTask(meta.title, meta.preview, meta.workspace, entry.hints);

      let convLatestTs = 0;
      let conv24hTotal = 0;
      let conv24hCalls = 0;
      let conv7dTotal = 0;
      let conv7dCalls = 0;

      for (const ev of entry.events) {
        if (ev.ts > convLatestTs) convLatestTs = ev.ts;
        const evTotal = ev.input + ev.output;

        if (ev.ts >= cutoff7d) {
          if (ev.ts < earliest7dTs) earliest7dTs = ev.ts;
          addEvent(w7d[ev.group], ev);
          addEvent(w7d.all, ev);
          conv7dTotal += evTotal;
          conv7dCalls += 1;
          let mBucket = modelMap7d.get(ev.model);
          if (!mBucket) {
            mBucket = { model: ev.model, group: ev.group, ...emptyBucket() };
            modelMap7d.set(ev.model, mBucket);
          }
          addEvent(mBucket, ev);
        }
        if (ev.ts >= cutoff24h) {
          addEvent(w24h[ev.group], ev);
          addEvent(w24h.all, ev);
          conv24hTotal += evTotal;
          conv24hCalls += 1;
        }
        if (ev.ts >= cutoff5h) {
          if (ev.ts < earliest5hTs) earliest5hTs = ev.ts;
          addEvent(w5h[ev.group], ev);
          addEvent(w5h.all, ev);
        }
        if (ev.ts >= cutoff1h) {
          addEvent(w1h[ev.group], ev);
          addEvent(w1h.all, ev);
        }
        if (ev.ts >= cutoffToday) {
          addEvent(today, ev);
          const h = new Date(ev.ts).getHours();
          if (h >= 0 && h < 24) {
            hourlySlots[h].total += evTotal;
            hourlySlots[h].calls += 1;
          }
        }
        if (ev.ts >= cutoff10m) {
          tokens10m += evTotal;
        }
      }

      if (conv24hTotal > 0) {
        const c = cat24h.get(cat.id);
        c.total += conv24hTotal;
        c.calls += conv24hCalls;
        c.tasks += 1;
        taskList24h.push({
          conversationId: convId,
          title: taskTitle,
          categoryId: cat.id,
          categoryLabel: cat.label,
          categoryColor: cat.color,
          total: conv24hTotal,
          calls: conv24hCalls,
          lastEventAt: new Date(convLatestTs).toISOString(),
        });
      }
      if (conv7dTotal > 0) {
        const c = cat7d.get(cat.id);
        c.total += conv7dTotal;
        c.calls += conv7dCalls;
        c.tasks += 1;
        taskList7d.push({
          conversationId: convId,
          title: taskTitle,
          categoryId: cat.id,
          categoryLabel: cat.label,
          categoryColor: cat.color,
          total: conv7dTotal,
          calls: conv7dCalls,
          lastEventAt: new Date(convLatestTs).toISOString(),
        });
      }

      if (activeConversationId && convId === activeConversationId) {
        explicitConv = { entry, latestTs: convLatestTs, title: taskTitle, cat };
      }
      if (!latestConv || convLatestTs > latestConv.latestTs) {
        latestConv = { entry, latestTs: convLatestTs, title: taskTitle, cat };
      }
    }
  }

  for (const key of fileCache.keys()) {
    if (!seenFiles.has(key)) fileCache.delete(key);
  }

  const targetConv = explicitConv || latestConv;
  let currentSession = {
    conversationId: '',
    title: '暂无活跃会话',
    categoryId: 'other',
    categoryLabel: '其他综合',
    categoryColor: '#8e8ea6',
    model: '-',
    group: 'gemini',
    lastEventAt: null,
    ...emptyBucket(),
  };

  if (targetConv) {
    const bucket = emptyBucket();
    let lastModel = '-';
    for (const ev of targetConv.entry.events) {
      addEvent(bucket, ev);
      if (ev.model && ev.model !== 'unknown') lastModel = ev.model;
    }
    finalizeBucket(bucket);
    currentSession = {
      conversationId: targetConv.entry.convId,
      title: targetConv.title,
      categoryId: targetConv.cat.id,
      categoryLabel: targetConv.cat.label,
      categoryColor: targetConv.cat.color,
      model: lastModel,
      group: classifyModel(lastModel),
      lastEventAt: new Date(targetConv.latestTs).toISOString(),
      ...bucket,
    };
  }

  for (const k of ['gemini', 'claude_gpt', 'other', 'all']) {
    finalizeBucket(w1h[k]);
    finalizeBucket(w5h[k]);
    finalizeBucket(w24h[k]);
    finalizeBucket(w7d[k]);
  }
  finalizeBucket(today);

  const activeHours = Math.max(1, currentHourIdx + 1);
  const todayHourly = {
    currentHour: hourlySlots[currentHourIdx]?.total || 0,
    currentHourLabel: hourlySlots[currentHourIdx]?.label || '00:00',
    avgPerHour: Math.round(today.total / activeHours),
    slots: hourlySlots.slice(0, currentHourIdx + 1),
  };

  const finalizeCats = (map, totalSum) => {
    const denom = Math.max(1, totalSum);
    return [...map.values()]
      .map(c => ({ ...c, percent: totalSum > 0 ? Math.round((c.total / denom) * 100) : 0 }))
      .sort((a, b) => b.total - a.total);
  };

  const categories24h = finalizeCats(cat24h, w24h.all.total);
  const categories7d = finalizeCats(cat7d, w7d.all.total);
  taskList24h.sort((a, b) => b.total - a.total);
  taskList7d.sort((a, b) => b.total - a.total);

  const models7d = [...modelMap7d.values()]
    .map(finalizeBucket)
    .sort((a, b) => b.total - a.total);

  const settings = loadSettings();
  const b = settings.budgets || {};
  const alerts = {
    gemini5h: computeAlert(w5h.gemini.total, b.gemini5h, b.warnPercent),
    gemini7d: computeAlert(w7d.gemini.total, b.gemini7d, b.warnPercent),
    claude5h: computeAlert(w5h.claude_gpt.total, b.claude5h, b.warnPercent),
    claude7d: computeAlert(w7d.claude_gpt.total, b.claude7d, b.warnPercent),
  };

  const subscription = computeSubscriptionInfo(settings.subscription);
  // Compute automatic 7-day rolling window reset countdown from earliest 7d event
  const reset7dRemainMs = Number.isFinite(earliest7dTs) ? Math.max(0, (earliest7dTs + 7 * 24 * 3600 * 1000) - now) : 0;
  const reset7dDays = Math.floor(reset7dRemainMs / (24 * 3600 * 1000));
  const reset7dHours = Math.floor((reset7dRemainMs % (24 * 3600 * 1000)) / (3600 * 1000));
  subscription.autoReset7dDays = reset7dDays;
  subscription.autoReset7dHours = reset7dHours;
  subscription.hasManualTier = !!(settings.subscription && settings.subscription.tier && settings.subscription.tier !== '未设置挡位');
  const autoStart = fs.existsSync(STARTUP_LNK);
  const resolvedLocale = resolveLocale(settings.language);
  const isOffline = cachedNetwork.status === 'offline';

  // When offline, stop active counting and return frozen snapshot with offline network status
  if (isOffline && lastOnlineSnapshot) {
    return {
      ...lastOnlineSnapshot,
      updatedAt: new Date(now).toISOString(),
      locale: resolvedLocale,
      showMascot: settings.showMascot !== false,
      burnRatePerMin: 0,
      countingPaused: true,
      network: cachedNetwork,
      subscription,
      autoStart,
      settings,
    };
  }

  const snapshot = {
    updatedAt: new Date(now).toISOString(),
    locale: resolvedLocale,
    showMascot: settings.showMascot !== false,
    countingPaused: isOffline,
    network: cachedNetwork,
    currentSession,
    todayHourly,
    window1h: w1h,
    window5h: w5h,
    window24h: w24h,
    window7d: w7d,
    today,
    burnRatePerMin: isOffline ? 0 : Math.round(tokens10m / 10),
    categories24h,
    categories7d,
    topTasks24h: taskList24h.slice(0, 10),
    topTasks7d: taskList7d.slice(0, 10),
    models7d,
    alerts,
    subscription,
    autoStart,
    settings,
  };
  if (!isOffline) lastOnlineSnapshot = snapshot;
  return snapshot;
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const args = process.argv.slice(2);
  if (args[0] === '--watch' && args[1]) {
    const outPath = args[1];
    const interval = Math.max(1000, Number(args[2] || 2500));
    const tmpPath = `${outPath}.tmp`;
    let busy = false;
    const writeOnce = async () => {
      if (busy) return;
      busy = true;
      try {
        await checkNetworkStatus(false);
        const data = collectStats();
        fs.writeFileSync(tmpPath, JSON.stringify(data), 'utf8');
        fs.renameSync(tmpPath, outPath);
      } catch {}
      busy = false;
    };
    writeOnce();
    setInterval(writeOnce, interval);
  } else {
    checkNetworkStatus(true).then(() => {
      process.stdout.write(JSON.stringify(collectStats(), null, 2));
    });
  }
}
