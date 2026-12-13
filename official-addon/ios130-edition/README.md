# iOS V2 工作台、知识库与 SCADA

主交付宿主为雷鸟 AI **1.1.1（586）**，最低 iOS 16。兼容 1.0.30（523），保留原包的 iOS 18 要求。两者使用同一套源码，沿用目录名和 `Host523` 接口。Android 参照提交为 `8dd237b`。本次只改手机端。

## 从哪里进入

签名安装并启动后，在雷鸟主界面右下方点 **Turbo → Turbo IO**。不需要先连接眼镜即可配置和使用手机端功能。若入口不出现，先核对签名后包标识仍为 `com.rayneo.venus.pub`，并确认版本和构建号精确匹配。

| 入口 | 首次使用 | 验收要点 |
| --- | --- | --- |
| AA 工作台 | 通过官方授权页登录，选择电脑、项目、运行时、会话、模型与权限，核验并保存绑定。 | 先发送一条只读任务，再查询状态与历史。检查续聊是否归到同一会话。最多保留 8 个带别名目标，多个别名时用明确名称。 |
| Cortrix 知识库与模型 | 填写 MCP 地址和令牌，启用知识库，读取并勾选命名空间。可选填兼容 OpenAI 的基础地址或完整聊天地址、模型 ID 和密钥。保存后进入问答页。 | 用含已知答案的文档测试「有问必答」。仅保存知识库时可返回摘录，普通模型问答需配置模型。换库后复查答案来源。 |
| SCADA 监控 | 在前台填入 ESP32-C3 配套的 32 位十六进制 AES 密钥及 16 位十六进制 Nonce 前缀，保存后点开始扫描并允许蓝牙。 | 连续 3 个有效近距广播后显示 BMP280 温度和环境气压。默认进入 −70 dBm，低于 −76 dBm 退出。请现场标定。离开页面或失去前台时停止扫描。 |

### 眼镜语音和字幕

- 手机端「问答与语音指令」支持输入或键盘听写，检查文本后再发送。眼镜指令另在 Turbo 菜单选择「开启本次眼镜语音指令」，默认关闭，应用失去前台后自动关闭。开启时，官方助手仍接收原语音事件。扩展只处理带会话标识的最终文本，不采集音频。
- 说「DSH，检查项目」会真实派发。多目标时说「继续办公室电脑，检查项目」。还可说「查询 DSH 状态」「结束 DSH 会话」「查知识库，项目排班」。指令前缀与任务之间留空格或逗号。结果见 Turbo IO 首页。结束本地跟踪不会终止远端任务。若提交结果未知，先在电脑核实，避免重复执行。
- 需要投屏时，点「读取官方字幕预览配置」，在两分钟内预览官方字幕并正常退出。回到 Turbo 菜单，确认镜片空闲后开启临时字幕。等同一会话回执再查看显示。AA 卡片和完成摘要分别开关，问答页可手动投屏，语音查库在字幕开启时显示结果，SCADA 近距期间优先。
- 镜片没有退出、出现音频或与官方字幕冲突时，停止临时字幕并在眼镜上核实。仅在目视确认清空后按「确认镜片已清空且空闲」。停止后需重新开启临时字幕。会话最长 20 分钟。未取得预览、回执和退出样本或运行时接口不匹配时，继续使用手机界面。

### 数据与回退

- 凭据存入本机解锁后可用的钥匙串。优先使用 HTTPS。模型 HTTP 地址会明文传输问题和密钥，MCP 非回环地址仅接受 HTTPS。启用模型生成时，检索到的证据会送到所配模型。
- 普通问答按模型工具调用查询知识库，同一实例最多保留 25 轮成功问答。保存配置会清空会话缓存。有问必答按检索 15 秒、生成 25 秒、总计 42 秒限制处理。模型不可用时优先显示摘录。部分命名空间失败会提示，检索异常时宿主接口保留原答。
- SCADA 按密钥和前缀分别保存防重放计数，清除配置仍保留历史。使用蓝牙回调时间计龄，10 秒没有近距新数据请求清屏，30 秒移除本地读数。清屏请求 8 秒未确认会显示未知，提交成功不能证明镜片已清空。

## 本地构建

使用 macOS、含 iPhoneOS SDK 的 Xcode、Swift 6 工具链、Python 3 和 Node.js 22 或更新版本。在本目录执行以下命令。输入应匹配 [586 输入摘要](../../official-apps/ios/1.1.1/audit.json) 或 [523 输入摘要](../../official-apps/ios/1.0.30/audit.json)。输出路径和同名报告须未被占用。

```bash
export IPA="$HOME/Downloads/雷鸟 AI 眼镜_1.1.1.ipa"
python3 verify_input.py "$IPA"
swift test
bash build.sh
node package.mjs "$IPA" build/TurboIOPrivateAddon.dylib build/TurboIO-iOS-V2-1.1.1-586.ipa
IOS586_TEST_IPA="$IPA" IOS130_TEST_ADDON="$PWD/build/TurboIOPrivateAddon.dylib" node --test package.test.mjs
```

设置 `IOS130_TEST_IPA` 可同时跑 523 全包回归。脚本在副本中新增插件并更新 Runner，读回核对所有成员的内容、权限和 CRC，输出同名 `.report.json`。构建依赖相邻的 [字幕协议](../ios107-edition/SubtitleHUDCore.m) 与 [Mach-O 打包工具](../ios107-edition/macho-embed.mjs)。纯业务库 `build/libTurboAssistant.dylib` 供源码接入，不要和集成插件同时加载。

**交付包需重新签名才能安装。** 586 输入保留旧签名数据，合并后原签名失效。签名需覆盖应用、插件和嵌套框架，并保持宿主身份。原包与个人签名文件均不提交。

## 源码接入与实测边界

自行接入时，在前台持有 `Host523.connect()` 并将 `menuAction(from:)` 加入菜单。普通聊天调用 `chat(question:original:completion:)`，有问必答调用 `proactiveHint(_:completion:)`，轮次结束调用 `endChat()`、`endHints()`。字幕用 `bindCaptions` 返回的令牌解绑。收到空文本应请求退出。确认清屏后传回对应的 `pendingSensorClearID`。销毁时调用 `disconnect()`。

集成插件实现前台菜单、用户主动开启的最终语音指令及临时字幕。普通官方问答和全天录音事件保持原样。有问必答通过问答页、明确的查库口令或宿主 API 使用。镜片采用临时文字，未迁移 Android 专属常驻卡片。

2026-12-13 在 Intel Mac 使用 CLT Swift 6.1.2 完成 macOS Swift Testing 和 iOS arm64 交叉构建。本机没有完整 Xcode。外置 [SDK](https://github.com/xybp888/iOS-SDKs/tree/4a48e5409f8ea6ac422c44d91b86fa0f8ae010ff) 采用 18.5 头文件，`IOS_LINK_STUBS` 目录提供 17.5 的 CryptoKit、SwiftUI、UIKit 框架导入表和 [16.5 的 libswiftUIKit 导入表](https://github.com/theos/sdks/blob/master/iPhoneOS16.5.sdk/usr/lib/swift/libswiftUIKit.tbd)。插件只链接系统库。标准 Xcode 构建不需要设定这些覆盖项。

离线测试与验包无法证明实机行为。仍需在已签名的 iPhone 上核实启动、系统授权回跳、真实 AA 派发及查询、真实 MCP 检索、现场 BLE 广播、语音回调、镜片显示和清屏。
