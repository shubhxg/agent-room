//go:build !windows

package main

// Lets the platform-independent tests run on the Linux or macOS machine that builds the app.
func listApps() (map[string][]proc, error) { return nil, nil }

func main() {}
