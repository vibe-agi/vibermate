package desktopcontrol_test

import (
	"context"
	"encoding/json"
	"net/http"
	"testing"

	"github.com/vibe-agi/vibermate/internal/desktopcontrol"
	"github.com/vibe-agi/vibermate/internal/productruntime"
)

func TestEgressProfilesPublishImmutableRevisions(t *testing.T) {
	t.Parallel()
	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)
	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness: readyState(true), Status: runtime, Environments: runtime.Environments(),
		Assignments: runtime.CaptureAssignments(), Activities: runtime.Activities(), Contents: runtime.ExchangeContents(),
		Connections: runtime.ConnectionEvents(), Egress: runtime.EgressAttempts(),
		Approvals: runtime.ToolApprovals(), Endpoints: runtime.UpstreamEndpoints(), Accounts: runtime.ProviderAccounts(),
		CodeLibrary: runtime.CodeLibrary(), EgressProfiles: runtime.EgressProfiles(),
		Offline: runtime, Clock: desktopcontrol.SystemClock{}, ManualCaptures: runtime.ManualCaptures(),
	})
	if err != nil {
		t.Fatal(err)
	}

	first := environmentRequest(t, application, http.MethodPut,
		"/api/v1/egress-profiles/profile.office", 0, "publish-egress-profile-0001",
		[]byte(`{
			"displayName":"Office",
			"policy":{
				"proxy":{"kind":"socks5","endpoint":"127.0.0.1:7890"},
				"resolver":{"kind":"doh","dohUrl":"https://8.8.8.8/dns-query","transport":"proxy"}
			}
		}`))
	assertEgressProfileRevision(t, first, 1, "127.0.0.1:7890")

	second := environmentRequest(t, application, http.MethodPut,
		"/api/v1/egress-profiles/profile.office", 1, "publish-egress-profile-0002",
		[]byte(`{
			"displayName":"Office",
			"policy":{
				"proxy":{"kind":"socks5","endpoint":"127.0.0.1:7891"},
				"resolver":{"kind":"system","transport":"direct"}
			}
		}`))
	assertEgressProfileRevision(t, second, 2, "127.0.0.1:7891")

	catalog := environmentRequest(t, application, http.MethodGet, "/api/v1/egress-profiles", 0, "", nil)
	if catalog.Code != http.StatusOK {
		t.Fatalf("list profiles status=%d body=%s", catalog.Code, catalog.Body.Bytes())
	}
	var listed struct {
		Items []struct {
			ID       string `json:"id"`
			Revision uint64 `json:"revision"`
		} `json:"items"`
	}
	if err := json.Unmarshal(catalog.Body.Bytes(), &listed); err != nil ||
		len(listed.Items) != 2 || listed.Items[0].ID != "profile.direct" ||
		listed.Items[1].ID != "profile.office" || listed.Items[1].Revision != 2 {
		t.Fatalf("profiles=%+v err=%v body=%s", listed, err, catalog.Body.Bytes())
	}

	historical := environmentRequest(t, application, http.MethodGet,
		"/api/v1/egress-profiles/profile.office/revisions/1", 0, "", nil)
	assertEgressProfileRevision(t, historical, 1, "127.0.0.1:7890")
}

func assertEgressProfileRevision(t *testing.T, response interface {
	Result() *http.Response
}, wantRevision uint64, wantEndpoint string) {
	t.Helper()
	httpResponse := response.Result()
	defer httpResponse.Body.Close()
	if httpResponse.StatusCode != http.StatusOK {
		var body any
		_ = json.NewDecoder(httpResponse.Body).Decode(&body)
		t.Fatalf("egress profile status=%d body=%v", httpResponse.StatusCode, body)
	}
	var profile struct {
		Revision uint64 `json:"revision"`
		Policy   struct {
			Proxy struct {
				Endpoint string `json:"endpoint"`
			} `json:"proxy"`
		} `json:"policy"`
	}
	if err := json.NewDecoder(httpResponse.Body).Decode(&profile); err != nil ||
		profile.Revision != wantRevision || profile.Policy.Proxy.Endpoint != wantEndpoint {
		t.Fatalf("profile=%+v want revision=%d endpoint=%q err=%v", profile, wantRevision, wantEndpoint, err)
	}
}

type stubEgressTester struct {
	last productruntime.EgressTestRequest
	res  productruntime.EgressTestResult
	err  error
}

func (s *stubEgressTester) TestEgress(_ context.Context, req productruntime.EgressTestRequest) (productruntime.EgressTestResult, error) {
	s.last = req
	return s.res, s.err
}

