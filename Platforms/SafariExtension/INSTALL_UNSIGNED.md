# 安装未签名预览版

这份说明适用于没有 Apple Developer 付费会员的开发版和 GitHub 预览版。

## 安装 App

1. 从 GitHub Releases 下载 `toView-*-macOS-*-unsigned.zip`。
2. 解压后将 `toView.app` 移到 `/Applications`。
3. 按住 Control 点击 App，选择“打开”。
4. 如果 macOS 仍然阻止启动，前往“系统设置 → 隐私与安全性”，找到 toView 的提示并选择“仍要打开”。
5. 启动后确认菜单栏出现 toView 图标。

如需使用 Chrome，推荐先在 toView 的“设置 → 浏览器”中点击“准备或更新”，再按向导完成 Chrome 的“加载已解压”确认。若 App 内向导不可用，也可以从同一个 Release 下载 `toView-*-Chrome-unpacked.zip`，按 [Chrome 安装说明](../ChromeExtension/INSTALL.md) 使用手动脚本；支持包已经包含所需脚本和 `WebExtension/`，无需源码 checkout。

## 启用 Safari Extension

Safari 对未签名扩展的限制独立于 Gatekeeper。只在“隐私与安全性”中放行 App 并不够。

1. 确认 `/Applications/toView.app` 已存在，并至少启动过一次。
2. 打开“Safari → 设置 → 高级”，勾选“显示网页开发者功能”（英文为 `Show features for web developers`）。
3. 回到 Safari 设置，打开新出现的“开发者”（`Developer`）标签页。
4. 勾选“允许未签名的扩展”（`Allow unsigned extensions`），并按系统要求验证。
5. 打开“Safari 设置 → 扩展”，勾选 `toView Extension`。
6. 如工具栏尚未显示图标，右键 Safari 工具栏选择“自定工具栏”，将 toView 放入工具栏。

Safari 16 及更早版本没有“开发者”设置标签页，请改用菜单栏中的“开发 → 允许未签名的扩展”。

Apple 会在 Safari 退出后关闭“允许未签名的扩展”，所以下次启动 Safari 时可能需要重新执行第 4 步。这是无 Developer ID 分发的系统限制，不是 toView 的数据或权限设置。

如果启用后仍未出现，可在终端运行下面的诊断命令；输出中应包含 `/Applications/toView.app`：

```bash
pluginkit -mAvvv -p com.apple.Safari.web-extension
```

## 使用

1. 保持 toView 菜单栏 App 运行。
2. 打开一个普通的 `http` 或 `https` 网页。
3. 点击 Safari 工具栏中的 toView 图标。
4. 弹窗显示“已保存”后，可从菜单栏查看记录。

Safari 内部页、本地文件和其他受限 URL 不支持保存。

## 卸载

1. 在 Safari 设置中停用扩展。
2. 退出 toView。
3. 将 `/Applications/toView.app` 移到废纸篓。

本地数据库保留在 macOS 为 App 分配的 Application Support/沙箱容器中。若希望连同数据一起移除，请先从资料库导出备份，再手动删除对应的 `com.shawn.toview` 容器。
