# OTA 实验固件刷写技术文档与 IOSv2 架构解析

## 1. 范围、版本边界与结论

本文基于 Turbo 的 `firmware-research/strix-1.0.7.15` 固件研究链，以及 `official-addon/ios130-edition` 的 IOSv2 / iOS 586 实验 OTA 实现整理。两条路径属于同一 OTA 机制研究，但目标版本不同，不能合并解释。

| 路线 | 固件目标 | 手机宿主 | 归档形态 | 适用结论 |
| --- | --- | --- | --- | --- |
| Turbo 固件研究链 | `1.0.7.15` / T10715-CROWN2 | iOS 1.0.30（523） | 20 项，19 个载荷 + 清单 | 离线构建与审计基线 |
| IOSv2 实验 OTA | `1.0.8.13` / T10813-CROWN-R3-layout1 | iOS 1.1.1（586） | 24 项，23 个载荷 + 清单 | 586 宿主门禁与受控刷写路径 |

### 1.1 当前空间问题结论

**Finding F1：现有证据不能证明眼镜真实剩余空间不足。** 现场 `download-check.json` 与 `startup-check.json` 均为 `capacityVerified=false`。报告只记录候选包下载完整性、容量相关尝试次数和界面低存储提示，没有 `freeBytes`、`totalBytes`、分区名称或眼镜容量回执。

**Finding F2：11,382,975 字节是手机候选 ZIP 大小和门禁要求的固定 `OtaSize`，不是眼镜可用 NAND 字节数。** `ExperimentalOTAFlash586.m` 的容量路径只在拒绝后根据帧头识别 type-3 请求并递增诊断计数，源码明确说明 `The type header is not a decoded capacity result`。

**Finding F3：`storageLowDialogs=3`、`nandChecksFailedWithoutTimeout=3` 和 `type3SendFailed=12` 只能证明出现过容量相关失败现象，不能单独证明设备 NAND 不足。`blockedCapacityRequests=0` 也不能解释为容量检查通过，它只表示本地门禁没有统计到被阻断的容量帧。**

### 1.2 证据与路径

| Evidence | Finding | Path |
| --- | --- | --- |
| `preflight-10/download-check.json:2-29` | ZIP 11,382,975 字节、24 项一致，但容量核验未完成 | 手机下载/解压一致性 → `capacityVerified=false` |
| `preflight-11/startup-check.json:3-47` | 宿主、更新源、官方缓存路径通过，运行时仍未验证 | `hostVerified` / `healthPassed` / `integrityPassed` → `runtimeValidated=false` |
| `ExperimentalOTAFlash586.m:432-450` | type-3 只比较固定 `OtaSize` | type-3 `{OtaSize}` → official host NAND precondition，真实 verdict 未被当前代码解码 |
| `ExperimentalOTAFlash586.m:1147-1158` | 容量计数是拒绝后的诊断数据 | 被拒帧头 → `BlockedCapacityRequests`，不产生剩余空间读数 |
| `OTAFlashBridge.swift:242-250` | 预检只发 type 1、2、11 | 版本 / 电量 / 空闲探针 → `autoPreflightReady`，不包含容量字段 |

## 2. 固件研究链：1.0.7.15

### 2.1 输入、构建与审计

`firmware-research/strix-1.0.7.15/README.md:3-10` 将目标定义为 2026-11-28 实验预发布，配套 iOS 宿主为 1.0.30（523）。该路线的 OTA 包共有 20 项，包含 19 个载荷和 `OtaFileInfo.json`。AP `nuttx_ap.bin` 为 9,397,832 字节，低于项目上限 9,600,000 字节。README 同时注明 18 个载荷与原厂逐字节相同。

`build.py:11-24` 固定 `FLASH=0x10190000`、`AP_LIMIT=9_600_000`、Cortex-M33 Thumb 硬浮点编译参数、7 组 startup records 和 AP/manifest 名称。构建输入由 `build-inputs.json` 固定摘要、模块地址、模块大小和 27 个补丁描述。

`build.py:31-48` 的 `read_archive` 检查原包或候选包的 SHA-256、恰好 20 个 ZIP 成员、总解压大小小于 32 MB、无目录、无符号链接、无隐藏路径，并校验清单 19 行及每个载荷的 `Size` / `Md5`。

`build.py:51-75` 的 `apply_extension` 先验证 stock AP 和模块摘要，再应用 27 个不重叠的 `before` / `after` 字节补丁，插入模块，保留 7 组 startup records，最后检查 AP 大小和 SHA-256。

