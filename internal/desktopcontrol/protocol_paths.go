package desktopcontrol

import (
	"errors"
	"fmt"
	"net/http"

	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/productruntime"
)

// ProtocolPathsPath lists the protocol paths the runtime offers.
const ProtocolPathsPath = "/api/v1/protocol-paths"

// ProtocolPathResponse is one protocol path the runtime offers: a client
// protocol, the backend protocol its route may be sent, whether ViberMate
// translates between them, and how the path treats a ChatGPT-plan target
// ("native" or "refused"). The protocols are spelled as a routing set spells
// them, so the app can match the list against a service's backendProtocols.
type ProtocolPathResponse struct {
	ClientProtocol  string `json:"clientProtocol"`
	BackendProtocol string `json:"backendProtocol"`
	Translated      bool   `json:"translated"`
	ChatGPTTarget   string `json:"chatgptTarget"`
}

// ProtocolPathPage is the list in the runtime's table order. A runtime
// without this route answers 404, and the app then falls back to its own
// built-in table.
type ProtocolPathPage struct {
	Items []ProtocolPathResponse `json:"items"`
}

// protocolPathPageOf checks the runtime's list once, when the handler is
// built, so a request never serves a list the app could not read.
func protocolPathPageOf(paths []productruntime.ProtocolPath) (*ProtocolPathPage, error) {
	if len(paths) == 0 {
		return nil, errors.New("protocol path list is empty")
	}
	known := func(protocol string) bool {
		switch environment.ClientProtocol(protocol) {
		case environment.ClientProtocolAnthropicMessages,
			environment.ClientProtocolOpenAIResponses,
			environment.ClientProtocolOpenAIChat:
			return true
		default:
			return false
		}
	}
	type pair struct{ client, backend string }
	seen := make(map[pair]struct{}, len(paths))
	page := &ProtocolPathPage{Items: make([]ProtocolPathResponse, 0, len(paths))}
	for _, path := range paths {
		client, backend := string(path.ClientProtocol), path.BackendProtocol
		if !known(client) || !known(backend) {
			return nil, fmt.Errorf("protocol path %q -> %q names an unknown protocol", client, backend)
		}
		if path.Translated != (client != backend) {
			return nil, fmt.Errorf("protocol path %s -> %s says translated=%v", client, backend, path.Translated)
		}
		switch path.ChatGPTTarget {
		case productruntime.ChatGPTTargetNative, productruntime.ChatGPTTargetRefused, productruntime.ChatGPTTargetOptIn:
		default:
			return nil, fmt.Errorf("protocol path %s -> %s has ChatGPT target rule %q", client, backend, path.ChatGPTTarget)
		}
		key := pair{client: client, backend: backend}
		if _, duplicate := seen[key]; duplicate {
			return nil, fmt.Errorf("protocol path %s -> %s is listed twice", client, backend)
		}
		seen[key] = struct{}{}
		page.Items = append(page.Items, ProtocolPathResponse{
			ClientProtocol: client, BackendProtocol: backend,
			Translated: path.Translated, ChatGPTTarget: string(path.ChatGPTTarget),
		})
	}
	return page, nil
}

func (handler *Handler) listProtocolPaths(writer http.ResponseWriter, request *http.Request) {
	if request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	writeJSON(writer, http.StatusOK, handler.protocolPaths)
}
