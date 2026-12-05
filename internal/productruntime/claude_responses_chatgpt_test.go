package productruntime

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/captureassignment"
	"github.com/vibe-agi/vibermate/internal/captureidentity"
	"github.com/vibe-agi/vibermate/internal/capturerun"
	"github.com/vibe-agi/vibermate/internal/clienttarget"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/exchange"
	"github.com/vibe-agi/vibermate/internal/openairesponses"
	"github.com/vibe-agi/vibermate/internal/upstreamendpoint"
	"github.com/vibe-agi/vibermate/internal/wireprofile"
)

// TestInstalledClaudeOnResponsesChatGPT exercises Stage 2 (T10): an installed
// Claude Code binary routed to a local fake ChatGPT Codex Responses server at
// https://chatgpt.com/backend-api/codex/responses with an opted-in ChatGPT
// account, verifying honest identity (both follow-client and vibermate),
// never-send headers, additional_tools placement, ChatGPT SSE without
// response.created, usage_limit_reached handling, and downstream metadata
// hygiene.
func TestInstalledClaudeOnResponsesChatGPT(t *testing.T) {
	binary := claudeAcceptanceBinary(t)
	t.Run("A1_plain_text_follow_client", func(t *testing.T) {
		testClaudeChatGPTPlainText(t, binary, wireprofile.UpstreamWireProfileFollowClientValue)
	})
	t.Run("A1_plain_text_vibermate", func(t *testing.T) {
		testClaudeChatGPTPlainText(t, binary, wireprofile.UpstreamWireProfileViberMateValue)
	})
	t.Run("A2_reasoning_tool_round_trip", func(t *testing.T) {
		testClaudeChatGPTReasoningToolRoundTrip(t, binary)
	})
	t.Run("A7_usage_limit_reached", func(t *testing.T) {
		testClaudeChatGPTUsageLimitReached(t, binary)
	})
}

type fakeChatGPTUpstream struct {
	t           *testing.T
	wireProfile string
	script      func(fakeResponsesRequest) fakeChatGPTReply
	codec       *openairesponses.Codec

	mu       sync.Mutex
	requests []fakeResponsesRequest
	other    []string
}

type fakeChatGPTReply struct {
	status      int
	headers     map[string]string
	body        string
	events      []string
	headerDelay time.Duration
}

func newFakeChatGPTUpstream(t *testing.T, wireProfile string, script func(fakeResponsesRequest) fakeChatGPTReply) *fakeChatGPTUpstream {
	t.Helper()
	codec, err := openairesponses.New(openairesponses.DefaultOptions())
	if err != nil {
		t.Fatal(err)
	}
	return &fakeChatGPTUpstream{t: t, wireProfile: wireProfile, script: script, codec: codec}
}

func (upstream *fakeChatGPTUpstream) serve(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost || r.URL.Path != "/backend-api/codex/responses" {
		upstream.mu.Lock()
		upstream.other = append(upstream.other, r.Method+" "+r.URL.Path)
		upstream.mu.Unlock()
		http.Error(w, "fake ChatGPT upstream serves only POST /backend-api/codex/responses", http.StatusNotFound)
		return
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, 32<<20))
	if err != nil {
		upstream.t.Errorf("fake ChatGPT upstream body: %v", err)
		return
	}
	request := fakeResponsesRequest{at: time.Now(), headers: r.Header.Clone(), body: body}
	if err := json.Unmarshal(body, &request.shape); err != nil {
		upstream.t.Errorf("fake ChatGPT upstream request: %v", err)
		http.Error(w, "invalid request", http.StatusBadRequest)
		return
	}
	upstream.mu.Lock()
	request.ordinal = len(upstream.requests)
	upstream.requests = append(upstream.requests, request)
	upstream.mu.Unlock()
	upstream.check(request)
	reply := upstream.script(request)
	if reply.headerDelay > 0 {
		select {
		case <-time.After(reply.headerDelay):
		case <-r.Context().Done():
			return
		}
	}
	// Attach Codex-only response headers to verify downstream metadata hygiene.
	w.Header().Set("X-Codex-Turn-State", "secret-turn-state")
	w.Header().Set("X-Codex-Primary-Used-Percent", "55")
	w.Header().Set("X-Models-Etag", "etag-chatgpt")
	w.Header().Set("Openai-Model", request.shape.Model)
	for name, value := range reply.headers {
		w.Header().Set(name, value)
	}
	if reply.status != 0 {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(reply.status)
		_, _ = io.WriteString(w, reply.body)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.WriteHeader(http.StatusOK)
	flusher, _ := w.(http.Flusher)
	for _, payload := range reply.events {
		var header struct {
			Type string `json:"type"`
		}
		if err := json.Unmarshal([]byte(payload), &header); err != nil || header.Type == "" {
			upstream.t.Errorf("fake ChatGPT event is invalid: %s", payload)
			return
		}
		if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", header.Type, payload); err != nil {
			return
		}
		if flusher != nil {
			flusher.Flush()
		}
	}
}

