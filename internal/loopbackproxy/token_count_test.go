package loopbackproxy_test

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/anthropics/anthropic-sdk-go"
	"github.com/vibe-agi/vibermate/internal/anthropicchat"
	"github.com/vibe-agi/vibermate/internal/anthropicresponses"
	"github.com/vibe-agi/vibermate/internal/clientannotation"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/exchange"
	"github.com/vibe-agi/vibermate/internal/loopbackproxy"
	"github.com/vibe-agi/vibermate/internal/offlinehold"
	"github.com/vibe-agi/vibermate/internal/operationcatalog"
	"github.com/vibe-agi/vibermate/internal/originidentity"
	"github.com/vibe-agi/vibermate/internal/protocolpath"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/providertransport"
	"github.com/vibe-agi/vibermate/internal/responseschat"
	"github.com/vibe-agi/vibermate/internal/tokenestimate"
	"github.com/vibe-agi/vibermate/internal/wireprofile"
)

// These tests answer Anthropic count_tokens through the proxy with the real
// Exchange pipeline and the production Anthropic paths (design 10): a
// translated route answers locally, every other route keeps the refusal
// TestPayloadBearingAuxiliaryIsRejectedLocally pins, and the body never
// reaches a provider or the inbound origin.

const (
	countTokensAccount  = "count.account"
	countTokensProvider = "count.provider"
)

type countTokensAccounts struct{}

func (countTokensAccounts) LookupAccount(id, endpoint string) (environment.AccountDescriptor, bool) {
	return environment.AccountDescriptor{
		ID: countTokensAccount, Revision: 1, DisplayName: "Count account", Active: true,
		UpstreamEndpointID: countTokensProvider, UpstreamEndpointRevision: 1, RealmID: "count.realm",
		BackendProtocols: []string{
			string(protocolspec.DialectOpenAIResponses), string(protocolspec.DialectOpenAIChat),
			string(protocolspec.DialectAnthropicMessages),
		},
	}, id == countTokensAccount && endpoint == countTokensProvider
}

// countTokensCompiler holds the three production pairs an Anthropic client
// can be routed through: to Responses (composed), to Chat and to Anthropic
// (both built with New), and the Responses passthrough the system plans use.
func countTokensCompiler(t *testing.T) environment.Compiler {
	t.Helper()
	operations, err := operationcatalog.BuiltIn()
	if err != nil {
		t.Fatal(err)
	}
	pair := func(id string, revision protocolspec.Revision, client, provider protocolspec.Dialect) protocolspec.CodecPairDefinition {
		codecID, err := protocolspec.NewCodecPairID(id)
		if err != nil {
			t.Fatal(err)
		}
		return protocolspec.CodecPairDefinition{
			ID: codecID, Revision: revision,
			ClientDialect: client, ProviderDialect: provider,
			ClientOperationIDs: operations.SemanticOperationIDs(client),
			RequiredCapabilities: []protocolspec.ProviderCapability{
				protocolspec.ProviderCapabilityMessages, protocolspec.ProviderCapabilityStreaming,
				protocolspec.ProviderCapabilityToolCalls,
			},
		}
	}
	protocols, err := protocolspec.NewCatalog(operations.Definitions(), []protocolspec.CodecPairDefinition{
		pair(anthropicresponses.CodecPairID, anthropicresponses.CodecRevision, protocolspec.DialectAnthropicMessages, protocolspec.DialectOpenAIResponses),
		pair(anthropicchat.CodecPairID, anthropicchat.CodecRevision, protocolspec.DialectAnthropicMessages, protocolspec.DialectOpenAIChat),
		pair(anthropicchat.MessagesCodecPairID, anthropicchat.MessagesCodecRevision, protocolspec.DialectAnthropicMessages, protocolspec.DialectAnthropicMessages),
		// The system's transparent plans need the Responses passthrough.
		pair(responseschat.ResponsesPassthroughCodecPairID, responseschat.ResponsesPassthroughCodecRevision, protocolspec.DialectOpenAIResponses, protocolspec.DialectOpenAIResponses),
	})
	if err != nil {
		t.Fatal(err)
	}
	wires, err := wireprofile.BuiltInCatalog()
	if err != nil {
		t.Fatal(err)
	}
	compiler, err := environment.NewCompiler(countTokensAccounts{}, nil, protocols, wires)
	if err != nil {
		t.Fatal(err)
	}
	return compiler
}

