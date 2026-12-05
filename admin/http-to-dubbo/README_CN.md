# HTTP -> Dubbo 端到端示例（Pixiu Admin）

[English](README.md) | **中文**

本示例演示如何通过 **Pixiu Admin（v2）** 的 `AdminRouteBinding` 模型配置并发布一条 **HTTP -> Dubbo 泛化调用** 路由，既适配了仓库 CI 集成测试入口（`start_integrate_test.sh` / `integrate_test.sh`），也提供本地一键脚本和全栈 Docker Compose 编排：

- **Dubbo Provider**（`server/app/main.go`）：基于 `dubbo-go v3` 实现 `com.example.UserService#GetUser(id string)`（`application=UserProvider`、`group=stable`、`version=1.0.0`），并注册至 `etcd`。
- **etcd 与 MySQL**：`docker/docker-compose.yml` 提供 `etcd`（服务注册中心与配置中心）及初始化了 `docker/sql/pixiu_demo.sql` 的 `mysql`。
- **Pixiu Admin**：提供 REST API（`:8081`）、React 管理控制台（`:8088`）与 xDS 管理服务（`:18000`）。
- **Pixiu Gateway**（`pixiu/conf.yaml`）：加载 `dgp.filter.http.apiconfig` 与 `dgp.filter.http.dubboproxy` 过滤器，监听 `:8888`，动态同步 etcd 中发布的路由并将 HTTP 请求转换为 Dubbo 泛化调用。

## 目录结构

- `server/app/main.go`：示例 Dubbo Provider 源码
- `pixiu/conf.yaml`：CI 与本地模式共用的 Pixiu Gateway 配置文件
- `docker/`：CI 依赖编排（`etcd` + `mysql`）、健康检查脚本与 SQL 初始化脚本
- `test/pixiu_test.go`：Go 集成测试（覆盖 `AdminRouteBinding` 全生命周期与 `GET /api/v1/users/42` 断言）
- `route-binding.yaml`：`AdminRouteBinding` 示例配置（`GET /api/v1/users/:id` -> `UserProvider / com.example.UserService#GetUser`）
- `demo.sh`：本地一键启动并支持 `--serve --no-seed` 带前端交互的演示脚本（无需 Docker）
- `request.sh`：手动验证网关转发的快捷 `curl` 脚本
- `docker-compose.yml` 与 `pixiu-docker.yaml`：包含前端与全部服务的自包含 Docker Compose 编排

---

## 方式一：CI 标准集成测试入口（`integrate_test.sh`）

在 `dubbo-go-pixiu-samples` 根目录运行（`PIXIU_DIR` 指向本地 `apache/dubbo-go-pixiu` 仓库）：

```bash
PIXIU_DIR=../dubbo-go-pixiu ./integrate_test.sh admin/http-to-dubbo
```

脚本会拉起 `docker/docker-compose.yml` 中的 `etcd` 和 `mysql`，编译 `server/app`、`cmd/admin` 与 `cmd/pixiu`，初始化 `/pixiu/config/api/base` 后执行 `go test -v ./admin/http-to-dubbo/test/...`。

---

## 方式二：本地一键脚本（`demo.sh`，直接复用本地 `etcd` + `mysql`）

```bash
# 自动化端到端校验
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh

# 启动完整交互环境（含 React 控制台 http://127.0.0.1:8088/login，默认账号 admin / pixiuadmin）
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh --serve --no-seed
```

在控制台发布 `route-binding.yaml` 后，执行 `./admin/http-to-dubbo/request.sh` 或：

```bash
curl -i http://127.0.0.1:8888/api/v1/users/42
# {"application":"UserProvider","group":"stable","id":"42","name":"pixiu-demo-user-42","version":"1.0.0"}
```

---

## 方式三：全栈 Docker Compose 编排

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml up -d --build
```

访问 [http://127.0.0.1:8088/login](http://127.0.0.1:8088/login)（`admin` / `pixiuadmin`）创建并发布 `route-binding.yaml` 后运行 `./admin/http-to-dubbo/request.sh` 验证。

停止并清理：

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml down --remove-orphans
```
