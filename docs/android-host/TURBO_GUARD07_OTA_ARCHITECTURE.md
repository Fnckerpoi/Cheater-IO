# Turbo Android OTA 架构与调用链 · GUARD-07 / TAP1-TEST-01

**插件决定哪份固件、哪一副眼镜和哪一次发送可以放行。官方 Android 更新器负责下载、解压和发起安装，眼镜按需索取负载分片、执行安装。** 插件里的「授权：1」表示下一条合规的官方开始请求可以通过。真正触发传输的是官方更新页的「开始安装」，手机端结束结果保护还需要人工回查。[发布说明][release] · [插件按钮与绑定][buttons] · [开始请求判定][start]

本文固定在标签 `android-105-guard07-tap1-test01`、提交 `67ac6e2d2d592985ef70ce4aac56bb122f0bdf19`。手机宿主为 RayNeo AI **1.0.5（201）**，眼镜基线为 **Strix OS 1.0.4.12**，候选为 **TAP1-TEST-01**。下文源码链接均指向该提交。[发行提交][commit] · [版本与实测记录][logs]

## 发行 APK 走哪条入口

`MainActivity.onPostResume` 触发 `TurboAddon.install`，初始化 OTA 桥接。用户从 `EditorialUI.home` 点「实验固件升级 · 默认锁定」后进入 `OtaUI.show`。同一份源码保留三种构建，读调用链时先看构建标记。[宿主回调][hostResume] · [初始化][init] · [首页入口][home] · [页面分流][ui]

| 构建 | 页面与动作 | 谁能发起安装 |
| --- | --- | --- |
| **本次公开 GUARD-07** | `official-ota-guarded.txt` 选中 `OfficialOtaBridge.show`，页面提供固件下载来源、只读预检、单次授权和回查。 | 官方更新页发起，`OfficialOtaGate` 判定能否入队。[构建标记][marker] · [按钮绑定][buttons] |
| 官方下载准备版 | `official-ota-preparation.txt` 选中 `OfficialOtaPreparation`，用于验证手机下载、解压和目录。 | 此配置只放行只读 OTA 帧。[准备版队列规则][prepare] |
| 普通实验构建 | 前两种构建标记均未命中，页面显示「4 · 开始一次升级」。 | 此分支由 `OtaController.start → OtaSession.start → send` 主动发起。[页面绑定][ui] · [开始函数][legacy] |

公开 APK 的 ZIP 中央目录含 1 个 `assets/turboio/official-ota-guarded.txt`，准备版标记计数为 0，对应 `OfficialOtaBridge` 分支。构建时将宿主更新查询接到手机本机来源，并在原厂 SDK 消息队列、文件发送口和事件回调接入扩展。官方安装页随宿主二进制提供。从公开源码可定位的发送入口是 `OfficialOtaBridge.allowQueue`，放行后进入原队列方法。[发布构建说明][build] · [查询来源适配][route] · [队列包装][hook] · [事件交接][event]

## 从手机选包到眼镜安装

