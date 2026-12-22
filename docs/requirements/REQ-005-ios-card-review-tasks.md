---
title: REQ-005 模块设计与开发任务
date: 2026-12-21
status: ready
requirement_id: REQ-005
tags:
  - requirements
  - ios
  - tasks
---

# REQ-005 模块设计与开发任务

本文件把 [REQ-005](REQ-005-ios-card-review.md) 拆成可独立交给编码 Agent（如 DeepSeek）逐步执行的任务。每个任务自带上下文、精确文件范围、工程接缝、测试要求与可执行完成定义。**一次只派一个任务，从 T1 开始（T0 已完成），完成并验证通过后再派下一个。**

## 1. 怎么用这批任务

1. **直接从 T1 开始**，按 `T1 -> T2 -> T3 -> T4 -> T5 -> T6` 顺序串行执行，后一个依赖前一个的产出。
2. 派任务时把根目录下 `AGENTS.md`、本文件中对应「任务正文」以及 [REQ-005](REQ-005-ios-card-review.md) 一并提供给 Agent。
3. 每个任务必须遵守仓库既有工程红线（详见根目录 `AGENTS.md`）：
   - TDD（先写失败测试，再写最小实现）；
   - Swift 6.2 严格并发、Debug/Release 均将编译 warning 视为 error；
   - `xcrun swift-format lint --strict` 零告警；
   - 严禁修改 Vault 中任何字节、严禁修改 SQLite 索引 schema、Mac 端行为与测试零回归。
4. **原型参考边界**：[ios-card-review-prototype.html](../prototypes/ios-card-review-prototype.html) **仅供卡片信息密度与回顾规则弹层流程参考**；**严禁照搬**原型中的侧滑抽屉、统计三格、热力图、置顶标签、同步状态卡片或 `#05c160` 品牌色（这些均属 REQ-005 §1 与 §8 明确禁止的非目标）。

## 2. 模块边界与双构建登记规则

| 模块 | 新增 / 修改文件 | SwiftPM Target | Xcode Target 成员（`project.pbxproj`） | 依赖约束 |
|---|---|---|---|---|
| 回顾领域 | `BearObs/Domain/Review/ReviewRule.swift`、`ReviewBatch.swift`、`ReviewDrawing.swift` | `BearObsDomain` | `App Sources` + `iOS Sources` | 仅 `Foundation`（及确定性哈希所需 `CryptoKit`），禁止 SwiftUI / GRDB / Index |
| 回顾状态 | `BearObs/Infrastructure/UserState/ReviewStateStore.swift` | `BearObsUserState` | `App Sources` + `iOS Sources` | `BearObsDomain`、`Darwin`、`Foundation`；禁止引用索引或读写 Vault |
| 标签批量读取与卡片投影 | `BearObs/Infrastructure/Index/IndexTagRepository.swift`（只读扩展）、`BearObs/Features/Library/CardFeedModel.swift` | `BearObsIndex`、`BearObsLibrary` | 新增文件入 `App Sources` + `iOS Sources` | 复用 `IndexedNoteSummary` 与 `IndexedTagSummary`，不改既有类型与 schema |
| 回顾会话状态机 | `BearObs/Features/Library/ReviewSessionModel.swift` | `BearObsLibrary` | `App Sources` + `iOS Sources` | `BearObsDomain`、`Observation`；通过闭包数据源解耦存储，不引 SwiftUI / UIKit / AppKit |
| iOS 壳层与环境组装 | `BearObs/App/AppEnvironment.swift`、`BearObs/App/iOS/IOSWorkspaceView.swift`、`CardFeedView.swift`、`ReviewRootView.swift`、`ReviewRuleEditor.swift` | `BearObs/App/iOS/` 不进 SwiftPM（已 `exclude: ["iOS"]`） | `BearObs/App/iOS/*` **仅入 `iOS Sources`**（严禁入 Mac `App Sources`） | 禁止引用 AppKit 与任何编辑面类型 |

