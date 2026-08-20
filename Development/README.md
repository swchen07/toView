# Development

这里存放只面向项目开发者的自动化测试和辅助材料。

```bash
swift test --disable-sandbox
./script/build_and_run.sh --verify
./Development/Scripts/verify_release_archives.sh dist/*.zip
./Development/Scripts/verify_release_version.sh v1.2.0
```

`build_and_run.sh` 会直接启动 Debug 可执行文件，并注销该 Debug App 内嵌的扩展。这样本地开发不会在 Safari 中额外保留一份与 `/Applications/toView.app` 同名的扩展。若需要调试 Safari Extension 本体，请先确保系统中没有其他展开的 `toView.app` 副本，再从 Xcode 运行对应 scheme。

`Platforms/Packaging/package_unsigned.sh` 使用显式白名单生成面向用户的 Release ZIP，因此不会把本目录、GitHub workflow、SwiftPM 测试或构建缓存放入安装包。

注意：toView 是公开仓库，GitHub 网页和 `git clone` 仍会公开这里的测试源码。“下载者不可见”只指普通用户应下载的 macOS/Chrome Release 安装包，而不是对公开源码隐藏。
