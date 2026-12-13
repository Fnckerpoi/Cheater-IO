# Cheater-IO 核心双模块 RayNeo Park 迁移与「Cheater-IO + 官方双 SDK」协同开发企划方案

> **文档状态**：企划稿 v1.1（仓库落盘版，2026-12-13）。Phase 0 探针 P1–P5 待真机/模拟器实测；本文件尚未提交 git。
> **落盘说明**：本企划此前仅存在于会话答复与受管文档库，未写入仓库目录（故此前在仓库中找不到）。本版正式落盘至 `docs/park-migration/PARK_DUAL_SDK_PROPOSAL.md`。
> **关联受管文档**：`12c58744-5a56-42f9-bf7c-b1befb749147`（本企划受管版）、`8f4bc041-8d4d-48c9-a504-4da40045ebd3`（全量评估与 WSS 网关架构）、`2b9473c8-4990-47df-887a-e166612fbae4`（Cheater-Park 起步工程落地记录与 SDK 口径校正）。
> **SDK 口径校正（v1.1）**：原稿基线 `coreVersion 17.0.3 / apiLevel 29 / minRuntimeVersion 0.29.1` 有误。按 `Cheater-Park/node_modules/@rayneo/rapp-pack/sdk-release.json` 实物（2026-12-13 复核）校正为 **`coreVersion 1.0.0 / apiLevel 1 / minApiLevel 1 / minRuntimeVersion 1.0.0`**。本文 API 细节取自官方公开文档，实施前须按 API Level 1 复核宿主兼容与能力清单。
> **对齐基线**：雷鸟官方 RayNeo Park SDK `@rayneo/rapp-pack@1.0.0`（CLI `rapp`，全局安装 `@rayneo/rapp-pack`；真机固件要求 `≥ 1.0.7.11`，需新版官方 RayNeo AI `1.1.0(579)+`）× Cheater-IO `android` 分支现状（`registry.json` 稳定服务线 `rayneo-1.0.36-554`/`exyptigy`；工作树已由并行 host 会话新增 `rayneo-1.1.0-579` 静态批准基线，真机重打包待 task-13）。

---

## 一、企划总览与产品形态决策

### 1.1 战略目标
把 Cheater-IO 最具价值的两大业务域——**① Agents-Anywhere（AA 工作台 / DSH / 首页看板）**与**② 自有大模型 + Cortrix MCP 知识库 + 语音播报**——平滑升级为 **“官方 PARK 应用（`.rpk`）为主战场 + Cheater-IO 宿主扩展（`android-addon`）与自托管网关为增强底座”** 的**双 SDK 协同架构**：
- **向上吃满官方红利**：一套 TypeScript 代码同时覆盖 Android & iOS、**零定制固件**、原生大屏 UI、官方首页小部件（`UIWidget`）、官方 Agent 工具注册（`provideAppFunction`）、可独立签名上架 Park 商店；
- **向下保住 Cheater-IO 护城河**：不放弃官方 SDK 无法提供的系统级能力（原厂 AI 助手「有问必答」透明回注、全局语音接管、本机零延迟免费 Android TTS、局域网/明文 HTTP 穿透、全天智记/通知/BLE SCADA 等），并通过统一协议实现**同机协同与优雅降级**。

### 1.2 应用拆分决策：Monorepo「1 个核心层 + 2 个独立 `.rpk` + 1 个可选融合 Dev 壳」

| 方案维度 | **RPK-1：`Agents-Anywhere Park`** | **RPK-2：`Cheater AI & KB`** | **可选 Dev 融合壳：`Cheater Studio`** |
|---|---|---|---|
| **定位** | 跨设备 Agent 任务指挥台 & 眼镜首页看板 | 自有大模型 + Cortrix MCP 知识库 + 语音播报助手 | 个人极客自用（DevTool 导入），同屏双区复合视图 |
| **所需权限** | `microphone`（语音指令）、`camera`（网关扫码配对） | `microphone`（语音提问）、`camera`（可选扫码） | 并集权限 |
| **上架适配度** | 极高：单一心智，满足官方 7 维质量分级（抬头 2 秒可懂、低交互成本） | 极高：单一心智，问答闭环清晰，可独立维护隐私政策与签名公钥 | 仅限 Dev 自用（权限广、单 `webSocketTrust` 槽复用度高） |
| **代码复用** | 两者共享 `@cheater-io/park-core`（WSS 配对、传输抽象、状态机、音频队列）和同一个 **Cheater-IO Pairing Gateway** | 同左 | 仅做场景壳层拼装，几乎零重复业务代码 |

