# HTTP -> Dubbo 端到端示例（Pixiu Admin）

[English](README.md) | **中文**

本示例演示如何通过 **Pixiu Admin（v2）** 的 `AdminRouteBinding` 模型配置并发布一条 **HTTP -> Dubbo 泛化调用** 路由，完整包含以下组件：

- **Dubbo Provider**（`provider/main.go`）：基于 `dubbo-go v3` 实现 `com.example.UserService#GetUser(id string)`（`application=UserProvider`、`group=stable`、`version=1.0.0`），并注册至 `etcd`。
- **etcd**：同时承担 Dubbo 服务注册中心与 Pixiu Admin 配置中心（`/pixiu/config/api`）。
- **MySQL**：存储 Pixiu Admin 账号信息（默认管理员 `admin` / `pixiuadmin`）。
- **Pixiu Admin**：提供 REST API（`:8081`）、React 管理控制台（`:8088`）与 xDS 管理服务（`:18000`）。
- **Pixiu Gateway**：加载 `dgp.filter.http.apiconfig` 与 `dgp.filter.http.dubboproxy` 过滤器，监听 `:8888`，动态同步 etcd 中发布的路由并将 HTTP 请求转换为 Dubbo 泛化调用。

## 目录结构

- `provider/main.go`：示例 Dubbo Provider 源码
- `route-binding.yaml`：`AdminRouteBinding` 示例配置（`GET /api/v1/users/:id` -> `UserProvider / com.example.UserService#GetUser`）
- `pixiu-local.yaml`：本地直接启动 Pixiu Gateway 使用的配置文件
- `pixiu-docker.yaml`：Docker Compose 模式下 Pixiu Gateway 使用的配置文件
- `docker-compose.yml`：自包含 Compose 编排文件（通过 `PIXIU_REPO_DIR` 挂载本地 `dubbo-go-pixiu` 仓库）
- `demo.sh`：本地一键启动并完成端到端校验的脚本

---

## 方式一：本地一键脚本

### 前置依赖

- 本地 [`apache/dubbo-go-pixiu`](https://github.com/apache/dubbo-go-pixiu) 仓库（默认读取同级目录 `../dubbo-go-pixiu`，可通过 `PIXIU_REPO_DIR` 指定）
- Go（版本匹配 `go.mod`）
- `etcd`、`mysql`（MySQL 服务已启动，或通过环境变量覆盖连接信息）
- `curl`、`python3`
- Node.js 与 npm（仅 `--serve` / `--with-web` 启动前端时需要）

### 1. 一键自动化端到端校验

在 `dubbo-go-pixiu-samples` 根目录执行：

```bash
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh
```

脚本会自动初始化独立演示库 `pixiu_http_dubbo_demo`、启动 `etcd`（若未运行）、启动 Dubbo Provider + Admin + Pixiu Gateway、执行 **校验 -> 预览 -> 保存草稿 -> Diff -> 原子发布 -> 历史查询**，并校验网关转发结果：

```bash
curl -i http://127.0.0.1:8888/api/v1/users/42
# {"application":"UserProvider","group":"stable","id":"42","name":"pixiu-demo-user-42","version":"1.0.0"}
```

### 2. 启动 Web 控制台交互体验

```bash
PIXIU_REPO_DIR=../dubbo-go-pixiu ./admin/http-to-dubbo/demo.sh --serve --no-seed
```

访问 [http://127.0.0.1:8088/login](http://127.0.0.1:8088/login)（`admin` / `pixiuadmin`），在 **API 路由** 中填写或粘贴 `route-binding.yaml` 并发布，再执行 `curl -i http://127.0.0.1:8888/api/v1/users/42` 验证转发。

---

## 方式二：Docker Compose 编排

在 `dubbo-go-pixiu-samples` 根目录启动完整容器栈（`PIXIU_REPO_DIR` 指向本地 `apache/dubbo-go-pixiu` 目录，默认 `../../../dubbo-go-pixiu`）：

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml up -d --build
```

登录 [http://127.0.0.1:8088/login](http://127.0.0.1:8088/login)（`admin` / `pixiuadmin`）创建并发布 `route-binding.yaml` 后验证：

```bash
curl -i http://127.0.0.1:8888/api/v1/users/42
```

停止并清理：

```bash
PIXIU_REPO_DIR=/path/to/dubbo-go-pixiu docker compose -f admin/http-to-dubbo/docker-compose.yml down --remove-orphans
```