`build.py:101-129` 使用 `clang`、`ld.lld`、`llvm-nm` 和 `llvm-objcopy` 编译模块，入口为 `m8_hook_ctor`，链接时启用 `--fatal-warnings`、`--no-undefined`，并将 `assets/animation-frames.l8` 的 33,792 字节嵌入模块。`build.py:132-147` 更新 AP 清单，以 ZIP_DEFLATED level 9 打包，然后再次审计。

```sh
cd /Users/dueiea/Documents/GitHub/Cheater-IO/firmware-research/strix-1.0.7.15
python3 build.py --stock stock/Strix-OS-1.0.7.15-original.zip --llvm-bin /path/to/llvm/bin --out /tmp/turbo-crown2
python3 build.py --stock stock/Strix-OS-1.0.7.15-original.zip --audit /tmp/turbo-crown2/T10715-CROWN2-1.0.7.15-lab.zip
```

### 2.2 离线链路图

```mermaid
flowchart LR
  stock[原厂 ZIP] --> read[read_archive: SHA / 20项 / 清单 / MD5]
  src[src 与 animation asset] --> compile[compile_module: clang + lld + nm + objcopy]
  read --> patch[apply_extension: 27处补丁 + 插入 module]
  compile --> patch
  patch --> manifest[更新 AP Size / MD5 清单]
  manifest --> zip[ZIP_DEFLATED level9]
  zip --> audit[audit: AP SHA / 载荷一致性 / startup records / deviceIO=false]
```

**边界：** `verification.json` 的 `passed=true` 只覆盖离线构建和二进制审计，且明确 `deviceIO=false`。它可以证明包可重建、AP 未越过项目上限，不能证明眼镜能安装、能启动或能恢复。

## 3. IOSv2 实验 OTA 架构

### 3.1 分层职责

IOSv2 采用“固件包离线固定、手机本机更新源、官方宿主驱动传输、插件逐字节门禁、回读后释放”的分层设计。插件不自行实现 BLE 固件传输，也不把本地校验升级为设备空间证明。

```mermaid
flowchart TD
  user[选择候选 ZIP] --> archive[ExperimentalOTA586: 本地大小/SHA/导入]
  archive --> feed[ExperimentalOTAFeed586: 127.0.0.1 更新源]
  feed --> official[官方 586 宿主: business-9 全帧]
  official --> gate[ExperimentalOTAFlash586: 状态机 + byte-exact gate]
  gate --> device[眼镜]
  gate --> reply[宿主 receipt / BLE 回执]
  reply --> gate
  gate --> readback[同设备重连、版本/空闲回读]
  readback --> release[business-15 恢复核对与 release]
  bridge[OTAFlashBridge.swift] --> archive
  bridge --> feed
  bridge --> gate
  ui[ExperimentalOTA586Screen.swift] --> bridge
```

### 3.2 固定候选与本机更新源

`ExperimentalOTA586.m:10,26-30` 固定候选名 `T10813-CROWN-R3-layout1`、ZIP 大小 `11382975` 和 SHA-256 `3d6343ac75b41834ee969cdfeb550988789cc5e19b256d1caac71f0937d25dec`。`TIOOTA586Check` 只接受精确大小和摘要，`TIOOTA586Read` 使用 `O_NOFOLLOW`、普通文件检查、分块读取和尾部变化检查。

`ExperimentalOTAFlash586.m:236-283` 对解压目录要求恰好 24 项，逐项检查大小、摘要、普通文件类型、单硬链接及 inode/mtime 稳定性，清单必须包含 23 行且与载荷集合完全一致。

`ExperimentalOTAFeed586.m:71-132` 只绑定 `127.0.0.1`，通过健康检查确认本机监听器，授权源有时效并在过期时撤销。它提供候选更新查询和 ZIP 字节流，不能证明设备已经接受或安装。

### 3.3 business-9 帧门禁与状态机

`ExperimentalOTAFlash586.m:30-39` 固定 `FrameMax=65536`、`SliceMax=51200`、`OtaSize=11382975`、`ManifestRows=23`、`OtaVersion=Strix OS 1.0.8.13`、授权窗口 900 秒、设备回读窗口 120 秒和预检窗口 15 秒。

`TIOOTA586DecodeFrame`（`ExperimentalOTAFlash586.m:71-97`）要求 wire version 为 1，只接受已知 tag、合法 JSON/binary 类型和非重复字段。核心 `check:`（`ExperimentalOTAFlash586.m:422-486`）执行以下门禁：

- stage=0 只放行精确 type-3 `OtaSize` 形状，type-4/5/6/7 均拒绝。
- stage=1 只接受精确 `OtaSize` 或 `Mode=2`，type-4 成功后先进入 in-flight 状态。
- stage=2 要求精确版本、精确 manifest，以及 `Start` / `Size` / binary 长度和逐字节内容一致的分片。
- 每个分片不超过 51,200 字节，覆盖范围用 `NSIndexSet` 去重统计。任一失配、宿主 receipt 失败或传输断开时，门禁进入不确定路径并停止继续写入。