> [!important] 双构建同步必读
> 1. `Package.swift` 按目录自动收录源码与测试（**全流程无需改 `Package.swift`**），跨模块访问的领域/存储/Feature 类型与构造器必须声明为 `public` 并满足 `Sendable`（或 `@MainActor`）。
> 2. `BearObs.xcodeproj/project.pbxproj` 采用**显式文件成员列表**（非同步目录）：每新建一个 `.swift` 源文件或测试文件，**必须在同一任务内同步登记到 `project.pbxproj` 对应的 `PBXFileReference`、`PBXGroup` 和 `PBXSourcesBuildPhase`**（共享源码入 `App Sources` + `iOS Sources`；共享单测入 `Unit Sources` + `iOS Unit Sources`；`BearObs/App/iOS/*` 仅入 `iOS Sources`），并用 `plutil -lint BearObs.xcodeproj/project.pbxproj` 校验格式。
> 3. 所有新增单元测试文件顶部必须使用双构建导入模板：
>    ```swift
>    #if SWIFT_PACKAGE
>        import BearObsDomain // 按需导入对应 SwiftPM 模块
>    #else
>        @testable import BearObs
>    #endif
>    ```

已有、任务必须直接复用且**禁止改动字段或既有方法签名**的类型：

- `IndexedNoteSummary`（`BearObs/Infrastructure/Index/IndexLibraryRepository.swift`）：`path: VaultPath`、`title: String`、`preview: String`、`modifiedAt: Date`、`parseStatus: IndexedNoteParseStatus`（`.complete` / `.degraded` / `.failed`）。
- `IndexedTagSummary`（`BearObs/Infrastructure/Index/IndexTagRepository.swift`）：`normalizedName`、`displayName`、`noteCount`。
- `SQLiteIndexRepository.libraryNotes()`：已按 `modified_at DESC, path COLLATE BINARY` 返回。
- `FileUserStateStore`（`BearObs/Infrastructure/UserState/FileUserStateStore.swift`）：构造参数为单 Vault 的 `init(metadataDirectory: URL) throws`（由 `AppDirectories.metadata(for: selection.id)` 提供隔离目录 `Vaults/<UUID>/Metadata`），使用 `openat` / `O_NOFOLLOW` + 同目录临时文件原子替换。
- iOS 只读接缝：`ReaderView` 始终以 `editorSource: nil` 构造（`BearObs/App/iOS/IOSWorkspaceView.swift`）。

## 3. 共享约定

- 摘要长度 140 个字符，按 Swift `Character`（扩展字形簇）截断，超出加 `…`（U+2026）。
- 卡片最多展示 3 个标签，其余折为 `+N`。
- 解析状态 `parseStatus == .failed` 的笔记：在卡片流中保留占位，摘要固定显示「这条笔记暂时无法读取」；在每日回顾候选中**排除**。
- 日期统一使用调用方传入的 `Calendar`（生产取 `Calendar.current`）计算本地自然日年月日，不使用 UTC 日。
- **跨进程确定性种子**：计算回顾抽取种子时**严禁使用 `Swift.Hasher`**（每次进程启动随机化种子，会导致杀进程后重抽顺序漂移）；必须对规范化字节使用确定性算法（如 `CryptoKit.SHA256` 或 FNV-1a 64-bit）。
- 固定 UI 文案集中定义在一个 `public enum`（如 `CardReviewCopy`）中，测试与视图共用同一事实源：
  - 不可读卡片摘要：`这条笔记暂时无法读取`
  - 候选不足底部提示：`符合规则的只有 \(count) 条`
  - 候选为空提示：`没有符合规则的笔记`
  - 规则重抽确认提示：`按新规则重新抽取今日回顾？`
  - 持久化失败提示：`本次回顾未能保存`

---

## 4. 任务清单

### T0 文档对齐（✅ 已完成，跳过）

`docs/04-development-plan.md` §3.1 已登记 REQ-005 插队说明与本任务拆分链接，无需重复执行，**直接从 T1 开始**。

---

### T1 回顾领域模型

**目标**：实现回顾规则、当日批次与跨进程确定性抽取，全部纯逻辑、零 I/O。

**范围**：

- 新建 `BearObs/Domain/Review/ReviewRule.swift`
- 新建 `BearObs/Domain/Review/ReviewBatch.swift`
- 新建 `BearObs/Domain/Review/ReviewDrawing.swift`
- 新建 `BearObsTests/Domain/Review/ReviewDrawingTests.swift`
- 更新 `BearObs.xcodeproj/project.pbxproj`（3 个源文件入 `App Sources` + `iOS Sources`；1 个测试文件入 `Unit Sources` + `iOS Unit Sources`）

**实现要点**：