// countTokensUpstream routes the fixture's Anthropic plan to one upstream
// route of the given backend protocol, on a fixed managed account.
func countTokensUpstream(t *testing.T, backend protocolspec.Dialect) func(*environment.Environment) {
	t.Helper()
	origin, err := originidentity.ParseProviderOrigin("https://api.openai.com")
	if err != nil {
		t.Fatal(err)
	}
	return func(aggregate *environment.Environment) {
		aggregate.ClientEndpoints[0].ProtocolPlans[0].Destination = environment.DestinationPlan{Kind: environment.DestinationKindUpstream, Upstream: &environment.UpstreamPlan{
			DefaultRouteID: "count.route",
			RouteSet:       environment.RouteSet{ID: "count.routes", Revision: 1, CandidateRouteIDs: []environment.UpstreamRouteID{"count.route"}},
			Routes: []environment.UpstreamRoute{{
				ID: "count.route", Revision: 1,
				ProviderTarget: environment.ProviderTarget{
					ID: countTokensProvider, Revision: 1, Origin: origin, RealmID: "count.realm",
					Capabilities: []protocolspec.ProviderCapability{
						protocolspec.ProviderCapabilityMessages, protocolspec.ProviderCapabilityStreaming,
						protocolspec.ProviderCapabilityToolCalls,
					},
				},
				BackendProtocol: string(backend),
				AccountPolicy: environment.RouteAccountPolicy{
					Revision: 1, Mode: environment.AccountSelectionFixed, FixedAccountID: countTokensAccount,
					Accounts: []environment.RouteAccountReference{{ID: countTokensAccount, Revision: 1, DisplayName: "Count account"}},
				},
				ModelPolicy:    environment.ModelPolicy{Revision: 1, Mode: environment.ModelModePassthrough},
				WireProfileRef: wireprofile.UpstreamWireProfileFollowClientValue,
			}},
		}}
	}
}

// refusingProvider fails any provider request; a token count must not make
// one.
type refusingProvider struct{ calls atomic.Int32 }

func (provider *refusingProvider) Do(context.Context, providertransport.Request) (*http.Response, providertransport.Evidence, error) {
	provider.calls.Add(1)
	return nil, providertransport.Evidence{}, errors.New("a token count reached the provider")
}

// tokenCountExecutor serves Execute through the fixture's recorder, so every
// model request stays visible, and answers token counts with the real
// pipeline.
type tokenCountExecutor struct {
	exchange.Executor
	pipeline *exchange.Pipeline
}

func (executor tokenCountExecutor) EstimatesInputTokens(plan environment.RequestPlan) bool {
	return executor.pipeline.EstimatesInputTokens(plan)
}

func (executor tokenCountExecutor) EstimateInputTokens(ctx context.Context, request exchange.ClientRequest) (int, error) {
	return executor.pipeline.EstimateInputTokens(ctx, request)
}

type tokenCountFixture struct {
	*proxyFixture
	provider *refusingProvider
}

