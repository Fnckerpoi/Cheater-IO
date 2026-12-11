# Android 523 实验固件 OTA 维护说明

雷鸟 AI 1.0.30（523）的普通扩展包可导入和核验已登记的实验固件 ZIP。专用包还可以在本机提供下载、核对原厂准备目录并申请单次安装授权。眼镜端的安装和重启由原厂更新器负责。[宿主版本与构建](<HOST_UPGRADE_MAINTENANCE.md>)

## 架构依据

523 沿用 GUARD-07 的职责分工。扩展识别候选、校验更新器准备好的文件并发放单次授权。更新器负责发现候选、下载解包、查询空间及发起安装，眼镜请求分片并执行安装。历史参考宿主是 201，523 的更新器接入需要独立验收。当前 523 的本机供包地址由用户显式打开，可用来验收归档下载。[GUARD-07 架构与调用链](<../../docs/android-host/TURBO_GUARD07_OTA_ARCHITECTURE.md#L19>) · [GUARD-07 时序图](<../../.archify/sequence-turbo-guard07-ota-20261205-213300/turbo-guard07-ota.html>)

## 从原样 ZIP 到单次安装

1. 在「Cheater IO → 实验固件升级 → 选择实验固件」选中候选。点「导入所选候选的 ZIP」选择完整归档。文件选择器允许任意文件名，按整包及成员识别候选。应用为每个候选单独保存一份有效归档。已有原发布文件名的 ZIP 放在手机「下载」中时，也可以直接准备。[归档识别与保存](<../src/com/turboio/addon/ota/Crown2Release.java>)
2. 点「仅准备本机下载（15 分钟）」。扩展按应用固件目录、公共下载目录的顺序查找，兼容发布文件名和旧版候选代号文件名。只有长度和整包摘要都匹配当前候选才选中该文件，随后校验清单与载荷。核验原样 ZIP、清单和所有载荷后，点「查看本机下载地址」可查看或复制地址，用同一手机的下载客户端读取。支持完整 GET 和字节范围读取。到期、切换候选、重新准备或手动关闭会使旧地址失效。准备下载时安装授权为零。[前台供包](<../src/com/turboio/addon/ota/OfficialOtaBridge.java>) · [下载服务](<../src/com/turboio/addon/ota/OfficialOtaFeed.java>)
3. 连接一副眼镜，选「一键核验并授权升级」，在确认框核对候选。该入口也会先准备所选归档。具备对应设备回读依据时，扩展核对原厂更新器实际解开的全部文件，再向同一副眼镜查询版本、电量和空闲状态。电量至少 50%，回执在两分钟内有效。三项回执通过后，扩展后台重新读取并冻结原厂准备目录，再确认同一眼镜、前台服务和回执仍有效，发放 15 分钟单次授权。原厂在「眼镜设置 → 关于本机 → Strix OS 版本 → 软件更新」发起安装，开始前还要检查可用空间。切换到另一副眼镜须重新确认。[授权与设备回执](<../src/com/turboio/addon/ota/OfficialOtaGate.java>)
4. 「核验本机 ZIP 和原厂目录」只读取手机文件。「只读预检」还查询已连接的眼镜。目录缺失、重复或不匹配时，安装保持锁定，已准备的归档仍可在有效期内下载。离开宿主前台会撤销尚未使用的安装授权。[目录与成员校验](<../src/com/turboio/addon/ota/OtaPackage.java>)

## 基座与实现依据

| 眼镜固件系列 | 来源与运行证据 |
| --- | --- |
| 1.0.4.x | Turbo 的 Android 1.0.4（195）是手机宿主版本。首版 Android OTA 实测记在 1.0.5（201）GUARD-07，使用 10412 的 TAP1-TEST-01，用户确认成功，日志记录 279 片。[宿主初稿](https://github.com/Turbo1123/Turbo-IO/blob/4ad8514781bf73f967940691a0743fa06bceee3f/android-addon/README.md#L23-L32) · [GUARD-07 实测](https://github.com/Turbo1123/Turbo-IO/blob/d4259c2741eef62a3500ae408ef91f09813e8d57/android-addon/docs/INSTALL_AND_FLASH.md#L79-L83) |
| 1.0.5.x | TVP2 原规范要求核验 15 个载荷和清单。10505 和 10512 分别按各自的真实归档登记，同名修订各自绑定 ZIP 摘要。[TVP2 供包与目录规范](<../../docs/TVP2_TAR2.md#L18-L29>) |
| 1.0.6.x | 10611 的 TMG5 实际执行了先提供归档、再核对原厂目录与设备回执的流程。记录有 16 个载荷、安装阶段回执、同机启动回查和用户在镜片上确认 AA 工作台。[10611 入口](https://github.com/Fnckerpoi/Cheater-IO/blob/ce79b214c33df169b0b157b269f074790e3125d2/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L241-L285) · [实机收据](<../../docs/firmware-tmg5/2026-11-28-tmg5-10611-delivery.md#L30-L34>) |
| 1.0.7.x | 10715 的公开 CROWN2 和本项目 CROWN2-R2 各有 19 个载荷。两者清单和 AP 均不同。较早的仅改菜单构建也有独立的整包身份。[10715 构建依据](<../../firmware-research/strix-10715-tmg5/README.md>) |

所有本地候选从同一注册表进入文件选择、导入和供包。原厂对照件只用于核验。10611 的专用宿主能让原厂下载器发现所选实验包。523 的历史本机来源适配另有宿主文件登记，当前 523 本机供包专用版的验包收据显示原厂原生库保持原样。已装专用 APK 的已验证能力是让本机客户端读取该包。原厂软件更新页使用厂商管理的来源，目前未找到可把本地 ZIP 或限时地址直接提交给该页的受支持接口。要确认原厂实际采用的候选，须比对它准备的目录。[候选注册表](<../src/com/turboio/addon/ota/OtaProfile.java>) · [项目原规范](<../../docs/firmware-tmg4/TMG4-10611-requirements.md#L53-L76>) [历史来源适配登记](<../native-source-profiles.json>)

2026-12-05 11:21，华为 YAL-AL10 同签名覆盖安装多基座版 523。实机菜单列出三份候选。分别选中 CROWN2 和 R2 后，两份本机归档及各自的 19 个载荷均通过。对同一原厂目录，CROWN2 的全部 20 个成员匹配，R2 在清单 `OtaFileInfo.json` 处首次出现差异。该目录当时准备的是 CROWN2。两次均为只读核验，A798 授权为 0，传输为 0 片。已装 APK 的 SHA-256 为 `9af28749537b3eb17744890ce56ae56980aef4ea45507c8b175b018e734ca963`。[本机构建与实机收据](<../../artifacts/rayneo-1.0.30-523-device/multi-base-ota-20261205/verification.json>)

2026-12-05 的 523 本机供包版登记 10412、10505、10512、10611、10715 五个基座，共 24 个候选。23 份实物逐字节通过整包 GET 和中段 Range GET，6 份对照包均被拒绝。10512 初版 TMG3 只有 Git 登记的摘要和成员信息，实物覆盖只计修复版。CROWN2 和 TMG4 的共用发布文件名另有双向前台回归。

16:35，新供包版在同一部华为 YAL-AL10 上覆盖安装并启动。通过 USB 转发读取手机 App 显示的本机下载地址，HTTP 200 返回 R2 全部 10,597,791 字节，HTTP 206 返回第 100 至 612 字节（从 0 编号，含两端）。两次响应都与构建归档逐字节一致。随后在新版 App 内复核，原厂准备目录与 CROWN2 的 20 个成员全部匹配，R2 的首个差异在安装清单。最终所选候选为 R2，授权为 0，已传输 0 片。[本机供包验收记录](<../../artifacts/rayneo-1.0.30-523-device/archive-feed-20261205/verification.json>) · [实机目录核验画面](<../../artifacts/rayneo-1.0.30-523-device/archive-feed-20261205/r2-installed-status.png>)

## 会话和刷后验收

选中的候选与已经开始的安装各自记录。原厂发出开始指令时，扩展先持久化该候选的标识、ZIP 摘要和眼镜身份。检查中、已有授权或安装结果待核对时会锁定选择。更换候选会清空前一候选的预检数据。应用重启、覆盖安装或换成普通包后，未决安装仍归属于原来的固件和眼镜。[候选身份](<../src/com/turboio/addon/ota/OtaProfile.java>) · [启动回查](<../src/com/turboio/addon/ota/OtaRecoveryGuard.java>)

眼镜自然重启并回首页后，在固件页发起只读回查。验收记录应包含安装回执、同一副眼镜的新启动及空闲回执、与该候选对应的菜单或功能实测。R2 的可见特征是主菜单显示「CheaterIO」，「我的应用」可打开，已移除的八个内置入口不再出现。刷后启动和空闲回执均在 60 秒内时，点「已检查结果对应的菜单与功能」收尾。检查镜片耗时较长时可再次只读回查。收到传输进度或读回相同的 10715 版本号时，安装结果仍待核对。[R2 固件与菜单验收](<../../firmware-research/strix-10715-tmg5/README.md>)

## CROWN2-R2 版本接入设计

| 阶段 | 职责与通过条件 |
| --- | --- |
| 固件构建与登记 | 使用原厂 10715 基座，R2 作为独立实验修订。手机按候选代号及 ZIP 摘要识别 R2，登记独立的清单、AP 与所有成员。厂家版本号保留 10715。发布版 CROWN2 继续使用自己的归档身份和保存路径。 |
| 手机供包与更新器接入 | 归档校验覆盖 ZIP 及 19 个载荷。本机下载记录整包及分段一致性。支持 523 原厂安装前，需要证明受支持的更新器入口实际选择了 R2，并比对原厂解包后的全部 20 个成员。 |
| 预检与授权 | 当前眼镜的版本、电量、空闲和前台条件通过后发放一次授权。原厂开始前再核对空间回执和准备目录身份。收到合规的原厂开始请求后，先同步写入开始意图和结果保护，再放行该请求。 |
| 传输与安装 | SDK 继续由原厂队列发送。按同一眼镜的请求核对清单和分片，记录 AP 覆盖及眼镜安装阶段回执。 |
| 刷后回查 | 同一眼镜自然重连，取得新的启动和空闲回执。镜片显示 CheaterIO、「我的应用」可打开且八个删除的入口已消失后，才完成结果验收。 |

已装 523 的发布版 CROWN2 重刷试验在原厂页面止于「眼镜软件已是最新版本」。授权先进入 ARMED，随后到期。扩展未拦截开始请求，记录的实际传输为零。这次试验验证了归档、目录和授权阶段。R2 的实测目录首个差异仍为 OtaFileInfo.json。两份固件的设备验收按各自的候选身份与收据进行。[CROWN2 重刷收据](<../../artifacts/rayneo-1.0.30-523-device/crown2-reflash-20261205/receipt.json>) · [R2 归档收据](<../../firmware-research/strix-10715-tmg5/crown2-r2-20261204/receipt.json>)

## 接入下一原厂基座

1. 从配套发布产物记录原样 ZIP 长度和 SHA-256、安装清单、每个载荷的文件名、长度和 SHA-256，以及 AP 大小。本机供包需要这些确切字节。开放设备授权还需取得目标眼镜实测的 `OsVersion`、原厂准备目录名以及更新器接受该候选的依据。
2. 在 [OtaFirmwareCatalog.java](<../src/com/turboio/addon/ota/OtaFirmwareCatalog.java>) 补一条独立候选记录，集中填写 ZIP 文件名、长度和 SHA-256、成员清单、AP 大小、准备目录及实测兼容证据。共用发布名的修订使用各自的保存名，保留既有安装记录中的候选标识和摘要。只有归档依据的候选仍可验包和供包，设备授权要求单独的回读依据。菜单、归档上限和历史记录查询均使用该登记表。
3. 用新基座的真实 ZIP 测试选中、保存、准备目录、读回和结果恢复。相同基座的相邻版本要互测，确认另一版本的目录不能产生授权。原厂更新器改变目录布局或设备回执时，以该版本的实测值调整适配。[候选目录回归](<../tests/OtaCandidateCatalogTest.java>) · [目录与清单回归](<../tests/Crown2R2PreparedDirectoryTest.java>)
4. 在 523 上分别核对普通包和专用包的构建收据，再记录实际手机安装和眼镜验收。Android 宿主版本也发生变化时，另走宿主适配流程。[宿主接入流程](<HOST_UPGRADE_MAINTENANCE.md>)

## 从仓根复验

使用 PowerShell 和 JDK。前台回归使用三份真实 ZIP、临时目录、模拟眼镜及前台服务，核对主入口、显式取址、整包与分段下载、过期与撤销、同基座切换和跨版本结果恢复。R2 还用模拟原厂队列走过空间回执、单次开始、版本、清单、逐片和手工回查；环境使用真实 ZIP、模拟设备消息。可用 `-Tmg5Zip`、`-Crown2Zip`、`-R2Zip` 指定本地归档。检查共用发布文件名的修订时，另传 `-Crown2MenuZip`，以及成对的 `-Tmg4EarlyZip`、`-Tmg4Zip`。[测试入口](<../tests/localguard/RunTests.ps1>)

```powershell
./android-addon/tests/localguard/RunTests.ps1 -JavaBin (Split-Path (Get-Command javac).Source)
node android-addon/tests/HostBuildTest.mjs
node android-addon/tests/PackageCliTest.mjs
```

生产打包输入为批准的官方 1.0.30（523）原始 APK 和本次源码编译的 DEX。专用包使用 `--official-ota-local-guard`，普通版使用默认入口。比较两份收据的原包与扩展 DEX 摘要，核对专用包标记、原厂原生库、签名证书及 16 KiB 对齐，再进行真机验收。[生产打包入口](<../package.mjs>) · [收据字段与签名验包](<HOST_UPGRADE_MAINTENANCE.md>)

在仓根的 PowerShell 准备 JDK、Python、Node 和 Android SDK，令 `$stockApk` 指向官方 523 APK、`$androidJar` 指向 API 36 的平台 JAR、`$d8` 和 `$apktool` 指向构建工具的 JAR。下面的两次打包使用同一份扩展字节码，分别产生 APK 和 JSON 收据。

```powershell
$out = Join-Path $env:TEMP ('cheaterio-ota-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path "$out/classes","$out/dex" | Out-Null
python android-addon/tmg4_sources.py "$out/sources.txt"
javac -encoding UTF-8 -source 8 -target 8 -cp $androidJar -d "$out/classes" "@$out/sources.txt"
python android-addon/tmig1_windows.py jar "$out/classes" "$out/addon.jar"
java -cp $d8 com.android.tools.r8.D8 --lib $androidJar --min-api 29 --output "$out/dex" "$out/addon.jar"
$inputs = @($stockApk, "--dex", "$out/dex/classes.dex", "--java", (Get-Command java).Source, "--apktool", $apktool, "--python", (Get-Command python).Source, "--output-dir", "$out/package")
node android-addon/package.mjs @inputs --official-ota-local-guard
node android-addon/package.mjs @inputs
```
