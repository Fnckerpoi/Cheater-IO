# Android 官方宿主版本维护

## 当前支持状态

| 官方版本 | Code | SHA-256 | 状态 | 说明 |
| --- | --- | --- | --- | --- |
| 1.0.4 | 195 | `ef2e7dd346ca478e13d0f3f1bf31fa61412e44fb9b4ca9cf0d3e864ac608584b` | 历史/撤销 | 仅保留身份记录，不可打包 |
| 1.0.5 | 201 | `770ba0793d31609aa1e4477db2f8a7aec2c8acc4d9c6ab43d57b0dfc720d3ab3` | 已批准静态构建基线 | 不代表本轮新增真机验收 |
| 1.0.7 | 230 | `30239f65d910cf7008cfdf6cfacd5c068c5877068b4a637027786377a9ce4f91` | 已批准静态构建基线 | 已提取官方原始 APK，完成符号重定位、Java反射多版本解耦与 36/36 静态审计匹配；未进行新真机刷机验收 |
| 1.0.20 | 309 | `05089c96fff1117a0fb9fe8bdc170ba5067bae3c91f8005bbc713440eac09673` | 原包静态审计与构建准入通过 | 新版 Mercury Coreconnect、事件 `o4.F` 与 OTA 队列 `y0.s` 已映射；Hook 位于 `classes3.dex`/`classes5.dex`，不代表 1.0.6.11 固件迁移或真机验收 |
| 1.0.30 | 523 | `95b31719b7f4e0229a20cb29f3885dcc5a192b9f681b35ee0892accb2100e6d9` | 普通扩展宿主 | 固件页支持从 GitHub 下载或从本地选择 CROWN2 发布包，校验清单和 19 个载荷。[523 固件准备](CROWN2_OTA_DESIGN.md) |
| 1.0.36 | 554 | `57152458e4f8de32625c0ffaca351315238c6e09460c3729683a47425fc7793e` | 普通扩展宿主 | T10722 CROWN2-R2（含菜单几何候选）离线 OTA，20 成员/19 载荷；未新增真机验收 |
| 1.1.0 | 579 | `2b2696bff22ff896e2f89a7b8be528ae75395943f2a101559b1a6c8bfe77fa75` | 已批准静态构建基线（2026-12-13 新增） | 单例字段 `h`→`i`、设备已连接 `b()Z`→`c()Z`、业务枚举 `wb.h`→`jc.h`、包类 `y0`→`x0`、队列 `b1`→`a1`、事件 `r4.F`→`x4.F`、回调 `Lam0/k$c`→`Ltm0/d$c`、主动提示 `zl0/x`→`sm0/h0`；Hook 位于 `classes3.dex`/`classes5.dex`；配套 Strix OS 1.0.8.13 候选见 [CROWN2_OTA_DESIGN.md](CROWN2_OTA_DESIGN.md)；未签名、未安装、未刷机、未真机验收 |
| 1.1.1 | 586 | `bd20f689c1186cca019c3a14cb810926b460bac71625c3b0cf17d9c8e69a6abf` | 已通过静态审计与本地构建 | 复用 579 的符号基线。GUARD 仅选择同版本 gqeiolgn 原厂 ZIP，实验版和原厂版不可互换。 |
| 1.1.5 | 609 | `796f76100cbcb1a49ecc74c724f8380e5be7ee09df7106de802062e9670b71e4` | 已批准静态构建基线（2026-12-22 人工批准） | 原厂固件 [1.0.8.22](../../firmware-research/strix-1.0.8.22/stock/README.md)。50 项静态匹配，4 项待单独核验。GUARD 未签名单包已离线生成：511,275,502 字节，SHA-256 `2ff6f15680c3a05ae8b3181b567e767139ed562db0a424d47a2a8034e092f7c7`，`mode=OFFICIAL-OTA-GUARD-02`；Hook 落点 `classes3.dex`/`classes5.dex`/`classes7.dex`。未签名、未安装、未刷写。 |

