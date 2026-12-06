package desktopcontrol_test

import (
	"encoding/json"
	"net/http"
	"testing"

	"github.com/vibe-agi/vibermate/internal/desktopcontrol"
)

func TestCodeLibraryPublishesImmutableTransformRevisions(t *testing.T) {
	t.Parallel()
	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)
	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness: readyState(true), Status: runtime, Environments: runtime.Environments(),
		Assignments: runtime.CaptureAssignments(), Activities: runtime.Activities(), Contents: runtime.ExchangeContents(),
		Connections: runtime.ConnectionEvents(), Egress: runtime.EgressAttempts(),
		Approvals: runtime.ToolApprovals(), Endpoints: runtime.UpstreamEndpoints(), Accounts: runtime.ProviderAccounts(),
		CodeLibrary: runtime.CodeLibrary(), Offline: runtime, Clock: desktopcontrol.SystemClock{},
		ManualCaptures: runtime.ManualCaptures(),
	})
	if err != nil {
		t.Fatal(err)
	}

	created := environmentRequest(t, application, http.MethodPost,
		"/api/v1/code-library/collections", 0, "create-collection-0001",
		[]byte(`{"id":"privacy","displayName":"Privacy"}`))
	if created.Code != http.StatusCreated {
		t.Fatalf("create collection status=%d body=%s", created.Code, created.Body.Bytes())
	}

	first := environmentRequest(t, application, http.MethodPut,
		"/api/v1/code-library/transforms/home-redaction", 0, "publish-transform-0001",
		[]byte(`{
			"collectionId":"privacy",
			"displayName":"Home redaction",
			"policy":{"requestJavaScript":"request.headers['x-revision'] = 'one';","responseJavaScript":""}
		}`))
	assertTransformRevision(t, first, 1, "request.headers['x-revision'] = 'one';")

	second := environmentRequest(t, application, http.MethodPut,
		"/api/v1/code-library/transforms/home-redaction", 1, "publish-transform-0002",
		[]byte(`{
			"collectionId":"privacy",
			"displayName":"Home redaction",
			"policy":{"requestJavaScript":"request.headers['x-revision'] = 'two';","responseJavaScript":"response.headers['x-restored'] = 'yes';"}
		}`))
	assertTransformRevision(t, second, 2, "request.headers['x-revision'] = 'two';")

	catalog := environmentRequest(t, application, http.MethodGet, "/api/v1/code-library", 0, "", nil)
	if catalog.Code != http.StatusOK {
		t.Fatalf("list catalog status=%d body=%s", catalog.Code, catalog.Body.Bytes())
	}
	var listed struct {
		Collections []struct {
			ID string `json:"id"`
		} `json:"collections"`
		Transforms []struct {
			ID       string `json:"id"`
			Revision uint64 `json:"revision"`
		} `json:"transforms"`
	}
	if err := json.Unmarshal(catalog.Body.Bytes(), &listed); err != nil ||
		len(listed.Collections) != 1 || listed.Collections[0].ID != "privacy" ||
		len(listed.Transforms) != 1 || listed.Transforms[0].ID != "home-redaction" ||
		listed.Transforms[0].Revision != 2 {
		t.Fatalf("catalog=%+v err=%v body=%s", listed, err, catalog.Body.Bytes())
	}

	historical := environmentRequest(t, application, http.MethodGet,
		"/api/v1/code-library/transforms/home-redaction/revisions/1", 0, "", nil)
	assertTransformRevision(t, historical, 1, "request.headers['x-revision'] = 'one';")
}

