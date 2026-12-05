# Android V2 宿主扩展接入流程

以下命令在 Cheater-IO 的 `android` 分支根目录执行。从已安装的技能启动时，先定位完整的项目工作目录。

## 取得源码与检查

若用户工作区没有项目，先确定不存在的新目录，再克隆：

```sh
git clone --branch android --single-branch https://github.com/Fnckerpoi/Cheater-IO.git <new-directory>
```

进入新 checkout，记录提交版本。不要用同名已有目录作为覆盖目标。克隆失败时报告网络/权限问题，不改 Git 全局配置或关闭证书校验。

## 先验证宿主配置

只需 Node.js。测试使用临时样例验证宿主版本校验和审计结果，可在没有官方 APK 或眼镜时运行。

```sh
node android-addon/tests/HostProfilesTest.mjs
```

Android 构建读取源码中的 `android-addon/README.md` 和 `android-addon/docs/HOST_UPGRADE_MAINTENANCE.md`。iOS 独立 SDK、模拟器、Web 预览及 Codex bridge 的原步骤保存在 [ios-v1 接入流程](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v1/skills/turbo-io/references/bring-up.md)，iOS 宿主扩展见 [ios-v2 构建说明](https://github.com/Fnckerpoi/Cheater-IO/blob/ios-v2/official-addon/README.md)。

## 构建、签名与设备验证

从[雷鸟 AI 官方下载页](https://rayneo.cn/commonPage/venus/appDownload/index_m.html)取得自己有权使用的 APK。用宿主维护指南核对实物的版本、构建号和 SHA-256，所选版本须与已批准的配置匹配。

1. 按 `android-addon/README.md` 的“源码构建”准备 Android SDK、编译工具及测试所需的原厂 APK、固件样例和环境变量。
2. 在仓库根目录依次运行 `bash android-addon/build.sh` 与 `node android-addon/package.mjs /path/to/RayNeo_AI.apk`。记录输出目录和对应宿主版本的 `package-report-<version>.json`。
3. 按用户要求使用自己的 keystore 签名，在指定设备上检查版本、签名和实际运行。宿主沿用官方配对与 ASR，模型和搜索配置在扩展界面填写。

## 验证与交还

记录本次通过的配置测试、源码构建、APK 验包与设备实测。镜片效果以用户在目标设备上的观察为准。
