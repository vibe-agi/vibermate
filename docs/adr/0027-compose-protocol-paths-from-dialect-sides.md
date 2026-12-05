# ADR 0027: Compose Protocol Paths from Dialect Sides

- Status: Accepted
- Date: 2026-12-05

## Context

ViberMate separates the Agent-facing protocol (A) from the upstream provider
protocol (B). Historically, each supported pair implemented a dedicated codec
holding both wire edges together (`anthropicchat`, `responseschat`, and the
same-dialect passthroughs). Adding Claude Code (Anthropic Messages) to OpenAI
Responses (and future mirror paths such as Codex CLI to Anthropic Messages) as
another bespoke pair would duplicate stream state machines, tool approval
barriers, error classification, and reasoning replay rules across every pair.

At the same time, translating Claude Code to OpenAI Responses exposes three
distinct architectural boundaries:

1. **Opaque reasoning replay across dialects.** OpenAI Responses emits
   encrypted reasoning items (`rs_...` with `encrypted_content`) that must be
   replayed verbatim on later turns to preserve reasoning continuity, whereas
   Anthropic Messages clients only retain assistant `thinking.signature`
   strings.
2. **Client-side error recovery without leaking upstream prose.** Claude Code
   recovers from context overflow, unsupported images/documents, invalid
   thinking signatures, rate limits, and quota exhaustion by inspecting exact
   Anthropic status codes, headers (`Retry-After`, `X-Should-Retry`), and
   error messages.
3. **Honest client identity and non-reselling guardrails on ChatGPT plans.**
   When an owner routes Claude Code through their own ChatGPT/Codex Responses
   account, ViberMate must never forge Codex identity (`codex_cli_rs`, Codex
   `User-Agent`, `Version`, `X-Codex-*`, or `x-openai-internal-codex-responses-lite`),
   never pool or rotate accounts, and keep client TLS/UA fingerprint behavior
   honest and transparent.

## Decision

1. **Compose cross-dialect paths from reusable sides (`protocolpath.Compose`).**
   Each dialect provides a `ClientSide` (request decoding, unary response
   encoding, `ClientStreamEncoder`, and `RenderProviderError`) and a
   `ProviderSide` (target-aware request encoding, unary/stream decoding into a
   shared `Assembler`, post-script re-admission, `ClassifyRejection`, and
   optional `TokenCounter`). Same-dialect passthrough paths remain built with
   `protocolpath.New` and keep source-wire forwarding; composed paths refuse
   source-wire encoders.

2. **One shared stream `Assembler`.**
   `protocolpath.Assembler` owns contiguous block indexing, single-open-block
   interleaving bounds, the tool-approval release barrier, running SHA-256
   prefix verification for streamed text, two-way tool equality, reasoning and
   refusal capabilities, and idempotent `Start` (allowing provisional early
   envelopes without duplicate `message_start` events).

3. **Bound, opaque reasoning seals (`vmr1.`).**
   Provider-minted reasoning state is carried in client-owned opaque slots
   (`thinking.signature` for Anthropic clients) using the `vmr1.` format
   binding `Format`, `ItemID`, `Model`, hashed `(endpointID, accountID)`
   `Binding`, and raw `Opaque` bytes. Only the provider dialect that minted a
   seal replays it, only for the same effective model and binding, and never
   after the provider refuses that seal digest. Foreign signatures are dropped
   with `reasoning_not_replayed`.

4. **Closed-vocabulary error classification and local `count_tokens`.**
   `ProviderSide.ClassifyRejection` produces a neutral `ProviderError` carrying
   only closed-vocabulary classes/codes, known parameter names, and derived
   integers (`RetryAfter`, `ResetsAt`, `LimitTokens`, `ActualTokens`) — never
   raw provider prose. `ClientSide.RenderProviderError` maps each class to the
   client's native HTTP/SSE error contract. `POST /v1/messages/count_tokens` is
   answered locally from the Responses item plan (`internal/tokenestimate`) so
   estimates reflect exactly what ViberMate would send.

5. **Two-stage ChatGPT plan compliance boundary (Owner decision, 2026-12-05).**
   - **Stage 1 (OpenAI Platform API and compatible Responses services):**
     Enabled by default on the `anthropic-messages-to-openai-responses` pair
     using `PublicResponsesProfile()`.
   - **Stage 2 (Opt-in ChatGPT/Codex Responses target):**
     Owner explicitly approved supporting Claude Code against a personal
     ChatGPT/Codex account under strict honest-identity and anti-reselling
     guardrails:
     - Explicit per-account opt-in (`AllowTranslatedClients`) restricted to the
       `openai.chatgpt` realm, enforced at compile time, on published-revision
       restore, and again at credential lease time.
     - Single fixed account only (`AccountSelectionFixed`, exactly one account,
       no JavaScript selector, no rotation, `AllowAccountHistory: false`).
     - Honest identity only: `follow-client` preserves the connecting client's
       real TLS/uTLS and `User-Agent` fingerprint while sending
       `Originator: claude_code`; `vibermate` sends `User-Agent: ViberMate/...`
       and `Originator: vibermate`. `emulate_product` is forbidden at compile
       and exchange time.
     - Post-script anti-spoofing assertion refuses any `codex*` `Originator` or
       `User-Agent`, `Version`, `X-Codex-*`, `X-Openai-Subagent`,
       `x-openai-internal-codex-responses-lite`, `x-openai-client-attestation`,
       or static-header account identity overrides.
     - `ChatGPTCodexProfile()` places tools in leading and `tool_reference`-appended
       developer `additional_tools` items (omitting top-level `tools`,
       `max_output_tokens`, `temperature`, and `top_p`).
     - Translated Anthropic streams targeting ChatGPT commit a provisional
       Hold envelope with a minted `msg_vm_...` `message_start` and 15 s
       keepalives after 120 s of header wait; `CommitLedger` treats the minted
       start as non-semantic so transport resends remain safe before real
       upstream bytes arrive.
     - Anthropic clients never receive `x-codex-*`, `X-Models-Etag`,
       `Openai-Model`, `X-Openai-Model`, or `X-Reasoning-Included` headers.

## Consequences

- `internal/anthropicresponses` composes `anthropicchat.NewMessagesClientSide`
  with `openairesponses.NewProviderSide` in ~80 lines, and future mirror paths
  (such as Codex CLI to Anthropic Messages) can reuse the same composition
  boundary and `Assembler`.
- Cross-dialect losses are explicit and inspectable via `TranslationNotice`
  records in Exchange evidence and dry-run previews.
- Offline mock contracts (`internal/openairesponses/provider_chatgpt_test.go`)
  and installed Claude Code acceptance tests against local fake Responses and
  ChatGPT servers (`TestInstalledClaudeOnResponses`,
  `TestInstalledClaudeOnResponsesChatGPT`) verify end-to-end wire fidelity
  without requiring a live upstream account; default protocol preference in the
  app stays conservative (`openai_chat` before `openai_responses`) until live
  verification is completed.
