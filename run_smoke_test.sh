#!/usr/bin/env bash
# Network smoke test: headless host + headless client on 127.0.0.1.
# The client runs scripted panel actions and both instances print
# SMOKE PASS/FAIL lines; exit code 0 means everything replicated correctly.
set -u
cd "$(dirname "$0")"

GODOT="${GODOT:-godot}"
PORT="${PORT:-24565}"
SLOG="$(mktemp /tmp/spike2_server.XXXXXX.log)"
CLOG="$(mktemp /tmp/spike2_client.XXXXXX.log)"

# Keep Godot user/cache dirs inside the project so sandboxed CI can write them.
export XDG_DATA_HOME="${XDG_DATA_HOME:-$PWD/.godot-home/data}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$PWD/.godot-home/cache}"
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$PWD/.godot-home/config}"
mkdir -p "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"

echo "== importing project =="
"$GODOT" --headless --path . --import > /dev/null 2>&1

echo "== starting headless host (port $PORT) =="
timeout 100 "$GODOT" --headless --path . -- --server --autotest --port "$PORT" > "$SLOG" 2>&1 &
SERVER_PID=$!
sleep 4

echo "== starting headless client =="
timeout 90 "$GODOT" --headless --path . -- --client 127.0.0.1 --autotest --port "$PORT" > "$CLOG" 2>&1
CLIENT_EXIT=$?

wait "$SERVER_PID"
SERVER_EXIT=$?

echo
echo "---- client log ($CLOG) ----"
cat "$CLOG"
echo
echo "---- server log ($SLOG) ----"
cat "$SLOG"
echo

if [ "$CLIENT_EXIT" -eq 0 ] && [ "$SERVER_EXIT" -eq 0 ]; then
    echo "SMOKE TEST: PASS"
    exit 0
else
    echo "SMOKE TEST: FAIL (client exit $CLIENT_EXIT, server exit $SERVER_EXIT)"
    exit 1
fi