func (upstream *fakeChatGPTUpstream) check(request fakeResponsesRequest) {
	t := upstream.t
	at := fmt.Sprintf("ChatGPT upstream request %d", request.ordinal)
	if request.headers.Get("Authorization") != "Bearer "+claudeAcceptanceAccount {
		t.Errorf("%s did not carry managed bearer token", at)
	}
	wantOriginator := "claude_code"
	if upstream.wireProfile == wireprofile.UpstreamWireProfileViberMateValue {
		wantOriginator = "vibermate"
	}
	if got := request.headers.Get("Originator"); got != wantOriginator {
		t.Errorf("%s Originator = %q, want %q", at, got, wantOriginator)
	}
	ua := request.headers.Get("User-Agent")
	if upstream.wireProfile == wireprofile.UpstreamWireProfileViberMateValue {
		if !strings.HasPrefix(ua, "ViberMate/") {
			t.Errorf("%s User-Agent = %q, want ViberMate/...", at, ua)
		}
	} else {
		if ua == "" || strings.Contains(strings.ToLower(ua), "codex") {
			t.Errorf("%s User-Agent = %q, must honestly preserve client UA and never mention codex", at, ua)
		}
	}
	if request.headers.Get("X-Client-Request-Id") == "" {
		t.Errorf("%s missing X-Client-Request-Id", at)
	}
	// Never-send list (design 13.2).
	for name := range request.headers {
		lower := strings.ToLower(name)
		if lower == "version" ||
			lower == "x-openai-subagent" ||
			lower == "x-openai-internal-codex-responses-lite" ||
			lower == "x-openai-client-attestation" ||
			strings.HasPrefix(lower, "x-codex-") {
			t.Errorf("%s sent forbidden Codex header %s=%q", at, name, request.headers.Get(name))
		}
	}
	var root map[string]json.RawMessage
	if err := json.Unmarshal(request.body, &root); err != nil {
		t.Errorf("%s invalid JSON: %v", at, err)
		return
	}
	for _, forbidden := range []string{"tools", "max_output_tokens", "temperature", "top_p"} {
		if _, present := root[forbidden]; present {
			t.Errorf("%s included forbidden ChatGPT field %q", at, forbidden)
		}
	}
	if _, _, err := upstream.codec.DecodeCompatibleClientRequest(request.body); err != nil {
		t.Errorf("%s compatible decoder rejected ChatGPT body: %v", at, err)
	}
}

func (upstream *fakeChatGPTUpstream) snapshot() ([]fakeResponsesRequest, []string) {
	upstream.mu.Lock()
	defer upstream.mu.Unlock()
	return slices.Clone(upstream.requests), slices.Clone(upstream.other)
}

