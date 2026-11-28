//go:build flutterengine

package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestFlutterSessionAuthentication(t *testing.T) {
	h := authenticatedEngine("secret", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(204) }))
	for _, tc := range []struct {
		token, origin string
		want          int
	}{{"", "", 401}, {"wrong", "", 401}, {"secret", "https://evil.invalid", 401}, {"secret", "", 204}} {
		r := httptest.NewRequest("GET", "http://127.0.0.1/api/state", nil)
		if tc.token != "" {
			r.Header.Set("Authorization", "Bearer "+tc.token)
		}
		if tc.origin != "" {
			r.Header.Set("Origin", tc.origin)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != tc.want {
			t.Fatalf("got %d want %d", w.Code, tc.want)
		}
	}
}
func TestDesktopOwnership(t *testing.T) {
	dir := t.TempDir()
	first, err := lockDesktopState(dir)
	if err != nil {
		t.Fatal(err)
	}
	if second, err := lockDesktopState(dir); err == nil {
		second.Close()
		t.Fatal("second owner accepted")
	}
	first.Close()
	third, err := lockDesktopState(dir)
	if err != nil {
		t.Fatal(err)
	}
	third.Close()
}
