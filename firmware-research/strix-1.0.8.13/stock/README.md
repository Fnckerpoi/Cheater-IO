# 原厂 Strix OS 1.0.8.13

[下载原始 ZIP](Strix-OS-public-ip-gqeiolgn-original-10813.zip) · [SHA256SUMS](SHA256SUMS) · [官方更新卡](official-card.json) · [中文区更新卡](official-card-zh-cn.json) · [核验收据](verification.json) · [内部负载清单](OtaFileInfo.json)

2026-12-13 按《安卓固件抓取完整手册》的安卓链路，对最新固件 **1.0.8.13** 复现取得的官方原始 OTA 包，字节未改、未重封装。SHA-256 `a5ec3bfdae446fdb7bdcdae1c1def7e13c3b76e903258297c02e8510741dccce`，11,344,686 字节，MD5 `41bae08e06232d2872abb68ba5d10d17`（即官方 CDN 文件名）。解压应有一份 OtaFileInfo.json 和 **23 个载荷**（ZIP 共 24 条目）。AP 负载 `nuttx_ap.bin` 为 **9,381,736 字节**（上一基座 1.0.7.22 为 9,258,876，+122,860）；载荷数由 19 增至 23，眼镜小应用 `.rnp` 为 gold_miner / musechat / mini_block / virtual_pet 四个。做补丁式构建时地址映射需整套重做，不能平移 exyptigy 的偏移。

## 本轮实际验证了哪一步

| 项 | 本轮结果 |
| --- | --- |
| 固件代号 | `taskName = "ROM OTA6 1.0.8.13"`，与手机 App 更新卡显示的 `Strix OS 1.0.8.13` 一致 |
| 固件版本 | `versionName 0100080013` / `versionCode 100080013`（点分零补齐 01.00.08.0013）；眼镜当前为 1.0.7.22 / 01.00.07.0022 |
| Android 宿主 | `com.rayneo.venus.pub` **1.1.0（579）官方正式包，未重签**；卡内 `dependList` 三端门槛 `startVersion 101000579` 与之逐项相符 |
| 手机 | HUAWEI YAL-AL10，未 root；眼镜 BLE 已配对连接 |
| 包大小 | 11,344,686 == 官方 `apkSize` ✔ |
| MD5 | `41bae08e06232d2872abb68ba5d10d17` == 官方 `apkMd5`，且与 CDN 文件名一致 ✔ |
| 内部清单 | OtaFileInfo.json 23 个载荷逐项 Size + MD5 全对（**23/23**），无清单外多余条目 ✔ |
| 刷机 / 真机运行 | **未做**。本包未刷入眼镜，未做同版本回刷或启动验收 |

## 与手册流程的差异（重要）

手册第 5 步的结论是「匿名签名请求永远拿不到卡，必须借 App 账号头」。**本轮该结论不成立**：用手册表 4-1 的华为通道凭证 `xr-launcher-hw-api`，对 `https://hwxr-o.api.leiniao.com/xrlauncherhwapi/v1/signApi/gray/upgrade` 匿名签名直发（不带任何账号头），一次即返回完整更新卡 `taskId=316`。因此手册第 6、7 步（libapp.so 回环补丁、卸载重签安装、adb reverse 监听抓包、账号头两层重放）**全部未执行**，手机与眼镜零改动，登录与配对状态保持原样。

实际发出的查询串（`versionCode` 与 `glassesOsVersion` 均须点分零补齐，裸数字会报 40105）：

```
packageType=firmware&packageName=strix+OS&versionCode=01.00.07.0022
&deviceType=android&appType=RayNeoAI&appVersion=01.01.00.0579
&glassesType=S3&glassesOsVersion=01.00.07.0022
```

官方直链（公开无鉴权，电脑直接下载）：
`https://file-tdp-ffalcon-asia-o.api.leiniao.com/res/528dade0/thirdapk_41bae08e06232d2872abb68ba5d10d17.zip`

## 通道与区域说明（未决项只约束依赖它的步骤）

- 主通道 `https://xrlauncher-o.api.leiniao.com/xrlauncherapi/v1/signApi/gray/upgrade` 用手册凭证同参数匿名直发，本轮返回 **nginx 401 Authorization Required**（HTML，非业务信封），未能独立取得 CN 主通道更新卡。
- 同一华为通道加 `region: cn`、`locale: zh-CN` 头后重发：`taskId`、`apkSize`、`apkMd5`、`downloadUrl` **完全不变**，仅 `updateDesc` 由英文变中文（见 official-card-zh-cn.json）。
- 手机 App 内的中文说明另含「新增办公搭子（仅中国大陆地区版本）」与「高德地图步行/骑行导航自动投屏」两条，本轮取到的两个文案版本都没有。据此只记录**文案按通道本地化**，不推断固件内容有区域差异；CN 主通道卡的独立核对列为未验证项。

## 收尾

未安装任何改版包、未建 adb reverse、未起监听进程、未卸载或重装 App；手机与眼镜保持官方状态。含网关 AppKey 明文的签名客户端留在本机 `work/gqeiolgn/private/ota_probe.py`（`**/private/` 已被 .gitignore 排除），不入库、不外传。

固件版权归雷鸟官方及原权利人，归档仅作本项目自用研究基座，不重新许可、不外发。原厂包不是整机备份，同版本回刷与救砖能力均未验证；日常使用请走官方 App 的固件更新页。