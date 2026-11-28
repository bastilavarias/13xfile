//go:build flutterengine

package main

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"sync"
	"syscall"
	"time"

	nodeengine "github.com/13xfile/13xfile/node/internal/node"
)

func sessionToken() (string, error) {
	var raw [32]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(raw[:]), nil
}

func authenticatedEngine(token string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if r.Header.Get("Origin") != "" || subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+token)) != 1 {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func main() {
	if err := runFlutterEngine(); err != nil {
		// Never echo URLs, tokens, vault codes or raw runtime errors through the handshake.
		fmt.Fprintln(os.Stderr, "13xfile engine startup or shutdown failed")
		os.Exit(1)
	}
}

func runFlutterEngine() error {
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	go func() { _, _ = io.Copy(io.Discard, os.Stdin); cancel() }()
	home := os.Getenv("THIRTEENXFILE_DESKTOP_HOME")
	if home == "" {
		user, err := os.UserHomeDir()
		if err != nil {
			return err
		}
		home = filepath.Join(user, ".13xfile-desktop")
	}
	if !filepath.IsAbs(home) {
		return errors.New("absolute desktop home required")
	}
	if err := os.MkdirAll(home, 0700); err != nil {
		return err
	}
	owner, err := lockDesktopState(home)
	if err != nil {
		return err
	}
	defer owner.Close()
	// Older released Wails versions do not yet take the shared state lock.
	if conn, err := net.DialTimeout("tcp", "127.0.0.1:8791", 300*time.Millisecond); err == nil {
		conn.Close()
		return errors.New("legacy desktop API already running")
	}
	if err := os.Setenv("THIRTEENXFILE_NODE_HOME", filepath.Join(home, "node")); err != nil {
		return err
	}
	apiListener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	defer apiListener.Close()
	vaultListener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	defer vaultListener.Close()
	token, err := sessionToken()
	if err != nil {
		return err
	}
	vaultToken, err := sessionToken()
	if err != nil {
		return err
	}
	node, err := nodeengine.New()
	if err != nil {
		return err
	}
	if _, err = node.EnsureInitialized("20GB"); err != nil {
		return err
	}
	engine, err := newDesktopEngineWithVault(ctx, home, node, vaultListener, vaultToken)
	if err != nil {
		return err
	}
	// Flutter owns platform startup registration; it updates settings only after registration succeeds.
	engine.SetAutostartHandler(func(bool) error { return nil })
	engine.apiServer.Handler = authenticatedEngine(token, engine.routes())
	engine.transfers.Start()
	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		for ctx.Err() == nil {
			err := node.Start(ctx, true)
			if ctx.Err() != nil {
				return
			}
			if err != nil {
				engine.setFatal(errors.New("node stopped; restarting"))
			}
			select {
			case <-ctx.Done():
				return
			case <-time.After(3 * time.Second):
			}
		}
	}()
	go func() {
		defer wg.Done()
		for ctx.Err() == nil {
			if status, err := node.Status(); err == nil {
				engine.setPeerStatus(status.Online, status.ConnectedPeers, status.PeerID)
			}
			select {
			case <-ctx.Done():
				return
			case <-time.After(5 * time.Second):
			}
		}
	}()
	done := make(chan error, 1)
	go func() { done <- engine.apiServer.Serve(apiListener) }()
	handshake, _ := json.Marshal(map[string]any{"port": apiListener.Addr().(*net.TCPAddr).Port, "token": token, "version": 1})
	fmt.Printf("13XFILE_READY %s\n", handshake)
	select {
	case <-ctx.Done():
	case <-done:
		cancel()
	}
	shutdown, stop := context.WithTimeout(context.Background(), 10*time.Second)
	defer stop()
	_ = engine.apiServer.Shutdown(shutdown)
	engine.Close()
	engine.transfers.wg.Wait()
	wg.Wait()
	return nil
}