```mermaid
sequenceDiagram
    actor U as 用户
    participant E as 插件桥接<br/>OfficialOtaBridge.java
    participant F as 固件来源<br/>OfficialOtaFeed.java · OtaPackage.java
    participant H as 官方更新页与 SDK<br/>ota-hooks.mjs
    participant G as OTA 门禁<br/>OfficialOtaGate.java
    participant X as 眼镜端<br/>Strix OS

    rect rgb(240, 240, 245)
        Note over U,X: 插件入口与本机供包 · LOCKED
        U->>E: EditorialUI.java home() → OtaUI.java show()
        E->>E: 命中 GUARD 标记 → OfficialOtaBridge.show()
        E->>F: DocumentPicker.java pick() → OfficialOtaFeed.arm()
        F->>F: OtaPackage.verify() 校验 ZIP 与 15 个成员
        Note over F,H: 构建时 official-ota-source.mjs 的 patchAndroidSource() 配置本机来源
        H->>F: HTTP 查询更新元数据并下载 ZIP
        F-->>H: OfficialOtaFeed.reply() 返回 JSON 与 ZIP（支持 Range）
        H->>H: 官方更新器解压到准备目录
    end

    rect rgb(245, 240, 240)
        Note over U,X: 只读预检与单次授权 · LOCKED → ARMED
        U->>E: OfficialOtaBridge.inspect()
        E->>F: OfficialOtaBridge.freeze() → OtaPackage.freezeDirectory()
        E->>H: OfficialOtaBridge.sendReadOnly(1/2/11)
        H->>X: 查询版本、电量、空闲
        X-->>H: messageReceived 设备回执
        H->>E: ota-hooks.mjs 的 EVENT_GUARD 调用 observe()
        E->>G: OfficialOtaGate.inbound() 关联三项回执（15 秒）
        U->>E: OfficialOtaBridge.authorize()
        E->>F: 再次调用 OtaPackage.freezeDirectory()
        Note over E,G: 要求 OtaService.java 的 alive() 通过，NativeTransfer.java 的 acquireMessages() 成功
        E->>G: OfficialOtaGate.arm() · ARMED（15 分钟）
    end

    rect rgb(240, 245, 240)
        Note over U,X: 官方发起安装 · ARMED → STARTING
        U->>H: 点击官方「开始安装」
        H->>X: 官方流程经门禁发送空间查询（type 3）
        X-->>H: 返回空间回执
        H->>E: EVENT_GUARD → OfficialOtaBridge.observe()
        E->>G: OfficialOtaGate.inbound() 记录空间回执
        H->>E: queueHook() 包装的队列调用 OfficialOtaBridge.allowQueue()
        E->>G: OfficialOtaGate.outbound() 检查 Mode 2 开始帧
        Note over E,G: 四项合格回执均在 120 秒内，journal.starting() 同步写入 START_INTENT
        G-->>H: 放行一次，进入 STARTING
        H->>X: 经 turboioOriginal_o() 入队发送
    end

    rect rgb(240, 240, 250)
        Note over U,X: 版本、清单与分片 · VERSION → MANIFEST → TRANSFER → INSTALLING
        X-->>H: 开始回执 Result=true
        H->>E: OfficialOtaBridge.observe()
        E->>G: OfficialOtaGate.inbound() 进入 VERSION
        loop 依次索取版本、清单，再逐片索取负载
            X->>H: 请求 type 5 / 6 / 7
            H->>E: EVENT_GUARD → OfficialOtaBridge.observe()
            E->>G: OfficialOtaGate.inbound() 登记待响应请求
            H->>E: OfficialOtaBridge.allowQueue() 检查待发送响应
            E->>G: OfficialOtaGate.outbound() 校验响应
            Note over F,G: 分片用 OtaPackage.slice() 取冻结字节比对，cover() 累计 AP 覆盖
            G-->>H: 响应符合请求与冻结内容时放行
            H-->>X: 经 turboioOriginal_o() 入队发送响应
        end
        X-->>H: 安装阶段信号（type 9）
        H->>E: OfficialOtaBridge.observe()
        E->>G: OfficialOtaGate.inbound() 检查待响应分片与 AP 覆盖
        Note over G,X: 无待响应分片且 AP 全覆盖时进入 INSTALLING
    end

    rect rgb(250, 245, 240)
        Note over U,X: 自然重启、回查与解除结果保护
        U->>E: 确认眼镜自然回首页 → OfficialOtaBridge.readback()
        Note over E,G: OtaRecoveryGuard.java 的 confirmHome() / allowed() 核对保护期 120 秒及同眼镜稳定连接 2 秒
        E->>H: OfficialOtaBridge.sendReadOnly(1/11)
        H->>X: 查询版本与空闲
        X-->>H: 返回同一眼镜的新回执
        H->>E: OfficialOtaBridge.observe()
        E->>G: OfficialOtaGate.inbound() 记录回执
        U->>E: 核对镜片「显示TEST」 → OfficialOtaBridge.release()
        E->>G: OfficialOtaGate.freshBoot() 检查 60 秒内的合格回执
        E->>E: 同步清除 pending
        E->>G: OfficialOtaBridge.newGate() 回到 LOCKED（授权 0）
        E->>E: NativeTransfer.releaseMessages() → OtaService.finish()
    end
```

### 下载和目录为什么各验证一次

1. **选包与供包。** `DocumentPicker.pick → OfficialOtaFeed.arm → OtaPackage.verify`。插件复制选中的 ZIP，在本机核对固定大小、整包 SHA-256、每个成员的名称、大小和摘要，再核对清单。通过后，在回环地址 `127.0.0.1:18794` 开放 15 分钟。匹配 Android / S3 / 对应 Strix OS 基线的固件查询才获得元数据和临时下载地址。官方更新器可整包或按 HTTP Range 下载。[入口][buttons] · [本机供包][feed] · [查询与分段响应][http] · [整包验证][verify]
2. **固件包里有什么。** ZIP 为 9,320,672 字节，包含 14 个负载和 1 份 `OtaFileInfo.json`。相对原厂，`nuttx_ap.bin` 改为 9,590,856 字节，清单更新该项的大小和 MD5，另外 13 个负载保持原样。眼镜拿到的是它请求的成员区间。“仅 AP 有改动”描述包内容，实际写哪些分区由设备安装器决定。[成员固定值][pins] · [清单核验][verify] · [固件差异与标记][firmware]
3. **验官方准备目录。** `OfficialOtaBridge.inspect → freeze → OtaPackage.freezeDirectory`。在应用的 `files/ota` 和 `app_flutter/ota` 两个位置中，只接受一处对应版本的目录，核对全部 15 个成员。预检时的快照只用于查验。`authorize` 再次读取并冻结目录，将第二份快照交给门禁。此后逐片与内存快照比较，磁盘文件后续变化也无法改变比较基准。[目录选择与预检][inspect] · [成员冻结][freeze] · [授权入口][authorize]

