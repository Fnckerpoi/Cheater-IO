# CROWN2 实验固件升级

「实验固件升级」进入 Turbo GUARD 单次授权页（原厂路径保留只下载预检页）。NORMAL 已作废，所有构建只产出 GUARD 单包，不再存在提示需要 GUARD 的普通构建。若有未结清的安装记录，先按原有流程处理。

## 雷鸟 AI 1.1.5（609）

`1.0.8.22` 对应 `0100080022`（`100080022`）。[原厂恢复档案](../../firmware-research/strix-1.0.8.22/stock/README.md)与[实验候选](../../firmware-research/strix-1.0.8.22-crown2-r2/README.md)使用相同版本号。609 只选择 `STOCK-10822` 作为恢复档案。实验档案 `T10822-CROWN2-R2` 继承原厂 22 个伴随载荷的长度和 SHA-256，另固定实验 AP、清单和 ZIP 的长度和 SHA-256。实验档案没有版本发现设置，也没有允许授权的设备版本。

在仓库根目录编译扩展源码和 `Stock10822OtaProfileTest` 后，按以下顺序传入四份归档。测试覆盖同版本隔离、不同版本拒绝和原厂安装预检锁定。

```powershell
java -cp $classes com.turboio.addon.Stock10822OtaProfileTest `
  firmware-research/strix-1.0.8.22/stock/Strix-OS-1.0.8.22-original.zip `
  firmware-research/strix-1.0.8.13/stock/Strix-OS-public-ip-gqeiolgn-original-10813.zip `
  firmware-research/strix-1.0.8.13-crown2-r2/T10813-CROWN2-R2-lab.zip `
  firmware-research/strix-1.0.8.22-crown2-r2/T10822-CROWN2-R2-lab.zip
```

本轮仅完成离线验证。609 profile 已人工批准，2026-12-22 生成未签名 GUARD 单包 `work/port-115/guard-609/TurboIO-RayNeo-1.1.5-GUARD-unsigned.apk`（511,275,502 字节，SHA-256 `2ff6f15680c3a05ae8b3181b567e767139ed562db0a424d47a2a8034e092f7c7`）。NORMAL 已作废，不再产出普通包；眼镜未刷写。

## 雷鸟 AI 1.0.36（554）

554 的 GUARD 使用 `T10722-CROWN2-R2` 档案，对应 `1.0.7.22`。操作者在「官方升级 · 单次授权」选包，原厂更新器发现候选并准备文件后，扩展核验该目录、检查同一副眼镜的状态并允许一次安装。原厂更新页发起安装，刷后回查记录设备状态。下载目录中已有 ZIP 只说明文件已到手机。[GUARD07 架构](../../docs/android-host/TURBO_GUARD07_OTA_ARCHITECTURE.md)

## 雷鸟 AI 1.1.0（579）

579 的 GUARD 使用 `T10813-CROWN2-R2` 档案，对应 `Strix OS 1.0.8.13`，由 T10722 基座移植而来。候选归档名 `T10813-CROWN2-R2-lab.zip`，固定目录 `Strix_OS_1.0.8.13`。档案登记 24 个成员（23 个载荷加更新清单），ZIP 11,379,489 字节、AP 9,465,368 字节，SHA-256 `61caa1ba296079c35a6244429dd6bfaacd531b5b3f6767fad451313368bacbf0`。原厂更新查询版本为 `0100080013`（versionCode 100080013），刷后回读文本为 `Strix OS 1.0.8.13`。

档案与 10722 相互隔离：`acceptsSource`/`acceptsQuery` 只接受本档案版本，10813 归档对 10722 与 554 的 menu-geometry 档案均校验失败，改一个字节也失败。离线准入测试 `android-addon/tests/Crown2R210813OtaProfileTest.java` 用真实候选 ZIP 运行通过（成员与清单逐项核验、预检绕过被拒且闸门保持 LOCKED、更新查询身份、跨档案拒绝），并回归断言 1.0.36/1.0.30/1.0.5 的档案选择未变。本轮没有设备 IO：未刷写、未回读实机版本。

