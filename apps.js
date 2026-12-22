// Watches the Claude, ChatGPT, and Codex apps on macOS and Linux.
// These apps have no hooks, so we look at their processes:
//   - app open / closed      -> the character walks in / leaves
//   - CPU use jumps and stays -> the character is busy writing a reply
// Only process CPU time is read. Nothing inside the apps is touched.
const { execFile } = require('child_process');

const APPS = [
  { key: 'claude', sid: 'claude-desktop-app', source: 'claude-desktop', match: /\/Claude\.app\/Contents\//, linux: /^(?:claude|claude-desktop|claude-desktop-app)$/i },
  { key: 'chatgpt', sid: 'chatgpt-desktop-app', source: 'chatgpt-desktop', match: /\/ChatGPT\.app\/Contents\//, linux: /^(?:chatgpt|chatgpt-desktop|chatgpt-desktop-app)$/i },
  { key: 'codex', sid: 'codex-desktop-app', source: 'codex-desktop', match: /\/Codex\.app\/Contents\//, linux: /^(?:codex|codex-cli|codex-desktop|codex-desktop-app|openai-codex)$/i }
];

const INTERVAL = Number(process.env.AGENT_ROOM_SAMPLE_MS || 1500);
const BUSY_OVER = Number(process.env.AGENT_ROOM_BUSY_CPU || 10);   // % above the app's resting level
const BUSY_MIN = Number(process.env.AGENT_ROOM_BUSY_MIN || 8);     // and at least this much CPU in total
const ENTER_MS = Number(process.env.AGENT_ROOM_ENTER_MS || 2000); // sustained work before the character starts typing
const EXIT_MS = Number(process.env.AGENT_ROOM_EXIT_MS || 5000);   // sustained calm before it counts as finished
const PRESENCE_MS = 30000;

// "0:01.23", "12:34.56", "1:02:03.45" (macOS) or "00:00:01", "1-02:03:04" (Linux) -> seconds
function parseCpuTime(t) {
  let days = 0;
  if (t.includes('-')) { const [d, rest] = t.split('-'); days = Number(d); t = rest; }
  const parts = t.split(':').map(Number);
  if (parts.some(Number.isNaN)) return NaN;
  let s = 0;
  for (const p of parts) s = s * 60 + p;
  return s + days * 86400;
}

// Parses the macOS/Linux ps output and sums CPU seconds per app.
function parsePs(out, platform = process.platform) {
  const totals = {};
  for (const line of out.split('\n')) {
    const m = platform === 'linux'
      ? line.match(/^\s*(\d+)\s+(\S+)\s+(\S+)(?:\s+(.*))?$/)
      : line.match(/^\s*(\d+)\s+(\S+)\s+(.+)$/);
    if (!m) continue;
    const app = APPS.find(a => {
      if (platform !== 'linux') return a.match.test(m[3]);
      const comm = m[3].trim();
      const executable = (m[4] || '').trim().split(/\s+/, 1)[0].split('/').pop();
      return a.linux.test(comm) || a.linux.test(executable);
    });
    if (!app) continue;
    const secs = parseCpuTime(m[2]);
    if (Number.isNaN(secs)) continue;
    const t = totals[app.key] || (totals[app.key] = { cpu: 0, pids: {} });
    t.pids[m[1]] = secs;
    t.cpu += secs;
  }
  return totals;
}

function createWatcher(emit, opts = {}) {
  const platform = opts.platform || process.platform;
  const psCmd = opts.psCmd || process.env.AGENT_ROOM_PS || '/bin/ps';
  const psArgs = opts.psArgs || (platform === 'linux' ? ['-eo', 'pid=,time=,comm=,args='] : ['-axww', '-o', 'pid=,time=,comm=']);
  const state = {};
  for (const a of APPS) state[a.key] = { running: false, busy: false, cpu: 0, base: null, hiSince: 0, loSince: 0, prevPids: null, prevAt: 0, lastPresence: 0 };

  function ev(app, kind) { emit({ sid: app.sid, source: app.source, kind, ts: Date.now() }); }

  function sample(out, now) {
    const totals = parsePs(out, platform);
    for (const app of APPS) {
      const s = state[app.key], t = totals[app.key];
      if (!t) {
        if (s.running) { if (s.busy) ev(app, 'stop'); ev(app, 'end'); }
        Object.assign(s, { running: false, busy: false, cpu: 0, base: null, hiSince: 0, loSince: 0, prevPids: null });
        continue;
      }
      if (!s.running) { s.running = true; s.lastPresence = now; ev(app, 'start'); }
      // CPU % since the last sample, counted only for processes we saw both times
      // (so a helper starting or quitting never looks like a spike).
      if (s.prevPids) {
        let used = 0;
        for (const [pid, secs] of Object.entries(t.pids)) if (pid in s.prevPids) used += Math.max(0, secs - s.prevPids[pid]);
        const dt = (now - s.prevAt) / 1000;
        s.cpu = dt > 0 ? (used / dt) * 100 : 0;
        if (s.base === null) s.base = s.cpu;
        const busyNow = s.cpu >= Math.max(BUSY_MIN, s.base + BUSY_OVER);
        const calmNow = s.cpu < Math.max(BUSY_MIN * 0.6, s.base + BUSY_OVER / 2);
        // The interval a sample covers started at prevAt, so measure streaks from there.
        if (!s.busy) {
          if (!busyNow) { s.hiSince = 0; s.base = s.base * 0.9 + s.cpu * 0.1; } // learn the resting level only while calm
          else {
            if (!s.hiSince) s.hiSince = s.prevAt;
            if (now - s.hiSince >= ENTER_MS) { s.busy = true; s.loSince = 0; ev(app, 'busy'); }
          }
        } else if (!calmNow) s.loSince = 0;
        else {
          if (!s.loSince) s.loSince = s.prevAt;
          if (now - s.loSince >= EXIT_MS) { s.busy = false; s.hiSince = 0; ev(app, 'stop'); }
        }
      }
      s.prevPids = t.pids; s.prevAt = now;
      if (now - s.lastPresence >= PRESENCE_MS) { s.lastPresence = now; ev(app, 'presence'); }
    }
  }

  let timer = null, warned = false;
  function tick() {
    execFile(psCmd, psArgs, { maxBuffer: 16 * 1024 * 1024, timeout: 5000 }, (err, out) => {
      if (err) { if (!warned) { warned = true; console.log('Desktop app watcher: could not read processes (' + err.message + ')'); } }
      else { warned = false; try { sample(out, Date.now()); } catch (e) { console.log('Desktop app watcher error:', e.message); } }
      timer = setTimeout(tick, INTERVAL);
    });
  }
  return {
    start() { if (!timer) tick(); },
    status() {
      const o = {};
      for (const a of APPS) { const s = state[a.key]; o[a.key] = { running: s.running, busy: s.busy, cpu: Math.round(s.cpu), rest: s.base === null ? null : Math.round(s.base) }; }
      return o;
    },
    _sample: sample // for tests
  };
}

module.exports = { createWatcher, parsePs, parseCpuTime, APPS };
