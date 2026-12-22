// Agent Room for Windows: the same server, app watcher and room as the Mac app, in one window with a tray icon.
package main

import (
	"embed"
	"fmt"
	"io/fs"
	"log"
	"os"
	"path/filepath"
	"runtime"
	"sync/atomic"
	"time"
	"unsafe"

	"github.com/wailsapp/go-webview2/pkg/edge"
	"github.com/wailsapp/go-webview2/webviewloader"
	"golang.org/x/sys/windows"
)

//go:embed assets
var assets embed.FS

const (
	className  = "AgentRoomWindow"
	msgTray    = wmApp + 1 // something happened on the tray icon
	msgShow    = wmApp + 2 // a second copy was started: show this one
	msgQuit    = wmApp + 3 // the installer or uninstaller needs the app closed
	msgCount   = wmApp + 4 // the number of working agents changed
	background = 0x30181b  // #1b1830 as Windows writes colors
)

type app struct {
	exe, dataDir     string
	hwnd             uintptr
	icon, smallIcon  windows.Handle
	view             *edge.Chromium
	opening          bool // the web view is being created
	useBrowser       bool // no web view on this PC: open the room in the default browser
	working          atomic.Int32
	taskbarRestarted uint32
}

var a app

func main() {
	runtime.LockOSThread() // windows belong to the thread that made them
	a.exe, _ = os.Executable()
	local, err := os.UserCacheDir() // %LOCALAPPDATA%
	if err != nil {
		local = os.TempDir()
	}
	a.dataDir = filepath.Join(local, "Agent Room")
	os.MkdirAll(a.dataDir, 0o755)

	hidden := false
	for _, arg := range os.Args[1:] {
		switch arg {
		case "--background":
			hidden = true
		case "--browser":
			a.useBrowser = true
		case "--quit":
			quitRunningCopy()
			return
		case "--uninstall":
			quitRunningCopy()
			updateHooks(settingsFile(), false)
			setStartAtLogin(false, "")
			return
		}
	}
	if !firstCopy() {
		showRunningCopy(hidden)
		return
	}
	openLog()
	log.Println("Agent Room starting")
	pSetAppID.Call(uintptr(unsafe.Pointer(utf16("AgentRoom.App"))))
	windows.CoInitializeEx(0, windows.COINIT_APARTMENTTHREADED)

	page, _ := assets.ReadFile("assets/index.html")
	server := newServer(page)
	watch := newWatcher(server.publish)
	server.appStatus = watch.status
	if err := createWindow(); err != nil {
		log.Println("Could not create the window:", err)
		return
	}
	server.onChange = func(n int) {
		if a.working.Swap(int32(n)) != int32(n) {
			pPostMessage.Call(a.hwnd, msgCount, 0, 0)
		}
	}
	go server.run()
	go watch.run()
	addTrayIcon()
	firstRun()
	if !hidden {
		showRoom()
	}

	var m message
	for {
		if r, _, _ := pGetMessage.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0); int32(r) <= 0 {
			break
		}
		pTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
		pDispatchMessage.Call(uintptr(unsafe.Pointer(&m)))
	}
	log.Println("Agent Room closed")
}

// --- One copy at a time ---

var mutexHandle windows.Handle

func firstCopy() bool {
	h, err := windows.CreateMutex(nil, false, utf16(`Local\AgentRoomApp`))
	mutexHandle = h // held until the app exits
	return err != windows.ERROR_ALREADY_EXISTS
}

func findRunningCopy() uintptr {
	h, _, _ := pFindWindow.Call(uintptr(unsafe.Pointer(utf16(className))), 0)
	return h
}

