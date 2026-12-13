# Cheater-IO WSS Pairing Gateway 协议规范 v1

> 双 SDK 共享控制面。来源：`docs/park-migration/PARK_DUAL_SDK_PROPOSAL.md` 第五节草案定稿。
> v1 已在本机验证 Node 网关和 JVM 桥。业务端口使用模拟数据，真实 Android 绑定和 PARK 联调仍待验证。客户端按 `liveMethods` 判断当前可调用的方法。
> 适用：模式 2（PC/NAS 扫码配对）与模式 3（手机本地 `127.0.0.1` 融合宿主）。模式 1 纯官方 HTTPS 直连不经本网关。

## 1. 传输与帧
- **生产配对必须 WSS**（`wss://`），配合 PARK 端 `webSocketTrust.authorize({ url, certificateSha256 })` 做证书指纹固定（certificate pinning）。
- **开发回环可用 `ws://127.0.0.1`**（骨架默认），仅用于本机协议自测；不用于真机配对。
- 每条 JSON 消息最多 131072 字节。按 UTF-8 计算，含请求编号、信封及 Base64。接收分片时合并计数，超限返回 `FRAME_TOO_LARGE` 并以 1009 关闭。响应超限时 Node 返回错误后保持连接，Java 返回错误后以 1009 关闭。
- v1 仅传输 JSON-RPC 2.0 文本消息。云 TTS 经网关返回单条内联 WAV，未实现 MP3、二进制音频分片或播放队列。

## 2. 配对载荷（二维码 JSON）
```json
{
  "v": 1,
  "url": "wss://192.168.1.20:7443/cheater-gw",
  "certificateSha256": "<64-char-lowercase-hex>",
  "pairToken": "<one-time-short-lived-token>",
  "scope": "lan"
}
```
- `v`：协议版本，当前 `1`。
- `url`：网关 WSS 端点（路径 `/cheater-gw`）。
- `certificateSha256`：服务端 TLS 证书 DER 的 SHA-256，64 位小写 hex；PARK 端据此 pin。
- `pairToken` 五分钟有效，一次使用。过期或成功后从服务端 `pairing()` 重新取得当前载荷。
- `scope`：`lan` | `loopback` | `wan`。
- 校验规则见 `gateway/protocol.mjs#validatePairingPayload`。

## 3. 握手与会话
1. PARK 端扫码 → 校验载荷格式 → `webSocketTrust.authorize({ url, certificateSha256 })` → `WebSocketClient.connect({ url, certificateSha256 })`。
2. 连接后**首帧**调用 `auth.exchange`：
   - 请求：`{ "jsonrpc":"2.0", "id":1, "method":"auth.exchange", "params":{ "pairToken":"..." } }`
   - 成功：`result:{ sessionToken, protocolVersion:1 }`；服务端随即轮换 `pairToken`（旧值作废）。
   - 失败：`PAIRING_INVALID(-32003)`。
3. 未认证连接仅允许 `auth.exchange` 与 `sys.ping`；其它方法返回 `UNAUTHORIZED(-32002)`。
4. 认证状态绑定当前连接。断开后重新获取配对载荷，`sessionToken` 不能用于新连接恢复。

## 4. JSON-RPC 2.0 命名空间
| 方法 | 参数（要点） | 结果 / 事件 | 复用来源（task-17 接线） |
| --- | --- | --- | --- |
| `sys.ping` | — | `{ pong:true }` | 内置 |
| `sys.capabilities` | — | `{ protocolVersion, transport, maxFrameBytes, namespaces, liveMethods, reuseMethods, skeleton }` | 内置 |
| `dsh.list_targets` | — | 目标列表（≥2 目标需 target 必填） | `android-addon/src/com/turboio/addon/dsh/DshClient.java` |
| `dsh.dispatch` | `{ task, target?, alias?, anchor?, config?, msgId? }` | 任务 2 至 500 字符。返回 `taskId`、`sessionId`、`delivery` 及最多 2000 字符的 `answer`。多目标缺选择返回 `TARGET_REQUIRED`，无法唯一匹配返回 `ALIAS_NOT_FOUND` | `DshClient.java` |
| `dsh.status` | `{ sessionId \| taskId }` | 运行状态（unknown_delivery 锁） | `DshClient.java` |
| `dsh.aliases.sync` | `{ aliases }` | 同步结果（TARGET_REQUIRED/ALIAS_NOT_FOUND） | `DshAliasRegistry.java` |
| `kb.namespaces` | — | 知识命名空间列表 | `CortrixClient.java` + `knowledge-bridge/server.mjs` |
| `kb.query` | `{ query, namespace?, namespaces?, topK? }` | `namespaces` 优先。默认 topK 为 2，固定 compact=true、rerank=false，按完整证据累计至 20000 字符 | `CortrixClient.java` |
| `llm.chat.stream` | `{ messages, model?, taskId? }` | 推送 `llm.delta{taskId,delta}`/`llm.done{taskId}`；`llm.tool_call` **未实现** | `ModelCall.java`（15s connect/60s read） |
| `local_tts.speak`（别名 `tts.speak`） | `{ text }` | 模式 3 触发本机 Android TTS；纯网关返回 NOT_IMPLEMENTED+reuse | `VoiceSpeech.java` |
| `tts.synthesize` | `{ text }` | `{ taskId, segments, pcmBytes, wavBase64 }`，最多 1800 字、18 段，超限返回 `-32001` | `CloudTts.java` |
| `proactive_history.query` | 宿主定义 | 仅模式 3 预留，未绑定返回 `-32004` | 历史数据范围待确定 |
| `codex_kb.query` | 宿主定义 | Java 桥扩展，Node 返回 `-32601` | `KbPort` |

