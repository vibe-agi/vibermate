# ViberMate Runtime Evidence

ViberMate observes AI Agent traffic and preserves the identities needed to reconstruct what happened without inventing relationships from timing, titles, or model names.

## Language

**Capture**:
A bounded observation scope created for one managed client run or one manual capture authority. A managed run keeps the Environment selected at launch.
_Avoid_: Session, conversation

**Environment**:
A named runtime policy selected independently for one Capture. It contains one or more Client Flows together with evidence and tool policies, and never follows from a Client Session.
_Avoid_: Provider, Session, workspace default

**Runtime Server**:
A ViberMate Host reachable at an explicit host and port. Selecting it chooses where Capture control, policy, evidence, and proxy traffic run; it does not select or mutate an Environment, Route, Account, or model.
_Avoid_: Upstream Endpoint, Environment, provider server

**Server HTTPS Identity**:
The certificate identity presented when a person or client connects to the Runtime Server itself. Its names belong to that server's access addresses, not to the AI destinations captured through it.
_Avoid_: Proxy CA, intercepted host certificate, universal Runtime certificate

**Proxy CA**:
The Runtime-owned authority that signs authorized AI destination certificates inside intercepted connections. Trusting it enables inspection of those destinations; it does not establish trust in an independently issued Server HTTPS Identity.
_Avoid_: Server certificate, browser certificate, universal Runtime CA

**Server IP Allowlist**:
The networks whose clients may connect to a Runtime Server, applied to every connection before TLS or HTTP. An empty list allows every address, loopback is always allowed, and the Server Owner edits it; a list that would disconnect the Owner saving it is refused.
_Avoid_: firewall, IP filter, Connection Policy

**Trusted Proxy**:
A layer-4 load balancer, listed when the Runtime Server starts, whose PROXY protocol header names the client it relays. Only connections from Trusted Proxies may name a client; HTTP forwarding headers are never trusted.
_Avoid_: reverse proxy, X-Forwarded-For, gateway

**Server Access Address**:
An explicit client-reachable URL for connecting to a Runtime Server. It is distinct from the server's listening socket, a container's internal address, and an upstream AI destination.
_Avoid_: bind address, upstream origin, certificate name

**Runtime User**:
A person authorized by a Runtime Server to create Captures, own their usage evidence, and sign in to their personal Web workbench. A Runtime User is never an upstream authentication Account.
_Avoid_: Account, Provider Account, machine, client

**Runtime User Policy**:
The Server-enforced set of Environments a Runtime User may launch, together with optional soft warnings over that user's observed daily usage. Account access follows the selected Environment; the policy is not an Account ACL, provider quota, bill, or hard budget.
_Avoid_: Profile, role, Account permission, spending limit

**Server Owner**:
The one Runtime User authorized to configure a Runtime Server and manage its other Runtime Users. Local App control acts with owner authority without turning the macOS login into a Runtime User.
_Avoid_: default admin, shared admin, Provider Account

**Web Session**:
A revocable Runtime Server authority issued after a Runtime User signs in to the Web workbench. Its scope follows that user's role and it is distinct from the Login Session used to launch Agent clients.
_Avoid_: access key, Login Session, browser token

**Recovery Key**:
An owner-only secret readable on the Runtime Server machine and accepted only to create or recover the Server Owner. It is never a normal Web or Agent login credential.
_Avoid_: admin password, Web login, Session Token

**Local User**:
The operating-system account observed on a Client Device. A Local User may help redact machine-local paths but is never the authenticated Runtime User.
_Avoid_: Runtime User, login user, Account

**Client Device**:
One machine used by a Runtime User to connect to a Runtime Server. A Client Device supplies machine and workspace evidence but does not independently grant Capture authority.
_Avoid_: Runtime User, Account, approval

**Client Relay**:
A transient loopback hop on a Client Device that forwards one managed Agent run to its selected Runtime Server. It is not a device-wide proxy, a local Runtime, or an inspection and evidence authority.
_Avoid_: Runtime Server, local security gateway, network firewall

