package desktopcontrol_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"slices"
	"strconv"
	"strings"
	"testing"

	"github.com/vibe-agi/vibermate/internal/desktopcontrol"
	"github.com/vibe-agi/vibermate/internal/environment"
)

// Drafts decode strictly (design 11.1): the optional match member of a model
// mapping takes only "glob", an exact mapping is written without it, and a
// published glob routing set keeps its patterns.
func TestEnvironmentDraftCarriesGlobModelMappings(t *testing.T) {
	t.Parallel()
	secrets := newCredentialStoreFixture()
	runtime := startRuntimeWithSecrets(t, secrets)
	defer shutdownRuntime(t, runtime)
	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness: readyState(true), Status: runtime, Environments: runtime.Environments(),
		Assignments: runtime.CaptureAssignments(), Activities: runtime.Activities(), Contents: runtime.ExchangeContents(),
		Connections: runtime.ConnectionEvents(), Egress: runtime.EgressAttempts(),
		Approvals: runtime.ToolApprovals(), Endpoints: runtime.UpstreamEndpoints(), Accounts: runtime.ProviderAccounts(),
		Offline: runtime, Clock: desktopcontrol.SystemClock{},
		ManualCaptures: runtime.ManualCaptures(),
	})
	if err != nil {
		t.Fatal(err)
	}
	relay := httptest.NewServer(http.NotFoundHandler())
	t.Cleanup(relay.Close)
	if created := environmentRequest(t, application, http.MethodPost, "/api/v1/upstream-endpoints", 0,
		"upstream-endpoint-glob-create-0001",
		[]byte(`{"id":"target.glob.relay","displayName":"Glob relay","origin":"`+relay.URL+`","backendProtocols":["anthropic_messages"]}`),
	); created.Code != http.StatusCreated {
		t.Fatalf("create Endpoint status=%d body=%s", created.Code, created.Body.Bytes())
	}
	if created := environmentRequest(t, application, http.MethodPost, "/api/v1/provider-accounts", 0,
		"provider-account-glob-create-0001",
		[]byte(`{"id":"account.glob.bearer","displayName":"Glob","upstreamEndpointId":"target.glob.relay","kind":"bearer_token","secret":"test-only-secret"}`),
	); created.Code != http.StatusCreated {
		t.Fatalf("create Account status=%d body=%s", created.Code, created.Body.Bytes())
	}
	draftWith := func(mappings string) []byte {
		return []byte(`{
  "expectedDraftRevision": 0,
  "name": "Glob mapped",
  "state": "active",
  "clientEndpoints": [{
    "id": "endpoint.glob",
    "revision": 1,
    "clientOrigin": "https://api.anthropic.com",
    "protocolPlans": [{
      "id": "plan.glob",
      "revision": 1,
      "clientProtocol": "anthropic_messages",
      "clientAdapterPolicy": {"id":"adapter.glob","revision":1},
      "destination": {"kind": "upstream", "upstream": {
        "routes": [{
          "id": "route.glob",
          "revision": 1,
          "providerTarget": {"id":"target.glob.relay","revision":1,"origin":"` + relay.URL + `","realmId":"target.glob.relay","capabilities":["messages","streaming","tool_calls"]},
          "backendProtocol":"anthropic_messages",
          "accountPolicy": {"revision":1,"mode":"fixed","fixedAccountId":"account.glob.bearer","accounts":[{"id":"account.glob.bearer","revision":1,"displayName":"Glob"}]},
          "modelPolicy":{"revision":1,"mode":"map","mappings":` + mappings + `},
          "wireProfileRef":"follow-client",
          "pluginBindings":[]
        }],
        "defaultRouteId":"route.glob",
        "routeSet":{"id":"routes.glob","revision":1,"candidateRouteIds":["route.glob"]}
      }},
      "egressProfile":{"id":"profile.direct","revision":1,"displayName":"Direct ` + "\u00b7" + ` System DNS","policy":{"proxy":{"kind":"direct"},"resolver":{"kind":"system","transport":"direct"}},"publishedAt":"1970-01-01T00:00:00Z"},
      "pluginBindings":[]
    }]
  }],
  "pluginBindings": [],
  "budgetPolicy": {"id":"","revision":0},
  "contentRecording": {"mode":"full","retentionDays":30}
}`)
	}

	for index, invalid := range []string{
		`[{"requestedModel":"claude-*","upstreamModel":"relay-default","match":"regex"}]`,
		`[{"requestedModel":"claude-*","upstreamModel":"relay-default","match":"exact"}]`,
		`[{"requestedModel":"claude-*","upstreamModel":"relay-default","match":"glob","extra":true}]`,
		`[{"requestedModel":"a*b","upstreamModel":"relay-default","match":"glob"}]`,
		`[{"requestedModel":"claude-opus","upstreamModel":"relay-default","match":"glob"}]`,
		`[{"requestedModel":"claude-*","upstreamModel":"one","match":"glob"},{"requestedModel":"claude-*","upstreamModel":"two","match":"glob"}]`,
	} {
		response := environmentRequest(t, application, http.MethodPut, "/api/v1/environments/glob-mapped/draft", 0,
			"environment-glob-invalid-"+strconv.Itoa(index+1), draftWith(invalid))
		if response.Code != http.StatusUnprocessableEntity {
			t.Fatalf("invalid mapping %s: status=%d body=%s", invalid, response.Code, response.Body.Bytes())
		}
	}

	mappings := `[
    {"requestedModel":"claude-*","upstreamModel":"relay-default","match":"glob"},
    {"requestedModel":"claude-opus-5-5","upstreamModel":"relay-exact-opus"},
    {"requestedModel":"claude-*opus*","upstreamModel":"relay-opus","match":"glob"},
    {"requestedModel":"claude-*","upstreamModel":"relay-literal-star","match":""}
  ]`
	draft := environmentRequest(t, application, http.MethodPut, "/api/v1/environments/glob-mapped/draft", 0,
		"environment-glob-draft-0001", draftWith(mappings))
	if draft.Code != http.StatusOK {
		t.Fatalf("draft status=%d body=%s", draft.Code, draft.Body.Bytes())
	}
	wantJSON := `"mappings":[` +
		`{"requestedModel":"claude-*","upstreamModel":"relay-default","match":"glob"},` +
		`{"requestedModel":"claude-*","upstreamModel":"relay-literal-star"},` +
		`{"requestedModel":"claude-*opus*","upstreamModel":"relay-opus","match":"glob"},` +
		`{"requestedModel":"claude-opus-5-5","upstreamModel":"relay-exact-opus"}]`
	if !bytes.Contains(draft.Body.Bytes(), []byte(wantJSON)) {
		t.Fatalf("draft mappings are not canonical:\n%s\nwant %s", draft.Body.Bytes(), wantJSON)
	}
	if strings.Contains(draft.Body.String(), `"match":""`) {
		t.Fatal("an exact mapping was written with an empty match")
	}

	if preview := environmentRequest(t, application, http.MethodPost, "/api/v1/environments/glob-mapped/draft/actions/preview", 1,
		"environment-glob-preview-0001", nil); preview.Code != http.StatusOK {
		t.Fatalf("preview status=%d body=%s", preview.Code, preview.Body.Bytes())
	}
	if publish := environmentRequest(t, application, http.MethodPost, "/api/v1/environments/glob-mapped/draft/actions/publish", 1,
		"environment-glob-publish-0001", nil); publish.Code != http.StatusOK {
		t.Fatalf("publish status=%d body=%s", publish.Code, publish.Body.Bytes())
	}
	reopened := environmentRequest(t, application, http.MethodGet, "/api/v1/environments/glob-mapped", 0, "", nil)
	if reopened.Code != http.StatusOK {
		t.Fatalf("reopen status=%d body=%s", reopened.Code, reopened.Body.Bytes())
	}
	var published desktopcontrol.EnvironmentResponse
	if err := json.Unmarshal(reopened.Body.Bytes(), &published); err != nil {
		t.Fatal(err)
	}
	got := published.ClientEndpoints[0].ProtocolPlans[0].Destination.Upstream.Routes[0].ModelPolicy.Mappings
	want := []environment.ModelMapping{
		{RequestedModel: "claude-*", UpstreamModel: "relay-default", Match: environment.ModelMatchGlob},
		{RequestedModel: "claude-*", UpstreamModel: "relay-literal-star"},
		{RequestedModel: "claude-*opus*", UpstreamModel: "relay-opus", Match: environment.ModelMatchGlob},
		{RequestedModel: "claude-opus-5-5", UpstreamModel: "relay-exact-opus"},
	}
	if !slices.Equal(got, want) {
		t.Fatalf("published mappings = %+v, want %+v", got, want)
	}
}
