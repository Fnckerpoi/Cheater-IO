# iOS V2 工作台、知识库与 SCADA

主交付宿主为雷鸟 AI **1.1.1（586）**，最低 iOS 16。兼容 1.0.30（523），保留原包的 iOS 18 要求。两者使用同一套源码，沿用目录名和 `Host523` 接口。Android 参照提交为 `8dd237b`。另附独立的[官方 Widget 双卡验证工程](widget-probe/README.md)，需单独构建与导入。0.3.1 支持 586 研究版本机 TLS 自动同步、手动快照与模拟。已在实体眼镜验证前台双栏、断流保护和本机 TLS 自动同步，FPS-Agent 会话状态和 SCADA 近距温压分别在真机验证了连续更新。完整历史、真机前后台恢复和桌面安装仍待验证。

## 从哪里进入

工作台已更名为 **FPS-Agent工作台**。新旧入口使用相同的授权账号及绑定，语音兼容「FPS-Agent」「AA」「DSH」。586 研究版另提供 [OTA 实验固件刷写](OTA.md)，当前可校验固定 ZIP 和解压目录，未接入真机写入通道。

签名安装并启动后，在雷鸟主界面右下方点 **Turbo → Turbo IO**。不需要先连接眼镜即可配置和使用手机端功能。若入口不出现，先核对签名后的标识、版本和构建号。586 统一使用 `com.duriea.CheaterIO`，主屏名称为 `CheaterIO`。默认命令与 `--research` 兼容入口生成同一应用标识。旧版 523 保留原有兼容行为。

| 入口 | 首次使用 | 验收要点 |
| --- | --- | --- |
| FPS-Agent工作台 | 通过官方授权页登录，选择电脑、项目、运行时、会话、模型与权限，核验并保存绑定。 | 当前有效会话在前台持续查询，活跃时每轮等待 5 秒，空闲或结束后等待 30 秒。结束本地跟踪可停止。检查续聊是否归到同一会话。最多保留 8 个带别名目标，多个别名时用明确名称。 |
| Cortrix 知识库与模型 | 填写 MCP 地址和令牌，启用知识库，读取并勾选命名空间。可选填兼容 OpenAI 的基础地址或完整聊天地址、模型 ID 和密钥。保存后进入问答页。 | 用含已知答案的文档测试「有问必答」。仅保存知识库时可返回摘录，普通模型问答需配置模型。换库后复查答案来源。 |
| FPS-SCADA 监控 | 在前台填入 ESP32-C3 配套的 32 位十六进制 AES 密钥及 16 位十六进制 Nonce 前缀，保存后点开始扫描并允许蓝牙。 | 连续 3 个有效近距广播后显示 BMP280 温度和环境气压。默认进入 −70 dBm，低于 −76 dBm 退出。请现场标定。启动后跨页面前台扫描，普通模式切后台暂停，返回自动恢复，手动停止后不恢复。 |
| 双卡同步与快照（仅 586 研究版） | 开启本机同步，复制配对码，60 秒内在同一宿主的独立双卡联调顶部粘贴，点「启动自动同步」。 | 镜片场景可见时约每 2 秒读取一次。确认手机显示已同步，核对左右栏与采集时间。关闭服务作废配对。 |

### 眼镜语音和字幕

- 586 新增「Turbo IO → 眼镜交互」。可选普通提问、10 分钟后台明确口令、手机问答自动上镜。新开关默认关闭，详见[语音路由与真机验收](ASSISTANT.md)。
- 默认每次在 Turbo 菜单开启眼镜语音，离开前台关闭。586 选择后台选项后，后台限明确的「问模型」与查库口令，依赖系统继续投递且受保护数据可用。官方语音流程保留。手机端另支持文字和键盘听写。
- 点击「查询状态和历史」后，若出现失败提示，请记录按钮旁的失败阶段与错误码。手动查询最多读取最近 200 条历史，单次成功响应超过 1 MiB 时依次缩至 50、10、1 条。前台轮询沿用本会话成功读取的条数，手动查询会重新尝试 200 条。
- 只选择已有会话时，若状态与绑定吻合而历史列表格式异常或响应过大，仍显示运行状态，另行提示历史不可用。无法核验身份、没有权限或任务归属未确认时，不用会话级状态推断派发结果。
- 说「DSH，检查项目」会真实派发。多目标时说「继续办公室电脑，检查项目」。还可说「查询 DSH 状态」「结束 DSH 会话」「查知识库，项目排班」。指令前缀与任务之间留空格或逗号。结果见 Turbo IO 首页。结束本地跟踪不会终止远端任务。若提交结果未知，先在电脑核实，避免重复执行。
- 需要投屏时，点「读取官方字幕预览配置」，在两分钟内预览官方字幕并正常退出。回到 Turbo 菜单，确认镜片空闲后开启临时字幕。等同一会话回执再查看显示。FPS-Agent 卡片和完成摘要分别开关，问答页可手动投屏，语音查库在字幕开启时显示结果，SCADA 近距期间优先。
- 镜片没有退出、出现音频或与官方字幕冲突时，停止临时字幕并在眼镜上核实。仅在目视确认清空后按「确认镜片已清空且空闲」。停止后需重新开启临时字幕。会话最长 20 分钟，最多 2400 帧。停止显示不影响前台 FPS-Agent 查询或 SCADA 采集。未取得预览、回执和退出样本或运行时接口不匹配时，继续使用手机界面。

