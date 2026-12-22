# Cheater IO · iOS 609 与 T10822

## 从 609 原包开始

在本目录使用 macOS、Xcode 和 Python 3.9 以上版本。默认输入是 `~/Downloads/雷鸟 AI 眼镜_1.1.5.ipa`，也可传入同一文件的其他路径。`--host-only` 只需要 [609 审计配置](../../official-apps/ios/1.1.5/audit.json)、[原包校验器](verify_input.py)、[预检入口](preflight609.py) 和 [Swift 检查模块](Integration/Host609.swift)。

```bash
python3 -B preflight609.py --host-only
```

入口使用同一份临时副本验证 IPA、Runner 和 App.framework，再读取主程序与 RayneoNet 的 Info.plist，最后执行 `codesign --verify --strict --deep`。Swift 模块在 Mac 上只读解析文件，不加载应用代码。iOS 端可在有源码的宿主内调用 `try Host609.inspect(Bundle.main.bundleURL)` 核对声明。该方法不检查签名，也不主动连接蓝牙。

### 加入固件、设备或离线日志

省略 `--host-only` 会同时核对 [T10822 目录](../../firmware-research/strix-public-ip-xodkhtig/) 中的两份归档，需保留 `stock/` 和 `candidate/`。归档包含 24 个条目，其中 23 个为可校验载荷；候选仅改变 `nuttx_ap.bin`。`--card` 只记录输入，不据此声称元数据匹配。

```bash
export IPA="$HOME/Downloads/雷鸟 AI 眼镜_1.1.5.ipa"
python3 -B preflight609.py "$IPA"
IOS609_TEST_IPA="$IPA" python3 -B test_preflight609.py -v
```

测试需 Node.js 22 以上版本。`--replay` 接收 [trace()](test_preflight609.py) 格式的模拟事件数组。`device` 为设备匿名代号，`ms` 和 `queryMs` 使用同一毫秒时间轴。`offline_sequence_matches` 只表示事件顺序满足模拟判据。

以下两种来源互斥。`--usb` 要求已配对的 iPhone 和 `pymobiledevice3`，实测版本为 11.78.1。设置 `UDID` 为手机硬件标识。`--log` 读取 `LOG609` 指向的单个 UTF-8 导出日志，最大 5 MB，只生成 `offlineObservation`。

```bash
python3 -B preflight609.py --usb "${UDID:?}"
python3 -B preflight609.py --host-only --log "${LOG609:?}"
```

原厂输入使用 `com.rayneo.venus.pub` 校验 IPA 和外设协议。主应用统一使用 `com.duriea.CheaterIO`，与 [打包器](package.mjs) 的 `researchID` 一致。`Host609.inspect` 和 USB 模式按 `projectBundleID` 精确匹配主应用，原厂应用及扩展均不能代替主应用。版本、构建号或可执行文件名不符时停止读取。若系统允许读取应用容器，检查最新两个日期目录中的三份新日志。`current609Observation` 要求硬件和安装元数据匹配，设备回包与更新检查成功且时间在 15 秒内。日志时间按手机和电脑的本地时钟比对。`01.01.05.0609` 和成功原因 `ok` 暂按模拟格式解析，尚无 609 真机样本。

| 退出码 | 含义 |
| --- | --- |
| 0 | 所选检查通过，未授予安装许可 |
| 2 | 输入或工具错误、缺少指定证据、回放不匹配。优先于签名退出码 |
| 3 | 其他所选检查通过，原包签名未通过 |

### 2026-12-22 T10822 归档核对

T10822 候选归档 SHA-256 为 `33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1`，24 个条目、23 个载荷相对 stock 仅改变 `nuttx_ap.bin`（`cef861f8d24746f9173618c2c98ca1549db35d20145fe0c7ad36dd7c33958bde`）。stock 原厂归档若因文件系统抖动不可读，预检会接受由同一 23 个未变载荷和已验证 stock AP 重建的 stock 归档。

### 2026-12-22 实测

指定 IPA 符合固定摘要，声明支持 iPhone、arm64、iOS 16.0、蓝牙中心和外设后台模式，内置 RayneoNet 1.4.11。`codesign` 返回 `invalid signature`。iPhone 14 Plus（iOS 27.2.1）满足硬件要求，配对服务未返回项目主应用。此次无 609 眼镜回读，未确认固件启动、镜片显示或故障回滚。

本工具不安装、卸载、刷写或清除传输记录。`runtimeValidated`、`recoveryVerified` 和 `authorizedForInstall` 均保持 `false`。以下内容仅适用于历史版本。

## 586 当前范围

在 1.1.1（586）研究版中打开 **Turbo → Turbo IO → OTA 实验固件刷写**。普通版与 523 不显示该入口。导入 ZIP 后在本地核对大小和完整 SHA-256。原厂和 R2 保留通过校验的文件字节，R3 仅保留版本标记。不会向服务器上传文件，不会自动下载、改变系统更新设置、写入眼镜或修改官方缓存。