### 预检、授权、开始是三个时点

| 时点 | 判定与调用 | 产生的状态 |
| --- | --- | --- |
| 插件只读预检 | `inspect` 经 SDK 查询版本（1）、电量（2）、空闲（11）。版本须匹配，启动校验为 `idle` 且已确认，设备支持 `files`。电量至少 50%，空闲返回真。请求与回执的关联窗口为 15 秒。 | 目录 15/15，加上三项真实回执。此时仍是 `LOCKED`。[预检][inspect] · [回执判定][reply] |
| 插件单次授权 | `authorize` 核对输入的 `TAP1-TEST-01`、同一眼镜、宿主前台及预检有效期。重新冻结目录、确认 `OtaService` 已就绪并取得消息通道独占权后，调用 `gate.arm`。 | `ARMED`，授权最长 15 分钟，与下载窗口独立计时。退后台撤销未使用授权。[授权][authorize] · [消息独占][lease] · [生命周期][attach] |
| 官方点击开始 | `allowQueue → gate.outbound` 处理文件模式开始请求（type 4 / Mode 2）。除版本、电量、空闲，**还要求空间回执（3）通过**，四项均在 120 秒内。先同步写入 `pending=true`、设备摘要、候选摘要及 `START_INTENT`，写入成功才消耗授权并放行。 | `STARTING`，结果保护生效。此时传输仍需眼镜确认开始。[开始条件][start] · [持久记录][journal] |

只在 `ARMED` 且宿主处于前台时，`OfficialOtaPreflightPoll` 刷新空闲（每 10 秒）、版本和电量（各 60 秒），避开仍在等待回执的同类请求。空间查询由官方流程触发。开始帧获准、离开 `ARMED` 即停止这组轮询。120 秒衡量的是预检证据的新鲜度。[轮询实现][poll] · [有效期][gatePre] · [官方开始流程][officialStart]

## 发送、回执与状态机

出站时，`allowQueue` 核对 `MARS_FOTA` 和目标设备，对待发送字节作副本，再调用 `OfficialOtaGate.outbound`。通过后由原厂队列发送。入站时，SDK 的 `messageReceived` 先交给 `OfficialOtaBridge.observe → gate.inbound` 检查同一设备的业务 9 回执，再继续原有 Flutter 事件分发。`OtaService` 提供前台服务，`NativeTransfer` 管理消息独占。处于授权或结果待核对期间，通用文件发送及语音、录音、字幕等列入冲突清单的业务会被拦截。[出站与入站适配][queue] · [文件和事件入口][incoming] · [宿主分发顺序][event] · [前台服务][service]

`OtaFrame` 将业务 9 的 RNLink 消息解成类型、JSON 与可选二进制。门禁比较版本与清单时使用规范化 JSON，比较分片时直接比较二进制字节。[帧解码][frame] · [内容比较][tx]

| 阶段 | 推进条件 |
| --- | --- |
| `STARTING → VERSION` | 眼镜对开始请求返回肯定回执。随后由眼镜索取版本，门禁核对宿主的版本响应。[设备回执][rx] |
| `VERSION → MANIFEST → TRANSFER` | 宿主按已观察到的设备请求依次回复版本和清单，清单必须等于冻结候选的清单。[出站判定][tx] |
| `TRANSFER` | 每次只接受一个待响应的分片请求。名称、偏移、长度与请求相符，二进制与冻结成员的对应区间逐字节相等，才放行。单片最大 51,200 字节。AP 覆盖按区间并集计算，重复区间只计一次。[分片判定][tx] · [覆盖统计][coverage] |
| `TRANSFER → INSTALLING` | 眼镜上报安装阶段（type 9），没有未响应分片，且 AP 的 9,590,856 字节已全部覆盖。进度事件只供观察。[安装信号][rx] |
| `LOCKED` 或 `UNKNOWN` | 开始前授权失效会回锁。开始后若传输中断、响应超时或分片不匹配，则进入 `UNKNOWN` 并保留结果保护。进程重启读到 `pending`，匹配原设备后恢复到 `UNKNOWN`，不会自动重发。[失败转移][failure] · [进程恢复][journal] |

