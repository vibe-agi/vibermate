package exchange

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/messagetransform"
	"github.com/vibe-agi/vibermate/internal/protocolcore"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/providertransport"
	"github.com/vibe-agi/vibermate/internal/wireprofile"
)

const chatGPTTranslatedOrigin = "https://chatgpt.com"

var chatGPTAccountOptIn = testAccount{
	id:                     "account.chatgpt",
	revision:               1,
	epoch:                  1,
	allowTranslatedClients: true,
}

func chatGPTTranslatedPlan(t *testing.T, account testAccount, configure ...func(*testPlanOptions)) environment.RequestPlan {
	t.Helper()
	return translatedPlan(t, account, func(options *testPlanOptions) {
		options.providerOrigin = chatGPTTranslatedOrigin
		options.realm = "openai.chatgpt"
		for _, fn := range configure {
			fn(options)
		}
	})
}

func TestTranslatedChatGPTHonestIdentityAndAntiSpoofing(t *testing.T) {
	t.Parallel()
	body := []byte(`{"model":"claude-client-alias","max_tokens":1024,"stream":true,"metadata":{"user_id":"{\"session_id\":\"sess-chatgpt-1\"}"},"messages":[{"role":"user","content":"hello"}]}`)
	okSSE := "event: response.output_item.done\ndata: {\"type\":\"response.output_item.done\",\"output_index\":0,\"item\":{\"type\":\"message\",\"id\":\"msg_1\",\"role\":\"assistant\",\"status\":\"completed\",\"content\":[{\"type\":\"output_text\",\"text\":\"hi\"}]}}\n\n" +
		"event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":{\"id\":\"resp_1\",\"model\":\"gpt-provider\",\"status\":\"completed\",\"output\":[],\"usage\":{\"input_tokens\":10,\"output_tokens\":2,\"total_tokens\":12}}}\n\n"

	for _, tc := range []struct {
		name           string
		wireProfile    string
		wantOriginator string
	}{
		{"follow_client_identifies_as_claude_code", wireprofile.UpstreamWireProfileFollowClientValue, "claude_code"},
		{"vibermate_profile_identifies_as_vibermate", wireprofile.UpstreamWireProfileViberMateValue, "vibermate"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			t.Parallel()
			var captured http.Header
			provider := providerFunc(func(_ context.Context, req providertransport.Request) (*http.Response, providertransport.Evidence, error) {
				captured = req.Headers()
				return &http.Response{
					StatusCode: http.StatusOK,
					Header:     http.Header{"Content-Type": {"text/event-stream"}},
					Body:       io.NopCloser(strings.NewReader(okSSE)),
				}, providertransport.Evidence{}, nil
			})
			plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn, func(options *testPlanOptions) {
				options.wireProfile = tc.wireProfile
			})
			pipeline := newTranslatedPipeline(t, newAccountAuthority(t, chatGPTAccountOptIn), provider, allowAllTools())
			downstream := &downstreamRecorder{}
			lease, err := pipeline.bodyAdmission.AcquirePlan(t.Context(), plan)
			if err != nil {
				t.Fatal(err)
			}
			defer lease.Release()
			req := mustClientRequestWithOptions(t, "exch-chatgpt-"+tc.name, plan, body,
				WithBodyLease(lease), WithOriginalHeaders(claudeClientHeaders),
				WithAnthropicBetaHeader("interleaved-thinking-2025-05-14"),
				WithClientUserAgent("claude-cli/2.1.330 (external, cli)"),
				WithClientProtocolEvidence([]protocolcore.ProtocolEvidenceValue{
					{Name: "claude.session_id", Value: "sess-chatgpt-1"},
				}),
			)
			_, execErr := pipeline.Execute(t.Context(), req, downstream)
			turn := translatedTurn{err: execErr, downstream: downstream}
			if turn.err != nil {
				t.Fatalf("unexpected error: %v", turn.err)
			}
			if got := captured.Get("Originator"); got != tc.wantOriginator {
				t.Fatalf("Originator = %q, want %q", got, tc.wantOriginator)
			}
			if got := captured.Get("X-Client-Request-Id"); got != "exch-chatgpt-"+tc.name {
				t.Fatalf("X-Client-Request-Id = %q", got)
			}
			if got := captured.Get("Session-Id"); !strings.HasPrefix(got, "vm1-") {
				t.Fatalf("Session-Id = %q, want vm1-... prefix", got)
			}
			for _, forbidden := range []string{
				"Version",
				"X-Codex-Turn-State",
				"X-Codex-Turn-Metadata",
				"X-Codex-Window-Id",
				"X-Codex-Beta-Features",
				"X-Codex-Routing-Hint",
				"X-Codex-Parent-Thread-Id",
				"X-Openai-Subagent",
				"x-openai-internal-codex-responses-lite",
				"x-openai-client-attestation",
			} {
				if value := captured.Get(forbidden); value != "" {
					t.Errorf("forbidden header %s = %q was sent to ChatGPT", forbidden, value)
				}
			}
		})
	}

	// Post-script anti-spoofing: a request script that injects Codex identity or
	// forbidden headers is refused before any upstream send.
	for _, scriptCase := range []struct {
		name        string
		wireProfile string
		script      string
	}{
		{
			name:        "codex_originator_under_vibermate",
			wireProfile: wireprofile.UpstreamWireProfileViberMateValue,
			script:      `request.headers["originator"] = "codex_cli_rs";`,
		},
		{
			name:        "codex_originator_under_follow_client",
			wireProfile: wireprofile.UpstreamWireProfileFollowClientValue,
			script:      `request.headers["originator"] = "codex_cli_rs";`,
		},
		{
			name:        "script_user_agent_under_vibermate",
			wireProfile: wireprofile.UpstreamWireProfileViberMateValue,
			script:      `request.headers["user-agent"] = "custom/1.0";`,
		},
		{
			name:        "codex_user_agent_under_follow_client",
			wireProfile: wireprofile.UpstreamWireProfileFollowClientValue,
			script:      `request.headers["user-agent"] = "codex_cli_rs/0.171.0";`,
		},
		{
			name:        "lite_header_refused",
			wireProfile: wireprofile.UpstreamWireProfileFollowClientValue,
			script:      `request.headers["x-openai-internal-codex-responses-lite"] = "1";`,
		},
		{
			name:        "version_header_refused",
			wireProfile: wireprofile.UpstreamWireProfileFollowClientValue,
			script:      `request.headers["version"] = "0.171.0";`,
		},
		{
			name:        "codex_beta_features_refused",
			wireProfile: wireprofile.UpstreamWireProfileFollowClientValue,
			script:      `request.headers["x-codex-beta-features"] = "feature";`,
		},
	} {
		t.Run("script_"+scriptCase.name, func(t *testing.T) {
			t.Parallel()
			sent := false
			provider := providerFunc(func(_ context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
				sent = true
				return nil, providertransport.Evidence{}, errors.New("provider should not be called")
			})
			plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn, func(options *testPlanOptions) {
				options.wireProfile = scriptCase.wireProfile
				options.transform = messagetransform.Policy{
					RequestJavaScript: scriptCase.script,
				}
			})
			pipeline := newTranslatedPipeline(t, newAccountAuthority(t, chatGPTAccountOptIn), provider, allowAllTools())
			turn := runTranslated(t, pipeline, plan, "exch-spoof-"+scriptCase.name, body)
			if sent {
				t.Fatal("spoofed request reached the provider")
			}
			var failure *Failure
			if !errors.As(turn.err, &failure) || failure.Code != ReasonMessageTransformFailed {
				t.Fatalf("err = %v, want ReasonMessageTransformFailed", turn.err)
			}
		})
	}

	t.Run("revoked_opt_in_at_lease_time_refused", func(t *testing.T) {
		t.Parallel()
		revoked := chatGPTAccountOptIn
		revoked.allowTranslatedClients = false
		sent := false
		provider := providerFunc(func(_ context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
			sent = true
			return nil, providertransport.Evidence{}, errors.New("provider should not be called")
		})
		// Plan compiled when opt-in was true, but authority returns AllowTranslatedClients=false.
		plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn)
		pipeline := newTranslatedPipeline(t, newAccountAuthority(t, revoked), provider, allowAllTools())
		turn := runTranslated(t, pipeline, plan, "exch-revoked", body)
		if sent {
			t.Fatal("request reached provider after opt-in was revoked")
		}
		var failure *Failure
		if !errors.As(turn.err, &failure) || failure.Code != ReasonEnvironmentPlanInvalid {
			t.Fatalf("err = %v, want ReasonEnvironmentPlanInvalid", turn.err)
		}
	})
}