```mermaid
stateDiagram-v2
  [*] --> stage0: 导入候选并等待
  stage0 --> stage0: type-3 OtaSize 精确匹配
  stage0 --> stage1: 只下载准备 + 预检 + 一次授权
  stage0 --> stage3: 失配 / 未授权 / 不确定
  stage1 --> stage4: type-4 Mode=2 + HostAccepted
  stage4 --> stage2: receipt success
  stage2 --> stage2: type-5/6/7 逐字节通过
  stage2 --> stage3: 断开异常 / 分片失配 / receipt 失败
  stage2 --> released: 60秒窗口 + business-15 恢复核对
  stage3 --> [*]: pending marker，禁止重复授权
  released --> [*]
```

### 3.4 Swift 桥接、预检、授权和回读

`OTAFlashBridge.swift:6-9` 明确官方宿主驱动全部 business-9 传输帧，Swift 模型只负责候选导入、状态快照、探针、授权、撤销和释放。`preflight()`（`OTAFlashBridge.swift:242-250`）只发送 type 1、2、11。

`GoodReply`（`ExperimentalOTAFlash586.m:1184-1191`）要求 type-1 版本匹配、`OtaValidationConfirmed=true`、状态为 `idle` 且包型含 `files`，type-2 电量在 50 到 100 之间，type-11 `Result=true`。因此 `autoPreflightReady` 代表版本、电量、空闲和时效满足，不包含 NAND 剩余空间字段。

授权前 `Requirements`（`ExperimentalOTAFlash586.m:1340-1348`）检查上次传输是否已核对、宿主和传输保护、自动更新是否关闭、更新源是否有效，以及同一设备的版本/电量/空闲回执是否仍在时效内。`SameConfirmation` 还绑定候选名、设备号、准备代数和探针代数。

传输完成后的回读（`ExperimentalOTAFlash586.m:489-587`）要求预期字节全部覆盖后才接受断连，同一设备出现 `clientReady` 后再核对目标版本、确认状态和空闲回执。business-15 配置回执也必须成功，最后才允许 `releaseDevice` 删除 `transfer.pending`。

### 3.5 IOSv2 操作顺序与停止条件

1. 仅使用匹配 586 宿主、目标版本和候选摘要的实验构建。先在手机本地导入 ZIP，完成大小、SHA、24 项目录、23 行清单和逐文件摘要检查。
2. 保持眼镜连接、供电、空闲且电量至少 50%。在实验页面准备只下载，再回官方固件页核对查询结果。只下载不会授权刷写。
3. 发送版本、电量、空闲三类预检，确认自动更新已关闭、宿主匹配、更新源健康且同一设备回执未过期。任一条件缺失时停止授权。
4. 只在候选、设备、准备代数和预检代数都没有变化时输入确认词并授权一次。返回官方页后由官方宿主驱动 business-9 帧，插件只做逐字节门禁。
5. 传输期间不切换设备、不重复授权、不删除应用数据。传输完成后等待眼镜自然断连和同设备重连，执行版本/空闲回读及 business-15 恢复核对。结果待核对时保持保护，不重试。

以上顺序是源码门禁的解释性流程，不等同于已验证的真机成功流程。`OTA.md:53` 和 feed 状态均将 `runtimeValidated` 标为 false。

## 4. 空间不足排查与后续取证

### 4.1 当前证据链断点

```mermaid
flowchart LR
  zip[候选 ZIP bytes/hash/manifest] --> local[手机本地完整性通过]
  local --> type3[type-3 OtaSize 请求]
  type3 --> host[官方宿主 NAND 前置检查]
  host --> verdict{真实容量 verdict 是否被回传并记录}
  verdict -->|否| gap[capacityVerified=false: 无 freeBytes / totalBytes / 分区]
  verdict -->|是| compare[可与候选所需容量比较]
  low[低存储弹窗/失败计数] --> gap
```

### 4.2 可接受的诊断结论

应报告为：**候选包大小为 11,382,975 bytes，手机端下载、SHA、24 项解压结果已一致；现场出现容量相关尝试失败和低存储提示计数，但两次报告均明确 `capacityVerified=false`。当前源码只校验固定 `OtaSize` 请求形状，预检只覆盖版本、电量和空闲，未解码或记录眼镜真实可用 NAND 字节。因此目前只能判定容量核验缺失，不能把“空间不足”作为已证实根因。**

### 4.3 若要完成空间取证，必须新增的证据

