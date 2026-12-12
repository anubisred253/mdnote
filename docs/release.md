# MDNote 镜像发布与部署

源码、部署包和镜像分别管理。每个发布版本提供一个 `linux/amd64` 镜像、同一镜像的离线 TAR 及其 SHA-256 校验文件，以及包含 Compose 和运维脚本的部署包。所有命令使用明确的版本号。

## 联网安装与升级

以下命令适用于对应版本已发布、主机可访问 GitHub 和 GHCR 的情况。以有 Docker 权限且能创建数据目录的账户运行。默认发布到主机回环地址的 8780 端口。需要从局域网访问时，可将命令中的 `sudo sh` 换成 `sudo env MDNOTE_BIND_IP=192.168.1.50 sh`，地址填目标主机的实际局域网 IPv4。

```sh
v=0.2.0; curl -fsSL "https://github.com/anubisred253/mdnote/releases/download/v$v/mdnote-setup.sh" -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh install /opt/mdnote "$v"
```

安装会创建独立目录和会话密钥，启动服务并提示输入首个账户的密码。账户名默认为 `admin`，可在运行脚本时通过 `MDNOTE_USERNAME` 指定。密码输入时隐藏。

```sh
v=0.2.1; curl -fsSL "https://github.com/anubisred253/mdnote/releases/download/v$v/mdnote-setup.sh" -o ./mdnote-setup.sh && sudo sh ./mdnote-setup.sh upgrade /opt/mdnote "$v"
```

升级命令使用原项目路径和 Compose 配置。脚本先下载镜像，再短暂停机归档数据，将旧 `.env` 与数据归档保存在项目的 `backups/` 中，也可用 `MDNOTE_BACKUP_DIR` 指定其他位置。随后切换镜像并等待健康检查。若新版本无法启动，脚本会停止新容器并报告备份路径。恢复时将备份解到独立目录，使用对应版本镜像和旧配置，并将其中的 `MDNOTE_DATA_DIR` 指向恢复目录。配置备份包含会话密钥，需保存在受保护的位置。[备份恢复说明](stage-5.md#备份恢复和版本回退)

## 离线安装与升级

把同一版本的部署包、镜像 TAR 和镜像的 `.sha256` 文件传到目标主机。解压部署包，运行以下命令。将 `install` 换为 `upgrade` 即可升级已有项目。

```sh
sudo sh scripts/mdnote.sh install /opt/mdnote ghcr.io/anubisred253/mdnote:0.2.0 /path/to/mdnote-0.2.0-linux-amd64.tar
```

归档中的标签须与命令指定的镜像一致。现有裸标签离线包可使用包内实际标签，例如 `mdnote:0.2.0`。

## 维护者发布流程

完成测试后更新 `mix.exs` 的版本，提交并推送对应的 `vX.Y.Z` 标签。GitHub Actions 会构建带版本号的镜像，通过同一个本地镜像生成 TAR 和校验文件，推送到 GHCR，并发布 GitHub Release 资产。供公众使用的 GHCR 包需要将可见性设为公开。工作流保留已发布的镜像版本标签。[GitHub 容器镜像仓库文档](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)

在已有本地镜像的情况下，可单独生成部署包与离线镜像归档。

```sh
sh scripts/release-assets.sh 0.2.0 mdnote:0.2.0 dist/releases/v0.2.0
```

相关 Docker 命令见 [镜像导出文档](https://docs.docker.com/reference/cli/docker/image/save/)。

## 独立验证

在一次性 Linux Docker 环境载入 `mdnote:0.1.0`、`mdnote:0.2.0` 与 `registry:3` 后，可运行 `sh test/deployment.sh`。测试会启动本地镜像仓库，验证联网安装、旧库升级和恢复，再关闭仓库并从 TAR 安装。

本地实测通过了从镜像仓库安装 0.1.0、升级至 0.2.0、读回原笔记与附件、核对原账户与配置、把升级前快照恢复到独立目录，以及关闭测试仓库后的 0.2.0 离线安装。GHCR 公开发布流程已配置，尚未执行。
