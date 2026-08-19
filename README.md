# toView

toView 是一个本地优先的 macOS 稍后阅读工具。它不需要账号、服务器或云同步；Safari 和 Chrome 保存的网页都进入同一个本地资料库。

> 系统要求：macOS 13 或更高版本。当前 GitHub Release 是未使用 Developer ID 签名和公证的预览版，第一次打开 App 和启用 Safari 扩展时需要手动放行。

> 想最快开始使用，建议先安装 Chrome 版本。Safari 版本也可用，但当前未签名预览版在 Safari 每次完全退出后，通常都要重新允许未签名扩展。

## 快速安装

### 第一步：安装通用 App（Safari 和 Chrome 都需要）

1. 打开本仓库的 [GitHub Releases](../../releases/latest)，下载 `toView-<版本>-macOS-universal-unsigned.zip`。只想安装使用时，不要下载 GitHub 自动生成的 `Source code (zip)` 或 `Source code (tar.gz)`。
2. 解压 ZIP，将 `toView.app` 拖到系统的 `/Applications` 文件夹。不要把 App 留在“下载”文件夹。
3. 按住 Control 点击 `/Applications/toView.app`，选择“打开”。
4. 如果 macOS 仍然拦截，打开“系统设置 → 隐私与安全性”，在 toView 的提示旁点击“仍要打开”。
5. 启动成功后，macOS 顶部菜单栏会出现 toView 图标。它是菜单栏 App，不显示 Dock 图标是正常的。

无论使用 Safari 还是 Chrome，保存网页时都必须让 toView App 保持运行。App 也应继续放在 `/Applications/toView.app`；移动 App 会让 Chrome 本机通信失效。

### 第二步 A：在 Chrome 中安装

Chrome 除了上面的通用 App，还需要同一个 Release 中的第二个 ZIP。

1. 下载 `toView-<版本>-Chrome-unpacked.zip`。
2. 解压后会得到 `toView-Chrome` 文件夹。把整个文件夹放在长期保留的位置，例如“文稿”文件夹，不要继续放在可能被清理的临时目录。
3. 打开“终端”，输入 `cd `（`cd` 后有一个空格），把 `toView-Chrome` 文件夹拖进终端窗口，然后按回车。
4. 依次运行：

   ```bash
   /bin/bash ./script/install_chrome_host.sh
   /bin/bash ./script/check_chrome_host.sh
   ```

   最后一行显示 `Chrome Native Messaging registration is ready.` 即表示注册完成。

   请直接以当前登录用户运行，不要在命令前添加 `sudo`。

5. 在 Chrome 地址栏打开 `chrome://extensions`。
6. 开启右上角“开发者模式”，点击“加载已解压的扩展程序”（Load unpacked）。
7. 选择刚才解压出的 `toView-Chrome/WebExtension` 文件夹。
8. 确认扩展 ID 是 `keomhhohkangagccblehikpibokodglf`，并可在 Chrome 扩展菜单中将 toView 固定到工具栏。

Chrome 会记住 unpacked extension 的绝对路径。加载后不要移动、改名或删除 `toView-Chrome` 及其中的 `WebExtension` 文件夹；如果必须移动，请在 `chrome://extensions` 中移除旧项，再从新位置重新“加载已解压的扩展程序”。

更完整的说明见 [Chrome 安装与排错](docs/CHROME_INSTALL.md)。

### 第二步 B：在 Safari 中启用

Safari 扩展已经包含在通用 App ZIP 中，不需要下载第二个文件。

1. 确认 `/Applications/toView.app` 已至少启动过一次，并保持运行。
2. 打开“Safari → 设置 → 高级”，勾选“显示网页开发者功能”（Show features for web developers）。
3. 回到 Safari 设置，打开新出现的“开发者”（Developer）标签页。
4. 勾选“允许未签名的扩展”（Allow unsigned extensions），并按系统提示验证。
5. 打开“Safari 设置 → 扩展”，勾选 `toView Extension`。
6. 如果工具栏没有 toView，右键 Safari 工具栏并选择“自定工具栏”，将 toView 拖入工具栏。

Safari 16 及更早版本没有“开发者”设置标签页，请改用菜单栏中的“开发 → 允许未签名的扩展”。Safari 退出后通常会自动关闭“允许未签名的扩展”，下次启动 Safari 时需要重新允许；网页资料不会因此丢失。

更完整的说明见 [未签名 App 与 Safari 扩展安装说明](docs/INSTALL_UNSIGNED.md)。

### 可选：校验下载文件

如果同时下载了 Release 中对应的两个 `.sha256` 文件，请先让 ZIP 与 `.sha256` 位于同一文件夹，再在该文件夹中运行：

```bash
shasum -a 256 -c toView-*-macOS-universal-unsigned.zip.sha256
shasum -a 256 -c toView-*-Chrome-unpacked.zip.sha256
```

两条命令都显示 `OK`，说明下载文件完整。只使用 Safari 时只需校验 macOS App ZIP。

## 开始使用

1. 保持 toView 菜单栏 App 运行。
2. 在 Safari 或 Chrome 中打开普通的 `http` 或 `https` 网页。
3. 点击浏览器工具栏中的 toView 图标。
4. 看到“已保存”后，从 macOS 菜单栏打开 toView 即可查看。

浏览器内部页、扩展页、本地文件和其他非 HTTP(S) 地址不支持保存。重复保存同一个 URL 不会生成副本，而会更新时间、恢复为“待观看”并移到列表顶部。

## 主要功能

