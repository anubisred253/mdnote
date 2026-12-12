# MDNote

**面向个人的自托管 Markdown 笔记。**

MDNote 将多级笔记本、三栏工作区和 Markdown 编辑器整合到一个浏览器应用中。电脑和手机访问同一个服务端笔记库。笔记正文和附件以普通文件保存在自己的服务器上，可随时迁移或用其他工具读取。

![MDNote 桌面工作区，包含笔记本树、笔记列表和 Markdown 编辑器](docs/images/workspace.png)

## 核心功能

### 笔记组织与检索

多级笔记本构成目录树，笔记支持新建、复制、重命名和跨目录移动。工作区提供全部笔记、最近编辑、收藏和回收站视图，笔记列表支持按标题、创建时间或更新时间排序。被删除的笔记和笔记本可以恢复，恢复时可选择目标目录和名称。

全文检索涵盖笔记标题和正文，支持中文片段和不区分大小写的英文匹配。搜索结果附带正文摘要和所属笔记本。

### 编辑与附件

Markdown 编辑器支持即时渲染、所见即所得、源码与预览分屏三种模式。常用表格、任务列表、代码块、数学公式和 Mermaid 图表可随正文呈现，长文支持文档大纲。

编辑内容自动保存。修订校验防止不同浏览器窗口用旧版本覆盖已保存的修改，冲突草稿可以另存为新笔记。图片和其他附件以原始文件保存，正文使用可迁移的相对链接。笔记或笔记本移动后，系统会更新受管理的附件链接。

### 导入导出与界面

导入支持 UTF-8 Markdown 文件以及含附件的多级目录。单篇无附件的笔记可以导出为 `.md`，含附件的笔记、笔记本和整个笔记库可以打包为 ZIP。归档保留笔记目录及正文引用的附件。

桌面端采用笔记本、笔记列表、编辑器三栏布局，移动端采用逐栏导航。主题、正文字体、字号和阅读宽度由当前浏览器独立保存。

## 系统架构

```mermaid
flowchart LR
    browser["浏览器<br/>Vue 3 · Vditor"]
    subgraph service["单个 MDNote 容器"]
        endpoint["Bandit · Phoenix<br/>静态资源 / JSON API"]
        library["笔记库服务<br/>修订校验 / 操作恢复"]
        endpoint --> library
    end
    subgraph storage["宿主机持久化目录"]
        sqlite[("SQLite<br/>账户、目录、元数据和索引")]
        files["文件系统<br/>Markdown、附件和回收站"]
    end
    browser <-->|"同源 HTTP / HTTPS"| endpoint
    endpoint -->|"登录和会话"| sqlite
    library -->|"Ecto"| sqlite
    library --> files
```

前端采用 Vue 3、TypeScript 和 Vite。前端构建产物及 Vditor 渲染资源与 Elixir/Phoenix Release 一起打包，由同一服务提供网页、API 和附件访问。生产部署只需一个容器及一个持久化数据目录。

**正文与元数据。** 每个笔记本对应文件目录，每篇笔记对应一个 UTF-8 Markdown 文件。SQLite 以稳定 ID 关联目录、笔记和附件，并保存账户、修订号和可重建的搜索索引。Markdown 文件是笔记正文的来源。

**写入与恢复。** 笔记库服务串行处理变更。保存时检查修订号和文件哈希，记录操作意图后写入文件、提交元数据并更新索引。写入中断后，服务根据操作日志和文件状态恢复。跨组件的维护细节见 [开发指南](docs/development.md#存储和故障恢复)。

### 数据目录

```text
data/
├── mdnote.db        SQLite 数据库
├── notebooks/      Markdown 正文和笔记本目录
├── attachments/    原始附件文件
├── trash/          回收站
└── runtime/        操作日志与恢复暂存
```

每个运行实例使用独立数据目录。数据目录的完整备份覆盖账户、回收站和全部附件。恢复整个部署时，还需保留部署配置。导出用于交换或迁移笔记。恢复步骤见 [备份、恢复与回退](docs/release.md#备份恢复与回退)。

## 部署与发布

MDNote 以带版本号的 `linux/amd64` 镜像交付，支持 Docker Compose v2，已在 x86-64 群晖上完成离线部署验证。发布到镜像仓库的版本可通过单条命令安装或升级；离线环境可使用同版本的镜像 TAR 和校验文件。

安装初始化单一账户。升级会先备份数据，然后切换镜像并沿用原数据目录和账户。默认监听部署主机的回环地址 8780 端口，也可配置局域网绑定。平台要求、命令和回退流程见 [部署与发布指南](docs/release.md)。

## 开发

| 路径 | 内容 |
| --- | --- |
| `frontend/` | Vue 工作区、Vditor 集成与浏览器测试 |
| `lib/mdnote_web/` | HTTP 服务、会话、API 及附件响应 |
| `lib/mdnote/` | 笔记库、账户、检索及数据恢复 |
| `priv/repo/migrations/` | SQLite 数据迁移 |
| `scripts/` | 构建、部署、备份与恢复脚本 |

工具链版本见 [.tool-versions](.tool-versions)。本地启动、账号初始化与测试见 [开发指南](docs/development.md)。
