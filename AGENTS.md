# BearObs 编码 Agent 工程护栏（AGENTS.md）

任何在此仓库执行开发任务的编码 Agent 必须先遵守本文件的硬性工程约束。

## 1. 核心产品与安全红线

1. **Vault 事实源与零污染**：用户 Vault 中的 Markdown 与附件是唯一内容事实源。iOS 客户端与 Web 入口为**严格只读（零写路径）**，严禁在任何只读流程中修改、新建或删除 Vault 目录内的任何字节；本机派生状态（索引、收藏、回顾规则与批次）只能写入 App 沙箱 `Metadata/` 目录。
2. **Mac 保源编辑边界**：Mac 编辑面只允许最小源码补丁与同目录 POSIX 原子替换，严禁整篇 AST 或 YAML 序列化回写；iOS target 编译期排除全部 AppKit 编辑面文件，`ReaderView` 在 iOS 上始终以 `editorSource: nil` 构造。
3. **日志与秘密脱敏**：日志、错误文案、测试 fixture 和提交历史严禁包含笔记正文、真实用户本地路径、密码、Cookie 或认证头（`make check` 会扫描工作树及全部 Git 历史）。

## 2. 工具链与编译门禁

- **Xcode / Swift 版本**：固定 Xcode `26.5`（`.xcode-version`）、Swift `6.2`；最低部署版本 `macOS 15.0` / `iOS 26.0`；Debug 与 Release 均开启 **Warnings as Errors** 与 Swift 6 严格并发校验。
- **第三方依赖锁定**：仅允许现有的 `GRDB.swift`（7.11.1）、`swift-markdown`（0.8.0）、`Yams`（6.2.2），严禁新增第三方包或执行自动依赖升级（运行 `swift test` 时加 `--disable-automatic-resolution`）。
- **代码格式门禁**：每次提交或完成任务前必须运行 `xcrun swift-format lint --strict`（或 `xcrun swift-format format --in-place` 后再 `lint`）。
- **覆盖率门禁**：`make test-ios` 会运行 `scripts/ci/verify-ios-coverage.sh`，强制要求核心模块及**本次变更的每个生产 `.swift` 文件**行覆盖率与可执行子范围（subrange）覆盖率均 `>= 80%`。保持 SwiftUI `View` 薄壳化，将分支逻辑下沉到可单测的纯值类型或 `@Observable` Feature Model。

## 3. 双构建系统同步规范（SwiftPM + Xcode Project）

仓库同时使用根 `Package.swift`（供快速宿主测试）与 `BearObs.xcodeproj/project.pbxproj`（供 Mac/iOS 双平台 App 构建与 UI/覆盖率测试）：

### 3.1 模块导入与可见性
- **生产代码**跨模块导入必须加 `#if SWIFT_PACKAGE` 守卫（Xcode 工程为单 App target 编译，不识别内部子模块名）：
  ```swift
  import Foundation
  #if SWIFT_PACKAGE
      import BearObsDomain
  #endif
  ```
- 被其他模块或测试访问的类型、属性、构造器和方法必须声明为 `public`（内部测试故障注入接缝除外）。
- **单元测试文件**顶部必须使用双分支导入：
  ```swift
  import XCTest
  #if SWIFT_PACKAGE
      @testable import BearObsDomain // 替换为被测的 SwiftPM target 名
  #else
      @testable import BearObs
  #endif
  ```

### 3.2 新增 `.swift` 文件必须同步登记到 `project.pbxproj`
`Package.swift` 按目录自动收录（注意：`BearObs/App` 已配置 `exclude: ["iOS"]`，且无 `BearObsTests/App` target），**一般无需修改 `Package.swift`**。
但 `BearObs.xcodeproj/project.pbxproj` 使用**显式成员列表**，每次新建 `.swift` 文件必须使用唯一 24 位十六进制 ID 同步写入 `PBXFileReference`、对应 `PBXGroup` 以及以下 `PBXSourcesBuildPhase`，并用 `plutil -lint BearObs.xcodeproj/project.pbxproj` 校验：

| 文件类别 | 应加入的 `PBXSourcesBuildPhase` | 常用 `PBXGroup` ID 参考 |
|---|---|---|
| 共享生产源码（`Domain/`、`Markdown/`、`Infrastructure/`、`Features/`） | `B0A000000000000000000060 /* App Sources */` **和** `BE0000000000000000000010 /* iOS Sources */` | `Domain`: `B0A0000000000000000000D2`<br>`UserState`: `C60000000000000000000021`<br>`Index`: `B0A000000000000000000122`<br>`Library`: `B0A000000000000000000152` |
| 共享单元测试（`BearObsTests/` 下除 Mac 专属编辑器外） | `B0A000000000000000000061 /* Unit Sources */` **和** `BE00000000000000000001F8 /* iOS Unit Sources */` | `DomainTests`: `B0A0000000000000000000D1`<br>`UserStateTests`: `C60000000000000000000022`<br>`IndexTests`: `B0A000000000000000000121`<br>`LibraryTests`: `B0A000000000000000000154` |
| iOS 专属视图（`BearObs/App/iOS/`） | **仅** `BE0000000000000000000010 /* iOS Sources */`（严禁加入 Mac `App Sources`） | `iOS`: `BE0000000000000000000020` |
| Mac 专属编辑面 | **仅** `B0A000000000000000000060 /* App Sources */`（且需在 `scripts/ci/verify-ios-coverage.sh` 显式排除） | `Library`: `B0A000000000000000000152` |

> 若新增了子目录（如 `BearObs/Domain/Review/`），可在对应父 `PBXGroup` 下新建子 `PBXGroup`（设 `path = Review; sourceTree = "<group>";`），或在同一父 `PBXGroup` 下使用相对 `path = Review/Foo.swift;`。

## 4. 常用验证命令

```bash
# 单模块快速 TDD（秒级）
xcrun swift test --disable-automatic-resolution --filter <TestClassName>

# 代码格式、工程脚本测试、fixture 契约与秘密扫描
make check

# macOS + iOS 模拟器 Debug/Release 四套构建门禁
make build

# iOS 共享核心单测 + iOS UI 冒烟测试 + 80% 覆盖率门禁
make test-ios

# Web 只读子工程独立门禁（仅修改 web/ 时运行）
make web-check && make web-test && make web-build
```
