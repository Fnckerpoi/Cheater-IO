---
name: turbo-io
description: "Set up the Android V2 host extension for 雷鸟 iO / RayNeo iO in Cheater-IO. Use for Android checkout, build prerequisites, official APK compatibility, packaging and device verification."
---

# Turbo IO 快速接入

帮助用户从 `android` 分支构建并验证雷鸟 iO 的 Android 宿主扩展。

## 入口与工作目录

- 使用 [Cheater-IO 的 android 分支](https://github.com/Fnckerpoi/Cheater-IO/tree/android)。在项目根目录检查 `android-addon/build.sh` 和 `android-addon/host-profiles.mjs`。安装后的技能副本可位于项目之外。
- 复用已有工作区前先看 `git status --short`。需要源码时，在新目录克隆指定分支，保留现有改动。
- 从源码根目录的 `android-addon/README.md` 和 `android-addon/docs/HOST_UPGRADE_MAINTENANCE.md` 核对依赖、宿主版本与测试输入。随技能附带的[接入流程](references/bring-up.md)列出实际命令。

## 选择最短可验收路径

1. 从项目根目录运行 `node android-addon/tests/HostProfilesTest.mjs`，可在无手机、无官方 APK 的环境中验证宿主配置的测试样例。
2. 构建前按源码构建说明准备 JDK、Android SDK 和所需测试输入。按宿主维护指南核对用户取得的官方 APK 版本、构建号和 SHA-256，匹配后编译、打包，记录打包收据。
3. 用户要求设备验证时，使用自己的签名和测试手机，沿用官方配对，按目标实测服务与镜片。
4. iOS 独立客户端、Web 预览及电脑端 Codex bridge 见 [ios-v1 接入流程](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v1/skills/turbo-io/references/bring-up.md)。iOS 官方宿主扩展使用 [ios-v2 构建说明](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v2/official-addon/README.md)。

## 不能省略的项目边界

- 当前项目及本技能面向非商业学习研究；开始前阅读当前源码的 LICENSE 与 `docs/LICENSING.md` 并告知用户。若明确要商业部署，先说明需要相应有效授权，不把本许可描述成允许商用的 MIT；历史 MIT 内容及第三方权利分别按原许可判断。
- 官方宿主扩展沿用宿主的配对与语音识别。用户选择自己的 keystore；换签安装前检查证书并保留已有应用和数据。
- 用户在扩展界面填写自己的模型或搜索服务 Key；采集、上传录音和服务验证按所选功能进行。
- 如需电脑端知识检索，按源码的 `knowledge-bridge/README.md` 配置 Android 的可选只读参考服务。

## 交付

记录本次 checkout、构建命令、宿主版本和打包收据。分别标明通过的配置自测、APK 验包和指定设备上的安装、连接与镜片显示。