### 数据与回退

- 凭据存入本机解锁后可用的钥匙串。优先使用 HTTPS。模型 HTTP 地址会明文传输问题和密钥，MCP 非回环地址仅接受 HTTPS。启用模型生成时，检索到的证据会送到所配模型。
- 普通问答按模型工具调用查询知识库，同一实例最多保留 25 轮成功问答。保存配置会清空会话缓存。有问必答按检索 15 秒、生成 25 秒、总计 42 秒限制处理。模型不可用时优先显示摘录。部分命名空间失败会提示，检索异常时宿主接口保留原答。
- SCADA 按密钥和前缀分别保存防重放计数，清除配置仍保留历史。使用蓝牙回调时间计龄，10 秒没有近距新数据请求清屏，30 秒移除本地读数。清屏请求 8 秒未确认会显示未知，提交成功不能证明镜片已清空。

## 586 可选 FPS-SCADA 实时活动实验

只在 iOS 26 或更高版本且主应用包含独立 `com.duriea.CheaterIO.SCADAActivity` 扩展时开放。保持蓝牙开启、设备解锁，先在 FPS-SCADA 监控中启动扫描并确认近距有效，再手动开启 120 秒实时活动。普通扫描仍在退出前台时暂停。该开关不改变工作台、眼镜看板、字幕和本机同步服务的后台权限。

系统进入后台后分别统计通过认证的样本、达到近距条件的样本和近距最长静默。返回时重置近距判断，需重新收到 3 次连续达标广播。实时活动只显示最近有效样本的时间，不包含温压、密钥或会话内容。统计仅保存在内存，不会导出。系统挂起时清理动作可能延迟，受保护数据不可访问、蓝牙或活动中断、存储失败、手动停止及到期均结束试验。

完整试验须运行 120 秒且只进入一次后台，三段时长分别为 20、80、20 秒，允许各偏差 5 秒。须有切换前近距有效样本、后台近距有效样本及返回后重新通过近距判断的样本。静默以主线程收到有效近距样本计，最长样本年龄从前一有效样本的蓝牙回调时刻算到下一有效样本可用时，涵盖切换边界及处理延迟。两者均严格小于 10 秒才符合时效目标。该结论只覆盖本机采样。

以下命令在本目录执行，`$IPA` 为经项目校验的 586 原包，`$WORK` 为新建空目录的绝对路径。独立 ScanLab 的工程和源文件需一并保留。构建不注册开发标识，不操作设备。

```sh
set -eu
lab=../../firmware-research/cheater-586-bridge/live-activity
xcodebuild -quiet -project "$lab/ScanLab.xcodeproj" -target ScanWidget -configuration Release -sdk iphoneos \
  SYMROOT="${WORK:?}/widget" OBJROOT="$WORK/objects" PRODUCT_BUNDLE_IDENTIFIER=com.duriea.CheaterIO.SCADAActivity \
  MARKETING_VERSION=1.1.1 CURRENT_PROJECT_VERSION=586 CODE_SIGNING_ALLOWED=NO build
SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)" CHEATER_BUILD_SENSOR_ACTIVITY=1 CHEATER_BUILD_RADIO_CHECK=1 CHEATER_BUILD_R3_CHECK=1 bash build.sh
node package.mjs --sensor-activity "$WORK/widget/Release-iphoneos/ScanWidget.appex" \
  "${IPA:?}" build/TurboIOPrivateAddon.dylib "$WORK/CheaterIO-586-activity-unsigned.ipa"
```

重签前应核对扩展与主包的标识、版本、团队、设备与权限。先签内嵌扩展和框架，再签主程序。未提供 `--sensor-activity` 时打包不加入扩展。

## 本地构建

使用 macOS、含 iPhoneOS SDK 的 Xcode、Swift 6 工具链、Python 3 和 Node.js 22 或更新版本。在本目录执行以下命令。输入应匹配 [586 输入摘要](../../official-apps/ios/1.1.1/audit.json) 或 [523 输入摘要](../../official-apps/ios/1.0.30/audit.json)。输出路径和同名报告须未被占用。

```bash
export IPA="$HOME/Downloads/雷鸟 AI 眼镜_1.1.1.ipa"
python3 verify_input.py "$IPA"
swift test
bash build.sh
node package.mjs "$IPA" build/TurboIOPrivateAddon.dylib build/CheaterIO-1.1.1-586-unsigned.ipa
IOS586_TEST_IPA="$IPA" IOS130_TEST_ADDON="$PWD/build/TurboIOPrivateAddon.dylib" node --test package.test.mjs
```