- 所有对外类型、属性与方法声明为 `public` 且遵循 `Equatable, Sendable`（需持久化的遵循 `Codable`）。
- `ReviewRule` 为值对象：
  - `contentScope`: `all`、`includingTag(String)`、`excludingTag(String)`、`untagged`（自定义或合成 `Codable` 保持 JSON 结构稳定清晰）；
  - `timeScope`: `all`、`pastYear`、`pastSixMonths`、`pastThreeMonths`、`pastMonth`；
  - `dailyCount`: 合法集合 `[4, 8, 12, 16, 20, 24]`，默认 `8`（构造或解码遇到非法值时校验拒绝，避免静默篡改）；
  - `isSubmittable: Bool`：`includingTag` 或 `excludingTag` 的关联标签去除首尾空白后为空，或 `dailyCount` 不在合法集合内时为 `false`。
- `timeScope.cutoff(from now: Date, calendar: Calendar) -> Date?`：`all` 返回 `nil`；其余按 `calendar.date(byAdding: ...)` 分别回退 1 年、6 个月、3 个月、1 个月。
- `ReviewDay`（或受控的年月日值对象 `year: Int, month: Int, day: Int`，可由 `(date: Date, calendar: Calendar)` 构造）：用于表达本地自然日并支持 `Codable` 与跨进程稳定编码。
- `ReviewBatch` 持有 `vaultID: UUID`、`day: ReviewDay`、`ruleSnapshot: ReviewRule`、`orderedPaths: [VaultPath]`。
- `ReviewCandidate` 持有 `path: VaultPath`、`modifiedAt: Date`、`normalizedTags: Set<String>`、`isReadable: Bool`。
- `ReviewDrawing`：
  - 提供确定性种子函数 `seed(vaultID: UUID, day: ReviewDay, rule: ReviewRule) -> UInt64`（使用 `SHA256` 或 FNV-1a 对规范化字符串/UTF-8 字节计算，**禁用 `Swift.Hasher`**）；
  - 提供 `draw(candidates: [ReviewCandidate], rule: ReviewRule, now: Date, calendar: Calendar, seed: UInt64) -> [VaultPath]`：
    1. 先过滤：排除 `!isReadable` → 若 `cutoff != nil` 保留 `modifiedAt >= cutoff` → 按 `contentScope` 精确匹配完整规范化标签身份（例如 `includingTag("project")` 要求 `normalizedTags.contains("project")`，绝不匹配仅含 `"project/mobile"` 的候选）；
    2. 先按 `path` 字典序稳定排序消除输入顺序噪声，再用由 `seed` 驱动的确定性伪随机源（如 SplitMix64 / PCG + Fisher-Yates，禁用 `SystemRandomNumberGenerator`）洗牌；
    3. 取前 `min(rule.dailyCount, filtered.count)` 条返回。

**测试（先写，确认失败后再实现）**：

- 默认规则 `dailyCount == 8` 且 `isSubmittable == true`；`includingTag("")` / `excludingTag("   ")` 均 `isSubmittable == false`。
- `ReviewRule` 与 `ReviewBatch` 的 JSON `Codable` 往返一致，非法 `dailyCount` 解码报错。
- 时间下限：`pastMonth` 排除早于下限的候选，保留边界内候选。
- `includingTag("project")` 不包含仅带 `project/mobile` 的候选（精确身份匹配）。
- `excludingTag` 与 `untagged` 各自的正反边界用例。
- `isReadable == false` 的候选不进入结果。
- 候选少于 `dailyCount` 时返回全部过滤后候选。
- 同一 `(vaultID, day, rule)` 计算的 `seed` 固定且两次抽取顺序完全一致；不同 `vaultID` 或不同 `day` 得到的 `seed` 不同。

**完成定义**：

- `plutil -lint BearObs.xcodeproj/project.pbxproj` 通过；
- `xcrun swift test --disable-automatic-resolution --filter ReviewDrawingTests` 通过；
- `xcrun swift-format lint --strict --recursive BearObs/Domain/Review BearObsTests/Domain/Review` 零告警；
- 新文件不 `import SwiftUI`、不 `import GRDB`。

---

### T2 回顾状态存储

**目标**：按单 Vault 的 `Metadata` 目录原子持久化回顾规则与当日批次，可随时删除重建，绝不触碰 Vault 目录。

**范围**：

