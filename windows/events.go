package main

import (
	"net/url"
	"regexp"
	"strings"
	"time"
)

// Event is the room's small event format. Prompts, code and replies never get this far.
type Event struct {
	Sid     string  `json:"sid"`
	Source  string  `json:"source"`
	Project string  `json:"project,omitempty"`
	Kind    string  `json:"kind"`
	Tool    string  `json:"tool,omitempty"`
	Detail  string  `json:"detail,omitempty"`
	Ts      float64 `json:"ts"`
}

var hookKinds = map[string]string{
	"SessionStart": "start", "UserPromptSubmit": "prompt", "PreToolUse": "tool", "PostToolUse": "toolDone",
	"Notification": "notify", "Stop": "stop", "SubagentStop": "subStop", "SessionEnd": "end", "PreCompact": "compact",
}

var (
	browserSources = map[string]bool{"chatgpt": true, "claude-web": true}
	browserKinds   = map[string]bool{"prompt": true, "stop": true, "presence": true, "end": true, "hello": true}
	envPrefix      = regexp.MustCompile(`^\w+=`)
)

func nowMs() float64 { return float64(time.Now().UnixMilli()) }

func clip(s string, n int) string {
	r := []rune(s)
	if len(r) > n {
		return string(r[:n])
	}
	return s
}

func baseName(p string) string {
	parts := strings.FieldsFunc(p, func(r rune) bool { return r == '/' || r == '\\' })
	if len(parts) == 0 {
		return ""
	}
	return parts[len(parts)-1]
}

func str(m map[string]any, key string) string { s, _ := m[key].(string); return s }

// fromClaudeCode turns a Claude Code hook payload into an event, or nil if the room doesn't need it.
func fromClaudeCode(p map[string]any) *Event {
	kind, session := hookKinds[str(p, "hook_event_name")], str(p, "session_id")
	if kind == "" || session == "" {
		return nil
	}
	// Idle reminders ("waiting for your input") are not permission requests.
	if kind == "notify" && strings.Contains(strings.ToLower(str(p, "message")), "waiting for your input") {
		return nil
	}
	ev := &Event{Sid: "cc-" + clip(session, 64), Source: "claude-code", Project: clip(baseName(str(p, "cwd")), 30), Kind: kind, Ts: nowMs()}
	if tool := str(p, "tool_name"); tool != "" {
		ev.Tool = clip(tool, 60)
		if kind == "tool" {
			input, _ := p["tool_input"].(map[string]any)
			ev.Detail = detailFor(tool, input)
		}
	}
	return ev
}

// detailFor keeps a file name, the first word of a command, or a host name. Nothing else.
func detailFor(tool string, input map[string]any) string {
	for _, key := range []string{"file_path", "notebook_path", "path"} {
		if f := str(input, key); f != "" {
			return clip(baseName(f), 40)
		}
	}
	switch tool {
	case "Bash", "PowerShell":
		for _, w := range strings.Fields(str(input, "command")) {
			if !envPrefix.MatchString(w) {
				return clip(baseName(w), 20)
			}
		}
	case "WebFetch":
		if u, err := url.Parse(str(input, "url")); err == nil {
			return u.Hostname()
		}
	}
	return ""
}

func fromBrowser(p map[string]any) *Event {
	source, kind, sid := str(p, "source"), str(p, "kind"), str(p, "sid")
	if !browserSources[source] || !browserKinds[kind] || sid == "" {
		return nil
	}
	return &Event{Sid: source + "-" + clip(sid, 40), Source: source, Kind: kind, Ts: nowMs()}
}