- 保留官方宿主返回的原始 type-3 响应，并记录设备 ID、请求序号、时间戳和回执成功字段。
- 从宿主或眼镜协议中确认可用空间字段的编码、分区语义、单位和是否包含临时升级区。
- 在不改动设备的前提下记录 `freeBytes`、`totalBytes`、目标分区及候选所需空间，形成一次请求与响应的可关联样本。
- 将容量 verdict 与 `storageLowDialogs`、`nandChecksFailedWithoutTimeout` 绑定到同一设备和同一传输轮次，避免把 UI 提示计数当作设备读数。
- 保留失败时的官方宿主日志和完整原始帧，避免只依赖门禁的 `BlockedCapacityRequests` 诊断字段。

## 5. 文件索引与验证边界

| 文件 | 作用 | 关键范围 |
| --- | --- | --- |
| `firmware-research/strix-1.0.7.15/README.md` | 固件路线、版本、发布包和离线验证说明 | 1-49 |
| `firmware-research/strix-1.0.7.15/build.py` | 固件重建、补丁、清单更新和审计 | 11-170 |
| `official-addon/ios130-edition/OTA.md` | 586 实验 OTA 范围、构建开关、边界与回归测试 | 1-76 |
| `official-addon/ios130-edition/Embedded/ExperimentalOTA586.m` | 候选固定摘要、读取、导入和归档报告 | 9-205 |
| `official-addon/ios130-edition/Embedded/ExperimentalOTAFlash586.m` | 帧编解码、目录门禁、状态机、预检、回读和释放 | 23-1442 |
| `official-addon/ios130-edition/Embedded/ExperimentalOTAFeed586.m` | 127.0.0.1 本机更新源、健康检查、分块发送和时效 | 69-535 |
| `official-addon/ios130-edition/Sources/TurboAssistant/OTAFlashBridge.swift` | Swift 模型状态、导入、预检、授权和回读桥接 | 1-302 |
| `official-addon/ios130-edition/Sources/TurboAssistant/ExperimentalOTA586Screen.swift` | 实验页面、风险提示、操作入口和恢复提示 | 5-170 |
| `official-addon/ios130-edition/Integration/OTAFlashModelFixture.swift` | 无设备、无文件系统、无网络的模型夹具 | 4-73 |

离线测试和模型夹具只能验证包审计、门禁状态机及异常处理。它们不能把 `runtimeValidated=false` 升级为真机成功，也不能证明眼镜 NAND 空间已经读取或足够。

## 6. 发布历史与一般发布边界

本节将 Git 标签、发布说明和当前工作树分开记录。`tag/release` 表示仓库历史中可定位的交付证据，`HEAD` 表示受控分支上的最新合并结果，`worktree-only` 表示当前未提交文件，不能当作已发布能力。

| 日期 | 版本或标签 | 受控状态 | OTA/UI 证据 | 发布判断 |
| --- | --- | --- | --- | --- |
| 2026-09-12 | `v2.0.0-research`，`310629d49e96ad12e0523698c9b6971c61a2c551` | tag/release | `official-addon/`、`RELEASE_V2.md`，19 Foundation + 13 Node tests，iOS 1.0.2/build 67 | 首个可辨识的 ios-v2 V2 研究源，不是 IPA 或 GA |
| 2026-09-18 | `rayneo-ios-1.0.5-201`，`e8bf6faf6bae6be547cce42cd66d1b943f8eebaa` | tag/release | 1.0.5/Build201 原厂输入归档 | 版本适配归档 |
| 2026-10-15 | `rayneo-ios-1.0.6-218`，`0aefa1263dfd3c10841df74c5ffc9f39208cf137` | tag/release | 1.0.6 原厂输入和严格打包固定项 | 版本输入归档 |
| 2026-10-19 | `ios107-app107-20261019`，`e46b31940ea4079f43f7ccb11dc4c258d06bad03` | tag/release | iOS 1.0.7/Build230 兼容源码 | 兼容源码发布 |
| 2026-10-19 | `ios107-app107-ota-20261019`，`b4d53fef0612edbabb1ced64d22284326676a491` | tag/release | TMG2 OTA，`RELEASE.md` 记录 iPhone 17 Pro Max 实刷 | 最新有实刷证据的实验预发布，仍不是 GA |
| 2026-10-19 | `rayneo-ios-1.0.7-230`，`f57cc82d0c810435653b684fbdd8c07c533a012f` | tag/release | 1.0.7 原厂输入归档补充 | 配套输入归档 |
| 2026-09-25 至 2026-10-19 | `firmware-strix-1.0.4.12-tfp1-focus04`、`navs3-tmg2-20261019` | tag/release | FOCUS-04 与 NAVS3/TMG2 实验线 | README 明确为实验路线，不是稳定版 |
| 2026-11-10 | `strix-10611-tmig2-video-r1` | tag/release | 1.0.21 研究输入和视频固件 | 研究发布，不等于 ios-v2 GA |
| 2026-11-28 | `strix-10715-crown2`，`884371d` | tag/release | iOS 1.0.30/523 研究输入，`1.0.7.15` 离线固件 | 固件研究基线 |
| 2026-12-14 | `ios-v2` HEAD `5733237fe4b0c6cc7e5a7422f1f5c5b7f1bd369d` | 受控 HEAD | 1.1.1/586 主交付，1.0.30/523 兼容，前置提交 `7c943a5` 与 `5332c92` | 最新开发集成，需重签且实机待验收 |

