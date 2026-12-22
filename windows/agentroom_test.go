package main

import (
	"bufio"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
	"time"
)

func TestAppFor(t *testing.T) {
	for path, want := range map[string]string{
		`C:\Program Files\WindowsApps\Claude_1.2.3.0_x64__pzs8sxrjxfjjc\app\Claude.exe`:                      "claude",
		`C:\Users\me\AppData\Local\AnthropicClaude\app-0.9.1\claude.exe`:                                     "claude",
		`D:\WindowsApps\Claude_1.2.3.0_x64__pzs8sxrjxfjjc\app\claude.exe`:                                    "claude",
		`C:\Users\me\.local\bin\claude.exe`:                                                                  "",
		`C:\Users\me\AppData\Roaming\npm\node_modules\@anthropic-ai\claude-code\bin\claude.exe`:              "",
		`C:\Users\me\AppData\Roaming\Claude\claude-code\2.1.0\claude.exe`:                                    "",
		`C:\Users\me\AppData\Local\Packages\Claude_pzs8\LocalCache\Roaming\Claude\claude-code\2\claude.exe`:  "",
		`C:\Program Files\WindowsApps\OpenAI.Codex_26.820.9563.0_x64__2p2nqsd0c76g0\app\ChatGPT.exe`:         "chatgpt",
		`C:\Program Files\WindowsApps\OpenAI.ChatGPT-Desktop_1.2_x64__2p2nqsd0c76g0\app\ChatGPT Classic.exe`: "chatgpt",
		`C:\Program Files\WindowsApps\OpenAI.Codex_26.1_x64__2p2nqsd0c76g0\app\Codex.exe`:                    "codex",
		`C:\Program Files\WindowsApps\OpenAI.Codex_26.1_x64__2p2nqsd0c76g0\app\resources\codex.exe`:          "",
		`C:\Users\me\AppData\Roaming\npm\codex.exe`:                                                          "",
		`C:\tools\chatgpt.exe`: "",
	} {
		if got := appFor(path); got != want {
			t.Errorf("appFor(%s) = %q, want %q", path, got, want)
		}
	}
}

func TestWatcher(t *testing.T) {
	var got []string
	w := newWatcher(func(e Event) {
		if e.Kind != "presence" {
			got = append(got, e.Kind)
		}
	})
	now, cpu := 1e6, 0.0
	step := func(n int, load float64) {
		for ; n > 0; n-- {
			now += 1500
			cpu += 1.5 * load
			w.sample(map[string][]proc{"claude": {{id: 1, cpu: cpu}}}, now)
		}
	}
	step(10, 0.01)
	step(6, 0.22)
	step(6, 0.01)
	w.sample(nil, now+1500)
	if s := strings.Join(got, " "); s != "start busy stop end" {
		t.Errorf("events = %q", s)
	}
}

func TestHooks(t *testing.T) {
	file := filepath.Join(t.TempDir(), ".claude", "settings.json")
	if err := updateHooks(file, true); err != nil || !hooksInstalled(file) {
		t.Fatal("fresh install failed", err)
	}
	mine := "\xef\xbb\xbf" + `{"model":"x","big":12345678901234567890,"note":"a && b <c>","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}],"Odd":[]}}`
	os.WriteFile(file, []byte(mine), 0o600)
	for i := 0; i < 2; i++ { // twice must equal once
		if err := updateHooks(file, true); err != nil {
			t.Fatal(err)
		}
	}
	raw, _ := os.ReadFile(file)
	if n := strings.Count(string(raw), hookTag); n != len(hookEvents) {
		t.Errorf("%d hooks, want %d", n, len(hookEvents))
	}
	if err := updateHooks(file, false); err != nil {
		t.Fatal(err)
	}
	raw, _ = os.ReadFile(file)
	var a, b any
	json.Unmarshal(raw, &a)
	json.Unmarshal([]byte(strings.TrimPrefix(mine, "\xef\xbb\xbf")), &b)
	x, _ := json.Marshal(a)
	y, _ := json.Marshal(b)
	if string(x) != string(y) || !strings.Contains(string(raw), "12345678901234567890") || !strings.Contains(string(raw), "a && b <c>") {
		t.Errorf("other settings changed:\n%s", raw)
	}
	for _, bad := range []string{`{"a":1,}`, `[]`, `null`, `{"hooks":[]}`, `{"hooks":{"Stop":"x"}}`} {
		os.WriteFile(file, []byte(bad), 0o600)
		if updateHooks(file, true) == nil {
			t.Errorf("accepted %s", bad)
		}
		if raw, _ := os.ReadFile(file); string(raw) != bad {
			t.Errorf("changed an unreadable file: %s -> %s", bad, raw)
		}
	}
}

func TestServer(t *testing.T) {
	s := newServer([]byte("page"))
	working := -1
	s.onChange = func(n int) { working = n }
	ts := httptest.NewServer(s)
	defer ts.Close()
	post := func(path, kind, body string) int {
		r, err := http.Post(ts.URL+path, kind, strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		r.Body.Close()
		return r.StatusCode
	}
	if c := post("/hook", "application/json", "\xef\xbb\xbf"+`{"hook_event_name":"UserPromptSubmit","session_id":"s","cwd":"C:\\code\\proj","prompt":"secret"}`); c != 204 || working != 1 {
		t.Error("prompt", c, working)
	}
	if c := post("/hook", "text/plain", `{}`); c != 415 {
		t.Error("text/plain gave", c)
	}
	res, err := http.Get(ts.URL + "/events")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	go func() {
		time.Sleep(100 * time.Millisecond)
		post("/hook", "application/json", `{"hook_event_name":"PreToolUse","session_id":"s","cwd":"C:\\code\\proj","tool_name":"Bash","tool_input":{"command":"FOO=1 C:\\bin\\npm.cmd test --token=secret"}}`)
		post("/browser", "application/json", `{"source":"chatgpt","kind":"hello","sid":"t"}`)
		post("/hook", "application/json", `{"hook_event_name":"SessionEnd","session_id":"s"}`)
	}()
	var all strings.Builder
	sc := bufio.NewScanner(res.Body)
	for sc.Scan() {
		all.WriteString(sc.Text() + "\n")
		if strings.Contains(sc.Text(), `"kind":"end"`) {
			break
		}
	}
	out := all.String()
	for _, want := range []string{"event: snapshot", `"project":"proj","kind":"prompt"`, `"tool":"Bash","detail":"npm.cmd"`} {
		if !strings.Contains(out, want) {
			t.Errorf("missing %s in\n%s", want, out)
		}
	}
	if strings.Contains(out, "secret") || strings.Contains(out, "hello") || working != 0 {
		t.Error("leaked or miscounted", working, out)
	}
	req, _ := http.NewRequest("GET", ts.URL+"/status", nil)
	req.Host = "evil.example"
	if r, _ := http.DefaultClient.Do(req); r.StatusCode != 403 {
		t.Error("other host name gave", r.StatusCode)
	}
}

func TestExtension(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "x")
	ext := func(v string) fstest.MapFS {
		return fstest.MapFS{"manifest.json": {Data: []byte(`{"version":"` + v + `"}`)}}
	}
	for _, c := range [][2]string{{"1.2.0", "1.2.0"}, {"1.1.9", "1.2.0"}, {"1.10.0", "1.10.0"}} {
		if err := refreshExtension(ext(c[0]), dir); err != nil {
			t.Fatal(err)
		}
		if raw, _ := os.ReadFile(filepath.Join(dir, "manifest.json")); !strings.Contains(string(raw), c[1]) {
			t.Errorf("after %s: %s", c[0], raw)
		}
	}
}
