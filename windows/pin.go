// Ghim cửa sổ xem camera luôn nổi trên cùng.
package main

import (
	"encoding/json"
	"net/http"
	"regexp"
	"time"
)

// Trang đổi tiêu đề thành một mã dạng này trong chốc lát, để tìm đúng cửa sổ của nó.
var pinMarker = regexp.MustCompile(`^KabeCam-[a-z0-9]{4,16}$`)

func pinRoute(w http.ResponseWriter, r *http.Request) {
	marker := r.URL.Query().Get("marker")
	if !pinMarker.MatchString(marker) {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	on := r.URL.Query().Get("on") == "1"
	ok := pinWindow(marker, on)
	// Tiêu đề cửa sổ đổi theo trang chậm hơn một chút.
	for i := 0; i < 20 && !ok; i++ {
		time.Sleep(100 * time.Millisecond)
		ok = pinWindow(marker, on)
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]bool{"ok": ok})
}
