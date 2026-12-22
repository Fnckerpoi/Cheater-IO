# T10822-CROWN2-R2 · Strix OS 1.0.8.22

[实验候选](T10822-CROWN2-R2-lab.zip)仅完成离线编译和审计。未签名、未推送、未刷写、未连接设备。菜单操作、显示和应用运行仍需真机验证。

## 2026-12-22 离线复验

| 对象 | 字节数 | SHA-256 |
| --- | ---: | --- |
| 原厂 AP | 9,472,576 | `d386a2853a879bdbe2086f39681e68757720584780d552fb86de8e217b9cd3d4` |
| CROWN2-R2 模块 | 83,600 | `1e28ff2da52c2edc12047cd1c2cdaf7ca0df995c7645f602e73a5e21da0a03e7` |
| 候选 AP | 9,556,184 | `663e398c5ec8a2255e92d8ebe1253cb909830281be35a2a5cb12f4889832b37a` |
| 候选 ZIP | 11,536,490 | `bf7b05e44c0b15589e4cee060c933282a7471780ea4d49fed391a1b44eb42592` |

模块起点 `0x10a98a40`，按 64 字节对齐。候选 AP 距现有 9,600,000 字节上限还有 43,816 字节。两次构建的模块与完整 ZIP 均逐字节一致。[构建收据](verification.json)和[独立收据](independent-verification.json)分别记录结果。

[独立检查](../../work/port-10822/verify.py)与[兼容性检查](../../work/port-10822/check.py)不调用构建器。包含复打比对时共 471 项，覆盖 24 个 ZIP 成员、23 行清单的大小与 MD5、22 个非 AP 载荷逐字节一致、7 条启动记录、末尾 8 字节、填充与对齐、源码和链接表、24 处跳转目标及类型、1 处尺寸修改、反向恢复原厂 AP。错误分支目标均会拒绝。另已实测候选单字节损坏、误用候选作为原厂基线、Python `-O` 三种拒绝情形。

## 移植依据

以 10813 源码与两版原厂 AP 为输入。[定位记录](../../work/port-10822/bindings.json)保存每项证据，`old` 与 `new` 为地址，`callerPairs`、`oldLoad`、`newLoad`、`newOffset` 为 AP 文件偏移。[链接表](link.ld)含 170 个符号。[构建输入](build-inputs.json)固定 51 个编译单元、23 个 ELF 入口与 25 处编辑。

- 两版分别验证定位窗口唯一性，归一化 Thumb 宽分支位移。对不足 32 字节的窗口另取至少两个原厂调用点，通过 Capstone 验证实际目标与入口。4 个 ITCM 信号量入口内部调用的导入桩移动，已逐一跟踪到实际目标。
- 菜单分配为 `0x3a4`，应用与插件向量步长为 20 和 40 字节，滚轮状态、已选项和弹窗字段分别为 `+0x310`、`+0x388`、`+0x391`。菜单管理器移至 `0x198d0e78`。原有 11 个应用标识均在新版找到，原厂的 4 个 RNP 包原样保留。
- LVGL 全局移至 `0x18523058`，显示链的 `+0x2a0`、图层的 `+0x38` 和 `+0x40`、绘制单元链的 `+0x124` 与内存计数的 `+0x1bc` 和 `+0x1c0` 均有对应指令窗口。
- 两个电池访问函数分别读取 `+0x9c` 的字和 `+0xa1` 的字节。模块通过对应原生函数取值。CE 管理器移至 `0x195df784`，发布槽仍为 `+0x18`。采样、启动和停止的 RAM 位置分别为 `0x196b7608`、`0x196b77a4`、`0x196b776c`。
- 以上依据仅能验证选定的静态接口及布局。无法据此推断全部原生行为、运行时可用内存或设备实际启动结果。

## 从仓库根目录复现

本轮使用 Windows、Python 3.12.14、NumPy 2.3.5、Capstone 5.0.9 和 [Arm LLVM 19.1.5](https://github.com/ARM-software/LLVM-embedded-toolchain-for-Arm/releases/download/release-19.1.5/LLVM-ET-Arm-19.1.5-Windows-x86_64.zip)。官方工具包 SHA-256 为 `f4b26357071a5bae0c1dfe5e0d5061595a8cc1f5d921b6595cc3b269021384eb`。下列命令假设已配置 Python 与依赖，并将解压后的 LLVM 根目录放在 `work/port-10822/llvm`。每次重建指定一个不存在的新目录。

```powershell
$fw = 'firmware-research/strix-1.0.8.22-crown2-r2'
$stock = 'firmware-research/strix-1.0.8.22/stock/Strix-OS-1.0.8.22-original.zip'
$work = 'work/port-10822'
$env:PYTHONPATH = "$work/pylibs"
python -B "$work/check.py"
python -B "$fw/build.py" --stock $stock --llvm-bin "$work/llvm/bin" --out "$work/out-rebuild"
python -B "$fw/build.py" --stock $stock --audit "$fw/T10822-CROWN2-R2-lab.zip"
python -B "$work/verify.py" --rebuild "$work/out-rebuild"
```

只检查已归档候选时，可单独运行 `python -B work/port-10822/verify.py`，此模式不会比较新编译的两份文件。独立检查还需要保留仓库内的 10813 原厂归档与 10813 CROWN2-R2 源码。
