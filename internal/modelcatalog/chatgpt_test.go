package modelcatalog

import (
	"context"
	"io"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/originidentity"
	"github.com/vibe-agi/vibermate/internal/provideraccount"
	"github.com/vibe-agi/vibermate/internal/providerauth"
	"github.com/vibe-agi/vibermate/internal/upstreamendpoint"
)

func TestDiscoverParsesCodexLiteAndReasoningFacts(t *testing.T) {
	t.Parallel()
	origin, err := originidentity.ParseProviderOrigin("https://chatgpt.com")
	if err != nil {
		t.Fatal(err)
	}
	endpoint := testEndpoint(origin)
	endpoint.ID = upstreamendpoint.ChatGPTOfficialID
	endpoint.RealmID = "openai.chatgpt"
	endpoint.Drivers = []providerauth.DriverRef{providerauth.CodexOAuthDriverRef()}

	catalog, err := New(Options{
		Endpoints:   endpointReaderStub{endpoint: endpoint},
		Credentials: codexCatalogCredentialAuthority{},
		Transport: endpointTransportFunc(func(context.Context, upstreamendpoint.Endpoint) (*http.Response, error) {
			return &http.Response{
				StatusCode: http.StatusOK,
				Body: io.NopCloser(strings.NewReader(`{
					"models": [
						{
							"slug": "gpt-6.2-sol",
							"display_name": "GPT 6.2 Sol",
							"context_window": 272000,
							"use_responses_lite": true,
							"supported_reasoning_levels": [
								{"effort": "low"},
								{"effort": "medium"},
								{"effort": "high"},
								{"effort": "medium"}
							]
						},
						{
							"slug": "gpt-6.2-astra",
							"display_name": "GPT 6.2 Astra",
							"context_window": 400000,
							"use_responses_lite": false,
							"supported_reasoning_levels": ["low", "high", "xhigh"]
						}
					]
				}`)),
			}, nil
		}),
		Clock: fixedClock{now: time.Date(2026, 12, 5, 10, 0, 0, 0, time.UTC)},
	})
	if err != nil {
		t.Fatal(err)
	}

	snapshot, err := catalog.Discover(context.Background(), endpoint.ID, testCatalogAccountID, true, true)
	if err != nil {
		t.Fatalf("Discover: %v", err)
	}
	if len(snapshot.Models) != 2 {
		t.Fatalf("got %d models, want 2: %+v", len(snapshot.Models), snapshot.Models)
	}
	byID := map[string]Model{}
	for _, entry := range snapshot.Models {
		byID[entry.ID] = entry
	}
	sol := byID["gpt-6.2-sol"]
	if !sol.UseResponsesLite || sol.ContextLimit != 272000 || !slices.Equal(sol.SupportedReasoningLevels, []string{"low", "medium", "high"}) {
		t.Fatalf("unexpected sol model entry: %+v", sol)
	}
	astra := byID["gpt-6.2-astra"]
	if astra.UseResponsesLite || astra.ContextLimit != 400000 || !slices.Equal(astra.SupportedReasoningLevels, []string{"low", "high", "xhigh"}) {
		t.Fatalf("unexpected astra model entry: %+v", astra)
	}
}

type codexCatalogCredentialAuthority struct{}

func (codexCatalogCredentialAuthority) AcquireEndpointCredential(
	_ context.Context,
	accountID provideraccount.ID,
	endpoint upstreamendpoint.Endpoint,
) (providerauth.Lease, error) {
	lease, err := credentialAuthorityStub{settingsRevision: 1}.AcquireEndpointCredential(context.Background(), accountID, endpoint)
	if err != nil {
		return nil, err
	}
	return &codexCatalogLease{catalogCredentialLease: lease.(*catalogCredentialLease)}, nil
}

type codexCatalogLease struct {
	*catalogCredentialLease
}

func (*codexCatalogLease) Driver() providerauth.DriverRef {
	return providerauth.CodexOAuthDriverRef()
}