## GUARD 单包构建（2026-12-22 起）

NORMAL 作废，所有构建只产出 GUARD 单包 `TurboIO-RayNeo-<版本>-GUARD-unsigned.apk`。打包器在 `verify_apk.py` 通过后自动派生 guarded APK：`host-build.mjs` 调用 `package-official-ota-preparation.py prepare --guarded --auto`，接收 `OFFICIAL-OTA-GUARD-02` 收据并复核 `sha256`/`baseSha256`；`tmig1_windows.py patch` 遇到已含 `assets/turboio/official-ota-guarded.txt` 的基包时只做幂等复用，不再重复打补丁。

1.1.0（579）端到端验证已在离线环境退出 0，产物 `work/port-10813/guard-auto-check/TurboIO-RayNeo-1.1.0-GUARD-unsigned.apk`（503,727,933 字节，SHA-256 `392f455c318793a4885c800e1e300d913c95e83e1d3f23e5d14a9f4c8c824631`）。收据 `mode=OFFICIAL-OTA-GUARD-02`、`baseSha256=b4a36142381b74e7f45b78dd204f8a74edaa9bea371023118b86c71d00dc2682`、`librarySHA256=9865f9a662c62d2aa280d1b12ee11658b0de5703a7370625a3bf2611c75bd644`、`changesOnlyTwoSerializedURLs=true`、`allOtherPayloadsByteIdentical=true`、`auto=true`，与历史 apk-guarded 收据的原生库摘要一致。

609 已于 2026-12-22 经人工授权将 profile 从 `draft` 改为 `approved`，`assertBuildProfile` 放行后才在离线环境生成 GUARD 包。未签名、未安装、未刷写。

## 1.1.5 迁移记录（2026-12-22）

从 YAL-AL10 只读复制已安装的 `com.rayneo.venus.pub`，481,537,345 字节。`aapt` 确认版本 1.1.5（609），`apksigner` 验签通过，证书 SHA-256 `a5bd909475e5c7441e0ef48ff7ee69efbc594808a60b470a4feb6d30b0340883` 与 586 一致。用 586 接口表核对新版时，21 项匹配、14 项缺失、3 项变化。

| 功能 | 579 / 586 | 609 |
| --- | --- | --- |
| 语音回调、主动提示 | `tm0.d$c`、`sm0.h0` | `sm0.d$c`、`rm0.h0` |
| 插件事件 | `x4.F` | `y4.F` |
| 管理器、消息、队列 | `y`、`x0`、`a1.s` | `a0`、`a1`、`d1.s` |
| 设备状态 | `i0.c()` | `l0.c()` |

609 仍使用 `jc.h`，运行时同时核验消息类型、应用版本和构建号。语音退出、常驻音频状态与配置入口也纳入[609 静态契约](../profiles/static-1.1.5.json)。用 `node android-addon/tests/Host609Preflight.mjs <原始APK> <该包的干净解码目录>` 在内存中检查六个接入点，覆盖 `classes3.dex`、`classes5.dex` 与 `classes7.dex`。原包身份仍以独立的 `audit-host.mjs` 隔离审计为准。