## 眼镜重启后怎样收尾

`INSTALLING` 表示手机已观察到安装阶段。**官方安装会话结束、设备重新连接、手机解除结果保护，是三个不同事件。** 在 GUARD-07 中，用户先确认眼镜已自然回首页。恢复对象建立至少 120 秒、同一眼镜稳定连接至少 2 秒后，`readback` 才提交版本和空闲两项查询。用户核对镜片菜单「显示TEST」后，`release` 复核设备身份及 60 秒内的两项合格回执，持久化清除 `pending`、释放消息通道并结束前台服务。最终显示 **`LOCKED / 授权 0 / 结果保护未开始`**，官方日常业务恢复通行。[恢复计时][recovery] · [只读回查][readback] · [解除保护][releaseGuard]

定位停在哪一步，可先看插件状态中的 `phase`、三项预检和空间证据、首个拦截原因、分片计数与 AP 覆盖。目录 15/15 说明手机准备完毕。分片与覆盖说明出站内容通过核验。眼镜是否启动了这份候选，还要看自然重启、设备回执和镜片标记。该版本保留原基线版本号。[状态导出][diag] · [发行验收说明][finish]

## 验证范围

- **发布方实测（2026-09-27）。** Samsung Fold3 / Android 15、RayNeo AI 1.0.5（201）私用 GUARD-07 与研究眼镜完成一次刷写。记录为 Mode 2 放行 1 次、279 片通过内容校验、AP 覆盖 9,590,856 / 9,590,856 字节、零拦截。发布方记录用户确认成功启动并在释放保护后恢复官方业务。公开 APK 由该构建派生，发布方说明 OTA 核心相同，公开包未再做实刷验收。[原始验收记录][logs] · [Release][release]
- **本次复核。** 在标签源码和发布 ZIP 上离线复跑，宿主队列包装 14 项、供包 301 项、门禁 425 项、预检轮询 132 项、恢复保护 22 项通过。目录测试在 Windows 创建符号链接时中止，该套未完整通过。另用发布 ZIP 验证了正常目录可冻结、修改磁盘副本不影响已冻结字节、再次冻结会拒绝被修改的成员。本次验证覆盖手机侧代码与模拟帧，未执行设备安装。[标签测试入口][tests]

[release]: https://github.com/Turbo1123/Turbo-IO/releases/tag/android-105-guard07-tap1-test01
[commit]: https://github.com/Turbo1123/Turbo-IO/commit/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19
[firmware]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/firmware-research/strix-1.0.4.12/tap1/README.md#L11
[frame]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaFrame.java#L19
[hostResume]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/package.mjs#L38
[officialStart]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/docs/INSTALL_AND_FLASH.md#L40
[build]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/README.md#L28
[marker]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/package-official-ota-preparation.py#L22
[route]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/official-ota-source.mjs#L15
[init]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/TurboAddon.java#L54
[home]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/EditorialUI.java#L52
[ui]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaUI.java#L5
[prepare]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaPreparation.java#L26
[legacy]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaController.java#L49
[buttons]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L157
[feed]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaFeed.java#L22
[http]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaFeed.java#L59
[verify]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaPackage.java#L34
[pins]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaPackage.java#L10
[freeze]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaPackage.java#L53
[inspect]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L113
[authorize]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L133
[lease]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/NativeTransfer.java#L31
[service]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaService.java#L5
[poll]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaPreflightPoll.java#L6
[gatePre]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaGate.java#L49
[reply]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaGate.java#L97
[start]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaGate.java#L69
[journal]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L52
[queue]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L77
[incoming]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L98
[hook]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/ota-hooks.mjs#L10
[event]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/package.mjs#L64
[tx]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaGate.java#L82
[rx]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaGate.java#L110
[coverage]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaGate.java#L121
[failure]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaGate.java#L37
[attach]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L39
[recovery]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OtaRecoveryGuard.java#L29
[readback]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L170
[releaseGuard]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L181
[diag]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/src/com/turboio/addon/OfficialOtaBridge.java#L153
[logs]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/docs/INSTALL_AND_FLASH.md#L79
[finish]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/docs/INSTALL_AND_FLASH.md#L51
[tests]: https://github.com/Turbo1123/Turbo-IO/blob/67ac6e2d2d592985ef70ce4aac56bb122f0bdf19/android-addon/build.sh#L34
