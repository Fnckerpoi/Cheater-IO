# 用技能引导安装 Turbo IO

`android` 分支的 [turbo-io 技能](../skills/turbo-io/SKILL.md)帮助 Codex 与 Claude Code 检查 Android 宿主扩展的环境、输入版本和构建结果。许可见 [LICENSING.md](LICENSING.md)。

也可直接复制 [Android 接入提示词](AI_SETUP.md#android-模型和导航)，提供[雷鸟 AI Android 官方下载入口](https://rayneo.cn/commonPage/venus/appDownload/index_m.html)及所选版本。iOS 独立客户端和 Web 预览使用 [ios-v1 的接入技能](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v1/skills/turbo-io/SKILL.md)，官方宿主扩展使用 [ios-v2 的构建说明](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v2/official-addon/README.md)。

## 一行安装

安装 Node.js/npm 和 Codex 或 Claude Code 后，在本仓库 `android` 分支根目录运行。命令使用固定版本的 Vercel Skills 安装器。

```sh
DISABLE_TELEMETRY=1 npx --yes skills@1.5.24 add . --skill turbo-io -g -a codex claude-code --copy
```

`-g` 是用户级安装，`--copy` 复制完整技能及参考文档，安装器保留目标确认。若已有同名技能，先备份或比较，别盲目覆盖。只用一个助手时将 `-a codex claude-code` 改为 `-a codex` 或 `-a claude-code`。去掉 `-g` 则安装到当前项目，适合不想更改全局配置的用户。

新开助手会话，输入：

> 使用 turbo-io 技能，在 android 分支检查宿主扩展的构建环境与支持的 APK 版本，再核对我准备的输入。

Claude Code 可显式使用 `/turbo-io`；Codex 可在技能选择器选中它或显式提及 `turbo-io`（CLI 也可用 `$turbo-io`）。如果未发现技能，重启助手后再检查。

## 手动安装

不使用安装器也可以克隆仓库，将 **整个** `skills/turbo-io` 文件夹复制到以下其中一处；目标已存在时先比较，不覆盖个人修改：

| 助手 | 当前项目 | 用户级 |
| --- | --- | --- |
| Codex | `.agents/skills/turbo-io` | `~/.agents/skills/turbo-io` |
| Claude Code | `.claude/skills/turbo-io` | `~/.claude/skills/turbo-io` |

参考文档、许可与通知也要一起复制，不只复制 SKILL.md。技能目录不是源码工程目录，构建时使用完整的 `android` 分支工作目录。

## Android 接入流程

1. 核对当前目录与已有改动；没有源码时克隆到新目录，不覆盖旧工程。
2. 按[宿主扩展说明](../android-addon/README.md)核对 JDK、Android SDK 与构建所需的输入。
3. 对照[宿主维护指南](../android-addon/docs/HOST_UPGRADE_MAINTENANCE.md)核对官方 APK 版本、构建号和 SHA-256，匹配后构建、打包并查看收据。
4. 用户使用自己的 keystore 签名。扩展沿用宿主的眼镜配对，设备安装、连接及镜片显示分别验收。
5. 按需配置模型和[只读知识库参考服务](../knowledge-bridge/README.md)，服务 Key 在自己的 App 中填写。

助手应记录实际通过的阶段，包括环境检查、源码构建、APK 验包和指定设备上的运行。签名及硬件测试需要用户自己的 keystore 和设备。

## 更新和验证

更新前检查上游变化并备份自己的技能修改，再重新运行安装命令。技能结构校验与隔离项目级安装不代表两个助手都已完成自动真机安装；硬件与服务配置按 [Android 接入流程](AI_SETUP.md) 单独验收。

格式和安装方式参考：[Codex Skills](https://learn.chatgpt.com/docs/build-skills)、[Claude Code Skills](https://code.claude.com/docs/en/skills)、[Vercel Skills 安装器](https://github.com/vercel-labs/skills)。