- 新建 `BearObs/Infrastructure/UserState/ReviewStateStore.swift`
- 新建 `BearObsTests/Infrastructure/UserState/ReviewStateStoreTests.swift`
- 更新 `BearObs.xcodeproj/project.pbxproj`（`ReviewStateStore.swift` 入 `App Sources` + `iOS Sources`；`ReviewStateStoreTests.swift` 入 `Unit Sources` + `iOS Unit Sources`）

**实现要点**：

- **严格对齐 `FileUserStateStore` 的目录隔离方式**（先阅读 `BearObs/Infrastructure/UserState/FileUserStateStore.swift`）：
  - 在 BearObs 中，`AppEnvironment` 已通过 `AppDirectories.metadata(for: selection.id)` 为每个 Vault 提供独立的 `Application Support/BearObs/Vaults/<UUID>/Metadata/` 目录；
  - `public actor ReviewStateStore` 采用 `public init(metadataDirectory: URL) throws`，在同一 `metadataDirectory` 下读写 `review-state.json`（与 `user-state.json` 并列，互不干扰）。
- 使用与 `FileUserStateStore` 相同的 POSIX 安全边界：`lstat` 校验目录非符号链接、`open(..., O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)` 核对 `st_dev`/`st_ino`、读取限制最大字节（如 1 MiB）并拒绝符号链接、写入走同目录 `O_CREAT | O_EXCL | O_NOFOLLOW` 临时文件 + `0600` 权限 + `fsync` + `renameat` + 父目录 `fsync`。
- JSON 结构包含 `schemaVersion: 1`、`rule: ReviewRule?`、`batch: ReviewBatch?`。
- 公开接口：
  - `public struct PersistedReviewState: Equatable, Sendable { public var rule: ReviewRule?; public var batch: ReviewBatch? }`
  - `public func load() throws -> PersistedReviewState`（`review-state.json` 不存在时返回 `PersistedReviewState(rule: nil, batch: nil)`，不抛错）
  - `public func save(rule: ReviewRule?, batch: ReviewBatch?) throws`（便捷方法如 `saveRule(_:)` / `saveBatch(_:)` 可基于此封装）
  - `public func delete() throws`（文件不存在时幂等成功）

**测试**：

- 保存 `rule` 与 `batch` 后重新 `load()`，往返完全相等。
- 文件不存在时 `load()` 返回空状态；`delete()` 后再次 `load()` 为空且不误删同目录的 `user-state.json`。
- 覆盖保存后目录内不残留临时文件，文件权限为 `0600`。
- 拒绝符号链接 `metadataDirectory` 或符号链接 `review-state.json`。
- 两个不同 Vault 的 `metadataDirectory` 状态完全隔离；测试前后模拟 Vault 目录字节完全不变。

**完成定义**：

- `plutil -lint BearObs.xcodeproj/project.pbxproj` 通过；
- `xcrun swift test --disable-automatic-resolution --filter ReviewStateStoreTests` 通过；
- `xcrun swift-format lint --strict BearObs/Infrastructure/UserState/ReviewStateStore.swift BearObsTests/Infrastructure/UserState/ReviewStateStoreTests.swift` 零告警。

---

### T3 按路径读取标签接缝与卡片投影

**目标**：在不改 SQLite schema 与既有类型的前提下，补齐按笔记路径批量读取标签的只读查询，并实现卡片流纯逻辑投影与状态模型。

**范围**：

- 修改 `BearObs/Infrastructure/Index/IndexTagRepository.swift`（仅新增一个只读查询方法）
- 修改 `BearObsTests/Infrastructure/Index/IndexTagRepositoryTests.swift`（补充新查询测试）
- 新建 `BearObs/Features/Library/CardFeedModel.swift`
- 新建 `BearObsTests/Features/Library/CardFeedModelTests.swift`
- 更新 `BearObs.xcodeproj/project.pbxproj`（`CardFeedModel.swift` 入 `App Sources` + `iOS Sources`；`CardFeedModelTests.swift` 入 `Unit Sources` + `iOS Unit Sources`）

**实现要点**：

1. **`SQLiteIndexRepository.libraryTagsByNotePath()`（`IndexTagRepository.swift`）**：
   - 不改任何表结构（注意 `note_tags` 是 `WITHOUT ROWID` 表，**严禁查询 `note_tags.rowid`**），不改既有 `libraryTags()` 与 `libraryNotes(taggedWith:)`；
   - 新增 `public func libraryTagsByNotePath() async throws -> [VaultPath: [IndexedTagSummary]]`，一次只读事务关联 `note_tags` 与 `tags`（按 `note_tags.note_path COLLATE BINARY, tags.display_name COLLATE BINARY, tags.normalized_name COLLATE BINARY` 稳定排序），返回每篇笔记对应的标签列表（`noteCount` 可由窗口计数或子查询保持与 `IndexedTagSummary` 一致，也可直接新增轻量值类型 `NoteTagLabel(normalizedName: String, displayName: String)`，以清晰简单为准）。