func newClaudeChatGPTRun(t *testing.T, ctx context.Context, binary, wireProfile string, script func(fakeResponsesRequest) fakeChatGPTReply) (*claudeAcceptanceRun, *fakeChatGPTUpstream) {
	t.Helper()
	upstream := newFakeChatGPTUpstream(t, wireProfile, script)
	directory := t.TempDir()
	f := task7Open(t, ctx, filepath.Join(directory, "data"))
	environmentID := environment.EnvironmentID("claude-chatgpt")
	f.configureFor(task7Config{
		AccountID:              claudeAcceptanceAccount,
		AccountName:            "ChatGPT Opt-In",
		ProviderToken:          claudeAcceptanceAccount,
		EndpointID:             upstreamendpoint.ChatGPTOfficialID,
		AllowTranslatedClients: true,
		Environments: []task7EnvironmentConfig{{
			ID:              environmentID,
			Name:            "Claude Code \u00b7 ChatGPT",
			Mode:            environment.ContentRecordingFull,
			ClientProtocol:  environment.ClientProtocolAnthropicMessages,
			ClientOrigin:    "https://api.anthropic.com",
			BackendProtocol: environment.ClientProtocolOpenAIResponses,
			Customize: func(aggregate *environment.Environment) {
				route := &aggregate.ClientEndpoints[0].ProtocolPlans[0].Destination.Upstream.Routes[0]
				route.ModelPolicy = environment.ModelPolicy{Revision: 1, Mode: environment.ModelModeMap, Mappings: slices.Clone(claudeAcceptanceModels)}
				route.WireProfileRef = wireProfile
			},
		}},
	})
	exchanges := &recordingExchanges{}
	proxy := f.bindWith(http.HandlerFunc(upstream.serve), task7BindOptions{
		ProviderHost:    "chatgpt.com",
		ClientHostPorts: []task7HostPort{{RuleID: "claude.anthropic", Host: "api.anthropic.com", Port: 443}},
		Exchanges: func(next exchange.Executor) exchange.Executor {
			exchanges.next = next
			return exchanges
		},
	})
	home := filepath.Join(directory, "client")
	task7Must(t, os.Mkdir(home, 0o700))
	rootPEM := filepath.Join(directory, "runtime-root.pem")
	task7Must(t, os.WriteFile(rootPEM, f.runtime.LocalRootCertificate().CertificatePEM(), 0o600))
	grant, err := f.runtime.captureRuns.Create(ctx, capturerun.CreateCommand{CWD: home, CanonicalExecutablePath: binary, ExecutableLabel: "claude", Lifetime: 5 * time.Minute, CatalogRevision: 1})
	task7Must(t, err)
	capture, err := captureidentity.New(captureidentity.KindManagedRun, grant.Run.ID)
	task7Must(t, err)
	profile, err := clienttarget.NewProfile("claude-code", clienttarget.EnvironmentFacts{})
	task7Must(t, err)
	_, _, err = f.runtime.assignments.CreateForLaunch(ctx, captureassignment.CreateCommand{Capture: capture, EnvironmentID: environmentID, Source: captureassignment.SourceLaunch, ClientProfile: profile})
	task7Must(t, err)
	proxy.User = url.UserPassword("capture", grant.ProxyCapability.Value())
	return &claudeAcceptanceRun{fixture: f, proxy: proxy, home: home, rootPEM: rootPEM, grant: grant, exchanges: exchanges}, upstream
}

// chatGPTEvents emits ChatGPT-style SSE: a leading keepalive and no
// response.created event.
func chatGPTEvents(turn responsesTurn) []string {
	events := []string{`{"type":"keepalive"}`}
	for _, payload := range turn.events() {
		if strings.Contains(payload, `"type":"response.created"`) {
			continue
		}
		events = append(events, payload)
	}
	return events
}

func testClaudeChatGPTPlainText(t *testing.T, binary, wireProfile string) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	run, upstream := newClaudeChatGPTRun(t, ctx, binary, wireProfile, func(request fakeResponsesRequest) fakeChatGPTReply {
		return fakeChatGPTReply{events: chatGPTEvents(responsesTurn{
			id:    "resp_cg_a1",
			model: request.shape.Model,
			text:  claudeAcceptanceReply,
			usage: responsesTurnUsage{input: 500, cached: 300, output: 12},
		})}
	})
	_, _ = requireTurn(t, ctx, run, binary, []string{"-p", "Reply with the fixture text", "--output-format", "json"}, claudeAcceptanceReply)
	task7Must(t, run.fixture.pipeline.Drain(ctx))
	requests, other := upstream.snapshot()
	if len(requests) != 1 || len(other) != 0 {
		t.Fatalf("requests=%d other=%v", len(requests), other)
	}
	// Verify downstream envelope contains no Codex metadata.
	for _, record := range run.exchanges.snapshot() {
		for _, event := range record.snapshot() {
			if event.kind != "begin" {
				continue
			}
			for name := range event.headers {
				lower := strings.ToLower(name)
				if strings.HasPrefix(lower, "x-codex-") || lower == "x-models-etag" || lower == "openai-model" {
					t.Errorf("Codex header %s leaked downstream to Claude Code", name)
				}
			}
		}
	}
}

