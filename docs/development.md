# MDNote 开发指南

## 启动

工具链版本见 [.tool-versions](../.tool-versions)。在仓库根目录安装依赖、初始化开发库并构建前端。

```sh
mix local.hex --force
mix local.rebar --force
mix deps.get
mix ecto.setup
npm --prefix frontend ci
npm --prefix frontend run build
```

在开发库创建一个账户。通过终端输入至少 12 个字符的密码。

```bash
(
  read -r -s -p 'MDNote password: ' MDNOTE_INITIAL_PASSWORD
  printf '\n'
  export MDNOTE_INITIAL_PASSWORD
  mix mdnote.create_user admin
)
```

Windows PowerShell 可以用以下命令初始化。其他示例中的 `mix` 和 `npm` 可分别用 `mix.bat` 和 `npm.cmd` 运行。

```powershell
$env:MDNOTE_INITIAL_PASSWORD = Read-Host 'MDNote 初始密码' -MaskInput
try {
  mix.bat mdnote.create_user admin
} finally {
  Remove-Item Env:MDNOTE_INITIAL_PASSWORD
}
```

运行 `mix phx.server`，然后打开 [开发实例](http://127.0.0.1:4000)。也可另开终端运行 `npm --prefix frontend run dev`，从 Vite 页面访问同一后端。用 `PORT` 配置后端端口，用 `MDNOTE_BACKEND_URL` 配置 Vite 代理目标。

开发数据默认在仓库的 `data/` 下。需要隔离时，启动和初始化前同时设置 `DATA_DIR` 与 `DATABASE_PATH`。构建产物写入 `priv/static/`。

## 测试

```sh
mix format --check-formatted
mix test --warnings-as-errors
npm --prefix frontend run build
npm --prefix frontend exec -- playwright install chromium
npm --prefix frontend run test:e2e
```

浏览器测试使用临时 SQLite 文件、笔记目录与账号。可用 `MDNOTE_TEST_PORT` 更换默认的 4177 端口，或用 `MDNOTE_BROWSER_CHANNEL=msedge` 使用本机 Edge。[部署测试](release.md#独立验证)单独在一次性 Docker 环境运行。

## 存储和故障恢复

SQLite 保存笔记 ID、相对路径、修订号和文件哈希，Markdown 文件保存正文。笔记变更通过同一服务端队列执行。每次保存携带 `base_revision`，旧修订会收到 `409 revision_conflict`。管理中的文件由 MDNote 修改；已有外部改动可能触发 `409 external_change`。

跨文件与数据库的操作使用 `library_operations` 记录意图，并在 `runtime/journal/` 保留暂存文件。恢复时按意图继续文件操作、重建索引或清理已提交的暂存。遇到 `503 recovery_required` 时，先停止并备份整个数据目录，再根据日志中的操作 ID 核对意图和文件状态。

附件使用库内相对路径。跨目录层级移动笔记时，应用会调整受管理的 Markdown 附件链接。共享附件在删除笔记后保留。检索索引可以从应用界面重建。
