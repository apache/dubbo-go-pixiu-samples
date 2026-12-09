# HTTP -> Dubbo End-to-End Demo with Pixiu Admin

**English** | [中文](README_CN.md)

This sample demonstrates an end-to-end **HTTP -> Dubbo generic invocation** workflow configured through **Pixiu Admin v2** (`AdminRouteBinding`) and integrates with the repository CI test runner (`start_integrate_test.sh` / `integrate_test.sh`):

- **Dubbo Provider** (`server/app/main.go`): A `dubbo-go v3` provider exposing `com.example.UserService#GetUser(id string)` (`application: UserProvider`, `group: stable`, `version: 1.0.0`) registered in `etcd`.
- **etcd & MySQL**: `docker/docker-compose.yml` provides `etcd` (service registry + Admin config store) and `mysql` (initialized with `docker/sql/pixiu_demo.sql`).
- **Pixiu Admin**: Runs the REST API (`:8081`), React Web UI (`:8088`), and xDS management server (`:18000`).
- **Pixiu Gateway** (`pixiu/conf.yaml`): Configured with `dgp.filter.http.apiconfig` and `dgp.filter.http.dubboproxy` on `:8888` to watch routes published by Admin and invoke the Dubbo provider.

## Files

- `server/app/main.go`: Demo Dubbo provider
- `pixiu/conf.yaml`: Pixiu Gateway config for CI and local execution
- `docker/`: Dependency Compose file (`etcd`, `mysql`), health-check script, and SQL schema
- `test/pixiu_test.go`: Automated Go integration test (`AdminRouteBinding` lifecycle + `GET /api/v1/users/42`)
- `route-binding.yaml`: Sample `AdminRouteBinding` (`GET /api/v1/users/:id` -> `UserProvider / com.example.UserService#GetUser`)
- `demo.sh`: One-click local startup and interactive Web UI runner (supports `--serve --no-seed` without Docker)
- `request.sh`: Quick `curl` helper for manual testing
- `docker-compose.yml` & `pixiu-docker.yaml`: Full all-in-one Docker Compose stack referencing `PIXIU_REPO_DIR`

---

## Option 1: CI Integration Runner (`integrate_test.sh`)

From the `dubbo-go-pixiu-samples` root (with `PIXIU_DIR` pointing to your `apache/dubbo-go-pixiu` checkout):

```bash
PIXIU_DIR=../dubbo-go-pixiu ./integrate_test.sh admin/http-to-dubbo
```

`integrate_test.sh` starts `etcd` and `mysql` via `docker/docker-compose.yml`, builds `server/app`, `cmd/admin`, and `cmd/pixiu`, initializes `/pixiu/config/api/base`, and executes `go test -v ./admin/http-to-dubbo/test/...`.

---

## Option 2: One-Click Local Script (`demo.sh`, Local `etcd` + `mysql`)

```bash
# Automated end-to-end verification
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh

# Interactive mode with React Web UI on http://127.0.0.1:8088/login (admin / pixiuadmin)
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh --serve --no-seed
```

After publishing `route-binding.yaml`, run `./admin/http-to-dubbo/request.sh` or:

```bash
curl -i http://127.0.0.1:8888/api/v1/users/42
# {"application":"UserProvider","group":"stable","id":"42","name":"pixiu-demo-user-42","version":"1.0.0"}
```

---

## Option 3: All-in-One Docker Compose

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml up -d --build
```

Open [http://127.0.0.1:8088/login](http://127.0.0.1:8088/login) (`admin` / `pixiuadmin`), create and publish `route-binding.yaml`, and verify with `./admin/http-to-dubbo/request.sh`.

Stop and clean up:

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml down --remove-orphans
```
