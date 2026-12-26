# iOS 609 OTA 实验升级设计

## 目标

在 ios-v2-ota-lab 中形成可复现、可审计、可中止的 OTA 实验流程。首个验收对象是 S3、1.0.8.22 系列和 T10822-CROWN-R3-lab。成功必须包含真实传输、设备安装、重启重连和运行镜像结果核验。

当前基线已经固定。

- 609 原始宿主审计提交为 4f64c82
- 原始 IPA SHA-256 为 539e5079748d2fa7e91956f390858b95930914ac387c3a03188db0ded23433cc
- App.framework/App SHA-256 为 8b59a005631ccc3616819eacd7a066ddf0063be860308e310019ae3378352afd
- T10822 R3 ZIP 大小为 11,539,869 字节
- T10822 R3 ZIP SHA-256 为 33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1
- 真机容量预检已经返回 Result=true
- 离线发送器已经覆盖顺序、回执、重试、断连和取消测试
- SPARE 由用户接入，项目只定义恢复回执格式

## 约束

标准 iOS V2 业务代码保持原有行为。OTA 实验改动只进入本分支和实验构建。每次重新安装 IPA 前先询问用户是否允许终止当前应用进程。

本地校验不能替代设备回执。ZIP 摘要不能替代运行 AP 摘要。版本号、空闲状态、容量判定和手机端进度都不能单独证明安装成功。

## 架构

```mermaid
flowchart TD
    A[宿主审计] --> B[候选校验]
    B --> C[设备与会话绑定]
    C --> D[容量预检]
    D --> E[传输计划]
    E --> F[模拟发送器]
    F --> G[业务9真实发送器]
    G --> H[设备安装与重启]
    H --> I[版本和状态回读]
    I --> J[运行AP独立摘要]
    J --> K[结果报告]
    G --> R[SPARE恢复适配器]
    H --> R
    R --> L[恢复回执]
```

## 模块设计

### 宿主与候选身份

official-apps/ios/1.1.5/audit.json 固定原始宿主版本、构建号、Bundle ID、ZIP 摘要、Runner UUID、App.framework UUID 和关键文件摘要。

Compatibility/609/TIOOTA609Compatibility.* 只负责校验项目宿主 com.duriea.CheaterIO、版本 1.1.5、构建 609，以及 T10822 候选大小和 SHA-256。候选校验结果是兼容元数据，不直接授予写入权限。

### 传输计划

ota609_transfer_plan.py 读取 R3 ZIP，校验清单、文件大小和 MD5，生成类型 4、5、6、7 的内存帧计划。类型 7 分片必须无缺口、无重叠并覆盖每个清单成员。

### 离线发送器

ota609_offline_sender.py 维护 READY、STARTED、VERSIONED、MANIFESTED、SENDING、COMPLETE、FAILED 和 CANCELLED 状态。它只消费传输计划，不打开设备连接。

发送器必须支持设备回执、固定重试预算、超时失败关闭、断连失败关闭、设备身份变化终止和用户取消。任何 FAILED 或 CANCELLED 状态都不能继续发送。

### 业务 9 真实发送器

真实适配器复用 523 OTA 基线的帧编解码和宿主路由。发送器必须绑定当前设备 ID、会话 UUID、宿主审计摘要和候选摘要。没有业务 9 桥接时保持 READY。

收到 messageReceived 后必须先校验业务号、设备 ID、帧类型和会话阶段。未知帧只计数，不推进状态机。宿主调用成功不能替代眼镜回执。

### 业务 9 传输顺序

1. 类型 4，开始 OTA 会话并确认设备接受
2. 类型 5，声明目标 OTA 版本
3. 类型 6，发送完整文件清单
4. 类型 7，按清单顺序发送文件分片
5. 每个分片收到设备回执后才推进窗口
6. 超时或拒绝按固定预算重试
7. 身份变化、清单变化、断连或未知阶段立即终止
8. 全部分片回执完成后等待安装阶段和重启事件

### 会话记录

会话记录包括 sessionID、hostAuditSHA256、hostAppFrameworkSHA256、candidateSHA256、candidateBytes、deviceSuffix、startedAt、lastFrame、frameCount、retryCount、state 和 failureCode。

落盘数据不得保存完整设备 ID、序列号、MAC、账号或凭据。

## SPARE 恢复适配

SPARE 由用户自行接入。项目接收以下恢复信息。

- tool
- deviceSuffix
- startedAt
- inputArtifact
- mode
- result，取 succeeded、failed 或 unknown
- deviceVersionAfter
- deviceStateAfter
- evidence

SPARE 回执只记录恢复结果，不自动授权 OTA，也不把恢复成功推断为刷写成功。刷写失败后状态进入 RECOVERY_REQUIRED，导入新回执后必须建立全新 OTA 会话。

## 回读与成功判定

