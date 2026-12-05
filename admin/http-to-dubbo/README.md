# HTTP -> Dubbo End-to-End Demo with Pixiu Admin

**English** | [中文](README_CN.md)

This sample demonstrates an end-to-end **HTTP -> Dubbo generic invocation** workflow configured through **Pixiu Admin v2** (`AdminRouteBinding`):

- **Dubbo Provider** (`provider/main.go`): A `dubbo-go v3` provider exposing `com.example.UserService#GetUser(id string)` (`application: UserProvider`, `group: stable`, `version: 1.0.0`) registered in `etcd`.
- **etcd**: Serves both as the Dubbo registry and the Pixiu Admin configuration store (`/pixiu/config/api`).
- **MySQL**: Stores Pixiu Admin user accounts (default administrator `admin` / `pixiuadmin`).
- **Pixiu Admin**: Runs the REST API (`:8081`), React Web UI (`:8088`), and xDS management server (`:18000`).
- **Pixiu Gateway**: Configured with `dgp.filter.http.apiconfig` and `dgp.filter.http.dubboproxy` on `:8888` to watch routes published by Admin and invoke the Dubbo provider.

## Files

- `provider/main.go`: Demo Dubbo provider
- `route-binding.yaml`: Sample `AdminRouteBinding` (`GET /api/v1/users/:id` -> `UserProvider / com.example.UserService#GetUser`)
- `pixiu-local.yaml`: Pixiu Gateway config for local execution
- `pixiu-docker.yaml`: Pixiu Gateway config for Docker Compose
- `docker-compose.yml`: Self-contained Compose stack referencing your `apache/dubbo-go-pixiu` checkout
- `demo.sh`: One-click local startup and end-to-end verification script

---

## Option 1: One-Click Local Script

### Prerequisites

- Local checkout of [`apache/dubbo-go-pixiu`](https://github.com/apache/dubbo-go-pixiu) (defaults to `../dubbo-go-pixiu`, or set `PIXIU_REPO_DIR`)
- Go (matching `go.mod`)
- `etcd`, `mysql` (running MySQL server or overridden via env vars)
- `curl`, `python3`
- Node.js & npm (only required for `--serve` / `--with-web`)

### 1. Automated End-to-End Verification

From the `dubbo-go-pixiu-samples` root:

```bash
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh
```

The script automatically prepares a demo MySQL database (`pixiu_http_dubbo_demo`), starts `etcd` if needed, launches the Dubbo provider, Pixiu Admin, and Pixiu Gateway, exercises `validate` -> `preview` -> `save draft` -> `diff` -> `publish` -> `history`, and verifies:

```bash
curl -i http://127.0.0.1:8888/api/v1/users/42
# {"application":"UserProvider","group":"stable","id":"42","name":"pixiu-demo-user-42","version":"1.0.0"}
```

### 2. Interactive Web UI Mode

```bash
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh --serve --no-seed
```

Open [http://127.0.0.1:8088/login](http://127.0.0.1:8088/login) (`admin` / `pixiuadmin`), create and publish `route-binding.yaml` in **API routes**, and call `curl -i http://127.0.0.1:8888/api/v1/users/42`.

---

## Option 2: Docker Compose

From the `dubbo-go-pixiu-samples` root (with `PIXIU_REPO_DIR` pointing to your `apache/dubbo-go-pixiu` checkout, defaulting to `../../../dubbo-go-pixiu` relative to `admin/http-to-dubbo`):

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml up -d --build
```

Open [http://127.0.0.1:8088/login](http://127.0.0.1:8088/login) (`admin` / `pixiuadmin`), create and publish `route-binding.yaml`, and verify:

```bash
curl -i http://127.0.0.1:8888/api/v1/users/42
```

Stop and clean up:

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml down --remove-orphans
```
