# MDNote

**部署在自己服务器上的私人云笔记。**

MDNote 面向个人使用。用一个账户在电脑、手机和平板的浏览器里访问同一套笔记库，服务可以运行在家里的 NAS、Linux 小主机或云服务器上。普通笔记以 UTF-8 Markdown 保存，附件和数据库也存放在自己管理的目录里。需要额外保护的笔记可以单独加密。

[下载安装](https://github.com/anubisred253/mdnote/releases/latest) · [功能](#功能) · [快速部署](#快速部署) · [数据与备份](#数据与备份) · [系统架构](#系统架构) · [源码与许可证](#源码与许可证)

![MDNote 桌面工作区，左侧为笔记本树，中间为笔记列表，右侧为 Markdown 编辑器](docs/images/workspace.png)

## 功能

| 功能 | 说明 |
| --- | --- |
| 笔记组织 | 多级笔记本可整理日志、资料和项目记录。笔记支持重命名、移动和收藏，可按标题、创建时间和更新时间排序。 |
| Markdown 编辑 | 支持即时渲染、所见即所得、源码与预览分屏。可编辑表格、任务列表、代码块、数学公式和 Mermaid 图表，长文可用大纲跳转。 |
| 自动保存 | 保存时校验修订版本，避免旧窗口覆盖较新的内容。普通笔记发生编辑冲突时可将草稿另存为新笔记。 |
| 附件 | 可选取、粘贴或拖入文件。正文使用相对链接，移动笔记或笔记本时会更新受管理的附件引用。 |
| 全文检索 | 搜索普通笔记的标题和正文，支持中文片段以及忽略大小写的英文匹配。加密笔记只匹配标题，搜索结果隐藏正文摘要。 |
| 单篇加密 | 给笔记单独设定密码，服务端加密正文和托管附件。重新打开时需要解锁，也可用原笔记密码取消加密。 |
| 回收站 | 笔记和笔记本可以还原，并可选择恢复位置和名称。支持逐项彻底删除，也可以确认后一次清空。 |
| 导入与导出 | 可导入 UTF-8 Markdown 文件，或导入包含附件的多级目录。单篇可导出为 Markdown 或 ZIP，笔记本和整个笔记库可导出 ZIP。 |
| 桌面与移动端 | 桌面使用笔记本、笔记列表、编辑器三栏布局，窄屏使用逐栏导航。主题、字体、字号和阅读宽度保存在当前浏览器。 |

加密笔记的标题和所属笔记本仍然可见。加密和解锁在服务端完成，笔记密码独立于账户密码。整个笔记库的备份保留密文，恢复后仍需原笔记密码。批量 Markdown 导出会跳过加密笔记，单篇加密笔记解锁并确认后可导出明文。

## 快速部署

需要 Linux（Intel、AMD 或 64 位 ARM）、Docker 和 Docker Compose v2。群晖使用 Container Manager。联网安装从 GitHub 下载部署文件，从 GitHub Container Registry（GHCR）拉取与主机架构匹配的镜像。

### 安装

```sh
curl -fsSL https://github.com/anubisred253/mdnote/releases/latest/download/mdnote-setup.sh -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh install /opt/mdnote
```

首次安装会初始化唯一的登录账户。默认用户名为 `admin`，密码由你在安装时设定，至少 **12 个字符**。默认监听服务器本机的 `127.0.0.1:8780`。群晖可以用 `/volume1/docker/mdnote` 作为安装目录。需要从其他设备访问时，按部署指南配置局域网监听地址或 HTTPS 反向代理。 [部署与发布指南](docs/release.md#联网安装与升级)

### 升级

```sh
curl -fsSL https://github.com/anubisred253/mdnote/releases/latest/download/mdnote-setup.sh -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh upgrade /opt/mdnote
```

填写现有项目的目录。升级脚本会先准备目标镜像，再短暂停止服务，在项目的 `backups/` 保存升级前的笔记库和 `.env`。随后切换镜像并检查服务状态，沿用现有数据、登录账户和访问端口。

### 离线部署

在 [GitHub Releases](https://github.com/anubisred253/mdnote/releases/latest) 下载同一版本的部署包、对应架构的镜像 TAR 及其 SHA-256 校验文件。把它们传到目标主机后即可离线安装或升级。 [离线安装与升级](docs/release.md#离线安装与升级)

## 数据与备份

标准安装目录以下用 `/opt/mdnote` 举例。群晖如果安装在 `/volume1/docker/mdnote`，备份就在 `/volume1/docker/mdnote/backups`。

```text
/opt/mdnote/
├── compose.yaml              容器定义
├── .env                      镜像标签、监听地址和会话密钥
├── .mdnote-maintenance.lock   运维操作锁
├── data/                     正式笔记库
│   ├── mdnote.db              SQLite 数据库
│   ├── notebooks/             笔记本目录与笔记正文
│   ├── attachments/           普通及加密附件
│   ├── trash/                 回收站文件
│   └── runtime/               文件操作暂存
└── backups/                  升级时创建的默认备份目录
```

部署脚本随发布包提供。安装完成后，日常使用只需要访问网页，备份和恢复脚本可以从部署包中调用。

- **导出用于取出笔记。** 通过 Markdown 或 ZIP 阅读、交换或迁移内容。
- **备份用于恢复整个实例。** 完整的 `data/` 归档包含账户、笔记、附件和回收站。另保存 `.env`、`compose.yaml` 以及对应的镜像版本，回退时先恢复到独立目录。 [备份、恢复与回退](docs/release.md#备份恢复与回退)

SQLite 和笔记文件共同构成正式库。日常请用 MDNote 编辑，或将文档导出后再用外部编辑器修改。

## 系统架构

```mermaid
flowchart LR
    client["浏览器<br/>Vue 3 · TypeScript · Vditor"]
    subgraph service["MDNote 容器"]
        api["Elixir · Phoenix · Bandit<br/>网页、JSON API 和附件"]
        library["笔记库<br/>修订校验、索引与恢复"]
        api --> library
    end
    subgraph data["宿主机持久化目录 data/"]
        db[("SQLite<br/>账户、目录、元数据与搜索索引")]
        files["文件系统<br/>Markdown、附件与回收站"]
    end
    client <-->|"HTTP / HTTPS"| api
    api --> db
    library --> db
    library --> files
```

前端构建产物和编辑器渲染资源随镜像打包。一个容器提供网页、JSON API 和附件访问，SQLite 与文件目录保存在宿主机。部署不需要另建数据库服务。

服务端串行处理笔记库变更。文件与数据库需要一起更新时，服务先写操作记录，再变更文件、提交元数据和更新索引。异常中断后按操作记录继续处理。 [存储和故障恢复](docs/development.md#存储和故障恢复)

## 源码与许可证

MDNote 的源码和官方发布包在 GitHub 公开提供，用户可以下载安装并自行托管。项目目前**尚未采用开源许可证**。源码公开供查看，项目也尚未通过开源许可证授予修改、再分发或商用的权限。第三方组件沿用各自的许可证。 [GitHub 关于仓库许可的说明](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository)

原仓库由项目维护者管理。当前关闭了外部拉取请求、Issues 和 Discussions。

### 开发与发布

- `frontend/` 存放 Web 工作区、编辑器集成和浏览器测试。
- `lib/mdnote_web/` 提供 HTTP 接口、账户会话和附件访问。
- `lib/mdnote/` 实现账户、笔记库、全文检索和存储恢复。
- `priv/repo/migrations/` 管理 SQLite 结构，`scripts/` 提供构建、部署和备份脚本。

工具链版本见 [.tool-versions](.tool-versions)，本地运行和测试见 [开发指南](docs/development.md)。GitHub Actions 从版本标签构建和验证镜像，生成同版离线 TAR 与部署包。 [维护者发布流程](docs/release.md#维护者发布流程)