---

## 二、「Cheater-IO + 官方 Park」双 SDK 协同架构（核心设计）

### 2.1 双 SDK 职责切分矩阵

| 能力域 | 官方 Park SDK（`@rayneo/rapp-pack@1.0.0`）负责 | Cheater-IO SDK（`android-addon` + 自托管网关）负责 |
|---|---|---|
| **眼镜/手机 UI 渲染** | `appContext.runScene`（`GlassesScene`/`PhoneScene`）、`onInputEvent`、`phoneShell` | 退役旧业务页面；仅留精简设置/诊断入口与特权配置 |
| **首页常驻看板** | **官方 `UIWidget` + `widgets.install({ schedule })` + `widgets.refresh()`** | 仅对老版本 `1.0.36` / TCE1 固件兜底保留 `AaCardController.java` |
| **AI 入口与工具化** | 应用内 `speechRecognition` + `provideAppFunction` 注册标准工具 | **系统级透明拦截**：`ProactiveHintAugmentor.java`（biz 13 / AssistantType 5 有问必答回注）与原厂语音接管 |
| **语音播报（TTS）** | 云端分句 TTS → 沙箱 WAV → `audioPlayback.playFile({ conflict: 'queue' })` | `VoiceSpeech.java` 本机免费 Android TTS + 蓝牙媒体路由 |
| **自托管与私网访问** | 固定公网 HTTPS（`networkHosts`）+ **动态 `webSocketTrust` WSS 配对** | 统一 **Cheater-IO WSS Pairing Gateway**（PC/NAS）+ 手机端 **Local Loopback WSS Bridge** |
| **跨 SDK 状态同步** | 持久化配置存 `storage`（≤256 键 / ≤128 KiB） | 通过 Local Bridge 共享 `AaHostBridge` 账号/别名/锚点状态与“有问必答”完整检索原文 |

### 2.2 三模式自适应传输层（`CheaterTransport`）

为解决官方 SDK **普通请求强制锁定 `manifest.json` `networkHosts` 且仅限 HTTPS**、但 Cheater-IO 用户普遍使用**自托管内网 DSH / 私有 Cortrix / 本机 `knowledge-bridge` / 私有模型中转**的根本矛盾，在 `@cheater-io/park-core` 中抽象统一传输层，支持 3 种模式自动协商与降级：

```text
                    ┌──────────────────────────────────────────┐
                    │   RayNeo Park App (.rpk / TypeScript)    │
                    │  [Agents-Anywhere]    [Cheater AI & KB]  │
                    └────────────────────┬─────────────────────┘
                                         │ @cheater-io/park-core (CheaterTransport)
           ┌─────────────────────────────┼─────────────────────────────┐
           ▼                             ▼                             ▼
  [模式 1: 纯官方直连]         [模式 2: PC/NAS 配对网关]       [模式 3: 双 SDK 同机融合]
  manifest networkHosts       scanner.scan() 扫码配对        Cheater-IO 1.1.0+ 融合宿主
  HTTPS / POST SSE / WSS      webSocketTrust.authorize()     内置 Local WSS Bridge
           │                  (url + 64位 certificateSha256) (wss://127.0.0.1:<port>)
           ▼                             │                             │
  公网 DSH / 公网 LLM /                  ▼                             ▼
  公网 Cortrix MCP /          Cheater-IO Pairing Gateway     • 复用 AaHostBridge 账号/别名
  DashScope CloudTts          (整合 dashboard-service +      • 调用本机 Android TTS 零费播报
  (Android & iOS 原厂可用)     knowledge-bridge + DSH代理)   • 穿透明文/局域网 Cortrix & LLM
                              (Android & iOS 原厂可用)       • 承接「有问必答」长答案与出处
```