### 4.1 服务端推送事件（notification，无 id）
- `llm.delta`：`{ taskId, delta }` 增量文本。
- `llm.tool_call` 和工具循环尚未实现。
- `llm.done` 仅携带 `{ taskId }`。请求结果返回 `{ taskId, fullText }`。若增量或累计结果超限，视为失败，丢弃已收到的部分内容，不应标记完成。
- Node 单次检索默认 15 秒，生成默认 25 秒。Android `ProactiveHintAugmentor` 另设总时限 42 秒。网关没有跨两次 RPC 的 42 秒计时器。

## 5. 错误码
| code | 名称 | 含义 |
| --- | --- | --- |
| -32700 | PARSE_ERROR | JSON 解析失败 |
| -32600 | INVALID_REQUEST | 非 JSON-RPC 2.0 请求 |
| -32601 | METHOD_NOT_FOUND | 未知方法 |
| -32602 | INVALID_PARAMS | 参数非法 |
| -32603 | INTERNAL_ERROR | 内部错误 |
| -32001 | FRAME_TOO_LARGE | 单帧超 128KiB |
| -32002 | UNAUTHORIZED | 未先 auth.exchange |
| -32003 | PAIRING_INVALID | pairToken 无效/已用 |
| -32004 | NOT_IMPLEMENTED | 已知方法缺少后端或端口 |

## 6. 安全与合规
- 证书指纹固定（`certificateSha256`）；一次性 `pairToken`；会话令牌绑定连接。
- **零硬编码密钥**：DSH/Cortrix/模型凭据由网关侧配置或用户输入，眼镜端永不完整展示 Token/Key/敏感原文。含密钥脚本不入库（沿用 `**/private/` 排除）。
- 录音/采集显性提示；派发前可取消确认；拒权可降级退出。
- 模式 3 本机 TTS 仅蓝牙媒体；`speechRecognition` 退后台即取消（官方约束）。

## 7. 实现现状（v1）与后续
- 传输/握手层：WSS/WS 服务端、RFC6455 帧编解码、128KiB 帧限、配对载荷校验、`auth.exchange` 一次性令牌、`sys.capabilities`/`sys.ping`。
- 业务层（task-17 已接线）：`clients/dsh.mjs`、`clients/cortrix.mjs`、`clients/llm.mjs`、`clients/tts.mjs` 按 android-addon Java 契约在 Node 侧重实现；`clients/index.mjs` 提供真实传输（https/http/WebSocket）与 `buildClients(config, transports)` 工厂。
- 已活方法（配置后端后）：`dsh.list_targets`/`dsh.dispatch`/`dsh.status`、`kb.namespaces`/`kb.query`、`llm.chat.stream`（`llm.delta{taskId}`+`llm.done`）、`tts.synthesize`（内联 `wavBase64`；**按序列化后帧字节计预算**，超 131072B 返回 `FRAME_TOO_LARGE`，二进制分帧未实现）。
- 未配置后端的方法返回 `NOT_IMPLEMENTED(-32004)` + `reuse` 提示（绝不伪成功）；`sys.capabilities.skeleton` 标识是否无后端，`liveMethods` 列出已活方法。
- 自测：`node gateway/selftest.mjs` → exit 0 PASS。A 段（无后端骨架）：auth/capabilities/stub/one-time-token/pre-auth-guard/frame-limit；B 段（mock 后端端到端）：dsh.list_targets/dsh.dispatch/kb.namespaces/kb.query/llm.chat.stream+delta/tts.synthesize（RIFF/24kHz 校验）。
- **mock≠真实**：B 段用 `backends/mock.mjs` 进程内 mock 后端验证路由/帧/鉴权/流式；真实 DSH/Cortrix/DashScope 端点与凭据未接入（开放项）。
- `dsh.dispatch` 返回 `error.data.code = UNKNOWN_DELIVERY` 时，保留 `error.data.taskId` 与 `clientMessageId`，用 `dsh.status({ taskId })` 跟踪。同一目标再次提交会被阻止。若服务端未返回会话编号，查询只能确认状态未知，需要在 Agents-Anywhere 核对。锁和会话锚点仅在进程内存中保留。
- task-10：与 Cheater-Park `park-core` 联调 + P1 `webSocketTrust` 真机验证（局域网/127.0.0.1 放行、帧限、重连）。
- 真机 WSS 需 dev/release 证书：`certificateSha256` 取证书 DER 哈希；无 TLS 时用占位指纹仅供回环。