- 169 个扩展源文件经 JDK 17.0.2 和 D8 编译，Android API 35、min API 29。扩展 DEX 为 1,235,396 字节，SHA-256 `c6876dc0085c4c9f0505f2a41a079c663b80638f8210e6ff4516d8917a560a3f`。独立导出的源码重建 DEX 后逐字节一致。
- 29 组反射夹具、语音退出、常驻音频、本地网关、Cortrix、主动提示及检索顺序测试通过。检索、生成和总时限沿用 15、25、42 秒。通用原生来源回归使用 586 原始库。
- 609 默认选择 `STOCK-10822` 同版本原厂恢复档案。`T10822-CROWN2-R2` 只用于本地校验，无更新发现和设备授权。`Stock10822OtaProfileTest` 依次传入 10822 原厂、10813 原厂、10813 CROWN2-R2、10822 CROWN2-R2 四个 ZIP，覆盖整包与逐件核验、双向拒绝、日志错配、内容篡改和缺预检保持锁定。
- 批准前 `packagingAllowed=false`，普通入口实测在写入前拒绝；人工批准后同一入口退出 0 并生成 GUARD 单包。609 原生更新来源未改动；GUARD 是唯一构建产物。私有符号完整性、原生来源、运行时反射及原生 OTA 依赖仍需单独验收。未签名、安装、刷写或验证眼镜运行。
- 609 GUARD 离线包：`work/port-115/guard-609/TurboIO-RayNeo-1.1.5-GUARD-unsigned.apk`，511,275,502 字节，SHA-256 `2ff6f15680c3a05ae8b3181b567e767139ed562db0a424d47a2a8034e092f7c7`；收据 `package-report-1.1.5.json` 记录 `baseSha256=a621a8362d7e3724ab5f06198fea119a22a3ad18c85ff498a462c2a9ef66929b`、原厂库 `85b601516dc8d138cec092d95a5c86e7df5a2f60b6d2541fc0edda57c970b99a`、接入库 `02d7c4a36e918d31cac9c1258fadde1f2632252338be082e404dd45e69462f51`、`auto=true`、`changesOnlyTwoSerializedURLs=true`、`allOtherPayloadsByteIdentical=true`。独立复核：ZIP 完整，8 个 DEX 头部有效，改动仅 `AndroidManifest.xml` 与 `classes3/5/7.dex`，新增 `classes8.dex` 与白名单资产，`lib/arm64-v8a/libapp.so` 摘要与收据一致且两个本地 feed 路径各出现一次。
- 609 的 `classes5.dex` 原包已有 65,525 个方法引用（上限 65,536），六个 Hook 包装新增的方法会使 apktool 3.0.3 在写该 DEX 时抛 `Unsigned short value out of range: 65536`。因此 609 单独把事件类 `com/rayneo/rayneo_venus_sdk_plugin/y4.smali` 移入 `classes7.dex`（`placeHookWrites`，仅 `code===609` 生效），其余版本落点不变。
- 重建须从原始 APK 全新解码：对已尝试构建的旧解码目录再次 `apktool b` 会复用损坏的 DEX 缓存并返回 0，产物内 `classes5.dex` 头部 `file_size` 为 0。核验时逐 DEX 比对 `file_size`、`header_size` 与 `method_ids` 即可发现。

## 609 真机并存安装验收（2026-12-22）

手机 YAL-AL10（Android 10/API 29）当时已装官方 `com.rayneo.venus.pub` 1.1.5（609，证书 `1411d24a…`）。研究证书与官方证书不同，沿用官方包名会签名冲突；按协作约定不卸载、不清数据，改用独立包名并存版：

- 流程：`apktool 3.0.3` 全新解码 GUARD 包 → 清单包名改 `com.rayneo.venus.pub.turbo`，并把 8 个 signature 权限、11 个 provider authority、2 个 taskAffinity 改为 `.turbo` 命名（`wxapi` 真实类名保留）→ `apktool b` → `zipalign -P 16 -f 4` → `apksigner` 用 `Documents/AndroidSigning` 的 `turboio-research` 证书签 v3。
- 产物：`work/port-115/guard-609/coexist-build2/TurboIO-RayNeo-1.1.5-GUARD-COEXIST.apk`，513,434,122 字节，SHA-256 `AA6C482CBCC168F0000AADE1E570A66BBACF0C791547BFFFCB2D96A438DE464D`；ZIP 11,575 成员、8 DEX、标记 `ANDROID-115-OFFICIAL-OTA-GUARD-02`、原生库 `02d7c4a3…` 与构建收据一致。
- 设备结果：`adb install -r` 成功；回读 `com.rayneo.venus.pub.turbo` versionCode 609 / versionName 1.1.5；官方 `com.rayneo.venus.pub` 1.1.5 及其数据未变（firstInstallTime 2026-12-13）。启动后 `MainActivity` 前台、进程无崩溃，`127.0.0.1:18794` 处于 LISTEN，说明 GUARD 运行时已把 OTA 查询接到本地 feed。
- 踩坑：apktool 3.0.3 不支持 `--rename-manifest-package`；只改包名属性会触发 `INSTALL_FAILED_DUPLICATE_PERMISSION`，必须同步改名 signature 权限与 provider authority。
- 未验证：登录验证码属真实账号流程，未代填；眼镜连接、OTA 下载与安装未在本轮实测。收据 `work/port-115/guard-609/device-install-receipt-1.1.5.json`。

