package main

import (
	"unsafe"

	"golang.org/x/sys/windows"
)

// The few Windows calls that golang.org/x/sys doesn't cover. Pointers must be converted to uintptr
// inside the Call itself: that is what makes Go keep them alive and in place during the call.
var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	shell32  = windows.NewLazySystemDLL("shell32.dll")
	dwmapi   = windows.NewLazySystemDLL("dwmapi.dll")
	gdi32    = windows.NewLazySystemDLL("gdi32.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")

	pRegisterClassEx       = user32.NewProc("RegisterClassExW")
	pCreateWindowEx        = user32.NewProc("CreateWindowExW")
	pDefWindowProc         = user32.NewProc("DefWindowProcW")
	pDestroyWindow         = user32.NewProc("DestroyWindow")
	pShowWindow            = user32.NewProc("ShowWindow")
	pIsWindowVisible       = user32.NewProc("IsWindowVisible")
	pSetForegroundWindow   = user32.NewProc("SetForegroundWindow")
	pAllowSetForeground    = user32.NewProc("AllowSetForegroundWindow")
	pGetMessage            = user32.NewProc("GetMessageW")
	pTranslateMessage      = user32.NewProc("TranslateMessage")
	pDispatchMessage       = user32.NewProc("DispatchMessageW")
	pPostMessage           = user32.NewProc("PostMessageW")
	pPostQuitMessage       = user32.NewProc("PostQuitMessage")
	pFindWindow            = user32.NewProc("FindWindowW")
	pRegisterWindowMessage = user32.NewProc("RegisterWindowMessageW")
	pLoadCursor            = user32.NewProc("LoadCursorW")
	pLoadImage             = user32.NewProc("LoadImageW")
	pCreatePopupMenu       = user32.NewProc("CreatePopupMenu")
	pAppendMenu            = user32.NewProc("AppendMenuW")
	pSetMenuDefaultItem    = user32.NewProc("SetMenuDefaultItem")
	pTrackPopupMenu        = user32.NewProc("TrackPopupMenu")
	pDestroyMenu           = user32.NewProc("DestroyMenu")
	pGetCursorPos          = user32.NewProc("GetCursorPos")
	pGetSystemMetrics      = user32.NewProc("GetSystemMetrics")
	pGetDpiForSystem       = user32.NewProc("GetDpiForSystem")
	pGetDpiForWindow       = user32.NewProc("GetDpiForWindow")
	pSetWindowPos          = user32.NewProc("SetWindowPos")
	pGetWindowPlacement    = user32.NewProc("GetWindowPlacement")
	pSetWindowPlacement    = user32.NewProc("SetWindowPlacement")
	pSystemParametersInfo  = user32.NewProc("SystemParametersInfoW")
	pOpenClipboard         = user32.NewProc("OpenClipboard")
	pEmptyClipboard        = user32.NewProc("EmptyClipboard")
	pSetClipboardData      = user32.NewProc("SetClipboardData")
	pCloseClipboard        = user32.NewProc("CloseClipboard")
	pShellNotifyIcon       = shell32.NewProc("Shell_NotifyIconW")
	pSetAppID              = shell32.NewProc("SetCurrentProcessExplicitAppUserModelID")
	pDwmSetAttribute       = dwmapi.NewProc("DwmSetWindowAttribute")
	pCreateSolidBrush      = gdi32.NewProc("CreateSolidBrush")
	pGlobalAlloc           = kernel32.NewProc("GlobalAlloc")
	pGlobalLock            = kernel32.NewProc("GlobalLock")
	pGlobalUnlock          = kernel32.NewProc("GlobalUnlock")
	pRtlMoveMemory         = kernel32.NewProc("RtlMoveMemory")
)

