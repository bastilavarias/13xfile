#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root="$(pwd)"
mkdir -p "$root/engine-bin"
export THIRTEENXFILE_ENGINE="$root/engine-bin/13xfile-engine"
if [[ "${1:-}" != "--existing-data" ]]; then
  export THIRTEENXFILE_DESKTOP_HOME="${THIRTEENXFILE_DESKTOP_HOME:-$HOME/.13xfile-flutter-dev}"
fi
(cd ../desktop && go build -tags flutterengine -o "$THIRTEENXFILE_ENGINE" .)
flutter pub get
case "$(uname -s)" in
  Linux) flutter run -d linux ;;
  Darwin) flutter run -d macos ;;
  *) echo "Unsupported host"; exit 1 ;;
esac
