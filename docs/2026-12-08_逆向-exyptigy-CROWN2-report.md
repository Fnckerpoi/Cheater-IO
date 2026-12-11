# Strix OS 1.0.7.22 逆向拆析与 CROWN2-R2 移植现状

2026-12-08，北京时间。目标为 RayNeo iO-A798、Strix OS `1.0.7.22` 和雷鸟 AI 1.0.36（554）。

**CROWN2-R2 候选通过项目离线固件审计。** 原厂 AP 的应用 ID 查找和显示槽位管理使用不同的向量，候选菜单源码按原厂顺序读取内建应用和插件。两份已有 554 APK 的 DEX 均未检出本候选的配置标记。最近一次眼镜版本读回确认了原厂基线，候选的启动、表冠和手机排序同步仍待实机验收。

## 候选与原厂固件的比对

本次以 `Strix-OS-1.0.7.22-original.zip` 和已有候选 ZIP 为输入，运行项目 `build.py` 的 `--audit` 模式。审计退出码为 0，输出各字段与已有收据一致。候选沿用 `T10715-CROWN2-R2-1.0.7.22-lab.zip` 文件名，Android 目录中的配置名为 `T10722-CROWN2-R2`。两者通过候选摘要对应。 [审计程序](../firmware-research/strix-public-ip-exyptigy-crown2-r2/build.py) · [收据](../firmware-research/strix-public-ip-exyptigy-crown2-r2/verification.json) · [Android 固件目录](../android-addon/src/com/turboio/addon/ota/OtaFirmwareCatalog.java)

| 检查项 | 本次结果 |
|---|---|
| 原厂 ZIP SHA-256 | `2f040d67f7d66283fe5495af52b1f2dde40a02529a77025e60d6e1ad5d66b78b` |
| 候选 ZIP 大小及 SHA-256 | 10,753,875 字节，`f33d1bdfba11a43f55d0cdcacf6f6bae029a122086b8e4f5788bf8948c1a30d5` |
| 归档 | 20 个成员，19 个载荷均通过清单大小与 MD5 校验。18 个非 AP 载荷与原厂逐字节一致 |
| 候选 AP | 9,345,012 字节，距项目上限 9,600,000 字节余 254,988 字节 |
| AP 修改 | 核对 25 处预期修改、7 条启动记录。按构建输入计算的 AP 与包内 AP 逐字节一致 |

## 原厂菜单如何找到选中项

本次用 Capstone 对原厂 `nuttx_ap.bin` 做 Thumb 反汇编，沿打开菜单项、滚轮判断和显示槽位清理三条路径交叉核对。下表第一列的偏移相对 `AppListViewVenus1` 对象。

| 容器 | 原厂指令证据 | 可以确定的用途 |
|---|---|---|
| `+0x04`，每项 20 字节 | `0x1070f71c` 的查询函数在索引落于第一段时按 `0x14` 步长读取字符串 | 内建应用 ID |
| `+0x10`，每项 40 字节 | `0x1070f748` 先从总索引扣除内建应用数，再按 `0x28` 步长读取字符串 | 插件 ID |
| `+0x1c`，每项 40 字节 | 打开选中项和接受滚轮输入前均检查容器是否为空。`0x1071079e` 按 40 字节定位并读取记录内 `+8`。`0x1070ff2a` 每次回退 40 字节，对记录内 `+0x14` 调用清理函数 | 与显示相关的独立槽位。各成员的业务名称、具体子控件类型仍待核实 |

候选源码的 `tio107_menu_from_owner` 先读取内建应用，再读取插件，将自定义入口追加到末尾。已有选中项仍存在时，内建应用按项目标识恢复，插件按 ID 恢复。若原选中项消失，沿用本次从原厂选中索引计算的初值，越界取首项。该源文件的 SHA-256 与构建输入声明相符。 [菜单实现](../firmware-research/strix-public-ip-exyptigy-crown2-r2/src/menu_catalog.c) · [构建输入](../firmware-research/strix-public-ip-exyptigy-crown2-r2/build-inputs.json)

原厂 AP 内的诊断文本将 `0x63` 与 `AppListSync` 关联。控制器分别记录请求、接收推送、对端版本、本地版本、应用数量和 revision。存储模块有替换对端快照失败的文本。这是固件包含的日志模板。本次没有设备事件可证明某次推送已经落盘并改变镜片显示顺序。

## 版本差异与插件接口

12 月 7 日原始静态报告记录，原厂 AP 从 ececwxwv 的 9,193,116 字节增至 exyptigy 的 9,258,876 字节。启动搬运记录用于将 PSRAM 数据定位到运行地址。原生菜单对象由 `AppListView`（`0x24c` 字节）改为 `AppListViewVenus1`（`0x2bc` 字节），滚轮处理移入独立的 `WheelController`。本次原厂代码复核也观察到滚轮判断读取根控件和模态标记，打开菜单项读取当前选中索引。 [原始静态报告](../artifacts/strix-exyptigy-crown2-r2-final-report-20261207.md)

原报告给出 167 个移植符号与 25 个修改位置。三款内置 RNP 的 460 项导入名称均能在目标 Host 表中找到，`RNCTR01` 记录接口合约，`RNIMP02` 关联 ELF 符号索引。32 字节绑定摘要的算法及接口的运行时行为仍待验证。 [符号映射](../artifacts/strix-exyptigy-crown2-r2-symbol-map-20261207.json)

## Android 包与设备收据

本次核算两份已有 554 APK 的完整 SHA-256，均与各自的签名收据一致。普通包和 guarded 专用包各含 8 个 DEX。逐一检查全部 DEX，均未检出 `T10722-CROWN2-R2` 或候选 ZIP 摘要字面量。源码目录已经登记 10722，本轮产物核查只覆盖这两份已有包。 [普通包收据](../artifacts/rayneo-1.0.36-554-device/build-20261207/ordinary-signed-report.json) · [专用包收据](../artifacts/rayneo-1.0.36-554-device/build-20261207/guarded-signed-report.json)

| 北京时间 | 设备观测 |
|---|---|
| 12 月 8 日 08:39 | 手机上的 554 普通包冷启动耗时 1,804 毫秒，可见 Cheater IO。眼镜当时尚在连接中。 [手机收据](../artifacts/rayneo-1.0.36-554-device/device-check-20261208.json) |
| 12 月 8 日 09:25 | A798 显示 `Strix OS 1.0.7.22`、电量 86%。收据将固件传输、刷写和刷后身份验证均记为 false。 [眼镜收据](../artifacts/rayneo-1.0.36-554-device/device-connected-20261208-092536.json) |

## 验收边界

本次完成固件审计、原厂菜单定点反汇编和已有 APK 检查。旧会话中的 22 项恢复检查和 427 项模拟门禁断言沿用历史结果。本次没有签发新版 APK 或操作设备。

实机功能验收仍缺少候选的刷后构建身份与运行记录。菜单最小验收场景是先选中一款插件，在手机上更改顺序，再核对镜片仍选中同一插件、点击后打开正确应用，以及自定义入口仍可用。另需留存重启、重连和表冠操作结果。

个人知识库检索失败（internal），本轮未能检索个人知识库。