// newTokenCountFixture builds the proxy with a real pipeline. A zero backend
// keeps the fixture's Original Destination.
func newTokenCountFixture(t *testing.T, backend protocolspec.Dialect) *tokenCountFixture {
	t.Helper()
	gate, err := offlinehold.New(offlinehold.DefaultConfig())
	if err != nil {
		t.Fatal(err)
	}
	if err := gate.Start(context.Background(), offlinehold.RuntimeBinding{InstanceID: "count-tokens"}); err != nil {
		t.Fatal(err)
	}
	translated, err := anthropicresponses.NewProtocolPath(anthropicresponses.DefaultOptions())
	if err != nil {
		t.Fatal(err)
	}
	chat, err := anthropicchat.NewProtocolPath(anthropicchat.DefaultOptions())
	if err != nil {
		t.Fatal(err)
	}
	messages, err := anthropicchat.NewMessagesProtocolPath(anthropicchat.DefaultOptions())
	if err != nil {
		t.Fatal(err)
	}
	selector, err := protocolpath.NewSelector(translated, chat, messages)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := clientannotation.NewSigner(bytes.Repeat([]byte{0x43}, 32))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(signer.Destroy)
	policy, err := exchange.DefaultResourcePolicy()
	if err != nil {
		t.Fatal(err)
	}
	admission, err := exchange.NewBodyAdmission(policy)
	if err != nil {
		t.Fatal(err)
	}
	provider := &refusingProvider{}
	pipeline, err := exchange.New(exchange.Options{
		OwnerContext: context.Background(), Actions: gate, ProtocolPaths: selector, Provider: provider,
		ToolDecisions: &originalDecisionCounter{}, RetryWaiter: exchange.TimerRetryWaiter{},
		Observer: originalPipelineObserver{}, ContentObserver: originalPipelineObserver{}, ObservationTimeout: time.Second,
		Hold: exchange.HoldPolicy{MaxDuration: time.Second}, Stream: exchange.DefaultStreamBudgets(),
		ClientAnnotations: signer, Now: time.Now, BodyAdmission: admission,
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		pipeline.BeginShutdown()
		cleanup, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		if err := pipeline.Drain(cleanup); err != nil {
			t.Error(err)
		}
		gate.BeginShutdown()
		if err := gate.Drain(cleanup); err != nil {
			t.Error(err)
		}
	})
	composition := &proxyFixtureComposition{
		compiler: countTokensCompiler(t),
		configureProxy: func(options *loopbackproxy.Options) {
			options.Exchanges = tokenCountExecutor{Executor: options.Exchanges, pipeline: pipeline}
			options.BodyAdmission = admission
		},
	}
	if backend != "" {
		composition.configure = countTokensUpstream(t, backend)
	}
	fixture := newProxyFixtureConfigured(t, protocolspec.DialectAnthropicMessages, nil, allowEverythingTestPolicy(t), nil, "", composition)
	return &tokenCountFixture{proxyFixture: fixture, provider: provider}
}

func (fixture *tokenCountFixture) connect(t *testing.T) *tls.Conn {
	t.Helper()
	return fixture.ConnectTLS(t, fixture.grant.ProxyCapability.Value(), "api.anthropic.com:443", "api.anthropic.com")
}

func (fixture *tokenCountFixture) assertNothingSent(t *testing.T) {
	t.Helper()
	if calls := fixture.provider.calls.Load(); calls != 0 {
		t.Fatalf("a token count made %d provider requests", calls)
	}
	assertNoClientPayloadEscaped(t, fixture.proxyFixture)
}

func TestTranslatedRouteAnswersCountTokensLocally(t *testing.T) {
	fixture := newTokenCountFixture(t, protocolspec.DialectOpenAIResponses)
	defer fixture.Close(t)
	secured := fixture.connect(t)
	defer secured.Close()
	// Claude Code 2.1.329 sends the beta form; the plain form is the API's.
	for _, target := range []string{"/v1/messages/count_tokens?beta=true", "/v1/messages/count_tokens"} {
		response := postCountTokens(t, secured, target)
		body, err := io.ReadAll(response.Body)
		_ = response.Body.Close()
		if err != nil {
			t.Fatal(err)
		}
		if response.StatusCode != http.StatusOK || response.Header.Get("Content-Type") != "application/json" ||
			response.Header.Get("X-Vibermate-Reason") != "" {
			t.Fatalf("%s: status=%d headers=%v body=%s", target, response.StatusCode, response.Header, body)
		}
		// One user message item and the canary prompt as text.
		want := tokenestimate.PerItem + tokenestimate.Text(canaryPrompt)
		var count map[string]int
		if err := json.Unmarshal(body, &count); err != nil || len(count) != 1 || count["input_tokens"] != want {
			t.Fatalf("%s: body = %s, want input_tokens %d", target, body, want)
		}
		// anthropic-sdk-go reads the answer as the API's token count.
		var sdk anthropic.MessageTokensCount
		if err := json.Unmarshal(body, &sdk); err != nil || !sdk.JSON.InputTokens.Valid() || sdk.InputTokens != int64(want) {
			t.Fatalf("%s: anthropic-sdk-go read %+v (%v) from %s", target, sdk, err, body)
		}
		if bytes.Contains(body, []byte(canaryPrompt)) {
			t.Fatalf("%s: the answer echoed client payload: %s", target, body)
		}
	}
	fixture.assertNothingSent(t)

	// The connection stays usable for the next model request.
	const followUp = `{"model":"client"}`
	response := writeInnerRequest(t, secured, &http.Request{
		Method: http.MethodPost, URL: mustURL(t, "/v1/messages"), Host: "api.anthropic.com:443",
		Header: http.Header{"Content-Type": []string{"application/json"}},
		Body:   io.NopCloser(strings.NewReader(followUp)), ContentLength: int64(len(followUp)),
	})
	body, _ := io.ReadAll(response.Body)
	_ = response.Body.Close()
	if requests := fixture.exchanges.Requests(); response.StatusCode != http.StatusOK || len(requests) != 1 ||
		string(requests[0].Body()) != followUp {
		t.Fatalf("follow-up status=%d body=%q requests=%d", response.StatusCode, body, len(requests))
	}
}

