# Windows 11 本机运行命令

目标：项目源码在 Windows 11 本机运行；PostgreSQL 使用远端 Docker 实例。

## 0. 连接信息与敏感信息处理

- PostgreSQL 地址：`<数据库主机>:5432`
- 账号：`postgres`
- 密码：**不记录明文**。只在本地根目录 `.env` 中填写，不要写入 `.zhong/`，不要提交 git。
- 数据库：`tracecat`，需新建，不要复用 LobeHub 数据库。
- `.zhong/` 文档可纳入版本管理，但真实主机、账号和密码等敏感值必须先替换为占位符。

## 1. 在 Linux 服务器上准备数据库（一次性）

以下命令在 Linux 服务器的 Docker 宿主机执行，不在 Windows 执行。

检查 pgvector：

```bash
docker exec -it lobe-postgres psql -U postgres -d postgres -c \
  "SELECT name, default_version, installed_version FROM pg_available_extensions WHERE name = 'vector';"
```

如果 `vector` 不存在，先按环境记录里的方案安装 pgvector。然后建库并启用扩展：

```bash
docker exec -it lobe-postgres psql -U postgres -d postgres -c \
  "CREATE DATABASE tracecat;"

docker exec -it lobe-postgres psql -U postgres -d tracecat -c \
  "CREATE EXTENSION IF NOT EXISTS vector WITH SCHEMA public;"
```

验证：

```bash
docker exec -it lobe-postgres psql -U postgres -d tracecat -c \
  "SELECT extname, extversion FROM pg_extension WHERE extname = 'vector';"
```

## 2. Windows 本机准备工具

在 PowerShell 中、仓库根目录执行（不要用 Bash）：

```powershell
cd <仓库根目录>

node --version
# 需要 >=22；当前 v24.22.0 已满足，无需切换

uv python install 3.12
uv sync --frozen

cd frontend
pnpm install
cd ..
```

项目已移除 `packageManager` 版本锁定，直接使用当前安装的 pnpm。

为兼容 pnpm 12，`frontend/pnpm-workspace.yaml` 现在承担这些配置：

- `nodeLinker: hoisted`：避免符号链接导致的 `untrusted mount point`（os error 448）
- `minimumReleaseAge: 10080`：从 `.npmrc` 迁移来的 7 天冷却期
- `allowBuilds`：`@parcel/watcher`、`core-js`、`esbuild` 允许运行构建脚本
- 原 `package.json` 里的 `pnpm.overrides` / `pnpm.peerDependencyRules` 也已迁到该文件

这样 `pnpm install` 可以直接完成，不需要额外参数。

### 2.1 `uv sync` 加速（重要，已验证思路）

本仓库的 `pyproject.toml` 使用相对时间冷却期：

```toml
exclude-newer = "7 days"
```

`uv.lock` 里对应记录为：

```toml
exclude-newer-span = "P7D"
```

这意味着“7 天前”这个截止时间会随时间变化。直接执行 `uv sync` 容易触发锁文件刷新/重新解析，因此会明显变慢。当前本机 `uv 0.13.14` 已支持这个配置，不需要改 `pyproject.toml`；之前说过先不要修这个配置，仍按该决定执行。

日常同步一律优先使用：

```powershell
cd <仓库根目录>
uv sync --frozen
```

`--frozen` 表示直接使用现有 `uv.lock`，不更新锁文件。不要用 `--locked` 来加速：它仍会检查 lockfile 是否保持不变，通常更慢。

只有确实改了依赖、需要重新生成锁文件时才执行：

```powershell
uv lock
uv sync --frozen
```

如果只想跑服务、不需要 pytest/ruff/ty 等开发工具：

```powershell
uv sync --frozen --no-dev
```

如果跑测试但不需要 `lint` 组里的 `ty`、`types-boto3` 等类型检查依赖：

```powershell
uv sync --frozen --no-group lint
```

当前 `dev` 组通过 `{include-group = "lint"}` 包含了 `lint` 组，所以 `--no-group lint` 可以少装一部分工具。

除非明确需要，不要使用这些会强制变慢的参数：

```powershell
--upgrade
--refresh
--reinstall
--no-cache
```

可选：提高并发。PowerShell 当前会话有效：

```powershell
$env:UV_CONCURRENT_DOWNLOADS = "32"
$env:UV_CONCURRENT_INSTALLS = "16"
$env:UV_CONCURRENT_BUILDS = "8"
uv sync --frozen
```

如果代理或镜像容易被打爆，把 `UV_CONCURRENT_DOWNLOADS` 降到 `16`。

可选：检查和清理缓存。当前观察到的缓存目录是：

```text
C:\Users\zhong\AppData\Local\uv\cache
```

```powershell
uv cache dir
uv cache size
uv cache prune
```

不要把 `UV_CACHE_DIR` 指到网络盘、OneDrive 同步目录或机械盘；不要使用 `--no-cache`。

可选：网络慢或超时较多时，设置镜像、代理和超时。示例中的镜像地址请替换成实际可用的地址：

```powershell
$env:UV_DEFAULT_INDEX = "https://<your-mirror>/simple"
$env:ALL_PROXY = "http://<proxy-host>:<proxy-port>"
$env:UV_HTTP_TIMEOUT = "120"
$env:UV_HTTP_CONNECT_TIMEOUT = "30"
$env:UV_HTTP_RETRIES = "5"
$env:UV_SYSTEM_CERTS = "true"
uv sync --frozen
```

