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
uv sync

cd frontend
pnpm install
cd ..
```

如果 `pnpm install` 报 `ERR_PNPM_CMD_SHIM_READ_MANIFEST` 或 `untrusted mount point`，原因通常是本机 pnpm 12 自动切换到项目固定的 `pnpm@10.30.3` 时读不到 `%LOCALAPPDATA%\pnpm\package-manager-store`。可临时绕过：

```powershell
cd frontend
pnpm install --pm-on-fail=ignore
cd ..
```

更彻底的办法是安装/使用项目固定版本 `pnpm@10.30.3`。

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
