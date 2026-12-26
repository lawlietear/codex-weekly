# CodexWeekly

在桌面卡片上查看 Codex 剩余额度、重置时间和每日历史。两个平台都需要本机已登录的 Codex CLI。个人历史保存在使用者的电脑上。

## 下载应用

- [macOS 2.6.8，含 Mini](https://github.com/lawlietear/codex-weekly/releases/tag/macos-v2.6.8) · Apple Silicon，macOS 13 起。解压 ZIP 后把两个应用放在同一目录。应用未经 Apple 公证。
- [Windows 2.6.4](https://github.com/lawlietear/codex-weekly/releases/tag/windows-v2.6.4) · x64，下载 EXE 直接运行，无需 Python。此版不含 Mini。

## 从源码构建

macOS 在安装 Command Line Tools 后，从根目录运行 `sh build.sh` 和 `sh Mini/build.sh`。Windows 在 `Windows/` 下使用 mise 和 uv，执行 `mise run build`。保留同级 Resources 目录。

主分支包含 Windows 2.6.5 的 Mini 源码，尚待 Windows 打包验收。Windows 2.6.4 的同期源码见对应发布标签。
