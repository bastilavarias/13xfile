# 13xfile Flutter desktop migration

Migration branch preview, not a replacement release. Wails stays available in ../desktop.
The Dart UI launches the same Go engine compiled with `-tags flutterengine`.
The engine uses the existing vault, cryptography, replication, Kubo and transfer journal.

## Development (Flutter 3.38.10, Go 1.26)

- Windows: install Flutter, Visual Studio C++ desktop workload, and Go; from the repository root run `powershell -ExecutionPolicy Bypass -File desktop_flutter/dev.ps1`.
- Linux: install Flutter, Go, clang, cmake, ninja, pkg-config, GTK 3 development headers, libayatana-appindicator3-dev, and libsecret development headers; run `bash desktop_flutter/dev.sh`.
- macOS: install Flutter, Go, Xcode and CocoaPods as required by the plugins; run `bash desktop_flutter/dev.sh`.

The launchers default to an isolated development home (`~/.13xfile-flutter-dev`).
Stop Wails and any prior Flutter instance first. Kubo swarm, RPC and gateway ports may overlap even with separate homes.
To test existing data, make an offline backup of `~/.13xfile-desktop`, stop all old processes, then use
`-ExistingData` on Windows or `--existing-data` on Linux/macOS.
Do not run two clients on the same vault state. No migration schema changes are required.

Windows release-directory preview: `powershell -ExecutionPolicy Bypass -File desktop_flutter/dev.ps1 -Release`.
Run `build/windows/x64/runner/Release/thirteenxfile.exe` with its companion engine and DLL/data files.
Preview CI artifacts are not signed installers. Register share links through Settings only from a stable installed path;
registration replaces any existing association for the current user. macOS declares its URL type in Info.plist.
Canonical links use x13file://; legacy 13xfile:// links can be pasted into the app.

## Security and behavior

- Flutter receives a random loopback API port and per-process bearer token over the child process stdout pipe.
  Closing stdin asks the engine to stop; the Go engine locks the state directory.
- The private internal vault API uses a separate token. No vault codes are printed by that service.
- Public feed publishing remains disabled, QR remains hidden.
- The OS-specific start-on-login and link association paths need real desktop testing.
- Existing encryption and signed receipt semantics are unchanged. Incoming app shares download through Go directly to disk.
- Current Wails installs built before this branch do not have the common lock, so explicitly exit them before starting Flutter.

## Tests

```bash
cd desktop
go test -tags flutterengine ./...
cd ../node
go test ./...
cd ../desktop_flutter
flutter pub get
flutter analyze
flutter test
```

Native preview CI builds all three desktop targets without publishing a release.
Final packaging, migration verification on real data, and release approval remain separate.