- Safari 和 Chrome 一键保存当前网页的标题、URL 和 favicon。
- 菜单栏显示待看数量，并提供“待观看”和“已归档”列表。
- 打开网页、手动归档、从归档恢复和删除；单纯打开网页不会自动归档。
- 完整资料库支持搜索标题、URL、笔记和标签。
- 为网页添加自由文本笔记和多个标签，统一新建、改名或删除标签。
- 批量归档和删除。
- 导出 JSON 或 Markdown。
- 相同 URL 去重，所有数据在 App 重启后保留。

## 隐私

- 数据默认只写入本机 SQLite 数据库，不需要注册、登录或联网。
- 扩展只在你点击工具栏按钮时读取当前标签页，不持续监控浏览历史。
- 扩展使用最小权限 `activeTab` 和 `nativeMessaging`，不申请 `<all_urls>`。
- 默认只保存网页元数据以及你填写的笔记和标签，不保存网页全文、截图或视频。
- 浏览器与 App 的通信只使用本机回环地址 `127.0.0.1`，不会向局域网开放端口。

## 常见问题

### App 无法打开

先按住 Control 点击 App 并选择“打开”。如果仍被阻止，到“系统设置 → 隐私与安全性”点击“仍要打开”。请确认 App 最终位于 `/Applications/toView.app`。

### 点击扩展后提示无法连接 toView

确认顶部菜单栏中有 toView 图标；没有时请重新打开 `/Applications/toView.app`。Chrome 用户还可以在 `toView-Chrome` 文件夹中运行：

```bash
/bin/bash ./script/check_chrome_host.sh
```

如果检查失败，重新运行 `/bin/bash ./script/install_chrome_host.sh`。若 Chrome 报 `Access ... is forbidden`，请核对扩展 ID 是否为 `keomhhohkangagccblehikpibokodglf`。

### Chrome 扩展突然不可用

最常见原因是 `toView-Chrome` 或 `WebExtension` 文件夹被移动、改名或删除。在 `chrome://extensions` 移除旧项，再从当前稳定位置重新加载 `WebExtension`。

### Safari 看不到扩展

先启动 App，再重新开启“允许未签名的扩展”并检查“Safari 设置 → 扩展”。仍未出现时，可在终端运行：

```bash
pluginkit -mAvvv -p com.apple.Safari.web-extension
```

输出中应能找到 `/Applications/toView.app`。

### 某些页面无法保存

这是预期限制。`chrome://`、Safari 内部页、`file://`、浏览器扩展页等受限地址不会被保存。

## 卸载

### Chrome

1. 在 `chrome://extensions` 中移除 toView。
2. 在仍然保留的 `toView-Chrome` 文件夹中运行：

   ```bash
   /bin/bash ./script/uninstall_chrome_host.sh
   ```

3. 删除 `toView-Chrome` 文件夹。

卸载脚本只移除 toView 的 Chrome Native Messaging 注册，不会删除 Chrome Profile、其他扩展、App 或本地资料库。

### Safari 与 App

1. 在“Safari 设置 → 扩展”中停用 toView。
2. 从菜单栏退出 toView。
3. 将 `/Applications/toView.app` 移到废纸篓。

本地资料库默认会保留。若也要清除数据，请先在资料库窗口导出备份，再通过 Finder 的“前往文件夹”检查并删除 `~/Library/Containers/com.shawn.toview`。删除该容器后数据不可恢复。

## 没有付费 Apple Developer 账号时的限制

当前 GitHub Release 使用 ad-hoc 签名，适合个人使用、开发测试以及愿意手动放行的用户，不要求你拥有付费 Apple Developer 账号，也不要求从 Mac App Store 安装。

限制来自 macOS 和 Safari：

- macOS 第一次打开 App 时需要通过 Gatekeeper 手动放行。
- Safari 必须开启“允许未签名的扩展”，而且 Safari 退出后通常需要重新开启。
- 无法提供经过 Developer ID 签名和 Apple 公证版本所具备的一次安装、长期无提示体验。

如果未来需要面向普通用户长期分发，可以使用 Apple Developer Program 的 Developer ID 签名并公证；这仍然不要求上架 Mac App Store。

## 从源码构建

需要 macOS 13+ 和完整 Xcode。克隆仓库后，在仓库根目录运行：

```bash
./script/build_and_run.sh
```

脚本会构建 macOS App、Safari Extension 和内置 Chrome Host，并启动最新 Debug 版本。其他可用模式：

```bash
./script/build_and_run.sh --verify
./script/build_and_run.sh --logs
./script/build_and_run.sh --telemetry
./script/build_and_run.sh --debug
```

生成与 GitHub Release 相同结构的未签名预览包：

```bash
./script/package_unsigned.sh 0.1.0-preview
```

产物写入 `dist/`，包括 macOS 通用 App ZIP、Chrome unpacked ZIP 和各自的 SHA-256 校验文件。

## 实现概览

```text
Safari Web Extension ─→ Safari Native Handler ─┐
                                                ├─→ 127.0.0.1 本机桥接 ─→ macOS 菜单栏 App ─→ SQLite
Chrome MV3 Extension ─→ Chrome Native Host ────┘
```

Safari 和 Chrome 共用主要 popup 前端代码。Chrome Host 内置在 App 中，并只接受固定扩展 ID `keomhhohkangagccblehikpibokodglf`。源码入口：

```text
WebExtension/                 Safari / Chrome 共用前端
toView/toView.xcodeproj       macOS App 与扩展工程
toView/toView/                SwiftUI App、数据层与服务
toView/toView Extension/      Safari Native Messaging handler
toView/ChromeNativeHost*/     Chrome Native Messaging Host
Tests/                        数据层与 Host 测试
script/                       构建、打包和安装脚本
docs/                         详细安装说明
```