移植差异、170 个重新定位的符号与 123 项独立复核见 [T10813 固件目录说明](../../firmware-research/strix-1.0.8.13-crown2-r2/README.md)。

## 实机排障记录

2026-12-10，用户在华为 YAL-AL10 与 RayNeo iO-A798 上实测，雷鸟 AI 1.0.36（554）的原厂升级页在固件升级鉴权版本与实验包基座版本不一致时未开放安装入口。当天的设备回读显示「关于本机」为 `Strix OS 1.0.7.22`，ZIP 校验通过，原厂更新查询结束后仍未显示安装按钮。版本条件来自用户实测，设备回读记录了页面表现。本轮没有刷后构建身份的独立读回。 [实机回读](../../artifacts/rayneo-554-exyptigy-local-20261208-213316/device-readback-20261210-211801.json)

排查时分别记录眼镜显示版本、原厂升级查询的版本依据、实验包基座和候选摘要。ZIP 校验通过只证明包内容符合档案。原厂安装入口还取决于更新资格。升级完成以重启后的构建身份读回为准。

2026-12-13，华为 YAL-AL10 与 RayNeo iO-A798，宿主雷鸟 AI 1.1.0（579）研究自签专用包，候选 T10813-CROWN2-R2（ZIP 11,379,489 字节、AP 9,465,368 字节，SHA 61caa1ba…）。SAF 选 ZIP 开 15 分钟只下载源，官方页下载并准备；GUARD 只读预检（type1/2/11）后输入档案 token 单次授权；官方开始指令放行一次，TRANSFER 259 片逐片内容校验、AP 覆盖 9,465,368/9,465,368、拦截 0；type9 安装信号后眼镜自然重启，只读回查与释放完成，阶段 LOCKED、授权 0、结果保护未开始。两条本轮教训：只下载源 15 分钟到期即 disarm（OfficialOtaFeed.java:35/39），首次安装点击落在到期之后时官方页回到「已是最新版本」且 0 片传输，须撤销授权、重开来源并在同一窗口内完成下载/预检/授权/安装；授权 armed 期间按钮 1 拒绝重开来源（OfficialOtaBridge.java:192），必须先撤销。刷后版本回读文本与档案一致（版本号不变属预期），构建身份以镜片「显示TEST」标记与菜单功能目视验收为准，本轮仍待用户确认。收据：work/port-10813/device-guard-*.txt 与 device-flash-evidence.json。

## 固定目录离线校验

在 GUARD 页点击「校验固定目录中的 ZIP」。页面显示 Android 为应用分配的 `files/firmware/` 路径及当前档案要求的归档名。554 的文件名是 `T10715-CROWN2-R2-1.0.7.22-lab.zip`，档案 ID 是 `T10722-CROWN2-R2`。579 的文件名是 `T10813-CROWN2-R2-lab.zip`，档案 ID 是 `T10813-CROWN2-R2`。校验读取该文件并按档案核对包内容。结果显示在按钮上方。

## 历史版本

使用 `official-ota-guarded.txt` 构建时，523 选择 CROWN2 发布包，沿用 GUARD07 的官方只下载、目录预检、单次授权和刷后回查。上轮未决安装仍按日志里的固件和眼镜身份恢复。2026-12-05 的 523 重刷记录显示，原厂页面停在「眼镜软件已是最新版本」，传输为 0 片。[GUARD07 架构](../../docs/android-host/TURBO_GUARD07_OTA_ARCHITECTURE.md) · [523 重刷收据](../../artifacts/rayneo-1.0.30-523-device/crown2-reflash-20261205/receipt.json)

TMG5-10611 对应的手机宿主为雷鸟 AI 1.0.20（309），候选基座为 `Strix OS 1.0.6.11`。[TMG5-10611 配套记录](../../docs/firmware-tmg5/2026-11-28-tmg5-10611-delivery.md)
