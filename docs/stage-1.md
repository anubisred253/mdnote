# 阶段 1 核心后端

阶段 1 在现有 Phoenix 和 SQLite 工程上增加单用户会话、笔记本、真实 Markdown 文件和可恢复的文件操作。阶段 0 样本继续使用独立的测试数据。本阶段未部署到 NAS。

## 存储与提交边界

Markdown 正文以 UTF-8 存在数据根目录的 `notebooks/` 下。SQLite 保存稳定 UUID、相对路径、目录关系、标题、摘要、修订号与正文 SHA-256。可读文件名保留中文。同目录以规范化后忽略大小写的名称判重，避免导出到 Windows 时冲突。当前仅大小写的改名也会产生名称冲突。笔记本文档树和笔记保存共享一个服务端队列，读取也经过该队列。一个数据目录只由一个运行中的 MDNote 实例管理。

一个跨文件系统及数据库的变更依次执行以下步骤。

1. 校验 ID、路径、名称、关系、旧正文哈希。正文保存还必须匹配 `base_revision`。新写入的正文先存到同一数据卷的 `runtime/journal/`，同步文件后再进入下一步。
2. 在 SQLite 单独提交一条 `pending` 意图，记录预期文件状态、文件操作和待提交的元数据变更。意图保存哈希和路径，正文留在 Markdown 或暂存文件。
3. 发布新笔记使用不会覆盖目标的硬链接。改写正文使用暂存文件原子替换。重命名、移动使用原子重命名。删除先把目标移入本次操作专属的暂存位置。Linux 会同步涉及的父目录，SQLite 使用 WAL 与 `synchronous=FULL`。
4. 校验实际文件状态。在同一个 SQLite 事务中提交元数据并把意图标为 `committed`。事务成功后才确认操作，随后清理本次暂存并删除意图。清理失败会保留意图供重试。

修改过的正文、移动或重命名后的笔记都会更新修订号。目录移动会更新子树相对路径并递增子树笔记的修订号。相同正文的保存仍校验修订号和文件哈希，通过后沿用修订号。手工修改过的正文返回 `409 external_change`。仅允许删除数据库和磁盘均为空的笔记本。

## 失败恢复

| 启动时状态 | 恢复动作 |
| --- | --- |
| `pending`，文件仍符合操作前预期 | 继续文件操作，校验后提交元数据 |
| `pending`，文件已符合操作后的预期 | 提交元数据一次 |
| `committed`，仍有该操作的暂存文件 | 只清理并删除意图 |
| 文件丢失、哈希异常或出现未知目标 | 保留现场并返回 `503 recovery_required`，等待核对 |
| 已有暂存文件，但意图尚未提交 | 启动日志报告并保留暂存文件 |

笔记库每次处理操作前会检查并重试恢复。出现阻断时，先停止应用并备份 SQLite 与数据根目录，再根据日志中的操作 UUID 核对 `library_operations`、目标文件和 `runtime/journal/`。确认真实内容后再恢复为该意图预期的操作前或操作后状态并重启。启动及重试期间不会用暂存版本覆盖哈希不符的文件。

文件读取和操作会逐级检查目录及符号链接。应通过应用编辑受管理目录中的文件。系统会识别检查时已存在的外部变更，应用外程序与原子操作同时争用同一路径的瞬间属于单实例管理约定之外。Windows 上验证了应用进程重启恢复，目录同步依赖 Linux 的文件系统支持，NAS 掉电行为尚待实机验证。

## 账户与接口

账户通过 `mix mdnote.create_user USERNAME` 显式创建。SQLite 强制只存在一个账户。密码使用 Erlang/OTP 的 PBKDF2-HMAC-SHA-256、随机盐和 600,000 轮迭代，避免引入额外的密码散列原生依赖。会话令牌存于加密签名的 HttpOnly、SameSite=Lax Cookie，SQLite 只存令牌哈希，注销立即撤销该会话。生产 Cookie 启用 Secure。登录按来源 IP 限制每分钟 5 次，整个服务限制每分钟 30 次。[OWASP 密码存储指南](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html)

1. `GET /api/session` 获取会话状态及 `csrf_token`，保留 Cookie。
2. `POST /api/session` 提交 JSON 的 `username` 和 `password`，请求头带 `X-CSRF-Token`。后续使用登录返回的新 CSRF token。
3. 笔记库写操作均带 Cookie 与 CSRF token。退出用 `DELETE /api/session`。

| 接口 | 请求参数 |
| --- | --- |
| `GET /api/notebooks` | 返回笔记本树 |
| `POST /api/notebooks` | `name`，可选 `parent_id` |
| `PATCH /api/notebooks/:id` | `name` 和/或 `parent_id`，设为 `null` 可移到根目录 |
| `DELETE /api/notebooks/:id` | 删除空笔记本 |
| `GET /api/notes` | 可选 `notebook_id`。全库可用 `view=all` 或 `view=recent`（最近更新的 50 篇）。支持 `sort=updated_at`、`created_at`、`title` |
| `POST /api/notes` | `notebook_id`、`title`，可选 `content` |
| `GET /api/notes/:id` | 返回元数据和 Markdown 正文 |
| `PUT /api/notes/:id/content` | `content`、`base_revision`，正文限 8 MiB UTF-8 |
| `PATCH /api/notes/:id` | `title` 和/或 `notebook_id` |
| `POST /api/notes/:id/copy` | 可选 `title`、`notebook_id`。默认生成副本标题 |
| `DELETE /api/notes/:id` | 永久删除 |

读取及更新成功返回 `200`，创建及复制返回 `201`，删除返回 `204`。旧修订返回 `409 revision_conflict` 和 `current_revision`，调用方须保留用户草稿。笔记移动和复制保持正文字节，附件解析、路径重写和生产检索索引在后续阶段接入。

## 后端验证

`mix test --warnings-as-errors` 通过 20 项测试，其中包括阶段 0 的 6 项回归测试。阶段 1 覆盖账户初始化、登录节流、CSRF、注销后旧会话失效、HTTP CRUD、三层目录移动、外部修改与未知文件保护、并发修订冲突、SQLite 提交及清理故障、操作意图重放与阻断。

另用独立 SQLite 文件和数据根目录启动真实 Bandit HTTP 服务，验证账户命令、登录、鉴权、保存和旧修订拒绝。测试在原子替换正文后、SQLite 元数据提交前强制结束进程，重新启动后发现操作意图已消化，文件可读，修订号只增加一次。另在 Windows 上用指向外部试验目录的 junction 验证路径检查会拒绝穿越，外部文件保持原样。