**Login Session**:
A revocable Runtime Server authority issued after a Runtime User authenticates. It may authorize multiple Capture Runs from one Client Device until it expires or is revoked.
_Avoid_: Client Session, Capture, Provider session

**Capture Run**:
A managed Capture created for one launched client process. It freezes the Runtime User, Client Device, Workspace, and Environment authority used by every Exchange it observes.
_Avoid_: Client Session, Conversation, login

**Launch Context**:
The display facts observed when a Capture Run begins, including its local user, operating environment and optional Git project and branch. It is neither device registration nor evidence of caller or filesystem authority.
_Avoid_: Device identity, current workspace state, telemetry event

**Git Project**:
A repository grouping for observed usage, shared by clones with the same established remote identity. Without an established remote identity, the grouping is confined to one local clone on one Client Device; it never identifies a person or grants access to a repository.
_Avoid_: Directory name, Workspace, Git author, Runtime User

**Manual Proxy Login**:
An owner-created Capture authority for a client that connects to ViberMate with a dedicated, revocable proxy credential. It is separate from the owner's Web Session and freezes the selected Environment without asserting a verified client or Workspace identity.
_Avoid_: Web login, Login Session, shared proxy password

**ACP Connection**:
One editor-to-Agent protocol connection owned by a Capture Run. It may carry multiple native ACP Sessions; observing it alone does not establish interception of the Agent's model-service traffic.
_Avoid_: Login Session, Account, HTTP connection

**ACP Session**:
An Agent-confirmed native session within an ACP Connection. A resumed session keeps its opaque Agent identity; its reported working directory is a claim, not Workspace authority.
_Avoid_: Capture Run, temporary Account, Workspace

**ACP Prompt**:
One observed editor prompt and its Agent-reported outcome in an ACP Session. Loading historical messages is not a fresh prompt, and a prompt does not establish an Agent API Call or token usage.
_Avoid_: Exchange, billing event, HTTP Turn

**Client Flow**:
One exact client-facing origin and Client Protocol handled by an Environment, together with the Destination Plan for that traffic.
_Avoid_: Endpoint, Route, provider protocol

**Destination Plan**:
The mutually exclusive choice for one Client Flow between preserving its Original Destination and using an explicit Upstream Route.
_Avoid_: Mode, fallback

**Original Destination**:
The exact origin, authentication, and request model selected by the client. Preserving it never bypasses ViberMate interception: observable traffic is still decrypted, parsed, and recorded without replacing those authorities.
_Avoid_: Blind tunnel, direct connection, system transparent

**Upstream Endpoint**:
A user-declared upstream origin and set of accepted protocols. Its name, domain, and model identifiers do not establish a provider identity or authentication method.
_Avoid_: Provider, Account, Route

**Account**:
One independently managed authentication and outbound Header authority scoped to an explicit upstream origin. It can be stored without any Account Links and reused by multiple compatible Upstream Endpoints without duplicating credentials.
_Avoid_: Client Session, provider, credential string

**Account Link**:
An explicit permission for one Upstream Endpoint to use one compatible Account. Removing a link does not delete the Account or affect its other links; an origin or protocol match alone never grants this permission.
_Avoid_: Account copy, Account ownership, credential rotation

**OAuth Account Connection**:
One Account credential lifecycle whose access token, rotating refresh token, provider account identity, and provider routing flags form one versioned secret snapshot. Rotation is governed by Account Automatic Refresh or an explicit owner action; an imported provider file is one-time bootstrap input, not shared live state.
_Avoid_: Login Session, Web Session, synced auth file, bearer string

**Account Runtime Settings**:
An Account's independently revisioned egress, automatic-refresh, and cyber access mode choices, shared by every authorized use of that Account. A new credential lease freezes these settings without changing the Account identity authorized by a published Route or rewriting an in-flight lease.
_Avoid_: Account Link, credential epoch, Capture override

**Account Cyber Access Mode**:
The owner's selection of Standard, Daybreak Blue, or Daybreak Red for an Account, with Standard as the default; the selected Account determines the request preference independently of the client's login or preference. For the final exact model, Blue or Red is used when explicitly advertised, otherwise Standard is used only when that same model explicitly advertises it; unknown or incompatible capabilities and failed discovery reject the request, while native Codex Guardian reviewer/classifier requests derive a Blue preference from either Daybreak mode under the same Account and exact-model rule.
_Avoid_: Cyber account flag, entitlement grant, security level slider