// A count the client side cannot decode is refused in the client's terms,
// as the request itself would be, and still reaches nothing.
func TestTranslatedCountTokensRefusesAnInvalidBody(t *testing.T) {
	fixture := newTokenCountFixture(t, protocolspec.DialectOpenAIResponses)
	defer fixture.Close(t)
	secured := fixture.connect(t)
	defer secured.Close()
	payload := `{"model":"claude","messages":[{"role":"user","content":"` + canaryPrompt + `"}],"stream":"yes"}`
	response := writeInnerRequest(t, secured, &http.Request{
		Method: http.MethodPost, URL: mustURL(t, "/v1/messages/count_tokens?beta=true"), Host: "api.anthropic.com:443",
		Header: http.Header{"Content-Type": []string{"application/json"}, "Authorization": []string{canaryCredential}},
		Body:   io.NopCloser(strings.NewReader(payload)), ContentLength: int64(len(payload)),
	})
	body, _ := io.ReadAll(response.Body)
	_ = response.Body.Close()
	var envelope anthropicErrorEnvelope
	if response.StatusCode != http.StatusBadRequest || json.Unmarshal(body, &envelope) != nil ||
		envelope.Type != "error" || envelope.Error.Type != "invalid_request_error" ||
		response.Header.Get("X-Vibermate-Reason") != string(exchange.ReasonInvalidExchangeRequest) {
		t.Fatalf("status=%d headers=%v body=%s", response.StatusCode, response.Header, body)
	}
	if bytes.Contains(body, []byte(canaryPrompt)) || bytes.Contains(body, []byte("CANARY-CREDENTIAL")) {
		t.Fatalf("the refusal echoed client payload: %s", body)
	}
	fixture.assertNothingSent(t)
}

// Only a translated route that counts answers locally. The Anthropic to Chat
// path is cross-dialect but built with New, so it offers no count; a
// same-dialect route and an Original Destination never take the arm. Each
// keeps the payload-class refusal, with the real pipeline behind the proxy.
func TestOtherRoutesKeepRefusingCountTokens(t *testing.T) {
	for _, test := range []struct {
		name    string
		backend protocolspec.Dialect
	}{
		{"anthropic to chat", protocolspec.DialectOpenAIChat},
		{"anthropic to anthropic", protocolspec.DialectAnthropicMessages},
		{"original destination", ""},
	} {
		t.Run(test.name, func(t *testing.T) {
			fixture := newTokenCountFixture(t, test.backend)
			defer fixture.Close(t)
			secured := fixture.connect(t)
			defer secured.Close()
			for _, target := range []string{"/v1/messages/count_tokens?beta=true", "/v1/messages/count_tokens"} {
				assertDialectRejection(t, postCountTokens(t, secured, target))
			}
			fixture.assertNothingSent(t)
		})
	}
}