- **优雅降级契约**：同一份 `.rpk` 在 **Cheater-IO 融合宿主**上自动识别并启用模式 3（解锁免费本机 TTS、共享登录态、有问必答历史联动）；装在 **iOS 或未改版官方 Android App** 上时自动回落至模式 1 或模式 2，核心功能 100% 可用（**设计目标/降级契约，非已验收事实**）。

### 2.3 宿主与固件版本合流路线（解决当前版本代差）
- **当前代差事实**：稳定服务线为 **`RayNeo AI 1.0.36(554)`**（定制固件 `exyptigy`）；工作树已含并行 host 会话新增的 **`1.1.0(579)` 静态批准基线**（真机重打包/签名/安装待 task-13）。官方 PARK `.rpk` 真机运行需要 **新版官方 RayNeo AI `1.1.0(579)+` + 原厂固件 `≥ 1.0.7.11`（最新 `1.0.8.13`）**。
- **双轨过渡 → 合流终态**：
  1. **近期（并行不阻塞）**：在官方 `1.1.0(579)+` + 原厂 `gqeiolgn`（及 PC 模拟器）上全速开发 PARK `.rpk`（模式 1 & 2，承载于独立仓库 Cheater-Park，见 §7.1）；现有 `1.0.36(554)` 保持稳定服务老环境。
  2. **中期（宿主合流）**：用 `android-addon/audit-host.mjs` 审计并适配 **`RayNeo AI 1.1.0(579)+`** 的**精简版 `android-addon`**（彻底剔除已迁至 PARK 的旧业务 UI 与全部定制固件依赖，仅保留 `ProactiveHintAugmentor`、全局语音拦截、`VoiceSpeech`、`Local WSS Bridge`、BLE SCADA、NotificationTap），最终形成 **“1 个 1.1.0+ 精简融合宿主 + 原厂固件 + N 个 PARK `.rpk`”** 的低维护终态。

---

## 三、模块 1 企划详案：Agents-Anywhere（AA 工作台 / DSH / 首页看板）

完整继承 `android-addon/src/com/turboio/addon/dsh/DshClient.java`、`DshAuth.java`、`embedded/AaHostBridge.java` 与 `docs/agents-anywhere/AA_VOICE_RUNTIME_ALIAS_ROUTING.md` 中已验证的安全不变量与路由决策，映射至官方 PARK SDK：

### 3.1 账号认证与连接改造（突破 Scheme 与 `networkHosts` 约束）

| 场景 | 现有 Cheater-IO 实现 | PARK 应用实现方案 | 必须适配的改动 |
|---|---|---|---|
| **公网 DSH OAuth2 登录** | `DshAuth.java` 使用 PKCE S256 + 自定义 Scheme 回调（现行 `DshAuth.REDIRECT` 常量，TTL 5 分钟） | 调用 `externalLinks.begin({ launchUrl, provider: 'agents-anywhere', purpose: 'dsh.oauth', generationPolicy: 'startIfInstalled', expiresInMs: 600000 })` → `await request.result` → `externalLinks.acknowledge(eventId)` | ① `externalLinks` 仅支持 `http`/`https`/`rayneo-rapp*` 回调且自动注入/替换 `state`，需在 AA Server 注册 `rayneo-rapp://` 回调白名单（或增加轻量 HTTPS 跳转页）；② 按官方安全契约，Deep Link 仅传一次性 `code`，不得含 Token；由 rApp 用 PKCE `code_verifier`（`crypto` SHA-256）或网关完成换 Token |
| **自托管 / 内网 DSH** | 手机自由输入任意 URL，配合明文 HTTP 放行 | `scanner.scan()` 扫 **Pairing Gateway** 二维码 → `webSocketTrust.authorize({ url, certificateSha256 })` → `WebSocketClient.connect()` | 网关复用单条 WSS 代理 `/api/v2/*`，无需修改 `manifest.json` `networkHosts` |
| **融合宿主免登录** | 读 `turboio_settings` `dsh_*` | 连入 `Local WSS Bridge` 校验 `revision` SHA-256 同步绑定快照 | 零重复登录，手机端改动自动推送刷新 |

