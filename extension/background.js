// Forwards signals from the ChatGPT / Claude tabs to the local Agent Room app.
chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
  fetch('http://127.0.0.1:4777/browser', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ source: msg.source, sid: msg.sid, kind: msg.kind })
  }).catch(() => {}) // Agent Room not running: ignore quietly
    .finally(() => { try { reply({ ok: true }); } catch {} });
  return true; // keep the message channel open until the fetch finishes
});