**Account Automatic Refresh**:
The owner's permission for ViberMate to rotate an Account's renewable credential without another explicit action. Disabling it preserves valid credentials and the owner's ability to request one manual refresh.
_Avoid_: Quota refresh, login state, Account activation

**Account Egress**:
An Account's optional, published network-exit choice, which takes precedence over the Traffic Path's Egress Policy for every operation using that Account. No Account Egress means inheritance, whereas an explicitly selected direct exit is an override.
_Avoid_: Endpoint origin, Account Link, per-Agent proxy

**Account Header Policy**:
The exact Header deletions and assignments applied to every Endpoint request authenticated by one Account. Authentication presets are protected assignments within this policy, not provider inference.
_Avoid_: Custom auth, request script, Endpoint headers

**Account Read**:
A declared, read-only upstream service operation executed for one explicitly authorized Account. A captured client needs one unambiguous frozen Route and fixed Account; an owner may inspect an independent Account without creating a profile link. It is not a model Turn or an instruction to rerun an Account Selector.
_Avoid_: Generic proxy GET, global current account, model usage

**Account Observation**:
Allowlisted facts returned by an Account Read, qualified by Account, credential epoch, upstream origin, service adapter revision, and observation time. Upstream quota, upstream historical usage, local ViberMate usage, and a client's local login identity remain distinct sources; absent facts do not mean zero.
_Avoid_: Billing record, verified local identity, aggregate account balance

**Banked Codex Reset**:
One provider-issued, individually identified opportunity to reset eligible Codex usage windows. It is distinct from purchased usage credits, the scheduled limit reset, and a paid immediate reset; consuming it is an explicit owner action on one managed OAuth Account.
_Avoid_: Credit balance, refresh token, automatic quota refresh

**Account History Permission**:
An explicit permission frozen into an Upstream Route to share account-wide historical usage with a captured client. Permission to generate or inspect current quota does not imply this grant. The owner management surface has its own authority and does not grant a Capture access by inspecting an Account.
_Avoid_: Content Recording Policy, Account Link, automatic quota refresh

**Upstream Route**:
An explicit destination through one Upstream Endpoint, one backend protocol, and one Account Selection Policy. A Route may contain Model Mappings and Glob Model Mappings.
_Avoid_: Endpoint, Client Flow, inferred provider

**Account Selection Policy**:
The closed choice on one Upstream Route between manual activation and one published Account Selector, both restricted to that Route's Account Set. Manual activation is shared by every Capture using that Environment Route and takes effect when its next request begins.
_Avoid_: Failover, credential rotation, installation-wide account switch

**Account Set**:
The explicitly selected Accounts that one Environment Route may use, each associated with its Upstream Endpoint. Endpoint association grants eligibility, not membership in every Route's Account Set.
_Avoid_: All service accounts, automatic enrollment, global account pool

**Active Account**:
The one manually enabled Account from an Environment Route's Account Set, published as the Route's current choice and read by all current and future Captures using that Traffic Policy. Each in-flight request retains the Account it already acquired.
_Avoid_: Capture override, default credential, automatic fallback

**Account Selector**:
A published fail-closed JavaScript decision that selects exactly one Account from the frozen Account Set of one Upstream Route for one Turn. It cannot observe credentials, alter traffic, change Endpoint, retry another Account, or retain state across Turns.
_Avoid_: Transform Policy, load balancer, fallback

**Traffic Path**:
One Client Flow resolved to either its Original Destination or one selected Upstream Route. Transform Policy and the default Egress Policy attach to this exact path; an authenticated operation may override the latter with Account Egress.
_Avoid_: Account, Endpoint, network connection

**Launch Environment Policy**:
The exact environment-variable deletions and assignments an Environment supplies when a Capture Run starts. It affects only the launched client process and is frozen by that Capture Run. When a remote Runtime Server supplies it, the member device accepts assignments only to a fixed list of agent-behavior variables (models, timeouts, output limits, telemetry switches) and refuses the launch otherwise; deletions are unrestricted.
_Avoid_: Server environment, Route environment, shell profile

