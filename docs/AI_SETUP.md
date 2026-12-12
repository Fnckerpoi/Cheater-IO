# 用 Claude Code / Codex 接入 Turbo IO iOS V2

1. 在仓库的 ios-v2 分支确认目标雷鸟 AI 版本和构建号，按[版本索引](../README.md#宿主版本)进入对应源码目录。
2. 使用该目录的构建及测试命令。验证业务库与扩展源码时，按[操作手册](../official-addon/docs/V2_USER_GUIDE.md)选择本地测试或预览。
3. 需要在手机上安装时，准备有权使用的[匹配原厂输入](../official-apps/ios/README.md)和自己的本地签名材料。按目标版本的说明核对包标识、版本与哈希，再使用该版本的打包入口。
4. 分别记录源码测试、构建、签名、安装、手机功能和眼镜结果。523 的现阶段交付与验收缺口见[523 迁移说明](../official-addon/ios130-edition/README.md)。

在应用设置或系统钥匙串中配置服务凭据。真机验收需确认目标设备和适用固件。另可使用本仓库的 [Agent Skill](AGENT_SKILL.md)。
