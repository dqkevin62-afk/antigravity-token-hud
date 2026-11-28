import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath } from 'node:url';
import { spawn, execFileSync } from 'node:child_process';
import { SidecarApp, Response } from 'sidecar_sdk';
import { collectStats, saveSettings, checkNetworkStatus } from '../../lib/collector.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PLUGIN_ROOT = path.resolve(__dirname, '..', '..');
const MASCOT_PATH = path.join(PLUGIN_ROOT, 'assets', 'mascot_chibi.png');
const LOCALES_PATH = path.join(PLUGIN_ROOT, 'lib', 'locales.json');
const LAUNCH_VBS = path.join(PLUGIN_ROOT, 'hud', 'launch_hud.vbs');
const PID_FILE = path.join(PLUGIN_ROOT, 'hud', 'hud.pid');
const STARTUP_LNK = path.join(
  process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming'),
  'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup', 'TokenHUD.lnk'
);

function isHudRunning() {
  try {
    if (!fs.existsSync(PID_FILE)) return false;
    const pid = Number(fs.readFileSync(PID_FILE, 'utf8').trim());
    if (!Number.isInteger(pid) || pid <= 0) return false;
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

function launchDesktopHud() {
  if (isHudRunning()) return { launched: false, alreadyRunning: true };
  const child = spawn('wscript.exe', [LAUNCH_VBS], {
    detached: true,
    stdio: 'ignore',
    windowsHide: true,
  });
  child.unref();
  return { launched: true, alreadyRunning: false };
}

function stopDesktopHud() {
  try {
    if (!fs.existsSync(PID_FILE)) return { stopped: false };
    const pid = Number(fs.readFileSync(PID_FILE, 'utf8').trim());
    if (Number.isInteger(pid) && pid > 0) process.kill(pid);
    fs.unlinkSync(PID_FILE);
    return { stopped: true };
  } catch {
    return { stopped: false };
  }
}

function setAutoStart(enabled) {
  if (enabled) {
    const ps = [
      `$ws = New-Object -ComObject WScript.Shell;`,
      `$sc = $ws.CreateShortcut('${STARTUP_LNK.replace(/'/g, "''")}');`,
      `$sc.TargetPath = 'wscript.exe';`,
      `$sc.Arguments = '"${LAUNCH_VBS.replace(/'/g, "''")}"';`,
      `$sc.WorkingDirectory = '${path.dirname(LAUNCH_VBS).replace(/'/g, "''")}';`,
      `$sc.Description = 'Antigravity Token HUD';`,
      `$sc.Save();`
    ].join(' ');
    execFileSync('powershell.exe', ['-NoProfile', '-WindowStyle', 'Hidden', '-Command', ps]);
  } else if (fs.existsSync(STARTUP_LNK)) {
    fs.unlinkSync(STARTUP_LNK);
  }
  return { autoStart: fs.existsSync(STARTUP_LNK) };
}

const app = new SidecarApp();

app.page('/assets/mascot.png', () => new Response(fs.readFileSync(MASCOT_PATH), { contentType: 'image/png' }));
app.api('/api/locales', () => JSON.parse(fs.readFileSync(LOCALES_PATH, 'utf8')), 'GET');
app.api('/api/stats', async (data) => {
  await checkNetworkStatus(!!(data && data.force === '1'));
  return { ...collectStats(app.config.conversationId || ''), hudRunning: isHudRunning() };
}, 'GET');
app.api('/api/hud/launch', () => launchDesktopHud(), 'POST');
app.api('/api/hud/stop', () => stopDesktopHud(), 'POST');
app.api('/api/autostart', (data) => setAutoStart(!!(data && data.enabled)), 'POST');
app.api('/api/settings', (data) => saveSettings(data || {}), 'POST');

app.page('/', () => `<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Token HUD</title>
<style>
  :root {
    --bg: #0c0c0f; --card: #141419; --card-border: #252530;
    --text: #f3f3f7; --muted: #8e8ea0; --purple: #9b6bff;
    --green: #46a758; --amber: #e59a24; --rose: #e54d66;
  }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { background: var(--bg); color: var(--text); font-family: "Segoe UI", "Microsoft YaHei", system-ui, sans-serif; padding: 14px; font-size: 13px; line-height: 1.45; }
  .header { display: flex; align-items: center; gap: 10px; margin-bottom: 12px; padding: 12px; background: linear-gradient(135deg, rgba(155,107,255,0.16), rgba(20,20,25,0.95)); border: 1px solid rgba(155,107,255,0.35); border-radius: 14px; }
  .mascot { width: 56px; height: auto; filter: drop-shadow(0 4px 10px rgba(155,107,255,0.45)); animation: floaty 3s ease-in-out infinite; }
  @keyframes floaty { 0%, 100% { transform: translateY(0px); } 50% { transform: translateY(-4px); } }
  .title-col { flex: 1; min-width: 0; }
  .title { font-size: 15px; font-weight: 700; display: flex; align-items: center; gap: 6px; }
  .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--green); box-shadow: 0 0 8px var(--green); }
  .sub-badge { display: inline-flex; align-items: center; gap: 5px; margin-top: 4px; padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 600; background: rgba(155,107,255,0.18); border: 1px solid rgba(155,107,255,0.4); color: #e2d4ff; }
  .sub-badge.soon { background: rgba(229,154,36,0.2); border-color: rgba(229,154,36,0.5); color: #ffd480; }
  .sub-badge.expired { background: rgba(229,77,102,0.2); border-color: rgba(229,77,102,0.5); color: #ff99aa; }
  .btn-group { display: flex; align-items: center; gap: 6px; }
  .btn { border: 1px solid rgba(155,107,255,0.5); background: rgba(155,107,255,0.2); color: #fff; padding: 6px 10px; border-radius: 8px; cursor: pointer; font-size: 12px; font-weight: 600; white-space: nowrap; }
  .btn:hover { background: rgba(155,107,255,0.38); }
  .btn.stop { border-color: rgba(229,77,102,0.5); background: rgba(229,77,102,0.18); }
  .btn.icon { padding: 6px 8px; font-size: 14px; }
  .section-title { font-size: 12.5px; font-weight: 600; color: #e6e6ee; margin: 12px 0 6px 2px; display: flex; justify-content: space-between; align-items: center; }
  .card { background: var(--card); border: 1px solid var(--card-border); border-radius: 12px; overflow: hidden; }
  .grid3 { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; margin-bottom: 10px; }
  .stat-box { background: var(--card); border: 1px solid var(--card-border); border-radius: 10px; padding: 9px 10px; }
  .stat-k { font-size: 11px; color: var(--muted); }
  .stat-v { font-size: 15px; font-weight: 700; margin-top: 2px; font-variant-numeric: tabular-nums; }
  .stat-s { font-size: 10px; color: #7e7e94; margin-top: 2px; }
  .row { display: flex; align-items: center; justify-content: space-between; padding: 10px 13px; border-bottom: 1px solid #1e1e27; }
  .row:last-child { border-bottom: none; }
  .row-left { min-width: 0; }
  .row-label { font-weight: 600; font-size: 12.5px; display: flex; align-items: center; gap: 6px; }
  .row-sub { font-size: 11px; color: var(--muted); margin-top: 2px; }
  .row-right { display: flex; align-items: center; gap: 10px; flex-shrink: 0; }
  .val { font-size: 13px; font-weight: 700; font-variant-numeric: tabular-nums; }
  .pill { font-size: 10px; padding: 1px 6px; border-radius: 6px; font-weight: 600; }
  .pill.ok { background: rgba(70,167,88,0.18); color: #8be09b; }
  .pill.warn { background: rgba(229,154,36,0.22); color: #ffd17a; }
  .pill.danger { background: rgba(229,77,102,0.25); color: #ff8ea1; }
  .ring { width: 25px; height: 25px; transform: rotate(-90deg); }
  .ring-bg { fill: none; stroke: #2b2b36; stroke-width: 3.2; }
  .ring-fg { fill: none; stroke-width: 3.2; stroke-linecap: round; }
  .hourly-wrap { padding: 10px 12px; display: flex; align-items: flex-end; gap: 4px; height: 86px; }
  .h-col { flex: 1; display: flex; flex-direction: column; align-items: center; gap: 3px; min-width: 0; }
  .h-bar { width: 100%; max-width: 16px; border-radius: 3px 3px 0 0; background: linear-gradient(180deg, #9b6bff, #5b3bb8); min-height: 2px; }
  .h-lbl { font-size: 9px; color: var(--muted); }
  .cat-row { display: flex; align-items: center; gap: 8px; padding: 8px 12px; border-bottom: 1px solid #1e1e27; font-size: 12px; }
  .cat-row:last-child { border-bottom: none; }
  .cat-dot { width: 8px; height: 8px; border-radius: 50%; flex-shrink: 0; }
  .cat-bar-bg { flex: 1; height: 6px; background: #222230; border-radius: 3px; overflow: hidden; }
  .cat-bar-fg { height: 100%; border-radius: 3px; }
  .task-row { display: flex; align-items: center; justify-content: space-between; gap: 8px; padding: 8px 12px; border-bottom: 1px solid #1e1e27; font-size: 12px; }
  .task-row:last-child { border-bottom: none; }
  .task-tag { font-size: 10px; padding: 1px 6px; border-radius: 5px; font-weight: 600; flex-shrink: 0; }
  .task-name { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: #dcdce8; }
  .form-card { padding: 12px; display: grid; gap: 8px; margin-bottom: 10px; }
  .form-row { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  label { display: flex; flex-direction: column; gap: 4px; font-size: 11px; color: var(--muted); }
  input, select { background: #0f0f15; border: 1px solid #2e2e3d; color: #f2f2f8; border-radius: 7px; padding: 6px 8px; font-size: 12px; outline: none; }
  input:focus, select:focus { border-color: var(--purple); }
  .toggle-row { display: flex; justify-content: space-between; align-items: center; padding-top: 4px; gap: 8px; flex-wrap: wrap; }
  .footer { margin-top: 10px; font-size: 11px; color: var(--muted); text-align: right; }
</style>
</head>
<body>
  <div class="header">
    <img class="mascot" id="mascot-img" src="/assets/mascot.png" alt="mascot" />
    <div class="title-col">
      <div class="title"><span class="dot" id="net-dot"></span><span id="app-title">Token 监控</span><span id="net-lbl" style="font-size:11px;font-weight:600;margin-left:4px;color:#8be09b"></span></div>
      <div class="sub-badge" id="sub-badge">...</div>
    </div>
    <div class="btn-group">
      <button class="btn icon" id="refresh-btn" title="Refresh">↻</button>
      <button class="btn icon" id="gear-btn" title="Settings">⚙</button>
      <button class="btn" id="hud-btn">...</button>
    </div>
  </div>

  <!-- Collapsible Settings Drawer -->
  <div class="card form-card" id="settings-drawer" style="display:none">
    <div class="form-row">
      <label><span id="lbl-lang">语言</span>
        <select id="inp-lang">
          <option value="auto" id="opt-auto">Auto</option>
          <option value="zh-CN">简体中文</option>
          <option value="zh-TW">繁體中文</option>
          <option value="en">English</option>
          <option value="ja">日本語</option>
          <option value="ko">한국어</option>
        </select>
      </label>
      <label style="justify-content:flex-end">
        <span style="display:flex;align-items:center;gap:6px;color:#d6d6e6;cursor:pointer;padding:6px 0">
          <input id="inp-mascot" type="checkbox" style="width:15px;height:15px" /> <span id="lbl-mascot">显示看板娘</span>
        </span>
      </label>
    </div>
    <div class="form-row">
      <label><span id="lbl-tier">订阅挡位</span><input id="inp-tier" type="text" placeholder="Google AI Pro / Ultra" /></label>
      <label><span id="lbl-renew">到期日期</span><input id="inp-renew" type="date" /></label>
    </div>
    <div class="form-row">
      <label><span id="lbl-g5">Gemini 5h (M)</span><input id="inp-g5" type="number" step="1" min="0" /></label>
      <label><span id="lbl-g7">Gemini 7d (M)</span><input id="inp-g7" type="number" step="1" min="0" /></label>
    </div>
    <div class="form-row">
      <label><span id="lbl-c5">Claude/GPT 5h (M)</span><input id="inp-c5" type="number" step="1" min="0" /></label>
      <label><span id="lbl-c7">Claude/GPT 7d (M)</span><input id="inp-c7" type="number" step="1" min="0" /></label>
    </div>
    <div class="toggle-row">
      <label style="flex-direction:row;align-items:center;gap:6px;color:#d6d6e6;cursor:pointer">
        <input id="inp-autostart" type="checkbox" style="width:15px;height:15px" /> <span id="lbl-autostart">开机自启动</span>
      </label>
      <button class="btn" id="save-btn">保存</button>
    </div>
  </div>

  <div class="grid3">
    <div class="stat-box"><div class="stat-k" id="lbl-1h">-</div><div class="stat-v" id="val-1h">-</div><div class="stat-s" id="sub-1h">-</div></div>
    <div class="stat-box"><div class="stat-k" id="lbl-5h">-</div><div class="stat-v" style="color:#8be09b" id="val-5h">-</div><div class="stat-s" id="sub-5h">-</div></div>
    <div class="stat-box"><div class="stat-k" id="lbl-24h">-</div><div class="stat-v" style="color:#c8b6ff" id="val-24h">-</div><div class="stat-s" id="sub-24h">-</div></div>
  </div>

  <div class="section-title"><span id="sec-hourly">-</span><span id="today-total-lbl" style="font-size:11px;color:var(--muted)">-</span></div>
  <div class="card"><div class="hourly-wrap" id="hourly-chart"></div></div>

  <div class="section-title"><span id="sec-cats">-</span></div>
  <div class="card" id="cat-list"></div>

  <div class="section-title"><span id="sec-tasks">-</span></div>
  <div class="card" id="task-list"></div>

  <div class="section-title"><span id="sec-models">-</span></div>
  <div class="card">
    <div class="row">
      <div class="row-left">
        <div class="row-label">Gemini 5h / 7d <span class="pill ok" id="pill-gem" style="display:none"></span></div>
        <div class="row-sub" id="gem-sub">-</div>
      </div>
      <div class="row-right">
        <span class="val" id="gem-val">-</span>
        <svg class="ring" viewBox="0 0 36 36"><circle class="ring-bg" cx="18" cy="18" r="14"/><circle id="ring-gem" class="ring-fg" cx="18" cy="18" r="14" stroke="#46a758" stroke-dasharray="88" stroke-dashoffset="44"/></svg>
      </div>
    </div>
    <div class="row">
      <div class="row-left">
        <div class="row-label">Claude & GPT 5h / 7d <span class="pill ok" id="pill-cld" style="display:none"></span></div>
        <div class="row-sub" id="cld-sub">-</div>
      </div>
      <div class="row-right">
        <span class="val" id="cld-val">-</span>
        <svg class="ring" viewBox="0 0 36 36"><circle class="ring-bg" cx="18" cy="18" r="14"/><circle id="ring-cld" class="ring-fg" cx="18" cy="18" r="14" stroke="#9b6bff" stroke-dasharray="88" stroke-dashoffset="44"/></svg>
      </div>
    </div>
  </div>

  <div class="footer" id="updated-at">-</div>

<script src="/preload.js"></script>
<script>
  const token = new URLSearchParams(location.search).get('token') || '';
  const headers = token ? { 'x-sidecar-token': token, 'Content-Type': 'application/json' } : { 'Content-Type': 'application/json' };
  const qs = token ? '?token=' + encodeURIComponent(token) : '';
  let hudRunning = false, formInitialized = false, locales = {}, curLoc = 'zh-CN';

  function t(k, vars = {}) {
    let s = (locales[curLoc] && locales[curLoc][k]) || (locales['zh-CN'] && locales['zh-CN'][k]) || k;
    for (const [vk, vv] of Object.entries(vars)) s = s.replace('{' + vk + '}', String(vv));
    return s;
  }
  function tCat(id, fb) { return (locales[curLoc]?.cats?.[id]) || fb; }
  function fmt(n) { n = Number(n || 0); return n >= 1e6 ? (n/1e6).toFixed(2)+'M' : n >= 1e3 ? (n/1e3).toFixed(1)+'K' : String(n); }

  function applyStaticI18n() {
    document.getElementById('app-title').textContent = t('appTitle');
    document.getElementById('gear-btn').title = t('tipSettings');
    document.getElementById('lbl-lang').textContent = t('lblLanguage');
    document.getElementById('opt-auto').textContent = t('langAuto');
    document.getElementById('lbl-mascot').textContent = t('chkShowMascot');
    document.getElementById('lbl-tier').textContent = t('lblTier');
    document.getElementById('lbl-renew').textContent = t('lblRenew');
    document.getElementById('lbl-g5').textContent = t('lblG5');
    document.getElementById('lbl-g7').textContent = t('lblG7');
    document.getElementById('lbl-c5').textContent = t('lblC5');
    document.getElementById('lbl-c7').textContent = t('lblC7');
    document.getElementById('lbl-autostart').textContent = t('chkAutoStart');
    document.getElementById('save-btn').textContent = t('btnSave');
    document.getElementById('lbl-5h').textContent = t('last5h');
    document.getElementById('lbl-24h').textContent = t('last24h');
    document.getElementById('sec-hourly').textContent = t('todayHourlyTitle');
    document.getElementById('sec-cats').textContent = t('taskCatTitle');
    document.getElementById('sec-tasks').textContent = t('topTasksPanelTitle');
    document.getElementById('sec-models').textContent = t('modelAlertTitle');
  }

  function applyAlertUI(ringId, pillId, a5, a7, defaultColor) {
    const ring = document.getElementById(ringId), pill = document.getElementById(pillId);
    let best = (a5 && a5.percent !== null) ? a5 : null;
    if (a7 && a7.percent !== null && (!best || a7.percent > best.percent)) best = a7;
    let ratio = 0.08, color = defaultColor;
    if (best) {
      ratio = best.percent / 100;
      pill.style.display = 'inline-block';
      pill.textContent = (best.level !== 'ok' ? '⚠ ' : '') + best.percent + '%';
      pill.className = 'pill ' + best.level;
      if (best.level === 'danger') color = '#e54d66';
      else if (best.level === 'warn') color = '#e59a24';
    } else pill.style.display = 'none';
    ring.setAttribute('stroke', color);
    ring.style.strokeDashoffset = String(88 * (1 - Math.max(0.04, Math.min(1, ratio))));
  }

  async function refresh(force = false) {
    try {
      if (!Object.keys(locales).length) {
        locales = await (await fetch('/api/locales' + qs)).json();
      }
      const forceParam = force ? (qs ? '&force=1' : '?force=1') : '';
      const d = await (await fetch('/api/stats' + qs + forceParam)).json();
      curLoc = d.locale || 'zh-CN';
      applyStaticI18n();

      if (d.network) {
        const dot = document.getElementById('net-dot');
        const lbl = document.getElementById('net-lbl');
        dot.style.background = d.network.color;
        dot.style.boxShadow = '0 0 8px ' + d.network.color;
        lbl.style.color = d.network.color;
        if (d.network.status === 'offline') lbl.textContent = t('netOffline');
        else if (d.network.status === 'congested') lbl.textContent = t('netCongested') + ' ' + d.network.latencyMs + 'ms';
        else if (d.network.status === 'fair') lbl.textContent = t('netFair') + ' ' + d.network.latencyMs + 'ms';
        else lbl.textContent = t('netGood') + ' ' + d.network.latencyMs + 'ms';
      }

      document.getElementById('mascot-img').style.display = d.showMascot === false ? 'none' : 'block';

      hudRunning = !!d.hudRunning;
      const btn = document.getElementById('hud-btn');
      btn.textContent = hudRunning ? t('btnStopHud') : t('btnLaunchHud');
      btn.className = hudRunning ? 'btn stop' : 'btn';

      const sub = d.subscription || {};
      const tierStr = sub.hasManualTier ? sub.tier : t('subAutoTier');
      let daysText = t('subAutoReset', { d: sub.autoReset7dDays || 0, h: sub.autoReset7dHours || 0 });
      if (sub.daysRemaining !== null && sub.daysRemaining !== undefined) {
        daysText = sub.daysRemaining >= 0 ? t('subDaysLeft', { days: sub.daysRemaining }) : t('subDaysExpired', { days: Math.abs(sub.daysRemaining) });
      }
      const badge = document.getElementById('sub-badge');
      badge.textContent = '★ ' + tierStr + ' · ' + daysText;
      badge.className = 'sub-badge ' + (sub.status || '');

      document.getElementById('lbl-1h').textContent = t('thisHour', { label: d.todayHourly?.currentHourLabel || '' });
      document.getElementById('val-1h').textContent = fmt(d.todayHourly?.currentHour);
      document.getElementById('sub-1h').textContent = t('todayAvg', { today: fmt(d.today?.total), avg: fmt(d.todayHourly?.avgPerHour) });
      document.getElementById('val-5h').textContent = fmt(d.window5h?.all?.total);
      document.getElementById('sub-5h').textContent = t('callsUnit', { n: d.window5h?.all?.calls || 0 });
      document.getElementById('val-24h').textContent = fmt(d.window24h?.all?.total);
      document.getElementById('sub-24h').textContent = t('callsUnit', { n: d.window24h?.all?.calls || 0 });

      document.getElementById('today-total-lbl').textContent = fmt(d.today?.total);
      const slots = (d.todayHourly?.slots || []).slice(-12);
      const maxH = Math.max(1, ...slots.map(s => s.total));
      document.getElementById('hourly-chart').innerHTML = slots.map(s =>
        '<div class="h-col" title="' + s.label + ': ' + fmt(s.total) + '"><div class="h-bar" style="height:' + Math.max(2, Math.round((s.total/maxH)*52)) + 'px"></div><div class="h-lbl">' + s.label.slice(0,2) + '</div></div>'
      ).join('');

      const cats = (d.categories24h || []).some(c => c.total > 0) ? d.categories24h : (d.categories7d || []);
      document.getElementById('cat-list').innerHTML = cats.filter(c => c.total > 0).map(c =>
        '<div class="cat-row"><span class="cat-dot" style="background:' + c.color + '"></span>' +
        '<span style="width:72px;font-weight:600">' + tCat(c.id, c.label) + '</span>' +
        '<div class="cat-bar-bg"><div class="cat-bar-fg" style="width:' + Math.max(3, c.percent) + '%;background:' + c.color + '"></div></div>' +
        '<span style="width:82px;text-align:right;font-weight:600;color:' + c.color + '">' + fmt(c.total) + ' (' + c.percent + '%)</span></div>'
      ).join('') || '<div class="cat-row"><span style="color:var(--muted)">' + t('noRecords') + '</span></div>';

      const tasks = (d.topTasks24h && d.topTasks24h.length) ? d.topTasks24h : (d.topTasks7d || []);
      document.getElementById('task-list').innerHTML = tasks.slice(0, 8).map(tk =>
        '<div class="task-row"><span class="task-tag" style="background:' + tk.categoryColor + '22;color:' + tk.categoryColor + '">' + tCat(tk.categoryId, tk.categoryLabel) + '</span>' +
        '<span class="task-name" title="' + tk.title + '">' + tk.title + '</span>' +
        '<span class="val" style="font-size:12px">' + fmt(tk.total) + '</span></div>'
      ).join('') || '<div class="task-row"><span style="color:var(--muted)">' + t('noRecords') + '</span></div>';

      const g5 = d.window5h.gemini, g7 = d.window7d.gemini, c5 = d.window5h.claude_gpt, c7 = d.window7d.claude_gpt;
      document.getElementById('gem-val').textContent = fmt(g5.total) + ' / ' + fmt(g7.total);
      document.getElementById('gem-sub').textContent = t('cacheHit', { pct: g7.cacheHitRate }) + ' · ' + t('callsUnit', { n: g7.calls });
      applyAlertUI('ring-gem', 'pill-gem', d.alerts?.gemini5h, d.alerts?.gemini7d, '#46a758');

      document.getElementById('cld-val').textContent = fmt(c5.total) + ' / ' + fmt(c7.total);
      document.getElementById('cld-sub').textContent = t('cacheHit', { pct: c7.cacheHitRate }) + ' · ' + t('callsUnit', { n: c7.calls });
      applyAlertUI('ring-cld', 'pill-cld', d.alerts?.claude5h, d.alerts?.claude7d, '#9b6bff');

      if (!formInitialized && d.settings) {
        formInitialized = true;
        document.getElementById('inp-lang').value = d.settings.language || 'auto';
        document.getElementById('inp-mascot').checked = d.settings.showMascot !== false;
        document.getElementById('inp-tier').value = d.settings.subscription?.tier || '';
        document.getElementById('inp-renew').value = d.settings.subscription?.renewDate || '';
        document.getElementById('inp-g5').value = Math.round((d.settings.budgets?.gemini5h || 0) / 1e6);
        document.getElementById('inp-g7').value = Math.round((d.settings.budgets?.gemini7d || 0) / 1e6);
        document.getElementById('inp-c5').value = Math.round((d.settings.budgets?.claude5h || 0) / 1e6);
        document.getElementById('inp-c7').value = Math.round((d.settings.budgets?.claude7d || 0) / 1e6);
        document.getElementById('inp-autostart').checked = !!d.autoStart;
      }

      document.getElementById('updated-at').textContent = t('updatedAt', { time: new Date(d.updatedAt).toLocaleTimeString() });
    } catch (e) {}
  }

  document.getElementById('refresh-btn').addEventListener('click', () => refresh(true));
  document.getElementById('gear-btn').addEventListener('click', () => {
    const dr = document.getElementById('settings-drawer');
    dr.style.display = dr.style.display === 'none' ? 'grid' : 'none';
  });

  document.getElementById('hud-btn').addEventListener('click', async () => {
    const ep = hudRunning ? '/api/hud/stop' : '/api/hud/launch';
    await fetch(ep + qs, { method: 'POST', headers });
    setTimeout(refresh, 600);
  });

  document.getElementById('inp-autostart').addEventListener('change', async (e) => {
    await fetch('/api/autostart' + qs, { method: 'POST', headers, body: JSON.stringify({ enabled: e.target.checked }) });
  });

  document.getElementById('save-btn').addEventListener('click', async () => {
    const payload = {
      language: document.getElementById('inp-lang').value,
      showMascot: document.getElementById('inp-mascot').checked,
      subscription: {
        tier: document.getElementById('inp-tier').value.trim(),
        renewDate: document.getElementById('inp-renew').value.trim(),
      },
      budgets: {
        gemini5h: Math.max(0, Number(document.getElementById('inp-g5').value || 0)) * 1e6,
        gemini7d: Math.max(0, Number(document.getElementById('inp-g7').value || 0)) * 1e6,
        claude5h: Math.max(0, Number(document.getElementById('inp-c5').value || 0)) * 1e6,
        claude7d: Math.max(0, Number(document.getElementById('inp-c7').value || 0)) * 1e6,
      }
    };
    await fetch('/api/settings' + qs, { method: 'POST', headers, body: JSON.stringify(payload) });
    const btn = document.getElementById('save-btn');
    btn.textContent = t('btnSaved');
    setTimeout(() => { btn.textContent = t('btnSave'); }, 1200);
    refresh();
  });

  refresh();
  setInterval(refresh, 3000);
</script>
</body>
</html>`);

app.run();
