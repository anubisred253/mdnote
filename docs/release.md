# MDNote 镜像发布与部署

从 0.2.4 起，同一个镜像版本号覆盖 `linux/amd64` 和 `linux/arm64`。Intel、AMD 和 64 位 ARM 的 Linux 主机使用相同的安装与升级命令。每个版本提供一个通用部署包，以及两种架构各自的离线 TAR 和 SHA-256 校验文件。

部署脚本需要 POSIX shell、Docker Compose v2 和可写的宿主机目录。在群晖上，脚本会自动选择 Docker Compose 插件或独立的 `docker-compose` 命令。以下 `/opt/mdnote` 是示例路径，群晖可换成 `/volume1/docker/mdnote` 等实际部署目录。

## 联网安装与升级

以下命令适用于对应版本已发布、主机可访问 GitHub 和 GHCR 的情况。以有 Docker 权限且能创建数据目录的账户运行。默认发布到主机回环地址的 8780 端口。需要从局域网访问时，可将命令中的 `sudo sh` 换成 `sudo env MDNOTE_BIND_IP=192.168.1.50 sh`，地址填目标主机的实际局域网 IPv4。

```sh
curl -fsSL https://github.com/anubisred253/mdnote/releases/latest/download/mdnote-setup.sh -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh install /opt/mdnote
```

安装会提示输入首个账户的密码，创建独立目录和会话密钥，再启动服务并初始化账户。账户名默认为 `admin`。如需自定义，可将命令中的 `sudo sh` 换成 `sudo env MDNOTE_USERNAME=alice sh`。

```sh
curl -fsSL https://github.com/anubisred253/mdnote/releases/latest/download/mdnote-setup.sh -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh upgrade /opt/mdnote
```

上述命令从 GitHub 最新正式发布下载安装脚本，安装或升级到该发布版本。要使用指定版本，可以从对应发布页下载脚本，再在命令末尾加上版本号。

升级使用原项目路径和 Compose 配置。已有的离线项目也可以这样升级，主机需要能访问 GitHub 和镜像仓库。脚本获取镜像后会短暂停机，将旧 `.env` 与数据归档保存在项目的 `backups/` 中，再切换镜像并等待健康检查。可把 `sudo sh` 换成 `sudo env MDNOTE_BACKUP_DIR=/path/to/backups sh`，沿用自定义备份位置。若新版本启动失败，脚本会停止新容器并报告备份路径。恢复步骤见 [备份、恢复与回退](#备份恢复与回退)。

## 离线安装与升级

把同一版本的部署包、镜像 TAR 和镜像的 `.sha256` 文件传到目标主机。解压部署包，把镜像文件放在同一个目录，再运行以下命令。脚本会选择适合本机的 TAR。将 `install` 换为 `upgrade` 即可升级已有项目。

```sh
sudo sh scripts/mdnote.sh install /opt/mdnote ghcr.io/anubisred253/mdnote:0.2.6 /path/to/images
```

镜像目录中的文件名应保留发布包原名，例如 `mdnote-0.2.6-linux-arm64.tar`。最后一个参数也可以直接填某个 TAR 文件路径。使用本地构建的镜像时，镜像标签填写导出时用的实际标签，例如 `mdnote:0.2.6`。

## 备份、恢复与回退

启用单篇笔记加密时，请通过 HTTPS 访问 MDNote，保护传输中的密码和正文。笔记密码随笔记库独立于登录账户，恢复加密笔记需要原密码。备份完整的数据目录可同时保留密文和恢复所需的元数据。加密前生成的备份可能含明文，通过 Markdown 导出的明文也需要单独保管。

标准部署使用项目目录下的 `backups/`。如果群晖项目位于 `/volume1/docker/mdnote`，对应备份目录是 `/volume1/docker/mdnote/backups`。

手动备份时，在 Compose 项目目录运行部署包中的 `backup.sh`。在新安装且尚未升级的项目中，可先创建 `backups/`。应用会短暂停机，归档完成后恢复原运行状态。

```sh
cd /opt/mdnote
sudo install -d -m 0700 backups
sudo sh /path/to/mdnote-deploy/scripts/backup.sh "./backups/mdnote-$(date +%Y%m%d-%H%M%S).tar.gz"
```

同时保存 `.env`、`compose.yaml` 和对应版本的镜像。配置里包含会话签名密钥，应限制访问。

```sh
sudo sh /path/to/mdnote-deploy/scripts/restore.sh /opt/mdnote/backups/mdnote-20261212-120000.tar.gz /opt/mdnote/restored-data
```

恢复目标必须是一个尚未存在的目录。自定义容器用户时，执行恢复脚本需同时指定 `MDNOTE_UID` 和 `MDNOTE_GID`。在独立项目和端口验证恢复结果后，再决定是否切换正式项目的数据挂载。需要回退版本时，使用升级前的镜像和配置，将 `MDNOTE_DATA_DIR` 指向恢复目录。

## 维护者发布流程

完成测试后更新 `mix.exs` 的版本，提交并推送对应的 `vX.Y.Z` 标签。GitHub Actions 分别在 amd64 和 arm64 主机上构建并启动验证，从各自的镜像生成 TAR 和校验文件。两个镜像会合并到同一个 GHCR 版本标签，再发布 GitHub Release。供公众使用的 GHCR 包需要将可见性设为公开。 [GitHub 容器镜像仓库文档](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)

在已有本地镜像的情况下，可单独生成部署包与离线镜像归档。

```sh
sh scripts/release-assets.sh 0.2.6 mdnote:0.2.6 dist/releases/v0.2.6
```

相关 Docker 命令见 [镜像导出文档](https://docs.docker.com/reference/cli/docker/image/save/)。

## 独立验证

用 `sh test/platforms.sh` 验证两种 CPU 的自动镜像选择和离线包校验。

历史升级回归使用 [test/deployment.sh](../test/deployment.sh)。在独立环境中准备脚本指定的两版测试镜像和 `registry:3` 即可运行。它会验证联网安装、升级、备份恢复和离线安装。
