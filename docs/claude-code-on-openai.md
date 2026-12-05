# Using Claude Code with OpenAI Models

ViberMate lets you run Claude Code against the OpenAI Responses API (OpenAI API
keys, compatible Responses services, or an explicitly opted-in personal ChatGPT
plan) without changing how you use Claude Code.

## Option 1: OpenAI API key (recommended)

1. In **Accounts**, add an OpenAI API key (or create one inline during setup).
2. In **Routing**, choose **Quick setup** → **Use Claude Code with OpenAI
   models** (or create a routing set manually with Client protocol **Anthropic
   Messages** at `https://api.anthropic.com` and Backend protocol **OpenAI
   Responses**).
3. Review the prefilled glob model mappings, then click **Create and publish**.
4. Start Claude Code through ViberMate:

```sh
vibermate run --env claude-openai -- claude
```

Requests are billed to the API key's OpenAI organization.

## Option 2: Personal ChatGPT plan (experimental, explicit opt-in)

> **Terms notice:** OpenAI's Sign in with ChatGPT terms say a plan may be used
> only for the app it was connected to. Using it from Claude Code through
> ViberMate is strictly opt-in and experimental, and OpenAI may limit your
> account. Never expose a personal ChatGPT plan on a shared multi-user server.

ViberMate enforces strict honest-identity and anti-reselling guardrails on
translated ChatGPT routes:

- **Per-account opt-in**: Enable **Allow translated clients** on the specific
  `openai.chatgpt` account in **Accounts**. Turning it off stops translated
  requests immediately at credential lease time.
- **Single fixed account only**: Account selectors, account pools, and rotation
  are refused at compile time. `AllowAccountHistory` must be off.
- **Honest client identity and fingerprint preservation**: ViberMate never
  forges Codex identity (`codex_cli_rs`, Codex `User-Agent`, `Version`,
  `X-Codex-*`, or `x-openai-internal-codex-responses-lite`). Under
  `follow-client`, ViberMate preserves Claude Code's actual TLS/uTLS and
  `User-Agent` fingerprint while sending `Originator: claude_code`; under
  `vibermate`, it identifies as `ViberMate/<version>` and `Originator: vibermate`.
  `emulate_product` and request scripts that attempt to inject Codex headers
  are refused.
- **Slow-stream early envelope**: If ChatGPT withholds HTTP response headers
  longer than 120 seconds, ViberMate opens the SSE stream with a provisional
  `message_start` and 15-second keepalives so Claude Code's first-byte deadline
  does not expire prematurely.

## Model mapping and precedence

ViberMate supports exact and glob (`*`) model mappings on each route:

1. **Exact matches** win first.
2. Otherwise the **most specific glob** (most literal characters, then shortest
   pattern, then route order) applies.
3. Any **unmatched model ID** passes through unchanged.

Example default mapping:

- `claude-*opus*` → `gpt-6.2-astra`
- `claude-*fable*` → `gpt-6.2-astra`
- `claude-*sonnet*` → `gpt-6.2-sol`
- `claude-*haiku*` → `gpt-6-luna`
- `claude-*` → `gpt-6.2-sol`

Claude Code continues displaying the Claude model names it requested while
ViberMate records both requested and effective upstream models in session
evidence and usage statistics.

## Launch environment variables

The quick setup preset writes four non-reserved child-process variables onto
the routing set (all allowed for remote launches as well):

- `CLAUDE_CODE_ATTRIBUTION_HEADER=0` — disables Claude's attribution header
  prefix so prompt caching stays stable across turns.
- `CLAUDE_STREAM_IDLE_TIMEOUT_MS=1800000` — allows long reasoning or approval
  pauses without premature client timeout.
- `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000` — pairs with ViberMate's
  15-second SSE keepalives.
- `CLAUDE_CODE_AUTO_COMPACT_WINDOW=<tokens>` — set when the target model's
  context window is known so Claude Code compacts before hitting upstream
  context limits.

## What works differently

- **Thinking**: Shows OpenAI's reasoning summary; encrypted reasoning state is
  carried transparently across turns via `vmr1.` seals.
- **Prompt caching**: Automatic via a deterministic hashed `prompt_cache_key`
  per Claude session/subagent.
- **Token counting**: `count_tokens` is estimated locally against the encoded
  Responses payload.
- **Hosted tools and auto mode**: Anthropic-hosted `web_search` is not
  available on OpenAI Responses; Claude Code auto-mode safeguard classifiers
  are reported as unsupported rather than faked.
- **Optional model identity prompt rewrite**: If you want the upstream OpenAI
  model to know its actual model name instead of Claude Code's default system
  prompt lines, attach a message-transform script to the route.

See [Protocol Translation](protocol-translation.md) for the complete
field-mapping table, notice codes, and error recovery behavior.