## 7.1 后端配置示例
```js
import { createGateway } from './gateway/server.mjs';
const gw = createGateway({ host, port, tls: { key, cert }, backends: {
  dsh: { baseUrl: dshOrigin, token: dshToken, targets: [{ alias, connectorId, projectId, runtimeId, model, permission }] },
  cortrix: { endpoint: mcpUrl, bearerToken: kbToken },
  llm: { baseUrl: chatCompletionsUrl, key: modelKey },
  tts: { key: ttsKey },
}});
await gw.listen();
```
示例变量由调用方在进程内提供。`host` 使用客户端可达的监听地址，`dshOrigin` 为 HTTPS 根地址。`model` 和 `permission` 使用 DSH 返回的选择值。目标列表会返回给已配对客户端，只放展示和绑定字段。凭据与配对载荷均不入库。


## 7.2 Claude 复审返修记录（2026-12-13）
独立复审（Claude）判定暂缓通过，列出 7 项设备无关 P1 阻断；本轮返修：
- **R01** WSS 指纹：`server.mjs` 改用 `crypto.X509Certificate(cert).raw`（叶证书 DER）计算 SHA-256，不再哈希 PEM 文本；新增真实本地 TLS 握手夹具比对配对指纹与服务端实际证书。
- **R02** mode3 方法表：`REUSE` 注册表改由 `protocol-contract.json` 派生；`local_tts.speak`/`proactive_history.query`/`dsh.aliases.sync` 纯网关均返回 `NOT_IMPLEMENTED`+`reuse`；`tts.speak` 保留为兼容别名。
- **R03/R04** DSH：目标/别名绑定（TARGET_REQUIRED/ALIAS_NOT_FOUND 前置拒绝）、创建 vs 续聊请求体拆分、`msg_`+UUID、嵌套响应解析、409 原因分类、按 clientMessageId 归属（见 `clients/dsh.mjs` 返修）。
- **R05** Cortrix：initialize→notifications/initialized→tools/list→tools/call 生命周期、MCP-Protocol-Version 协商头、会话过期重握手、JSON/SSE 双解析（EOF 前返回）、结构化证据信封解析与 20000 整项预算、topK=2（见 `clients/cortrix.mjs` 返修）。
- **R06** TTS：入站事件读 `header.event`（非 `header.action`）；`task-failed` 抛错不报成功；须 `task-finished` 才确认完成；`binaryType=arraybuffer`；超时控制。
- **R07** 帧预算：`tts.synthesize` 按序列化后帧字节判定，超 131072B 返回 `FRAME_TOO_LARGE`（不再返回不可消费的 `chunked` 伪成功）。
- **N01** Java `BridgeProtocol.pairingValid` 版本校验改 `doubleValue()==1`（拒绝 1.5）。**N04** LLM 连接超时实际生效、HTTP 状态前置检查、CRLF SSE、AbortSignal。**N07** 宿主基线 26→25 等文档纠正。
- **R08** 主会话独立运行网关测试、Java 基线、桥接与宿主测试，并检查 Git 文件归属。详见[本地验收报告](DUAL_SDK_ACCEPTANCE_REPORT.md)。
- 仍开放（设备门控）：task-10 真机联调、task-13 融合宿主重打包/签名/安装、task-15 端到端验收；`installed/flashed/runtimeValidated=false`。

## 8. 版本
- v1（2026-12-13）：契约定稿 + 骨架自测通过。
- v1 实现（2026-12-13，task-17）：业务命名空间接线 Node 客户端适配器 + mock 后端端到端回环自测 PASS；真实后端端点/凭据为开放项。协议线格式未变（`PROTOCOL_VERSION=1`）。变更需递增 `v` 并保持向后兼容协商（`sys.capabilities.protocolVersion`）。