### 3.2 核心状态机与跨设备别名路由（全面落地 D1–D5 决策）
1. **稳定路由身份（D1）**：本地 `storage` 维护 `alias -> { baseUrl, connectorId, projectId, runtimeId, model, permission, targetFingerprint }`，`displayName` 仅用于显示。
2. **Per-Target 多设备会话锚点（补齐原计划阶段二 D5）**：按 `targetFingerprint` 隔离存储 `{ sessionId, clientMessageId, unknownDelivery, updatedAt }`，在「办公室电脑」与「家用 Mac」间语音切换时自动续接各自会话，不再互相覆盖。
3. **确定性路由守卫（D3）与投递安全锁**：
   - 当账号配置别名 `≥ 2` 时，派发必须命中明确 `target`（精确匹配规范化别名），缺省直接本地返回 `TARGET_REQUIRED`，未命中返回 `ALIAS_NOT_FOUND`；
   - 严格沿用既有红线：`MAX_TASK_LENGTH = 500`、`MAX_ANSWER_LENGTH = 2000`、`unknown_delivery` 锁定期间禁止自动重发、切换账号/Origin 时原子清空所有锚点与待决状态。

### 3.3 双端页面、官方首页看板与宿主工具注册

| 载体 | 官方 SDK API | 核心交互与合规设计 |
|---|---|---|
| **手机工作台 (`PhoneScene`)** | `appContext.runScene(AaPhoneScene, { on: 'phone' })` + `phoneShell.setPage('Agents-Anywhere', true)` | ① 连接模式切换（公网 OAuth / 网关扫码 / Local Bridge）；② 级联选择器（`Connector → Project → Runtime → Model → Permission`）与中文别名管理；③ 会话历史、任务重试/解锁 `unknown_delivery`；④ 眼镜首页 `UIWidget` 预览、安装/卸载、刷新周期设置、摘要脱敏开关 |
| **眼镜工作台 (`GlassesScene`)** | `appContext.runScene(AaGlassesScene, { on: 'glasses' })` + `onInputEvent` + `speechRecognition` | ① **2 秒一眼可懂布局**：顶栏（别名 + 状态灯 `待命/执行中/已完成/未知`）+ 主区（当前任务摘要，镜腿滑动翻页）+ 底栏操作提示；② **语音派发闭环**：短按启动 `speechRecognition.start({ source: 'glasses', language: 'zh-CN' })` 实时上屏 → `finish()` 取终稿 → **展示 2 秒可取消确认条（合规强制：发送类操作前须确认并可取消）** → 派发并轮询/WSS 推送回显；③ 双击刷新、下滑切别名电脑、长按明确退出（防无法退出驳回） |
| **眼镜首页常驻看板 (`AaStatusWidget`)** | `class AaStatusWidget extends UIWidget<AaWidgetModel>` + `widgets.preview(...).withUpdater({ source, initialModel }).install({ schedule: { intervalMs } })` + `widgets.refresh(instanceId)` | 替代 `AaCardController.java` 的 TCE1 256×194 手绘卡片，自适应官方 `small` / `standard` 尺寸（`widgets.describe(deviceRef)` 动态获取宽高）；`update(oldModel, { reason, signal, now })` 响应 `initial`/`interval`/`manual`/`reconnect` 刷新状态，支持 `AbortSignal` 超时取消；派发/收到终态时主动调 `widgets.refresh(instanceId)` 即时更新；严格脱敏：绝不在主页卡片展示 Token、完整路径或敏感原文 |
| **宿主 AI 工具 (`AppFunction`)** | `appContext.provideAppFunction(AaAgentTools)` + `@AppFunction` / `@AppToolDesc` / `@paramDesc` | 沿用决策 D2（**单一工具 + 可选 `target`**，避免每台电脑注册一个工具污染工具面）：`dsh_dispatch(task: string, target?: string, new_session?: boolean)`、`dsh_status(target?: string)`、`dsh_list_targets()` |

> **关于「首页字幕 + AA 复合卡」的形态取舍**：原方案 `docs/agents-anywhere/AA_CAPTION_COMPOSITE_DASHBOARD_PLAN.md` 的半屏字幕依赖后台常驻录音，而官方 `speechRecognition` 退后台即取消。因此在 PARK 版中合理拆分为：**主页 `UIWidget` 常驻专注 AA 任务状态与结论摘要**；**进入 `GlassesScene` 前台后同屏呈现“实时语音转写/字幕 + AA 任务动态”**。

