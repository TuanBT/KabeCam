//go:build !windows

package main

// Chỉ bản Windows ghim cửa sổ theo cách này; bản Mac có app riêng.
func pinWindow(title string, on bool) bool { return false }
