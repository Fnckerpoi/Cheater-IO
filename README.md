# Turbo IO · iOS V2 官方 App 扩展

`ios-v2` 用于开发雷鸟 AI iOS 官方 App 的 Turbo IO 扩展。宿主版本和构建号决定应使用哪个扩展目录和输入包。

## 宿主版本

| 雷鸟 AI iOS | 开发入口 | 进度 |
| --- | --- | --- |
| **1.1.1（586）** | [iOS V2 模块与构建说明](official-addon/ios130-edition/README.md) · [输入摘要](official-apps/ios/1.1.1/audit.json) | FPS-Agent工作台、Cortrix 知识库、SCADA 前台监控。集成包需重新签名，实机待验收。 |
| **1.0.30（523）** | [523 迁移源码](official-addon/ios130-edition/README.md) · [原厂 IPA 与 10715/CROWN2 发布](https://github.com/Turbo1123/Turbo-IO/releases/tag/strix-10715-crown2) | 业务库与源码适配层已构建并通过模拟器测试。523 可安装集成包及真机闭环待验收。 |
| **1.0.21（1）** | [原厂输入与审计](official-apps/ios/1.0.21/README.md) · [TMIG2-VIDEO-R1](firmware-research/README.md) | 上游提供研究输入与配套固件，未验证本分支扩展适配。 |
| **1.0.7（230）** | [APP107 构建](official-addon/ios107-edition/README.md) · [TMG2 实验 OTA](official-addon/ios107-edition/OTA.md) | 上游曾在匹配设备上确认 TMG2 升级。 |
| **1.0.6（218）** | [TMIG1](official-addon/tmig1-edition/README.md) · [NAVS3](official-addon/navs3-edition/README.md) | 按所选扩展的固件配对与版本校验构建。 |
| 更早版本 | [iOS V2 构建与兼容性](official-addon/README.md) | 根据对应版本说明选择。 |

## iOS V2 开发入口

主线以 1.1.1（586）为准，保留 523 兼容。详见[构建说明](official-addon/ios130-edition/README.md)和[眼镜交互与验收](official-addon/ios130-edition/ASSISTANT.md)。586 可选普通问句分流、后台明确口令、手机问答自动上镜。FPS-Agent 与 SCADA 支持跨页面前台持续更新。官方语音仍会处理。

在仓库根目录运行 `python3 scripts/export-ios-v2.py artifacts/ios-v2-export`，目标目录需尚未创建。[导出脚本](scripts/export-ios-v2.py) 读取所选 Git 跟踪文件的工作区内容和语音说明，分别生成以下源码包，原仓库保持不变。

- `Cheater-ios-v2.zip` 含主线插件、两个宿主的审计记录、四个 APP107 共用文件和[独立双卡验证工程](official-addon/ios130-edition/widget-probe/README.md)。
- `Cheater-APP107-compat.zip` 保留旧版助手、工具与 TMG2 OTA 的独立工程，包含配套固件研究源码和对应原厂归档。旧版构建仍引用其他模块。两个包都不含可安装 IPA，不要混用宿主或固件。

### 其他独立项目与历史资料

- [TAR2 投屏与 TVP2 配套说明](docs/TVP2_TAR2.md) · [高清传输与离线测试](official-addon/tar2-display/README.md) · [独立 AirPlay 接收 SDK](official-addon/tar2-airplay/README.md)（GPL-3.0-or-later，需单独集成）
- [源码、构建与签名](official-addon/README.md) · [操作手册](official-addon/docs/V2_USER_GUIDE.md) · [原厂 IPA 输入索引](official-apps/ios/README.md)
- [开发者 SDK 与应用模板](docs/DEVELOPER_ECOSYSTEM.md) · [应用模板](app-gallery/README.md) · [仪表盘服务](dashboard-service/README.md)
- [眼镜端固件研究](firmware-research/README.md) · [Apple Watch 遥控](watch-remote/README.md)

## 让 Claude Code / Codex 帮你接入

> 在当前 Turbo IO 的 ios-v2 工作区，按我指定的雷鸟 AI iOS 版本核对源码目录、原厂输入和构建条件。先运行对应的离线测试与构建，再说明安装和真机验证还缺哪些条件。分别报告构建、应用内运行和眼镜实测结果。

[接入步骤](docs/AI_SETUP.md) · [Agent Skill](docs/AGENT_SKILL.md)

<a id="ios107-update"></a>

## 2026-10-19 · iOS 1.0.7 已适配，TMG2 刷机实测通过

**用户在 iPhone 17 Pro Max 安装 1.0.7（230）APP107 后，实测反馈“没啥问题”。** 安装后已回读新版插件加载标记、版本/UUID 门槛及关键回调。公开版从已脱敏的 NAVS3 基线整理，单独编译与离线回归；用户反馈不等于所有功能、机型和后台场景的全量验收。

本轮保留矢量小地图、两/三排菜单配置及现有扩展模块，**只更新手机，不修改眼镜固件**。沿用已安装的 TMG2，无需为了手机升级再次刷机。8 个关键 native 类的 110 个既有方法签名与 Flutter 桥接检查通过；没有把旧版地址直接套到新版。

**OTA 已开放：2026-10-19 在 iPhone 17 Pro Max / 1.0.7（230）上实刷原样 TMG2 成功。** 官方日志确认传输 100%、安装成功、重连版本匹配；刷后已重启手机 App，恢复授权 0。公开代码新增 1.0.7 专用查询路由与宿主校验，不套用 1.0.6 偏移。打包即包含升级通道，但不会自动授权或刷写；请按[新版教程](official-addon/ios107-edition/OTA.md)操作，刷后完成收尾。本轮复用校验一致的官方缓存，不宣称重新网络下载或全部机型验收。手机锁屏导航问题仍保留；Dots 仍未完成。

公开源码、构建及测试，不公开个人签名 IPA、Cookie、Key、私人服务地址、设备备份或微信读书网页正文适配。[原厂 1.0.7 砸壳／去签名输入](official-apps/ios/1.0.7/README.md)已单独归档，未合并 Turbo IO，需自行合法使用与签名；历史原厂 1.0.6 输入不能用于 1.0.7 打包。

**[1.0.7 源码 / 构建与版本对比](official-addon/ios107-edition/README.md) · [APP107 OTA 预发布](https://github.com/Turbo1123/Turbo-IO/releases/tag/ios107-app107-ota-20261019) · [现有 TMG2 固件](firmware-research/strix-1.0.5.5-tmg2/README.md)**

## 其他分支

[Android V2](https://github.com/Fnckerpoi/Cheater-IO/tree/android) · [iOS V1](https://github.com/Fnckerpoi/Cheater-IO/tree/ios-v1) · [Turbo IO 上游](https://github.com/Turbo1123/Turbo-IO)

## 许可

原创源码采用 [PolyForm Noncommercial 1.0.0](LICENSE)。原厂 App、固件与第三方组件按各自授权使用。原厂 IPA 通过发布附件提供，合并和开发者签名在本地完成。[许可说明](docs/LICENSING.md) · [第三方通知](THIRD_PARTY_NOTICES.md)

<a id="support"></a>

## 请我喝杯咖啡 ☕

如果 Turbo IO 对你的研究和开发有所帮助，觉得好用，欢迎自愿打赏。感谢支持！请不要在打赏前私信要求作者先加功能，也不要用“做完某功能就打赏”作为交换条件；功能建议欢迎在 Issues 讨论，不承诺采纳或排期。

打赏完全自愿，不代表购买软件、功能定制、技术支持、售后或商业授权，不产生交付义务，也不改变本项目的非商业许可。

<p align="center">
  <img src="https://github.com/Turbo1123/turbometa-rayban-ai/raw/main/screenshots/%E8%AF%B7%E6%88%91%E5%96%9D%E5%92%96%E5%95%A1.png" alt="请我喝杯咖啡 · 自愿捐赠支持 Turbo IO" width="360" />
</p>