---

## 四、模块 2 企划详案：自有大模型、Cortrix MCP 知识库与语音播报

对齐 `assistant/CortrixClient.java`、`assistant/ProactiveHintAugmentor.java`、`docs/superpowers/plans/2026-11-21-proactive-hint-answer-reliability.md`、`captions/CloudTts.java` 与 `voice/VoiceSpeech.java`：

### 4.1 Cortrix MCP 知识库 + `knowledge-bridge` 统一检索层（TS 移植）
在 `@cheater-io/park-core` 中完整复刻已验证稳定的 Streamable HTTP MCP 协议栈：
1. **握手与会话复用**：`POST` 发送 `initialize`（`protocolVersion: "2025-03-26"`, `clientInfo: { name: "cheater-io-park", version: "1.0.0" }`），按 `endpoint + credential` 缓存 `Mcp-Session-Id`；遇会话过期自动单次重建。
2. **检索参数沿用实测稳定基线**：调用 `tools/call` → `cortrix_query({ query, top_k, compact: true, rerank: false, namespaces })`，保持总证据上限 `20,000` 字符、单响应 `≤ 1 MiB`；同时支持 `application/json` 与 `text/event-stream` 回包（复用官方 **`http.parseSseChunk`**）。
3. **超时与取消预算**：继承已验证预算（检索 ≤ `15s`、模型生成 ≤ `25s`、整轮总看门狗 ≤ `42s`），并在眼镜端提供“跳过检索直接回答 / 中止本轮”快捷交互。
4. **双知识源统一**：公网 HTTPS Cortrix MCP → 模式 1 直连；私有内网 Cortrix MCP & 本机 Codex 知识库（`knowledge-bridge/README.md`）→ 模式 2（Pairing Gateway）或模式 3（Local Bridge）透传，统一输出标准 `Evidence[]`（`namespace`, `docId`, `sourcePath`, `text`）。

### 4.2 自有大模型流式对话与眼镜端富阅读体验
- **流式协议关键细节**：官方 `http.openSse` 仅支持 GET；OpenAI 兼容的 `POST /v1/chat/completions`（`stream: true`）须采用 **`https.request()` / `http.stream()` + `http.parseSseChunk(buffer, chunk)`** 逐块解析 delta，实现首字毫秒级流式上镜。
- **Tool Loop 预算护栏**：沿用 `app/TurboAddon.java` 约束（每轮 ≤ 4 次模型往返、每轮并发工具 ≤ 2、总工具调用 ≤ 3），可挂载 `cortrix_query`、可选公网搜索，以及统一网关下的 DSH 能力。
- **突破 120 字回注局限的眼镜 UI**：`GlassesScene` 采用**两段式呈现**——首屏固定展示「2 秒速览核心结论 + 引用来源数（如 `依据：3 篇文档`）」，镜腿滑动展开完整分点正文与精确来源文件名（`Evidence.sourcePath`），彻底解决官方 `voiceAssistant` 120 字截断痛点。
- **注册官方工具**：通过 `appContext.provideAppFunction` 暴露 `knowledge_query(query: string, namespaces?: string[])` 供宿主 AI 调用。

### 4.3 语音播报管线：攻克 SDK「无原生 TTS & 仅播文件」硬边界

由于官方 Park SDK **没有原生 TTS API**，且 `audioPlayback.playFile` **只接受沙箱音频文件不接裸 PCM 流**，设计**三级自适应播报引擎**：

```text
LLM 流式文本增量 ──► 智能分句器（首句 12~20 字极速切分，后续按 。！？；\n 切 30~60 字，上限 1800 字 / 18 段）
                            │
        ┌───────────────────┴───────────────────┐
        ▼ [模式 3: 融合宿主在线]                ▼ [模式 1/2: 纯官方 PARK 通用]
  Local WSS Bridge                      云端 TTS（DashScope qwen-audio-3.1-tts-flash 双向 WS
  → 调用 android-addon VoiceSpeech       或 OpenAI / 自托管 TTS 网关，输出 PCM16 LE mono 24kHz）
  → 本机 Android TTS 零费用蓝牙直播             │
    （延迟最低，无需写临时文件）                ▼
                                        纯 TS 拼 44 字节 RIFF/WAV 头（或网关转码 MP3）
                                        → files.writeFile('/tmp/tts_<gen>_<idx>.wav', bytes)
                                        → audioPlayback.playFile({
                                            path, targets: ['glasses'],
                                            conflict: 'queue', onTargetLoss: 'stopAll'
                                          })
                                        → 播放完成后删临时文件；新提问/打断时递增 generation + interrupt
```

