# 双SDK协同验收清单与收据模板

> task-20 产出。依据 `android-addon/docs/HOST_UPGRADE_MAINTENANCE.md` + `docs/park-migration/PARK_DUAL_SDK_PROPOSAL.md` §7.3。
> **纪律**：`exit 0` 仅表示静态基线匹配；构建准入看 `packagingAllowed`；收据 `installed/flashed/runtimeValidated` 默认 `false`；静态通过 ≠ 真机可运行。分项报告 **已验证 / 未验证 / 失败**。

## A. 逐项身份核对（每次验收必填）
| 项 | 值 | 来源/收据 |
| --- | --- | --- |
| 固件代号 | `public-ip-____` | OTA 卡片 / 归档 |
| Android 宿主版本 | RayNeo AI `_._._` (code `___`) | `registry.json` / audit-host |
| 宿主 APK SHA-256 | `____` | audit-host 报告 |
| 构建类型 | Dev(`npm run build`) / Release(`rapp build --mode release`) / android-addon GUARD 单包（NORMAL 已作废） | 构建收据 |
| RPK app.id / version | `com.cheaterio.park` / `_._._+_` | `manifest.json` |
| SDK 口径 | coreVersion / apiLevel / minRuntimeVersion | `sdk-release.json` 实物 |
| 签名证书指纹 | `____` | `Documents/AndroidSigning`（口令留本机） |
| 传输模式 | 1 官方HTTPS / 2 配对网关 / 3 同机融合 | 实测 |

## B. 模式 1 · 纯官方直连
- [ ] `networkHosts` 仅稳定公开 HTTPS；POST SSE 用 `https.request`/`http.stream` + `parseSseChunk`（`openSse` 仅 GET）
- [ ] `externalLinks` 回调（http/https/rayneo-rapp*，自动注入 state，只传一次性 code）
- [ ] `speechRecognition` 退后台即取消；云TTS沙箱 WAV 队列 `audioPlayback.playFile{conflict:queue}`，generation 打断
- 收据：____

## C. 模式 2 · PC/NAS 配对网关
- [ ] `scanner.scan` 扫码 → `webSocketTrust.authorize{url,certificateSha256}` → `connect`
- [ ] `auth.exchange` 一次性 pairToken；单帧 ≤128KiB；重连
- [ ] `dsh.dispatch`/`kb.query`/`llm.chat.stream`/`tts.synthesize` 端到端
- P1 真机收据待 task-10 记录。本机 TLS 及模拟业务仅证明服务端行为。

## D. 模式 3 · 同机融合
- [ ] Cheater-IO 1.1.0+ 融合宿主 `wss://127.0.0.1:<port>`
- [ ] Local WSS Bridge 接线；ProactiveHintAugmentor(biz13/Type5)/全局语音接管/VoiceSpeech本机TTS/SCADA/NotificationTap
- [ ] 核对桥实际返回的动态端口及叶证书。`127.0.0.1:18794` 属 GUARD OTA，单独核验。
- 收据：____（task-13 真机）

## E. android-addon 宿主交付（GUARD 单包核对；NORMAL 已作废）
- [ ] audit-host 静态基线匹配（`packagingAllowed`）
- [ ] `package-report-<version>.json`：输入/profile/adapter/工具版本/检查项/输出 SHA-256
- [ ] 覆盖安装前比对已装包或已验收包签名证书
- [ ] `installed/flashed/runtimeValidated` 如实记录（未做 = false）
- [ ] 反向断言：未知 SHA / draft / revoked / adapter 不匹配 → 拒绝（非零退出）

## F. 分项报告格式
### 已验证
- （步骤 + 收据路径 + 关键数值/哈希）
### 未验证
- （原因：缺设备 / 缺料 / 未授权）
### 失败
- （错误原文 + 退出码 + 隔离措施）

## G. 证据要求
- 同源 / 标识 / 大小 / 哈希；按版本归档；独立工具复核。
- 脚本须 `exit 0` 且确有输出才可引用；首跑崩溃先补跑，否则只引工具原始数值。
- 不把计划地址 / 未实测路径写成事实；远端未建写占位与本地凭据，事后回填。
- 同一宿主只核对 GUARD 单包（NORMAL 已作废）；交付写清本轮实际验证了哪一步（源码编译 / APK 验包 / 指定设备运行）。