func showRunningCopy(hidden bool) {
	for i := 0; i < 20 && !hidden; i++ { // it may still be starting
		if h := findRunningCopy(); h != 0 {
			pAllowSetForeground.Call(^uintptr(0))
			pPostMessage.Call(h, msgShow, 0, 0)
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func quitRunningCopy() {
	h := findRunningCopy()
	if h == 0 {
		return
	}
	var pid uint32
	windows.GetWindowThreadProcessId(windows.HWND(h), &pid)
	p, err := windows.OpenProcess(windows.SYNCHRONIZE, false, pid)
	pPostMessage.Call(h, msgQuit, 0, 0)
	if err == nil {
		windows.WaitForSingleObject(p, 10000)
		windows.CloseHandle(p)
	}
}

// --- First run ---

// firstRun connects Claude Code and turns on start at login, once. After that both are the user's choice.
func firstRun() {
	if !hasFlag("SetupDone") {
		if err := updateHooks(settingsFile(), true); err != nil {
			log.Println("Hook install failed:", err)
		} else {
			log.Println("Claude Code hooks installed")
		}
		if err := setStartAtLogin(true, a.exe); err != nil {
			log.Println("Could not turn on start at login:", err)
		}
		setFlag("SetupDone")
	} else if startsAtLogin() {
		setStartAtLogin(true, a.exe) // the app may have moved
	}
	if err := refreshExtension(bundledExtension(), extensionFolder()); err != nil {
		log.Println("Could not copy the browser extension:", err)
	}
}

func bundledExtension() fs.FS { f, _ := fs.Sub(assets, "assets/extension"); return f }

func logFile() string { return filepath.Join(a.dataDir, "Agent Room.log") }

func openLog() {
	if info, err := os.Stat(logFile()); err == nil && info.Size() > 2_000_000 {
		os.Remove(logFile())
	}
	if f, err := os.OpenFile(logFile(), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600); err == nil {
		log.SetOutput(f)
		windows.SetStdHandle(windows.STD_ERROR_HANDLE, windows.Handle(f.Fd())) // so a crash is logged too
		os.Stderr = f
	}
}

// --- Window ---

func createWindow() error {
	var module windows.Handle
	if err := windows.GetModuleHandleEx(0, nil, &module); err != nil {
		return err
	}
	loadIcon := func(size int32) windows.Handle {
		h, _, _ := pLoadImage.Call(uintptr(module), uintptr(unsafe.Pointer(utf16("APP"))), imageIcon, uintptr(size), uintptr(size), 0)
		return windows.Handle(h)
	}
	a.icon, a.smallIcon = loadIcon(metric(smCxIcon)), loadIcon(metric(smCxSmIcon))
	cursor, _, _ := pLoadCursor.Call(0, idcArrow)
	brush, _, _ := pCreateSolidBrush.Call(background)
	class := wndClassEx{
		WndProc: windows.NewCallback(windowProc), Instance: module, Icon: a.icon, IconSm: a.smallIcon,
		Cursor: windows.Handle(cursor), Background: windows.Handle(brush), ClassName: utf16(className),
	}
	class.Size = uint32(unsafe.Sizeof(class))
	if r, _, err := pRegisterClassEx.Call(uintptr(unsafe.Pointer(&class))); r == 0 {
		return err
	}
	r, _, _ := pRegisterWindowMessage.Call(uintptr(unsafe.Pointer(utf16("TaskbarCreated"))))
	a.taskbarRestarted = uint32(r)

	dpi, _, _ := pGetDpiForSystem.Call()
	var area rect // the screen without the taskbar
	pSystemParametersInfo.Call(spiGetWorkArea, 0, uintptr(unsafe.Pointer(&area)), 0)
	sw, sh := area.Right-area.Left, area.Bottom-area.Top
	w, h := min(1280*int32(dpi)/96, sw*9/10), min(820*int32(dpi)/96, sh*9/10)
	hwnd, _, err := pCreateWindowEx.Call(0, uintptr(unsafe.Pointer(utf16(className))), uintptr(unsafe.Pointer(utf16("Agent Room"))), wsOverlappedWin,
		uintptr(area.Left+(sw-w)/2), uintptr(area.Top+(sh-h)/2), uintptr(w), uintptr(h), 0, 0, uintptr(module), 0)
	if hwnd == 0 {
		return err
	}
	a.hwnd = hwnd
	dark, caption := uint32(1), uint32(background)
	pDwmSetAttribute.Call(hwnd, dwmDarkTitleBar, uintptr(unsafe.Pointer(&dark)), 4)
	pDwmSetAttribute.Call(hwnd, dwmCaptionColor, uintptr(unsafe.Pointer(&caption)), 4) // Windows 11 only, ignored before
	restorePlacement()
	return nil
}

func restorePlacement() {
	var p windowPlacement
	saved := loadBytes("Window")
	if len(saved) != int(unsafe.Sizeof(p)) {
		return
	}
	copy(unsafe.Slice((*byte)(unsafe.Pointer(&p)), len(saved)), saved)
	p.Length, p.ShowCmd = uint32(len(saved)), swHide
	pSetWindowPlacement.Call(a.hwnd, uintptr(unsafe.Pointer(&p))) // Windows moves it back on screen if a monitor is gone
}

func savePlacement() {
	p := windowPlacement{}
	p.Length = uint32(unsafe.Sizeof(p))
	if ok, _, _ := pGetWindowPlacement.Call(a.hwnd, uintptr(unsafe.Pointer(&p))); ok != 0 {
		saveBytes("Window", unsafe.Slice((*byte)(unsafe.Pointer(&p)), int(p.Length)))
	}
}

func showRoom() {
	if a.useBrowser {
		openWithShell(roomURL, "")
		return
	}
	p := windowPlacement{Length: uint32(unsafe.Sizeof(windowPlacement{}))}
	pGetWindowPlacement.Call(a.hwnd, uintptr(unsafe.Pointer(&p)))
	cmd := uintptr(swShow)
	if p.ShowCmd == swShowMinimized {
		cmd = swRestore
	}
	pShowWindow.Call(a.hwnd, cmd)
	pSetForegroundWindow.Call(a.hwnd)
	if a.view != nil {
		a.view.Show()
	} else if !a.opening {
		openWebView()
	}
}

func hideRoom() {
	savePlacement()
	pShowWindow.Call(a.hwnd, swHide)
	if a.view != nil {
		a.view.Hide() // stops drawing while nobody is looking
	}
	if !hasFlag("ToldAboutTray") {
		setFlag("ToldAboutTray")
		balloon("Agent Room is still running", "Click its icon here to open the room again. Right-click it to quit.")
	}
}

func openWebView() {
	if v, err := webviewloader.GetAvailableCoreWebView2BrowserVersionString(""); err != nil || v == "" {
		log.Println("WebView2 isn't installed, opening the room in the browser instead")
		a.useBrowser = true
		pShowWindow.Call(a.hwnd, swHide)
		showRoom()
		return
	}
	a.opening = true
	defer func() { a.opening = false }()
	v := edge.NewChromium()
	v.DataPath = filepath.Join(a.dataDir, "WebView2")
	// The library exits the app after calling this, so carry on in the browser with a new copy.
	v.SetErrorCallback(func(err error) {
		log.Println("Web view failed, switching to the browser:", err)
		if a.useBrowser {
			return
		}
		a.useBrowser = true
		removeTrayIcon()
		windows.CloseHandle(mutexHandle)
		openWithShell(a.exe, "--browser")
	})
	v.NavigationCompletedCallback = func(_ *edge.ICoreWebView2, args *edge.ICoreWebView2NavigationCompletedEventArgs) {
		log.Println("Room loaded")
	}
	v.Embed(a.hwnd)
	if c := v.GetController(); c == nil {
		return // the app was asked to quit while the web view was starting
	} else if c3 := c.GetICoreWebView2Controller3(); c3 != nil {
		c3.PutShouldDetectMonitorScaleChanges(true) // follow the display's scale setting
	}
	if s, err := v.GetSettings(); err == nil {
		s.PutAreDevToolsEnabled(false)
		s.PutIsStatusBarEnabled(false)
	}
	v.SetBackgroundColour(0x1b, 0x18, 0x30, 0xff)
	a.view = v
	v.Resize()
	v.Navigate(roomURL)
	v.Focus()
}

func windowProc(hwnd, msg, wParam, lParam uintptr) uintptr {
	switch uint32(msg) {
	case wmSize:
		if a.view != nil && wParam != 1 { // 1 = minimized
			a.view.Resize()
		}
		return 0
	case wmMove:
		if a.view != nil {
			a.view.GetController().NotifyParentWindowPositionChanged()
		}
		return 0
	case wmSetFocus:
		if a.view != nil {
			a.view.Focus()
		}
		return 0
	case wmDpiChanged:
		r := *(**rect)(unsafe.Pointer(&lParam)) // Windows passes the address as a plain number
		pSetWindowPos.Call(hwnd, 0, uintptr(r.Left), uintptr(r.Top), uintptr(r.Right-r.Left), uintptr(r.Bottom-r.Top), swpNoZOrderNoActi)
		return 0
	case wmGetMinMaxInfo:
		dpi, _, _ := pGetDpiForWindow.Call(hwnd)
		if dpi != 0 {
			(*(**minMaxInfo)(unsafe.Pointer(&lParam))).MinTrack = point{720 * int32(dpi) / 96, 520 * int32(dpi) / 96}
		}
		return 0
	case wmClose:
		hideRoom()
		return 0
	case wmEndSession:
		if wParam != 0 {
			savePlacement()
		}
		return 0
	case wmDestroy:
		pPostQuitMessage.Call(0)
		return 0
	case msgShow:
		showRoom()
		return 0
	case msgQuit:
		quit()
		return 0
	case msgCount:
		updateTip()
		return 0
	case msgTray:
		switch uint32(lParam) {
		case wmLButtonUp, ninBalloonClick:
			showRoom()
		case wmRButtonUp:
			showMenu()
		}
		return 0
	}
	if a.taskbarRestarted != 0 && uint32(msg) == a.taskbarRestarted {
		addTrayIcon()
		return 0
	}
	r, _, _ := pDefWindowProc.Call(hwnd, msg, wParam, lParam)
	return r
}

func quit() {
	if visible, _, _ := pIsWindowVisible.Call(a.hwnd); visible != 0 {
		savePlacement()
	}
	removeTrayIcon()
	if a.view != nil {
		a.view.ShuttingDown()
	}
	pDestroyWindow.Call(a.hwnd)
}

// --- Tray icon ---

func trayData(flags uint32) *notifyIconData {
	d := &notifyIconData{Hwnd: a.hwnd, ID: 1, Flags: flags, CallbackMessage: msgTray, Icon: a.smallIcon}
	d.Size = uint32(unsafe.Sizeof(*d))
	copyInto(d.Tip[:], "Agent Room · "+countText())
	return d
}

func countText() string {
	switch n := a.working.Load(); n {
	case 0:
		return "No agents working"
	case 1:
		return "1 agent working"
	default:
		return fmt.Sprintf("%d agents working", n)
	}
}

func addTrayIcon() {
	for i := 0; i < 20; i++ { // at login the taskbar may not be ready yet
		if ok, _, _ := pShellNotifyIcon.Call(nimAdd, uintptr(unsafe.Pointer(trayData(nifMessage|nifIcon|nifTip)))); ok != 0 {
			return
		}
		time.Sleep(250 * time.Millisecond)
	}
	log.Println("Could not add the tray icon")
}

func updateTip()      { pShellNotifyIcon.Call(nimModify, uintptr(unsafe.Pointer(trayData(nifTip)))) }
func removeTrayIcon() { pShellNotifyIcon.Call(nimDelete, uintptr(unsafe.Pointer(trayData(0)))) }

func balloon(title, text string) {
	d := trayData(nifInfo)
	copyInto(d.InfoTitle[:], title)
	copyInto(d.Info[:], text)
	pShellNotifyIcon.Call(nimModify, uintptr(unsafe.Pointer(d)))
}

const (
	cmdOpen = iota + 1
	cmdHooks
	cmdLogin
	cmdExtension
	cmdLog
	cmdQuit
)

func showMenu() {
	menu, _, _ := pCreatePopupMenu.Call()
	defer pDestroyMenu.Call(menu)
	add := func(flags, id uintptr, text string) {
		pAppendMenu.Call(menu, flags, id, uintptr(unsafe.Pointer(utf16(text))))
	}
	line := func() { pAppendMenu.Call(menu, mfSeparator, 0, 0) }
	check := func(on bool) uintptr {
		if on {
			return mfString | mfChecked
		}
		return mfString
	}
	add(mfGrayed, 0, countText())
	line()
	add(mfString, cmdOpen, "Open Agent Room")
	pSetMenuDefaultItem.Call(menu, cmdOpen, 0)
	line()
	add(check(hooksInstalled(settingsFile())), cmdHooks, "Track Claude Code")
	add(check(startsAtLogin()), cmdLogin, "Start when I sign in")
	add(mfString, cmdExtension, "Set up browser extension…")
	add(mfString, cmdLog, "Show log")
	line()
	add(mfString, cmdQuit, "Quit Agent Room")

	var at point
	pGetCursorPos.Call(uintptr(unsafe.Pointer(&at)))
	pSetForegroundWindow.Call(a.hwnd) // otherwise the menu won't close when you click away
	choice, _, _ := pTrackPopupMenu.Call(menu, tpmRightButton|tpmReturnCmd, uintptr(at.X), uintptr(at.Y), 0, a.hwnd, 0)
	pPostMessage.Call(a.hwnd, 0, 0, 0)

	switch choice {
	case cmdOpen:
		showRoom()
	case cmdHooks:
		if err := updateHooks(settingsFile(), !hooksInstalled(settingsFile())); err != nil {
			ask(err.Error(), windows.MB_OK|windows.MB_ICONWARNING)
		}
	case cmdLogin:
		if err := setStartAtLogin(!startsAtLogin(), a.exe); err != nil {
			log.Println("Start at login change failed:", err)
		}
	case cmdExtension:
		setUpExtension()
	case cmdLog:
		openWithShell("notepad.exe", `"`+logFile()+`"`)
	case cmdQuit:
		quit()
	}
}

func setUpExtension() {
	if err := refreshExtension(bundledExtension(), extensionFolder()); err != nil {
		log.Println("Could not copy the browser extension:", err)
	}
	openWithShell("explorer.exe", `/select,"`+extensionFolder()+`"`)
	if ask("This optional extension lets the room see ChatGPT and Claude when you use them in Chrome, Edge, Brave or Arc.\n\n"+
		"1. In your browser, open chrome://extensions\n"+
		"2. Turn on Developer mode\n"+
		"3. Click Load unpacked and choose the \"browser-extension\" folder that just opened\n"+
		"4. Refresh any open ChatGPT or Claude tabs\n\n"+
		"Already added it? Click the reload arrow on \"Agent Room bridge\".\n\n"+
		"Copy chrome://extensions so you can paste it in your browser?", windows.MB_YESNO|windows.MB_ICONINFORMATION) == 6 {
		copyToClipboard(a.hwnd, "chrome://extensions")
	}
}

func ask(text string, style uint32) int32 {
	r, _ := windows.MessageBox(windows.HWND(a.hwnd), utf16(text), utf16("Agent Room"), style|windows.MB_SETFOREGROUND)
	return r
}
