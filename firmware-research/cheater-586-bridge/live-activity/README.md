# FPS-SCADA 广播对照实验 0.4

适用于 iOS 26 及以上版本。此独立应用比较普通扫描和实时活动期间的广播回调。只有手动点击才会开始试验。不连接传感器或眼镜，不解密，不请求推送或定位，不修改已安装的 CheaterIO。

## 构建与签名

打开 `ScanLab.xcodeproj`，选择 ScanLab 方案。CheaterIO 主程序使用 `com.duriea.CheaterIO`。独立实验默认使用 `com.duriea.CheaterIO.ScanLab` 和 `com.duriea.CheaterIO.ScanLab.widget`，避免覆盖主程序。项目级 `SCAN_BUNDLE_ID` 同时决定独立应用和扩展标识。真机需要两者对应同一获准团队并分别签名。工程未预设团队，构建脚本不会注册开发标识。以下命令按当前文件夹为工作目录。

```sh
xcodebuild -project ScanLab.xcodeproj -scheme ScanLab -destination "generic/platform=iOS Simulator" build
xcodebuild -project ScanLab.xcodeproj -scheme ScanLab -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO build
```

## 现场比较

1. 在独立应用内各测一轮普通组、实时活动组。旧版 586 的实测用于参考，独立应用两组在同一个宿主中比较。先停止其他扫描，使用同一台传感器、距离与屏幕条件，保持手机解锁。记录测试开始时间供本地核验工具筛选。
2. 选择「普通扫描」，看到「普通扫描对照组」后才开始计时。前台停留约 20 秒，切到另一应用约 80 秒，回到本应用约 20 秒。点击保存该组统计，确认保存成功。两组之间保持应用进程，不要强制退出。
3. 点击「扫描并开启实时活动」，确认实时活动启动后同样执行一轮，再保存。临时目录的两组文件分别保存，同组后一次保存会覆盖前一次。
4. 未计满 120 秒、活动结束或被移除、蓝牙不可用、二次切后台等情况均不接受为完整对照。系统挂起会推迟结束处理。超过 120 秒后到达的回调一律不计。活动的内容变旧与活动结束分别处理，过期内容不会被当作新计数。状态由应用在可运行时检查，无法证明挂起期间活动每一刻都有效。

## 统计与隐私

仅接受 24 字节且前缀为 FF FF 01 的厂商数据。普通组在第一个匹配的 Core Bluetooth 来源上统计第 4–7 字节的大端计数。保存普通组成功且前后台返回前后的两段前台均有递增，才允许实时活动组开始。实时活动组仅计算同一蓝牙标识的递增，即使其他设备首先出现也不会替换来源。该标识仅在进程内使用，不写入回执，重新开始普通组后旧绑定失效。标识变化或进程重启时需重测两组。

普通组与实时活动组使用同一个随机 UUID 作为本轮批次号。它与设备、用户和传感器身份无关，核验脚本只在内存比对，不输出批次号。跨批次返回 `different-pair`，旧版无批次返回 `unpaired`，均不计算改善幅度。两组使用同一标识不等于传感器身份已认证。

普通组和实时活动组与 586 共用同一份三段统计代码。最长静默包括段首、相邻递增计数之间和段尾。进程处理回调的时间不代表真实采样时间，递增不代表温压有效。锁屏扩展仅接收最近计数的时间。手动保存的 JSON 只含格式、随机批次、组别、连续性、结束原因及分段计数和相对时间。

在已授权连接的 Mac 上，`inspect_baseline.py` 位于随包的 `tools` 目录，仓库内为 `official-addon/ios130-edition/Integration`。以两组测试之前的时间作为 `--since`，填写实际 UTC 偏移。仅在本机传入设备参数，勿发送标识或签名材料。

```sh
python3 -B tools/inspect_baseline.py --lab --device "$DEVICE" --bundle "$SCAN_BUNDLE_ID" --since "$STARTED_AT"
```

为减少两组时长差异，核验工具默认按每段偏离 20/80/20 秒不超过 5 秒筛选，属于本次分析容差。两组前台及返回段均须见递增计数。合格时才列出后台最长静默差值和实时活动组是否低于 10 秒。差值为普通组减实时活动组。相对时长相近无法证明同一环境、同一传感器或有效温压。时间戳仅用于筛选文件保存时间。

`liveGapUnder10s` 仅描述后台段内部。`spanningGap` 还考虑切换处的静默，范围从切入后台前最后一次计数递增到返回前台后的第一次递增。0.4 回执只记录段内末次递增位置及最大间隔，工具据此给出连续静默最大值的保守上下界（毫秒）。`under10s` 为 true 表示上界低于 10 秒，false 表示下界已达 10 秒，null 表示现有记录不足以判定。不能以段内通过替代跨界时效结论。

## 离线自检

```sh
out=$(mktemp -d)
python3 -B build.py "$out" --simulator
python3 -B build.py "$out"
swiftc ActivityState.swift ScanTrial.swift CheckState.swift -o "$out/check"
"$out/check"
"$out/check" --comparison-json
python3 -B tools/test_inspect_baseline.py -v
xcrun simctl install booted "$out/iphonesimulator/ScanLab.app"
xcrun simctl launch --terminate-running-process booted com.duriea.CheaterIO.ScanLab --check-activity
xcrun simctl get_app_container booted com.duriea.CheaterIO.ScanLab data
```

模拟器专用参数通过 ActivityKit 请求、更新并结束实时活动。新建的模拟器数据目录 `Documents/activity-check.json` 应包含 requested、updated、ended。设备构建不含此入口。命令行产生的五份记录均为合成样本，不能作为硬件结果。
