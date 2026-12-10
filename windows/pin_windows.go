package main

import (
	"strings"
	"syscall"
	"unsafe"
)

var (
	user32          = syscall.NewLazyDLL("user32.dll")
	findWindowEx    = user32.NewProc("FindWindowExW")
	isWindowVisible = user32.NewProc("IsWindowVisible")
	getWindowText   = user32.NewProc("GetWindowTextW")
	setWindowPos    = user32.NewProc("SetWindowPos")
)

// pinWindow tìm cửa sổ có tiêu đề chứa title, rồi cho nổi trên cùng (on) hoặc trở lại bình thường.
func pinWindow(title string, on bool) bool {
	after := ^uintptr(1) // HWND_NOTOPMOST (-2)
	if on {
		after = ^uintptr(0) // HWND_TOPMOST (-1)
	}
	const keepSizeAndPlace = 0x0001 | 0x0002 | 0x0010 // SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE
	text := make([]uint16, 512)
	for window := uintptr(0); ; {
		window, _, _ = findWindowEx.Call(0, window, 0, 0)
		if window == 0 {
			return false
		}
		if visible, _, _ := isWindowVisible.Call(window); visible == 0 {
			continue
		}
		n, _, _ := getWindowText.Call(window, uintptr(unsafe.Pointer(&text[0])), uintptr(len(text)))
		if strings.Contains(syscall.UTF16ToString(text[:n]), title) {
			done, _, _ := setWindowPos.Call(window, after, 0, 0, 0, 0, keepSizeAndPlace)
			return done != 0
		}
	}
}
