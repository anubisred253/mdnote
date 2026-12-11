# 阶段 0 技术验证

2026-12-12 在 Windows 开发机执行。仓库起点只有设计说明和 Git 属性文件。工程使用 Elixir 1.19.5、Erlang/OTP 28.5、Phoenix 1.8.18、Bandit 1.15.0、Ecto SQLite3 0.27.0、SQLite 3.55.0、Node.js 24.15.0、Vue 3.5.47、Vite 8.4.2 和 Vditor 4.0.1。依赖由 `mix.lock` 和 `frontend/package-lock.json` 锁定，浏览器验证使用本机 Microsoft Edge 158。

## Markdown 往返保真

以含中文、引用、对齐表格、嵌套任务列表、链接、图片、JavaScript 代码块、行内及块级公式和 Mermaid 的 Markdown 文件为样本。通过 Vditor 工具栏从 IR 切换至 WYSIWYG，再切换至 SV（源码与预览分屏），在源码区输入中文后返回 IR。每一步读取 Markdown 并核对结构和内容。测试将最终结果写为 UTF-8 文件、读回校验，再将快照载回编辑器。

样本通过。Vditor 把波浪号围栏转为反引号，调整表格空格，并把选中的任务标记从小写 `x` 转为大写 `X`。JavaScript 和 Mermaid 围栏内部内容逐字一致。该结论覆盖样本内的语法，复杂扩展语法仍需按实际笔记验证。

## 图片和附件引用

用两份样本验证不同目录深度下的同一图片与文本附件。浅层样本使用 `../../attachments/…`，深层样本用 `../../../attachments/…`。页面 URL 对应笔记所在目录，浏览器据此解析相对链接。三种模式均能加载同一图片，导出的 Markdown 保留各自的相对目的地，代码块里的路径字面量也未改动。Phoenix 只提供明确列出的样本附件。

深层样本的链接在 fixture 中预先调整。业务接入时，需为笔记移动实现遵循 Markdown 结构的链接更新，并验证带中文或空格的文件名、上传接入、附件认证和导出后的路径。

## 中文检索

| 实测方案 | 结果 |
| --- | --- |
| FTS5 `unicode61` | 英文 `phoenix` 命中，`群晖云笔记` 中的 `云笔记` 未命中 |
| FTS5 `trigram` | `云笔记` 命中，两字查询 `群晖` 的 `MATCH` 未命中 |
| SQLite 参数绑定的 `instr(lower(字段), lower(?))` | 标题和正文中的单字、短词、连续汉字、英文大小写变体及 `nas内网` 均命中，`%` 作为普通字符处理 |

阶段 0 样本检索采用子串扫描，标题命中优先。搜索表只保存可重建的样本索引。SQLite 内置 `lower` 在这里用于 ASCII 大小写处理。个人库规模的性能和生产索引策略留待后续阶段验证。[SQLite FTS5 tokenizer 文档](https://sqlite.org/fts5.html)

## 资源本地化

Vite 构建生成 `priv/static/`，Phoenix 同源提供应用和 Vditor 静态资源。Vditor 的动态资源路径指向同源 `/vditor`。Playwright 拦截外部请求并检查本地响应，验证 Lute、中文包、图标、主题、KaTeX 样式和字体及 Mermaid 脚本可正常加载，公式和图表实际渲染。

页面策略限制外部图片、脚本、请求和嵌入。工具栏图标通过同源脚本预加载，避免 Vditor 的默认加载器把脚本改作内联执行。Vditor 内置的预览代码复制按钮依赖内联事件，当前策略会拦截该按钮。PlantUML 和外部媒体等可选功能涉及第三方请求。正式接入用户正文前仍需验证渲染安全，包括 Vditor 的 Mermaid 配置。

## 测试与范围

- `mix ecto.setup` 创建并填充本机样本库。
- `mix format --check-formatted` 通过。
- `mix test` 通过 6 项，覆盖 SQLite 对照、参数化查询、健康检查、样本和附件路由。
- `npm --prefix frontend run build` 通过 TypeScript 检查和 Vite 构建。
- `npm --prefix frontend run test:e2e` 通过 4 项，覆盖 Markdown 往返、相对附件引用、本地资源渲染和浏览器搜索。
- 通过 Vite 开发代理另跑一次 Edge 验证，编辑器、样本图片和 Phoenix/SQLite 查询均成功。

复现见 [README](../README.md)。登录、真实笔记 CRUD、一致性恢复、自动保存、上传和 NAS 发布属于后续阶段。本阶段全部测试在开发机执行。
