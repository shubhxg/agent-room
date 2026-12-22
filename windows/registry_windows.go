package main

import (
	"golang.org/x/sys/windows/registry"
)

const (
	appKey = `Software\Agent Room`
	runKey = `Software\Microsoft\Windows\CurrentVersion\Run`
)

func setFlag(name string) {
	if k, _, err := registry.CreateKey(registry.CURRENT_USER, appKey, registry.SET_VALUE); err == nil {
		defer k.Close()
		k.SetDWordValue(name, 1)
	}
}

func hasFlag(name string) bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, appKey, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	v, _, err := k.GetIntegerValue(name)
	return err == nil && v != 0
}

func saveBytes(name string, b []byte) {
	if k, _, err := registry.CreateKey(registry.CURRENT_USER, appKey, registry.SET_VALUE); err == nil {
		defer k.Close()
		k.SetBinaryValue(name, b)
	}
}

func loadBytes(name string) []byte {
	k, err := registry.OpenKey(registry.CURRENT_USER, appKey, registry.QUERY_VALUE)
	if err != nil {
		return nil
	}
	defer k.Close()
	b, _, _ := k.GetBinaryValue(name)
	return b
}

func startsAtLogin() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	_, _, err = k.GetStringValue("Agent Room")
	return err == nil
}

func setStartAtLogin(on bool, exe string) error {
	k, _, err := registry.CreateKey(registry.CURRENT_USER, runKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer k.Close()
	if on {
		return k.SetStringValue("Agent Room", `"`+exe+`" --background`)
	}
	if err = k.DeleteValue("Agent Room"); err == registry.ErrNotExist {
		return nil
	}
	return err
}