### 6.1 结论

- 仓库没有 `stable`、`GA` 或 `general-release` 的 ios-v2 标签和文档证据。
- `1.0.7/230 APP107 OTA` 是最新有实刷证据的实验预发布，也可以称为一般可用候选，但不能称为正式 GA。
- `1.1.1/586` 是当前受控 HEAD 所指向的最新开发集成。当前工作树新增的 586 OTA 源码、测试和 SwiftUI 页面仍是 `worktree-only`，不能改写发布结论。
- `official-addon/ios107-edition/RELEASE.md` 明确写出非官方高风险实验预发布，不保证稳定、回滚或救砖。该边界优先于页面上的一键操作文案。

```mermaid
flowchart LR
  R1[2026-09-12 v2.0.0-research<br/>首个 V2 研究源] --> R2[1.0.5 / Build201<br/>版本适配归档]
  R2 --> R3[1.0.6 / Build218<br/>原厂输入归档]
  R3 --> R4[1.0.7 / Build230<br/>兼容源码]
  R4 --> R5[TMG2 OTA<br/>2026-10-19 实刷证据]
  R5 --> R6[1.0.30 / 523<br/>CROWN2 研究基线]
  R6 --> R7[1.1.1 / 586<br/>2026-12-14 开发集成]
  R5 -. 最新有实刷证据 .-> Candidate[实验预发布候选]
  R7 -. 尚无实机验收与 GA 标签 .-> Dev[最新开发集成]
```

## 7. 页面 UI 设计演进

### 7.1 1.0.7 研究实验页

1.0.7 的 UI 是官方 Flutter 页面之上的多个 UIKit 研究页和导航适配器。`ExperimentalOTAUI.m` 使用 `TIOExperimentalOTAPage:UITableViewController<UIDocumentPickerDelegate>`，页面标题为 `TMG2 · 可选排数菜单 · 一键升级`。页面分为本地包、改动与安装范围、官方升级流程、手机解压目录与只读复核四个 section。

关键交互由 `TIOOTAAutoRunStart`、`TIOBeginExperimentalOTAPreparation`、`TIOOTAFlashAuthorize`、`TIOOTAFlashCancel`、`TIOOTAFlashSendProbe`、`TIOOTAFlashRelease` 驱动。用户完成手机侧准备后仍需回官方页面点开始安装。`experimental-ota-import`、`experimental-ota-status`、`experimental-ota-one-click`、`experimental-ota-prepare-only`、`experimental-ota-cancel`、`experimental-ota-authorize-tdo1`、`experimental-ota-manual-probe` 和 `experimental-ota-manual-release` 是可自动化定位的控件标识。

同一代的其他页面也保持实验室工具形态。`AppUI.m` 提供我的应用、应用广场和开发指南三段 tab。`DashboardPhone.m` 显示 `开发者仪表盘 · TDC1`，等待眼镜回执，并提供移除测试卡和已刷入固件确认。`DisplayPhoneUI.m` 显示 `灵活显示 · PHONE 06`，分为连接与能力、手机绘图、测试与退出、低延迟实验。`EditorUI.m` 以组件属性、网格和 action sheet 编辑草稿。`NavigationUI.m` 通过 `canStartSubtitle`、字幕启动确认、其他显示通道互斥、路线就绪、偏航重算和到达后清理管理导航。

### 7.2 受控 HEAD 的 Turbo 工作台

受控 HEAD 的 `Entry523.m:54-58` 保留官方 Flutter root 与 delegate，在右下角叠加 Turbo capsule 入口。`Module.swift:94` 的 `menuController()` 返回 `UIHostingController(rootView: MenuScreen(...))`。`MenuScreen` 在 `Module.swift:174,177,180,184` 通过 `NavigationLink` 进入 AA 工作台、Cortrix 知识库与模型、SCADA 监控、问答与语音指令，`Module.swift:190` 设置根标题 `Turbo IO`。这说明 Turbo 是 Flutter 宿主上的原生 overlay，未替换官方 root。

受控 HEAD 的页面重点如下。

