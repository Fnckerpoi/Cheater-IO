---
id: config
title: "配置与环境变量"
goal: "列出配置项、环境变量及其默认值与影响范围。"
status: fresh
parent: architecture
sources:
  - .agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py
  - .agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py
  - .agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs
symbols:
  - aa_assets
  - PreparationTest
  - check
  - manifest_patch
  - test_hook_slots_bound_to_audited_source_and_base
  - bounded
  - assets
  - test_real_native_contract
  - createHandler
  - test_audit_member_byte_and_zip_protections
  - main
  - write
generated_at: "2026-12-11T06:35:36.748Z"
source_hash: sha256:6e74d5f9af7387e831cf14efacaa2a0907d97bef57651ce02a3e29b68ad8b01c
confidence: high
---

# 配置与环境变量



## 这一页回答什么

本页回答：列出配置项、环境变量及其默认值与影响范围。

本页不覆盖：与「配置与环境变量」无关的实现细节、其他模块的内部逻辑，以及必须运行仓库才能确认的运行时行为。

## 关键结论

- 配置项 TURBOIO_AA_PAYLOAD_DIR 在 .agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py:24-24 中定义。（证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py:24-24`）
- 配置项 TURBO_NATIVE_INPUTS 在 .agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py:43-43 中定义。（证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py:43-43`）
- 配置项 RAYNEO_CODEX_BINARY 在 .agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs:19-19 中定义。（证据：`.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs:19-19`）
- 「aa_assets」函数定义于 .agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py:17-41。（证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py:17-41`）
- 「PreparationTest」类定义于 .agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py:19-103。（证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py:19-103`）
- 「BridgeError」类定义于 .agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs:11-13。（证据：`.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs:11-13`）

## 设计意图与实现要点

- 本页聚焦「实现」相关实现：覆盖 3 个源码文件，约 418 行。`.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py:1-75`
- `.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py` 属于「实现」相关实现：关键符号包括 aa_assets、manifest_patch、assets；读取配置 TURBOIO_AA_PAYLOAD_DIR。`.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py:1-75`
- `.agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py` 属于「测试」相关实现：关键符号包括 PreparationTest、test_hook_slots_bound_to_audited_source_and_base、test_real_native_contract、test_audit_member_byte_and_zip_protections；读取配置 TURBO_NATIVE_INPUTS。`.agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py:1-104`
- `.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs` 属于「实现」相关实现：关键符号包括 BridgeError、check、bounded、CodexRPC；被 .agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.test.mjs 引用；读取配置 RAYNEO_CODEX_BINARY。`.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs:1-239`
- 从依赖方向看，`.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs` 是入口附近的汇点：共有 1 个文件引用它。`.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs:1-239`

## 结构与流程

```mermaid
graph TD
  n0["「配置」"]
  n0 --> n1["「TURBOIO_AA_PAYLOAD_DIR」"]
  n0 --> n2["「TURBO_NATIVE_INPUTS」"]
  n0 --> n3["「RAYNEO_CODEX_BINARY」"]
```

## 实现细节

- `.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py`（core）：关键符号 `aa_assets`、`manifest_patch`、`assets`；读取配置 `TURBOIO_AA_PAYLOAD_DIR`。 证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py:1-75`
- `.agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py`（test）：关键符号 `PreparationTest`、`test_hook_slots_bound_to_audited_source_and_base`、`test_real_native_contract`、`test_audit_member_byte_and_zip_protections`、`write`、`test_cli_unknown_and_overwrite_fail_closed`；读取配置 `TURBO_NATIVE_INPUTS`。 证据：`.agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py:1-104`
- `.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs`（core）：关键符号 `BridgeError`、`check`、`bounded`、`CodexRPC`、`TaskBridge`、`createHandler`；读取配置 `RAYNEO_CODEX_BINARY`；被 1 个文件引用。 证据：`.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs:1-239`

## 源码索引

| 文件 | 作用 | 关键符号 |
| --- | --- | --- |
| `.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py` | 核心实现文件，承载本页的主要逻辑。 | `aa_assets` |
| `.agents/worktrees/tmg51-aa-workbench/android-addon/tests/Tmig1PreparationTest.py` | 测试文件，用于验证行为与边界条件。 | `PreparationTest` |
| `.agents/worktrees/tmg51-aa-workbench/codex-bridge/bridge.mjs` | 核心实现文件，承载本页的主要逻辑。 | `BridgeError` |

## 未决问题

- 「.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py」 的运行时行为需要结合日志或实际执行确认。
- 「.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py」 缺少对应测试，边界行为需要人工确认。
- 「.agents/worktrees/tmg51-aa-workbench/android-addon/addon_assets.py」 的调用方分布尚未完全确认。