2. **`Card` 与纯投影函数（`CardFeedModel.swift`）**：
   - `public struct Card: Equatable, Identifiable, Sendable`（`id: VaultPath { path }`、`path: VaultPath`、`title: String`、`excerpt: String`、`visibleTags: [NoteTag]`、`extraTagCount: Int`、`allNormalizedTags: Set<String>`、`modifiedAt: Date`、`isReadable: Bool`）；
   - 集中定义 `public enum CardReviewCopy` 承载 REQ-005 要求的全部固定文案；
   - 纯投影函数 `Card.project(summary: IndexedNoteSummary, tags: [...]) -> Card`：
     - `title` 去除首尾空白为空时，回退为 `summary.path` 的文件名去掉 `.md` 扩展名；
     - `summary.parseStatus == .failed` 时：`isReadable = false`，`excerpt = CardReviewCopy.unreadableNoteExcerpt`（「这条笔记暂时无法读取」）；
     - 其余状态：`isReadable = true`，`excerpt` 对 `summary.preview` 按 140 个 `Character`（扩展字形簇）截断，超过 140 时取前 140 个 `Character` 并拼接 `…`；
     - 标签按输入顺序取前 3 个放入 `visibleTags`，`extraTagCount = max(0, tags.count - 3)`。
   - 提供纯过滤函数：
     - 按规范化标签精确过滤（`project` 不命中仅含 `project/mobile` 的卡片）；
     - 按搜索命中的 `[VaultPath]` 保序投影为 `[Card]`（搜索命中顺序即 FTS `bm25` 排序；空查询时保持 `libraryNotes()` 的修改时间倒序）。
   - 同时可按 `LibraryFeatureModel` 风格提供 `@MainActor @Observable public final class CardFeedFeatureModel`（通过闭包 `CardFeedDataSource` 加载笔记、标签映射与离线搜索结果，复用 `LibraryViewState` 相同的 `loading / indexing / content / empty / failure` 互斥状态与 `IndexAvailabilityState`），供 T4 视图薄壳直接绑定。

**测试**：

- `IndexTagRepositoryTests`：多笔记、多嵌套标签、无标签笔记下 `libraryTagsByNotePath()` 返回映射与顺序稳定正确。
- `CardFeedModelTests`：
  - 空标题回退到无 `.md` 后缀的文件名；
  - 140 字边界：140 个字符不截断、不加 `…`；141 个字符截断为 140 + `…`；
  - 含多码点 Emoji / 组合字符在 140 边界处完整保留字形簇，不产生乱码；
  - 5 个标签产出 3 个 `visibleTags` 且 `extraTagCount == 2`；
  - `parseStatus == .failed` 的笔记 `isReadable == false` 且摘要为「这条笔记暂时无法读取」；
  - 标签过滤严格精确匹配（`project` 排除仅含 `project/mobile` 的卡片）；
  - 搜索查询与空查询切换、加载失败保留旧卡片等状态转换正确。

**完成定义**：

- `plutil -lint BearObs.xcodeproj/project.pbxproj` 通过；
- `xcrun swift test --disable-automatic-resolution --filter IndexTagRepositoryTests` 通过；
- `xcrun swift test --disable-automatic-resolution --filter CardFeedModelTests` 通过；
- `xcrun swift-format lint --strict BearObs/Infrastructure/Index/IndexTagRepository.swift BearObs/Features/Library/CardFeedModel.swift BearObsTests/Infrastructure/Index/IndexTagRepositoryTests.swift BearObsTests/Features/Library/CardFeedModelTests.swift` 零告警。

---

### T4 iOS 卡片流壳层（替换 iPhone 五入口为三入口）

**目标**：在 iPhone（紧凑宽度）上用「笔记（卡片流）/ 回顾（占位）/ 标签」三入口替换原五入口，保持 iPad 三栏与 Mac 端零变化。

**范围**：