默认构建（不带 `CHEATER_BUILD_OTA586=1`）未绑定真机安装驱动，设备写入保持锁定。`CHEATER_BUILD_OTA586=1` 实验构建加入 T10813-CROWN2-R2 底座的 business-9 通道适配（见下节），仍只在本机验证过的候选 ZIP 上放行。

## 离线核验

1. 从系统文件选择器选择已下载到本机的 ZIP。按照归档字节数与完整 SHA-256 双重匹配，未知文件和同名重封装包会被拒绝。
2. 如需复查解压结果，选择本机完整解压目录。逐项检查文件名、实际大小、SHA-256 和普通文件类型，拒绝多余文件、缺项及符号链接。该项验证选中的目录，不能证明宿主最终写出的内容。
3. 支持下表四份固定归档。原厂包只用于比对，R2 是不含新增看板数据桥的实验基线。两份 R3 候选仅供本机核对，选择后隐藏设备预检和安装入口。

| 固定归档 | 字节数 | SHA-256 |
| --- | ---: | --- |
| T10813-CROWN2-R2 实验基线 | 11379489 | `61caa1ba296079c35a6244429dd6bfaacd531b5b3f6767fad451313368bacbf0` |
| Strix OS 1.0.8.13 原厂 | 11344686 | `a5ec3bfdae446fdb7bdcdae1c1def7e13c3b76e903258297c02e8510741dccce` |
| T10813-CROWN-R3-layout1 只读候选 | 11382975 | `3d6343ac75b41834ee969cdfeb550988789cc5e19b256d1caac71f0937d25dec` |
| CROWN-R3-ececwxwv 只读候选 | 10673552 | `3096f64ffc1593861e7e35f21bc3a6ce2d7fb100660e15cef8afda9591a38e27` |

原厂及 R2 来自本仓库 `android` 固定提交 `8dd237b8cc27d98eb666fb8c2ca0845291fca899`。R3-layout1 对应经本地重复构建的模板核验版。前三份归档均含清单和 23 个载荷，仅清单与 AP 的内容不同。CROWN-R3-ececwxwv 含清单和 19 个载荷，来自上游 T10715-CROWN2 底座；其本地 ZIP 文件名中的 T10813 不是设备型号或跨版本兼容证明。

两份 R3 均作为 `OTALocalArchive` 只读类型识别，不能转换为 `OTAPackage`，不会生成设备预检、安装或重连记录。重新选择 ZIP 时清空旧结果。目录核对仅针对当前 ZIP，目录错误会撤回目录通过标记。手机上的版本识别无法证明眼镜已经安装该版本。

## 适配和验收边界

`OTAInstaller` 是项目内定义的协议。测试实现仅编入测试目标。将来适配器需提供同一台设备的实时标识、底座、候选摘要、电量、连接与空闲状态、自动更新状态。必须确认设备型号和 586 官方接口匹配，保留系统签名、回滚和电量检查，并核实实际传输数据。

已实现的流程会在预检及提交时检查设备，要求电量至少 50%、自动更新已关闭且设备空闲。授权限时 120 秒，离开预检页面或退后台会撤销尚未使用的授权。传输前记录待核对设备，不保存口令或传输包。传输达到 100% 后仍需同一设备重新连接、目标匹配、安装确认及空闲状态，结果未知时拒绝重复开始。真机操作可能造成设备损坏，不能保证回滚。

## 2026-12-16 有线开发者模式验证

iPhone 14 Plus 使用 1.1.1（586）研究版。16:12:52 和 16:12:54 的官方查询回执包含 `Strix OS 1.0.8.13` 和 `01.00.08.0013`，并报告 `idle`、`confirmed=true`。原始状态码 `4294967295` 保留为未解释值。检查结果为 `checkSucceeded=true`、`hasUpdate=false`。该记录反映 2026-12-16 当时的查询，不能证明当前眼镜的 AP 与归档逐字节一致，也不能据此推断当时已有候选获准安装。本轮用户已授权刷写，因写入适配与恢复尚未核实，目前尚未安装本轮候选。

0.3.3+8 已经部署到真实手机。16:17:31 实体镜片显示 FPS-Agent工作台和 SCADA 前台模拟。前台显示无需改动眼镜固件。原生看板实验需要满足以下独立条件。

- 原 R2 没有 `cheater_cards_v2`。R3-layout1 的独立审计只覆盖本地归档，不证明设备启动或恢复。
- 586 仍需实际的看板发送器和设备回执。单独刷入固件不会自动使手机数据同步到首页。
- 官方只读版本查询不提供自定义 ZIP 写入授权。没有可用写入适配器时维持锁定。

## T10813 通道适配（实验构建）

`CHEATER_BUILD_OTA586=1 bash build.sh` 将实验插件和头文件发布到 `build/ota586/`。实验界面依赖原生桥接，只支持完整插件。普通构建仍输出到 `build/`，并提供独立业务库。每次构建使用独立临时目录，失败会保留上次成功产物，请以退出码确认本次结果。