func TestCodeLibraryPublishesImmutableAccountSelectorRevisions(t *testing.T) {
	t.Parallel()
	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)
	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness: readyState(true), Status: runtime, Environments: runtime.Environments(),
		Assignments: runtime.CaptureAssignments(), Activities: runtime.Activities(), Contents: runtime.ExchangeContents(),
		Connections: runtime.ConnectionEvents(), Egress: runtime.EgressAttempts(),
		Approvals: runtime.ToolApprovals(), Endpoints: runtime.UpstreamEndpoints(), Accounts: runtime.ProviderAccounts(),
		CodeLibrary: runtime.CodeLibrary(), Offline: runtime, Clock: desktopcontrol.SystemClock{},
		ManualCaptures: runtime.ManualCaptures(),
	})
	if err != nil {
		t.Fatal(err)
	}

	created := environmentRequest(t, application, http.MethodPost,
		"/api/v1/code-library/collections", 0, "create-selector-collection-0001",
		[]byte(`{"id":"routing","displayName":"Routing"}`))
	if created.Code != http.StatusCreated {
		t.Fatalf("create collection status=%d body=%s", created.Code, created.Body.Bytes())
	}
	first := environmentRequest(t, application, http.MethodPut,
		"/api/v1/code-library/account-selectors/workspace", 0, "publish-selector-0001",
		[]byte(`{
			"collectionId":"routing",
			"displayName":"Workspace",
			"policy":{"javaScript":"selection.accountId = accounts[0].id;"}
		}`))
	assertAccountSelectorRevision(t, first, 1, "selection.accountId = accounts[0].id;")
	second := environmentRequest(t, application, http.MethodPut,
		"/api/v1/code-library/account-selectors/workspace", 1, "publish-selector-0002",
		[]byte(`{
			"collectionId":"routing",
			"displayName":"Workspace",
			"policy":{"javaScript":"selection.accountId = accounts[accounts.length - 1].id;"}
		}`))
	assertAccountSelectorRevision(t, second, 2,
		"selection.accountId = accounts[accounts.length - 1].id;")

	catalog := environmentRequest(t, application, http.MethodGet, "/api/v1/code-library", 0, "", nil)
	var listed struct {
		AccountSelectors []struct {
			ID       string `json:"id"`
			Revision uint64 `json:"revision"`
		} `json:"accountSelectors"`
	}
	if catalog.Code != http.StatusOK || json.Unmarshal(catalog.Body.Bytes(), &listed) != nil ||
		len(listed.AccountSelectors) != 1 || listed.AccountSelectors[0].ID != "workspace" ||
		listed.AccountSelectors[0].Revision != 2 {
		t.Fatalf("catalog status=%d value=%+v body=%s", catalog.Code, listed, catalog.Body.Bytes())
	}

	historical := environmentRequest(t, application, http.MethodGet,
		"/api/v1/code-library/account-selectors/workspace/revisions/1", 0, "", nil)
	assertAccountSelectorRevision(t, historical, 1, "selection.accountId = accounts[0].id;")

	// Archiving hides the script from the library list while keeping historical revisions resolvable.
	deleted := environmentRequest(t, application, http.MethodDelete,
		"/api/v1/code-library/account-selectors/workspace", 2, "delete-selector-0001", nil)
	var outcome desktopcontrol.DeletionResponse
	if deleted.Code != http.StatusOK || json.Unmarshal(deleted.Body.Bytes(), &outcome) != nil || !outcome.Deleted {
		t.Fatalf("delete selector status=%d outcome=%+v body=%s", deleted.Code, outcome, deleted.Body.Bytes())
	}
	afterDelete := environmentRequest(t, application, http.MethodGet, "/api/v1/code-library", 0, "", nil)
	var afterListed struct {
		AccountSelectors []struct {
			ID string `json:"id"`
		} `json:"accountSelectors"`
	}
	if afterDelete.Code != http.StatusOK || json.Unmarshal(afterDelete.Body.Bytes(), &afterListed) != nil ||
		len(afterListed.AccountSelectors) != 0 {
		t.Fatalf("after delete catalog status=%d listed=%+v", afterDelete.Code, afterListed)
	}
	stillReadable := environmentRequest(t, application, http.MethodGet,
		"/api/v1/code-library/account-selectors/workspace/revisions/1", 0, "", nil)
	assertAccountSelectorRevision(t, stillReadable, 1, "selection.accountId = accounts[0].id;")
}

