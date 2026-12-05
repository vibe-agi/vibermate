# Protocol Translation: Claude Code to OpenAI Responses

ViberMate translates Anthropic Messages requests from Claude Code into OpenAI
Responses requests (`anthropic-messages-to-openai-responses`) and streams the
upstream Responses events back as Anthropic Messages SSE events. Raw wire
evidence remains verbatim in local storage; translation happens strictly at the
Exchange protocol boundary.

## What is translated and what generates a notice

Every approximation or unforwarded field produces a typed `TranslationNotice`
visible in **Review impact** (dry run) and in retained Exchange metadata.

| Client feature | OpenAI Responses mapping | Notice code |
| --- | --- | --- |
| System prompt blocks | Leading `developer` message (or `instructions` when configured) | — |
| `x-anthropic-billing-header` system line | Stripped before encoding | `client_attribution_not_forwarded` |
| Mid-conversation `role: "system"` message | Normalized to `developer` message | `system_role_normalized` |
| Assistant text before tool call / final text | `phase: "commentary"` / `"final_answer"` | `message_phase_inferred` |
| Claude session & agent IDs | Hashed into `prompt_cache_key: "vm1-..."` (and `Session-Id` on ChatGPT) | `prompt_cache_key_derived` |
| `thinking` (`adaptive` / `enabled`) | `include: ["reasoning.encrypted_content"]`, `reasoning.summary: "auto"`, effort mapped | `thinking_budget_not_forwarded` (when `budget_tokens` set) |
| `thinking` (`disabled`) | Minimum reasoning effort (`low`) | `thinking_mode_not_forwarded` |
| Prior `thinking` with ViberMate `vmr1.` seal | Replayed as Responses `reasoning` item when model and account binding match | — |
| Prior `thinking` with foreign/mismatched/rejected seal | Dropped | `reasoning_not_replayed` |
| Tool definitions (`$schema`, `$id`) | Top-level `tools` (OpenAI API) or developer `additional_tools` (ChatGPT) with `$schema`/`$id` removed | `tool_schema_normalized` |
| Unloaded `defer_loading: true` tools | Omitted until referenced by a `tool_reference` result | `deferred_tool_not_forwarded` |
| `tool_reference` in `tool_result` | Converted to `Loaded tool: <name>` line (and appended `additional_tools` on ChatGPT) | `tool_reference_encoded` |
| `tool_result.is_error: true` | Prefixed with `Tool error: ` unless already marked | `tool_error_flag_encoded` |
| `max_tokens` >= 32000 (or any on ChatGPT) | Omitted so upstream default ceiling applies | `max_output_tokens_not_forwarded` |
| `temperature` / `top_p` / `stop_sequences` | Dropped on reasoning-capable profiles | `sampling_not_forwarded`, `stop_sequences_not_forwarded` |
| `cache_control` breakpoints | Dropped (Responses prompt caching is automatic via `prompt_cache_key`) | `cache_control_not_forwarded` |
| `metadata.user_id` / `diagnostics` / `safeguards` | Dropped (never sent upstream; auto-mode safeguards report unsupported) | `metadata_not_forwarded`, `diagnostics_not_forwarded`, `safeguards_not_served` |
| Hosted Anthropic tools (for example `web_search`) | Refused or omitted depending on request shape | `hosted_tool_not_forwarded` |
| Inline `text/plain` document | Wrapped in `<document>` text part | `document_converted` |
| Upstream output citations/annotations | Omitted from Anthropic stream | `citations_not_forwarded` |

## Local `count_tokens` estimation

`POST /v1/messages/count_tokens` is answered locally without contacting OpenAI.
ViberMate runs the exact Responses item planner (`internal/tokenestimate`) so
the estimate reflects the payload that would actually be sent (without the
stripped billing line, unloaded deferred tools, or unreplayable foreign
thinking blocks).

## Error classification and Claude Code recovery

Upstream HTTP rejections and in-stream failures (`response.failed` / `error`)
are classified into a closed vocabulary of neutral `ProviderError` classes and
rendered as Anthropic Messages errors so Claude Code takes the right action
without exposing raw upstream prose:

| Upstream condition | Anthropic status & type | Headers & Claude Code behavior |
| --- | --- | --- |
| `context_length_exceeded` / context window overflow | `400 invalid_request_error` | `X-Should-Retry: false`; exact token gap or `capability_rejected: prompt_too_long` triggers compaction |
| `invalid_encrypted_content` | `400 invalid_request_error` | `X-Should-Retry: false`; `capability_rejected: thinking_signature`; seal digest remembered and dropped on retry |
| Unsupported image or PDF | `400 invalid_request_error` | `X-Should-Retry: false`; `capability_rejected: image_block` / `document_block` |
| `rate_limit_exceeded` (429) | `429 rate_limit_error` | Carries `Retry-After` from upstream headers/reset fields so Claude Code backs off |
| `insufficient_quota` / `credit_balance_exhausted` | `429 rate_limit_error` | `X-Should-Retry: false`; stops immediately instead of retry-looping |
| ChatGPT `usage_limit_reached` (429) | `429 rate_limit_error` | `X-Should-Retry: false` + `Retry-After` from `resets_in_seconds`/`resets_at` with local reset timestamp |
| ChatGPT `usage_not_included` (400/403) | `403 permission_error` | `X-Should-Retry: false`; stops and directs owner to check account/model |
| `server_is_overloaded` / `slow_down` (503/529) | `529 overloaded_error` | Retryable with `Retry-After` when supplied |
| Upstream 5xx / timeout | `5xx api_error` / `504 timeout_error` | Retryable by Claude Code |

## Privacy effects on translated routes

On translated Anthropic Messages to OpenAI Responses routes, several
Claude-specific identifiers never reach the upstream provider:

- The `x-anthropic-billing-header` system line (`cc_prompt_id`) is stripped.
- `metadata.user_id` (`device_id`, `account_uuid`, raw `session_id`) is dropped.
- Client headers `Anthropic-*`, `X-Claude-Code-*`, and `X-Stainless-*` are not
  forwarded.
- Claude's session and subagent IDs are hashed with SHA-256 into an opaque
  `vm1-<32 hex>` `prompt_cache_key` (and `Session-Id` on ChatGPT routes) so raw
  session identifiers stay local.
- On ChatGPT routes, Codex response metadata (`x-codex-*`, `X-Models-Etag`,
  `Openai-Model`, `X-Openai-Model`, `X-Reasoning-Included`) is stripped before
  headers reach Claude Code.
