# 原厂 Strix OS 1.0.9.8

[下载原始 ZIP](Strix-OS-1.0.9.8-original.zip) · [SHA256SUMS](SHA256SUMS) · [官方更新卡](official-card.json) · [核验收据](verification.json) · [内部负载清单](OtaFileInfo.json)

2026-12-29 按《安卓固件抓取完整手册》的安卓链路，对最新固件 **1.0.9.8** 复现取得的官方原始 OTA 包，字节未改、未重封装。SHA-256 `2ffc8561cb8574ccc6d1f80e21e9d435374c922a6b0e00b5fed30c57860f2b14`，12,008,782 字节，MD5 `87225bdc1442aa70959d641cdae54ad2`（即官方 CDN 文件名）。解压应有一份 OtaFileInfo.json 和 **25 个载荷**（ZIP 共 26 条目）。AP 负载 `nuttx_ap.bin` 为 **9,791,916 字节**（上一基座 1.0.8.13 为 9,381,736，+410,180）；载荷数由 23 增至 25，新增 `/mnt/nand_resource/cb_fw_venus_new_gb.bin`（141,512 字节）与 `/mnt/nand_resource/i18n.bin`（238,569 字节）两条、无移除；眼镜小应用 `.rnp` 仍为 gold_miner / musechat / mini_block / virtual_pet 四个（与 gqeiolgn 同名同集，内容随固件刷新）。做补丁式构建时地址映射需整套重做，不能平移 gqeiolgn 的偏移。

## 本轮实际验证了哪一步

| 项 | 本轮结果 |
| --- | --- |
| 固件代号 | `taskName = "ROM OTA7 1.0.9.8"`，`packageName = "Strix OS"` |
| 固件版本 | `versionName 0100090008` / `versionCode 100090008`（点分零补齐 01.00.09.0008）|
| Android 宿主 | `com.rayneo.venus.pub` **1.1.10（763）**；卡内 `dependList` 三端门槛 `startVersion 101100763` 与之逐项相符 |
| 手机 / 眼镜 | HUAWEI YAL-AL10，未 root；本轮眼镜未在 App 中连接（显示「暂无眼镜」），探查为匿名签名直发、不依赖眼镜配对 |
| 包大小 | 12,008,782 == 官方 `apkSize` ✔ |
| MD5 | `87225bdc1442aa70959d641cdae54ad2` == 官方 `apkMd5`，且与 CDN 文件名一致 ✔ |
| 内部清单 | OtaFileInfo.json 25 个载荷逐项 Size + MD5 全对（**25/25**），无清单外多余条目 ✔ |
| 刷机 / 真机运行 | **未做**。本包未刷入眼镜，未做同版本回刷或启动验收 |

## 与手册流程的差异（重要）

手册第 5 步的结论是「匿名签名请求永远拿不到卡，必须借 App 账号头」。**本轮该结论不成立**：用手册表 4-1 的华为通道凭证，对 `https://hwxr-o.api.leiniao.com/xrlauncherhwapi/v1/signApi/gray/upgrade` 匿名签名直发（不带任何账号头），一次即返回完整更新卡 `taskId=387`。因此手册第 6、7 步（libapp.so 回环补丁、卸载重签安装、adb reverse 监听抓包、账号头两层重放）**全部未执行**，手机与眼镜零改动。

查询串中 `versionCode` 与 `glassesOsVersion` 须点分零补齐（裸数字会报 40105）；本轮宿主已是 1.1.10(763)，`appVersion` 用其点分形式 `01.01.10.0763`（gqeiolgn 轮为 `01.01.00.0579`）。眼镜固件版本沿用上轮读回的 1.0.7.22（01.00.07.0022）：

```
packageType=firmware&packageName=strix+OS&versionCode=01.00.07.0022
&deviceType=android&appType=RayNeoAI&appVersion=01.01.10.0763
&glassesType=S3&glassesOsVersion=01.00.07.0022
```

官方直链（公开无鉴权，电脑直接下载）：
`https://file-tdp-ffalcon-asia-o.api.leiniao.com/res/58ed7515/thirdapk_87225bdc1442aa70959d641cdae54ad2.zip`

## 收尾

未安装任何改版包、未建 adb reverse、未起监听进程、未卸载或重装 App；手机与眼镜保持官方状态。含网关 AppKey 明文的签名客户端留在本机 `work/gqeiolgn/private/ota_probe.py`（`**/private/` 已被 .gitignore 排除），不入库、不外传。

固件版权归雷鸟官方及原权利人，归档仅作本项目自用研究基座，不重新许可、不外发。原厂包不是整机备份，同版本回刷与救砖能力均未验证；日常使用请走官方 App 的固件更新页。