func TestMessageTransformTestReturnsStructuredBlockedOutcome(t *testing.T) {
	t.Parallel()
	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)
	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness: readyState(true), Status: runtime, Environments: runtime.Environments(),
		Assignments: runtime.CaptureAssignments(), Activities: runtime.Activities(), Contents: runtime.ExchangeContents(),
		Connections: runtime.ConnectionEvents(), Egress: runtime.EgressAttempts(),
		Approvals: runtime.ToolApprovals(), Endpoints: runtime.UpstreamEndpoints(), Accounts: runtime.ProviderAccounts(),
		CodeLibrary: runtime.CodeLibrary(), Offline: runtime, Clock: desktopcontrol.SystemClock{},
		ManualCaptures: runtime.ManualCaptures(),
	})
	if err != nil {
		t.Fatal(err)
	}
	response := environmentRequest(t, application, http.MethodPost,
		"/api/v1/message-transforms/actions/test", 0, "",
		[]byte(`{
			"wireProtocol":"anthropic_messages",
			"policy":{"requestJavaScript":"runtime.block(\"secret-detected\");"}
		}`))
	if response.Code != http.StatusOK {
		t.Fatalf("blocked transform test status=%d body=%s", response.Code, response.Body.Bytes())
	}
	var result desktopcontrol.MessageTransformTestResult
	if err := json.Unmarshal(response.Body.Bytes(), &result); err != nil {
		t.Fatalf("decode result: %v", err)
	}
	if result.Outcome != "blocked" || result.Reason != "secret-detected" || result.Stage != "request" {
		t.Fatalf("got outcome=%q reason=%q stage=%q", result.Outcome, result.Reason, result.Stage)
	}
}

func assertTransformRevision(t *testing.T, response interface {
	Result() *http.Response
}, wantRevision uint64, wantRequestJavaScript string) {
	t.Helper()
	httpResponse := response.Result()
	defer httpResponse.Body.Close()
	if httpResponse.StatusCode != http.StatusOK {
		var body any
		_ = json.NewDecoder(httpResponse.Body).Decode(&body)
		t.Fatalf("Transform status=%d body=%v", httpResponse.StatusCode, body)
	}
	var revision struct {
		Revision uint64 `json:"revision"`
		Policy   struct {
			RequestJavaScript string `json:"requestJavaScript"`
		} `json:"policy"`
	}
	if err := json.NewDecoder(httpResponse.Body).Decode(&revision); err != nil ||
		revision.Revision != wantRevision || revision.Policy.RequestJavaScript != wantRequestJavaScript {
		t.Fatalf("Transform=%+v want revision=%d request=%q err=%v", revision, wantRevision, wantRequestJavaScript, err)
	}
}

func assertAccountSelectorRevision(t *testing.T, response interface {
	Result() *http.Response
}, wantRevision uint64, wantJavaScript string) {
	t.Helper()
	httpResponse := response.Result()
	defer httpResponse.Body.Close()
	if httpResponse.StatusCode != http.StatusOK {
		var body any
		_ = json.NewDecoder(httpResponse.Body).Decode(&body)
		t.Fatalf("Account Selector status=%d body=%v", httpResponse.StatusCode, body)
	}
	var revision struct {
		Revision uint64 `json:"revision"`
		Policy   struct {
			JavaScript string `json:"javaScript"`
		} `json:"policy"`
	}
	if err := json.NewDecoder(httpResponse.Body).Decode(&revision); err != nil ||
		revision.Revision != wantRevision || revision.Policy.JavaScript != wantJavaScript {
		t.Fatalf("Account Selector=%+v want revision=%d JavaScript=%q err=%v",
			revision, wantRevision, wantJavaScript, err)
	}
}