- **代次隔离（`generation`）与打断机制**：完整复刻 `CloudTts.java` 的 `generation` 校验，用户重新提问或按镜腿停止时，立即递增 `generation`、向 `audioPlayback` 发 `stop`/`interrupt`、关闭进行中的 TTS WebSocket，并异步清理 `/tmp/tts_*.wav`，避免旧语音串台或打满沙箱配额。
- **音频路由与合规**：首次启动调用 `audioPlayback.capabilities()` 动态确认 `glasses` 目标及支持的 `formats`（验证 `wav`/`mp3`）；API Key 由用户手机端自行录入存 `storage`（支持一键清空），绝不硬编码入 `.rpk` 代码。

### 4.4 「有问必答」在双 SDK 中的互补定位
- **明确边界**：官方 SDK 不开放宿主系统语音通道拦截，因此**“对着官方小雷语音直接透明增强知识库（biz 13 / AssistantType 5）”不可迁入纯 PARK**，将继续由 **Cheater-IO `android-addon`（`ProactiveHintAugmentor.java`）** 独家承担。
- **双 SDK 联动增值**：在模式 3（1.1.0+ 融合宿主）下，`ProactiveHintAugmentor` 每次回注完 120 字短答后，可将**完整答案 + 全部 `Evidence` 出处**写入 Local Bridge 缓存；用户随时打开 `Cheater AI & KB` PARK 应用即可查看长文、核对出处并继续多轮追问。

---

## 五、Cheater-IO WSS Pairing Gateway 协议草案（双 SDK 共享控制面）

整合现有 `dashboard-service/README.md` 与 `knowledge-bridge/README.md`，在用户 PC / NAS（及模式 3 的手机本地 `127.0.0.1`）提供统一轻量 WSS 网关：

1. **配对载荷（二维码 JSON）**：
   ```json
   {
     "v": 1,
     "url": "wss://192.168.1.20:7443/cheater-gw",
     "certificateSha256": "<64-char-lowercase-hex>",
     "pairToken": "<one-time-short-lived-token>",
     "scope": "lan"
   }
   ```
   扫码后 PARK 端校验格式 → 调用 `webSocketTrust.authorize({ url, certificateSha256 })` → `WebSocketClient.connect({ url, certificateSha256 })` → 首帧完成 `auth.exchange` 换取设备绑定会话令牌（原一次性 `pairToken` 立即作废）。
2. **多路复用 JSON-RPC 2.0 命名空间**（单帧严控 `≤ 128 KiB`，远低于标准 WS 1 MiB 上限，兼顾配对端点更小帧限额）：
   - `sys.capabilities`：回报本网关支持的能力集（`dsh`, `llm`, `cortrix`, `codex_kb`, `local_tts`, `proactive_history`）；
   - `dsh.*`：`list_targets` / `dispatch` / `status` / `aliases.sync`；
   - `kb.*`：`namespaces` / `query`（兼容 Cortrix MCP 与本机 Codex `knowledge-bridge`）；
   - `llm.chat.stream`：服务端推送 `llm.delta` / `llm.tool_call` / `llm.done` 事件；
   - `tts.speak` / `tts.synthesize`：模式 3 直接触发本机 Android TTS 播报；模式 2 可返回分段 WAV/MP3 二进制帧（`Uint8Array`）。

---

## 六、合规、安全与双轨交付规范（自用 Dev vs 商店 Release）

严格对照官方指南的权限/数据/隐私、图标规范与驳回判定：

