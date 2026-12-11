# MDNote 0.2.0 整体验收

## 发布包

0.2.0 包含回收站、收藏、Markdown 导入导出和界面设置。使用单容器 Phoenix Release，目标平台为 `linux/amd64`。保留已验收的 0.1.0 包用于旧库升级对照和版本回退。

开发机离线交付所需文件包括 `dist/mdnote-0.2.0-linux-amd64.tar`、同名 `.sha256`、`compose.yaml`、`.env.example` 和 `scripts/`。

```sh
mkdir -p dist
sh scripts/build-image.sh mdnote:0.2.0
sh scripts/export-image.sh mdnote:0.2.0 dist/mdnote-0.2.0-linux-amd64.tar
```

## 从 0.1.0 升级旧库

在已有 Compose 部署目录运行备份脚本，把 SQLite、Markdown、附件和恢复日志归档。备份完成后保留原有 `SECRET_KEY_BASE`、数据挂载和访问地址，将 `.env` 的 `MDNOTE_IMAGE` 改为 `mdnote:0.2.0`。传入 0.2.0 的 TAR 与校验文件，再运行离线部署脚本。

```sh
mkdir -p backups
sh scripts/backup.sh "backups/mdnote-before-0.2.0-$(date +%Y%m%d-%H%M%S).tar.gz"
# 先在 .env 中更新 MDNOTE_IMAGE，再执行部署
sh scripts/deploy-nas.sh mdnote-0.2.0-linux-amd64.tar
```

启动时执行数据库迁移。若需回退，将升级前的归档恢复到新目录，再让 0.1.0 使用该目录。应保留迁移后的库，方便检查升级后的变更。首次初始化、访问模式和恢复步骤见 [离线部署和恢复](stage-5.md)。

## 验收中修复

多级 ZIP 回导后，整本删除曾因同层文件的排序差异被误判为目录遭到外部修改。现在磁盘目录和 SQLite 清单使用同一排序计算指纹，并沿用旧操作日志的指纹顺序。后端回归覆盖同一目录内的多个文件和混排的文件及子目录。

## 群晖验收结果

| 检查 | 结果 |
| --- | --- |
| 离线部署 | DSM 7.2.1、Intel i3-4150T、Docker Engine 24.0.2 和 Compose v2.20.1 上，两版 TAR 均通过 SHA-256 校验并离线导入。Compose 健康检查通过，Edge 通过局域网临时端口访问。 |
| 旧库升级 | 用已验收的 0.1.0 建立独立测试库，写入多级目录、中文 Markdown、图片和编辑修订，停机归档后沿用同一数据挂载升级到 0.2.0。确认执行回收站与收藏迁移。原会话、笔记 ID、修订号、搜索结果、正文和附件均保留。 |
| 回收站 | 实测同名恢复冲突和过期修订请求均被拒绝。换位置恢复后原 ID、收藏和图片引用可用。ZIP 回导后的多级笔记本通过彻底删除验收。 |
| 导入与导出 | 含相对图片的多级目录可导入。ZIP 用标准工具解包后保留目录、Markdown 和附件，回导后图片可显示。单篇 Markdown 下载与原始字节一致。 |
| 界面设置 | 深色主题刷新后保留，相关浏览器请求均使用应用同源资源。 |
| 清理与退出事件 | 三轮临时项目的容器、网络、镜像标签、上传包、备份和测试数据已清理，临时端口已关闭。Docker 记录的九次退出均为代码 `0`，分别对应备份、升级重建和测试结束清理。NAS 设置保持原样。 |

最终构建的 SHA-256 为 `a5b2396683b60ed461d32ccc1a3a4ab5ffce19ca5ec8183d7a9d973923ab52f3`。后端 41 项、Edge 浏览器回归 17 项通过。实机访问覆盖局域网。OpenVPN 与 DSM HTTPS 反向代理仍待实机验证。