- 修改 `BearObs/App/AppEnvironment.swift`（注入卡片流所需的只读数据源/模型，不改 Mac 编辑分支）
- 修改 `BearObs/App/iOS/IOSWorkspaceView.swift`（仅改紧凑宽度 `IOSCompactWorkspaceView` 与 `CompactTagTab`，**不动 `VaultWorkspaceView` 常规宽度分支**）
- 新建 `BearObs/App/iOS/CardFeedView.swift`
- 新建 `BearObs/App/iOS/ReviewRootView.swift`（本任务仅放干净占位视图与 `OpenVaultToolbar`，T5 填入完整回顾功能）
- 修改 `BearObsIOSUITests/BearObsIOSUITests.swift`（对齐紧凑宽度新三入口断言）
- 更新 `BearObs.xcodeproj/project.pbxproj`（`CardFeedView.swift` 与 `ReviewRootView.swift` **仅加入 `iOS Sources`**，严禁加入 Mac `App Sources`）

**实现要点**：

- 紧凑宽度 `TabView` 固定为三个入口：
  1. `笔记`（`ios-tab-notes`）：承载 `CardFeedView`；
  2. `回顾`（`ios-tab-review`）：承载 `ReviewRootView`；
  3. `标签`（`ios-tab-tags`）：保留 `CompactTagList`，但按 REQ-005 FR-003.4，**点击标签后推入预置了该标签精确过滤条件的 `CardFeedView`**（而不是旧笔记行列表）。
- `CardFeedView`：
  - 顶部带搜索框（`.searchable` 或内嵌搜索栏，空查询恢复时间倒序卡片流）及当前激活标签过滤胶囊条（含「清除」按钮）；
  - 主体列表保留 `.accessibilityIdentifier("workspace-note-list")`（标签页推入的过滤卡片流保留 `.accessibilityIdentifier("workspace-tag-note-list")`），支持下拉刷新（`.refreshable`），并在 `NavigationStack` 工具栏保留 `OpenVaultToolbar`（`open-vault`）；
  - 每张卡片展示标题、摘要、最多 3 个可点击标签胶囊（其余显示 `+N`）和相对修改日期；
  - **点击卡片上的标签胶囊**：在当前卡片流设置该标签过滤，**不推入** `ReaderView`；
  - **点击卡片主体**：推入只读 `ReaderView(path:source:favorites:editorSource: nil)`；从 `ReaderView` 返回后，保留原滚动位置、搜索词与标签过滤状态（不要在 `onAppear` 中重置过滤或重新清空列表）；
  - 索引中、空态、源文件不可用/加载失败三类状态复用 `WorkspaceColumns.swift` 既有文案与重试语义。
- **`BearObsIOSUITests.swift` 迁移要求**（仔细核对现有 8 条 UI 测试）：
  - `testCompactTabsExposeTheFixedEntries`：断言存在 `["笔记", "回顾", "标签"]`，并显式断言 `application.tabBars.buttons["最近"].exists == false` 且 `application.tabBars.buttons["收藏"].exists == false`；
  - `testSwitchingVaultsKeepsIndexesAndFavoritesIsolated`：原测试点过已移除的 `收藏` Tab，改为在切换到 `Vault B` 后点开笔记卡片进入 `ReaderView`，断言 `reader-favorite-button` 的 `label == "收藏"`（未被 `Vault A` 的收藏污染）；
  - `testSearchFavoriteAndRelaunchKeepVaultBytesUnchanged`：原测试点过已移除的 `搜索` 和 `收藏` Tab，改为直接在首页 `笔记` 卡片流的搜索框输入关键词过滤出卡片 → 进入 `ReaderView` 点击收藏 → 重启 App 后再次点开该卡片，断言 `reader-favorite-button` 的 `label == "取消收藏"` 且 Vault Markdown 字节不变；
  - 其余测试（空态、只读无 `reader-edit-button`、切换 Vault 弹窗、损坏书签回退、40 个嵌套标签滚动与精确筛选、Wiki Link 跳转、最大辅助字号+深色模式）全部保持通过。

**完成定义**：

- `plutil -lint BearObs.xcodeproj/project.pbxproj` 通过；
- `make check` 通过；
- `make build-ios`（Mac + iOS 双平台 Debug/Release 四套构建）全部零警告通过；
- 运行 iOS 冒烟 UI 测试（或 `make test-ios`）通过。

---

### T5 每日回顾会话模型与页面