func testClaudeChatGPTReasoningToolRoundTrip(t *testing.T, binary string) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	const final = "chatgpt a2 done"
	run, upstream := newClaudeChatGPTRun(t, ctx, binary, wireprofile.UpstreamWireProfileFollowClientValue, func(request fakeResponsesRequest) fakeChatGPTReply {
		if len(request.shape.outputs()) == 0 {
			return fakeChatGPTReply{events: chatGPTEvents(responsesTurn{
				id:        "resp_cg_a2_1",
				model:     request.shape.Model,
				reasoning: &responsesReasoning{id: "rs_cg_a2", encrypted: "ENC-CG-A2", parts: []string{"Run echo."}},
				calls:     []responsesCall{{id: "call_cg_a2", name: "Bash", arguments: `{"command":"echo cg-a2-marker","description":"Print marker"}`}},
				usage:     responsesTurnUsage{input: 400, output: 20},
			})}
		}
		return fakeChatGPTReply{events: chatGPTEvents(responsesTurn{
			id:    "resp_cg_a2_2",
			model: request.shape.Model,
			text:  final,
			usage: responsesTurnUsage{input: 500, output: 10},
		})}
	})
	_, _ = requireTurn(t, ctx, run, binary, []string{
		"-p", "Run the Bash tool", "--output-format", "stream-json", "--verbose", "--dangerously-skip-permissions",
	}, final)
	task7Must(t, run.fixture.pipeline.Drain(ctx))
	requests, other := upstream.snapshot()
	if len(other) != 0 || len(requests) < 2 {
		t.Fatalf("requests=%d other=%v", len(requests), other)
	}
	// First request must carry tools in leading additional_tools item.
	if len(requests[0].shape.Input) == 0 || requests[0].shape.Input[0].Type != "additional_tools" {
		t.Fatalf("expected leading additional_tools item, got %+v", requests[0].shape.Input)
	}
	second := slices.IndexFunc(requests, func(req fakeResponsesRequest) bool { return len(req.shape.outputs()) != 0 })
	if second < 0 {
		t.Fatal("no second request with tool output")
	}
	if !bytes.Contains(requests[second].shape.outputs()["call_cg_a2"], []byte("cg-a2-marker")) {
		t.Errorf("Bash output missing marker: %s", requests[second].shape.outputs()["call_cg_a2"])
	}
}

func testClaudeChatGPTUsageLimitReached(t *testing.T, binary string) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	run, upstream := newClaudeChatGPTRun(t, ctx, binary, wireprofile.UpstreamWireProfileViberMateValue, func(_ fakeResponsesRequest) fakeChatGPTReply {
		return fakeChatGPTReply{
			status: http.StatusTooManyRequests,
			body:   `{"detail":{"type":"usage_limit_reached","message":"Limit reached","resets_in_seconds":600,"resets_at":1800000600}}`,
		}
	})
	stdout, _, err := run.claude(t, ctx, binary, []string{"-p", "Reply with the fixture text", "--output-format", "json"})
	turn, parsed := claudeAcceptanceResult(stdout)
	task7Must(t, run.fixture.pipeline.Drain(ctx))
	if err == nil && (!parsed || !turn.IsError) {
		t.Fatalf("Claude Code succeeded on 429 usage_limit_reached: stdout=%s", stdout)
	}
	requests, _ := upstream.snapshot()
	if len(requests) != 1 {
		t.Errorf("Claude Code retried usage_limit_reached (requests=%d), want 1 (x-should-retry: false)", len(requests))
	}
}

// A11: ChatGPT upstream withholds HTTP headers for 150 s (past ViberMate's
// 120 s early-envelope deadline and past Claude Code's 135 s first-byte
// deadline). ViberMate opens the Hold envelope and sends a provisional
// message_start at 120 s plus keepalives, and the turn completes cleanly in
// one request when the upstream later answers without emitting a second
// message_start.
func testClaudeOnResponsesChatGPTEarlyEnvelope(t *testing.T, binary string) {
	const delay = 150 * time.Second
	const earlyWatchdog = "CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=135000"
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Minute)
	defer cancel()
	run, upstream := newClaudeChatGPTRun(t, ctx, binary, wireprofile.UpstreamWireProfileFollowClientValue, func(request fakeResponsesRequest) fakeChatGPTReply {
		return fakeChatGPTReply{
			headerDelay: delay,
			events: chatGPTEvents(responsesTurn{
				id:    "resp_cg_a11",
				model: request.shape.Model,
				text:  "a11 after early envelope",
				usage: responsesTurnUsage{input: 300, output: 10},
			}),
		}
	})
	started := time.Now()
	_, _ = requireTurn(t, ctx, run, binary, []string{"-p", "Reply with the fixture text", "--output-format", "json"}, "a11 after early envelope", earlyWatchdog)
	if elapsed := time.Since(started); elapsed < delay {
		t.Fatalf("turn finished in %s, less than scripted header delay %s", elapsed, delay)
	}
	task7Must(t, run.fixture.pipeline.Drain(ctx))
	requests, other := upstream.snapshot()
	if len(requests) != 1 || len(other) != 0 {
		t.Fatalf("requests=%d other=%v", len(requests), other)
	}
	records := run.exchanges.snapshot()
	if len(records) == 0 {
		t.Fatal("no exchange record captured")
	}
	written := ""
	for _, event := range records[0].snapshot() {
		if event.kind == "write" {
			written += string(event.bytes)
		}
	}
	if count := strings.Count(written, "event: message_start"); count != 1 {
		t.Fatalf("downstream message_start count = %d, want 1", count)
	}
	if !strings.Contains(written, `"id":"msg_vm_`) {
		t.Fatalf("expected early provisional msg_vm_ id in downstream stream")
	}
}
