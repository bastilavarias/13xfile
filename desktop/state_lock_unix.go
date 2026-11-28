//go:build linux || darwin

package main

import (
	"fmt"
	"golang.org/x/sys/unix"
	"os"
	"path/filepath"
)

func lockDesktopState(home string) (*os.File, error) {
	f, err := os.OpenFile(filepath.Join(home, "desktop-owner.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	if err = unix.Flock(int(f.Fd()), unix.LOCK_EX|unix.LOCK_NB); err != nil {
		f.Close()
		return nil, fmt.Errorf("another 13xfile client owns this vault: %w", err)
	}
	return f, nil
}