以下条件必须同时满足。

- 每个传输帧都有设备回执
- 设备报告安装阶段成功，或提供等价安装成功事件
- 设备自然重启并重新连接
- 重连设备身份与实验前一致
- 版本、空闲和确认状态回读成功
- 运行中的 AP 镜像摘要由独立设备侧通道读取
- 结果报告绑定同一会话、宿主摘要和候选摘要

以下任意单项都不能判定成功。

- 手机端进度 100%
- NAND Result=true
- 版本号变化
- ZIP 摘要匹配
- 设备重新连接

## 测试分层

### 离线测试

- 宿主审计字段完整性
- 固件 ZIP 摘要、清单和 MD5
- 分片无缺口和重叠
- 类型 4、5、6、7 顺序
- 回执重试预算
- 超时、断连和取消
- 设备 ID 变化终止
- 候选摘要变化拒绝

### 模拟设备测试

- 完整成功传输
- 类型 4 拒绝
- 类型 5 版本不匹配
- 类型 6 清单不匹配
- 类型 7 中途断连
- 重试后恢复
- 重试预算耗尽
- 安装阶段失败
- 重启后版本不匹配

### 真机只读测试

- 设备发现和身份绑定
- 版本、电量、空闲查询
- R3 包长容量查询
- 日志脱敏和回执归档
- 不发送传输帧的保护测试

### 真机写入测试

- 先询问用户是否允许终止当前应用进程
- 安装并启动目标实验 IPA
- 再确认宿主摘要、候选摘要、设备后缀和容量回执
- 单次启动单次会话
- 传输中禁止重复启动、切换候选或强制重启 App
- 失败时保存会话和设备日志，再进入 SPARE 恢复流程

## 失败状态

| 状态 | 含义 | 处理 |
| --- | --- | --- |
| INPUT_REJECTED | 输入摘要错误 | 拒绝候选 |
| HOST_REJECTED | 宿主不匹配 | 不启动 OTA |
| DEVICE_CHANGED | 设备身份变化 | 终止会话 |
| CAPACITY_REJECTED | 容量不足 | 不进入传输 |
| BRIDGE_UNAVAILABLE | 业务 9 不可用 | 保持 READY |
| DEVICE_REJECTED | 设备拒绝帧 | 按预算重试，超限终止 |
| DISCONNECTED | 设备断连 | 终止并评估恢复 |
| INSTALL_FAILED | 安装失败 | 保存证据，允许 SPARE 恢复 |
| READBACK_FAILED | 重启回读失败 | 结果未知 |
| RUNNING_IMAGE_UNVERIFIED | AP 摘要缺失 | 结果未验收 |

## 证据产物

- docs/ota609/IMPLEMENTATION_DESIGN.md，本设计和验收标准
- docs/ota609/host-audit.json，1.1.5/609 审计摘要
- docs/ota609/candidate-manifest.json，T10822 候选清单
- docs/ota609/sessions/sessionID/，会话元数据、帧日志、设备回执和最终报告
- docs/ota609/recovery/sessionID.json，SPARE 恢复回执

## 阶段一固定输入记录

本阶段把 1.1.5/609 宿主和 T10822 R3 的输入记录落在 `docs/ota609/host-audit.json` 与 `docs/ota609/candidate-manifest.json`。宿主审计文件同步自提交 `4f64c829fb7577638aafb3e15d9f1526f58ef4dc`，原包为 `com.rayneo.venus.pub`，项目构建标识保持 `com.duriea.CheaterIO`。原包 IPA 为 457,165,641 字节，SHA-256 为 `539e5079748d2fa7e91956f390858b95930914ac387c3a03188db0ded23433cc`，Runner/App.framework 摘要和 11,426 个归档成员已由审计字段固定。

T10822 R3 的固定摘要是 `T10822-CROWN-R3-lab.zip`、11,539,869 字节、SHA-256 `33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1`，基座为 `1.0.8.22`、版本 `01.00.08.0022`。原厂 ZIP 在 `/Users/dueiea/Downloads/Strix-OS-1.0.8.22-original.zip` 可本地复核，大小为 11,501,289 字节，SHA-256 为 `329f84036737fbb76c21f9837bb9c01fc550f7ad185039ce97271fc02a1468d5`。R3 与原厂包均为 23 个载荷，成员名集合一致，仅 `nuttx_ap.bin` 改变。候选包本体当前不在工作树，`candidate-manifest.json` 因此把候选摘要和完整成员名清单作为已记录输入，并保留本地候选缺失状态。

