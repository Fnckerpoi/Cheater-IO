# AI 助手、自有模型与知识库 / 有问必答模块文档

汇总雷鸟 AI 助手自有模型接入、Cortrix MCP 知识库检索、有问必答（Proactive Hint）增强链路及网络策略排查文档与结构图。

## 当前实现

维护「有问必答」时，检索、生成和整轮等待时限见 [ProactiveHintAugmentor.java](../../android-addon/src/com/turboio/addon/assistant/ProactiveHintAugmentor.java)。Cortrix 请求参数、MCP 会话缓存及 HTTP 连接复用见 [CortrixClient.java](../../android-addon/src/com/turboio/addon/assistant/CortrixClient.java)。[答案稳定性计划的实测基线](../superpowers/plans/2026-11-21-proactive-hint-answer-reliability.md#实测基线)记录了放宽生成时限的原因。

## 文档与图示

| 文件 | 类型 | 说明 |
|---|---|---|
| [DSH_PROACTIVE_BASELINE_AUDIT_20261030.md](DSH_PROACTIVE_BASELINE_AUDIT_20261030.md) | 基线审查 | DSH 主动回报前置基线只读审查 |
| [RAYNEO_CLEARTEXT_FIX_20261029.md](RAYNEO_CLEARTEXT_FIX_20261029.md) | 故障排查 | 雷鸟 AI 助手模型接入明文 HTTP 拦截根因与修复验证 |
| [turboio-assistant-model-kb.svg](turboio-assistant-model-kb.svg) | 架构图（SVG） | 雷鸟 AI 助手、自有模型与 Cortrix 主链路，可编辑图中的有问必答时限为早期值（源文件：[drawio](turboio-assistant-model-kb.drawio) · 位图：[png](turboio-assistant-model-kb.png)） |
| [turboio-proactive-hint-qa.svg](turboio-proactive-hint-qa.svg) | 历史架构图（SVG） | 有问必答早期链路，图中 2.2 秒生成和 18 秒总时限为旧版配置（位图：[png](turboio-proactive-hint-qa.png)） |

## 关联实施计划

- [2026-11-16-proactive-hint-knowledge-retrieval.md](../superpowers/plans/2026-11-16-proactive-hint-knowledge-retrieval.md) — 有问必答知识库检索链路
- [2026-11-21-proactive-hint-answer-reliability.md](../superpowers/plans/2026-11-21-proactive-hint-answer-reliability.md) — 有问必答知识库答案稳定性