**Egress Policy**:
The second-hop network and name-resolution authority used by one outbound operation to reach its destination, inherited from the Traffic Path unless Account Egress overrides it. It never changes the destination identity recorded by the Route or Original Destination.
_Avoid_: Runtime Server, capture proxy, Endpoint

**Transform Policy**:
The fail-closed Header and Body mutations applied around an AI Endpoint exchange on one Traffic Path. It cannot select a destination, Account, model, HTTP method, URL, or response status.
_Avoid_: Route selection, protocol inference, generic plugin

**Turn Context**:
Bounded ephemeral state shared by request and response transforms for one Turn. It survives internal attempts for that Turn and never crosses into another Turn or Client Session.
_Avoid_: Session state, cache, persistent script storage

**Model Mapping**:
One exact requested-model to upstream-model rewrite scoped to an Upstream Route. An unmatched requested model preserves its original opaque identifier.
_Avoid_: Model family, provider alias, fuzzy match

**Glob Model Mapping**:
A route-scoped requested-model pattern the user configured, in which `*` matches any run of characters; exact mappings win, then the most specific pattern (the most literal bytes, then the lexically smallest). The runtime matches only configured patterns and never infers a vendor or family from a model's spelling; a preset may write patterns. A pattern names no single client model, so it is never advertised as a catalog alias.
_Avoid_: Model family, regular expression, inferred alias

**Native Model Directory**:
The complete Codex model catalog read with one authorized Account's frozen credentials. A mapped name advertises its actual target's capabilities; an unavailable target supplies no alias. Catalog validators are scoped to the Account, credential, settings and frozen Route, so a manual account switch cannot validate the previous account's catalog. Discovery does not execute an Account Selector.
_Avoid_: Global supported-model list, inferred entitlement

**Client Session**:
The client-native, resumable identity that owns one or more related conversations. Its identifier is opaque and may survive a resume operation.
_Avoid_: Capture, request session

**Conversation**:
One ordered dialogue stream inside a Client Session, belonging either to the main Agent or to one explicitly identified Subagent.
_Avoid_: Session, Exchange

**Knowledge Collection**:
An explicitly shared or private set of reviewed Knowledge Documents owned by one Runtime. Its membership and visibility are independent of a Client Session, Capture, or local Workspace identity.
_Avoid_: Workspace, Environment, automatic team archive

**Knowledge Document**:
A versioned, reviewed account of a decision, solution, or reusable finding drawn from one or more Conversations. It has its own visibility and retention after publication; an unreviewed draft is not a published document.
_Avoid_: Conversation transcript, Raw HTTP, model summary

**Knowledge Citation**:
An exact reference from a Knowledge Document to the retained Turn or Exchange evidence supporting one claim. It can become unavailable when the source expires or is deleted; it never reconstructs absent evidence.
_Avoid_: Prompt similarity, inferred source, permanent source copy

**Session Continuity**:
When an upstream execution target changes, the next model receives the portable prior conversation: instructions, user and Assistant messages, and completed tool calls and results. Provider-private reasoning, caches, and encrypted state remain evidence but are not part of this guarantee.
Native Codex routing tokens have a separate, bounded in-memory lifetime. An observed client anchor can identify the current account's newly accepted token within the same Capture, session and turn; the previous account's token is never sent to the new account. Ownership generations reject late responses. Retained token bytes are cleared on ownership changes, cancellation, expiry, eviction and shutdown, and are never persisted.
_Avoid_: Transparent forwarding, exact provider-state continuity

**Session Handoff**:
A new Client Session continues from the portable, recorded context of an earlier Session while preserving an explicit relationship between them.
_Avoid_: Resume, same Session

**Native Resume**:
A client starts a new CaptureRun while continuing an existing Client Session through that client's own resume command.
The new CaptureRun selects its Environment independently; a Client Session never implies or inherits an Environment.
_Avoid_: Hot switch, Session Handoff

