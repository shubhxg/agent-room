#!/usr/bin/env bash
# Install Agent Room on Linux. Supports: curl -fsSL .../install-linux.sh | bash
set -eu

REPO="https://github.com/shubhxg/agent-room"
PORT="${AGENT_ROOM_PORT:-4777}"
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/agent-room"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ "$(uname -s)" != Linux ]; then
  echo "This installer supports Linux only." >&2
  exit 1
fi
if ! command -v systemctl >/dev/null 2>&1; then
  echo "This installer requires systemd with user services." >&2
  exit 1
fi
if ! command -v node >/dev/null 2>&1; then
  echo "Node.js 18 or newer is required. Install it with your distribution's package manager, then rerun this installer." >&2
  exit 1
fi
NODE="$(command -v node)"
MAJOR="$("$NODE" -p 'process.versions.node.split(".")[0]')"
if [ "$MAJOR" -lt 18 ]; then
  echo "Node.js 18 or newer is required (found $("$NODE" -v))." >&2
  exit 1
fi
for cmd in curl tar; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Required command not found: $cmd" >&2; exit 1; }
done

echo "Downloading Agent Room..."
curl -fsSL "$REPO/archive/refs/heads/main.tar.gz" -o "$TMP/agent-room.tar.gz"
mkdir "$TMP/source"
tar -xzf "$TMP/agent-room.tar.gz" -C "$TMP/source" --strip-components=1

mkdir -p "$DEST" "$UNIT_DIR"
for item in server.js apps.js install-hooks.js package.json public extension; do
  rm -rf "$DEST/$item"
  cp -R "$TMP/source/$item" "$DEST/"
done

cat > "$UNIT_DIR/agent-room.service" <<UNIT
[Unit]
Description=Agent Room local server
After=network.target

[Service]
Type=simple
WorkingDirectory=$DEST
ExecStart="$NODE" "$DEST/server.js"
Restart=on-failure
RestartSec=5
Environment=AGENT_ROOM_PORT=$PORT

[Install]
WantedBy=default.target
UNIT

if ! systemctl --user daemon-reload; then
  echo "Could not configure the systemd user service. Make sure a user session is active." >&2
  exit 1
fi
systemctl --user enable --now agent-room.service
systemctl --user restart agent-room.service
"$NODE" "$DEST/install-hooks.js"

echo "Agent Room is installed at $DEST and will start at login."
echo "Open http://127.0.0.1:$PORT in your browser."
if command -v xdg-open >/dev/null 2>&1; then
  xdg-open "http://127.0.0.1:$PORT" >/dev/null 2>&1 || true
fi
echo "To uninstall: systemctl --user disable --now agent-room.service; rm -f '$UNIT_DIR/agent-room.service'; rm -rf '$DEST'"
