#!/usr/bin/env node
// Adds Agent Room hooks to ~/.claude/settings.json (backs it up first).
//   node install-hooks.js            install
//   node install-hooks.js --uninstall remove them again
const fs = require('fs'), os = require('os'), path = require('path');
const PORT = Number(process.env.AGENT_ROOM_PORT || 4777);
const file = path.join(os.homedir(), '.claude', 'settings.json');
const TAG = '# agent-room';
const CMD = `curl -s -m 1 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:${PORT}/hook >/dev/null 2>&1 || true ${TAG}`;
const EVENTS = ['SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'Notification', 'Stop', 'SubagentStop', 'PreCompact', 'SessionEnd'];
const TOOL_EVENTS = ['PreToolUse', 'PostToolUse'];

let settings = {};
if (fs.existsSync(file)) {
  const raw = fs.readFileSync(file, 'utf8');
  try { settings = raw.trim() ? JSON.parse(raw) : {}; } catch (e) { console.error(`Could not parse ${file}: ${e.message}. Nothing changed.`); process.exit(1); }
  const backup = file + '.agent-room-backup';
  fs.writeFileSync(backup, raw);
  console.log('Backed up your settings to ' + backup);
} else fs.mkdirSync(path.dirname(file), { recursive: true });

settings.hooks = settings.hooks || {};
// Remove any earlier Agent Room entries first, so running this twice is safe.
for (const ev of Object.keys(settings.hooks)) {
  settings.hooks[ev] = (settings.hooks[ev] || [])
    .map(g => ({ ...g, hooks: (g.hooks || []).filter(h => !String(h.command || '').includes(TAG)) }))
    .filter(g => g.hooks.length);
  if (!settings.hooks[ev].length) delete settings.hooks[ev];
}
if (!process.argv.includes('--uninstall')) {
  for (const ev of EVENTS) {
    const group = { hooks: [{ type: 'command', command: CMD, timeout: 5 }] };
    if (TOOL_EVENTS.includes(ev)) group.matcher = '*';
    (settings.hooks[ev] = settings.hooks[ev] || []).push(group);
  }
}
if (!Object.keys(settings.hooks).length) delete settings.hooks;
fs.writeFileSync(file, JSON.stringify(settings, null, 2) + '\n');
console.log(process.argv.includes('--uninstall') ? 'Agent Room hooks removed.' : `Agent Room hooks installed in ${file}. New Claude Code sessions will show up in the room.`);
