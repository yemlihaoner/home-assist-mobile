#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MOBILE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BACKEND_DIR="${HOME_ASSIST_BACKEND_DIR:-$(cd "$MOBILE_DIR/../home-assist-backend" && pwd)}"
FLUTTER_BIN="${FLUTTER_BIN:-$(command -v flutter || echo "${HOME}/Development/flutter/bin/flutter")}"
PYTHON_BIN="${BACKEND_DIR}/.venv/bin/python"

if [[ ! -x "$PYTHON_BIN" ]]; then
  echo "Backend virtualenv not found at $PYTHON_BIN" >&2
  exit 1
fi

PORT="$("$PYTHON_BIN" -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
TMP_DIR="$(mktemp -d)"
DB_PATH="${TMP_DIR}/cross_repo_test.db"

cleanup() {
  if [[ -n "${SERVER_PID:-}" ]]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "Starting live home-assist-backend on http://127.0.0.1:${PORT}..."
(
  cd "$BACKEND_DIR"
  HOME_ASSIST_DATABASE_URL="sqlite+aiosqlite:///${DB_PATH}" \
  HOME_ASSIST_JWT_SECRET="cross-repo-integration-secret-32-bytes" \
  HOME_ASSIST_SEED_MOCK_DEVICES="true" \
  "$PYTHON_BIN" -m uvicorn app.main:app --host 127.0.0.1 --port "$PORT" --log-level warning
) &
SERVER_PID=$!

# Wait for backend health endpoint
for _ in $(seq 1 50); do
  if curl -sf "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done

if ! curl -sf "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
  echo "Backend failed to become healthy on port ${PORT}" >&2
  exit 1
fi

echo "Running Flutter cross-repo integration test suite against live backend..."
cd "$MOBILE_DIR"
"$FLUTTER_BIN" test test/integration/cross_repo_live_test.dart \
  --dart-define="HOME_ASSIST_TEST_BASE_URL=http://127.0.0.1:${PORT}"

echo "Cross-repo integration tests PASSED!"
