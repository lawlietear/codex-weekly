# CodexWeekly

在桌面查看 Codex 剩余额度和重置时间，按天保存历史，查看用量分析。两端都需要本机已登录的 Codex CLI。个人历史保存在使用者的电脑上。

## 下载应用

| 平台 | 下载 | 使用方式 |
| --- | --- | --- |
| macOS · Apple Silicon | [2.6.10 ZIP，含 Mini 1.1.1](https://github.com/lawlietear/codex-weekly/releases/download/macos-v2.6.10/CodexWeekly-macOS-2.6.10-arm64.zip) | 解压后把两个应用放在同一目录。最低部署目标为 macOS 13.0，应用未经 Apple 公证。 |
| Windows · x64 | [2.6.6 EXE](https://github.com/lawlietear/codex-weekly/releases/download/windows-v2.6.6/CodexWeekly-Windows-2.6.6-x64.exe) | 直接运行，无需另装 Python。右键卡片可切换 Mini。 |

两种卡片共用用量和历史。若程序找不到 Codex CLI，在卡片右键菜单的设置中选择路径。版本说明、SHA-256 和旧版下载见 [Releases](https://github.com/lawlietear/codex-weekly/releases)。

升级前请退出旧版并备份历史。新版加快了分析页加载和导出，修正同一周期跨日回退后的重复计量。比如昨天已达 70%，今天从 42% 回升到 73%，只确认新增 3 个百分点。升级后请从卡片重新打开分析页，历史表中的采样增长会在下一次成功保存小时快照时重算。

## 从源码构建

macOS 安装 Command Line Tools 后，从根目录运行 `sh build.sh` 和 `sh Mini/build.sh`。Windows 在 `Windows/` 下使用 mise 和 uv，执行 `mise run build`。保留同级 Resources 目录。

有写权限的维护者可从 [Windows x64 工作流](https://github.com/lawlietear/codex-weekly/actions/workflows/windows.yml) 手动启动测试和打包。工作流上传 EXE 供下载，发布 Release 需另行操作。