注意：`--frozen` 时 uv 会优先使用 `uv.lock` 里已有的包地址，所以换镜像对已锁定的包不一定立即生效；要完全切到镜像，通常需要重新执行 `uv lock`。

排查慢在哪一步：

```powershell
uv sync --frozen -v
```

按输出大致判断：

- resolving / lock 刷新：优先确认是否漏了 `--frozen`
- downloading：换更快镜像/代理，调 `UV_CONCURRENT_DOWNLOADS`
- building：调 `UV_CONCURRENT_BUILDS`
- installing：调 `UV_CONCURRENT_INSTALLS`，确认 `.venv` 和缓存都在本地 SSD

只想看同步计划、不改环境时：

```powershell
uv sync --frozen --dry-run
```

## 3. 生成并编辑本地配置

仓库根目录已有 `env.ps1`，功能对齐 `env.sh`。在 PowerShell 中执行：

```powershell
cd <仓库根目录>
.\env.ps1
```

如果被执行策略拦截：

```powershell
powershell -ExecutionPolicy Bypass -File .\env.ps1
```

脚本会复制 `.env.example` 为 `.env`，生成必需密钥，并依次询问：

- 是否 production 模式（默认 `y`）
- `PUBLIC_APP_URL`（默认 `localhost`）
- PostgreSQL SSL（默认 `n`）
- 首个 superadmin 邮箱

脚本执行完后，继续手工编辑 `.env` 中的数据库地址和密码。

### 数据库选择

- 未设置 `TRACECAT__DB_URI` 时，代码默认值是 `postgresql+psycopg://postgres:postgres@postgres_db:5432/postgres`，见 `tracecat/config.py:345-348`。
- `postgres_db` 是 Docker Compose 的服务名，Windows 原生运行时解析不了，所以必须显式设置 `TRACECAT__DB_URI`。
- 数据库名就是 URI 最后一段：默认 `/postgres`；本实验用 `/tracecat`，需先在 PostgreSQL 中建好这个库并启用 pgvector。
- `TRACECAT__POSTGRES_USER` / `TRACECAT__POSTGRES_PASSWORD` 只是 `.env.example` 里拼接默认 URI 用的；一旦直接写了 `TRACECAT__DB_URI`，以 URI 为准。
- `TRACECAT__DB_SSLMODE` 建议显式写；代码默认是 `require`，`.env.example` 是 `disable`。
- Temporal dev server 用独立 SQLite 文件，不使用这个 PostgreSQL。

编辑根目录 `.env`，关键项如下。真实密码只写在这里：

```dotenv
TRACECAT__DB_URI=postgresql+psycopg://postgres:<在此填写密码>@<数据库主机>:5432/tracecat
TRACECAT__DB_SSLMODE=disable

PUBLIC_APP_URL=http://localhost:3000
INTERNAL_API_URL=http://localhost:8000
TRACECAT__API_URL=http://localhost:8000
TRACECAT__PUBLIC_APP_URL=http://localhost:3000

NEXT_PUBLIC_APP_URL=http://localhost:3000
NEXT_PUBLIC_API_URL=http://localhost:8000
NEXT_SERVER_API_URL=http://localhost:8000

TEMPORAL__CLUSTER_URL=localhost:7233
TEMPORAL__CLUSTER_NAMESPACE=default

REDIS_HOST=localhost
REDIS_PORT=6379
REDIS_URL=redis://localhost:6379

TRACECAT__BLOB_STORAGE_ENDPOINT=http://localhost:9000
AWS_ACCESS_KEY_ID=<在此填写对象存储访问 Key>
AWS_SECRET_ACCESS_KEY=<在此填写对象存储 Secret>

TRACECAT__EXECUTOR_BACKEND=direct
TRACECAT__AUTH_SUPERADMIN_EMAIL=admin@example.com
```

新建 `frontend/.env.local`：

```dotenv
NEXT_PUBLIC_APP_URL=http://localhost:3000
NEXT_PUBLIC_API_URL=http://localhost:8000
NEXT_SERVER_API_URL=http://localhost:8000
```

## 4. 数据库迁移

数据库可达、pgvector 已启用后，在 Windows 仓库根目录执行：

```bash
uv run python -m tracecat.db.roles migrate
```

## 5. 外部依赖状态

尚未确定最终部署位置，以下依赖仍需逐项实验：

- Redis
- Temporal
- S3 兼容对象存储，例如 MinIO 或 AWS S3

当前不要写死这些服务的运行位置；可先选 Windows/WSL2/远程 Docker 中的一种再补命令。

## 6. 启动核心进程

在 Windows 本机、仓库根目录，分别开终端执行：

```bash
uv run uvicorn tracecat.api.app:app --host 0.0.0.0 --port 8000
```

```bash
uv run python -m tracecat.dsl.worker
```

```bash
uv run python -m tracecat.background.worker
```

```bash
uv run python -m tracecat.executor.worker
```

```bash
pnpm -C frontend dev
```

浏览器打开：

```text
http://localhost:3000
```

## 7. 可选进程

需要时再启动：

```bash
uv run python -m tracecat.mcp
uv run python -m tracecat.agent.litellm
uv run python -m tracecat.agent.worker
uv run python -m tracecat.agent.executor_worker
```
