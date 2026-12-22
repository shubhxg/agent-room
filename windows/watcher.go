package main

import (
	"math"
	"strings"
	"sync"
	"time"
)

// Watches the Claude, ChatGPT and Codex desktop apps through their processes, like the Mac app:
//   - app open / closed      -> the character walks in / leaves
//   - CPU clearly above rest -> the character is busy writing a reply
// Only process CPU time is read. Nothing inside the apps is touched.

const (
	sampleEvery = 1500 * time.Millisecond
	busyOver    = 10.0   // CPU points above the app's resting level
	busyMin     = 8.0    // and at least this much CPU in total
	enterMs     = 2000.0 // sustained work before typing starts
	exitMs      = 5000.0 // sustained calm before it counts as finished
	presenceMs  = 30000.0
)

type watchedApp struct{ key, sid, source string }

var apps = []watchedApp{
	{"claude", "claude-desktop-app", "claude-desktop"},
	{"chatgpt", "chatgpt-desktop-app", "chatgpt-desktop"},
	{"codex", "codex-desktop-app", "codex-desktop"},
}

// appFor names the desktop app a program path belongs to, or "".
// It goes by folder as well as file name, because the Claude Code and Codex command line
// tools are also called claude.exe and codex.exe and must not count as the desktop apps.
func appFor(path string) string {
	p := strings.ToLower(path)
	dir, exe := "", p
	if i := strings.LastIndexByte(p, '\\'); i >= 0 {
		dir, exe = p[:i], p[i+1:]
	}
	store := strings.Contains(dir, `\windowsapps\`) && !strings.Contains(dir, `\resources`)
	switch {
	case exe == "claude.exe" && (store && strings.Contains(dir, `\windowsapps\claude_`) || strings.Contains(dir, `\anthropicclaude`)) && !strings.Contains(dir, `\resources`):
		return "claude"
	case store && strings.Contains(dir, `\windowsapps\openai.`) && strings.HasPrefix(exe, "chatgpt"):
		return "chatgpt"
	case store && strings.Contains(dir, `\windowsapps\openai.codex`) && exe == "codex.exe":
		return "codex"
	}
	return ""
}

type proc struct {
	id  uint64  // changes when Windows reuses a process id
	cpu float64 // seconds used so far
}

type appState struct {
	running, busy    bool
	cpu, base        float64
	hasBase          bool
	hiSince, loSince float64
	prev             map[uint64]float64
	prevAt, presence float64
}

type watcher struct {
	mu     sync.Mutex
	states map[string]*appState
	emit   func(Event)
}

func newWatcher(emit func(Event)) *watcher {
	w := &watcher{states: map[string]*appState{}, emit: emit}
	for _, a := range apps {
		w.states[a.key] = &appState{}
	}
	return w
}

func (w *watcher) run() {
	for {
		if found, err := listApps(); err == nil { // keep the last state if Windows can't list processes
			w.sample(found, nowMs())
		}
		time.Sleep(sampleEvery)
	}
}

func (w *watcher) status() any {
	w.mu.Lock()
	defer w.mu.Unlock()
	out := map[string]any{}
	for key, s := range w.states {
		var rest any
		if s.hasBase {
			rest = math.Round(s.base)
		}
		out[key] = map[string]any{"running": s.running, "busy": s.busy, "cpu": math.Round(s.cpu), "rest": rest}
	}
	return out
}

func (w *watcher) sample(found map[string][]proc, now float64) {
	w.mu.Lock()
	var events []Event
	for _, app := range apps {
		s := w.states[app.key]
		send := func(kind string) {
			events = append(events, Event{Sid: app.sid, Source: app.source, Kind: kind, Ts: now})
		}
		procs := found[app.key]
		if len(procs) == 0 {
			if s.busy {
				send("stop")
			}
			if s.running {
				send("end")
			}
			*s = appState{}
			continue
		}
		if !s.running {
			s.running, s.presence = true, now
			send("start")
		}
		cur := map[uint64]float64{}
		used := 0.0
		for _, p := range procs {
			cur[p.id] = p.cpu
			// Only count processes seen in both samples, so helpers starting or quitting never look like spikes.
			if before, ok := s.prev[p.id]; ok {
				used += math.Max(0, p.cpu-before)
			}
		}
		if s.prev != nil && now > s.prevAt {
			s.cpu = used / ((now - s.prevAt) / 1000) * 100
			if !s.hasBase {
				s.base, s.hasBase = s.cpu, true
			}
			busyNow := s.cpu >= math.Max(busyMin, s.base+busyOver)
			calmNow := s.cpu < math.Max(busyMin*0.6, s.base+busyOver/2)
			switch {
			case !s.busy && !busyNow:
				s.hiSince = 0
				s.base = s.base*0.9 + s.cpu*0.1 // learn the resting level only while calm
			case !s.busy:
				if s.hiSince == 0 {
					s.hiSince = s.prevAt
				}
				if now-s.hiSince >= enterMs {
					s.busy, s.loSince = true, 0
					send("busy")
				}
			case !calmNow:
				s.loSince = 0
			default:
				if s.loSince == 0 {
					s.loSince = s.prevAt
				}
				if now-s.loSince >= exitMs {
					s.busy, s.hiSince = false, 0
					send("stop")
				}
			}
		}
		s.prev, s.prevAt = cur, now
		if now-s.presence >= presenceMs {
			s.presence = now
			send("presence")
		}
	}
	w.mu.Unlock()
	for _, ev := range events {
		w.emit(ev)
	}
}
