package exchange

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"image"
	"image/png"
	"strings"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/accountselector"
	"github.com/vibe-agi/vibermate/internal/codelibrary"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/operationcatalog"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/tokenestimate"
)

// These tests answer Anthropic count_tokens on the production Anthropic
// Messages to OpenAI Responses path (design 10). Nothing may reach a provider
// or lease an account.

const countTokensPath = "/v1/messages/count_tokens"

func countTokensPlan(t *testing.T, account testAccount, configure ...func(*testPlanOptions)) environment.RequestPlan {
	t.Helper()
	return translatedPlan(t, account, append([]func(*testPlanOptions){func(options *testPlanOptions) {
		options.requestPath = countTokensPath
	}}, configure...)...)
}

func estimateTokens(t *testing.T, pipeline *Pipeline, plan environment.RequestPlan, body []byte) (int, error) {
	t.Helper()
	options := []ClientRequestOption{WithOriginalHeaders(claudeClientHeaders)}
	if pipeline.bodyAdmission != nil {
		lease, err := pipeline.bodyAdmission.AcquirePlan(t.Context(), plan)
		if err != nil {
			t.Fatal(err)
		}
		defer lease.Release()
		options = append(options, WithBodyLease(lease))
	}
	return pipeline.EstimateInputTokens(t.Context(), mustClientRequestWithOptions(t, "exchange-count", plan, body, options...))
}

// pixelPNG is a w x h grey PNG, base64 encoded.
func pixelPNG(t *testing.T, w, h int) string {
	t.Helper()
	var encoded bytes.Buffer
	if err := png.Encode(&encoded, image.NewGray(image.Rect(0, 0, w, h))); err != nil {
		t.Fatal(err)
	}
	return base64.StdEncoding.EncodeToString(encoded.Bytes())
}

// handCountedBody is design 15.5's A13 body as Claude Code shapes a count:
// no max_tokens, thinking enabled with a budget, three text blocks, one
// 64x64 PNG and one tool. Its estimate is worked out by hand in the test.
func handCountedBody(t *testing.T) []byte {
	t.Helper()
	return []byte(`{"model":"claude-client-alias","thinking":{"type":"enabled","budget_tokens":1024},` +
		`"tools":[{"name":"Bash","description":"Run a shell command.",` +
		`"input_schema":{"type":"object","properties":{"command":{"type":"string"}},"required":["command"]}}],` +
		`"messages":[{"role":"user","content":[` +
		`{"type":"text","text":"Describe the attached image."},` +
		`{"type":"image","source":{"type":"base64","media_type":"image/png","data":"` + pixelPNG(t, 64, 64) + `"}},` +
		`{"type":"text","text":"It is a 64 by 64 square."},` +
		`{"type":"text","text":"Thanks, ` + strings.Repeat(string(rune(0x8c22)), 2) + `."}]}]}`)
}

// handCountedTokens is handCountedBody's estimate, by the rules of design 10
// and S8.7:
//
//	one user message item                                          4
//	"Describe the attached image."  28 ASCII bytes, ceil(28/4)     7
//	"It is a 64 by 64 square."      24 ASCII bytes, ceil(24/4)     6
//	"Thanks, " + "." and two CJK runes: ceil(9/4) + 2              5
//	64x64 PNG: one 512-pixel tile, 85 + 170                       255
//	tool Bash: 8 + name ceil(4/4) + description ceil(20/4)
//	           + schema of 83 bytes ceil(83/4) = 8 + 1 + 5 + 21    35
//	                                                             ---
//	                                                             312
const handCountedTokens = 312

func TestTokenCountIsAnsweredFromThePlannedRequestWithoutAProvider(t *testing.T) {
	plan := countTokensPlan(t, translatedPrimary)
	authority := newAccountAuthority(t, translatedPrimary)
	provider := &providerDouble{}
	for name, pipeline := range map[string]*Pipeline{
		"body admission": newTranslatedPipeline(t, authority, provider, approvedDecisions()),
		"plain": newTranslatedPipeline(t, authority, provider, approvedDecisions(),
			func(options *Options) { options.BodyAdmission = nil }),
	} {
		t.Run(name, func(t *testing.T) {
			if !pipeline.EstimatesInputTokens(plan) {
				t.Fatal("the translated route does not answer token counts")
			}
			tokens, err := estimateTokens(t, pipeline, plan, handCountedBody(t))
			if err != nil || tokens != handCountedTokens {
				t.Fatalf("EstimateInputTokens() = %d, %v; want %d", tokens, err, handCountedTokens)
			}
		})
	}
	// The pieces of the hand count, so a changed rule shows where it moved.
	if got := tokenestimate.ImageTokens(64, 64); got != 255 {
		t.Fatalf("a 64x64 image costs %d", got)
	}
	if provider.callCount() != 0 || len(authority.snapshot()) != 0 {
		t.Fatalf("a token count reached the provider (%d calls) or leased an account (%d)", provider.callCount(), len(authority.snapshot()))
	}
}