| 页面 | 结构 | 状态与交互 | 证据 |
| --- | --- | --- | --- |
| AA 工作台 | SwiftUI `Form` | 登录、钥匙串读取、目标管理、调度、派发、状态历史、语音派发和镜片卡片，解除保护需要电脑侧确认和 destructive dialog | `AAWorkbenchScreen.swift` |
| 模型与知识库 | SwiftUI `Form` | 自由模型、Cortrix MCP、地址、模型 ID/key、thinking、namespace、读取/保存/测试 | `Module.swift:238-288` |
| FPS-SCADA 监控 | SwiftUI `Form` | ESP32-C3/BMP280 扫描、温压计数、近距有效性、三样本进度、字幕清除和 10 秒/30 秒生命周期 | `SensorScreen.swift` |
| 问答与语音指令 | SwiftUI 页面 | 普通问答、AA、有问必答、输入、发送/取消、ProgressView、显示到镜片、清除回答 | `Module.swift:196-228` |

### 7.3 586 OTA 页面状态

`OTAFlashBridge.swift` 和 `ExperimentalOTA586Screen.swift` 位于当前工作树新增文件。它们不能代表 HEAD 的一般发布页面，但可以作为最新设计候选分析。`OTAFlashModel` 每秒调用 `snapshot()`，从 native status 计算 `canImport`、`canPrepare`、`canPreflight`、`canAuthorize`。`select(Result<URL,Error>)` 调 `TIOOTA586Import`，`prepareDownload()` 调 `TIOOTA586PrepareIfCurrent`，`preflight()` 发送 `[1,2,11]`，`readBack()` 发送 `[1,11]`，`authorize(_:for:)` 调 `TIOOTA586Authorize`，`cancel()` 调 `TIOOTA586Cancel`。`retainForOfficialPage` 和 `leavePage(active:)` 管理跨官方页面交接。

`OTA586FlashSection` 将候选 ZIP、预检版本、host/feed/transport/自动更新、设备、电量、阶段和恢复步骤集中在同一页面。相较于 1.0.7 的多个 UIAlert 和手工跳转，它是状态驱动的单页门控设计。这是基于工作树源码的设计判断，不是已发布 UI 的事实。

```mermaid
flowchart TB
  subgraph U107[1.0.7 研究实验 UI]
    Flutter107[官方 Flutter root/delegate]
    Tabs[AppUI 三段 tab]
    OTA107[ExperimentalOTAUI<br/>UITableViewController]
    Alert107[UIAlert 二次确认与状态 label]
    Manual[返回官方页手动开始安装]
    Flutter107 --> Tabs
    Tabs --> OTA107
    OTA107 --> Alert107 --> Manual
  end
  subgraph U586[586 工作台设计候选]
    Flutter586[官方 Flutter root/delegate]
    Capsule[Entry523 Turbo capsule overlay]
    Menu[MenuScreen<br/>NavigationStack/List]
    Forms[AA / Cortrix / SCADA / 问答<br/>SwiftUI Form 与状态模型]
    OTA586[OTA586FlashSection<br/>worktree-only]
    Flutter586 --> Capsule --> Menu --> Forms
    Forms --> OTA586
  end
  U107 -. 演进 .-> U586
```
## 8. 核心代码、架构和刷写链路函数对比

