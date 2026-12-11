---
id: modules
title: "目录结构与模块地图"
goal: "逐个说明顶层目录与核心模块的职责边界。"
status: needs-review
parent: architecture
sources: []
symbols: []
generated_at: "2026-12-11T06:35:36.748Z"
source_hash: sha256:9dc29c7aec946621a5df796417d3a32cd2bded8840c207ac73cd4eb143bc7eb7
confidence: medium
---

# 目录结构与模块地图



## 这一页回答什么

本页回答：逐个说明顶层目录与核心模块的职责边界。

本页不覆盖：与「目录结构与模块地图」无关的实现细节、其他模块的内部逻辑，以及必须运行仓库才能确认的运行时行为。

## 关键结论

- 「.graphflow/ast-cache/1f4743a912590b954bbc5f7555e2be1e2cd3b09a.json」 是本页涉及的关键文件（角色：core）。（证据：`.graphflow/ast-cache/1f4743a912590b954bbc5f7555e2be1e2cd3b09a.json:1-1`）
- 「.graphflow/ast-cache/0ad4b58d8e0fed07a04c2551a0ab9970202a6dad.json」 是本页涉及的关键文件（角色：core）。（证据：`.graphflow/ast-cache/0ad4b58d8e0fed07a04c2551a0ab9970202a6dad.json:1-1`）

## 设计意图与实现要点

- 本页聚焦「实现」相关实现：覆盖 12 个源码文件，约 2 行。

## 结构与流程

```mermaid
graph TD
  n0["「仓库」"]
  n0 --> n1["「.agents」"]
  n1 --> n2["「.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.5/stock/original_unpacked/pil_algo_up_demo_nand.dll」"]
  n1 --> n3["「.agents/worktrees/tmg51-aa-workbench/docs/screenshots/app-gallery-20260926.png」"]
  n1 --> n4["「.agents/worktrees/tmg51-aa-workbench/official-addon/docs/home-tabs-glass-light.png」"]
  n1 --> n5["「.agents/worktrees/tmg51-aa-workbench/core-probe/Frameworks/CocoaLumberjack.framework/CocoaLumberjack」"]
  n0 --> n6["「.graphflow」"]
  n6 --> n7["「.graphflow/ast-cache/1f4743a912590b954bbc5f7555e2be1e2cd3b09a.json」"]
  n6 --> n8["「.graphflow/ast-cache/0ad4b58d8e0fed07a04c2551a0ab9970202a6dad.json」"]
```

## 实现细节

- `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.5/stock/original_unpacked/pil_algo_up_demo_nand.dll`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/docs/screenshots/app-gallery-20260926.png`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/official-addon/docs/home-tabs-glass-light.png`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/core-probe/Frameworks/CocoaLumberjack.framework/CocoaLumberjack`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/official-addon/docs/knowledge-preview.png`（core）：核心实现文件，承载本页的主要逻辑。。
- `.graphflow/ast-cache/1f4743a912590b954bbc5f7555e2be1e2cd3b09a.json`（core）：核心实现文件，承载本页的主要逻辑。。 证据：`.graphflow/ast-cache/1f4743a912590b954bbc5f7555e2be1e2cd3b09a.json:1-1`
- `.graphflow/ast-cache/0ad4b58d8e0fed07a04c2551a0ab9970202a6dad.json`（core）：核心实现文件，承载本页的主要逻辑。。 证据：`.graphflow/ast-cache/0ad4b58d8e0fed07a04c2551a0ab9970202a6dad.json:1-1`
- `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.5/stock/original_unpacked/pil_algo_vad_demo.dll`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/official-addon/docs/model-preview.png`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/native-navigation/focus/src/official-addon/research/animation-runtime-v1/assets/encoded-v1/anime-idle-192x176-l8.bin`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/native-navigation/src/official-addon/research/animation-runtime-v1/assets/encoded-v1/anime-idle-192x176-l8.bin`（core）：核心实现文件，承载本页的主要逻辑。。
- `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.12-tmg3/assets/animation-frames.l8`（core）：核心实现文件，承载本页的主要逻辑。。

## 源码索引

| 文件 | 作用 | 关键符号 |
| --- | --- | --- |
| `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.5/stock/original_unpacked/pil_algo_up_demo_nand.dll` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/docs/screenshots/app-gallery-20260926.png` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/official-addon/docs/home-tabs-glass-light.png` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/core-probe/Frameworks/CocoaLumberjack.framework/CocoaLumberjack` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/official-addon/docs/knowledge-preview.png` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.graphflow/ast-cache/1f4743a912590b954bbc5f7555e2be1e2cd3b09a.json` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.graphflow/ast-cache/0ad4b58d8e0fed07a04c2551a0ab9970202a6dad.json` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.5/stock/original_unpacked/pil_algo_vad_demo.dll` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/official-addon/docs/model-preview.png` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/native-navigation/focus/src/official-addon/research/animation-runtime-v1/assets/encoded-v1/anime-idle-192x176-l8.bin` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.4.12/native-navigation/src/official-addon/research/animation-runtime-v1/assets/encoded-v1/anime-idle-192x176-l8.bin` | 核心实现文件，承载本页的主要逻辑。 | - |
| `.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.12-tmg3/assets/animation-frames.l8` | 核心实现文件，承载本页的主要逻辑。 | - |

## 未决问题

- 「.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.5/stock/original_unpacked/pil_algo_up_demo_nand.dll」 的运行时行为需要结合日志或实际执行确认。
- 「.agents/worktrees/tmg51-aa-workbench/firmware-research/strix-1.0.5.5/stock/original_unpacked/pil_algo_up_demo_nand.dll」 缺少对应测试，边界行为需要人工确认。