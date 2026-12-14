#!/bin/bash
# Agent Room installer for macOS. Double-click to run (or: bash "Install Agent Room.command").
# - copies Agent Room to ~/AgentRoom
# - starts it now and every time you log in (no Terminal needed afterwards)
# - connects Claude Code (adds hooks to ~/.claude/settings.json, with a backup)
set -u
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/AgentRoom"
LABEL="com.agentroom.server"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
PORT=4777

say() { printf "\n\033[1m%s\033[0m\n" "$1"; }
fail() { printf "\n\033[31m%s\033[0m\n\n" "$1"; read -n 1 -s -r -p "Press any key to close."; exit 1; }

say "Installing Agent Room"

# 1. Find Node.js (Terminal and login items don't always share the same PATH)
NODE=""
for c in "$(command -v node 2>/dev/null)" /opt/homebrew/bin/node /usr/local/bin/node $(ls -d "$HOME"/.nvm/versions/node/*/bin/node 2>/dev/null | sort -V | tail -1) "$HOME/.volta/bin/node"; do
  if [ -n "$c" ] && [ -x "$c" ]; then NODE="$c"; break; fi
done
[ -z "$NODE" ] && { open "https://nodejs.org"; fail "Node.js is not installed. Install the LTS version from nodejs.org (opened in your browser), then run this installer again."; }
MAJOR="$("$NODE" -p 'process.versions.node.split(".")[0]')"
[ "$MAJOR" -lt 18 ] && fail "Node.js $("$NODE" -v) is too old. Please install version 18 or newer from nodejs.org."
echo "Using Node.js $("$NODE" -v) at $NODE"

# 2. Copy the app to a fixed place, so the login item keeps working if Downloads is cleaned up
if [ "$SRC" != "$DEST" ]; then
  mkdir -p "$DEST"
  for f in server.js apps.js install-hooks.js package.json README.md public extension "Uninstall Agent Room.command"; do
    [ -e "$SRC/$f" ] && { rm -rf "$DEST/$f"; cp -R "$SRC/$f" "$DEST/"; }
  done
  xattr -dr com.apple.quarantine "$DEST" 2>/dev/null
  chmod +x "$DEST/Uninstall Agent Room.command" 2>/dev/null
fi
echo "Installed to $DEST"

# 3. Stop an Agent Room server started by hand in Terminal (it would hold the port)
for pid in $(lsof -nP -iTCP:$PORT -sTCP:LISTEN -t 2>/dev/null); do
  if ps -p "$pid" -o command= | grep -q "server.js"; then kill "$pid" 2>/dev/null && echo "Stopped the Agent Room you started in Terminal (it now runs on its own)."; fi
done
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
sleep 1

# 4. Login item
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$NODE</string><string>$DEST/server.js</string></array>
  <key>WorkingDirectory</key><string>$DEST</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$DEST/server.log</string>
  <key>StandardErrorPath</key><string>$DEST/server.log</string>
</dict>
</plist>
PL
plutil -lint "$PLIST" >/dev/null || fail "Could not write the login item."
launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || launchctl load -w "$PLIST" 2>/dev/null

# 5. Wait for it to answer
for i in $(seq 1 20); do curl -s -m 1 "http://127.0.0.1:$PORT/health" >/dev/null && break; sleep 0.5; done
curl -s -m 1 "http://127.0.0.1:$PORT/health" >/dev/null || fail "Agent Room did not start. Details are in $DEST/server.log"
echo "Agent Room is running and will start automatically when you log in."

# 6. Claude Code hooks
"$NODE" "$DEST/install-hooks.js" || echo "(Claude Code hooks were not changed.)"

say "All set!"
cat <<MSG
Opening the room now: http://127.0.0.1:$PORT

  - Claude and ChatGPT desktop apps: appear on their own when you open them.
  - Claude Code: start a new session and it walks in.
  - ChatGPT / Claude in Chrome: in chrome://extensions, click the reload
    arrow on "Agent Room bridge" (or Load unpacked: $DEST/extension).

To remove everything later, double-click "Uninstall Agent Room.command" in $DEST.
MSG
open "http://127.0.0.1:$PORT"
echo
read -n 1 -s -r -p "Press any key to close this window."