## 1.1.1 原厂恢复（2026-12-16）

手机原包与 579 的雷鸟证书一致。586 的 38 项静态检查匹配，另有 4 项未检查。运行时读取安装版本和构建号以区分共用 `jc.h` 接口的 579 与 586。NORMAL 已作废，全部构建统一产出 GUARD 单包：原厂更新查询改指本机来源，恢复操作使用同一 GUARD 包。

原厂包以[官方归档](../../firmware-research/strix-1.0.8.13/stock/README.md)为准，整包 11,344,686 字节，AP 为 9,381,736 字节。`Stock10813OtaProfileTest` 的两个参数依次为原厂和 CROWN2-R2 ZIP，检查交叉拒绝、篡改拒绝和未预检锁定。

安装专用包后须另行验证登录、眼镜连接、当前电量和准备目录。恢复验收要核对原厂 AP 传输、安装结果、重启回读和镜片状态，单看相同的版本代号无法区分两份固件。

## 日常命令

从仓库根目录运行；仅使用官方原始 APK，不要把 TurboIO 派生 APK 当作官方输入。

```powershell
node android-addon/audit-host.mjs C:\path\RayNeo_AI.apk --apktool C:\path\apktool_3.0.3.jar --java C:\path\java.exe --json C:\reports\host-audit.json --markdown C:\reports\host-audit.md
node android-addon/tests/HostProfilesTest.mjs
node android-addon/tests/HostBuildTest.mjs
node android-addon/tests/OtaHooksTest.mjs
```

审计未知 APK 会产生绑定输入 SHA-256 的报告，不会添加或批准 profile。退出码 0 仅表示静态基线匹配；任何输入出现静态差异或工具错误均返回非零状态。未知 APK 即使静态匹配，packagingAllowed 仍为 false。输出报告目录应预先存在，报告路径必须为新文件，禁止覆盖原 APK、profile 或已有报告。报告中的 `not-checked` 表示静态宿主符号检查没有覆盖运行时反射、语义、原生库或设备行为。

普通打包仍使用既有调用形式：

```powershell
node android-addon/package.mjs C:\path\RayNeo_AI_1.0.5.apk
```

通用 CLI 现支持 `--java`、`--apktool`、`--python`、`--dex`、`--output-dir` 显式路径；1.0.7 的真实完整离线命令与产物见 [ANDROID_107_OFFLINE_BUILD.md](ANDROID_107_OFFLINE_BUILD.md)。截至 2026-10-21，本轮 `build-tmig1-windows.ps1` 已支持精确 1.0.5（201）/1.0.7（230）准入；真实 1.0.7 guarded 合并与独立审计通过，后续真实 Windows PowerShell 5.1 完整未签名链已退出 0（见下方续轮补充）；新 guarded 签名链与 PS 7 仍未测。它是实验 OTA 准备入口，不能把通用研究包或本轮离线合并当作设备 OTA 验收。两个 JavaScript 打包入口共享 `host-build.mjs` 准入、隔离构建、APK 审核与收据流程；未知、draft、revoked 或 adapter/SHA 不匹配输入均拒绝。

