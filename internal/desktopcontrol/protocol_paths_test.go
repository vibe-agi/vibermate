package desktopcontrol_test

import (
	"net/http"
	"slices"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/desktopcontrol"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/productruntime"
)

func TestControlProtocolPathsMatchTable(t *testing.T) {
	t.Parallel()

	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)

	now := time.Now().UTC()
	readToken := capability(0x61)
	writeToken := capability(0x62)
	authenticator, err := desktopcontrol.NewAuthenticator(
		desktopcontrol.CapabilityGrant{
			ReadToken:  readToken,
			WriteToken: writeToken,
			ExpiresAt:  now.Add(time.Minute),
		},
		fixedClock{now: now},
	)
	if err != nil {
		t.Fatal(err)
	}
	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness:     readyState(true),
		Status:        runtime,
		Environments:  runtime.Environments(),
		Assignments:   runtime.CaptureAssignments(),
		Clock:         desktopcontrol.SystemClock{},
		Activities:    runtime.Activities(),
		Contents:      runtime.ExchangeContents(),
		Connections:   runtime.ConnectionEvents(),
		Egress:        runtime.EgressAttempts(),
		Approvals:     runtime.ToolApprovals(),
		Endpoints:     runtime.UpstreamEndpoints(),
		Accounts:      runtime.ProviderAccounts(),
		ProtocolPaths: runtime.ProtocolPaths(),
		Offline:       runtime,
	})
	if err != nil {
		t.Fatal(err)
	}
	const authority = "127.0.0.1:43141"
	router, err := desktopcontrol.NewRouter(desktopcontrol.RouterOptions{
		Authority:        authority,
		AllowedOrigins:   []string{"vibermate://desktop"},
		Authenticator:    authenticator,
		Application:      application,
		Bootstrap:        emptyBootstrap(),
		CLIControl:       http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}),
		ManualCaptures:   rejectingManualCaptureHandler{},
		DesktopPrincipal: desktopManualPrincipal(t),
	})
	if err != nil {
		t.Fatal(err)
	}

	response := doRequest(t, router, authority, http.MethodGet, desktopcontrol.ProtocolPathsPath, readToken, nil)
	if response.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", response.Code, response.Body.Bytes())
	}
	var page desktopcontrol.ProtocolPathPage
	decodeResponse(t, response, &page)

	want := []desktopcontrol.ProtocolPathResponse{
		{
			ClientProtocol:  string(environment.ClientProtocolAnthropicMessages),
			BackendProtocol: string(environment.ClientProtocolOpenAIChat),
			Translated:      true,
			ChatGPTTarget:   string(productruntime.ChatGPTTargetNative),
		},
		{
			ClientProtocol:  string(environment.ClientProtocolAnthropicMessages),
			BackendProtocol: string(environment.ClientProtocolAnthropicMessages),
			Translated:      false,
			ChatGPTTarget:   string(productruntime.ChatGPTTargetNative),
		},
		{
			ClientProtocol:  string(environment.ClientProtocolOpenAIResponses),
			BackendProtocol: string(environment.ClientProtocolOpenAIChat),
			Translated:      true,
			ChatGPTTarget:   string(productruntime.ChatGPTTargetNative),
		},
		{
			ClientProtocol:  string(environment.ClientProtocolOpenAIResponses),
			BackendProtocol: string(environment.ClientProtocolOpenAIResponses),
			Translated:      false,
			ChatGPTTarget:   string(productruntime.ChatGPTTargetNative),
		},
		{
			ClientProtocol:  string(environment.ClientProtocolAnthropicMessages),
			BackendProtocol: string(environment.ClientProtocolOpenAIResponses),
			Translated:      true,
			ChatGPTTarget:   string(productruntime.ChatGPTTargetRefused),
		},
	}
	if !slices.Equal(page.Items, want) {
		t.Fatalf("protocol paths = %+v, want %+v", page.Items, want)
	}

	// Mutating the slice returned by runtime.ProtocolPaths must not alter the
	// runtime's list.
	copied := runtime.ProtocolPaths()
	copied[0].BackendProtocol = "mutated"
	fresh := runtime.ProtocolPaths()
	if fresh[0].BackendProtocol != string(environment.ClientProtocolOpenAIChat) {
		t.Fatalf("runtime.ProtocolPaths returned shared slice: %+v", fresh[0])
	}

	// A query string is rejected with 422.
	withQuery := doRequest(t, router, authority, http.MethodGet, desktopcontrol.ProtocolPathsPath+"?client=anthropic_messages", readToken, nil)
	if withQuery.Code != http.StatusUnprocessableEntity {
		t.Fatalf("query status=%d body=%s", withQuery.Code, withQuery.Body.Bytes())
	}

	// A write token cannot read the route through the Desktop router.
	wrongScope := doRequest(t, router, authority, http.MethodGet, desktopcontrol.ProtocolPathsPath, writeToken, nil)
	if wrongScope.Code != http.StatusUnauthorized {
		t.Fatalf("write-token read status=%d body=%s", wrongScope.Code, wrongScope.Body.Bytes())
	}

	// Mutations on the read-only route are not allowed.
	post := doMutation(t, router, authority, desktopcontrol.ProtocolPathsPath, writeToken, 1, "protocol-paths-post-0001", nil)
	if post.Code != http.StatusMethodNotAllowed && post.Code != http.StatusNotFound {
		t.Fatalf("POST status=%d body=%s", post.Code, post.Body.Bytes())
	}
}