// The count reads what would be sent: Claude Code's attribution line never
// leaves the machine, so it costs nothing, and a body without thinking is
// counted as well.
func TestTokenCountLeavesOutWhatWouldNotBeSent(t *testing.T) {
	plan := countTokensPlan(t, translatedPrimary)
	pipeline := newTranslatedPipeline(t, newAccountAuthority(t, translatedPrimary), &providerDouble{}, approvedDecisions())
	plain := []byte(`{"model":"claude-client-alias","messages":[{"role":"user","content":"list files"}]}`)
	// One message item, then "list files": ceil(10/4).
	if tokens, err := estimateTokens(t, pipeline, plan, plain); err != nil || tokens != tokenestimate.PerItem+3 {
		t.Fatalf("plain count = %d, %v", tokens, err)
	}
	billed := []byte(`{"model":"claude-client-alias","system":[` +
		`{"type":"text","text":"x-anthropic-billing-header: cc_version=2.1.329; cc_entrypoint=sdk-cli;"},` +
		`{"type":"text","text":"Be brief."}],"messages":[{"role":"user","content":"list files"}]}`)
	// The developer message holds only "Be brief.": one item, ceil(9/4).
	if tokens, err := estimateTokens(t, pipeline, plan, billed); err != nil || tokens != 2*tokenestimate.PerItem+3+3 {
		t.Fatalf("count with the billing line = %d, %v", tokens, err)
	}
}

// countBodyOf turns a Claude Code messages request into the count_tokens
// body it would send for the same conversation.
func countBodyOf(t *testing.T, messages []byte) []byte {
	t.Helper()
	var body map[string]json.RawMessage
	if err := json.Unmarshal(messages, &body); err != nil {
		t.Fatal(err)
	}
	delete(body, "max_tokens")
	delete(body, "stream")
	body["thinking"] = json.RawMessage(`{"type":"enabled","budget_tokens":1024}`)
	encoded, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	return encoded
}

// The count is encoded for the route's frozen target and account, so
// reasoning bound to the route is counted exactly when it would be
// replayed: on the route that minted it, not on one with another account,
// and not when an account selector would choose the account (a count runs
// no selector and binds to none).
func TestTokenCountCountsOnlyReasoningTheRouteWouldReplay(t *testing.T) {
	message, _ := firstTurn(t, translatedPlan(t, translatedPrimary), translatedPrimary)
	body := countBodyOf(t, replayedTurn(t, message))
	count := func(plan environment.RequestPlan, accounts ...testAccount) int {
		t.Helper()
		provider := &providerDouble{}
		authority := newAccountAuthority(t, accounts...)
		pipeline := newTranslatedPipeline(t, authority, provider, approvedDecisions())
		tokens, err := estimateTokens(t, pipeline, plan, body)
		if err != nil {
			t.Fatal(err)
		}
		if provider.callCount() != 0 || len(authority.snapshot()) != 0 {
			t.Fatal("a token count reached the provider or leased an account")
		}
		return tokens
	}
	same := count(countTokensPlan(t, translatedPrimary), translatedPrimary)
	other := count(countTokensPlan(t, translatedSecondary), translatedSecondary)
	selected := count(countTokensPlan(t, translatedPrimary, func(options *testPlanOptions) {
		options.preferred = ""
		options.accounts = []testAccount{translatedPrimary, translatedSecondary}
		options.selector = &codelibrary.AccountSelectorRevision{
			ID: "count-selector", Revision: 1, CollectionID: "routing", DisplayName: "Primary",
			Policy:      accountselector.Policy{JavaScript: `selection.accountId = "account.primary";`},
			PublishedAt: time.Date(2026, 11, 1, 0, 0, 0, 0, time.UTC),
		}
	}), translatedPrimary, translatedSecondary)
	// The replayed reasoning item: one item and "Plan first.", ceil(11/4).
	if same-other != tokenestimate.PerItem+3 {
		t.Fatalf("count on the minting route = %d, on another account = %d", same, other)
	}
	if selected != other {
		t.Fatalf("count under an account selector = %d, want %d (no account bound)", selected, other)
	}
}