正式输出目录中的按版本命名的 `package-report-<version>.json` 记录输入、profile 摘要、adapter、工具版本、检查项和输出 SHA-256；`installed`、`flashed`、`runtimeValidated` 均为 false。收据是构建追溯记录，不是设备验收证明。

## 新版本接入流程

1. 从官方来源获取 APK，原样保存；记录来源 URL、取得日期、包名、versionName、versionCode、签名证书指纹和 SHA-256。不得将重打包或已签名的 TurboIO APK登记为官方源。
2. 运行差异审计，保存 JSON 与 Markdown 报告。用隔离目录反编译，逐条核对回调、插件事件、OTA 队列/发送符号、字段与常量。报告中的相似符号只用于定位，不代表映射关系已确认。
3. 逐项检查运行时反射依赖（包括 `NavReflect` 使用的宿主字段 `c/b/e`）、Android framework API、原生 `libapp.so` 和外部服务。`official-ota-source.mjs` 有独立 SHA/offset 约束；本宿主审计不替代这些门禁。
4. 若宿主符号、hook 语义或运行时契约改变，新增显式代码 adapter 和针对性测试。profile JSON 本身不能定义可执行补丁；不能只复制旧 profile 并换 SHA。
5. 候选 profile 保持 `draft`。审核 profile 完整性、代码变更与测试证据；由人工审阅后才可改为 `approved`。当前 adapter 允许集合在代码中固定到确切的官方 APK SHA/version/code。撤销旧版本用 `revoked`。
6. 对批准候选先做离线构建与 APK 完整性审查，再安排单独的设备安装/功能/异常路径验收。构建通过不能替代签名、设备、眼镜或 OTA 结果验收。

## 旧 OTA 来源命令的输入路径

普通打包器现将全新宿主解包到 `android-addon/build/turbo-build-*/host`。若执行既有 `official-ota-source.mjs` 原生库实验步骤，应从**该次构建的收据所对应的隔离 work/host** 提取 `lib/arm64-v8a/libapp.so`，不可复用历史 `build/host-105` 目录。该原生库补丁按 `native-source-profiles.json` 选择精确 1.0.5/1.0.7/1.0.20 SHA、宿主身份和偏移；缺失或跨版本混用失败关闭。

1.0.20（309）原生来源条目：官方 APK SHA-256 `05089c96fff1117a0fb9fe8bdc170ba5067bae3c91f8005bbc713440eac09673`，`libapp.so` SHA-256 `e2b6e5ea8c2a56d56e7bce487d9a735ac0631eced381f56fa4136e0aedf3b19a`，两条 URL 偏移 9185704 / 1005736，替换后 `libapp.so` SHA-256 `c8d01ef988c0d2435e675382de8e9a87e4b05bed386b43da0e222aa76ab8f879`。该条目只覆盖 URL 路由；1.0.20 静态宿主适配已登记，但固件传输仍绑定历史候选，不能据此宣称已支持 1.0.6.11 刷写。

`build.sh` 在编译前还运行原生来源测试，因此首次构建前需在新的独立 fixture 目录解包原始官方 1.0.5 APK，并设置 `TURBO_OFFICIAL_LIBAPP` 指向其中的原始 `lib/arm64-v8a/libapp.so`。Bash 用 `export TURBO_OFFICIAL_LIBAPP=/absolute/path/libapp.so`，PowerShell 用 `$env:TURBO_OFFICIAL_LIBAPP='C:\path\libapp.so'`。测试会验证既有精确库哈希；缺料返回失败，不跳过测试。

## 验收范围

fixture 测试覆盖 schema、静态差异、失败关闭、未知 SHA、两入口共用门禁、隔离解包、整批 hook 规划、验证失败不发布、收据哈希与拒绝覆盖。fixture 结果不是实际 APK 构建证据。本地若无原始官方 APK，必须明确记录真实 APK 路径未测；没有设备验证不得宣称对应新版本或固件已验收。