const (
	wmDestroy         = 0x0002
	wmSize            = 0x0005
	wmSetFocus        = 0x0007
	wmClose           = 0x0010
	wmEndSession      = 0x0016
	wmGetMinMaxInfo   = 0x0024
	wmContextMenu     = 0x007B
	wmLButtonDblClk   = 0x0203
	wmLButtonUp       = 0x0202
	wmRButtonUp       = 0x0205
	wmMove            = 0x0003
	wmDpiChanged      = 0x02E0
	wmApp             = 0x8000
	ninBalloonClick   = 0x0405
	wsOverlappedWin   = 0x00CF0000
	swHide            = 0
	swShowNormal      = 1
	swShowMinimized   = 2
	swShow            = 5
	swRestore         = 9
	mfString          = 0x0000
	mfGrayed          = 0x0001
	mfChecked         = 0x0008
	mfSeparator       = 0x0800
	tpmRightButton    = 0x0002
	tpmReturnCmd      = 0x0100
	nimAdd            = 0
	nimModify         = 1
	nimDelete         = 2
	nifMessage        = 1
	nifIcon           = 2
	nifTip            = 4
	nifInfo           = 16
	spiGetWorkArea    = 0x0030
	smCxIcon          = 11
	smCxSmIcon        = 49
	dwmDarkTitleBar   = 20
	dwmCaptionColor   = 35
	cfUnicodeText     = 13
	gmemMoveable      = 2
	imageIcon         = 1
	idcArrow          = 32512
	swpNoZOrderNoActi = 0x0014
)

type point struct{ X, Y int32 }

type rect struct{ Left, Top, Right, Bottom int32 }

type wndClassEx struct {
	Size, Style                        uint32
	WndProc                            uintptr
	ClsExtra, WndExtra                 int32
	Instance, Icon, Cursor, Background windows.Handle
	MenuName, ClassName                *uint16
	IconSm                             windows.Handle
}

type message struct {
	Hwnd           uintptr
	Message        uint32
	WParam, LParam uintptr
	Time           uint32
	Pt             point
	Private        uint32
}

type minMaxInfo struct{ Reserved, MaxSize, MaxPosition, MinTrack, MaxTrack point }

type windowPlacement struct {
	Length, Flags, ShowCmd uint32
	Min, Max               point
	Normal                 rect
}

type notifyIconData struct {
	Size                       uint32
	Hwnd                       uintptr
	ID, Flags, CallbackMessage uint32
	Icon                       windows.Handle
	Tip                        [128]uint16
	State, StateMask           uint32
	Info                       [256]uint16
	Version                    uint32
	InfoTitle                  [64]uint16
	InfoFlags                  uint32
	GuidItem                   windows.GUID
	BalloonIcon                windows.Handle
}

func utf16(s string) *uint16 { p, _ := windows.UTF16PtrFromString(s); return p }

func copyInto(dst []uint16, s string) {
	u, _ := windows.UTF16FromString(s)
	if len(u) > len(dst) {
		u = u[:len(dst)]
		u[len(u)-1] = 0
	}
	copy(dst, u)
}

func metric(i uintptr) int32 { r, _, _ := pGetSystemMetrics.Call(i); return int32(r) }

func openWithShell(target, args string) {
	var a *uint16
	if args != "" {
		a = utf16(args)
	}
	windows.ShellExecute(0, utf16("open"), utf16(target), a, nil, windows.SW_SHOWNORMAL)
}

func copyToClipboard(hwnd uintptr, s string) {
	if ok, _, _ := pOpenClipboard.Call(hwnd); ok == 0 {
		return
	}
	defer pCloseClipboard.Call()
	pEmptyClipboard.Call()
	u, _ := windows.UTF16FromString(s)
	mem, _, _ := pGlobalAlloc.Call(gmemMoveable, uintptr(len(u)*2))
	if mem == 0 {
		return
	}
	to, _, _ := pGlobalLock.Call(mem)
	pRtlMoveMemory.Call(to, uintptr(unsafe.Pointer(&u[0])), uintptr(len(u)*2))
	pGlobalUnlock.Call(mem)
	pSetClipboardData.Call(cfUnicodeText, mem) // Windows owns the memory from here
}