**目标**：把 T1（领域抽取）与 T2（沙箱状态存储）接入「回顾」Tab，实现每日稳定批次与规则调整闭环。

**范围**：

- 新建 `BearObs/Features/Library/ReviewSessionModel.swift`（纯逻辑 `@MainActor @Observable` 会话状态机，不引 SwiftUI / UIKit / AppKit）
- 新建 `BearObsTests/Features/Library/ReviewFlowTests.swift`
- 修改 `BearObs/App/AppEnvironment.swift`（组装 `ReviewStateStore` 与 `ReviewSessionModel`）
- 修改 `BearObs/App/iOS/ReviewRootView.swift`（实现完整回顾页）
- 新建 `BearObs/App/iOS/ReviewRuleEditor.swift`（实现规则设置与修改确认）
- 修改 `BearObsIOSUITests/BearObsIOSUITests.swift`（新增 1 条每日回顾端到端 UI 用例）
- 更新 `BearObs.xcodeproj/project.pbxproj`（`ReviewSessionModel.swift` 入 `App Sources` + `iOS Sources`；`ReviewFlowTests.swift` 入 `Unit Sources` + `iOS Unit Sources`；`ReviewRuleEditor.swift` **仅入 `iOS Sources`**）

> [!note] 为什么 `ReviewSessionModel` 放在 `BearObs/Features/Library/`？
> `Package.swift` 排除了 `BearObs/App/iOS` 且无 `BearObsTests/App` target。将不依赖 UI 框架的 `ReviewSessionModel`（参照同目录 `FavoritesFeatureModel.swift` 用闭包结构体 `ReviewDataSource` 解耦存储与候选加载）放入 `BearObsLibrary`，既能用 `swift test --filter ReviewFlowTests` 秒级验证，又能同时进入 Mac/iOS 单元测试与覆盖率门禁。

**实现要点**：

- `ReviewSessionModel`：
  - 状态清晰区分：`loading`、`needsRuleSetup`（首次尚无规则，不自动抽卡，见 REQ-005 §9.4 第 1 条）、`ready(rule: ReviewRule, cards: [Card], totalMatchingCandidates: Int, persistenceFailed: Bool)`、`failure`；
  - `open(today: Date, calendar: Calendar)`：
    1. 加载已保存的 `PersistedReviewState`；若 `rule == nil`，进入 `needsRuleSetup`；
    2. 若已有 `batch`，且 `batch.vaultID == vaultID`、`batch.day == ReviewDay(date: today, calendar: calendar)`、`batch.ruleSnapshot == rule`，直接按 `batch.orderedPaths` 顺序映射当前卡片返回（同一天多次打开顺序稳定）；
    3. 否则加载候选（自动排除 `parseStatus == .failed`），计算确定性种子调用 `ReviewDrawing.draw`，构造新 `ReviewBatch` 并通过 `ReviewStateStore` 落盘；
    4. 若落盘抛错，**仍进入 `ready` 展示抽出的卡片**，并将 `persistenceFailed = true`（界面在规则摘要区显示 `CardReviewCopy.persistenceFailedNotice`「本次回顾未能保存」，不弹窗打断）。
  - `applyRule(_ newRule: ReviewRule, today: Date, calendar: Calendar)`：校验 `newRule.isSubmittable` 后，立即作废旧批次、按新规则重抽并保存。
- `ReviewRootView` 与 `ReviewRuleEditor`（保持视图薄壳，逻辑全部收进 `ReviewSessionModel` 以满足 `verify-ios-coverage.sh` 变更文件 ≥ 80% 覆盖率门禁）：
  - 未设规则时直接呈现规则设置引导；已设规则时顶部展示当前规则摘要、「调整规则」入口（若 `persistenceFailed` 显示「本次回顾未能保存」）；
  - 规则编辑器：
    - 内容范围：`全部` / `含指定标签` / `排除指定标签` / `无标签`；选择含/排除标签时展开可选标签列表，**未选标签时完成按钮禁用（`.disabled(!draftRule.isSubmittable)`）**；
    - 时间范围：5 项（全部 / 一年内 / 半年内 / 三个月内 / 一个月内）；
    - 每日数量：步长 4，范围 4...24，默认 8；
  - **修改已有规则时**：点击确认前必须弹出确认框「按新规则重新抽取今日回顾？」（首次新建规则直接生效无需二次确认）；点击取消则原规则与当日批次均不变；
  - 候选不足 `dailyCount`（且 `> 0`）时在列表底部显示「符合规则的只有 N 条」；候选为 `0` 时显示「没有符合规则的笔记」与「调整规则」按钮；
  - 点击回顾卡片同样推入只读 `ReaderView(..., editorSource: nil)`。