| 责任 | 1.0.7 TMG2 实验线 | 586 工作树门禁线 | 逻辑差异 |
| --- | --- | --- | --- |
| 候选包识别 | `TIOCheckExperimentalOTA`、`TIOReadExperimentalOTA` | `TIOOTA586Check`、`TIOOTA586Read`、`TIOOTA586Import` | 两者都先做固定摘要校验。586 增加 O_NOFOLLOW、普通文件、临时文件、fsync、受保护属性和原子硬链接落盘 |
| 解压目录审计 | `TIOCheckExperimentalOTADirectory`，`PayloadPins` 固定 16 项 | `TIOOTA586CheckPayloadsDirectory`、`PayloadPins` 固定 24 项、`ReadMember`、`DirectoryStable` | 586 由 16 项升级为 24 项，并将 manifest 23 行、inode、mtime、nlink 和 TOCTOU 复核纳入门禁 |
| 本机更新源 | 1.0.7 的 OTA Feed/Host 研究实现 | `TIOOTA586Feed.startOnPort:error:`、`armArchive:lifetime:error:`、`checkHealth`、`stop`、`TIOOTA586FeedStatus`、`TIOOTA586BeginFeedPreparation`、`TIOOTA586PrepareIfCurrent` | 586 固定 loopback 127.0.0.1，查询条件精确绑定 package、glasses、device 和 version，授权源有 900 秒生命周期 |
| 帧解析 | 旧线由 `ExperimentalOTAFlash` 处理官方升级流程 | `TIOOTA586DecodeFrame`、`TIOOTA586EncodeFrame` | 586 固定 wire version 1，拒绝未知或重复 tag，限制帧 65536 字节、分片 51200 字节 |
| 发送入口 | `TIOOTAFlashSendProbe` 与官方页手动开始安装 | `TIOOTA586ObserveCall` 只接收 `rayneonet_sendMessage`，business-9 非空 OTA 帧交给 gate | 586 不模拟官方发送器，插件成为宿主发送入口的逐字节观察门禁 |
| 预检 | 手动 probe、状态 label 和 UIAlert | `TIOOTA586SendProbe`、`GoodReply`、`Ready`、`Requirements`，预检 `[1,2,11]` | 586 把版本、电量、空闲、设备一致性和时效合并为可授权条件 |
| 授权 | `TIOOTAFlashAuthorize`、TD01 授权提示 | `TIOOTA586Authorize`、`SameConfirmation`、`adoptCheckedGate` | 586 将候选、设备、准备代数和探针代数绑定，并在锁内二次复核候选与目录 |
| 传输状态 | `TIOOTAFlashCancel`、`TIOOTAFlashRelease` | `TIOOTA586Gate`、`prepareDirectory:device:uptime:error:`、`check:device:uptime:receipt:`、`MarkTransfer` | 586 使用 stage 0/1/2/3/4，写入 0600 `transfer.pending`，失配和未知结果进入 uncertain，禁止继续发送 |
| 回读 | 手动 release 和状态确认 | `TIOOTA586ObserveEvent`、`TIOOTA586FreshBoot`、`TIOOTA586RecoveryAllowed`、`releaseDevice:uptime:error:` | 586 强制断连后同设备重连，要求版本、验证状态、空闲以及 business-15 双卡配置能力 |
| Swift 桥接 | 1.0.7 以 UIKit action 直接驱动 native C/ObjC | `OTAFlashModel.snapshot`、`select`、`prepareDownload`、`preflight`、`readBack`、`authorize`、`cancel` | 586 将 native gate 状态映射为 SwiftUI 能力矩阵，减少页面自行解释门禁的空间 |

### 8.1 586 函数链的关键条件

```mermaid
flowchart TD
  A[OTAFlashModel.select] --> B[TIOOTA586Import]
  B --> C[TIOOTA586Check<br/>固定 size + SHA]
  C --> D[TIOOTA586CheckPayloadsDirectory<br/>24 项 + manifest 23 行]
  D --> E[TIOOTA586BeginFeedPreparation<br/>127.0.0.1 loopback]
  E --> F[OTAFlashModel.prepareDownload]
  F --> G[TIOOTA586PrepareIfCurrent]
  G --> H["TIOOTA586SendProbe<br/>[1,2,11]"]
  H --> I[GoodReply + Ready]
  I --> J[Requirements<br/>Protected + Feed + auto-update off]
  J --> K[TIOOTA586Authorize<br/>SameConfirmation]
  K --> L[TIOOTA586ObserveCall<br/>rayneonet_sendMessage]
  L --> M[TIOOTA586Gate.check<br/>逐字段/逐字节]
  M --> N{receipt / disconnect}
  N -->|通过| O[transfer complete]
  N -->|失配或未知| P[uncertain<br/>停止后续发送]
  O --> Q[clientReady 重连]
  Q --> R[TIOOTA586ObserveEvent<br/>version + idle + Result]
  R --> S[TIOOTA586RecoveryAllowed<br/>等待 60s + 连接 2s]
  S --> T[releaseDevice<br/>business-15 + 删除 pending marker]
```

### 8.2 586 状态机与停止条件

```mermaid
stateDiagram-v2
  [*] --> empty
  empty --> reading: select / import
  reading --> verified: size + SHA + directory report
  reading --> needsReadback: invalid archive or unresolved
  verified --> checking: prepareDownload + preflight
  checking --> armed: Requirements + authorize
  checking --> needsReadback: host/feed/probe expired
  armed --> sending: business-9 type-4 accepted
  sending --> sending: type-5/6/7 exact match
  sending --> needsReadback: receipt failure / disconnect / mismatch
  sending --> complete: all payload bytes covered
  complete --> needsReadback: disconnect + clientReady
  needsReadback --> complete: type-1/type-11 + business-15 pass
  needsReadback --> needsReadback: unresolved journal or failed readback
  complete --> [*]: releaseDevice
```

### 8.3 端到端时序

