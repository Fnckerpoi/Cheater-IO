# 609/xodkhtig 兼容主线状态（交接快照）

更新：2026-12-26 晚 · 记录：lead（Cheater-IO 工作区会话）· 性质：只读核查与离线验证，无设备写入

## 主线决策
- 用户已确认：基于现有基础（CROWN-R3 + ios130-609）升级兼容；exyptigy rebase 备选搁置（需 Strix-OS-1.0.7.22-original.zip SHA 2f040d67… 与 OrbStack/Docker）。

## 资产（已验证）
- 候选 T10822-CROWN-R3-lab.zip：11,539,869 B，SHA 33f7d1a9…，与全部固定值一致；从 git 历史 ef5631d 恢复至 ~/Turbo-Inputs/xodkhtig/。
- 真原始包 Strix-OS-1.0.8.22-original.zip：11,501,289 B，SHA 329f8403…（~/Downloads 与 ~/Turbo-Inputs/xodkhtig/）；其 nuttx_ap.bin=d386a285… 与 candidate-manifest.json 记录一致。
- gitblob 变体（20495a63…，11,496,504 B）已改名 …-gitblob-20495a63.zip 避免与真原始包混淆。

## 离线回归面（全绿）
- Python：OTA609_R3_ZIP=候选包后 Modules/OTA 12/12 通过（含 test_pinned_r3_archive 真实归档读取与类型 7 分片字节级重建）。
- 原生：sender/observer/compat 按当前全量 WIP 源码重编后全部通过；build/ota609-observe/ 内 12-24 旧二进制已过期，验收须重编。
- 观察 dylib：build.sh ota609-observe 重建 SHA 766fe1e4… 与记录值逐位一致，构建链可复现。
- HEAD display 组合（TIO_IMAGE_RX_LAB=1 TIO_DISPLAY_PHONE=1 + 本地私有文件）：构建成功，TurboIOPrivateAddon.plist OK；注意该组合产物在 build/image-rx-lab/TurboIOPrivateAddon.dylib（SHA 7ced1e37…），非 build/embedded/。

## 构建面归因（重要）
1. 默认 embedded 编译失败＝既有状态：NavigationUI/NavigationBackground.inc 的 TNV 调用点未随 TIO_DISPLAY_PHONE 门控（HEAD 同病）；README 第 36 行示例调用（TIO_CLASSIC_BINDINGS=1 + com.rayneo.venus.pub）面向旧宿主且同样失败，已过时。
2. WIP display 组合链接失败＝WIP 回归：build.sh 把 PrivateBootstrap.m 移出编译清单（HEAD 计数 1 → WIP 计数 0，numstat +20/-4），而 Addon.m 仍无条件调用 TIOPrivateBootstrapConfig；入库前必须恢复该行。修复已实证（12-26 晚，/tmp 副本，未触碰用户工作区）：恢复该编译行后 display 构建 0 error、TurboIOPrivateAddon.plist OK，dylib SHA 80ae315034d2200ed804f9317b03abbabab33f9b1b12c33d8855c65b44fd0ccd（build/image-rx-lab/）。
3. PrivateBootstrap.m/.h 被 .gitignore 第 26 行（**/*PrivateBootstrap*）排除，属设计内私供文件；干净检出无法构建 embedded 属设计内行为。
4. 609 原生模块全部未跟踪：TIOOTA609SenderCore.{h,m}、TIOOTA609Observer.{h,m}、TIOOTAFrameCodec.h、TIOOTA609Host.m、两份 Tests、ota609_simulated_device.py、official-apps/ios/1.1.5/；WIP 的 build.sh 与 ExperimentalOTAFlash.m 已依赖它们，入库须先 git add，否则干净检出必失败。

## 设备侧
- iPhone 14 Plus（iOS 27.2.1）：connected/available；com.duriea.CheaterIO 未安装（与 12-26 安装被拒记录一致）。设备名称与后缀不入公开仓库，详见会话记录。
- 观察应用安装曾被过期描述文件拒绝（0xe8008011，旧 profile 2026-12-25 过期）。12-26 后续：本机发现当日 11:35 生成的有效开发描述文件（b8b1483f，有效至 2027-01-02，设备位与目标 iPhone 硬件 UDID 一致、含有效证书 E2C72EE7）；已新增 package609-observe.mjs 完成重打包并深度验签（产物 ~/Turbo-Inputs/observer609-build-20261226/Payload/Runner.app，bundle com.duriea.CheaterIO、1.1.5/609、observer dylib 766fe1e4、Runner UUID 保留）。12-27 用户重连设备后 devicectl 安装并启动成功；容器回读观察快照：state=waitingForDevice（眼镜返厂中，符合预期），hostAppFrameworkSHA256 与审计 8b59a005… 一致、candidateSHA256 与 T10822 钉值 33f7d1a9… 一致，transferSent=false、authorizedForInstall=false、blockedCalls=0。快照存于 docs/ota609/sessions/stage4-20261227-observer/。
- 眼镜返厂中：版本/电量/空闲/候选容量四项设备回执无法闭环，待返回。

## 分支分歧（Cheater-IO feat/ios609-from-523 ↔ 本工作区 WIP）
- Compatibility/609：.m 完全一致；.h 仅 nullability 注解差异（API 面相同）。
- ExperimentalOTAFlash.m：本工作区为内联帧解码器；WIP 改为共享 TIOOTADecodeFrame（依赖 Modules/OTA/TIOOTAFrameCodec.h）。两版不可混用：旧版所在分支无 Modules/OTA 头文件。
- 合并/对齐属 git 拓扑决策，未单方面执行。
