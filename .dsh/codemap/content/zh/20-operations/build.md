---
id: build
title: "构建、运行与测试"
goal: "说明依赖安装、构建命令、运行方式与测试入口。"
status: fresh
parent: overview
sources:
  - .agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts
  - .agents/worktrees/tmg51-aa-workbench/core-probe/Vendor/opus-1.5.2/CMakeLists.txt
  - .agents/worktrees/tmg51-aa-workbench/dashboard-service/pyproject.toml
  - .agents/worktrees/tmg51-aa-workbench/esp32-scada/CMakeLists.txt
  - .agents/worktrees/tmg51-aa-workbench/esp32-scada/main/CMakeLists.txt
  - .agents/worktrees/tmg51-aa-workbench/examples/macos-existing-bond/requirements.txt
  - .agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/requirements.txt
  - .agents/worktrees/tmg51-aa-workbench/harmony-sdk/entry/src/main/cpp/CMakeLists.txt
symbols: []
generated_at: "2026-12-11T06:35:36.748Z"
source_hash: sha256:402fb9cea879fa5394e247354c72ed0ec7500cf7efdfb04944e684a436487967
confidence: high
---

# 构建、运行与测试



## 这一页回答什么

本页回答：说明依赖安装、构建命令、运行方式与测试入口。

本页不覆盖：与「构建、运行与测试」无关的实现细节、其他模块的内部逻辑，以及必须运行仓库才能确认的运行时行为。

## 关键结论

- 「.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts:1-195`）
- 「.agents/worktrees/tmg51-aa-workbench/dashboard-service/pyproject.toml」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/dashboard-service/pyproject.toml:1-24`）
- 「.agents/worktrees/tmg51-aa-workbench/examples/macos-existing-bond/requirements.txt」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/examples/macos-existing-bond/requirements.txt:1-5`）
- 「.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/requirements.txt」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/requirements.txt:1-2`）
- 「.agents/worktrees/tmg51-aa-workbench/core-probe/Vendor/opus-1.5.2/CMakeLists.txt」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/core-probe/Vendor/opus-1.5.2/CMakeLists.txt:1-744`）
- 「.agents/worktrees/tmg51-aa-workbench/esp32-scada/CMakeLists.txt」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/esp32-scada/CMakeLists.txt:1-3`）
- 「.agents/worktrees/tmg51-aa-workbench/esp32-scada/main/CMakeLists.txt」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/esp32-scada/main/CMakeLists.txt:1-10`）
- 「.agents/worktrees/tmg51-aa-workbench/harmony-sdk/entry/src/main/cpp/CMakeLists.txt」 是本页涉及的关键文件（角色：config）。（证据：`.agents/worktrees/tmg51-aa-workbench/harmony-sdk/entry/src/main/cpp/CMakeLists.txt:1-15`）

## 设计意图与实现要点

- 本页聚焦「应用」相关实现：覆盖 8 个源码文件，约 998 行。`.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts:1-195`

## 结构与流程

```mermaid
graph TD
  n0["「构建与运行」"]
  n0 --> n1["「.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts」"]
  n0 --> n2["「.agents/worktrees/tmg51-aa-workbench/dashboard-service/pyproject.toml」"]
  n0 --> n3["「.agents/worktrees/tmg51-aa-workbench/examples/macos-existing-bond/requirements.txt」"]
  n0 --> n4["「.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/requirements.txt」"]
  n0 --> n5["「.agents/worktrees/tmg51-aa-workbench/core-probe/Vendor/opus-1.5.2/CMakeLists.txt」"]
  n0 --> n6["「.agents/worktrees/tmg51-aa-workbench/esp32-scada/CMakeLists.txt」"]
  n0 --> n7["「.agents/worktrees/tmg51-aa-workbench/esp32-scada/main/CMakeLists.txt」"]
  n0 --> n8["「.agents/worktrees/tmg51-aa-workbench/harmony-sdk/entry/src/main/cpp/CMakeLists.txt」"]
```

## 实现细节

- `.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts:1-195`
- `.agents/worktrees/tmg51-aa-workbench/dashboard-service/pyproject.toml`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/dashboard-service/pyproject.toml:1-24`
- `.agents/worktrees/tmg51-aa-workbench/examples/macos-existing-bond/requirements.txt`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/examples/macos-existing-bond/requirements.txt:1-5`
- `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/requirements.txt`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/requirements.txt:1-2`
- `.agents/worktrees/tmg51-aa-workbench/core-probe/Vendor/opus-1.5.2/CMakeLists.txt`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/core-probe/Vendor/opus-1.5.2/CMakeLists.txt:1-744`
- `.agents/worktrees/tmg51-aa-workbench/esp32-scada/CMakeLists.txt`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/esp32-scada/CMakeLists.txt:1-3`
- `.agents/worktrees/tmg51-aa-workbench/esp32-scada/main/CMakeLists.txt`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/esp32-scada/main/CMakeLists.txt:1-10`
- `.agents/worktrees/tmg51-aa-workbench/harmony-sdk/entry/src/main/cpp/CMakeLists.txt`（config）：构建、依赖或配置相关文件，决定运行与打包方式。。 证据：`.agents/worktrees/tmg51-aa-workbench/harmony-sdk/entry/src/main/cpp/CMakeLists.txt:1-15`

## 源码索引

| 文件 | 作用 | 关键符号 |
| --- | --- | --- |
| `.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |
| `.agents/worktrees/tmg51-aa-workbench/dashboard-service/pyproject.toml` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |
| `.agents/worktrees/tmg51-aa-workbench/examples/macos-existing-bond/requirements.txt` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |
| `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/requirements.txt` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |
| `.agents/worktrees/tmg51-aa-workbench/core-probe/Vendor/opus-1.5.2/CMakeLists.txt` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |
| `.agents/worktrees/tmg51-aa-workbench/esp32-scada/CMakeLists.txt` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |
| `.agents/worktrees/tmg51-aa-workbench/esp32-scada/main/CMakeLists.txt` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |
| `.agents/worktrees/tmg51-aa-workbench/harmony-sdk/entry/src/main/cpp/CMakeLists.txt` | 构建、依赖或配置相关文件，决定运行与打包方式。 | - |

## 未决问题

- 「.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts」 的运行时行为需要结合日志或实际执行确认。
- 「.agents/worktrees/tmg51-aa-workbench/android-addon/aa-embedded/source/android/app/build.gradle.kts」 缺少对应测试，边界行为需要人工确认。