| 检查项 | 商店公开 Release 版（`rapp build --mode release`） | 个人/极客自用 Dev 版（`npm run build`） |
|---|---|---|
| **`manifest.json` `networkHosts`** | 仅声明稳定公开 HTTPS 域名（如官方模型端点、自建公网 AA 入口）；自托管全部走 `webSocketTrust` 扫码配对 | 允许本地构建时注入私有域名 / 局域网 IPv4（如 `127.0.0.1`） |
| **密钥与凭据安全** | 零硬编码 Key；用户自行配置或网关托管；眼镜端永不完整展示 Token/Key/敏感原文 | 同左（沿用 Cheater-IO 无硬编码凭据原则） |
| **交互与隐私红线** | 录音/采集显性提示；派发任务前可取消确认；拒权可降级退出；附大陆/海外双语隐私政策 | 保留同样安全护栏，确保未来可一键切 Release |
| **视觉与图标规范** | 商店货架图 `256×256` 满出血 squircle（`214×214` 安全区，面性符号）+ 镜上/手机通用线性入口图 `60×60`（`#FFFFFF` 透明底，主描边 `5px` / 辅 `3.5px`） | 同步复用同一套正式视觉规范 |
| **签名与密钥管理** | 每个 `.rpk` 独立执行 `rapp signing init --type app-release`（≥12 位口令），**公钥 `developer-public.spki.der` 一旦绑定开放平台不可随意更换**；私钥存放至本机 `Documents\AndroidSigning` 体系外置管理，严禁入库 | 无强制签名，DevTool 直接导入体验 |

---

## 七、工程结构、Phase 0 五大探针与实施排期

### 7.1 仓库目录规划（已按 2026-12-13 实际建仓调整）

> 原企划拟在 Cheater-IO 内新增 `park-apps/`；2026-12-13 实际已按 CheaterIO 系列拆出**独立仓库 Cheater-Park** 承载官方路线（`com.cheaterio.park`，公开仓库 `Fnckerpoi/Cheater-Park`，当前仅官方模板 + 中文说明，尚无自研业务代码），并已在 `Model-Cheater` 项目清单登记。本企划据此调整为「双仓并行」：

```text
Cheater-IO/                  # 本仓库（android 分支）：非官方/定制固件路线 + 共享网关 + 企划文档
├── android-addon/           # [既有] 维护 1.0.36 稳定线；Phase 4 新增 1.1.0+ 精简融合宿主 + Local WSS Bridge
├── gateway/                 # [规划新增] Cheater-IO WSS Pairing Gateway（整合 dashboard-service + knowledge-bridge 代理能力）
└── docs/park-migration/     # 本企划、WSS 网关协议规范、Phase 0 真机实测收据

Cheater-Park/                # 同级独立仓库（已建，main）：官方 Park SDK 路线（.rpk）
├── (当前：官方模板 + 中文说明，com.cheaterio.park，version 0.1.0+1)
└── [规划] packages/park-core、packages/ui-kit、apps/agents-anywhere(RPK-1)、apps/ai-knowledge(RPK-2)、spike-poc

Model-Cheater/               # 系列项目清单索引（已登记 Cheater-Park 行）
```

### 7.2 Phase 0：必须先行验证的 5 个真机/模拟器探针

> **就绪状态（2026-12-13）**：官方工具链已安装（`npm install -g @rayneo/rapp-pack`），Cheater-Park 起步工程 `npm run check` 通过、`npm run build` 产出 dev 包（6510 字节，dev 签名有效）。**P1–P5 尚未实测**（未连任何调试设备）。Windows 注意：本机执行策略等效 Restricted，须用 `npm.cmd`/`rapp.cmd`；`rapp build` 签名 ACL 步骤被策略挡时，用进程级 `$env:PSExecutionPolicyPreference='Bypass'` 绕行（不改系统设置）。

在投入业务开发前，用 `spike-poc` 在 **模拟器 + 真机（RayNeo AI `1.1.0(579)+` + 固件 `≥ 1.0.7.11`）** 逐项验证 5 个决定架构走向的灰色边界：

