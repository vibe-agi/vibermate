# 协议转换：Claude Code 到 OpenAI Responses

ViberMate 支持将 Claude Code 发出的 Anthropic Messages 请求转换为 OpenAI
Responses 请求（`anthropic-messages-to-openai-responses`），再将上游的
Responses 事件流转换回 Anthropic Messages SSE 流。本地存储的原始报文证据保持
原样，转换仅在 Exchange 协议边界发生。

## 字段映射与转换提示（`TranslationNotice`）

每一项近似处理或未转发字段都会生成结构化的 `TranslationNotice`，可在
**查看影响（试运行）** 和会话请求详情中查看。

| 客户端特性 | OpenAI Responses 映射 | 提示代码 |
| --- | --- | --- |
| 系统提示块 | 转为前置 `developer` 消息（或按配置写入 `instructions`） | — |
| `x-anthropic-billing-header` 计费行 | 编码前剥离，不发往上游 | `client_attribution_not_forwarded` |
| 对话中途的 `role: "system"` 消息 | 规范化为 `developer` 消息 | `system_role_normalized` |
| 工具调用前 / 最终回复的助手文本 | 推断 `phase: "commentary"` / `"final_answer"` | `message_phase_inferred` |
| Claude 会话与子 Agent ID | 单向哈希为 `prompt_cache_key: "vm1-..."`（ChatGPT 同步写入 `Session-Id`） | `prompt_cache_key_derived` |
| `thinking`（`adaptive` / `enabled`） | 请求 `include: ["reasoning.encrypted_content"]`、`reasoning.summary: "auto"` 并映射推理强度 | `thinking_budget_not_forwarded`（指定 `budget_tokens` 时） |
| `thinking`（`disabled`） | 使用最低推理强度（`low`） | `thinking_mode_not_forwarded` |
| 带 ViberMate `vmr1.` 封装的历史思考块 | 模型与账号绑定一致时回放为 Responses `reasoning` 项 | — |
| 外部签名 / 绑定不匹配 / 已拒收的思考块 | 丢弃不回放 | `reasoning_not_replayed` |
| 工具定义（含 `$schema`、`$id`） | OpenAI API 放入顶层 `tools`，ChatGPT 放入 `additional_tools`，并移除顶层 `$schema`/`$id` | `tool_schema_normalized` |
| 未加载的 `defer_loading: true` 工具 | 省略，直到被 `tool_reference` 加载 | `deferred_tool_not_forwarded` |
| `tool_result` 中的 `tool_reference` | 转为 `Loaded tool: <name>` 文本行（ChatGPT 同时追加 `additional_tools` 项） | `tool_reference_encoded` |
| `tool_result.is_error: true` | 若未标记错误则自动添加 `Tool error: ` 前缀 | `tool_error_flag_encoded` |
| `max_tokens` >= 32000（或 ChatGPT 任意值） | 省略，交由上游默认上限处理 | `max_output_tokens_not_forwarded` |
| `temperature` / `top_p` / `stop_sequences` | 在推理模型配置中丢弃 | `sampling_not_forwarded`、`stop_sequences_not_forwarded` |
| `cache_control` 断点 | 丢弃（Responses 依赖 `prompt_cache_key` 自动缓存） | `cache_control_not_forwarded` |
| `metadata.user_id` / `diagnostics` / `safeguards` | 丢弃，不发往上游（Auto 模式安全分类器会返回不支持提示） | `metadata_not_forwarded`、`diagnostics_not_forwarded`、`safeguards_not_served` |
| Anthropic 托管工具（如 `web_search`） | 按请求形态拒收或省略 | `hosted_tool_not_forwarded` |
| 内联 `text/plain` 文档 | 包装为 `<document>` 文本块 | `document_converted` |
| 上游输出引用/注释 | 不转发至 Anthropic 事件流 | `citations_not_forwarded` |

## 本地 `count_tokens` 估算

`POST /v1/messages/count_tokens` 由 ViberMate 在本地直接回答，不请求 OpenAI。
估算复用与正式编码完全一致的 Responses 计划器（`internal/tokenestimate`），因此
统计结果严格对应实际将发送的内容（不含已剥离的计费行、未加载延迟工具及无法回放的
外部思考块）。

## 错误分类与 Claude Code 自动恢复

上游 HTTP 拒绝及流内失败（`response.failed` / `error`）会被归类为封闭词表的
`ProviderError`，再渲染为 Anthropic Messages 原生错误，确保 Claude Code 触发
正确的恢复逻辑且不泄漏上游原始文案：

| 上游错误 | Anthropic 状态与类型 | 响应头与 Claude Code 行为 |
| --- | --- | --- |
| `context_length_exceeded` / 上下文超长 | `400 invalid_request_error` | `X-Should-Retry: false`；返回 token 差值或 `capability_rejected: prompt_too_long` 触发压缩 |
| `invalid_encrypted_content` | `400 invalid_request_error` | `X-Should-Retry: false`；返回 `capability_rejected: thinking_signature` 并记住该摘要，重试时自动丢弃 |
| 不支持的图片或 PDF | `400 invalid_request_error` | `X-Should-Retry: false`；`capability_rejected: image_block` / `document_block` |
| `rate_limit_exceeded`（429） | `429 rate_limit_error` | 透传 `Retry-After`，引导 Claude Code 退避重试 |
| `insufficient_quota` / `credit_balance_exhausted` | `429 rate_limit_error` | `X-Should-Retry: false`；立即停止，避免无意义重试循环 |
| ChatGPT `usage_limit_reached`（429） | `429 rate_limit_error` | `X-Should-Retry: false` 且根据 `resets_in_seconds`/`resets_at` 附带 `Retry-After` 与本地重置时间 |
| ChatGPT `usage_not_included`（400/403） | `403 permission_error` | `X-Should-Retry: false`；提示检查账号或模型映射 |
| `server_is_overloaded` / `slow_down`（503/529） | `529 overloaded_error` | 可重试，保留 `Retry-After` |
| 上游 5xx / 超时 | `5xx api_error` / `504 timeout_error` | 由 Claude Code 按常规退避重试 |

## 转换路由上的隐私特性

在 Anthropic Messages 到 OpenAI Responses 的转换路由中，多项 Claude 专属标识
默认不会到达上游服务商：

- `x-anthropic-billing-header` 计费行（含 `cc_prompt_id`）已被剥离。
- `metadata.user_id`（含 `device_id`、`account_uuid`、原始 `session_id`）不会被发送。
- `Anthropic-*`、`X-Claude-Code-*`、`X-Stainless-*` 客户端请求头不会被转发。
- Claude 会话与子 Agent ID 会经 SHA-256 哈希为不透明的 `vm1-<32位十六进制>`
  `prompt_cache_key`（ChatGPT 路由同步写入 `Session-Id`），原始 ID 留在本地。
- ChatGPT 路由返回的 Codex 专属响应头（`x-codex-*`、`X-Models-Etag`、
  `Openai-Model`、`X-Openai-Model`、`X-Reasoning-Included`）会在到达 Claude Code
  前剥离。