// Only a composed path that counts answers locally. The Anthropic to Chat
// path, built with New, keeps the loopback's refusal, as do a same-dialect
// route, an Original Destination and a translated route a restored revision
// still sends to a ChatGPT plan.
func TestTokenCountsAreAnsweredOnlyOnTranslatedRoutes(t *testing.T) {
	pipeline := newTranslatedPipeline(t, newAccountAuthority(t, translatedPrimary), &providerDouble{}, approvedDecisions())
	if !pipeline.EstimatesInputTokens(countTokensPlan(t, translatedPrimary)) {
		t.Fatal("the translated route does not answer token counts")
	}
	for _, test := range []struct {
		name string
		plan environment.RequestPlan
		want error
	}{
		{"anthropic to chat", countTokensPlan(t, translatedPrimary, func(options *testPlanOptions) {
			options.backend = protocolspec.DialectOpenAIChat
		}), errTokenCountNotLocal},
		{"anthropic to anthropic", countTokensPlan(t, translatedPrimary, func(options *testPlanOptions) {
			options.backend = protocolspec.DialectAnthropicMessages
		}), errTokenCountNotLocal},
		{"original destination", mustEnvironmentRequestPlan(t, testPlanOptions{
			destination: environment.DestinationKindOriginal, requestPath: countTokensPath,
		}), errTokenCountNotLocal},
		{"restored ChatGPT route", countTokensPlan(t, translatedPrimary, func(options *testPlanOptions) {
			options.providerOrigin, options.restore = "https://chatgpt.com/backend-api/codex", true
		}), errTranslatedChatGPTTarget},
	} {
		t.Run(test.name, func(t *testing.T) {
			if test.plan.Operation().ID().String() != operationcatalog.AnthropicMessagesCountTokensID {
				t.Fatalf("plan resolved %s", test.plan.Operation().ID())
			}
			if pipeline.EstimatesInputTokens(test.plan) {
				t.Fatal("the route answers token counts")
			}
			_, err := estimateTokens(t, pipeline, test.plan, handCountedBody(t))
			if ReasonOf(err) != ReasonEnvironmentPlanInvalid || !errors.Is(err, test.want) {
				t.Fatalf("EstimateInputTokens() error = %v", err)
			}
		})
	}
}

// A count refuses what the request itself would be refused for, in the
// client's terms, and a messages request cannot be counted as one.
func TestTokenCountRefusesInvalidInput(t *testing.T) {
	plan := countTokensPlan(t, translatedPrimary)
	pipeline := newTranslatedPipeline(t, newAccountAuthority(t, translatedPrimary), &providerDouble{}, approvedDecisions())
	if _, err := estimateTokens(t, pipeline, plan, []byte(`{"model":"claude-client-alias","messages":`)); ReasonOf(err) != ReasonInvalidExchangeRequest {
		t.Fatalf("malformed body error = %v", err)
	}
	if _, err := estimateTokens(t, pipeline, plan, []byte(`{"model":"claude-client-alias","messages":[{"role":"user","content":"hi"}],"tools":[{"type":"web_search_20250305","name":"web_search"}]}`)); ReasonOf(err) != ReasonUnsupportedClientInput {
		t.Fatalf("server tool error = %v", err)
	}
	// A provider file reference cannot be carried, so it is not counted.
	file := []byte(`{"model":"claude-client-alias","messages":[{"role":"user","content":[` +
		`{"type":"document","source":{"type":"file","file_id":"file_011"}}]}]}`)
	_, err := estimateTokens(t, pipeline, plan, file)
	var failure *Failure
	if ReasonOf(err) != ReasonUnsupportedClientInput || !errors.As(err, &failure) || failure.Provider == nil {
		t.Fatalf("file reference error = %v", err)
	}
	messages := translatedPlan(t, translatedPrimary)
	_, err = pipeline.EstimateInputTokens(t.Context(), mustClientRequest(t, "exchange-count-messages", messages, claudeBody(claudeFirstTurn)))
	if ReasonOf(err) != ReasonEnvironmentPlanInvalid {
		t.Fatalf("messages request error = %v", err)
	}
	// The model pipeline never serves the token-count operation itself.
	plain := newTranslatedPipeline(t, newAccountAuthority(t, translatedPrimary), &providerDouble{}, approvedDecisions(),
		func(options *Options) { options.BodyAdmission = nil })
	if _, err := plain.Execute(t.Context(), mustClientRequest(t, "exchange-count-execute", plan, handCountedBody(t)), &downstreamRecorder{}); ReasonOf(err) != ReasonEnvironmentPlanInvalid {
		t.Fatalf("Execute() of a token count error = %v", err)
	}
}