**测试**：

- `ReviewFlowTests`（纯模型单元测试）：
  - 无规则首次 `open` 进入 `needsRuleSetup`，不触发抽卡；
  - 首次设定规则后抽出批次，同一自然日第二次 `open` 返回完全相同的路径顺序；
  - 自然日推进到下一天后 `open` 自动重新抽取并更新落盘日期；
  - `applyRule` 修改规则后当日批次按新规则重抽；
  - 存储写入抛错时 `persistenceFailed == true` 且仍返回抽到的卡片；
  - 候选不足数量与候选为空两种边界状态准确反映。
- `BearObsIOSUITests`：新增 1 条回顾 UI 冒烟（切到 `回顾` Tab → 完成首次规则保存 → 看到抽出的回顾卡片并可点进只读 `ReaderView`）。

**完成定义**：

- `plutil -lint BearObs.xcodeproj/project.pbxproj` 通过；
- `xcrun swift test --disable-automatic-resolution --filter ReviewFlowTests` 通过；
- `make check` 通过；
- `make test-ios`（含 iOS 共享单测、iOS UI 测试及核心/变更文件 ≥ 80% 覆盖率门禁）通过。

---

### T6 收口验证与证据回填

**目标**：完整验证 REQ-005 全部验收标准（AC-REQ-005-01 至 07），证明只读边界与 Mac 基线零回归，并回填开发计划证据。

**范围**：

- 只允许更新 `docs/04-development-plan.md` 中的 REQ-005 状态与验证证据记录（如发现测试缺口可补测试；若发现产品代码缺陷则按对应任务范围最小修复）。

**执行要点**：

1. 运行 SwiftPM 新增专项测试：
   `xcrun swift test --disable-automatic-resolution --filter "ReviewDrawingTests|ReviewStateStoreTests|IndexTagRepositoryTests|CardFeedModelTests|ReviewFlowTests"`
2. 运行工程静态与卫生门禁：`make check`
3. 运行双平台 Debug/Release 构建门禁：`make build`
4. 运行 iOS 模拟器完整测试与覆盖率门禁：`make test-ios`
5. 运行 Mac 侧领域与全量 SwiftPM 测试：`make domain-model` 与 `xcrun swift test --disable-automatic-resolution`（若有可用 Mac UI 测试环境再跑 `make test`）
6. 核对 iPad 常规宽度未出现回顾入口、iOS target 未混入任何编辑面源文件、测试中临时 Vault 字节无任何改动。
7. 在 `docs/04-development-plan.md` §3.1 插队需求行更新 REQ-005 完成状态、日期与上述实跑通过证据。

**完成定义**：上述命令全部零错误通过，`docs/04-development-plan.md` 留有真实通过计数与覆盖率记录，`git status` 无多余临时文件。

---

## 5. 派任务给 DeepSeek 的标准 Prompt 模板

每次开启新对话或派下一个子任务时，直接复制以下模板（把 `<n>` 换成 `1`、`2`、`3`、`4`、`5`、`6`）：

```text
请先完整阅读以下三个文件：
1. AGENTS.md（仓库工程红线与双构建规范）
2. docs/requirements/REQ-005-ios-card-review.md（需求规格）
3. docs/requirements/REQ-005-ios-card-review-tasks.md（任务拆解）

本次只执行 REQ-005 的任务 T<n>（不要提前实现 T<n+1>）：
1. 严格只修改或新建 T<n>「范围」中列出的文件（含 BearObs.xcodeproj/project.pbxproj 的对应 target 成员登记）。
2. 按 TDD 顺序：先写 T<n> 要求的单元测试并运行确认失败（RED），再写最小实现使测试通过（GREEN）。
3. 严禁修改 Vault 文件字节、严禁修改 SQLite schema、严禁使用 Swift.Hasher 计算跨进程种子、严禁照搬 HTML 原型里的侧边栏抽屉/统计/热力图等非目标功能。
4. 完成后逐条运行 T<n>「完成定义」中的全部验证命令（含 swift-format lint --strict 和 plutil -lint），确保零警告、零失败，并把命令输出与修改文件清单贴给我。
```
