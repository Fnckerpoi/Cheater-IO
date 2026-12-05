# 构建、校验与自行签名

先阅读 [风险与适配范围](README.md)。以下流程**不会操作眼镜或自动授权刷写**。在仓库根目录执行；所有 `YOUR_*` / `/absolute/...` 都要换成自己的值。无需任何作者私人工程。

## 1. 取得匹配文件并只读校验

```sh
mkdir -p firmware-research/strix-1.0.4.12/native-navigation/work/downloads
gh release download firmware-strix-1.0.4.12-tnv1 --repo Turbo1123/Turbo-IO \
  --dir firmware-research/strix-1.0.4.12/native-navigation/work/downloads
python3 firmware-research/strix-1.0.4.12/native-navigation/verify.py \
  firmware-research/strix-1.0.4.12/native-navigation/work/downloads/StrixOS-1.0.4.12-TurboNavigation-TNV1-EXPERIMENTAL.zip
```

没有 `gh` 也可在 Release 手动下载同名附件。验证精确 ZIP SHA-256、15个成员、AP 哈希、其余13项原厂哈希、清单 Size/MD5 和清单完整哈希。任一不符停止，不改校验常量来绕过。

## 2. 构建配套 iOS 扩展（通常只需本节，无需重编固件）

配套官方 iOS 1.0.5（201）宿主的扩展、打包、测试与签名步骤见 [iOS V2 的 TNV1 构建说明](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v2/firmware-research/strix-1.0.4.12/native-navigation/BUILD.md)。

## 3. 固件源码复现（可选的开发研究）

原始 AP 不是我们的源码；本目录包含原创增量 C 模块、版本锁定的补丁/链接器、符号地址和测试。无需 BES 私有 SDK。**实测编译器为 OHOS clang 15.0.4，LLVM 提交 `39bec79f56c3b5a629e4bacac1dc022e1da552d0`**（DevEco Studio 所带 OpenHarmony native LLVM）。Apple clang21 / Homebrew clang22 产生不同 AP；不可当成此实测版。脚本显式要求 `--llvm`，不依赖机器上同名 `clang` 的偶然顺序；需自行准备这一工具链，仓库不打包工具链。

```sh
gh release download firmware-strix-1.0.4.12-turbophoto-r3 --repo Turbo1123/Turbo-IO \
  --pattern StrixOS-1.0.4.12-ORIGINAL-rollback.zip \
  --dir firmware-research/strix-1.0.4.12/native-navigation/work/downloads
python3 -m venv firmware-research/strix-1.0.4.12/native-navigation/.venv
firmware-research/strix-1.0.4.12/native-navigation/.venv/bin/pip install \
  -r firmware-research/strix-1.0.4.12/requirements.txt
firmware-research/strix-1.0.4.12/native-navigation/.venv/bin/python \
  firmware-research/strix-1.0.4.12/native-navigation/build.py \
  --llvm /Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native/llvm/bin \
  --stock firmware-research/strix-1.0.4.12/native-navigation/work/downloads/StrixOS-1.0.4.12-ORIGINAL-rollback.zip \
  --out firmware-research/strix-1.0.4.12/native-navigation/work/rebuild-01
```

脚本只创建新目录，验证基线，编译，运行九菜单/导航/TDP1 ARM模拟及独立 AP-only 审计；最后要求 AP 与实测版相同。重复运行换新的 `--out`。所有新增文件放在忽略的 `work/`。保留原始生成报告中的 `readyToFlash:false`：它只代表一次离线构建，不能自动授予真机刷写资格。

新 ZIP 因文件时间戳可以不同；**15个成员必须相同**。这不改变手机的整包锁定；手机操作请用 Release 原始 ZIP。若修改源码、参数或工具链得到新 AP，必须重新做完整审查和设备验收，不能沿用本次成功结论。

## 4. 离线测试

```sh
bash firmware-research/strix-1.0.4.12/native-navigation/test.sh
```

此脚本使用 Clang 或 `CC` 指定的 C 编译器，以 ASan/UBSan 运行导航协议与视图生命周期测试。手机传输、OTA 及合成轨迹测试见 [iOS V2 的离线测试](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v2/firmware-research/strix-1.0.4.12/native-navigation/BUILD.md#4-离线测试)。
