# ADR-011：Web 只读消费入口与跨端交互演示关联协议

- 状态：Accepted
- 日期：2026-12-17
- 关联：[ADR-001](ADR-001-vault-content-source.md)、[ADR-002](ADR-002-path-file-identity.md)、[ADR-003](ADR-003-physical-state-separation.md)、[REQ-006](../requirements/REQ-006-web-topic-and-demo-reader.md)

## 上下文

BearObs 已有 macOS 原生客户端与 iOS 只读客户端基线，但在「搜到专题笔记后，在同一阅读上下文直接打开 Codex/AI 生成的 HTML 交互演示，并在手机端免安装/免全库同步即开即用」场景下，仍存在工具切换缺口：

- 交互演示本身常由多文件静态资源组成（如 `interactive-site/pages/*.html` 引用同级 `../assets/` 样式与脚本），在同源 Web 服务中直接托管最自然；
- 24 小时运行的 Mac mini 已通过 Syncthing 持有 Obsidian Vault 的实时同步副本；
- 后续计划在同一多端体系（macOS / iOS / Web）中汇聚专题查看、Anki 复习与 DuduList（`IDEA-03`）成果回跳，需要冻结统一的跨端文件身份与关联语法，避免 Web 与原生端各造一套笔记格式。

## 决策

1. **同仓独立子工程 `web/`**：
   - 在 `bearobs` 仓库根下新增 `web/`（Node.js 24 + TypeScript），使用 Docker Compose 以 `:ro`（只读）挂载 Vault 同步副本部署。
   - `web/` 与 Swift/Xcode 构建门禁物理隔离：现有 `make check` / `make build` / `make test` 不依赖 Node 环境，Web 门禁通过 `make web-check` / `make web-test` / `make web-build` 独立执行。
2. **零写路径与零数据库正文副本**：
   - Web 第一版绝不修改 Vault 中任何字节，也不将 Markdown 正文复制到数据库；
   - 运行期仅按文件 `(mtimeMs, size)` 维护内存派生缓存，磁盘文件更新后下一次请求立即重读原文，严守 [ADR-001](ADR-001-vault-content-source.md) 与 [ADR-003](ADR-003-physical-state-separation.md)。
3. **跨端统一的笔记寻址（对齐 [ADR-002](ADR-002-path-file-identity.md) 与 DuduList `ObsidianNoteRef.file`）**：
   - 笔记唯一身份固定为 NFC 规范化的 Vault 相对路径（区分大小写，拒绝前导 `/`、`\`、空段、`.`、`..`、NUL）；
   - Web 阅读路由固定为 `GET /note?file=<encodeURIComponent(vaultRelPath)>`。
4. **跨端统一的关联 HTML 演示提取契约**：
   - 无需私有语法，同时兼容以下三种开放写法并按目标演示路径去重合并：
     1. 正文 Obsidian 双链：`[[foo.html]]` 或 `[[pages/foo.html|自定义标题]]`；
     2. 正文标准 Markdown 相对链接：`[自定义标题](../interactive-site/pages/foo.html)`；
     3. Frontmatter `demos` 字段（支持字符串列表或 `{ path, title }` 对象列表）。
   - 解析器在配置的 `DEMO_DIR`（默认 `interactive-site`）内定位真实存在的 `.html` 文件；未显式指定标题时自动读取目标 HTML 的 `<title>`，缺失时回退为文件名。未来 macOS / iOS 原生 Reader 识别关联演示时复用同一提取规则。
5. **白名单目录 containment 与可选口令保护**：
   - Web 端仅暴露 `NOTE_DIRS` 白名单子目录内的 `.md` 文件及 `DEMO_DIR` 内的静态演示资源，所有读取边界强制通过 `realpath` 前缀包含校验阻断路径穿越与符号链接逃逸；
   - 支持可选环境变量 `ACCESS_PASSWORD` 开启长效签名 Cookie 口令鉴权，保护公网域名访问。
6. **DuduList 深链兼容**：
   - Markdown 安全净化白名单显式保留合法的 `^dudulist://task/[0-9a-f]{32}$` 协议链接，并在检测到 Frontmatter `dudu_task_id` / `dudu_link` 时提供回跳入口（可选映射至 `DUDU_WEB_BASE_URL/?task=<id>`）。

## 不做什么

- 第一版不提供任何 Web 在线编辑、双向写回、复杂标签管理、向量问答或全库无差别公开；
- 第一版不引入前端 SPA 打包框架或正文存储数据库；
- 第一版不修改 DuduList 仓库代码，也不在本轮提前实现 Anki 间隔重复状态库。

## 后果与复审

- 专题笔记与 Codex 生成的 HTML 交互页只需保存在 Obsidian Vault 中并同步到 Mac mini，即可在桌面与手机浏览器即时搜索、阅读和点开演示；
- 二期接入 Anki 复习时，复习进度必须按 [ADR-003](ADR-003-physical-state-separation.md) 存入与 Vault 物理隔离的独立 `review.sqlite` 数据卷，不得写回 Markdown 原文件；
- 当 macOS / iOS 原生端排期支持直接打开关联 HTML 演示时，应以本 ADR 的三种演示声明语法建立共享 Golden Vault 用例。
