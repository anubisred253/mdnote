# 阶段 5 离线部署和恢复

本文构建命令与验收结果对应阶段 5 的 0.1.0。当前发布包和旧库升级流程见 [0.2.0 整体验收](acceptance.md)。

## 发布构建

在装有 Docker 的 Linux 开发机或 Windows WSL 2 内运行以下命令。构建使用锁定的应用依赖，生成 `linux/amd64` 镜像。前端由 Node 编译，Phoenix Release 随镜像提供静态页面及 Vditor 资源。群晖从 TAR 导入镜像，通过 Compose 启动。[Phoenix Release 文档](https://phoenix.hexdocs.pm/releases.html)

```sh
mkdir -p dist
sh scripts/build-image.sh mdnote:0.1.0
sh scripts/export-image.sh mdnote:0.1.0 dist/mdnote-0.1.0-linux-amd64.tar
```

首次传输需要镜像 TAR、同名的 `.sha256` 文件、`compose.yaml`、`.env.example` 和 `scripts/` 目录。每个发布版本使用单独的镜像标签，并保留上一版的 TAR。

## 群晖部署

在独立的部署目录中执行以下命令。操作账户需能访问本机 Docker。脚本支持 Compose v2 的 `docker compose` 和群晖提供的 `docker-compose`。

```sh
cd /volume1/docker/mdnote
(umask 077; set -C; secret=$(openssl rand -hex 32) &&
  { sed '/^SECRET_KEY_BASE=/d' .env.example; printf 'SECRET_KEY_BASE=%s\n' "$secret"; } > .env)
install -d -m 0750 -o 10001 -g 10001 ./data
# 按实际访问方式编辑 .env
sh scripts/deploy-nas.sh mdnote-0.1.0-linux-amd64.tar
```

- `MDNOTE_IMAGE` 选择已经离线导入的镜像标签。部署脚本校验 SHA-256，导入 TAR，确认镜像架构，然后等待健康检查。Compose 禁用镜像拉取。[Compose 服务配置](https://docs.docker.com/reference/compose-file/services/#pull_policy)
- `MDNOTE_DATA_DIR` 默认指向部署目录下的 `./data`。容器以 `MDNOTE_UID` 和 `MDNOTE_GID` 运行，两者默认均为 `10001`。请为新数据目录准备匹配的属主与写权限。每个实例使用自己的数据目录。
- `MDNOTE_BIND_IP` 默认是 NAS 回环地址，端口由 `MDNOTE_PORT` 指定。局域网或 OpenVPN 直连时，将绑定地址设成 NAS 的实际内网 IPv4，将 `MDNOTE_PUBLIC_URL` 设成浏览器访问的完整来源，例如 `http://192.168.1.50:8780`。通过 HTTPS 反向代理时填代理后的 HTTPS 地址，应用会设置 Secure 会话 cookie。代理与容器之间的连接地址依据现有网络配置填写。
- `SECRET_KEY_BASE` 需至少 64 字节。保存真实 `.env` 的独立副本，避免在更新时更换密钥。应用启动时执行 SQLite 迁移，迁移失败会阻止 HTTP 服务启动。

应用启动并健康后，执行一次账户初始化。下面以群晖的 `docker-compose` 为例。输入的密码从标准输入传入，至少 12 个字符。

```sh
(
  trap 'stty echo' EXIT
  printf 'MDNote initial password: ' >&2
  stty -echo
  IFS= read -r password || exit 1
  stty echo
  printf '\n' >&2
  printf '%s\n' "$password" | docker-compose exec -T \
    -e MDNOTE_INITIAL_USERNAME=USERNAME mdnote /app/bin/mdnote eval \
    'MDNote.Release.create_user()'
)
```

再次执行账户初始化会明确提示账户已存在。可用 `docker-compose ps`、`docker-compose logs --tail=100 mdnote` 和 `/healthz` 获取状态。SQLite 位于 `data/mdnote.db`，正文和附件位于 `data/notebooks/` 与 `data/attachments/`，文件恢复日志位于 `data/runtime/`。

## 备份、恢复和版本回退

在 Compose 部署目录中执行备份命令。备份会短暂停止应用，把 Markdown、附件、SQLite 及其旁路文件和文件恢复日志一起归档。脚本在退出时恢复原先正在运行的服务。归档路径需在业务数据目录之外。将归档和 `.env` 分别保存在受保护的位置，并把备份复制到独立设备。

```sh
mkdir -p backups
sh scripts/backup.sh "backups/mdnote-$(date +%Y%m%d-%H%M%S).tar.gz"
sh scripts/restore.sh /path/to/mdnote-backup.tar.gz ./restored-data
```

使用本应用生成的归档。恢复要求目标目录尚不存在，并给恢复数据设置容器的 UID/GID。若实例使用自定义 UID/GID，运行恢复脚本时一并指定 `MDNOTE_UID` 和 `MDNOTE_GID`。要启用恢复数据，先在独立 Compose 项目中使用单独的端口和恢复目录验证登录、笔记、附件和搜索。确认后，停止原项目，修改原配置的 `MDNOTE_DATA_DIR` 再启动。原数据目录可用于回退。

升级前先完成备份。随后更新 `.env` 的镜像标签，传输新 TAR 并运行部署脚本。若需要回退，使用上一版本镜像和升级前归档恢复出的独立数据目录，避免旧程序接触已迁移的库。部署目录的脚本会串行执行部署与备份操作。

## 验收结果

| 检查 | 实测结果 |
| --- | --- |
| 构建与回归 | 构建并导出 MDNote 0.1.0 的 `linux/amd64` Phoenix Release 镜像。后端 35 项和 Edge 浏览器回归 14 项通过。设置 HTTPS 来源会启用 Secure cookie，启动遇到只读数据目录会失败。 |
| 群晖离线导入 | 在 DSM 7.2.1、Intel i3-4150T、Docker Engine 24.0.2、Compose v2.20.1 上，通过 SHA-256 校验、本地 TAR 导入和 Compose 健康检查。 |
| 局域网端口 | 开发机上的 Edge 从局域网访问测试端口 18781，登录、全文检索、编辑区加载和图片显示通过。首次初始化账户成功，重复初始化被拒绝。 |
| 持久化 | 删除并重建容器后，通过相同账户登录，笔记本、中文 Markdown 文件、修订号和附件字节均一致。 |
| 备份恢复 | 停机归档后在原库写入一条标记，再用独立目录和独立 Compose 项目打开恢复库。恢复库保留归档时的账户、正文、修订号、搜索结果和附件，备份后的标记仍只在原库。恢复脚本拒绝覆盖已有数据目录。 |
| 清理 | 删除本次测试的容器、Compose 网络、镜像标签、数据目录、备份和上传包。复查临时目录已移除且测试端口已关闭，NAS 设置保持原样。 |

访问验收覆盖局域网。OpenVPN 和 DSM HTTPS 反向代理的实机访问仍待验证。阶段 6 再处理回收站、收藏、导入导出及界面设置。
