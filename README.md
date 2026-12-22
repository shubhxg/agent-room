# Agent Room

A live 3D blocky office for your AI agents. Every Claude Code session, the Claude and ChatGPT desktop apps, and ChatGPT or Claude chats in your browser show up as little blocky characters: Claude agents in orange, ChatGPT agents in green. When an agent starts working, its character walks to a desk and you can see what it's doing: thinking, reading a file, editing code, running a command, browsing the web, or waiting for your OK. When it finishes, it heads to the lounge for a coffee, a beanbag or a round at the arcade machine.

Everything runs locally on your computer. No accounts, no cloud, no dependencies beyond Node.js for the server version. Only status signals reach the room. Your prompts, code and replies never do.

![Agent Room](docs/screenshot.png)

---

## Contents

- [Features](#features)
- [Quick start](#quick-start)
- [How it works](#how-it-works)
  - [Architecture](#architecture)
  - [The server](#the-server)
  - [Claude Code hooks](#claude-code-hooks)
  - [Desktop app watcher](#desktop-app-watcher)
  - [Browser extension](#browser-extension)
  - [The room](#the-room)
  - [Event format](#event-format)
- [Setup in detail](#setup-in-detail)
- [Configuration](#configuration)
- [Privacy and security](#privacy-and-security)
- [Limits](#limits)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [Project structure](#project-structure)
- [Development](#development)

---

## Features

- **One character per agent.** Each Claude Code session gets its own character, named after its project folder. The desktop apps and browser chats each get one too.
- **Live states.** Characters walk to a desk when work starts and sit down to work. Their monitor and speech bubble show what's happening: code being typed, a file being read, a green terminal, a red "needs your OK" screen.
- **Idle life.** Finished agents wander to the sofa, beanbags, water cooler, bookshelf, coffee counter, huddle table or arcade machine, and move around every so often.
- **Comes and goes.** Characters walk in through the door when a session or app starts, and walk out when it ends or the app quits.
- **Side panel.** Shows who's in the room with their current status, a **Connections** panel showing which sources the room is hearing from, and a running activity log.
- **Demo mode.** The **Demo agents** button fills the room with simulated agents, and **Send test agent** runs a fake Claude Code session through the real pipeline to check your setup.
- **Day and night.** The windows follow your local time, and the wall clock shows the real time.
- **Starts at login.** A double-click installer sets it up as a background login item. No Terminal needed afterwards.
- **Zero dependencies.** Plain Node.js, HTML canvas and a tiny Chrome extension. All the art is drawn in code.

| Source | Detected through | Shows |
| --- | --- | --- |
| Claude Code (terminal, IDE, or the desktop app's Code tab) | Official Claude Code hooks | Exact steps: prompt received, each tool (read, edit, run, search, delegate), permission requests, finish |
| Claude desktop app | Process watcher (macOS and Linux) | Open / closed, and writing a reply |
| ChatGPT desktop app | Process watcher (macOS and Linux) | Open / closed, and writing a reply |
| Codex CLI or desktop app | Process watcher (macOS and Linux) | Open / closed, and writing a reply |
| ChatGPT in Chrome | Browser extension | Thinking while a reply streams, done when it stops |
| Claude in Chrome | Browser extension | Thinking while a reply streams, done when it stops |

---

## Quick start

### Mac app (recommended)

1. Open **Agent Room.dmg** and drag **Agent Room** into Applications.
2. Open it. The first time, macOS may say it can't verify the developer: go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. That's it. The room opens in its own window, a menu bar icon shows how many agents are working, Claude Code tracking is set up automatically, and the app starts at login.
4. Optional: for ChatGPT and Claude in Chrome, choose **Set Up Browser Extension…** from the menu bar icon.

The app is native Swift (no Node.js, ~0.5 MB, Apple silicon and Intel, macOS 13+). It contains the same server, desktop app watcher and room as the Node version. Build it yourself with `cd mac && ./build.sh` (needs Xcode Command Line Tools); the app and `Agent Room.dmg` land in `mac/build/`. Logs: `~/Library/Logs/Agent Room.log`.

### Linux install

Linux users can install the Node version with one command (Node.js 18+, `curl`, `tar`, and systemd user services are required):

```bash
curl -fsSL https://raw.githubusercontent.com/shubhxg/agent-room/main/install-linux.sh | bash
```

The installer downloads Agent Room to `~/.local/share/agent-room`, starts it as a systemd user service at login, installs Claude Code hooks, and opens the room at **http://127.0.0.1:4777**.

Manage the Linux service with:

```bash
systemctl --user status agent-room.service
systemctl --user restart agent-room.service
systemctl --user disable --now agent-room.service
```

The Linux version includes Claude Code hooks, the browser extension, and process detection for Claude, ChatGPT, and Codex. The watcher checks process and executable names, including Codex CLI and desktop process variants.

### Windows app

1. Download **[Agent-Room-Setup.exe](https://agentroom.pro/assets/Agent-Room-Setup.exe)** and open it. It installs for your user only and needs no administrator password.
2. Windows may say it protected your PC, because the app isn't signed yet. Click **More info**, then **Run anyway**.
3. That's it. The room opens in its own window, a taskbar icon shows how many agents are working when you point at it, Claude Code tracking is set up automatically, and the app starts when you sign in.
4. Optional: for ChatGPT and Claude in the browser, right-click the taskbar icon and choose **Set up browser extension…**.

Closing the window keeps the app running; right-click its taskbar icon to quit. It needs Windows 10 or 11 (64-bit), no Node.js. The room window uses Microsoft WebView2, which comes with Windows 11 and up-to-date Windows 10; without it the room opens in your browser. Build it yourself with `cd windows && ./build.sh` on Linux or macOS (needs Go, NSIS and ImageMagick). Logs: `%LOCALAPPDATA%\Agent Room\Agent Room.log`. To remove it, uninstall **Agent Room** in Windows Settings; your other Claude Code hooks are kept.

### Node version (manual setup)

1. Install **Node.js 18 or newer** (the LTS version from [nodejs.org](https://nodejs.org)).
2. Download or clone this repository.
3. On macOS, double-click **`Install Agent Room.command`**; on Linux use the [Linux installer](#linux-install) or run `node server.js` and `node install-hooks.js` manually.
4. The room opens at **http://127.0.0.1:4777**.
5. For ChatGPT and Claude in the browser, load the extension (see [Browser extension setup](#3-browser-extension-chatgpt-and-claude-websites)).

Use one or the other, not both: they share port 4777. The Mac app automatically retires the Node login item if it finds one.

Press **Send test agent** in the room. If a character walks in, reads, edits, runs a command and leaves, everything is working.

---

## How it works

### Architecture

```
 Claude Code ──hooks (curl POST /hook)──────────┐
                                                │
 Chrome tab (chatgpt.com / claude.ai)           │
   content.js ─► background.js ─POST /browser──►│   server.js            browser
                                                ├─► (127.0.0.1:4777) ─SSE─► index.html
 Claude.app / ChatGPT.app                       │    normalizes events,     (the room)
   ◄── apps.js samples `ps` every 1.5 s ────────┘    keeps last state,
                                                     streams to the page
```

Every source turns what it sees into a small, normalized **event** (for example "session X started using the Edit tool on `app.js`"). The server streams those events to the room page over Server-Sent Events, and the page turns them into character behavior.

### The server

`server.js` is a zero-dependency Node.js HTTP server. It binds to `127.0.0.1` only, so nothing outside your computer can reach it.

| Endpoint | Method | Purpose |
| --- | --- | --- |
| `/` | GET | Serves the room (`public/index.html`) |
| `/events` | GET | Server-Sent Events stream. Sends a `snapshot` of the current sessions on connect, then one message per event, plus a keep-alive ping every 15 s |
| `/hook` | POST | Receives raw Claude Code hook payloads |
| `/browser` | POST | Receives signals from the browser extension |
| `/status` | GET | JSON used by the Connections panel: when hooks and the extension were last heard from, and each desktop app's state |
| `/health` | GET | Returns `ok` (used by the installer) |

What it does:

- **Normalizes** each input into the shared [event format](#event-format), and drops everything the room doesn't need. From a Claude Code payload it keeps the tool name, the **file name only** (not the path or contents), and the **first word** of a shell command (`npm`, `git`). Prompt text, file contents and command arguments are thrown away immediately.
- **Remembers** the latest event per session, so reloading the page restores the scene. Sessions idle for more than 2 hours are dropped from that memory.
- **Runs the desktop app watcher** on macOS and Linux (see below).
- **Refuses non-JSON posts.** POSTs must have `Content-Type: application/json`. A random web page can't send that to localhost without a CORS preflight, which the server never approves, so websites can't inject fake agents.
- **Survives a busy port.** If port 4777 is taken (for example by a copy you started by hand), it retries every 10 seconds instead of crashing, so the login item never gets stuck in a restart loop.
- **Logs** every event with a timestamp to stdout (`~/AgentRoom/server.log` when installed).

### Claude Code hooks

Claude Code can run a shell command at key points in a session ([hooks](https://docs.claude.com/en/docs/claude-code/hooks)). `install-hooks.js` adds one command to these events in `~/.claude/settings.json`:

| Hook event | Room event | Character does |
| --- | --- | --- |
| `SessionStart` | `start` | Walks in through the door |
| `UserPromptSubmit` | `prompt` | Goes to a desk and starts thinking |
| `PreToolUse` | `tool` | Shows the tool: reading, editing, running, browsing, planning, delegating |
| `PostToolUse` | `toolDone` | Back to thinking |
| `Notification` (permission requests) | `notify` | Raises a hand, red screen: "Needs your OK" |
| `SubagentStop` | `subStop` | Finishes delegating |
| `PreCompact` | `compact` | Thinking |
| `Stop` | `stop` | Green check, then wanders to the lounge |
| `SessionEnd` | `end` | Walks out of the door |

The command is:

```bash
curl -s -m 1 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:4777/hook >/dev/null 2>&1 || true # agent-room
```

Claude Code pipes the hook's JSON payload to it on stdin, and curl forwards it to the server. Design choices:

- **Never slows Claude Code down.** There's a 1-second timeout, and if the server isn't running the connection is refused instantly. Output is discarded and the command always succeeds, so it can't block a tool or add anything to Claude's context.
- **Safe to run twice.** Every entry is tagged `# agent-room`. The installer removes its old entries before adding new ones, and leaves your other hooks untouched.
- **Backed up.** Your previous settings are saved as `~/.claude/settings.json.agent-room-backup` before any change.
- Idle "Claude is waiting for your input" notifications are ignored. Only real permission requests make the character raise its hand.

Tools map to states like this: `Read`, `Grep`, `Glob`, `LS` → reading. `Edit`, `MultiEdit`, `Write`, `NotebookEdit` → editing. `Bash` → running. `WebSearch`, `WebFetch` → browsing the web. `TodoWrite` → planning. `Task`/`Agent` → delegating. MCP tools and anything else → "Using *tool name*".

The hooks live in your user settings, so they cover every Claude Code session: terminal, IDE extensions, and the Code tab in the Claude desktop app. New hooks take effect in sessions **started after** installing.

### Desktop app watcher

The Claude and ChatGPT desktop apps have no hooks or plugin system, so `apps.js` watches their processes instead. It never reads anything inside the apps.

**Open and closed.** Every 1.5 seconds it runs `/bin/ps -axww -o pid=,time=,comm=` and finds processes whose executable lives inside `Claude.app/Contents/` or `ChatGPT.app/Contents/`. These include the main app and its helper processes, in `/Applications` or `~/Applications`. Similarly named apps such as "ChatGPT Atlas" are excluded. When an app's processes appear, its character walks in. When they all disappear, it leaves. While the app is open, a `presence` heartbeat goes out every 30 seconds.

**Writing a reply.** Streaming a reply makes an app's CPU use jump, especially while text is rendered. The watcher:

1. Reads each process's **cumulative CPU time** and compares it with the previous sample. This gives an exact CPU percentage for the interval. It doesn't rely on `ps`'s own `%cpu`, which on macOS is a slow-moving average.
2. Counts only processes seen in **both** samples, so a helper starting or quitting never looks like a spike.
3. Learns each app's **resting level** (a moving average updated only while calm), so an app that always idles at 5% isn't mistaken for busy.
4. Marks the app **busy** once CPU stays at least 10 points above its resting level (and at least 8% in total) for **2 seconds**. Then the character sits at a desk typing, labeled "Writing a reply".
5. Marks it **done** after CPU has stayed calm for **5 seconds**. The two different thresholds keep the character from flickering on brief dips in the middle of a reply.

If the app quits while busy, the character finishes and leaves. If `ps` fails, the watcher keeps its last known state and logs one warning instead of losing characters.

This is a heuristic. It tells you *that* the app is working, not *what* it's doing. See [Limits](#limits).

### Browser extension

`extension/` is a small Manifest V3 Chrome extension ("Agent Room bridge"):

- **`content.js`** runs on `chatgpt.com`, `chat.openai.com` and `claude.ai`. Every 0.7 seconds it checks whether the page is streaming a reply. It looks for the **Stop** button these sites show while generating (`[data-testid="stop-button"]`, a button labeled "Stop streaming", "Stop generating" or "Stop response") or a `[data-is-streaming="true"]` element. When streaming starts it sends `prompt`, and when it stops it sends `stop`. Once a tab has been used, it sends `presence` every 30 seconds and `end` when the tab closes. It also sends `hello` on load, so the Connections panel can confirm the extension is installed.
- **`background.js`** forwards those signals to `http://127.0.0.1:4777/browser`. The fetch runs in the extension's service worker with a host permission for that one address. That avoids the CORS and mixed-content rules a web page would hit.

Each tab gets a random id, so two ChatGPT tabs are two characters. The extension never reads message text. It only checks for the Stop button.

### The room

`public/index.html` is a single self-contained page in plain JavaScript. The room is a voxel-style 3D scene drawn on a canvas at 2× resolution, so it stays sharp at any size. Every character and piece of furniture is built from shaded blocks in code, and there are no image files.

There are two camera angles, switched with the **Front view / Angled view** buttons at the top. Front view is the default: you look straight at the room and agents sit behind their desks facing you. Angled view is an isometric 3D view. The page remembers your choice.

- **Map and pathfinding.** The office is a 32×20 tile grid with walls, 8 desks, a lounge (sofa, beanbags, coffee table), a huddle table, a kitchen counter, a bookshelf, a water cooler, an arcade cabinet and a blinking server rack. Characters find their way with breadth-first search over walkable tiles.
- **Characters.** Each source has its own outfit. Claude Code wears coral with headphones, Claude web has a warm orange shirt, ChatGPT web wears teal, the Claude app a terracotta shirt and cream cap, and the ChatGPT app dark clothes with a teal cap. Skin tone, hair color and hairstyle come from the session id, so the same session always looks the same. Characters walk with leg and arm swing, blink, type with alternating hands, sit on chairs and sofas, and bob when done.
- **Behavior.** On `prompt`, `tool` or `busy`, an agent claims a desk (spread out to avoid crowding) and keeps it for the whole session. On `stop`, it shows a green check for 7 seconds, then becomes idle and picks a free lounge spot. Every 20 to 45 seconds it moves somewhere else. On `end`, or after a timeout with no events (45 minutes for Claude Code, 2 minutes for the browser and desktop sources, which send heartbeats), it walks out of the door.
- **Desk monitors** animate per state: colored code lines (editing, writing), a scrolling page (reading, browsing), a green terminal (running), a flashing red alert (needs your OK), a green check (done).
- **Name tags** are HTML laid over the canvas so they stay sharp. Tags on neighboring desks are staggered so they don't collide.
- **Modes.** When opened from `127.0.0.1` or `localhost`, the page connects to `/events` and shows **Live**. Anywhere else, such as a static host, it runs the built-in demo. Add `#demo` to the local URL to start the demo automatically.
- Respects `prefers-reduced-motion`.

### Event format

All sources are normalized into this shape before reaching the page:

```jsonc
{
  "sid": "cc-6f1c…",            // session id, prefixed by source
  "source": "claude-code",      // claude-code | claude-web | chatgpt | claude-desktop | chatgpt-desktop | codex-desktop
  "kind": "tool",               // start | prompt | tool | toolDone | notify | subStop | compact | busy | stop | presence | end
  "project": "agent-room",      // Claude Code only: the folder name
  "tool": "Edit",               // Claude Code only
  "detail": "app.js",           // file name, first word of a command, or a hostname
  "ts": 1765720000000
}
```

To plug in another tool, POST a Claude Code-style payload to `/hook`, or extend `fromBrowser()` in `server.js` with a new source.

---

## Setup in detail

### 1. Install the server (login item)

Double-click **`Install Agent Room.command`**. It:

1. Finds Node.js in your `PATH`, Homebrew (`/opt/homebrew`, `/usr/local`), nvm or Volta, and checks it's version 18 or newer. If it's missing, it opens nodejs.org.
2. Copies the app to **`~/AgentRoom`**, so it keeps working if you clean up your Downloads folder.
3. Stops any Agent Room server you started by hand in Terminal.
4. Creates the login item `~/Library/LaunchAgents/com.agentroom.server.plist` (runs at login, restarts if it crashes, logs to `~/AgentRoom/server.log`) and starts it.
5. Waits until the server answers, then installs the Claude Code hooks.
6. Opens the room in your browser.

**macOS blocked it?** Files downloaded from the internet are quarantined. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Or run it from Terminal:

```bash
bash "Install Agent Room.command"
```

Running the installer again is safe. It updates the files and restarts the server.

### 2. Claude Code

The installer already did this. To do it by hand:

```bash
node install-hooks.js              # add hooks
node install-hooks.js --uninstall  # remove them
```

Then start a **new** Claude Code session.

### 3. Browser extension (ChatGPT and Claude websites)

1. Open `chrome://extensions` (works in Chrome, Arc, Brave and Edge).
2. Turn on **Developer mode** (top right).
3. Click **Load unpacked** and pick the `browser-extension` folder inside `~/AgentRoom` (Mac app) or the `extension` folder (Node version).
4. Refresh any open chatgpt.com or claude.ai tabs.

After updating Agent Room, click the reload arrow on "Agent Room bridge" in `chrome://extensions`.

### 4. Desktop apps

Nothing to do. Open the Claude or ChatGPT desktop app and its character walks in.

### Running without the installer (any OS)

```bash
node server.js          # or: npm start
node install-hooks.js   # or: npm run hooks
```

Then open http://127.0.0.1:4777. Desktop app detection runs on macOS and Linux. On Linux, the watcher recognizes Claude, ChatGPT, and Codex processes by process or executable name. Everything else works on Windows too (Windows needs `curl`, which ships with Windows 10 and later).

---

## Configuration

Set these as environment variables. For the login item, add them under an `EnvironmentVariables` dictionary in the plist.

| Variable | Default | Meaning |
| --- | --- | --- |
| `AGENT_ROOM_PORT` | `4777` | Server port. If you change it, run `install-hooks.js` with the same value and update the port in `extension/manifest.json` and `background.js` |
| `AGENT_ROOM_SAMPLE_MS` | `1500` | How often the desktop app watcher samples |
| `AGENT_ROOM_BUSY_CPU` | `10` | CPU points above the resting level that count as busy |
| `AGENT_ROOM_BUSY_MIN` | `8` | Minimum total CPU % to count as busy |
| `AGENT_ROOM_ENTER_MS` | `2000` | How long CPU must stay high before "writing" |
| `AGENT_ROOM_EXIT_MS` | `5000` | How long CPU must stay calm before "done" |
| `AGENT_ROOM_FORCE_APPS` | unset | Set to `1` to run the app watcher on unsupported operating systems (for testing) |
| `AGENT_ROOM_PS` | `/bin/ps` | Alternative `ps` command (for testing) |

Too sensitive (characters type when you're just scrolling)? Raise `AGENT_ROOM_BUSY_CPU` or `AGENT_ROOM_ENTER_MS`. Missing short replies? Lower them.

---

## Privacy and security

- **Local only.** The server listens on `127.0.0.1` and makes no outbound connections. The page loads two Google Fonts, and works offline with fallback fonts.
- **Minimal data.** Claude Code payloads are reduced to tool name, file name and first command word as soon as they arrive. Nothing is written to disk except the server log, which contains the same reduced events.
- **No content reading.** The extension only checks whether a Stop button exists. The desktop watcher only reads process CPU time.
- **No injection from websites.** The server only accepts `application/json` POSTs, which browsers won't send cross-origin without a preflight it never approves.
- **Read-only app watching.** No accessibility permissions, screen recording or code injection.

---

## Limits

- **Desktop apps are a heuristic.** You see "open" and "writing", not which tools they use or what they write. Very short replies (under about 2 seconds) may not register, and heavy scrolling or redraws can occasionally look like work. Claude's desktop app also uses CPU when its Code tab runs Claude Code, so its character may type then too (the Claude Code session also gets its own character through hooks).
- **Browser chats** show thinking and done only, not tool use.
- **Site changes.** The extension finds replies by the Stop button. If ChatGPT or Claude redesign it, the selector in `extension/content.js` needs updating.
- **Chromium only** for the extension. Safari and Firefox aren't supported yet.
- **Mobile apps** can't be tracked.

---

## Troubleshooting

Start with the **Connections** panel in the room. It shows whether the server is running and when it last heard from hooks, the extension and each app.

| Problem | Fix |
| --- | --- |
| Badge says "Server offline" | Run the installer again, or check `~/AgentRoom/server.log`. Test with `curl http://127.0.0.1:4777/health` |
| No Claude Code character | Start a **new** session after installing hooks. Check `~/.claude/settings.json` contains `agent-room`. Press **Send test agent** to test the server side |
| Claude Code hooks "not yet" | Make sure `curl` is on your PATH and the server is on port 4777 |
| Browser extension "not yet" | Load or reload the extension, then refresh the chatgpt.com or claude.ai tab |
| Desktop app shows "closed" while open | Check the app is installed as `Claude.app` / `ChatGPT.app`. Run `ps -axww -o comm= \| grep -E "Claude.app\|ChatGPT.app"` to see what's detected |
| Desktop character never types | Lower `AGENT_ROOM_BUSY_CPU` (try 6). The Connections panel shows "writing" when it's detected |
| Port 4777 already in use | Another copy is running. The installer stops copies started by hand, or change `AGENT_ROOM_PORT` |
| Watch events arrive | `tail -f ~/AgentRoom/server.log` |

---

## Uninstall

Double-click **`Uninstall Agent Room.command`** in `~/AgentRoom`. It stops the server, removes the login item and removes the Claude Code hooks (other hooks are kept). Then delete `~/AgentRoom` and remove "Agent Room bridge" from `chrome://extensions`.

By hand:

```bash
launchctl bootout gui/$(id -u)/com.agentroom.server
rm ~/Library/LaunchAgents/com.agentroom.server.plist
node ~/AgentRoom/install-hooks.js --uninstall
rm -rf ~/AgentRoom
```

---

## Project structure

```
agent-room/
├── server.js                      # Local HTTP + SSE server, event normalization
├── apps.js                        # macOS/Linux desktop app watcher (process + CPU sampling)
├── install-hooks.js               # Adds/removes Claude Code hooks in ~/.claude/settings.json
├── public/
│   └── index.html                 # The room: canvas renderer, characters, pathfinding, UI, demo
├── extension/                     # Chrome extension for chatgpt.com and claude.ai
│   ├── manifest.json
│   ├── content.js                 # Detects streaming replies
│   └── background.js              # Forwards signals to the local server
├── mac/                           # Native macOS app (Swift): build.sh → Agent Room.app + .dmg
│   ├── Sources/main.swift         # Window (WKWebView), menu bar item, first-run setup
│   ├── Sources/Server.swift       # HTTP + SSE server (Network.framework), event normalization
│   ├── Sources/AppWatcher.swift   # Desktop app watcher
│   └── Sources/Hooks.swift        # Claude Code hook installer
├── windows/                       # Native Windows app (Go): build.sh → Agent-Room-Setup.exe
│   ├── main_windows.go            # Window (WebView2), taskbar icon, first-run setup
│   ├── server.go, events.go       # HTTP + SSE server, event normalization
│   ├── watcher.go                 # Desktop app watcher
│   ├── hooks.go                   # Claude Code hook installer
│   └── installer.nsi              # Installer and uninstaller
├── Install Agent Room.command     # macOS one-click installer for the Node version
├── Uninstall Agent Room.command   # macOS uninstaller
├── install-linux.sh               # Linux curl installer for the Node version
└── package.json                   # npm start / npm run hooks / npm run unhooks
```

## Development

- No build step and no dependencies. Edit `public/index.html` and reload the page.
- `AGENT_ROOM_PORT=4790 node server.js` runs a second copy next to the installed one.
- Open `http://127.0.0.1:4777/#demo` to start with simulated agents.
- To exercise the app watcher on any OS, point `AGENT_ROOM_PS` at a script that prints `pid time path` lines and set `AGENT_ROOM_FORCE_APPS=1`.

## License

MIT
