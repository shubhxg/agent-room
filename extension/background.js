// Forwards signals from the ChatGPT / Claude tabs to the local Agent Room server.
chrome.runtime.onMessage.addListener(msg => {
  fetch('http://127.0.0.1:4777/browser', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ source: msg.source, sid: msg.sid, kind: msg.kind })
  }).catch(() => {}); // server not running: ignore quietly
});