```mermaid
sequenceDiagram
  actor User as 用户
  participant UI as OTAFlashModel / OTA586FlashSection
  participant Archive as ExperimentalOTA586
  participant Feed as ExperimentalOTAFeed586
  participant Gate as ExperimentalOTAFlash586
  participant Host as 官方 586 宿主
  participant Glasses as 眼镜
  User->>UI: 选择候选 ZIP
  UI->>Archive: TIOOTA586Import(url)
  Archive->>Archive: TIOOTA586Check + CheckPayloadsDirectory
  UI->>Feed: TIOOTA586BeginFeedPreparation / TIOOTA586PrepareIfCurrent
  UI->>Host: TIOOTA586SendProbe([1,2,11])
  Host-->>Gate: type-1 / type-2 / type-11 probe receipts
  Gate-->>UI: Ready + Requirements
  User->>UI: 输入一次性授权词
  UI->>Gate: TIOOTA586Authorize
  Gate->>Gate: SameConfirmation + adoptCheckedGate
  Host->>Gate: rayneonet_sendMessage(business-9, frame)
  Gate->>Gate: DecodeFrame + check + byte-exact gate
  Gate-->>Host: allow / reject with receipt observation
  Host->>Glasses: 官方 business-9 传输
  Glasses-->>Host: 传输回执与断连
  Host-->>Gate: clientReady after reconnect
  UI->>Host: TIOOTA586SendProbe([1,11])
  Host-->>Gate: version / idle / Result readback
  UI->>Gate: TIOOTA586RecoveryAllowed
  Gate->>Host: business-15 dual-card recovery check
  Gate-->>UI: releaseDevice or keep pending protection
```

## 9. 证据等级与复核清单

| 结论 | 证据等级 | 复核方式 |
| --- | --- | --- |
| v2.0.0-research 是首个可辨识 V2 研究源 | tag、commit、`RELEASE_V2.md` | `git show 310629d49e96ad12e0523698c9b6971c61a2c551` |
| 1.0.7/TMG2 有真实刷写记录 | release 文档 + 指定设备记录 | 阅读 `official-addon/ios107-edition/RELEASE.md`，不外推到全部机型 |
| 1.1.1/586 是最新开发集成 | HEAD、提交和 README | `git show 5733237`、`git show 7c943a5` |
| 586 SwiftUI OTA 页面已一般发布 | 不成立 | 文件是当前 worktree 新增，HEAD 的 `Module.swift` 未引用 OTA586 |
| 仓库已有 ios-v2 GA | 不成立 | 未找到 stable、GA、general-release 标签或验收说明 |
| 586 真机写入成功 | 不成立 | `OTA.md` 与 feed 状态保持 `runtimeValidated=false` |

### 9.1 交付前检查

- 发布史引用必须保留 tag、commit、日期和状态，不把实验预发布改写为 GA。
- 代码图中的 `TIOOTA586*` 函数来自当前工作树时，图注必须保留 `worktree-only`。
- 任何容量结论必须区分手机 ZIP 大小、type-3 固定 `OtaSize` 和眼镜真实 `freeBytes`。当前没有可用空间回执。
- 任何真机成功结论必须重新获得官方宿主回执、同设备重连、版本/空闲回读和 business-15 恢复证据。

## 10. 文件索引补充

| 文件 | 本文用途 | 发布状态 |
| --- | --- | --- |
| `official-addon/docs/RELEASE_V2.md` | 首个 V2 研究源说明 | 历史受控文件 |
| `official-addon/ios107-edition/RELEASE.md` | 1.0.7/TMG2 实刷和风险边界 | 历史受控文件 |
| `official-addon/ios107-edition/ExperimentalOTAUI.m` | 1.0.7 UIKit OTA 页和手工交互 | 历史受控文件 |
| `official-addon/ios130-edition/Sources/TurboAssistant/Module.swift` | HEAD Turbo overlay 和 SwiftUI 菜单 | HEAD 受控文件 |
| `official-addon/ios130-edition/Embedded/ExperimentalOTA586.m` | 586 候选导入和固定摘要 | 当前工作树新增 |
| `official-addon/ios130-edition/Embedded/ExperimentalOTAFeed586.m` | 586 loopback 更新源 | 当前工作树新增 |
| `official-addon/ios130-edition/Embedded/ExperimentalOTAFlash586.m` | 586 business-9 gate 和回读释放 | 当前工作树新增 |
| `official-addon/ios130-edition/Sources/TurboAssistant/OTAFlashBridge.swift` | 586 Swift 状态桥 | 当前工作树新增 |
| `official-addon/ios130-edition/Sources/TurboAssistant/ExperimentalOTA586Screen.swift` | 586 SwiftUI 页面候选 | 当前工作树新增 |

本文没有把当前工作树文件视为已发布代码，也没有把离线测试、页面文案或候选 ZIP 校验解释为真机写入成功。
