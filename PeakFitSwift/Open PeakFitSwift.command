#!/bin/zsh

set -euo pipefail

ROOT_DIR="${0:A:h}"
APP_PATH="$ROOT_DIR/dist/PeakFit Studio.app"

if [[ ! -d "$APP_PATH" ]]; then
  "$ROOT_DIR/build_app.sh"
fi

open "$APP_PATH"
