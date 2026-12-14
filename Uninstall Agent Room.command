#!/bin/bash
# Removes the Agent Room login item and Claude Code hooks. Your files in ~/AgentRoom stay until you delete the folder.
LABEL="com.agentroom.server"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DIR="$(cd "$(dirname "$0")" && pwd)"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || launchctl unload -w "$PLIST" 2>/dev/null
rm -f "$PLIST"
echo "Stopped Agent Room and removed it from login items."
NODE="$(command -v node || ls /opt/homebrew/bin/node /usr/local/bin/node 2>/dev/null | head -1)"
[ -n "$NODE" ] && "$NODE" "$DIR/install-hooks.js" --uninstall
echo
echo "Done. You can now delete the $DIR folder and remove the extension from chrome://extensions."
read -n 1 -s -r -p "Press any key to close."