## 2026-10-21 迭代补充

历史静态基线不等于当前设备状态。较新的 final-20261021-123500 通用构建、guarded 衍生物与七阶段证据见 [TMIG1_107_ITERATION_ACCEPTANCE.md](TMIG1_107_ITERATION_ACCEPTANCE.md)。1.0.5 官方原件本轮缺料，不能将 fixture 正例冒充真实 1.0.5 重建。`build.sh` 的完整工具链与原生输入要求应按当前脚本核对，不能通过跳过来源测试弥补缺料。

发布函数使用先收据、后 APK 的两次独占 hardlink，拒绝覆盖，并对可捕获的第二步失败回滚收据。它不是两个文件的崩溃事务：断电、进程强杀或硬链接不支持的文件系统仍需人工核对，不保证跨文件原子提交。已有正式输出不得覆盖，重试使用新目录。

阶段发布远端最终核查：Release 草稿 419182743（tag `android-107-research-stage1-20261021`）保留私有草稿/prerelease，未公开、未删除。远端三个小文件已上传并核验：release-evidence.json（2072 字节，SHA-256 `eb0cd15003ea4db889a59b885b54a2d48b1e12d74d718fd00ab89b446f187eef`）、SHA256SUMS.txt（292 字节，`ad06137f91c05106b36638fcc75e3754741b418609217dfb94b667114a2d39bd`）、RELEASE_NOTES_zh-CN.md（2501 字节，`ba253e2a0edb9214fb0289335dbf3ac8444f2fdf84366bef16ffc629ab82ce05`）。仅 APK 缺失；大文件上传请求停滞，代理/直连均已尝试，最终 curl 超时退出 1。所有上传任务已停止，不能声明发布完成。


## 续轮：真实 PS 5.1 完整未签名链

`artifacts/tmig1-107-fullps-20261021-135156` 已完成真实 PS 5.1 编译、D8、基础打包、guarded 准备及来源证书校验，耗时约 401 秒，配套 `.exit.txt` 为 0。guarded APK SHA-256 `24ce38ff9b59bd5f580f0d11b0496ca60425422153e7456a1bb8b2480992789d`；此前“完整 PS 链未测”仅是上轮时点状态。新产物未签名、未安装；来源证书校验只针对 official 源，不证明新 guarded APK 已签名。PS 7 未运行，独立审查者已复核通过。完整摘要与限制见 [TMIG1_107_ITERATION_ACCEPTANCE.md](TMIG1_107_ITERATION_ACCEPTANCE.md)。

本轮编码兼容修正是 PS source list writer 使用 WriteAllLines 与 UTF8Encoding(false)，证据确认 86 源码项无 BOM、中文路径 roundtrip 成功；该修改只证明本次 PS 5.1 环境。续轮上传诊断为 CONNECT 代理在握手阶段关闭、0 字节发送；仍仅三个小附件、缺 APK、私有草稿未公开，所有上传任务已停止。

### 最后独立审查结论

独立审查者复核真实 PS 5.1 完整未签名链 PASS：exit 0、约 401 秒，86 项源码 SHA/源清单、无 BOM、中文路径 roundtrip、逐产物 receipt、official 源证书与 unsigned 出口均确认。证据为 `artifacts/tmig1-107-fullps-20261021-135156/independent-audit.json`、`encoding-evidence.json` 和同级执行日志；base SHA-256 `b4990f5c308a3535e6af2aa243304ba1be88bf989a59fec4d8fb0d188b696f6e`，guarded SHA-256 `24ce38ff9b59bd5f580f0d11b0496ca60425422153e7456a1bb8b2480992789d`。

新旧 guarded 的容器差异仅 marker DOS timestamp 共 4 字节，全部 payload 和 raw compressed streams 一致；这不是 bit-reproducible 构建，receipt 分别绑定各产物。若未来承诺字节可复现，须另行固定 marker 时间并验收，本轮不改产物。完整 PS 5.1 未签名链已测；PS 7、签名分支仍未测，真实 1.0.5 官方原件正例缺料，设备/Android 107 OTA 仍未验收。