func TestTranslatedChatGPTEarlyEnvelope(t *testing.T) {
	t.Parallel()
	if got := DefaultStreamBudgets().EarlyEnvelopeTimeout; got != 120*time.Second {
		t.Fatalf("DefaultStreamBudgets().EarlyEnvelopeTimeout = %s, want 120s", got)
	}
	body := []byte(`{"model":"claude-client-alias","max_tokens":1024,"stream":true,"messages":[{"role":"user","content":"slow turn"}]}`)
	fastBudgets := StreamBudgets{
		KeepaliveInterval:       15 * time.Millisecond,
		EarlyEnvelopeTimeout:    30 * time.Millisecond,
		ProviderProgressTimeout: 2 * time.Second,
	}

	for _, withCreated := range []bool{false, true} {
		name := "without_response_created"
		if withCreated {
			name = "with_response_created"
		}
		t.Run("delayed_success_"+name, func(t *testing.T) {
			t.Parallel()
			provider := providerFunc(func(ctx context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
				select {
				case <-time.After(85 * time.Millisecond):
				case <-ctx.Done():
					return nil, providertransport.Evidence{}, ctx.Err()
				}
				var sse strings.Builder
				if withCreated {
					sse.WriteString("event: response.created\ndata: {\"type\":\"response.created\",\"response\":{\"id\":\"resp_slow\",\"model\":\"gpt-provider\",\"created_at\":1}}\n\n")
				}
				sse.WriteString("event: keepalive\ndata: {\"type\":\"keepalive\"}\n\n")
				sse.WriteString("event: response.output_item.done\ndata: {\"type\":\"response.output_item.done\",\"output_index\":0,\"item\":{\"type\":\"message\",\"id\":\"msg_1\",\"role\":\"assistant\",\"status\":\"completed\",\"content\":[{\"type\":\"output_text\",\"text\":\"after delay\"}]}}\n\n")
				sse.WriteString("event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":{\"id\":\"resp_slow\",\"model\":\"gpt-provider\",\"status\":\"completed\",\"output\":[],\"usage\":{\"input_tokens\":5,\"output_tokens\":2,\"total_tokens\":7}}}\n\n")
				return &http.Response{
					StatusCode: http.StatusOK,
					Header:     http.Header{"Content-Type": {"text/event-stream"}},
					Body:       io.NopCloser(strings.NewReader(sse.String())),
				}, providertransport.Evidence{}, nil
			})
			plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn)
			pipeline := newTranslatedPipeline(t, newAccountAuthority(t, chatGPTAccountOptIn), provider, allowAllTools(), func(o *Options) {
				o.Stream = fastBudgets
			})
			turn := runTranslated(t, pipeline, plan, "exch-early-"+name, body)
			if turn.err != nil {
				t.Fatalf("unexpected error: %v", turn.err)
			}
			if envelopes := turn.downstream.envelopesSnapshot(); len(envelopes) != 1 {
				t.Fatalf("envelopes = %d, want exactly 1", len(envelopes))
			}
			if turn.downstream.keepaliveCount() < 1 {
				t.Errorf("expected keepalives during pre-header delay, got %d", turn.downstream.keepaliveCount())
			}
			wire := string(turn.downstream.bytesSnapshot())
			if count := strings.Count(wire, "event: message_start"); count != 1 {
				t.Fatalf("message_start count = %d, want exactly 1:\n%s", count, wire)
			}
			if !strings.Contains(wire, `"id":"msg_vm_`) {
				t.Fatalf("early message_start did not carry minted msg_vm_ id:\n%s", wire)
			}
			if !strings.Contains(wire, "after delay") || !strings.Contains(wire, "event: message_stop") {
				t.Fatalf("stream output incomplete:\n%s", wire)
			}
		})
	}

	t.Run("delayed_429_delivered_in_band", func(t *testing.T) {
		t.Parallel()
		provider := providerFunc(func(ctx context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
			select {
			case <-time.After(75 * time.Millisecond):
			case <-ctx.Done():
				return nil, providertransport.Evidence{}, ctx.Err()
			}
			return &http.Response{
				StatusCode: http.StatusTooManyRequests,
				Header:     http.Header{"Content-Type": {"application/json"}},
				Body:       io.NopCloser(strings.NewReader(`{"detail":{"type":"usage_limit_reached","resets_in_seconds":600,"resets_at":1800000600}}`)),
			}, providertransport.Evidence{}, nil
		})
		plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn)
		pipeline := newTranslatedPipeline(t, newAccountAuthority(t, chatGPTAccountOptIn), provider, allowAllTools(), func(o *Options) {
			o.Stream = fastBudgets
		})
		turn := runTranslated(t, pipeline, plan, "exch-early-429", body)
		if turn.err == nil {
			t.Fatal("expected error for 429")
		}
		aborts := turn.downstream.abortsSnapshot()
		if len(aborts) != 1 {
			t.Fatalf("aborts = %d, want 1 in-band abort", len(aborts))
		}
		eventName, eventBody := aborts[0].NativeError.StreamEvent(protocolspec.DialectAnthropicMessages)
		if eventName != "error" || !strings.Contains(string(eventBody), "rate_limit_error") {
			t.Fatalf("unexpected in-band error event: name=%q body=%s", eventName, eventBody)
		}
	})

	t.Run("transport_resend_allowed_after_provisional_message_start", func(t *testing.T) {
		t.Parallel()
		var attempts atomic.Int32
		provider := providerFunc(func(ctx context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
			if attempts.Add(1) == 1 {
				select {
				case <-time.After(65 * time.Millisecond):
				case <-ctx.Done():
					return nil, providertransport.Evidence{}, ctx.Err()
				}
				return nil, providertransport.Evidence{}, io.ErrUnexpectedEOF
			}
			sse := "event: response.output_item.done\ndata: {\"type\":\"response.output_item.done\",\"output_index\":0,\"item\":{\"type\":\"message\",\"id\":\"msg_2\",\"role\":\"assistant\",\"status\":\"completed\",\"content\":[{\"type\":\"output_text\",\"text\":\"recovered\"}]}}\n\n" +
				"event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":{\"id\":\"resp_2\",\"model\":\"gpt-provider\",\"status\":\"completed\",\"output\":[],\"usage\":{\"input_tokens\":5,\"output_tokens\":2,\"total_tokens\":7}}}\n\n"
			return &http.Response{
				StatusCode: http.StatusOK,
				Header:     http.Header{"Content-Type": {"text/event-stream"}},
				Body:       io.NopCloser(strings.NewReader(sse)),
			}, providertransport.Evidence{}, nil
		})
		plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn)
		pipeline := newTranslatedPipeline(t, newAccountAuthority(t, chatGPTAccountOptIn), provider, allowAllTools(), func(o *Options) {
			o.Stream = fastBudgets
			o.Hold = HoldPolicy{MaxTransportResends: 1, RetryDelay: time.Millisecond, MaxDuration: time.Second}
		})
		turn := runTranslated(t, pipeline, plan, "exch-early-resend", body)
		if turn.err != nil {
			t.Fatalf("resend failed after provisional message_start: %v", turn.err)
		}
		if attempts.Load() != 2 || turn.result.TransportResends != 1 {
			t.Fatalf("attempts=%d resends=%d, want 2/1", attempts.Load(), turn.result.TransportResends)
		}
		wire := string(turn.downstream.bytesSnapshot())
		if count := strings.Count(wire, "event: message_start"); count != 1 {
			t.Fatalf("message_start count after resend = %d, want 1:\n%s", count, wire)
		}
		if !strings.Contains(wire, "recovered") {
			t.Fatalf("missing recovered body:\n%s", wire)
		}
	})

	t.Run("api_openai_com_never_commits_early", func(t *testing.T) {
		t.Parallel()
		provider := providerFunc(func(ctx context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
			select {
			case <-time.After(75 * time.Millisecond):
			case <-ctx.Done():
				return nil, providertransport.Evidence{}, ctx.Err()
			}
			return &http.Response{
				StatusCode: http.StatusTooManyRequests,
				Header:     http.Header{"Content-Type": {"application/json"}, "Retry-After": {"10"}},
				Body:       io.NopCloser(strings.NewReader(`{"error":{"code":"rate_limit_exceeded","message":"slow down"}}`)),
			}, providertransport.Evidence{}, nil
		})
		plan := translatedPlan(t, translatedPrimary)
		pipeline := newTranslatedPipeline(t, newAccountAuthority(t, translatedPrimary), provider, allowAllTools(), func(o *Options) {
			o.Stream = fastBudgets
		})
		turn := runTranslated(t, pipeline, plan, "exch-platform-no-early", body)
		if turn.err == nil {
			t.Fatal("expected 429 failure")
		}
		if envelopes := turn.downstream.envelopesSnapshot(); len(envelopes) != 0 {
			t.Fatalf("api.openai.com committed %d envelopes early, want 0", len(envelopes))
		}
		if len(turn.downstream.abortsSnapshot()) != 0 {
			t.Fatal("api.openai.com aborted in band instead of returning HTTP status error")
		}
	})
}

