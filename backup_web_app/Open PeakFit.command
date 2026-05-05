#!/bin/zsh

set -e

APP_DIR="${0:A:h}"
PORT=5173
URL="http://127.0.0.1:${PORT}/"
LOG_FILE="/tmp/peakfit-studio-server.log"

cd "$APP_DIR"

if ! command -v python3 >/dev/null 2>&1; then
  open "$APP_DIR/index.html"
  exit 0
fi

if curl -fsS --max-time 1 "$URL" >/dev/null 2>&1; then
  open "$URL"
  exit 0
fi

python3 -m http.server "$PORT" --bind 127.0.0.1 >"$LOG_FILE" 2>&1 &
SERVER_PID=$!

sleep 1
open "$URL"

echo "PeakFit Studio is running at $URL"
echo "Server log: $LOG_FILE"
echo "Close this window or press Ctrl-C to stop the local server."

trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT INT TERM
wait "$SERVER_PID"
