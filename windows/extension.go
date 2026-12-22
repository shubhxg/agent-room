package main

import (
	"encoding/json"
	"io/fs"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

func extensionFolder() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "AgentRoom", "browser-extension")
}

// refreshExtension keeps a copy of the browser extension where the browser loads it from. It only
// replaces an older version, so a loaded extension is never pulled out from under the browser.
func refreshExtension(src fs.FS, dir string) error {
	bundled, have := extensionVersion(src), extensionVersion(os.DirFS(dir))
	if have != nil && !newer(bundled, have) {
		return nil
	}
	return fs.WalkDir(src, ".", func(name string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		to := filepath.Join(dir, filepath.FromSlash(name))
		if d.IsDir() {
			return os.MkdirAll(to, 0o755)
		}
		data, err := fs.ReadFile(src, name)
		if err != nil {
			return err
		}
		return os.WriteFile(to, data, 0o644)
	})
}

func extensionVersion(dir fs.FS) []int {
	raw, err := fs.ReadFile(dir, "manifest.json")
	var m struct{ Version string }
	if err != nil || json.Unmarshal(raw, &m) != nil || m.Version == "" {
		return nil
	}
	var v []int
	for _, part := range strings.Split(m.Version, ".") {
		n, _ := strconv.Atoi(part)
		v = append(v, n)
	}
	return v
}

func newer(a, b []int) bool {
	for i := 0; i < len(a) || i < len(b); i++ {
		x, y := 0, 0
		if i < len(a) {
			x = a[i]
		}
		if i < len(b) {
			y = b[i]
		}
		if x != y {
			return x > y
		}
	}
	return false
}
