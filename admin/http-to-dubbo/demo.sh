#!/usr/bin/env bash
#
# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SAMPLES_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
PIXIU_REPO_DIR="${PIXIU_REPO_DIR:-${PIXIU_DIR:-$(cd "${SAMPLES_ROOT}/.." && pwd)/dubbo-go-pixiu}}"

MODE="verify"
SEED_ROUTE="1"
WITH_WEB="0"

for arg in "$@"; do
  case "$arg" in
    --serve)
      MODE="serve"
      WITH_WEB="1"
      ;;
    --no-seed)
      SEED_ROUTE="0"
      ;;
    --with-web)
      WITH_WEB="1"
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./admin/http-to-dubbo/demo.sh [OPTIONS]

Starts an isolated temporary etcd instance (unless REUSE_EXISTING_ETCD=1),
initializes demo MySQL tables, launches the Dubbo Provider from
dubbo-go-pixiu-samples, and launches Pixiu Admin + Pixiu Gateway from
PIXIU_REPO_DIR (default: ../dubbo-go-pixiu), then exercises the
AdminRouteBinding lifecycle and verifies a real HTTP -> Dubbo call.

Options:
  --serve      Start the Vite web UI as well and keep all services running
               until Ctrl+C.
  --no-seed    Skip creating/publishing the sample route via API (useful with
               --serve when configuring the route manually in the Web UI).
  --with-web   Also start the Vite web dev server during execution.
  -h, --help   Show this help message.

Environment overrides:
  PIXIU_REPO_DIR        Path to apache/dubbo-go-pixiu checkout
  ADMIN_USER            Admin username (default: admin)
  ADMIN_PASS            Admin password (default: pixiuadmin)
  MYSQL_HOST            MySQL host (default: 127.0.0.1)
  MYSQL_PORT            MySQL port (default: 3306)
  MYSQL_USER            MySQL user (default: root)
  MYSQL_PASSWORD        MySQL password (default: empty)
  MYSQL_DB              Demo database name (default: pixiu_http_dubbo_demo)
  ETCD_PORT             etcd client port (default: ephemeral free port, or 2379 with REUSE_EXISTING_ETCD=1)
  REUSE_EXISTING_ETCD   Set to 1 to reuse an existing etcd at 127.0.0.1:ETCD_PORT (default: 0)
  ALLOW_OVERWRITE_ROUTE Set to 1 to allow overwriting an existing 'user-get' route (default: 0)
  ADMIN_PORT            Pixiu Admin HTTP port (default: 8081)
  PIXIU_PORT            Pixiu Gateway HTTP port (default: 8888)
  DUBBO_PORT            Dubbo Provider port (default: 20000)
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [ ! -d "${PIXIU_REPO_DIR}/cmd/admin" ] || [ ! -d "${PIXIU_REPO_DIR}/cmd/pixiu" ]; then
  echo "PIXIU_REPO_DIR does not look like a dubbo-go-pixiu checkout: ${PIXIU_REPO_DIR}" >&2
  echo "Set PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu and re-run." >&2
  exit 1
fi

ADMIN_USER="${ADMIN_USER:-admin}"
ADMIN_PASS="${ADMIN_PASS:-pixiuadmin}"
MYSQL_HOST="${MYSQL_HOST:-127.0.0.1}"
MYSQL_PORT="${MYSQL_PORT:-3306}"
MYSQL_USER="${MYSQL_USER:-root}"
MYSQL_PASSWORD="${MYSQL_PASSWORD:-}"
MYSQL_DB="${MYSQL_DB:-pixiu_http_dubbo_demo}"
REUSE_EXISTING_ETCD="${REUSE_EXISTING_ETCD:-0}"
ALLOW_OVERWRITE_ROUTE="${ALLOW_OVERWRITE_ROUTE:-0}"
ETCD_PORT="${ETCD_PORT:-}"
ETCD_PEER_PORT="${ETCD_PEER_PORT:-}"
ADMIN_PORT="${ADMIN_PORT:-8081}"
PIXIU_PORT="${PIXIU_PORT:-8888}"
DUBBO_PORT="${DUBBO_PORT:-20000}"

