// Watches for the "Stop" button that ChatGPT and Claude show while a reply is streaming.
// Sends only started / finished / still-here signals. Never reads your messages.
(() => {
  const source = location.hostname.endsWith('claude.ai') ? 'claude-web' : 'chatgpt';
  const sid = Math.random().toString(36).slice(2, 10);
  const STOP = /^stop( streaming| generating| response)?$/i;
  let busy = false, seen = false;
  const timers = [];

  // After the extension is reloaded or updated, scripts left in already-open tabs lose their
  // connection. Stop quietly instead of throwing errors; refreshing the tab starts a fresh copy.
  const alive = () => { try { return !!chrome.runtime?.id; } catch { return false; } };
  const shutdown = () => timers.forEach(clearInterval);

  function send(kind) {
    if (!alive()) return shutdown();
    try {
      const p = chrome.runtime.sendMessage({ source, sid, kind });
      if (p && typeof p.catch === 'function') p.catch(() => {});
    } catch { shutdown(); }
  }

  function streaming() {
    if (document.querySelector('[data-testid="stop-button"], [data-is-streaming="true"]')) return true;
    for (const b of document.querySelectorAll('button[aria-label]')) {
      if (STOP.test((b.getAttribute('aria-label') || '').trim())) return true;
    }
    return false;
  }

  timers.push(setInterval(() => {
    const now = streaming();
    if (now === busy) return;
    busy = now;
    if (now) { seen = true; send('prompt'); } else send('stop');
  }, 700));

  timers.push(setInterval(() => { if (seen) send('presence'); }, 30000));
  send('hello'); // lets the room's Connections panel confirm the extension is working
  addEventListener('pagehide', () => { if (seen) send('end'); });
})();