**Credential Rotation**:
The secret for one Account changes while the Account continues to represent the same upstream principal and state scope.
_Avoid_: Account Switch

**Account Switch**:
A Route begins using a different Account and therefore a potentially different upstream principal or state scope.
_Avoid_: Credential Rotation, key rotation

**Upstream State Scope**:
The upstream tenancy within which stored responses, files, caches, encrypted state, and other opaque references remain valid.
_Avoid_: Endpoint, provider name

**Turn**:
One user-visible round within a Conversation.
_Avoid_: Conversation, request

**Exchange**:
One captured client request and its terminal downstream outcome, together with routing and evidence. An Exchange is the evidence boundary from which a Turn is presented.
_Avoid_: Conversation, Session

**Execution State**:
The facts required to authorize and correctly continue an Agent's work: configuration, Capture authority, one-use execution claims, and protocol delivery or replay state. Missing observation records neither grant nor withdraw execution authority.
_Avoid_: Request log, retained payload copy, usage report

**Observation Record**:
A best-effort retained copy of authorized Agent activity, such as connection history, request or response evidence, conversation display, and usage. It may be incomplete or absent without changing the Agent's authorized execution or delivered result. An observation record is never execution authority or the actual bytes being delivered.
_Avoid_: Send permission, execution receipt, delivery buffer

**Native Tool Operation**:
One native tool-protocol request with its own frozen Capture, Environment, original-client authority, decision and outcome. It is not a model Exchange; receiving its result after reconnection does not create a second execution.
_Avoid_: Agent API Call, model request, connection

**Native Tool Attempt**:
The single authorized outbound send and physical network audit owned by one Native Tool Operation. A recovery GET has its own attempt; it never reuses the original tool call's send permission or rewrites that attempt's finished audit.
_Avoid_: Tool retry, renewed approval, logical completion

**Native Tool Stream**:
An ordered server-message channel owned by one authenticated native protocol session and originating Native Tool Operation, which may continue over separately authorized GET attempts. Its event cursor identifies continuation within that stream, never permission to execute a tool or replay another stream.
_Avoid_: Capture, Conversation, HTTP connection, session-wide event cache

**Agent API Call**:
One terminal Exchange counted once by the Usage and cost screen, regardless of retries or conversation-body retention. This count does not claim a user-visible Turn; one Turn may produce multiple Agent API Calls. Opaque forwarded connections and ACP Prompts do not establish Agent API Calls.
_Avoid_: Turn, billing event

**Usage Observation**:
Body-free status, time, routing identity, and protocol-declared model and token counts for one Exchange. Its ownership follows the admitted Capture, never the person viewing the dashboard. Missing values remain unknown; ViberMate does not infer them from model names, payload size, or provider identity.
_Avoid_: Estimate, billing record, model guess

**Usage Collection Policy**:
The Runtime-wide, explicitly enabled authority to retain Usage Observations independently of conversation content, with its own retention period. App and Web read the same observations. Shortening also limits existing observations; lengthening never extends their previously consented lifetime. Stopping collection does not erase history; body expiry does not erase usage, but deleting a Capture or clearing the archive does. Uncollected history is not reconstructed.
_Avoid_: Content Recording Policy, upstream quota, analytics consent for a different Runtime

**Usage Source**:
The observed launch/admission category: local launch, manual proxy, authenticated Runtime User, or Runtime proxy. A local or manual Capture does not become a Runtime User merely because a Server Owner can inspect it.
_Avoid_: viewer, OS user, provider Account

**Actor**:
The client-native Agent or Subagent identity that owns a Conversation.
_Avoid_: Account, model

**Glob Model Mapping**:
A route-scoped requested-model pattern configured by the owner using `*` wildcards. Exact mappings win first, then the most specific glob pattern (most literal characters, shortest pattern, then configured order); unmatched model IDs pass through unchanged.
_Avoid_: Model alias inference, global model map

**Translation Notice**:
A closed-vocabulary record attached to an Exchange or dry-run preview naming one field or capability that was normalized, synthesized, or not forwarded during cross-dialect translation.
_Avoid_: Silent drop, error log
