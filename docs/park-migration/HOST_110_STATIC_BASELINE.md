# 1.1.0(579) 宿主静态基线核验（task-18 · 只读）

> 日期 2026-12-13。范围：**只读核验**当前 android 分支工作树已落地的 1.1.0 静态基线与注册一致性；**不修改** android-addon 源/注册（属并行 host-1.1.0 会话）。

## 1. 当前工作树状态（git status 实测）
- `android-addon/profiles/registry.json` 已含 `rayneo-1.1.0-579`：sha256 `2b2696bff22ff896e2f89a7b8be528ae75395943f2a101559b1a6c8bfe77fa75`，version `1.1.0`，code `579`，directory `host-110`，status `approved`，adapterId `rayneo-1.1.0-579`，baseline `static-1.1.0`。
- `android-addon/profiles/static-1.1.0.json` 新增（**25 条** baseline 符号契约，untracked；fixture `audit.summary.match=38` 为审计匹配数，与符号契约数不同口径，勿混淆）。
- `android-addon/docs/HOST_UPGRADE_MAINTENANCE.md` 1.1.0 行已登记（2026-12-13 新增，已批准静态构建基线）。
- `HostAbi.java`/`HostSymbols.java`/`host-build.mjs`/`host-profiles.mjs`/相关 tests 均处于并行修改态（M）。

## 2. 符号重定位（maintenance 文档记载）
| 旧 | 新 | 含义 |
| --- | --- | --- |
| 单例字段 `h` | `i` | coreconnect 单例 |
| `b()Z` | `c()Z` | 设备已连接布尔（**反射侧风险点**） |
| `wb.h` | `jc.h` | 业务枚举 |
| `y0` | `x0` | 包类 |
| `b1` | `a1` | 队列 |
| `r4.F` | `x4.F` | 插件事件 |
| `Lam0/k$c` | `Ltm0/d$c` | 回调 |
| `zl0/x` | `sm0/h0` | 主动提示 |

Hook 位于 `classes3.dex`/`classes5.dex`。

## 3. 核验证据
- `node android-addon/tests/HostProfilesTest.mjs` → **exit 0**，输出 `Host profile and audit fixtures passed through 1.1.0 (579).`
- 一致性：`registry.baseline=static-1.1.0` ↔ `profiles/static-1.1.0.json` 存在 ↔ maintenance 1.1.0 行 sha256 与 registry 一致（`2b2696bf…`）。

## 4. 反向断言覆盖（既有 fixtures）
- 覆盖 schema / 静态差异 / 失败关闭 / 未知 SHA / 两入口共用门禁 / 隔离解包 / 整批 hook 规划 / 验证失败不发布 / 收据哈希 / 拒绝覆盖（maintenance §验收范围）。
- 未知 APK 即使静态匹配 `packagingAllowed` 仍 `false`；未知 / draft / revoked / adapter 或 SHA 不匹配输入均拒绝。

## 5. 协同边界与未决
- 注册同步与反射侧（`b()Z→c()Z`）属并行 host-1.1.0 会话（host-js 已干跑、host-java 反射侧）；**本任务未改 android-addon**，避免扰动共享工作树。
- 未验证（audit `not-checked`）：运行时反射语义、Android framework API、原生 `libapp.so`、设备行为、OTA。
- task-18 只做静态核验。后续在 PATH 外找到 JDK 17.0.2，已独立运行桥接和 Java 客户端测试。完整 Android 宿主打包及设备验收另计。
- 真机重打包 / 签名 / 安装 / 刷机 = **task-13**（需真机 + 构建环境），未开始。
- **结论**：1.1.0 静态基线在当前工作树一致且 fixtures 通过；设备级验收待 task-13。本任务完成设备无关的静态基线核验段。
