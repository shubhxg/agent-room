#!/usr/bin/env node
// Agent Room local server. Zero dependencies. Run: node server.js
// Receives activity from Claude Code hooks (POST /hook), the browser
// extension (POST /browser) and the desktop app watcher (macOS/Linux), and
// streams it to the room page over Server-Sent Events.
const http = require('http');
const fs = require('fs');
const path = require('path');
const { createWatcher } = require('./apps');

const PORT = Number(process.env.AGENT_ROOM_PORT || 4777);
const HOST = '127.0.0.1';
const PAGE = path.join(__dirname, 'public', 'index.html');

const clients = new Set();
const lastBySession = new Map(); // sid -> last event, so a page reload restores the scene
const seen = { hook: 0, browser: 0 }; // when each kind of source last reached us
const log = (...a) => console.log(new Date().toLocaleTimeString(), ...a);

const base = p => (p ? String(p).split(/[\\/]/).filter(Boolean).pop() : '');
const clip = (s, n = 40) => String(s || '').slice(0, n);

// Keep only what the room needs: a file name, or the first word of a command.
function detailFor(tool, input) {
  if (!input || typeof input !== 'object') return '';
  const file = input.file_path || input.notebook_path || input.path;
  if (file) return clip(base(file));
  if (tool === 'Bash' && input.command) {
    const words = String(input.command).trim().split(/\s+/).filter(w => !/^\w+=/.test(w));
    return clip(base(words[0] || ''), 20);
  }
  if (tool === 'WebFetch' && input.url) { try { return new URL(input.url).hostname; } catch { return ''; } }
  return '';
}

const KIND = {
  SessionStart: 'start', UserPromptSubmit: 'prompt', PreToolUse: 'tool', PostToolUse: 'toolDone',
  Notification: 'notify', Stop: 'stop', SubagentStop: 'subStop', SessionEnd: 'end', PreCompact: 'compact'
};

function fromClaudeCode(p) {
  const kind = KIND[p.hook_event_name];
  if (!kind || !p.session_id) return null;
  // Idle reminders ("waiting for your input") are not permission requests.
  if (kind === 'notify' && /waiting for your input/i.test(p.message || '')) return null;
  return {
    sid: 'cc-' + clip(p.session_id, 64), source: 'claude-code', project: clip(base(p.cwd), 30), kind,
    tool: p.tool_name ? clip(p.tool_name, 60) : undefined,
    detail: kind === 'tool' ? detailFor(p.tool_name, p.tool_input) : undefined,
    ts: Date.now()
  };
}

function fromBrowser(p) {
  const sources = ['chatgpt', 'claude-web'];
  const kinds = ['prompt', 'stop', 'presence', 'end', 'hello'];
  if (!sources.includes(p.source) || !kinds.includes(p.kind) || !p.sid) return null;
  return { sid: p.source + '-' + clip(p.sid, 40), source: p.source, kind: p.kind, ts: Date.now() };
}

function broadcast(ev) {
  if (ev.kind === 'end') lastBySession.delete(ev.sid);
  else {
    const prev = lastBySession.get(ev.sid);
    if (!(ev.kind === 'presence' && prev)) lastBySession.set(ev.sid, ev);
    else prev.ts = ev.ts; // keep the state, refresh the age
  }
  const line = 'data: ' + JSON.stringify(ev) + '\n\n';
  for (const res of clients) res.write(line);
  if (ev.kind !== 'presence') log(ev.source, ev.kind, ev.tool || '', ev.detail || '');
}

function readJson(req, cb) {
  let body = '';
  req.on('data', c => { body += c; if (body.length > 2e6) req.destroy(); });
  req.on('end', () => { try { cb(JSON.parse(body || '{}')); } catch { cb(null); } });
}

const watchApps = ['darwin', 'linux'].includes(process.platform) || process.env.AGENT_ROOM_FORCE_APPS === '1';
const watcher = watchApps ? createWatcher(broadcast) : null;

const server = http.createServer((req, res) => {
  const url = req.url.split('?')[0];
  if (req.method === 'GET' && (url === '/' || url === '/index.html')) {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
    return fs.createReadStream(PAGE).pipe(res);
  }
  if (req.method === 'GET' && url === '/events') {
    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' });
    const cutoff = Date.now() - 2 * 3600e3;
    for (const [k, v] of lastBySession) if (v.ts < cutoff) lastBySession.delete(k);
    res.write('event: snapshot\ndata: ' + JSON.stringify([...lastBySession.values()]) + '\n\n');
    clients.add(res);
    const ping = setInterval(() => res.write(': ping\n\n'), 15000);
    req.on('close', () => { clearInterval(ping); clients.delete(res); });
    return;
  }
  if (req.method === 'POST' && (url === '/hook' || url === '/browser')) {
    // Requiring JSON stops random web pages from posting fake events (it forces a CORS preflight we never answer).
    if (!/application\/json/.test(req.headers['content-type'] || '')) { res.writeHead(415); return res.end(); }
    return readJson(req, p => {
      const ev = p && (url === '/hook' ? fromClaudeCode(p) : fromBrowser(p));
      if (ev) {
        seen[url === '/hook' ? 'hook' : 'browser'] = Date.now();
        if (ev.kind !== 'hello') broadcast(ev);
      }
      res.writeHead(204); res.end();
    });
  }
  if (req.method === 'GET' && url === '/status') {
    res.writeHead(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
    return res.end(JSON.stringify({ ok: true, now: Date.now(), lastHook: seen.hook, lastBrowser: seen.browser, apps: watcher ? watcher.status() : null }));
  }
  if (req.method === 'GET' && url === '/health') { res.writeHead(200, { 'Content-Type': 'text/plain' }); return res.end('ok'); }
  res.writeHead(404); res.end();
});

// If another copy already holds the port (say, one started by hand), wait and retry
// instead of crashing, so the login item never gets stuck in a restart loop.
server.on('error', err => {
  if (err.code === 'EADDRINUSE') {
    log(`Port ${PORT} is busy (another Agent Room running?). Retrying in 10 seconds.`);
    setTimeout(() => server.listen(PORT, HOST), 10000);
  } else { console.error(err); process.exit(1); }
});

server.listen(PORT, HOST, () => {
  log(`Agent Room is open at http://127.0.0.1:${PORT}`);
  if (watcher) { watcher.start(); log('Watching the Claude and ChatGPT desktop apps.'); }
});
