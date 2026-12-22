package main

import (
	"strings"
	"unsafe"

	"golang.org/x/sys/windows"
)

// listApps finds the running processes of each watched app with the CPU time they have used.
func listApps() (map[string][]proc, error) {
	snap, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return nil, err
	}
	defer windows.CloseHandle(snap)
	found := map[string][]proc{}
	entry := windows.ProcessEntry32{Size: uint32(unsafe.Sizeof(windows.ProcessEntry32{}))}
	for err = windows.Process32First(snap, &entry); err == nil; err = windows.Process32Next(snap, &entry) {
		// Look at the name first, so other programs are never opened.
		name := strings.ToLower(windows.UTF16ToString(entry.ExeFile[:]))
		if name != "claude.exe" && name != "codex.exe" && !strings.HasPrefix(name, "chatgpt") {
			continue
		}
		if key, p, ok := inspect(entry.ProcessID); ok {
			found[key] = append(found[key], p)
		}
	}
	return found, nil
}

func inspect(pid uint32) (key string, p proc, ok bool) {
	h, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, pid)
	if err != nil {
		return
	}
	defer windows.CloseHandle(h)
	path, err := processPath(h)
	if err != nil {
		return
	}
	if key = appFor(path); key == "" {
		return
	}
	var created, exited, kernel, user windows.Filetime
	if windows.GetProcessTimes(h, &created, &exited, &kernel, &user) != nil {
		return
	}
	ticks := func(f windows.Filetime) uint64 { return uint64(f.HighDateTime)<<32 | uint64(f.LowDateTime) }
	return key, proc{id: ticks(created) ^ uint64(pid)<<40, cpu: float64(ticks(kernel)+ticks(user)) / 1e7}, true
}

func processPath(h windows.Handle) (string, error) {
	buf := make([]uint16, 1024)
	n := uint32(len(buf))
	if err := windows.QueryFullProcessImageName(h, 0, &buf[0], &n); err != nil {
		return "", err
	}
	return windows.UTF16ToString(buf[:n]), nil
}