func TestTranslatedChatGPTUsageLimitReturnsAnthropic429WithRetryAfter(t *testing.T) {
	t.Parallel()
	body := []byte(`{"model":"claude-client-alias","max_tokens":1024,"stream":true,"metadata":{"user_id":"{\"session_id\":\"sess-chatgpt-1\"}"},"messages":[{"role":"user","content":"hello"}]}`)
	provider := providerFunc(func(_ context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
		return &http.Response{
			StatusCode: http.StatusTooManyRequests,
			Header:     http.Header{"Content-Type": {"application/json"}},
			Body:       io.NopCloser(strings.NewReader(`{"detail":{"type":"usage_limit_reached","message":"You hit your limit","resets_in_seconds":1800,"resets_at":1800001800}}`)),
		}, providertransport.Evidence{}, nil
	})
	plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn)
	pipeline := newTranslatedPipeline(t, newAccountAuthority(t, chatGPTAccountOptIn), provider, allowAllTools())
	turn := runTranslated(t, pipeline, plan, "exch-usage-limit", body)
	var failure *Failure
	if !errors.As(turn.err, &failure) {
		t.Fatalf("err = %v, want *Failure", turn.err)
	}
	if status := failure.NativeError.ClientStatus(protocolspec.DialectAnthropicMessages); status != http.StatusTooManyRequests {
		t.Fatalf("client status = %d, want 429", status)
	}
	headers := failure.NativeError.HeadersForDialect(protocolspec.DialectAnthropicMessages)
	if headers.Get("Retry-After") != "1800" || headers.Get("X-Should-Retry") != "false" {
		t.Fatalf("unexpected Anthropic error headers: %+v", headers)
	}
	payload := failure.NativeError.ForDialect(protocolspec.DialectAnthropicMessages)
	var wire struct {
		Type    string `json:"type"`
		Message string `json:"message"`
	}
	if err := json.Unmarshal(payload, &wire); err != nil || wire.Type != "rate_limit_error" {
		t.Fatalf("unexpected Anthropic payload: %s (%v)", payload, err)
	}
}