523 与 APP107 是历史 OTA 基线，不能作为 609 宿主身份。523 原包是 1.0.30/523，原始 Bundle ID `com.rayneo.venus.pub`，IPA SHA-256 `20c562b1513e1b098c1c73aedbeb62c16b869f25eaa090836b5fa2870f69f547`，对应 TMG2。APP107 是 1.0.7/230，使用 `OTAHost.h` 的精确版本、UUID 与路由标记门禁，固件仍是 TMG2。609 使用独立的 1.1.5/609 审计摘要、项目 Bundle ID `com.duriea.CheaterIO` 和 T10822 R3 摘要，兼容层只产生元数据，不授予刷写权限。523/APP107 的代码结构可用于帧编解码和宿主路由复用，版本、UUID、路由标记和固件摘要不能跨版本继承。

本阶段证据路径为 `docs/ota609/host-audit.json`、`docs/ota609/candidate-manifest.json`、`official-apps/ios/1.1.5/audit.json`、`official-apps/ios/1.0.30/audit.json`、`official-addon/ios107-edition/OTAHost.h`、`official-addon/ios107-edition/README.md`、`official-addon/ios130-edition/Compatibility/609/README.md`，以及原厂 ZIP 的本地路径。候选 ZIP 本体、官方更新卡和设备侧运行 AP 摘要仍是后续阶段输入，不能由本阶段的摘要记录替代。

## 实施阶段

### 阶段一，设计和输入固定

完成宿主审计、候选清单、分支边界和本设计文档。

### 阶段二，离线传输层

完成传输计划、状态机、模拟设备和全套离线测试。

### 阶段三，业务桥接层

接入 iOS 业务 9 真实桥接。Android 使用独立桥接。先完成只读观察和回执接收，再打开发送入口。

#### 阶段三只读观察合同

`7b5fa75` 的 `Modules/Host/Lens523.m` 和 `docs/ota609/2026-12-24-1256-driver-receipt.json` 记录了 609 原生入口与四类真机只读回包。回执文件 SHA-256 为 `7b590a94041bd44110120f950df49c27692d302ebc76369bf587495f1250e062`。宿主审计固定在 `4f64c82`。

| 类型 | 观察的请求 | 采用的设备回包 |
| --- | --- | --- |
| 1 | 空版本查询 | `OsVersion`，以及已识别的 `OtaValidationState=idle`、布尔 `OtaValidationConfirmed` |
| 2 | 空电量查询 | 整数 `BatteryLevel`，范围 0 至 100 |
| 11 | 空闲状态查询 | 布尔 `Result` |
| 3 | `OtaSize=11539869` | 布尔 `Result`，表示该次 NAND 容量判定 |

构建命令为 `bash build.sh ota609-observe`，在 `official-addon/ios130-edition` 下运行。生成的 `build/ota609-observe/TurboIOPrivateAddon.dylib` 是独立的观察扩展，按 `com.duriea.CheaterIO`、1.1.5/609、两处已审计 Mach-O UUID 和原生方法签名启用。产物用于 609 实验宿主。

观察器跟踪宿主既有 `rayneonet_sendMessage` 和 `messageReceived`，业务号为 9。观察器给每次绑定的设备和宿主插件实例分配本地会话 UUID。每条记录使用本地请求 UUID，同一设备同一帧类型在进程内只关联首次请求。只有独立的宿主接受回调与六秒内来自同设备的同类型设备回包均匹配，才记录关联。重叠请求将待处理结果标记为歧义。超时、断连及设备或插件实例变化会关闭相应待处理结果。

宿主容器的 `Library/Application Support/TurboIOPrivateAddon/OTA609/observation.json` 保存最新脱敏快照。设备 ID 只在进程内用于匹配，快照仅保存十六进制设备后缀、已知摘要、状态和白名单回包字段。实验构建阻断类型 4–7 及其他未经确认的业务 9 发送，以及文件和升级入口。类型 4–7 的设备回执字段、传输顺序及安装事件仍待验证。

阶段三验证采用 609 历史真机回执、当前观察器原生测试和 iOS 链接产物。新构建的真机观察留给设备演练。

### 阶段四，真机写入前演练

完成真机只读预检、宿主设备候选三方绑定、失败演练和取消演练。

### 阶段五，单次真实写入

询问用户是否允许终止应用进程，安装并启动实验 IPA，发送一次完整 OTA 会话，记录全部帧和设备回执。失败时保存状态并交由 SPARE 恢复。

### 阶段六，回读和报告

读取版本、设备状态和运行 AP 独立摘要，生成成功、失败或未验收报告，更新维护记录和时间线。

## 完成标准

- iOS 和 Android OTA 实验分支独立可构建
- 1.1.5/609 宿主审计输入固定
- T10822 候选清单固定
- 两端传输计划通过离线测试
- 模拟设备测试通过
- iOS 真实业务桥接可用
- 至少一次真实传输会话完成
- 设备安装和重启回读完成
- 运行 AP 独立摘要完成
- 失败路径和 SPARE 恢复记录完整
- 最终报告明确区分成功、失败和未验收

任一项未满足时，项目状态不能标记为已完成。