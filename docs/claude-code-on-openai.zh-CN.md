# 让 Claude Code 使用 OpenAI 模型

ViberMate 支持在不改变 Claude Code 使用习惯的前提下，将 Claude Code 请求路由至
OpenAI Responses 接口（支持 OpenAI API Key、兼容 Responses 的自定义服务，或经
明确开启的个人 ChatGPT 套餐）。

## 方式一：使用 OpenAI API Key（推荐）

1. 在 **账号（Accounts）** 中添加一个 OpenAI API Key（也可在快速设置中直接粘贴）。
2. 在 **流量策略（Routing）** 中点击 **快速设置 → 让 Claude Code 使用 OpenAI 模型**
   （或手动新建流量策略：客户端协议选择 **Anthropic Messages**、来源
   `https://api.anthropic.com`，上游发送协议选择 **OpenAI Responses**）。
3. 核对预填的通配符模型映射，点击 **创建并发布**。
4. 通过 ViberMate 启动 Claude Code：

```sh
vibermate run --env claude-openai -- claude
```

请求费用将计入该 API Key 所属的 OpenAI 组织。

## 方式二：使用个人 ChatGPT 套餐（实验性，需显式开启）

> **条款提示：** OpenAI 的“使用 ChatGPT 登录”条款规定，套餐只能用于所连接的应用。
> 通过 ViberMate 在 Claude Code 中使用它属于显式开启的实验性能力，OpenAI 可能会
> 限制你的账号。切勿在多人共享的远程服务器上开放个人 ChatGPT 套餐。

ViberMate 对转换后的 ChatGPT 路由强制执行诚实身份与防中转售卖护栏：

- **单账号显式开关**：必须在 **账号** 中为对应的 `openai.chatgpt` 账号显式开启
  **允许跨协议客户端**；关闭后会在下一次凭据租约时立即拦截生效。
- **仅限单一固定账号**：编译期拒绝账号选择器、多账号池与轮换，并禁止开启账号历史
  查询（`AllowAccountHistory`）。
- **诚实客户端身份与指纹保持**：ViberMate 绝不冒充 Codex（永不发送
  `codex_cli_rs`、Codex `User-Agent`、`Version`、`X-Codex-*` 或
  `x-openai-internal-codex-responses-lite`）。在 `follow-client` 模式下，ViberMate
  保持 Claude Code 真实的 TLS/uTLS 指纹与 `User-Agent` 并诚实发送
  `Originator: claude_code`；在 `vibermate` 模式下标识为 `ViberMate/<版本>` 与
  `Originator: vibermate`。禁止 `emulate_product`，并拒绝任何试图通过脚本注入
  Codex 请求头的请求。
- **慢响应早信封**：若 ChatGPT 超过 120 秒尚未返回响应头，ViberMate 会先开启 SSE
  流并发送临时 `message_start` 及每 15 秒一次的保活帧，避免触发 Claude Code 的首字
  节超时。

## 模型映射与匹配优先级

每条路由均支持精确匹配与通配符（`*`）模型映射：

1. **精确匹配** 优先命中。
2. 其次命中 **最具体的通配符**（字面字符最多者优先，其次模式更短者，最后按配置顺序）。
3. **未匹配的模型 ID** 原样透传。

默认映射示例：

- `claude-*opus*` → `gpt-6.2-astra`
- `claude-*fable*` → `gpt-6.2-astra`
- `claude-*sonnet*` → `gpt-6.2-sol`
- `claude-*haiku*` → `gpt-6-luna`
- `claude-*` → `gpt-6.2-sol`

Claude Code 界面继续显示其请求的 Claude 模型名称，ViberMate 在会话详情与用量统计
中同时保留请求模型与实际生效的上游模型。

## 启动环境变量

快速设置会为流量策略写入四个非保留的子进程环境变量（远程启动同样允许）：

- `CLAUDE_CODE_ATTRIBUTION_HEADER=0` — 关闭归属头前缀，保持跨轮提示缓存稳定。
- `CLAUDE_STREAM_IDLE_TIMEOUT_MS=1800000` — 适配长时间推理或人工审批等待。
- `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000` — 与 ViberMate 15 秒保活帧配合。
- `CLAUDE_CODE_AUTO_COMPACT_WINDOW=<tokens>` — 当目标模型上下文窗口已知时写入，让
  Claude Code 在触达上游上限前主动压缩上下文。

## 与直连 Anthropic 的差异

- **思考过程**：显示为 OpenAI 推理摘要；加密推理状态通过 `vmr1.` 封装在多轮对话间
  透明延续。
- **提示缓存**：按 Claude 会话与子 Agent 单向哈希生成 `prompt_cache_key` 自动缓存。
- **Token 计数**：`count_tokens` 在本地按实际将发送的 Responses 负载估算。
- **托管工具与 Auto 模式**：OpenAI Responses 暂不支持 Anthropic 托管的 `web_search`；
  Claude Code Auto 模式的安全分类器会如实返回不支持，不会伪造通过结果。
- **可选提示词改写**：若希望上游模型知晓自身真实身份而非系统提示中的默认描述，可为
  该路由挂载消息转换脚本自行改写。

完整字段映射、转换提示代码及错误恢复规则详见 [协议转换说明](protocol-translation.zh-CN.md)。
