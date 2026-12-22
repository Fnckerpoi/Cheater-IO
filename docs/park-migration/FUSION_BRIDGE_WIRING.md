# 模式 3 融合桥接与验收范围

2026-12-13 · task-19、task-21。Java 服务已在桌面 JVM 运行，六类业务使用模拟实现。Android 宿主尚未启动该服务。

## 已实现的连接流程

`LocalWssServer.listen(SSLContext, X509Certificate, LocalWssBridge)` 仅监听 `127.0.0.1` 随机端口，路径为 `/cheater-gw`。`pairing()` 提供 WSS 地址与叶证书 DER 指纹。一次性配对五分钟有效，认证状态仅对当前连接生效。最多八条连接，握手读取超时 10 秒，连接读取超时 60 秒。宿主退出时需调用 `close()`。

`BridgeProtocol` 和 `LocalWssBridge` 依据 `gateway/protocol-contract.json` 声明协议、方法和降级。`sys.capabilities.liveMethods` 反映已注入的端口。缺失端口返回 `NOT_IMPLEMENTED`。`tts.speak` 兼容 `local_tts.speak`。每条 JSON 消息含分片合计最多 131072 字节，Java 超限返回错误并关闭连接。

每条连接按序执行应用请求，另设读取线程处理控制帧。最多排队八个请求，超过时以 1013 关闭。客户端关闭后请求线程收到中断信号，实际后端需配合取消。业务端口的运行时异常返回 `-32603`，不暴露底层异常文本。

## 业务端口和接线前提

| 接口 | 计划使用的宿主模块 | 真机前尚需落实 |
| --- | --- | --- |
| DshPort | DshClient、DshAliasRegistry、DshDirectory | 绑定当前账户、目标、别名和持久化投递状态 |
| KbPort | KnowledgeRetrieval、CortrixClient | 复用端点和凭据对应的会话。Codex 检索要单独接入 |
| LlmPort | ModelCall | 按序转发增量文本，明确取消和异常结束行为 |
| CloudTtsPort | CloudTts | 收集 PCM，生成单声道 24 kHz WAV，限制内联响应大小 |
| LocalTtsPort | VoiceSpeech | 绑定蓝牙媒体、前后台状态和打断行为 |
| ProactiveHistoryPort | 待确认数据来源 | CeLifelog 只有转录和时间，不能充当有来源证据的完整问答历史 |

以上端口测试使用模拟数据。宿主侧的有问必答、全局语音接管、SCADA 和通知监听仍沿用现有 Android 实现。未在网关添加操作这些模块的通用 RPC，也未改动宿主入口。

## 复验和剩余工作

从仓库根运行 `node android-addon/tests/LocalWssBridgeContractTest.mjs` 核对八组静态契约。使用 JDK 17 编译运行 `LocalWssServerTest`，测试临时生成 EC 证书，验证握手、轮换、连接隔离、六类模拟端口、流式事件、帧边界和关闭。命令见同目录 `DUAL_SDK_ACCEPTANCE_REPORT.md`。

task-13 仍需完成 Android 生命周期、用户可见的配对入口、证书管理和真实业务绑定。使用桥返回的端口，`127.0.0.1:18794` 专属 GUARD OTA。android-addon 只交付 GUARD 单包（NORMAL 已作废），核对签名与收据。task-15 再验证模式切换和官方降级。