func TestEgressProfilesArchiveAndTestEndpoint(t *testing.T) {
	t.Parallel()
	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)
	tester := &stubEgressTester{
		res: productruntime.EgressTestResult{OK: true, LatencyMs: 42},
	}
	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness: readyState(true), Status: runtime, Environments: runtime.Environments(),
		Assignments: runtime.CaptureAssignments(), Activities: runtime.Activities(), Contents: runtime.ExchangeContents(),
		Connections: runtime.ConnectionEvents(), Egress: runtime.EgressAttempts(),
		Approvals: runtime.ToolApprovals(), Endpoints: runtime.UpstreamEndpoints(), Accounts: runtime.ProviderAccounts(),
		CodeLibrary: runtime.CodeLibrary(), EgressProfiles: runtime.EgressProfiles(),
		EgressDefaults: runtime.EgressDefaults(), EgressTester: tester,
		Offline: runtime, Clock: desktopcontrol.SystemClock{}, ManualCaptures: runtime.ManualCaptures(),
	})
	if err != nil {
		t.Fatal(err)
	}

	// Publish one exit and set it as default.
	created := environmentRequest(t, application, http.MethodPut,
		"/api/v1/egress-profiles/profile.temp", 0, "publish-temp-0001",
		[]byte(`{
			"displayName":"Temp proxy",
			"policy":{
				"proxy":{"kind":"socks5","endpoint":"127.0.0.1:7890"},
				"resolver":{"kind":"system","transport":"direct"}
			}
		}`))
	assertEgressProfileRevision(t, created, 1, "127.0.0.1:7890")

	setDefault := environmentRequest(t, application, http.MethodPut,
		"/api/v1/egress-default", 1, "set-default-temp-0001",
		[]byte(`{"profile":{"id":"profile.temp","revision":1}}`))
	if setDefault.Code != http.StatusOK {
		t.Fatalf("set default status=%d body=%s", setDefault.Code, setDefault.Body.Bytes())
	}

	// Deleting while held by default exit must be refused with holder info.
	refused := environmentRequest(t, application, http.MethodDelete,
		"/api/v1/egress-profiles/profile.temp", 1, "delete-temp-held-0001", nil)
	if refused.Code != http.StatusOK {
		t.Fatalf("delete refused status=%d body=%s", refused.Code, refused.Body.Bytes())
	}
	var refusedBody struct {
		Deleted bool `json:"deleted"`
		Holders []struct {
			Kind string `json:"kind"`
			ID   string `json:"id"`
		} `json:"holders"`
	}
	if err := json.Unmarshal(refused.Body.Bytes(), &refusedBody); err != nil ||
		refusedBody.Deleted || len(refusedBody.Holders) != 1 || refusedBody.Holders[0].Kind != "default_exit" {
		t.Fatalf("refused=%+v err=%v body=%s", refusedBody, err, refused.Body.Bytes())
	}

	// Clear default, then delete succeeds.
	cleared := environmentRequest(t, application, http.MethodPut,
		"/api/v1/egress-default", 2, "clear-default-temp-0001",
		[]byte(`{"profile":null}`))
	if cleared.Code != http.StatusOK {
		t.Fatalf("clear default status=%d body=%s", cleared.Code, cleared.Body.Bytes())
	}

	deleted := environmentRequest(t, application, http.MethodDelete,
		"/api/v1/egress-profiles/profile.temp", 1, "delete-temp-free-0001", nil)
	if deleted.Code != http.StatusOK {
		t.Fatalf("delete free status=%d body=%s", deleted.Code, deleted.Body.Bytes())
	}
	var deletedBody struct {
		Deleted bool `json:"deleted"`
	}
	if err := json.Unmarshal(deleted.Body.Bytes(), &deletedBody); err != nil || !deletedBody.Deleted {
		t.Fatalf("deleted=%+v err=%v body=%s", deletedBody, err, deleted.Body.Bytes())
	}

	// Archived exit disappears from list, historical revision stays readable, ID cannot be recreated.
	catalog := environmentRequest(t, application, http.MethodGet, "/api/v1/egress-profiles", 0, "", nil)
	var listed struct {
		Items []struct {
			ID string `json:"id"`
		} `json:"items"`
	}
	if err := json.Unmarshal(catalog.Body.Bytes(), &listed); err != nil ||
		len(listed.Items) != 1 || listed.Items[0].ID != "profile.direct" {
		t.Fatalf("listed after archive=%+v err=%v", listed, err)
	}
	historical := environmentRequest(t, application, http.MethodGet,
		"/api/v1/egress-profiles/profile.temp/revisions/1", 0, "", nil)
	assertEgressProfileRevision(t, historical, 1, "127.0.0.1:7890")
	recreate := environmentRequest(t, application, http.MethodPut,
		"/api/v1/egress-profiles/profile.temp", 0, "recreate-temp-0001",
		[]byte(`{"displayName":"Temp 2","policy":{"proxy":{"kind":"direct"},"resolver":{"kind":"system","transport":"direct"}}}`))
	if recreate.Code != http.StatusConflict {
		t.Fatalf("expected 409 recreating archived exit, got %d body=%s", recreate.Code, recreate.Body.Bytes())
	}

	// Test endpoint accepts unsaved SOCKS5 policy and returns sanitized result.
	tested := environmentRequest(t, application, http.MethodPost,
		"/api/v1/egress-profiles/actions/test", 0, "",
		[]byte(`{"policy":{"proxy":{"kind":"socks5","endpoint":"127.0.0.1:7890"},"resolver":{"kind":"system","transport":"direct"}}}`))
	if tested.Code != http.StatusOK {
		t.Fatalf("test egress status=%d body=%s", tested.Code, tested.Body.Bytes())
	}
	var testResp desktopcontrol.EgressTestResponse
	if err := json.Unmarshal(tested.Body.Bytes(), &testResp); err != nil || !testResp.OK || testResp.LatencyMs != 42 {
		t.Fatalf("testResp=%+v err=%v", testResp, err)
	}
	if tester.last.Policy == nil || tester.last.Policy.Proxy.Endpoint != "127.0.0.1:7890" {
		t.Fatalf("unexpected tester request: %+v", tester.last)
	}

	// /api/v1/egress-attempts accepts proxyId filter.
	attempts := environmentRequest(t, application, http.MethodGet,
		"/api/v1/egress-attempts?proxyId=profile.temp", 0, "", nil)
	if attempts.Code != http.StatusOK {
		t.Fatalf("egress attempts proxyId status=%d body=%s", attempts.Code, attempts.Body.Bytes())
	}
}