设置 `IOS130_TEST_IPA` 可同时跑 523 全包回归。脚本在副本中新增插件并更新 Runner，读回核对所有成员的内容、权限和 CRC，输出同名 `.report.json`。构建依赖相邻的 [字幕协议](../ios107-edition/SubtitleHUDCore.m) 与 [Mach-O 打包工具](../ios107-edition/macho-embed.mjs)。纯业务库 `build/libTurboAssistant.dylib` 供源码接入，不要和集成插件同时加载。

**交付包需重新签名才能安装。** 586 输入保留旧签名数据，合并后原签名失效。签名需覆盖应用、插件和嵌套框架，并保持所选包的标识。原包与个人签名文件均不提交。

### 保留手机上的原应用

原厂输入仍须为 `com.rayneo.venus.pub`。原始身份和摘要只用于校验来源。下列命令保留旧的 `--research` 调用方式，输出标识与默认 586 一致。

```bash
node package.mjs --research "$IPA" build/TurboIOPrivateAddon.dylib build/CheaterIO-1.1.1-586-compat-unsigned.ipa
```

签名保持 `com.duriea.CheaterIO` 的大小写，使用已授权团队和包含目标设备的开发描述文件。旧研究标识不再通过 586 研究功能核验。与旧试装版并存时，两者拥有独立数据容器。保留旧版，在新版中重新核对登录、授权回跳、会话绑定和眼镜连接。

## 586 宿主只读接入

仅供能够提供已授权查询及对应响应的原生宿主使用。当前没有绑定到真实设备，插件未注册蓝牙监听，也不会主动发送查询。宿主需先确认已配对、当前连接、未在升级且允许本次检查。使用同一个 `TIOHost523` 实例，在主线程调用。

1. 正常读取设置时，将当前实际请求交给 `beginDashboardRead:connection:`，连接标识使用宿主为本轮连接分配的新 UUID。只识别版本 1、值 0、类型 18、模式 1 的 `dashboard_config` 查询。保留返回的临时令牌，不要记录原始帧。
2. 仅在同一连接和请求的授权回调中调用 `finishDashboardRead:connection:reply:`。类型 19、模式 2，序号与本次请求完全一致。一次令牌只处理一次，6 秒起失效。传输中断、撤销授权、开始升级或断连时，调用 `cancelDashboardRead:` 并丢弃令牌。应用离开前台或受保护数据不可用时也会清理。
3. `nil` 表示未开始或记录已失效。`invalid`、`timed-out`、`not-advertised`、`unsupported-version` 分别表示格式或事务不符、超时、此次响应未声明能力、版本不支持。`advertised` 仅给出清单行数和两张卡片的 `absent`、`unconfirmed` 或 `matched` 状态。禁止将其当作安装、覆盖、排序或推送授权。

只有符合参考封装的原始请求与响应才适用。宿主仍负责关联与认证。不要用日志摘要、预览编号、更新成功码或重建的模拟帧替代现场证据。不要发送含原始响应、设备标识、密钥、任务内容或地点的日志。

## 源码接入与实测边界

自行接入时，在前台持有 `Host523.connect()` 并将 `menuAction(from:)` 加入菜单。普通聊天调用 `chat(question:original:completion:)`，有问必答调用 `proactiveHint(_:completion:)`，轮次结束调用 `endChat()`、`endHints()`。字幕用 `bindCaptions` 返回的令牌解绑。收到空文本应请求退出。确认清屏后传回对应的 `pendingSensorClearID`。销毁时调用 `disconnect()`。

集成插件不替换官方问答和录音流程。586 的普通问句分流按文本特征判断，可能误判或出现双答。临时字幕在离开前台时关闭。后台执行时间和锁屏语音均无保证。

2026-12-13 在 Intel Mac 使用 CLT Swift 6.1.2 完成 macOS Swift Testing 和 iOS arm64 交叉构建。当时的环境没有完整 Xcode。外置 [SDK](https://github.com/xybp888/iOS-SDKs/tree/4a48e5409f8ea6ac422c44d91b86fa0f8ae010ff) 采用 18.5 头文件，`IOS_LINK_STUBS` 目录提供 17.5 的 CryptoKit、SwiftUI、UIKit 框架导入表和 [16.5 的 libswiftUIKit 导入表](https://github.com/theos/sdks/blob/master/iPhoneOS16.5.sdk/usr/lib/swift/libswiftUIKit.tbd)。插件只链接系统库。标准 Xcode 构建不需要设定这些覆盖项。

离线测试与验包无法证明实机行为。仍需在已签名的 iPhone 上核实启动、系统授权回跳、真实 FPS-Agent 派发及查询、真实 MCP 检索、现场 BLE 广播、语音回调、镜片显示和清屏。