上传续轮最终诊断为 CONNECT 代理 RemoteDisconnected、0 字节发送；远端仍三个已核验小附件、缺 APK，所有上传任务停止，Release 保持私有草稿/prerelease 未公开。四文件发布资产未改。

## 2026-12-13 迭代补充（1.1.0 / 579 与 Strix OS 1.0.8.13）

### 本轮输入与产物

- 官方输入：`analysis-rayneo/rayneo-1.1.0.apk`，474,008,031 字节，SHA-256 `2b2696bff22ff896e2f89a7b8be528ae75395943f2a101559b1a6c8bfe77fa75`；`aapt2 dump badging`：`com.rayneo.venus.pub`，versionCode 579、versionName 1.1.0、minSdk 29、targetSdk 36。
- 扩展 dex：`tmg4_sources.py` 选出 166 个源文件 → JDK 17 `javac`（classpath `android-35.jar`）→ `jar` → `d8 --min-api 29`；`classes.dex` 1,213,408 字节，SHA-256 `11ebce2e61e6e01024267583c8b6a3d0e45f9b537329f002338cacb97e6ace7b`。
- 未签名候选：`work/port-10813/apk-final/TurboIO-RayNeo-1.1.0-unsigned.apk`，503,727,713 字节，SHA-256 `b4a36142381b74e7f45b78dd204f8a74edaa9bea371023118b86c71d00dc2682`；收据 `package-report-1.1.0.json` 与独立复核 `independent-apk-verification.json` 同目录。隔离构建目录 `work\port-10813\apkwork-final\turbo-build-kWGPP5`。
- 本轮实际驱动：`node work/port-10813/build-110.mjs final`（调用 `host-build.mjs` 的 `build()` + `publish()`）。等价的通用 CLI 形式：

```powershell
node android-addon/package.mjs C:\path\rayneo-1.1.0.apk --dex C:\path\classes.dex --java C:\path\java.exe --apktool C:\path\apktool_3.0.3.jar --python C:\path\python.exe --output-dir C:\reports\new-dir
```

两次独立完整构建（trial 与 final）产出同一 SHA-256，打包可复现。

### 门禁与独立复核

- `host-build.mjs` 四项检查全通过：admission / hostAbi / hookPlan / verifyApk；adapter `rayneo-1.1.0-579`，profile 摘要 SHA-256 `dfd78ba4986c48ddf13a193f3cf193bc0523c3a804ae96a0f62b165a90243bf2`；hook 槽位 `classes3.dex`、`classes5.dex`。
- 独立复核脚本 `work/port-10813/verify_apk_independent.py`（不复用打包器判定）20 项全通过：官方 10,552 条目中 10,549 条字节不变、无条目删除；改动仅 `classes3.dex`/`classes5.dex`/`AndroidManifest.xml`；新增 34 条（`classes8.dex` 与 33 个白名单资产，逐条与仓库源字节一致）；`resources.arsc` 与 `lib/arm64-v8a/libapp.so` 字节不变；无残留官方签名文件；收据中 `installed`/`flashed`/`runtimeValidated`/`nonRootValidated`/`credentialsBundled`/`originalSignaturePreserved` 均为 false。
- 清单语义差量（`aapt2 dump xmltree` 对比，全文 `work/port-10813/manifest-semantic-diff.txt`）只包含既有 reviewed 补丁：`ACCESS_BACKGROUND_LOCATION` 增加 `maxSdkVersion=30`、`BLUETOOTH_SCAN` 去掉 `neverForLocation` 标志、`com.huawei.works` 查询增加 `TTS_SERVICE` intent、`usesCleartextTraffic=true`，以及新增 `BackgroundWork`、`OtaService`、`DshAuthCallbackActivity`（`agents-anywhere://oauth/callback`）、`AaEmbeddedActivity`。候选清单与 `addon_assets.manifest_patch(True)` 输出逐字节相等（82,476 字节）。
- 本轮打包**没有**改动 `libapp.so`：OTA 路由原生补丁仍是上一节的独立步骤。已按该节要求从**本次**隔离 `work/host` 提取 `lib/arm64-v8a/libapp.so`（67,437,488 字节，SHA-256 `1288efec374f77bf7740c36de1652d18d4e9ed57d3bbe8478af139120bf3d786`）作为 `TURBO_OFFICIAL_LIBAPP` 重跑原生来源测试。

