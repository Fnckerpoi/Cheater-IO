# PARK 双 SDK 本地验收报告

2026-12-13 · Cheater-IO / android · Node 24.21.0、OpenJDK 17.0.2、Windows

**本地网关与 Java 桥接核心通过回环测试。Android 真实接线、PARK 端到端运行与发布验收仍未完成。** 本轮使用真实 TLS、WebSocket 和 HTTP 连接，业务应答由本地模拟端提供。没有连接用户账户、云端模型、实际知识库或音频设备。

## 交付与结论

| 任务 | 本轮验证 | 仍待验证 |
| --- | --- | --- |
| 16、17 网关 v1 | TLS 1.3 指纹、一次性配对、目标派发与状态查询、知识检索、流式回复、内联 WAV | 真实后端、局域网和 PARK 扫码配对 |
| 18 宿主基线 | RayNeo AI 1.1.0（579）配置与审计测试通过，25 条符号契约 | 当前 APK 打包准入、实际反射和设备行为 |
| 19、21 同机桥 | Java 8 API 编译通过，JDK 17 实跑 WSS、六类模拟端口和八组跨语言契约 | 宿主启停、正式证书、配对界面和真实模块绑定 |
| 20 验收材料 | [检查清单](ACCEPTANCE_CHECKLIST.md)、[空白模板](acceptance-receipt.template.json)、[本轮收据](dual-sdk-local-2026-12-13.json) | 逐包记录构建与设备结果 |

## Claude 复审和修复证据

Claude 负责只读复审，主会话负责实际运行。首轮提出七项功能阻断与一项证据缺口。第二轮通过 R01、R02、R05、R06、R07，暂缓 R03、R04。两项均在本地复现，修复后原用例通过。

**最终定向复审通过。** Claude 再次核对 R03 的本地 HTTP 分类和忙碌分支，以及 R04 的 WSS 双编号、状态查询和防重复提交断言，确认两项均通过。至此七项功能阻断已在本地验收范围内关闭。R08 由主会话独立复跑取证。

| 项目 | 修复与反向测试 |
| --- | --- |
| R01、R02 | 对比握手叶证书 DER 与配对指纹。纯网关对模式 3 三个专属方法及兼容别名均返回 `NOT_IMPLEMENTED` 和复用提示。 |
| R03 | 本地 HTTP 返回嵌套 `detail.code` 时，原实现只得到 `dsh HTTP 409`。修正后能区分接管要求与运行中冲突。前者仅在模拟续聊中按契约重试一次，保持请求体一致，后者不重发。 |
| R04 | 模拟创建响应缺失会话号，原 WSS 错误缺少 `taskId`。现可用错误中返回的 `taskId` 查询 `unknown_delivery`。再次派发返回同一编号，只发生一次提交。 |
| R05 | MCP 初始化、通知、工具发现、查询、协商版本和结构化证据。SSE 在 EOF 前返回，超时关闭请求。连续两次 404 后，下次请求重新握手。 |
| R06 | 按 `header.event` 和任务归属处理语音事件。拒绝失败、提前关闭、空或不完整音频。验证 UTF-16 分句、24 kHz 单声道 PCM16 和 WAV 文件头。 |
| R07 | UTF-8 完整信封 131072 字节通过，131073 字节返回超限。覆盖分片跨汉字、心跳、100 KiB PCM 的 Base64 膨胀及流式超限不发送完成通知。 |
| R08 | 两组复跑命令退出码均为 0。38 个输入文件执行前后的 SHA-256 一致，收据含输出摘录、字节数与摘要。 |

Claude 对 Java 回环核心与六类模拟端口给出通过意见。其后主会话修复三项稳定性问题并实跑反向用例。流式结果过大时不发送 `llm.done`，业务阻塞期间仍能响应 Ping 和 Close，端口抛出的 I/O 异常返回 `-32603` 且连接可继续使用。每连接按序执行请求，最多排队 8 项。

## 复跑结果

- 网关自测和五个测试文件均通过，失败 0，跳过 0。DSH 282 项检查，Cortrix 44 个场景、156 项检查。
- JVM 服务、八组静态契约和宿主配置测试通过。Java 客户端回归包括 DSH 240 项、CloudTts 35 项、Cortrix 全部通过。编译器提示既有 DshClient 未检查操作，以及可选客户端以 `-source 8` 编译时未指定引导类路径。桥接生产源码另以 `--release 8` 编译。
- 工作树基线为 `ca2e562f5f719b36e86bc2bce80cf17ca8290f24`。交付文件在本地工作树，未暂存、提交或推送。分支基线本身不含本次新增文件。

在仓库根目录运行下列 PowerShell 命令。`JAVA_HOME` 指向 JDK 17，完整回归需指定 Android 35 与 org.json 20240303 两个本地 JAR。省略两个 JAR 参数时只跳过三套 Java 客户端测试。

```powershell
npm.cmd --prefix gateway test
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& ./android-addon/tests/RunLocalWssTests.ps1 -JavaHome $env:JAVA_HOME -AndroidJar $env:ANDROID_JAR -JsonJar $env:JSON_JAR
```

本机默认禁止加载 PowerShell 脚本，初次加载失败。复跑仅在该次进程设置 `$env:PSExecutionPolicyPreference = 'Bypass'` 后执行已核对的测试脚本，未更改系统策略。

## 尚未验证和已知限制

1. **task-10** 依赖 7、8、17。Cheater-Park 已有工程骨架及传输模式选择，客户端连接、收发与订阅仍待实现。需验证 `webSocketTrust` 在局域网与回环上的授权、重连和帧限。
2. **task-13** 依赖 11、12、19。为 Android 宿主接入真实业务端口与生命周期，验证 GUARD 单包（NORMAL 已作废）。`127.0.0.1:18794` 属于 GUARD OTA。桥接地址取自 `pairing()` 的动态端口。
3. **task-15** 依赖 13、14、20。补齐同机融合、配对网关与官方直连降级的实测证据。本轮未生成 APK 或 RPK，未签名、安装、刷机或发布。`packagingAllowed` 未确认，`installed`、`flashed`、`runtimeValidated` 均为 `false`。
4. DSH 投递锁与会话锚点只保存在网关实例内。重启后需人工核对未知投递。云语音当前只能返回单条内联 WAV，按 24 kHz 单声道 PCM16 估算，约两秒音频就接近帧上限。长播报需要分段传输和播放队列。

### 外仓同机对照

依据 2026-12-13 Cheater-Park 的 `docs/HOST_STORE_SECURITY_DIAGNOSIS.md`，华为 YAL-AL10、Android 10、RayNeo AI 1.1.0（579）、固件 `1.0.8.13` 下，GUARD 与 NORMAL 均在 `CoreManager.requireCore` 报 `STORE_SECURITY_UNAVAILABLE`。NORMAL 在 15:46:04.489 复现。两次共用应用数据和融合签名，Android 原厂同机对照尚缺，根因未定。本轮没有操作该设备。

恢复验收需 DevTool 保持打开、工程配对成功并取得部署回执，然后逐项获取 P1 至 P5 运行收据。详见 [网关协议](GATEWAY_PROTOCOL.md) 和 [融合接线范围](FUSION_BRIDGE_WIRING.md)。