| 探针编号 | 验证问题 | 实测方法与判据（Pass / Fail 影响） |
|---|---|---|
| **P1：`webSocketTrust` 局域网与 `127.0.0.1`** | `webSocketTrust.authorize({ url, certificateSha256 })` 是否同时放行 `wss://<lan-ip>:<port>` 与 `wss://127.0.0.1:<port>`？单帧真实上限与重连弹窗频率？ | 若 `127.0.0.1` 放行，模式 3（双 SDK 同机 Local Bridge）直接成立；若仅放行局域网 IP，模式 3 改用本机局域网接口或由宿主桥接 |
| **P2：`UIWidget` 后台刷新与网络权限** | `widgets.describe(deviceRef)` 真实像素宽高是多少？`schedule.intervalMs` 最小有效周期？App 退出后 `update()` 能否后台触发？**关键：`update()` 内能否使用 `webSocketTrust` 还是仅限 `networkHosts` HTTPS？** | 若 `update()` 仅允许 `networkHosts` HTTPS，则自托管用户的主页看板需提供轻量公网状态中继或依赖前台 `widgets.refresh()` |
| **P3：`provideAppFunction` 跨场景唤醒边界** | 未主动打开 `.rpk` 时，呼唤官方语音助手能否发现并调用 `dsh_dispatch` / `knowledge_query`？工具执行 15–40 秒是否超时？ | 决定 AA/知识库能否借官方语音做“免开 App 一句话直达”，还是以应用内入口为主、宿主 `android-addon` 兜底全局唤醒 |
| **P4：沙箱 WAV 队列播报体验** | `audioPlayback.capabilities().formats` 真实支持哪些格式（WAV/MP3/Opus）？连续 5 句 24kHz WAV 用 `conflict: 'queue'` 在眼镜播报的句间停顿与 `interrupt` 打断耗时？ | 决定分句播报直接客户端拼 44B WAV 头即可，还是需要在网关侧转 MP3 降体积 |
| **P5：`externalLinks` OAuth2 真实回调格式** | `externalLinks.begin` 自动补充 `state` 的参数形态，以及系统浏览器回跳 `rayneo-rapp://` 时 `ExternalLinkEvent.path/query` 的精确结构 | 锁定 AA Server 侧最小回调适配方案 |

### 7.3 分阶段实施排期（建议 5–6 周节奏）

| 阶段 | 周期 | 核心交付物 | 验收标准 |
|---|---|---|---|
| **Phase 0：基座探针** | 第 1 周前半（2–3 天） | 工具链已就绪；`spike-poc` + 5 项真机/模拟器实测收据 | P1–P5 全部给出实测结论并锁定技术路线（无猜测假设） |
| **Phase 1：底座与网关** | 第 1 周后半 – 第 2 周 | Cheater-Park Monorepo 骨架 + `@cheater-io/park-core` + Cheater-IO `gateway/`（WSS Pairing Gateway v1） | 扫码配对成功建立 WSS 复用隧道，单测覆盖 MCP/SSE/WAV/DSH 状态机 |
| **Phase 2：`Cheater AI & KB` MVP** | 第 3 周 | `RPK-2` 完整双端应用（语音提问 → Cortrix MCP + 自有模型流式上镜 → 出处翻页 → 分句 WAV 队列播报 → `knowledge_query` 工具） | 模拟器 + 真机端到端问答、出处核对、打断播报全链路通过 |
| **Phase 3：`Agents-Anywhere Park` MVP** | 第 4 周 | `RPK-1` 完整双端应用（OAuth / 网关双登录 → 多设备别名与 per-target 锚点 → 确认派发/续聊 → `AaStatusWidget` 首页看板 → `dsh_*` 工具） | 真机派发/续聊/切换别名/`unknown_delivery` 保护与首页小部件安装刷新全通 |
| **Phase 4：双 SDK 合流与发布准备** | 第 5–6 周 | ① `android-addon` 适配 `RayNeo AI 1.1.0(579)+` 精简宿主 + `Local WSS Bridge`（打通模式 3：本机 TTS + 共享 DSH 态 + 有问必答长文同步）；② Release 签名构建、双语隐私政策、官方图标规范自检 | 同机双 SDK 协同 + 纯官方优雅降级双验收通过；`npm run check` & `rapp build --mode release` 零阻塞项 |

---

## 下一步

1. **启动 Phase 0**：在 Cheater-Park 内建 `spike-poc`，先跑通 **P1–P5 五项真机硬验证**（需确认真机固件/App 状态与是否允许连接调试设备）。
2. **网关协议定稿**：将第五节 WSS Pairing Gateway 协议细化为 `docs/park-migration/GATEWAY_PROTOCOL.md` 并实现 v1。
