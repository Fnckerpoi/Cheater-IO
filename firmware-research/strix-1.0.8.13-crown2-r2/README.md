# T10813-CROWN2-R2 · Strix OS 1.0.8.13

本目录保存基于 Strix OS 1.0.8.13 的 CROWN2-R2 实验配置，配套 Android 宿主为雷鸟 AI 1.1.0（579）。由 T10722（Strix OS 1.0.7.22）基座移植而来：170 个链接符号、25 处补丁位置与全部结构偏移均按新原厂 AP 重新定位，未平移旧版地址。

## 基线发布包的离线验证

候选归档包含 23 个载荷及更新清单，共 24 个 ZIP 成员（相对 1.0.7.22 新增 4 个 .rnp 小应用）。与同版本原厂归档比对，22 个载荷逐字节一致。AP 为 9,465,368 字节，上限为 9,600,000 字节。审计核对了 25 处修改及 7 项启动记录。候选归档的 SHA-256 为 `61caa1ba296079c35a6244429dd6bfaacd531b5b3f6767fad451313368bacbf0`。

[离线审计收据](verification.json)记录候选归档、AP 与模块摘要；[构建配置](build-inputs.json)固定 51 个源文件哈希、25 处修改与模块入口地址。

## 相对 T10722 的移植差异

- AppListViewVenus1 尺寸 0x2bc → 0x3a4；root 0x34→0x104、wheel_state 0x230→0x310、selected 0x2a0→0x388、modal 0x2a9→0x391、manager 0x2b0→0x398。manager 菜单槽 +0x20、apps 向量（步长 0x14）与 plugins 向量（步长 0x28）不变。
- TIO107StockWheel 尺寸 0x48→0x50，direction 0xa→0x14，quiet_ms 0x34→0x3c；WheelController 原始钩子的字段读取由 [r1,#0x54] 改为 [r1,#0x5c]。
- m8_hook_vm_event 序言由 push {r4-r7,lr}; sub sp,#0x14 变为 push.w {r4-r8,lr}，跳板已同步。
- CE 管理器全局 0x1961041c→0x195e5244，发布槽为其 +0x18（0x195e525c）；菜单管理器全局 0x199791b8→0x199222b8。
- LVGL 全局 0x18553c70→0x1851ff54（-0x33ca8），draw-unit 与 layer 结构偏移不变；IMU 采样/启动/停止 RAM 0x1974bd80/0x1974bf1c/0x1974bee4 → 0x19710e40/0x19710fdc/0x19710fa4。
- ITCM libc（memcpy/memset/strcmp/strlen）与内核信号量入口在两版中地址一致，保持原值；PSRAM 拷贝区由 0x2a0860 缩短为 0x250320。
- 模块基址 0x10a64780→0x10a82780，模块 83,600 字节，23 个入口地址见 build-inputs.json 的 moduleLayout.entrypoints。
- coexist.S 引用的 10722 字符串 [APP_INFO] [Service.h:62] service store nullptr!!! 在 1.0.8.13 中无对应项，改用模块自带 rodata 文本 [TurboIO] service store unavailable。

## 独立复核

独立脚本 work/port-10813/verify_10813_independent.py（不复用 build.py 的判定）对候选归档执行 123 项检查，全部通过，收据见 [independent-verification.json](independent-verification.json)。覆盖：24 个成员名与原厂一致、23 行清单逐项 Size+MD5、22 个非 AP 载荷逐字节一致、模块基址 64 字节对齐、模块与布局摘要、尾部 8 字节保留、填充全零、25 处修改前后字节逐一比对、反向还原 25 处修改后精确重建原厂 AP 的 SHA-256、link.ld 与 170 符号表逐项相等、24 处 BL/B.W 经 Capstone 反汇编确认目标地址与指令种类、ce_monitor_allocation 仅尺寸补丁（6820→8c20）、7 项启动记录保留。

## 重建与审计

重建需要 LLVM-ET-Arm 19.1.5 的 clang/ld.lld/llvm-nm/llvm-objcopy（Cortex-M33、Thumb、hard-float、fpv5-sp-d16），且 Python 不得以 -O 运行：

    python build.py --stock <原厂 1.0.8.13 ZIP> --llvm-bin <LLVM bin 目录> --out <新建输出目录>
    python build.py --stock <原厂 ZIP> --audit <候选 ZIP>

## 本轮未验证项

未做任何设备 IO：未刷写、未在眼镜上运行、未回读刷后版本与空闲状态。Android 侧 1.1.0（579）宿主适配与候选 APK 的验证范围见 android-addon/docs/HOST_UPGRADE_MAINTENANCE.md；本机不存在 Documents\AndroidSigning 签名环境，签名与覆盖安装未执行。