func TestTranslatedChatGPTMetadataHygiene(t *testing.T) {
	t.Parallel()
	codexHeaders := http.Header{
		"Content-Type":                 {"text/event-stream"},
		"X-Request-Id":                 {"req_ok"},
		"X-Codex-Turn-State":           {"secret-turn-state"},
		"X-Codex-Primary-Used-Percent": {"42"},
		"X-Codex-Credits-Balance":      {"100"},
		"X-Models-Etag":                {"etag-123"},
		"Openai-Model":                 {"gpt-6.2-sol"},
		"X-Openai-Model":               {"gpt-6.2-sol"},
		"X-Reasoning-Included":         {"true"},
	}

	// Native Codex still sees Codex headers.
	codexFiltered := nativeResponseHeadersForDialect(codexHeaders, protocolspec.DialectOpenAIResponses)
	for _, want := range []string{"X-Codex-Turn-State", "X-Codex-Primary-Used-Percent", "X-Models-Etag", "Openai-Model"} {
		if codexFiltered.Get(want) == "" {
			t.Errorf("native Codex lost %s", want)
		}
	}

	// Anthropic client never receives Codex or OpenAI model metadata, with or without a response script.
	body := []byte(`{"model":"claude-client-alias","max_tokens":1024,"stream":true,"metadata":{"user_id":"{\"session_id\":\"sess-chatgpt-1\"}"},"messages":[{"role":"user","content":"hello"}]}`)
	okSSE := "event: response.output_item.done\ndata: {\"type\":\"response.output_item.done\",\"output_index\":0,\"item\":{\"type\":\"message\",\"id\":\"msg_1\",\"role\":\"assistant\",\"status\":\"completed\",\"content\":[{\"type\":\"output_text\",\"text\":\"clean\"}]}}\n\n" +
		"event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":{\"id\":\"resp_h1\",\"model\":\"gpt-provider\",\"status\":\"completed\",\"output\":[],\"usage\":{\"input_tokens\":5,\"output_tokens\":2,\"total_tokens\":7}}}\n\n"

	for _, withScript := range []bool{false, true} {
		name := "no_script"
		if withScript {
			name = "with_response_script"
		}
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			provider := providerFunc(func(_ context.Context, _ providertransport.Request) (*http.Response, providertransport.Evidence, error) {
				return &http.Response{
					StatusCode: http.StatusOK,
					Header:     codexHeaders.Clone(),
					Body:       io.NopCloser(strings.NewReader(okSSE)),
				}, providertransport.Evidence{}, nil
			})
			plan := chatGPTTranslatedPlan(t, chatGPTAccountOptIn, func(options *testPlanOptions) {
				if withScript {
					options.transform = messagetransform.Policy{
						ResponseJavaScript: `response.headers["x-codex-injected"] = "bad";`,
					}
				}
			})
			pipeline := newTranslatedPipeline(t, newAccountAuthority(t, chatGPTAccountOptIn), provider, allowAllTools())
			turn := runTranslated(t, pipeline, plan, "exch-hygiene-"+name, body)
			if turn.err != nil {
				t.Fatalf("unexpected error: %v", turn.err)
			}
			envelopes := turn.downstream.envelopesSnapshot()
			if len(envelopes) != 1 {
				t.Fatalf("envelopes = %d, want 1", len(envelopes))
			}
			got := envelopes[0].Headers()
			for key := range got {
				lower := strings.ToLower(key)
				if strings.HasPrefix(lower, "x-codex-") ||
					lower == "x-models-etag" ||
					lower == "openai-model" ||
					lower == "x-openai-model" ||
					lower == "x-reasoning-included" {
					t.Errorf("forbidden header %s=%v leaked to Anthropic client", key, got[key])
				}
			}
		})
	}
}

func allowAllTools() ToolDecisionGate {
	return &decisionDouble{decision: ToolDecision{Outcome: ToolDecisionApproved}}
}

type providerFunc func(context.Context, providertransport.Request) (*http.Response, providertransport.Evidence, error)

func (fn providerFunc) Do(ctx context.Context, req providertransport.Request) (*http.Response, providertransport.Evidence, error) {
	return fn(ctx, req)
}
