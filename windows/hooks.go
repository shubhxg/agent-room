package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
)

// Claude Code hooks in %USERPROFILE%\.claude\settings.json, tagged the same way as install-hooks.js.
//
// Claude Code runs hooks in Git Bash, or in PowerShell when Git Bash isn't installed, so this one
// line has to be valid in both. It always exits 0, so Claude Code never notices when the room is
// closed. Windows takes about 2 seconds to report a closed local port, hence the short connect limit.
const (
	hookTag     = "# agent-room"
	hookCommand = `curl.exe -s --noproxy "*" --connect-timeout 0.2 -m 1 -X POST -H "Content-Type: application/json" --data-binary "@-" http://127.0.0.1:4777/hook; exit 0 ` + hookTag
)

var hookEvents = []string{"SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "Stop", "SubagentStop", "PreCompact", "SessionEnd"}

func settingsFile() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".claude", "settings.json")
}

func hooksInstalled(file string) bool {
	raw, err := os.ReadFile(file)
	return err == nil && bytes.Contains(raw, []byte(hookTag))
}

// updateHooks adds or removes the Agent Room hooks. Every other setting and hook is kept.
func updateHooks(file string, add bool) error {
	settings := map[string]any{}
	raw, err := os.ReadFile(file)
	switch {
	case err == nil:
		text := bytes.TrimSpace(bytes.TrimPrefix(raw, []byte("\xef\xbb\xbf"))) // Notepad may add a BOM
		if len(text) > 0 {
			d := json.NewDecoder(bytes.NewReader(text))
			d.UseNumber()
			if d.Decode(&settings) != nil || settings == nil || d.More() {
				return errors.New("Your Claude Code settings file isn't valid JSON, so it was left unchanged.\n\n" + file)
			}
		}
	case !errors.Is(err, os.ErrNotExist):
		return err
	case !add:
		return nil
	}

	hooks, isMap := settings["hooks"].(map[string]any)
	if !isMap {
		if settings["hooks"] != nil {
			return errors.New("The hooks in your Claude Code settings file have an unexpected format, so it was left unchanged.\n\n" + file)
		}
		hooks = map[string]any{}
	}
	// Drop earlier Agent Room entries first, so running this twice is safe.
	for event, value := range hooks {
		groups, ok := value.([]any)
		if !ok {
			continue
		}
		kept := []any{}
		for _, g := range groups {
			group, ok := g.(map[string]any)
			list, isList := group["hooks"].([]any)
			if !ok || !isList {
				kept = append(kept, g)
				continue
			}
			mine, others := 0, []any{}
			for _, h := range list {
				m, _ := h.(map[string]any)
				if strings.Contains(str(m, "command"), hookTag) {
					mine++
				} else {
					others = append(others, h)
				}
			}
			if mine > 0 && len(others) == 0 {
				continue
			}
			group["hooks"] = others
			kept = append(kept, group)
		}
		if len(kept) == 0 && len(groups) > 0 {
			delete(hooks, event)
		} else {
			hooks[event] = kept
		}
	}
	if add {
		for _, event := range hookEvents {
			group := map[string]any{"hooks": []any{map[string]any{"type": "command", "command": hookCommand, "timeout": 5}}}
			if event == "PreToolUse" || event == "PostToolUse" {
				group["matcher"] = "*"
			}
			list, ok := hooks[event].([]any)
			if !ok && hooks[event] != nil {
				return errors.New("The hooks in your Claude Code settings file have an unexpected format, so it was left unchanged.\n\n" + file)
			}
			hooks[event] = append(list, group)
		}
	}
	if len(hooks) == 0 {
		delete(settings, "hooks")
	} else {
		settings["hooks"] = hooks
	}

	var out bytes.Buffer
	e := json.NewEncoder(&out)
	e.SetEscapeHTML(false)
	e.SetIndent("", "  ")
	if err := e.Encode(settings); err != nil {
		return err
	}
	if raw != nil {
		if err := os.WriteFile(file+".agent-room-backup", raw, 0o600); err != nil {
			return err
		}
	} else if err := os.MkdirAll(filepath.Dir(file), 0o755); err != nil {
		return err
	}
	return os.WriteFile(file, out.Bytes(), 0o600)
}
