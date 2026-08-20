# toView 项目结构

toView 按职责分为六层。目录表达的是代码所有权，不代表每一层都必须成为独立 Swift module。

```text
Frontend ──→ Features ──→ Storage
    │             │
    │             └────→ Backend bridge contract
    │
Platforms ─────────────→ Backend
```

## 1. Development

`Development/` 只保存自动化测试和开发辅助材料，不参与 App 或浏览器扩展的运行时构建。

- `Development/Tests/toViewCoreTests/`：模型、SQLite、URL 规范化与导出测试。
- `Development/Tests/ChromeNativeHostTests/`：Chrome Native Messaging Host 测试。
- `Development/Scripts/`：发布产物边界等开发期自动检查。

面向普通用户的 macOS 和 Chrome Release ZIP 使用显式白名单打包，不包含 `Development/`。由于仓库是公开的，查看 GitHub 源码或执行 `git clone` 的开发者仍然可以看到测试代码。

## 2. Storage

`Storage/` 负责持久化和数据表达，不依赖 SwiftUI、浏览器或平台 UI。

- `Models/`：网页与标签模型。
- `Persistence/`：SQLite schema、迁移和 repository。
- `Utilities/`：URL 规范化。
- `Export/`：JSON 与 Markdown 导出。

该目录同时构成 SwiftPM 的 `toViewCore` target。

## 3. Features

`Features/` 负责用户可感知的业务能力和状态编排。

- `Library/`：待观看、归档、搜索、笔记、标签和批量操作。
- `BrowserIntegration/`：Safari/Chrome 检测、扩展状态、Chrome 授权安装向导与保存请求集成。
- `SoftwareUpdate/`：从公开 GitHub Releases 检查版本，并验证下载页面来源。

功能层可以调用 Storage 和 Backend 的协议，但不应包含扩展 manifest、安装脚本或 Xcode 工程配置。

## 4. Frontend

`Frontend/` 保存用户直接交互的界面。

- `macOS/App/`：SwiftUI App 入口和 composition root。
- `macOS/Views/`：菜单栏、资料库、设置、笔记与标签界面。
- `macOS/Resources/` 与 `Configuration/`：App 资源、Info.plist 和 entitlement。
- `BrowserExtension/`：Safari 与 Chrome 共用的 Manifest V3 popup 前端。

浏览器前端只有一份源码；Safari target 引用它，Chrome Release 打包器复制它。

## 5. Backend

`Backend/` 负责本机进程间通信，不拥有 UI。

- `Bridge/`：长度前缀 JSON 协议和本机 loopback server。
- `ChromeNativeHost/Core/`：Chrome stdio 与本机 bridge 的转发逻辑。
- `ChromeNativeHost/Executable/`：Host executable 入口。

SQLite 最终仍由 macOS App 管理，Chrome Host 不直接访问数据库。

## 6. Platforms

`Platforms/` 保存平台适配、安装与发布配置。

- `macOS/`：Xcode 工程。
- `SafariExtension/`：Safari Native Handler、扩展配置和安装说明。
- `ChromeExtension/`：Chrome Native Host 注册脚本和安装说明。
- `Packaging/`：生成 macOS 与 Chrome Release ZIP 的白名单打包脚本。

GitHub Actions 因平台约定仍位于根目录 `.github/workflows/`，但职责上属于 Development/Packaging 自动化。

## 稳定入口

- 本地构建、运行和诊断：`./script/build_and_run.sh`
- Swift 测试：`swift test --disable-sandbox`
- 未签名 Release 打包：`./Platforms/Packaging/package_unsigned.sh <版本>`
- Xcode 工程：`Platforms/macOS/toView.xcodeproj`

根目录的 `script/build_and_run.sh` 是 Codex Run action、README 和本地开发者共用的稳定入口，因此有意保留在原位置。

## 后续边界

这次重组只改变物理结构和构建引用，不改变 bundle ID、Chrome extension ID、Native Host 名称、数据库位置或 Release 包目录。后续若拆分 Swift modules，应先把 bridge DTO 的访问控制改为公共 API，再逐层收紧依赖。
