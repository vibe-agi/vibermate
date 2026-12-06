# ViberMate desktop visual standard

This file is an implementation contract, not a mood board. A screen is not
finished merely because it compiles or uses the shared theme.

## Product posture

ViberMate is a dense native desktop workbench for operating and auditing Agent
traffic. The primary task is reading the current state quickly; exact evidence
must remain available without making opaque identifiers the visual headline.

## Geometry

- Use a 4 logical-pixel layout grid. Two-pixel values are reserved for optical
  alignment, strokes, and micro gaps inside a control.
- Standard interactive height: 30. Compact toolbar/icon controls: 26. Tabs:
  32. Status indicators: 20.
- Compact list rows: 40-48 depending on whether they contain one or two lines.
- Control radius: 4. Bounded content surface: 8. Dialog: 10. Pills are fully
  rounded. Structural panes, tables, and rails stay square.
- Prefer 8/12/16 padding. A dialog should not become spacious simply because
  the window is large.
- Operational detail panes fill their available split-pane width. Reserve
  narrow max-width columns for prose and forms; do not leave an arbitrary
  empty half-screen beside tables, routes, or evidence plans.

## Type

- Page: 22/600. Dialog: 18/600. Section title: 13/600.
- Primary row/content: 14/500. Body and controls: 13/400-500. Metadata: 12/400.
  Utility labels: 11/600 and only for short tertiary labels.
- Do not use 700. Metadata must never be heavier or larger than the action or
  content it explains.
- A label and its count share a text baseline. Counts use tabular figures.

## Controls and state

- One visual treatment per role: filled for the single primary action, outlined
  for secondary actions, icon-only for row utilities, plain text for tertiary
  actions.
- State is not an action. Do not place a status pill inside an action cluster;
  use a compact dot-and-label status near the object metadata.
- Menus match the trigger width, use 26-high rows, regular-weight text, a 4px
  offset, and a subtle selected/focus treatment.
- Text fields and select triggers share the same 30px field box and 13px value
  style. Floating labels render at 11px/500; labels may not change the field
  height. Helper and validation text live below the field instead of stretching
  one control in a row.
- Focus-visible and selection are separate states. Keyboard focus must not look
  like the currently selected resource. Button focus rings appear only after
  keyboard navigation (`:focus-visible`), never after a mouse or trackpad click.
- Tables share one frame: a `panel` header band with a bottom `divider`,
  `12px/600` muted headers, `40–48px` rows, right-aligned tabular numbers, and
  square corners.
- Dialogs share one frame (`ViberDialogInsets` + `ViberDialogHeader`): `18/600`
  title with optional `(i)` and a close `×`, no decorative leading icon,
  standard widths (`420` compact, `520` standard, `640` wide), `16px` narrow
  gutters, and `OverflowBar` actions.

## Evidence and identifiers

- Show Agent, Workspace, Environment, Endpoint, Account display name, state,
  and recent activity first.
- Exact IDs remain available in a tooltip, copy action, or expanded evidence.
  Never lead with a long technical ID when a display name exists.
- Do not repeat the same Environment/Route/Account summary in a collapsed Turn
  header and again immediately inside its expanded evidence.
- Evidence paths are left-aligned reading aids, not centered decorative flow
  charts. The Turn timeline spine is the primary visual signature.

## Empty and loading states

- Empty states use a 20px Material outlined symbol, an 11px title, optional
  supporting text, and at most one compact action.
- Supporting copy is earned: omit it when the title and action already explain
  the state. Never repeat ownership rules or architecture notes in an empty
  state.
- Avoid novelty illustrations and oversized icon-plus-slogan compositions.
- Loading must preserve the surrounding layout and must never be used as visual
  evidence in screenshots.

## Conversation behavior

- Conversation reading is the default. Request input and Agent text share a
  continuous reading line; tools, recorded reasoning, instructions, input
  history and protocol evidence are opened beside their owning request.
- A checkpoint is input context, not proof of new user messages. Never replay
  an entire retained snapshot as newly spoken conversation.
- Wide readers reserve their inspector width so opening details does not
  reflow the prose. Narrow readers replace the reading surface with details
  and restore it without losing position or the selected detail tab.
- Token and API-equivalent cost values are muted inline metadata, not cards or
  a separate statistics row. Loaded-request aggregates name their limited
  scope; unavailable evidence is not zero and reasoning is not added twice.
- The retained request-record mode still uses a single-open accordion. Its
  whole header is interactive, with expanded semantics and a consistent
  rounded silhouette; timeline nodes align with the first header row.
- New requests auto-follow only while reading near the bottom and not
  inspecting another object. Otherwise show a deliberate jump-to-latest action.
- Sessions (Captures in code) is the operational authority; a session opens on
  its request ledger, with the conversation and overview beside it. Sessions and
  search results reuse the same conversation, content-block and raw-evidence
  renderers and retain a route back to the session.

## Acceptance views

Every visual change is checked in a real packaged macOS App at desktop and
390px widths, in English and Simplified Chinese, with light and dark themes.
The desktop fixture includes 7-8 running Agents, history, long IDs, hundreds of
Turns, an empty state, a menu, a dialog, and keyboard focus.

## Vocabulary and casing

- Use one plain word per concept in both languages: session (`运行记录`),
  agent session (`Agent 会话`), conversation (`对话`), request (`请求`),
  routing set (`流量策略`), path (`路径`), AI service (`AI 服务`), account
  (`账号`), user (`用户`), version (`版本`), network exit (`网络出口`),
  script (`脚本`), rule (`规则`, Approvals only), Allow/Block (`允许`/`阻止`),
  proxy login (`代理登录`), and Technical details (`技术详情`).
- Retire internal model words (`frozen`, `evidence`, `Exchange`, `boundary`,
  `egress`, `authority`, `policy`, `traffic profile`, `upstream`, `Environment`,
  `Capture`, `revision`/`rN`, `智能体`) from visible labels.
- Use sentence case everywhere in English labels and headings. Capitalize only
  the first word and product or protocol names (`ViberMate`, `Runtime`,
  `Claude Code`, `Codex`, `ChatGPT`, `Anthropic`, `OpenAI`, `Raw HTTP`,
  `SOCKS5`, `VLESS`, `DoH`, `HTTPS`, `TLS`, `API`, `JSON`, `SSE`, `ID`).
- Use `and`, never `&`, in English UI labels.
- Use `AppCopy.plural` with `*_one` singular keys for counts and `AppCopy.localized`
  for closed runtime enums.
