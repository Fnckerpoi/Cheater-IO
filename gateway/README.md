# Cheater-IO WSS Pairing Gateway（v1）

双 SDK 共享控制面网关。协议规范见 `../docs/park-migration/GATEWAY_PROTOCOL.md`。

## 运行（依赖无关，仅 Node 内置模块）
```powershell
# 默认 ws://127.0.0.1:7443/cheater-gw，控制台显示一次性配对载荷，请勿转发或归档
node gateway/server.mjs
# 自定义端口
$env:GW_PORT='7443'; node gateway/server.mjs
# 回环自测（A 骨架 + B mock 后端端到端，exit 0 = PASS）
node gateway/selftest.mjs
# 运行全部回环、客户端契约及真实传输测试（实测 Node 24.21.0）
npm.cmd --prefix gateway test
```
Windows 注意：用 `node`（非 npm 脚本时无需 ExecutionPolicy）；若经 npm 脚本调用，用进程级 `$env:PSExecutionPolicyPreference='Bypass'`。

## 模块
- `protocol.mjs`：常量（MAX_FRAME_BYTES=128KiB）、错误码、JSON-RPC 助手、配对载荷校验。
- `ws-codec.mjs`：RFC6455 帧编解码 + 握手 accept key。
- `server.mjs`：`createGateway({ port, host, tls, backends, transports })`；配对握手、异步路由、帧限、capabilities。
- `clients/dsh.mjs`：DSH /api/v2 客户端（normalizeBaseUrl/validateTask/buildDispatchBody/truncateAnswer/createDshClient）。
- `clients/cortrix.mjs`：Cortrix Streamable-HTTP MCP（生命周期 initialize→notifications/initialized→tools/list→tools/call；协商 MCP-Protocol-Version 头；JSON/SSE 双解析；cortrix_query compact:true,rerank:false,topK=2；结构化证据≤20000 字符整项预算）。
- `clients/llm.mjs`：模型 POST/SSE 流式（parseSseChunk，15s connect/60s read）。
- `clients/tts.mjs`：DashScope duplex TTS（run/continue/finish-task，PCM16LE mono 24kHz，≤1800 字/≤18 段，wavHeader）。
- `clients/index.mjs`：真实传输 + `buildClients(config, transports)` 工厂。
- `backends/mock.mjs`：进程内 mock 后端（回环自测用，非真实端点）。
- `selftest.mjs`：Node 内置 WebSocket 客户端回环自测。

## 模式 2 的 WSS 配置
命令行入口只启动无后端的本机自测服务。局域网需由调用方提供可达地址、TLS 证书及其私钥。参考协议第 7.1 节。
`certificateSha256` 取叶证书 DER 的 SHA-256。证书、密钥与令牌保留在仓库外。模式 3 由 Android 侧 Java 服务承载。

## 后端接线（生产）
见 GATEWAY_PROTOCOL.md §7.1。配置 `backends.{dsh,cortrix,llm,tts}` 后对应方法激活；未配置返回 `NOT_IMPLEMENTED` + `reuse`。

## 复用映射（Java 契约 → Node 适配器）
| 命名空间 | android-addon 来源 | Node 适配器 |
| --- | --- | --- |
| dsh.* | dsh/DshClient.java, DshAliasRegistry.java | clients/dsh.mjs |
| kb.* | assistant/CortrixClient.java + knowledge-bridge/server.mjs | clients/cortrix.mjs |
| llm.chat.stream | assistant/ModelCall.java | clients/llm.mjs |
| tts.synthesize | captions/CloudTts.java | clients/tts.mjs |
| local_tts.speak(本机，别名 tts.speak) | voice/VoiceSpeech.java | 模式 3 Android 宿主侧（纯网关 NOT_IMPLEMENTED+reuse） |

## 边界与开放项
- mock 后端仅验证路由/帧/鉴权/流式；真实 DSH/Cortrix/DashScope 端点+凭据未接入。
- `dsh.dispatch` 返修后含目标/别名绑定、创建vs续聊体、嵌套响应、409 分类、clientMessageId 归属；Java 完整 `unknown_delivery` 持久化状态机仍未全量移植（开放项）。
- `dsh.aliases.sync`/`local_tts.speak`/`proactive_history.query` 属模式 3 Android 宿主侧（纯网关 NOT_IMPLEMENTED+reuse）。
- 大音频超 128KiB 帧限：按序列化帧字节计预算，超限返回 `FRAME_TOO_LARGE`（二进制分帧/流式未实现，开放项）。
- 不提交/不推送除非另行授权；密钥与含密钥脚本不入库。
