# MDNote

MDNote 是面向个人的私有化 Markdown 云笔记，提供三栏编辑、中英文全文检索、回收站、收藏及 Markdown 导入导出。详见 [项目设计说明](MDNote-项目设计说明.md)、[存储与 API](docs/stage-1.md) 和 [阶段 6 使用说明](docs/stage-6.md)。

## 本地启动

工具版本见 [.tool-versions](.tool-versions)。本机验证使用 Erlang/OTP 28.5、Elixir 1.19.5（OTP 28 构建）和 Node.js 24.15.0。Windows 安装便携工具链后，将 Erlang 和 Elixir 的 `bin` 目录加入当前终端的 PATH 即可。

```sh
mix local.hex --force
mix local.rebar --force
mix deps.get
mix ecto.setup
npm --prefix frontend ci
npm --prefix frontend run build
mix phx.server
```

首次使用前初始化账户，然后打开 `http://127.0.0.1:4000` 登录。Phoenix 同源提供页面、API 和 Vditor 资源。阶段 0 的样本验证页在 `/stage0`。开发时可在 Phoenix 运行期间启动 `npm --prefix frontend run dev`，从 Vite 页面访问同一个后端。后端端口通过 `PORT` 配置，Vite 代理目标通过 `MDNOTE_BACKEND_URL` 配置。

Windows PowerShell 可用 `mix.bat` 和 `npm.cmd` 调用相同命令。若通过 Elixir 官方 Windows 安装脚本安装到默认用户目录，可为当前 PowerShell 会话设置 PATH：

```powershell
$installs = "$env:USERPROFILE\.elixir-install\installs"
$env:PATH = "$installs\elixir\1.19.5-otp-28\bin;$installs\otp\28.5\bin;$env:PATH"
```

## 初始化账户

执行 `mix ecto.setup` 后，在本机 PowerShell 中创建账户。

```powershell
$env:MDNOTE_INITIAL_PASSWORD = Read-Host 'MDNote 初始密码' -MaskInput
try {
  mix.bat mdnote.create_user USERNAME
} finally {
  Remove-Item Env:MDNOTE_INITIAL_PASSWORD
}
```

选择至少 12 个字符的密码。命令只创建一次账户。登录后，先创建笔记本，再新建笔记。正文编辑后自动保存，也可用「保存」或 Ctrl+S／⌘S 立即提交。顶部搜索可查标题和正文，结果显示在笔记列表中。编辑器工具栏提供插入附件和大纲。接口与恢复步骤见 [阶段 1 存储与 API](docs/stage-1.md) 和 [阶段 4 验收记录](docs/stage-4.md)。

## 测试

```sh
mix format --check-formatted
mix test
npm --prefix frontend run build
npm --prefix frontend exec -- playwright install chromium
npm --prefix frontend run test:e2e
```

浏览器测试按套件建立并清理独立的 SQLite 文件、Markdown 目录和测试账户，启动默认端口为 `4177` 的 Phoenix。可设置 `MDNOTE_BROWSER_CHANNEL=msedge` 使用本机 Edge，或设置 `MDNOTE_TEST_PORT` 更换测试端口。编辑专项使用 `--editing-only`，检索与稳定性专项使用 `--stability-only`，笔记管理和设置专项使用 `--management-only`。

样本在 `priv/stage0/`，开发及测试 SQLite 数据在 `data/`，前端构建产物在 `priv/static/`。Markdown 正文和附件分别存于 `DATA_DIR/notebooks/`、`DATA_DIR/attachments/`。开发默认数据根目录为 `data/library-dev/`，可用 `DATA_DIR` 和 `DATABASE_PATH` 指定独立数据根目录与 SQLite 文件。

## 构建、群晖部署和备份恢复

版本化镜像、一条命令安装或升级及离线部署包见 [发布与部署说明](docs/release.md)。

生产发布使用单容器 Phoenix Release。开发机通过 `sh scripts/build-image.sh` 构建 `mdnote:0.2.0` 的 `linux/amd64` 镜像，再用 `sh scripts/export-image.sh mdnote:0.2.0 dist/mdnote-0.2.0-linux-amd64.tar` 导出给群晖离线导入。Compose 运行参数见 [.env.example](.env.example)，容器的数据挂载包含 SQLite、Markdown、附件、回收站和恢复日志。

当前发布包和旧库升级流程见 [0.2.0 整体验收](docs/acceptance.md)。群晖初始化、访问地址、版本回退及恢复演练见 [阶段 5 部署和恢复](docs/stage-5.md)。
