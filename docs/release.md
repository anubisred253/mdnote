# MDNote 镜像发布与部署

源码、部署包和镜像分别管理。每个发布版本提供一个 `linux/amd64` 镜像、同一镜像的离线 TAR 及其 SHA-256 校验文件，以及包含 Compose 和运维脚本的部署包。所有命令使用明确的版本号。

部署脚本需要 POSIX shell、Docker Compose v2 和可写的宿主机目录。在群晖上，脚本会自动选择 Docker Compose 插件或独立的 `docker-compose` 命令。以下 `/opt/mdnote` 是示例路径，群晖可换成 `/volume1/docker/mdnote` 等实际部署目录。

## 联网安装与升级

以下命令适用于对应版本已发布、主机可访问 GitHub 和 GHCR 的情况。以有 Docker 权限且能创建数据目录的账户运行。默认发布到主机回环地址的 8780 端口。需要从局域网访问时，可将命令中的 `sudo sh` 换成 `sudo env MDNOTE_BIND_IP=192.168.1.50 sh`，地址填目标主机的实际局域网 IPv4。

```sh
v=0.2.0; curl -fsSL "https://github.com/anubisred253/mdnote/releases/download/v$v/mdnote-setup.sh" -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh install /opt/mdnote "$v"
```

安装会提示输入首个账户的密码，创建独立目录和会话密钥，再启动服务并初始化账户。账户名默认为 `admin`。如需自定义，可将命令中的 `sudo sh` 换成 `sudo env MDNOTE_USERNAME=alice sh`。

```sh
v=0.2.1; curl -fsSL "https://github.com/anubisred253/mdnote/releases/download/v$v/mdnote-setup.sh" -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh upgrade /opt/mdnote "$v"
```

把示例版本换成已发布的目标版本。升级使用原项目路径和 Compose 配置。脚本获取镜像后会短暂停机，将旧 `.env` 与数据归档保存在项目的 `backups/` 中，再切换镜像并等待健康检查。可通过 `MDNOTE_BACKUP_DIR` 指定其他备份位置。若新版本启动失败，脚本会停止新容器并报告备份路径。恢复步骤见 [备份、恢复与回退](#备份恢复与回退)。

## 离线安装与升级

把同一版本的部署包、镜像 TAR 和镜像的 `.sha256` 文件传到目标主机。解压部署包，运行以下命令。将 `install` 换为 `upgrade` 即可升级已有项目。

```sh
sudo sh scripts/mdnote.sh install /opt/mdnote ghcr.io/anubisred253/mdnote:0.2.0 /path/to/mdnote-0.2.0-linux-amd64.tar
```

归档中的标签须与命令指定的镜像一致。现有裸标签离线包可使用包内实际标签，例如 `mdnote:0.2.0`。

## 备份、恢复与回退

手动备份时，在 **Compose 项目目录**运行部署包中的 `backup.sh`。应用会短暂停机，待归档完成后恢复原运行状态。备份目的目录需已存在，并位于业务数据目录之外。

```sh
cd /opt/mdnote
sudo sh /path/to/mdnote-deploy/scripts/backup.sh "/path/to/backups/mdnote-$(date +%Y%m%d-%H%M%S).tar.gz"
```

同时保存 `.env`、`compose.yaml` 和对应版本的镜像。配置里包含会话签名密钥，应限制访问。

```sh
sudo sh /path/to/mdnote-deploy/scripts/restore.sh /path/to/backups/mdnote.tar.gz /opt/mdnote/restored-data
```

恢复目标必须是一个尚未存在的目录。自定义容器用户时，执行恢复脚本需同时指定 `MDNOTE_UID` 和 `MDNOTE_GID`。在独立项目和端口验证恢复结果后，再决定是否切换正式项目的数据挂载。需要回退版本时，使用升级前的镜像和配置，将 `MDNOTE_DATA_DIR` 指向恢复目录。

## 维护者发布流程

完成测试后更新 `mix.exs` 的版本，提交并推送对应的 `vX.Y.Z` 标签。GitHub Actions 会构建带版本号的镜像，通过同一个本地镜像生成 TAR 和校验文件，推送到 GHCR，并发布 GitHub Release 资产。供公众使用的 GHCR 包需要将可见性设为公开。工作流保留已发布的镜像版本标签。[GitHub 容器镜像仓库文档](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)

在已有本地镜像的情况下，可单独生成部署包与离线镜像归档。

```sh
sh scripts/release-assets.sh 0.2.0 mdnote:0.2.0 dist/releases/v0.2.0
```

相关 Docker 命令见 [镜像导出文档](https://docs.docker.com/reference/cli/docker/image/save/)。

## 独立验证

在一次性 Linux Docker 环境载入 `mdnote:0.1.0`、`mdnote:0.2.0` 与 `registry:3` 后，可运行 `sh test/deployment.sh`。测试会启动本地镜像仓库，验证联网安装、旧库升级和恢复，再关闭仓库并从 TAR 安装。
