# 安装 Chrome 预览版

Chrome 支持使用与 Safari 共用源码的 Manifest V3 unpacked extension，以及内置在 macOS App 中的 Native Messaging Host。安装脚本只注册 toView 自己的 host manifest，不会修改 Chrome 的 `Default`、其他 Profile、扩展偏好或企业 policy。

## 当前打包契约

以下值是 App、Chrome extension 和安装脚本之间的固定接口：

| 项目 | 固定值 |
| --- | --- |
| App | `/Applications/toView.app` |
| Host executable | `/Applications/toView.app/Contents/Helpers/toViewChromeHost` |
| Native host name | `com.shawn.toview` |
| Chrome extension ID | `keomhhohkangagccblehikpibokodglf` |
| Allowed origin | `chrome-extension://keomhhohkangagccblehikpibokodglf/` |
| Unpacked extension | Chrome 支持包或仓库内的 `WebExtension/` |

`toViewChromeHost` 已作为独立 executable target 构建，并由 App target 嵌入上述固定路径。安装脚本会先验证 Host 可执行，以及 Chrome manifest 的 `key` 能推导出上表的固定 ID；任一条件不满足时都不会写入注册。

## 获取安装文件

推荐从同一个 GitHub Release 下载：

1. `toView-*-macOS-*-unsigned.zip`：解压后得到 `toView.app`。
2. `toView-*-Chrome-unpacked.zip`：解压后得到 `toView-Chrome/`，其中包含 `WebExtension/`、`script/` 和 `INSTALL.md`。
3. 分别使用旁边的 `.sha256` 文件校验下载内容，例如：

```bash
shasum -a 256 -c toView-*-macOS-*-unsigned.zip.sha256
shasum -a 256 -c toView-*-Chrome-unpacked.zip.sha256
```

也可以直接使用源码 checkout；下文所有命令都从仓库根目录或解压后的 `toView-Chrome/` 根目录运行。

## 前置条件

1. 将 `toView.app` 放在 `/Applications`，并至少手动打开一次。
2. 将可信的 `toView-Chrome/` 解压目录或源码 checkout 保留在稳定的绝对路径；Chrome 会从其中加载 unpacked extension。
3. 确认 App 正在菜单栏运行。当前 Native Host 只负责在 Chrome stdio 协议和 toView 本机桥接之间转发，SQLite 仍由 App 管理。

首次安装前，先进行一次不会写入系统的验证：

```bash
./script/install_chrome_host.sh --dry-run
```

验证会检查 App、Host、扩展 manifest 和固定 ID，但不会注册 Host。请以当前登录用户运行脚本，不要使用 `sudo`。

## 注册 Native Messaging Host

运行：

```bash
./script/install_chrome_host.sh
```

脚本会验证：

- App 和 Host 均位于绝对路径，且 Host 可执行；
- extension 是 Manifest V3 并声明 `nativeMessaging`；
- extension manifest 的 `key` 推导出的 ID 等于固定 ID；
- host manifest 只允许固定的 extension origin，不接受通配符。

通过后，脚本以原子替换方式写入当前用户的：

```text
~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.shawn.toview.json
```

这是 Chrome 官方的 macOS 用户级 Native Messaging 注册目录。它位于 Chrome 用户数据根目录，但不属于任何具体 Profile。

注册完成后运行：

```bash
./script/check_chrome_host.sh
```

检查全部通过并显示 `Chrome Native Messaging registration is ready.`，才表示 Chrome 本机通信已经准备好。检查脚本是只读的；缺少 Host、manifest key 或注册不一致时退出码为 `1`。

## 手动加载 unpacked extension

脚本不会自动操作 Chrome，也不会启用开发者模式：

1. 打开 `chrome://extensions`。
2. 开启右上角“开发者模式”。
3. 点击“加载已解压的扩展程序”。
4. 选择当前 `toView-Chrome/`（或源码 checkout）中的 `WebExtension/` 文件夹。
5. 核对页面显示的 ID 必须是 `keomhhohkangagccblehikpibokodglf`。

如果移动了 `toView-Chrome/` 或仓库目录，需要在 Chrome 中重新选择新的 `WebExtension/` 路径。manifest 的 `key` 会保持 extension ID 不变。

## 验证和排错

重新运行：

```bash
./script/check_chrome_host.sh
```

如果 Chrome 报错：

- `Specified native messaging host not found`：检查用户级 manifest 路径和其中的绝对 Host 路径。
- `Access ... is forbidden`：检查实际 extension ID 是否等于固定 ID。
- `Native host has exited`：确认 App 正在运行，并检查 Host 的 stderr；Host 的 stdout 只能输出 Chrome 长度前缀 JSON 协议。

安装或更新注册后，如果 Chrome 仍缓存旧错误，可在 `chrome://extensions` 重新加载 extension；脚本本身不会关闭或重启日常 Chrome。

## 卸载注册

```bash
./script/uninstall_chrome_host.sh
```

卸载脚本只删除 `com.shawn.toview.json`，而且会先确认其中的 host name。它不会删除 App、本地 SQLite 资料库、unpacked extension 文件夹、Chrome Profile 或其他扩展。随后可在 `chrome://extensions` 手动移除 toView。

## 官方规范

- [Chrome Native Messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging)
- [使用 manifest `key` 保持固定 extension ID](https://developer.chrome.com/docs/extensions/reference/manifest/key)
- [Chrome extension 分发方式](https://developer.chrome.com/docs/extensions/how-to/distribute)
