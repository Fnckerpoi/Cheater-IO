# 原厂 Android 应用 APK

本目录只收录本机能找到并通过官方 SHA-256 与签名证书核验的原厂 APK。包体较大，所以不放入 Git 历史。

| Android 版本 | Code | 文件 | 大小（字节） | SHA-256 | 安装签名证书 SHA-256 |
| --- | ---: | --- | ---: | --- | --- |
| 1.0.20 | 309 | [RayNeo-AI-1.0.20-309.apk](1.0.20/RayNeo-AI-1.0.20-309.apk) | 441239639 | `05089c96fff1117a0fb9fe8bdc170ba5067bae3c91f8005bbc713440eac09673` | `a5bd909475e5c7441e0ef48ff7ee69efbc594808a60b470a4feb6d30b0340883` |
| 1.0.30 | 523 | [RayNeo-AI-1.0.30-523.apk](1.0.30/RayNeo-AI-1.0.30-523.apk) | 464557132 | `95b31719b7f4e0229a20cb29f3885dcc5a192b9f681b35ee0892accb2100e6d9` | `a5bd909475e5c7441e0ef48ff7ee69efbc594808a60b470a4feb6d30b0340883` |
| 1.0.36 | 554 | [RayNeo-AI-1.0.36-554.apk](1.0.36/RayNeo-AI-1.0.36-554.apk) | 465259379 | `57152458e4f8de32625c0ffaca351315238c6e09460c3729683a47425fc7793e` | `a5bd909475e5c7441e0ef48ff7ee69efbc594808a60b470a4feb6d30b0340883` |

SHA-256 与仓库批准的宿主输入一致；1.0.36 为手机安装包的只读提取并经 SHA-256 核验。四份 APK 的 `com.rayneo.venus.pub` 安装签名都使用同一雷鸟官方证书；309 采用 APK Signature Scheme v2，523 与 554 采用 v3。

有关适配状态、准入摘要和构建流程，见 [Android 宿主版本维护说明](../../android-addon/docs/HOST_UPGRADE_MAINTENANCE.md)。仓库现有本机 APK 中未找到原厂 1.0.5（201）或 1.0.7（230）安装包，因此本目录暂不归档这两个版本。