func TestControlProtocolPathsAbsentAnswersNotFound(t *testing.T) {
	t.Parallel()

	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)

	application, err := desktopcontrol.New(desktopcontrol.Options{
		Readiness:    readyState(true),
		Status:       runtime,
		Environments: runtime.Environments(),
		Assignments:  runtime.CaptureAssignments(),
		Clock:        desktopcontrol.SystemClock{},
		Activities:   runtime.Activities(),
		Contents:     runtime.ExchangeContents(),
		Connections:  runtime.ConnectionEvents(),
		Egress:       runtime.EgressAttempts(),
		Approvals:    runtime.ToolApprovals(),
		Endpoints:    runtime.UpstreamEndpoints(),
		Accounts:     runtime.ProviderAccounts(),
		Offline:      runtime,
	})
	if err != nil {
		t.Fatal(err)
	}
	response := environmentRequest(t, application, http.MethodGet, desktopcontrol.ProtocolPathsPath, 0, "", nil)
	if response.Code != http.StatusNotFound {
		t.Fatalf("without ProtocolPaths status=%d body=%s", response.Code, response.Body.Bytes())
	}
}

func TestControlProtocolPathsRejectsInvalidTable(t *testing.T) {
	t.Parallel()

	runtime := startRuntime(t)
	defer shutdownRuntime(t, runtime)

	base := func(paths []productruntime.ProtocolPath) desktopcontrol.Options {
		return desktopcontrol.Options{
			Readiness:     readyState(true),
			Status:        runtime,
			Environments:  runtime.Environments(),
			Assignments:   runtime.CaptureAssignments(),
			Clock:         desktopcontrol.SystemClock{},
			Activities:    runtime.Activities(),
			Contents:      runtime.ExchangeContents(),
			Connections:   runtime.ConnectionEvents(),
			Egress:        runtime.EgressAttempts(),
			Approvals:     runtime.ToolApprovals(),
			Endpoints:     runtime.UpstreamEndpoints(),
			Accounts:      runtime.ProviderAccounts(),
			ProtocolPaths: paths,
			Offline:       runtime,
		}
	}

	validPair := productruntime.ProtocolPath{
		ClientProtocol:  environment.ClientProtocolAnthropicMessages,
		BackendProtocol: string(environment.ClientProtocolOpenAIResponses),
		Translated:      true,
		ChatGPTTarget:   productruntime.ChatGPTTargetRefused,
	}

	cases := []struct {
		name  string
		paths []productruntime.ProtocolPath
	}{
		{
			name:  "empty non-nil slice",
			paths: []productruntime.ProtocolPath{},
		},
		{
			name: "unknown client protocol",
			paths: []productruntime.ProtocolPath{{
				ClientProtocol:  environment.ClientProtocol("gemini_generate"),
				BackendProtocol: string(environment.ClientProtocolOpenAIResponses),
				Translated:      true,
				ChatGPTTarget:   productruntime.ChatGPTTargetNative,
			}},
		},
		{
			name: "unknown backend protocol",
			paths: []productruntime.ProtocolPath{{
				ClientProtocol:  environment.ClientProtocolAnthropicMessages,
				BackendProtocol: "gemini_generate",
				Translated:      true,
				ChatGPTTarget:   productruntime.ChatGPTTargetNative,
			}},
		},
		{
			name: "translated disagrees with protocols",
			paths: []productruntime.ProtocolPath{{
				ClientProtocol:  environment.ClientProtocolAnthropicMessages,
				BackendProtocol: string(environment.ClientProtocolOpenAIResponses),
				Translated:      false,
				ChatGPTTarget:   productruntime.ChatGPTTargetRefused,
			}},
		},
		{
			name: "invalid chatgpt target rule",
			paths: []productruntime.ProtocolPath{{
				ClientProtocol:  environment.ClientProtocolAnthropicMessages,
				BackendProtocol: string(environment.ClientProtocolOpenAIResponses),
				Translated:      true,
				ChatGPTTarget:   productruntime.ChatGPTTargetRule("allow_always"),
			}},
		},
		{
			name:  "duplicate pair",
			paths: []productruntime.ProtocolPath{validPair, validPair},
		},
	}

	for _, testCase := range cases {
		t.Run(testCase.name, func(t *testing.T) {
			if _, err := desktopcontrol.New(base(testCase.paths)); err == nil {
				t.Fatalf("desktopcontrol.New accepted %s", testCase.name)
			}
		})
	}
}