### 测试证据

- Node（`android-addon` 目录，6/6 通过）：`HostProfilesTest`、`HostBuildTest`、`OtaHooksTest`（含 1.0.36 与 1.1.0/579）、`PackageCliTest`、`OfficialOtaInputTest`、`OfficialOtaSourceTest`（定长/哈希/字节白名单/错误输入/重复补丁）。日志 `work/port-10813/node-final.log`。
- Java（JDK 17 + `android-35.jar`，全量 188 个源文件编译 exit 0）：`HostSymbolsTest.py` 25 个场景（110 正例、5 个负例、五个发包点常量扫描、单例与已连接方法版本化）、`HostBusinessTest` 37、`VoiceExitTest` 29、`AlwaysOnAudioTest` 13、`HostEventTest` 24、`OtaRecoveryGuardTest` 22、`OfficialOtaPreflightPollTest` 132、`OtaProfileHistoryTest`、`OfficialOtaVersionEvidenceTest`、`Crown2R210813OtaProfileTest`（24 成员/23 载荷、跨版本隔离、字节翻转拒绝、旧版回归）。`HostSymbolsProbe` 只编译，未上设备。结果汇总 `work/port-10813/java-test-results.json` 与 `java-test-results-2.json`。
- Python：`ApkAssemblyTest`、`Tmg4AssetsTest`、`Tmg4SourceSelectionTest`、`TtsManifestTest`、`BackgroundManifestTest` 通过。
- 既有红灯（已归因，非本轮回归）：`NewsRemovalTest` 自 8d51c9d 目录重组后仍用扁平路径；`Tvp2CandidateTest` 引用 HEAD 也不存在的 `OtaPackage.TOKEN`；`ProactiveHintAugmentorTest` 需要真实 `org.json`（`android-35.jar` 内是 Stub）；`OtaControllerTest` 的 unused-recovery 分支在 A/B 还原字面量后同样失败。`MenuGeometryOtaProfileTest`、`Crown2OtaProfileTest` 与依赖 TAP1 候选的 `OtaTest`/`OfficialOtaFeedTest`/`OfficialOtaDirectoryTest`/`OfficialOtaGateTest`/`OtaInstallGuardTest` 因夹具缺失无法运行，标记未核对。

### 未验证与待人工

- 未签名：本机不存在 `Documents\AndroidSigning`，无可用 keystore；候选为 unsigned，覆盖安装前必须按签名环境比对证书。
- 未安装、未刷机、未真机验收：`HostSymbolsProbe` 与 1.1.0 反射链路、18794 本地路由的设备侧行为、眼镜端 OTA 刷写与回读均未验证。
- 固件候选 `strix-1.0.8.13-crown2-r2/T10813-CROWN2-R2-lab.zip`（11,379,489 字节，SHA-256 `61caa1ba296079c35a6244429dd6bfaacd531b5b3f6767fad451313368bacbf0`，AP 9,465,368 字节、25 处补丁、7 条启动拷贝记录保留）已通过 123 项独立复核，同样未刷机。详见 [固件移植说明](../../firmware-research/strix-1.0.8.13-crown2-r2/README.md)。
- 本轮未提交、未推送；profile 状态改动与设备验收仍需人工审阅。