for cmd in go curl python3; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Required command not found: $cmd" >&2
    exit 1
  fi
done

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pixiu-http-dubbo-demo.XXXXXX")"
PIDS=()

cleanup() {
  local status=$?
  trap - EXIT INT TERM
  for ((i=${#PIDS[@]}-1; i>=0; i--)); do
    pid="${PIDS[$i]}"
    if kill -0 "$pid" >/dev/null 2>&1; then
      kill "$pid" >/dev/null 2>&1 || true
      wait "$pid" >/dev/null 2>&1 || true
    fi
  done
  if [ "$status" -ne 0 ]; then
    rm -f "${WORK_DIR}/dubbo-provider" "${WORK_DIR}/pixiu-admin" "${WORK_DIR}/pixiu-gateway"
    echo "Demo failed (logs under $WORK_DIR):" >&2
    for log_file in "$WORK_DIR"/*.log; do
      [ -f "$log_file" ] || continue
      echo "=== $log_file (tail) ===" >&2
      tail -n 120 "$log_file" >&2 || true
    done
  else
    rm -rf "$WORK_DIR"
  fi
  exit "$status"
}
trap cleanup EXIT INT TERM

wait_port() {
  local host="$1"
  local port="$2"
  local name="$3"
  local timeout="${4:-30}"
  local elapsed=0
  while ! python3 - "$host" "$port" <<'PY' >/dev/null 2>&1; do
import socket, sys
s = socket.socket()
s.settimeout(0.5)
try:
    s.connect((sys.argv[1], int(sys.argv[2])))
    sys.exit(0)
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
    sleep 0.5
    elapsed=$((elapsed + 1))
    if [ "$elapsed" -ge $((timeout * 2)) ]; then
      echo "Timed out waiting for $name on $host:$port" >&2
      return 1
    fi
  done
}

mysql_exec() {
  local sql="$1"
  local args=(-h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER")
  if [ -n "$MYSQL_PASSWORD" ]; then
    MYSQL_PWD="$MYSQL_PASSWORD" mysql "${args[@]}" -e "$sql"
  else
    mysql "${args[@]}" -e "$sql"
  fi
}

if command -v mysql >/dev/null 2>&1; then
  echo "[1/7] Preparing demo MySQL database '${MYSQL_DB}'..."
  mysql_exec "CREATE DATABASE IF NOT EXISTS \`${MYSQL_DB}\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
  TABLE_EXISTS="$(mysql_exec "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${MYSQL_DB}' AND table_name='pixiu_user';" | tail -n 1 | tr -d '[:space:]')"
  if [ "${TABLE_EXISTS:-0}" = "0" ]; then
    sed "s/USE \`pixiu\`;/USE \`${MYSQL_DB}\`;/g; s/CREATE DATABASE IF NOT EXISTS \`pixiu\`/CREATE DATABASE IF NOT EXISTS \`${MYSQL_DB}\`/g" \
      "${PIXIU_REPO_DIR}/admin/resources/sql/pixiu_demo.sql" | {
        if [ -n "$MYSQL_PASSWORD" ]; then
          MYSQL_PWD="$MYSQL_PASSWORD" mysql -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER"
        else
          mysql -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER"
        fi
      }
  fi
else
  echo "Warning: mysql CLI not found; assuming '${MYSQL_DB}' schema already exists." >&2
fi

if [ "$REUSE_EXISTING_ETCD" = "1" ]; then
  ETCD_PORT="${ETCD_PORT:-2379}"
  if ! curl -fsS --max-time 2 "http://127.0.0.1:${ETCD_PORT}/health" >/dev/null 2>&1; then
    echo "REUSE_EXISTING_ETCD=1 was set, but no healthy etcd was found at 127.0.0.1:${ETCD_PORT}." >&2
    exit 1
  fi
  echo "[2/7] Reusing existing etcd at 127.0.0.1:${ETCD_PORT}..."
else
  if ! command -v etcd >/dev/null 2>&1; then
    echo "'etcd' binary was not found. Install etcd for an isolated demo instance, or set REUSE_EXISTING_ETCD=1 to reuse a running etcd." >&2
    exit 1
  fi
  if [ -z "$ETCD_PORT" ] || [ -z "$ETCD_PEER_PORT" ]; then
    read -r FREE_CLIENT_PORT FREE_PEER_PORT < <(python3 - <<'PY'
import socket
s1 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s1.bind(("127.0.0.1", 0))
s2 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s2.bind(("127.0.0.1", 0))
print(s1.getsockname()[1], s2.getsockname()[1])
s1.close()
s2.close()
PY
)
    ETCD_PORT="${ETCD_PORT:-$FREE_CLIENT_PORT}"
    ETCD_PEER_PORT="${ETCD_PEER_PORT:-$FREE_PEER_PORT}"
  fi
  echo "[2/7] Starting isolated temporary etcd on 127.0.0.1:${ETCD_PORT}..."
  etcd \
    --name demo-etcd \
    --data-dir "${WORK_DIR}/etcd-data" \
    --listen-client-urls "http://127.0.0.1:${ETCD_PORT}" \
    --advertise-client-urls "http://127.0.0.1:${ETCD_PORT}" \
    --listen-peer-urls "http://127.0.0.1:${ETCD_PEER_PORT}" \
    --initial-advertise-peer-urls "http://127.0.0.1:${ETCD_PEER_PORT}" \
    --initial-cluster "demo-etcd=http://127.0.0.1:${ETCD_PEER_PORT}" \
    >"${WORK_DIR}/etcd.log" 2>&1 &
  PIDS+=("$!")
  wait_port 127.0.0.1 "$ETCD_PORT" "etcd" 20
fi

cat > "${WORK_DIR}/admin_config.yaml" <<EOF
server:
  address: 127.0.0.1:${ADMIN_PORT}
etcd:
  address: 127.0.0.1:${ETCD_PORT}
  path: /pixiu/config/api
mysql:
  username: ${MYSQL_USER}
  password: '${MYSQL_PASSWORD}'
  host: ${MYSQL_HOST}
  port: ${MYSQL_PORT}
  dbname: ${MYSQL_DB}
zap:
  level: 'info'
  format: 'console'
  prefix: '[DUBBOGO-PIXIU-ADMIN]'
  director: '${WORK_DIR}/log'
  show-line: true
  encode-level: 'LowercaseLevelEncoder'
  stacktrace-key: 'stacktrace'
  log-in-console: true
system:
  env: 'public'
  addr: ${ADMIN_PORT}
  db-type: 'mysql'
EOF

sed "s/127.0.0.1:2379/127.0.0.1:${ETCD_PORT}/g; s/port: 8888/port: ${PIXIU_PORT}/g" \
  "${SCRIPT_DIR}/pixiu/conf.yaml" > "${WORK_DIR}/pixiu.yaml"

echo "[3/7] Building demo Dubbo provider, Admin backend, and Pixiu gateway..."
(
  cd "$SAMPLES_ROOT"
  go build -o "${WORK_DIR}/dubbo-provider" ./admin/http-to-dubbo/server/app
)
(
  cd "$PIXIU_REPO_DIR"
  go build -o "${WORK_DIR}/pixiu-admin" ./cmd/admin
  go build -o "${WORK_DIR}/pixiu-gateway" ./cmd/pixiu
)

echo "[4/7] Starting Dubbo Provider (UserProvider / com.example.UserService) on :${DUBBO_PORT}..."
DUBBO_PORT="$DUBBO_PORT" \
DUBBO_ETCD_ADDRESS="127.0.0.1:${ETCD_PORT}" \
  "${WORK_DIR}/dubbo-provider" >"${WORK_DIR}/provider.log" 2>&1 &
PIDS+=("$!")
wait_port 127.0.0.1 "$DUBBO_PORT" "dubbo-provider" 30

echo "[5/7] Starting Pixiu Admin backend on :${ADMIN_PORT} and initializing base info..."
(
  cd "$PIXIU_REPO_DIR"
  exec "${WORK_DIR}/pixiu-admin" -c "${WORK_DIR}/admin_config.yaml" -a "${WORK_DIR}/admin_config.yaml"
) >"${WORK_DIR}/admin.log" 2>&1 &
PIDS+=("$!")
wait_port 127.0.0.1 "$ADMIN_PORT" "pixiu-admin" 30

TOKEN="$(python3 - "$ADMIN_PORT" "$ADMIN_USER" "$ADMIN_PASS" <<'PY'
import json, sys, urllib.parse, urllib.request

admin_port, username, password = sys.argv[1:4]
base = f"http://127.0.0.1:{admin_port}"

def request(method, path, body=None, headers=None):
    hdrs = dict(headers or {})
    data = body.encode("utf-8") if isinstance(body, str) else body
    req = urllib.request.Request(base + path, data=data, headers=hdrs, method=method)
    with urllib.request.urlopen(req, timeout=10) as resp:
        return json.loads(resp.read().decode("utf-8"))

login_resp = request(
    "POST",
    "/login",
    urllib.parse.urlencode({"username": username, "password": password}),
    {"Content-Type": "application/x-www-form-urlencoded"},
)
assert login_resp.get("code") == "10001", f"login failed: {login_resp}"
token = login_resp["data"]["token"]

base_resp = request("GET", "/config/api/base", headers={"token": token})
if base_resp.get("code") != "10001" or not str(base_resp.get("data", "")).strip():
    content = "name: pixiu\ndescription: HTTP to Dubbo demo\n"
    set_resp = request(
        "POST",
        "/config/api/base/",
        urllib.parse.urlencode({"content": content}),
        {"token": token, "Content-Type": "application/x-www-form-urlencoded"},
    )
    assert set_resp.get("code") == "10001", f"set base info failed: {set_resp}"

print(token)
PY
)"

echo "[6/7] Starting Pixiu Gateway on :${PIXIU_PORT}..."
(
  cd "$PIXIU_REPO_DIR"
  exec "${WORK_DIR}/pixiu-gateway" gateway start -c "${WORK_DIR}/pixiu.yaml"
) >"${WORK_DIR}/pixiu.log" 2>&1 &
PIDS+=("$!")
wait_port 127.0.0.1 "$PIXIU_PORT" "pixiu-gateway" 30

if [ "$WITH_WEB" = "1" ]; then
  if [ ! -d "${PIXIU_REPO_DIR}/admin/web/node_modules" ]; then
    echo "Installing admin/web dependencies..."
    (cd "${PIXIU_REPO_DIR}/admin/web" && npm ci --ignore-scripts)
  fi
  echo "Starting Admin Web frontend on :8088..."
  (
    cd "${PIXIU_REPO_DIR}/admin/web"
    VITE_BACKEND_URL="http://127.0.0.1:${ADMIN_PORT}" exec npm run dev -- --host 127.0.0.1 --port 8088
  ) >"${WORK_DIR}/web.log" 2>&1 &
  PIDS+=("$!")
  wait_port 127.0.0.1 8088 "admin-web" 30
fi

if [ "$SEED_ROUTE" = "1" ]; then
  echo "[7/7] Running AdminRouteBinding lifecycle & HTTP -> Dubbo verification..."
  python3 - "$ADMIN_PORT" "$TOKEN" "${SCRIPT_DIR}/route-binding.yaml" "$ALLOW_OVERWRITE_ROUTE" <<'PY'
import json, sys, urllib.request

admin_port, token, route_yaml_path, allow_overwrite = sys.argv[1:5]
base = f"http://127.0.0.1:{admin_port}"
auth_headers = {"token": token}

def request(method, path, body=None, headers=None):
    hdrs = dict(headers or {})
    data = None
    if body is not None:
        data = body.encode("utf-8") if isinstance(body, str) else body
    req = urllib.request.Request(base + path, data=data, headers=hdrs, method=method)
    with urllib.request.urlopen(req, timeout=10) as resp:
        raw = resp.read().decode("utf-8")
        return json.loads(raw)

route_yaml = open(route_yaml_path, "r", encoding="utf-8").read()
validate_resp = request("POST", "/config/api/route/validate", route_yaml, {**auth_headers, "Content-Type": "application/yaml"})
assert validate_resp.get("code") == "10001" and validate_resp["data"]["valid"], f"validate failed: {validate_resp}"

preview_resp = request("POST", "/config/api/route/preview", route_yaml, {**auth_headers, "Content-Type": "application/yaml"})
assert preview_resp.get("code") == "10001" and "/api/v1/users/:id" in preview_resp["data"]["yaml"], f"preview failed: {preview_resp}"

status_resp = request("GET", "/config/api/route/status?name=user-get", headers=auth_headers)
status_code = status_resp.get("code")
if status_code == "10001":
    status_data = status_resp.get("data") or {}
    draft_exists = bool(status_data.get("draftExists"))
    published_exists = bool(status_data.get("publishedExists"))
elif status_code == "10002" and "not found" in str(status_resp.get("data", "")).lower():
    draft_exists = False
    published_exists = False
else:
    raise SystemExit(f"Failed to check existing route 'user-get' status: {status_resp}")

if draft_exists or published_exists:
    if allow_overwrite != "1":
        raise SystemExit(
            f"Refusing to overwrite existing route 'user-get' in etcd "
            f"(draftExists={draft_exists}, publishedExists={published_exists}). "
            "Run without REUSE_EXISTING_ETCD=1 for an isolated temporary etcd, "
            "or set ALLOW_OVERWRITE_ROUTE=1 to allow overwriting."
        )
    save_resp = request("PUT", "/config/api/route?name=user-get", route_yaml, {**auth_headers, "Content-Type": "application/yaml"})
else:
    save_resp = request("POST", "/config/api/route", route_yaml, {**auth_headers, "Content-Type": "application/yaml"})
assert save_resp.get("code") == "10001", f"save draft failed: {save_resp}"

diff_resp = request("GET", "/config/api/route/diff?name=user-get", headers=auth_headers)
assert diff_resp.get("code") == "10001", f"diff failed: {diff_resp}"

pub_resp = request("PUT", "/config/api/route/publish?name=user-get", "", auth_headers)
assert pub_resp.get("code") == "10001", f"publish failed: {pub_resp}"

hist_resp = request("GET", "/config/api/route/history?name=user-get", headers=auth_headers)
assert hist_resp.get("code") == "10001" and len(hist_resp["data"]) >= 1, f"history failed: {hist_resp}"
PY

  echo "  -> Admin JWT acquired and route 'user-get' published."
  echo "  -> Waiting for Pixiu gateway to load published route and invoke Dubbo provider..."
  RESPONSE=""
  for _ in $(seq 1 30); do
    if RESPONSE="$(curl -fsS "http://127.0.0.1:${PIXIU_PORT}/api/v1/users/42" 2>/dev/null)"; then
      if echo "$RESPONSE" | grep -q "pixiu-demo-user-42"; then
        break
      fi
    fi
    sleep 0.5
  done

  if ! echo "$RESPONSE" | grep -q "pixiu-demo-user-42"; then
    echo "Expected Dubbo provider response containing 'pixiu-demo-user-42', got: $RESPONSE" >&2
    exit 1
  fi
  echo "  -> Gateway response: $RESPONSE"
  echo "  -> xDS status:"
  curl -fsS -H "token: ${TOKEN}" "http://127.0.0.1:${ADMIN_PORT}/config/api/xds/status"
  echo ""
fi

if [ "$MODE" = "serve" ]; then
  echo ""
  echo "=========================================="
  echo "HTTP -> Dubbo Demo is running!"
  echo "  Admin Web UI : http://127.0.0.1:8088/login  (${ADMIN_USER} / ${ADMIN_PASS})"
  echo "  Admin API    : http://127.0.0.1:${ADMIN_PORT}"
  echo "  Pixiu Gateway: http://127.0.0.1:${PIXIU_PORT}/api/v1/users/42"
  echo "  Logs         : ${WORK_DIR}"
  echo "Press Ctrl+C to stop all demo services."
  echo "=========================================="
  while true; do
    sleep 5
  done
fi

echo "SUCCESS: HTTP -> Dubbo end-to-end demo verified."
