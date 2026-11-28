param([switch]$Release,[switch]$ExistingData)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$engineDir = Join-Path $PSScriptRoot 'engine-bin'
New-Item -ItemType Directory -Force -Path $engineDir | Out-Null
$engine = Join-Path $engineDir '13xfile-engine.exe'
Push-Location (Join-Path $root 'desktop')
try {
  go build -tags flutterengine -o $engine .
  if ($LASTEXITCODE -ne 0) { throw 'Go engine build failed' }
} finally { Pop-Location }
$env:THIRTEENXFILE_ENGINE = $engine
if (!$ExistingData -and !$env:THIRTEENXFILE_DESKTOP_HOME) {
  $env:THIRTEENXFILE_DESKTOP_HOME = Join-Path $env:USERPROFILE '.13xfile-flutter-dev'
}
Push-Location $PSScriptRoot
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency resolution failed' }
  if ($Release) {
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw 'Flutter build failed' }
    Copy-Item $engine 'build/windows/x64/runner/Release/13xfile-engine.exe' -Force
  } else {
    flutter run -d windows
    if ($LASTEXITCODE -ne 0) { throw 'Flutter run failed' }
  }
} finally { Pop-Location }
