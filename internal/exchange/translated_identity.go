package exchange

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"strings"

	"github.com/vibe-agi/vibermate/internal/protocolcore"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/wireprofile"
)

func provisionalMessageID() string {
	var random [12]byte
	_, _ = rand.Read(random[:])
	return "msg_vm_" + hex.EncodeToString(random[:])
}

// applyTranslatedChatGPTHeaders adds honest protocol headers for a translated
// cross-dialect request targeting a ChatGPT plan (stage 2). It never emits
// Codex identity or fingerprint headers: under follow-client the connecting
// client's real TLS/UA fingerprint is preserved and Originator honestly names
// the client ("claude_code" for Anthropic Messages); under vibermate own
// identity Originator is "vibermate".
func applyTranslatedChatGPTHeaders(
	headers http.Header,
	selection frozenSelection,
	request ClientRequest,
	decoded protocolcore.Request,
) {
	originator := "vibermate"
	if selection.wireProfile.Mode() != wireprofile.UpstreamWireModeOwnIdentity &&
		selection.codecPlan.ClientDialect() == protocolspec.DialectAnthropicMessages {
		originator = "claude_code"
	}
	headers.Set("Originator", originator)
	if sessionID, ok := translatedChatGPTSessionID(decoded.ProtocolEvidence); ok {
		headers.Set("Session-Id", sessionID)
	}
	if request.exchangeID != "" {
		headers.Set("X-Client-Request-Id", request.exchangeID)
	}
}

func translatedChatGPTSessionID(evidence []protocolcore.ProtocolEvidenceValue) (string, bool) {
	var session, agent string
	for _, value := range evidence {
		switch value.Name {
		case "claude.session_id":
			session = value.Value
		case "claude.agent_id":
			agent = value.Value
		}
	}
	if session == "" {
		return "", false
	}
	if agent == "" {
		agent = "main"
	}
	digest := sha256.Sum256([]byte("vibermate/prompt-cache\x00" + session + "\x00" + agent))
	return "vm1-" + hex.EncodeToString(digest[:16]), true
}

// validateTranslatedChatGPTHeaders enforces the post-script honest-identity
// invariant for translated ChatGPT requests: no Codex originator, no Codex
// User-Agent, no Version/X-Codex-*/subagent/lite/attestation headers, and no
// script-supplied User-Agent under the vibermate own-identity profile.
func validateTranslatedChatGPTHeaders(headers http.Header, selection frozenSelection) error {
	originators := headers.Values("Originator")
	if len(originators) != 1 {
		return errors.New("translated ChatGPT request must carry one honest Originator header")
	}
	originator := strings.ToLower(strings.TrimSpace(originators[0]))
	if originator == "" || strings.HasPrefix(originator, "codex") {
		return fmt.Errorf("translated ChatGPT request cannot impersonate Codex Originator %q", originators[0])
	}
	for name, values := range headers {
		lower := strings.ToLower(strings.TrimSpace(name))
		switch {
		case lower == "version",
			lower == "x-openai-subagent",
			lower == "x-openai-internal-codex-responses-lite",
			lower == "x-openai-client-attestation",
			strings.HasPrefix(lower, "x-codex-"):
			return fmt.Errorf("translated ChatGPT request forbids Codex header %q", name)
		case lower == "user-agent":
			if selection.wireProfile.Mode() == wireprofile.UpstreamWireModeOwnIdentity {
				return errors.New("translated ChatGPT request under vibermate profile forbids script User-Agent override")
			}
			for _, value := range values {
				if strings.Contains(strings.ToLower(value), "codex") {
					return errors.New("translated ChatGPT request cannot impersonate Codex User-Agent")
				}
			}
		}
	}
	return nil
}