- 传输原则与旧 APP107 相同：官方宿主的固件服务自行驱动全部 business-9 帧（版本/电量/空闲查询、OtaSize 声明、开始、版本与清单推送、51200 字节分片、安装阶段切换）。插件只做四件事：本机回环更新源（127.0.0.1:18794）、`rayneonet_sendMessage` 出站逐字节校验（gate）、授权窗口放行、探针与重连回读。
- 钉定候选：`T10813-CROWN-R3-layout1`（11382975 字节，SHA `3d6343ac…`，24 载荷、清单 23 行）。gate 只放行精确 `OtaSize=11382975`、目标 `OtaVersion="Strix OS 1.0.8.13"` 的版本帧、与载荷新哈希一致的清单帧和逐字节匹配的分片帧；任何失配进入终局失败并停止传输。
- 预检与授权：business-9 捕获设备号 15 秒内回答版本/电量/空闲三探针（电量≥50、已确认、空闲、支持 files 包型），授权还要求自动更新偏好全部为 false、宿主为 1.1.1（586）且 Runner UUID 匹配、授权窗口 120 秒、导入目录 15 分钟有效。回读要求同一设备断连重连、60 秒冷却后目标版本+已确认+空闲同时成立才允许释放。
- 官方查询接管：实验 IPA 用 dart 字符串哈希保持算法把 `App.framework/App` 中两条 `signApi/gray/upgrade` 路由改写为 `http://127.0.0.1:18794/g/…`（偏移 65889952/50597376，共 78 字节，指令与对象头不动），宿主因此访问本地更新源。
- 门禁离线回归：`python3 test_ota586.py`（默认 `--firmware artifacts/CheaterIO-586-R3.7-candidate/offline-review/T10813-CROWN-R3-layout1-lab.zip`，原厂 ZIP 取自 android 提交的 git blob `c38e1045…`）。覆盖目录校验、全部帧类型放行/拒绝、过期、断连重连回读、全分片逐字节与篡改拒绝、发送方法拦截。
打包实验版时运行 `node package-ota586.mjs "$IPA" build/ota586/TurboIOPrivateAddon.dylib "$OUT"`，输出路径须以 `.ipa` 结尾。打包器以同一份私有快照检查和嵌入插件，回读最终归档并生成同名 `.report.json`。两个文件均为 0600。若发布被中断，请保留原文件，用新名称重试。交付前请核对两个文件都在，且 IPA 的 SHA-256 与报告一致。测试包未签名。

边界：以上全部为本机静态与离线测试证据；`runtimeValidated: false`。T10813 原厂底座与设备当前 `01.00.08.0013` 同底座升级，恢复路径沿用 T10813 原厂包（同目录 stock ZIP），同版本覆盖与无法启动场景仍未验证。刷写仍需实验 IPA 重签后由用户在设备上主动执行，自动更新偏好保持关闭。

## 回归测试

在本目录执行 `swift test`。额外设置 `CHEATER_OTA_LAB`、`CHEATER_OTA_STOCK` 为两份 ZIP 的绝对路径，并设置 `CHEATER_OTA_FOLDER` 为实验包解压目录，可运行 macOS 真实归档测试。该测试仅向内存中的测试驱动发送数据，覆盖错设备、超时、未知结果、进程重建、禁止重复提交和重连核对。

额外提供 `CHEATER_OTA_R3` 和 `CHEATER_OTA_R3_FOLDER` 两个绝对路径可启用真实 R3 归档测试。测试调用原始安装类型与模拟驱动，验证其无法接收 R3。

设置 `CHEATER_OTA_ECEC` 为当前 20 成员候选 ZIP 的绝对路径，再运行 `swift test --filter ExperimentalOTATests`，可验证真实候选、解压目录、损坏或多余成员及模拟驱动调用隔离。测试只使用临时目录，不连接眼镜。
设置 `CHEATER_OTA_LAYOUT1` 为旧 R3-layout1 ZIP 的绝对路径可一并验证 24 成员目录和只读隔离。

可在已启动的专用模拟器运行独立校验入口。三个参数依次为 R3 ZIP、完整 R3 目录和完整 R2 目录。此入口不调用蓝牙。

```sh
out=$(mktemp -d)
xcrun --sdk iphonesimulator swiftc -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target "$(uname -m)-apple-ios16.0-simulator" -parse-as-library Sources/TurboAssistant/*.swift Integration/ReviewHost.swift -o "$out/reviewHost"
xcrun simctl spawn "$SIMULATOR_UDID" "$out/reviewHost" "$CHEATER_OTA_R3" "$CHEATER_OTA_R3_FOLDER" "$CHEATER_OTA_FOLDER"
```

对 20 成员候选，第四个参数指定预期 ZIP 摘要；第三个目录应是不同的解压目录，用来验证拒绝路径：

```sh
xcrun simctl spawn "$SIMULATOR_UDID" "$out/reviewHost" "$CHEATER_OTA_ECEC" "$CHEATER_OTA_ECEC_FOLDER" "$CHEATER_OTA_OTHER_FOLDER" 3096f64ffc1593861e7e35f21bc3a6ce2d7fb100660e15cef8afda9591a38e27
```