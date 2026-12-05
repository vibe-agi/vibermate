package runlauncher_test

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/anthropicchat"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/messagetransform"
	"github.com/vibe-agi/vibermate/internal/openairesponses"
	"github.com/vibe-agi/vibermate/internal/rawevidence"
	"github.com/vibe-agi/vibermate/internal/runlauncher"
)

const (
	privacyWorkspaceAlias = "/__vmi1_workspace__"
	privacyHomeAlias      = "/__vmi1_home__"
	privacyUserAlias      = "\u27eavmi1_user\u27eb"
	privacySlugAlias      = "-__vmi1_workspace_slug__"
)

type privacyTurnRecord struct {
	rawHeaders    http.Header
	maskedHeaders http.Header
	rawBody       []byte
	maskedBody    []byte
	codecErr      error
	requestErr    error
	responseErr   error
	outcomes      []messagetransform.StageOutcome
	duration      time.Duration
}

func compileBuiltInPrivacyPipeline(t *testing.T) messagetransform.Pipeline {
	t.Helper()
	read := func(parts ...string) string {
		data, err := os.ReadFile(filepath.Join(append([]string{"..", "..", "javascript"}, parts...)...))
		if err != nil {
			t.Fatalf("read %v: %v", parts, err)
		}
		return string(data)
	}
	pipeline, err := messagetransform.CompilePipeline([]messagetransform.Policy{
		{
			RequestJavaScript:  read("hide-local-identity", "request.js"),
			ResponseJavaScript: read("hide-local-identity", "response.js"),
		},
		{
			RequestJavaScript: read("hide-client-metadata", "request.js"),
		},
		{
			RequestJavaScript: read("hide-agent-ids", "request.js"),
		},
	}, messagetransform.DefaultLimits())
	if err != nil {
		t.Fatalf("compile privacy pipeline: %v", err)
	}
	return pipeline
}

func privacyMetadataFromControl(control *controlFixture) messagetransform.RuntimeMetadata {
	control.mu.Lock()
	cwd := control.recordedCWD
	rt := control.recordedRuntime
	control.mu.Unlock()
	return messagetransform.RuntimeMetadata{
		LocalUserName:          rt.LocalUserName,
		HomeDirectory:          rt.HomeDirectory,
		OperatingSystem:        rt.OperatingSystem,
		OperatingSystemVersion: rt.OperatingSystemVersion,
		Architecture:           rt.Architecture,
		TimeZone:               rt.TimeZone,
		WorkspaceRoot:          cwd,
		WorkspaceLabel:         filepath.Base(cwd),
		TurnStartedAt:          time.Now().UTC(),
	}
}

func decodeLogicalBody(headers http.Header, raw []byte) ([]byte, error) {
	if strings.EqualFold(strings.TrimSpace(headers.Get("Content-Encoding")), "gzip") {
		reader, err := gzip.NewReader(bytes.NewReader(raw))
		if err != nil {
			return nil, err
		}
		defer reader.Close()
		return io.ReadAll(io.LimitReader(reader, 16<<20))
	}
	return bytes.Clone(raw), nil
}

func visibleTransformHeaders(headers http.Header) http.Header {
	visible := make(http.Header, len(headers))
	for name, values := range headers {
		canonical := http.CanonicalHeaderKey(name)
		if rawevidence.NameIsCredential(canonical) {
			continue
		}
		switch canonical {
		case "Host", "Content-Length", "Transfer-Encoding", "Content-Encoding", "Connection", "Proxy-Connection", "Proxy-Authorization":
			continue
		}
		visible[canonical] = append([]string(nil), values...)
	}
	return visible
}

func claudeProjectSlug(path string) string {
	var out strings.Builder
	out.Grow(len(path))
	for i := 0; i < len(path); i++ {
		c := path[i]
		if (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') {
			out.WriteByte(c)
		} else {
			out.WriteByte('-')
		}
	}
	return out.String()
}

func assertPrivacyOutcomesClean(t *testing.T, label string, rec privacyTurnRecord) {
	t.Helper()
	if rec.requestErr != nil {
		t.Fatalf("%s request transform failed (blocked=%v): %v", label, errors.Is(rec.requestErr, messagetransform.ErrBlocked), rec.requestErr)
	}
	if rec.responseErr != nil {
		t.Fatalf("%s response transform failed (blocked=%v): %v", label, errors.Is(rec.responseErr, messagetransform.ErrBlocked), rec.responseErr)
	}
	if rec.codecErr != nil {
		t.Fatalf("%s production codec rejected masked body: %v", label, rec.codecErr)
	}
	for _, outcome := range rec.outcomes {
		if outcome.Outcome == messagetransform.OutcomeFailed || outcome.Outcome == messagetransform.OutcomeBlocked {
			t.Fatalf("%s stage #%d (%s) reported %s: %s", label, outcome.Transform, outcome.Stage, outcome.Outcome, outcome.BlockReason)
		}
	}
}

func extractClaudePromptIDs(body string) []string {
	re := regexp.MustCompile(`cc_prompt_id=([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})`)
	matches := re.FindAllStringSubmatch(body, -1)
	seen := make(map[string]struct{}, len(matches))
	var ids []string
	for _, m := range matches {
		if _, ok := seen[m[1]]; !ok {
			seen[m[1]] = struct{}{}
			ids = append(ids, m[1])
		}
	}
	return ids
}

func extractClaudeDeviceID(raw []byte) string {
	var envelope struct {
		Metadata struct {
			UserID string `json:"user_id"`
		} `json:"metadata"`
	}
	if json.Unmarshal(raw, &envelope) != nil || envelope.Metadata.UserID == "" {
		return ""
	}
	var parsed struct {
		DeviceID string `json:"device_id"`
	}
	if json.Unmarshal([]byte(envelope.Metadata.UserID), &parsed) == nil && parsed.DeviceID != "" {
		return parsed.DeviceID
	}
	re := regexp.MustCompile(`(?i)^user_([0-9a-f]{16,64})_account_`)
	if m := re.FindStringSubmatch(envelope.Metadata.UserID); len(m) == 2 {
		return m[1]
	}
	return ""
}

func extractCodexInstallationIDs(raw []byte, headers http.Header) []string {
	uuidRe := regexp.MustCompile(`(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}`)
	seen := map[string]struct{}{}
	add := func(id string) {
		if uuidRe.MatchString(id) {
			seen[id] = struct{}{}
		}
	}
	var envelope struct {
		ClientMetadata map[string]string `json:"client_metadata"`
	}
	if json.Unmarshal(raw, &envelope) == nil {
		if v := envelope.ClientMetadata["x-codex-installation-id"]; v != "" {
			add(v)
		}
		if v := envelope.ClientMetadata["x-codex-turn-metadata"]; v != "" {
			var meta struct {
				InstallationID string `json:"installation_id"`
			}
			if json.Unmarshal([]byte(v), &meta) == nil && meta.InstallationID != "" {
				add(meta.InstallationID)
			}
		}
	}
	for _, value := range headers.Values("X-Codex-Installation-Id") {
		add(strings.TrimSpace(value))
	}
	for _, value := range headers.Values("X-Codex-Turn-Metadata") {
		var meta struct {
			InstallationID string `json:"installation_id"`
		}
		if json.Unmarshal([]byte(value), &meta) == nil && meta.InstallationID != "" {
			add(meta.InstallationID)
		}
	}
	ids := make([]string, 0, len(seen))
	for id := range seen {
		ids = append(ids, id)
	}
	return ids
}

func TestInstalledClaudePrivacyScripts(t *testing.T) {
	binary := claudeNativeBinary(t)
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	const user = "vmcanary7"
	home := filepath.Join(root, user)
	cwd := filepath.Join(home, "work")
	if err := os.MkdirAll(cwd, 0o700); err != nil {
		t.Fatal(err)
	}
	pipeline := compileBuiltInPrivacyPipeline(t)
	prompt := fmt.Sprintf("Inspect %s/notes.md for %s and reply with the fixture text", cwd, user)
	command := []string{"claude", "-p", prompt, "--output-format", "json"}

	f := newClaudeNativeFixture(t, binary, home, command, 0x71, false, grantRecognized)
	f.workdir = cwd
	f.control.workspace = cwd
	f.control.userLabel = user
	f.environment = append(claudeNativeEnvironment(home), "USER="+user)

	codec, err := anthropicchat.New(anthropicchat.DefaultOptions())
	if err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	var records []privacyTurnRecord
	f.privacyHandler = func(w http.ResponseWriter, r *http.Request, rawWire []byte) {
		logical, err := decodeLogicalBody(r.Header, rawWire)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		meta := privacyMetadataFromControl(f.control)
		turn, err := pipeline.NewTurnWithMetadata(meta)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		started := time.Now()
		inHeaders := visibleTransformHeaders(r.Header)
		out, reqErr := turn.ApplyRequest(r.Context(), messagetransform.RequestMessage{
			Method:  r.Method,
			Path:    r.URL.Path,
			Headers: inHeaders,
			Body:    logical,
		})
		dur := time.Since(started)
		rec := privacyTurnRecord{
			rawHeaders:    inHeaders.Clone(),
			maskedHeaders: out.Headers.Clone(),
			rawBody:       logical,
			maskedBody:    out.Body,
			requestErr:    reqErr,
			duration:      dur,
		}
		if reqErr == nil {
			_, _, rec.codecErr = codec.DecodeCompatibleClientRequest(out.Body)
		}

		var shape struct {
			Model  string `json:"model"`
			Stream bool   `json:"stream"`
		}
		_ = json.Unmarshal(logical, &shape)
		if shape.Model == "" {
			shape.Model = "fixture"
		}

		aliasReply := "restored " + privacyWorkspaceAlias + "/notes.md and " + privacyHomeAlias + "/profile for " + privacyUserAlias
		if strings.Contains(string(out.Body), privacySlugAlias) {
			aliasReply += " slug " + privacySlugAlias
		}
		w.Header().Set("Request-Id", "req_privacy")
		if reqErr != nil {
			rec.outcomes = turn.Outcomes()
			mu.Lock()
			records = append(records, rec)
			mu.Unlock()
			http.Error(w, reqErr.Error(), http.StatusBadGateway)
			return
		}

		if !shape.Stream {
			respJSON := fmt.Sprintf(`{"id":"msg_privacy","type":"message","role":"assistant","model":%q,"content":[{"type":"text","text":%q}],"stop_reason":"end_turn","stop_sequence":null,"usage":{"input_tokens":5,"output_tokens":2}}`, shape.Model, aliasReply)
			restored, respErr := turn.ApplyResponse(r.Context(), messagetransform.ResponseMessage{
				StatusCode: http.StatusOK,
				Streaming:  false,
				Headers:    http.Header{"Content-Type": {"application/json"}},
				Body:       []byte(respJSON),
			})
			rec.responseErr = respErr
			rec.outcomes = turn.Outcomes()
			mu.Lock()
			records = append(records, rec)
			mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			if respErr != nil {
				_, _ = w.Write([]byte(respJSON))
				return
			}
			_, _ = w.Write(restored.Body)
			return
		}

		// Split the alias reply into small chunks cutting inside every alias so
		// response-side SSE prefix hold-back is exercised against the real client.
		chunks := splitInSmallPieces(aliasReply, 7)
		type sseEvent struct {
			name string
			data string
		}
		events := []sseEvent{
			{"message_start", fmt.Sprintf(`{"type":"message_start","message":{"id":"msg_privacy","type":"message","role":"assistant","model":%q,"content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":5,"output_tokens":1}}}`, shape.Model)},
			{"content_block_start", `{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}`},
		}
		for _, chunk := range chunks {
			events = append(events, sseEvent{"content_block_delta", fmt.Sprintf(`{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":%q}}`, chunk)})
		}
		events = append(events,
			sseEvent{"content_block_stop", `{"type":"content_block_stop","index":0}`},
			sseEvent{"message_delta", `{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":2}}`},
			sseEvent{"message_stop", `{"type":"message_stop"}`},
		)

		w.Header().Set("Content-Type", "text/event-stream")
		for _, ev := range events {
			restored, respErr := turn.ApplyResponse(r.Context(), messagetransform.ResponseMessage{
				StatusCode: http.StatusOK,
				Streaming:  true,
				EventName:  ev.name,
				Headers:    http.Header{"Content-Type": {"text/event-stream"}},
				Body:       []byte(ev.data),
			})
			if respErr != nil {
				rec.responseErr = respErr
				break
			}
			_, _ = fmt.Fprintf(w, "event: %s\ndata: %s\n\n", ev.name, restored.Body)
		}
		rec.outcomes = turn.Outcomes()
		mu.Lock()
		records = append(records, rec)
		mu.Unlock()
	}

	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	var stdout, stderr strings.Builder
	code, err := f.launcher(binary, home, &stdout, &stderr).Run(ctx, runlauncher.LaunchRequest{
		EnvironmentID: "work",
		Command:       command,
	})
	result, parsed := claudeNativeResult(stdout.String(), false)
	if err != nil || code != 0 || !parsed || result.IsError {
		t.Fatalf("Claude privacy turn failed: code=%d err=%v parsed=%v result=%+v stdout=%s stderr=%s", code, err, parsed, result, stdout.String(), stderr.String())
	}

	mu.Lock()
	recorded := append([]privacyTurnRecord(nil), records...)
	mu.Unlock()
	if len(recorded) == 0 {
		t.Fatal("expected at least one /v1/messages request")
	}

	cwdSlug := claudeProjectSlug(cwd)
	homeSlug := claudeProjectSlug(home)
	sawUserAndCwd := false
	for index, rec := range recorded {
		t.Logf("claude privacy turn %d: raw=%dB masked=%dB duration=%s", index, len(rec.rawBody), len(rec.maskedBody), rec.duration)
		assertPrivacyOutcomesClean(t, fmt.Sprintf("claude[%d]", index), rec)
		rawStr := string(rec.rawBody)
		maskedStr := string(rec.maskedBody)
		if strings.Contains(rawStr, cwd) && strings.Contains(rawStr, user) {
			sawUserAndCwd = true
		}
		for _, secret := range []string{cwd, home, user, url.PathEscape(cwd), url.QueryEscape(cwd), url.PathEscape(home), url.QueryEscape(home)} {
			if strings.Contains(maskedStr, secret) {
				t.Fatalf("claude[%d] leaked %q in masked body", index, secret)
			}
		}
		if strings.Contains(rawStr, cwdSlug) {
			if strings.Contains(maskedStr, cwdSlug) {
				t.Fatalf("claude[%d] leaked project slug %q in masked body", index, cwdSlug)
			}
			if !strings.Contains(maskedStr, privacySlugAlias) {
				t.Fatalf("claude[%d] expected workspace slug alias %q in masked body", index, privacySlugAlias)
			}
		}
		if strings.Contains(rawStr, homeSlug) && strings.Contains(maskedStr, homeSlug) {
			t.Fatalf("claude[%d] leaked home slug %q in masked body", index, homeSlug)
		}
		if gotUA := rec.maskedHeaders.Get("User-Agent"); gotUA != "vibermate-client/0.0.0" {
			t.Fatalf("claude[%d] User-Agent = %q, want vibermate-client/0.0.0", index, gotUA)
		}
		for _, pid := range extractClaudePromptIDs(rawStr) {
			if strings.Contains(maskedStr, pid) {
				t.Fatalf("claude[%d] leaked cc_prompt_id %q in body", index, pid)
			}
			if strings.Contains(strings.Join(rec.maskedHeaders.Values("X-Claude-Code-Prompt-Id"), ","), pid) {
				t.Fatalf("claude[%d] leaked cc_prompt_id %q in X-Claude-Code-Prompt-Id header", index, pid)
			}
		}
		if deviceID := extractClaudeDeviceID(rec.rawBody); deviceID != "" && strings.Contains(maskedStr, deviceID) {
			t.Fatalf("claude[%d] leaked device_id %q in body", index, deviceID)
		}
	}
	if !sawUserAndCwd {
		t.Fatal("vacuous test: raw Claude body never contained both cwd and user")
	}
	for _, want := range []string{cwd + "/notes.md", home + "/profile", user} {
		if !strings.Contains(result.Result, want) {
			t.Fatalf("Claude restored output missing %q: %q", want, result.Result)
		}
	}
	if strings.Contains(result.Result, "__vmi1_") || strings.Contains(result.Result, "\u27eavmi1_") {
		t.Fatalf("Claude output retained un-restored alias: %q", result.Result)
	}
}

func TestInstalledCodexPrivacyScripts(t *testing.T) {
	binary := codexProviderNativeBinary(t)
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	const user = "vmcanary7"
	home := filepath.Join(root, user)
	cwd := filepath.Join(home, "work")
	if err := os.MkdirAll(cwd, 0o700); err != nil {
		t.Fatal(err)
	}
	config := []byte(codexProviderNativeConfig() +
		"\n[tui]\nscreen_reader_detection_done=true\n[tui.model_availability_nux]\n\"gpt-6.1-sol\"=4\n" +
		"[projects." + strconv.Quote(cwd) + "]\ntrust_level=\"trusted\"\n")
	if err := os.WriteFile(filepath.Join(home, "config.toml"), config, 0o600); err != nil {
		t.Fatal(err)
	}
	pipeline := compileBuiltInPrivacyPipeline(t)
	prompt := fmt.Sprintf("Inspect %s/notes.md for %s", cwd, user)
	command := codexProviderNativeExec("", prompt)

	f := newCodexProviderNativeFixture(t, binary, home, "work", "api.openai.com:443", command, 0x81, false)
	f.workdir = cwd
	f.control.workspace = cwd
	f.control.userLabel = user
	f.environment = append(codexProviderNativeEnvironment(home), "USER="+user)

	codec, err := openairesponses.New(openairesponses.DefaultOptions())
	if err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	var records []privacyTurnRecord
	f.privacyHandler = func(w io.Writer, host string, r *http.Request, rawWire []byte) {
		logical, err := decodeLogicalBody(r.Header, rawWire)
		if err != nil {
			_, _ = io.WriteString(w, "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
			return
		}
		meta := privacyMetadataFromControl(f.control)
		turn, err := pipeline.NewTurnWithMetadata(meta)
		if err != nil {
			_, _ = io.WriteString(w, "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
			return
		}
		started := time.Now()
		inHeaders := visibleTransformHeaders(r.Header)
		out, reqErr := turn.ApplyRequest(context.Background(), messagetransform.RequestMessage{
			Method:  r.Method,
			Path:    r.URL.Path,
			Headers: inHeaders,
			Body:    logical,
		})
		dur := time.Since(started)
		rec := privacyTurnRecord{
			rawHeaders:    inHeaders.Clone(),
			maskedHeaders: out.Headers.Clone(),
			rawBody:       logical,
			maskedBody:    out.Body,
			requestErr:    reqErr,
			duration:      dur,
		}
		if reqErr == nil {
			_, _, rec.codecErr = codec.DecodeCompatibleClientRequest(out.Body)
		}
		if reqErr != nil {
			rec.outcomes = turn.Outcomes()
			mu.Lock()
			records = append(records, rec)
			mu.Unlock()
			_, _ = io.WriteString(w, "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
			return
		}

		aliasReply := "restored " + privacyWorkspaceAlias + "/notes.md and " + privacyHomeAlias + "/profile for " + privacyUserAlias
		doneJSON := fmt.Sprintf(`{"type":"response.output_item.done","output_index":0,"item":{"id":"msg_privacy","type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":%q}]}}`, aliasReply)
		completedJSON := `{"type":"response.completed","response":{"id":"resp_privacy","created_at":1,"status":"completed","model":"fixture","output":[],"usage":{"input_tokens":5,"output_tokens":2,"total_tokens":7}}}`
		var wire bytes.Buffer
		for _, ev := range []struct{ name, data string }{
			{"response.output_item.done", doneJSON},
			{"response.completed", completedJSON},
		} {
			restored, respErr := turn.ApplyResponse(context.Background(), messagetransform.ResponseMessage{
				StatusCode: http.StatusOK,
				Streaming:  true,
				EventName:  ev.name,
				Headers:    http.Header{"Content-Type": {"text/event-stream"}},
				Body:       []byte(ev.data),
			})
			if respErr != nil {
				rec.responseErr = respErr
				break
			}
			_, _ = fmt.Fprintf(&wire, "data: %s\n\n", restored.Body)
		}
		rec.outcomes = turn.Outcomes()
		mu.Lock()
		records = append(records, rec)
		mu.Unlock()
		_, _ = fmt.Fprintf(w, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s", wire.Len(), wire.String())
	}

	var stdout, stderr bytes.Buffer
	code, err := f.launcher(binary, home, strings.NewReader(""), &stdout, &stderr).Run(
		codexProviderNativeContext(t),
		runlauncher.LaunchRequest{
			EnvironmentID: environment.EnvironmentID("work"),
			Command:       command,
		},
	)
	if err != nil || code != 0 || !strings.Contains(stdout.String(), `"type":"turn.completed"`) {
		t.Fatalf("Codex privacy turn failed: code=%d err=%v stdout=%s stderr=%s", code, err, stdout.String(), stderr.String())
	}

	mu.Lock()
	recorded := append([]privacyTurnRecord(nil), records...)
	mu.Unlock()
	if len(recorded) == 0 {
		t.Fatal("expected at least one Codex Responses request")
	}

	sawUserAndPaths := false
	for index, rec := range recorded {
		t.Logf("codex privacy turn %d: raw=%dB masked=%dB duration=%s", index, len(rec.rawBody), len(rec.maskedBody), rec.duration)
		assertPrivacyOutcomesClean(t, fmt.Sprintf("codex[%d]", index), rec)
		rawStr := string(rec.rawBody)
		maskedStr := string(rec.maskedBody)
		if strings.Contains(rawStr, cwd) && strings.Contains(rawStr, home) && strings.Contains(rawStr, user) {
			sawUserAndPaths = true
		}
		for _, secret := range []string{cwd, home, user, url.PathEscape(cwd), url.QueryEscape(cwd), url.PathEscape(home), url.QueryEscape(home)} {
			if strings.Contains(maskedStr, secret) {
				t.Fatalf("codex[%d] leaked %q in masked body", index, secret)
			}
		}
		for _, alias := range []string{privacyWorkspaceAlias, privacyHomeAlias, privacyUserAlias} {
			if !strings.Contains(maskedStr, alias) {
				t.Fatalf("codex[%d] missing expected alias %q in masked body", index, alias)
			}
		}
		if gotUA := rec.maskedHeaders.Get("User-Agent"); gotUA != "vibermate-client/0.0.0" {
			t.Fatalf("codex[%d] User-Agent = %q, want vibermate-client/0.0.0", index, gotUA)
		}
		for _, id := range extractCodexInstallationIDs(rec.rawBody, rec.rawHeaders) {
			if strings.Contains(maskedStr, id) {
				t.Fatalf("codex[%d] leaked installation_id %q in body", index, id)
			}
			for _, name := range []string{"X-Codex-Installation-Id", "X-Codex-Turn-Metadata"} {
				if strings.Contains(strings.Join(rec.maskedHeaders.Values(name), ","), id) {
					t.Fatalf("codex[%d] leaked installation_id %q in header %s", index, id, name)
				}
			}
		}
	}
	if !sawUserAndPaths {
		t.Fatal("vacuous test: raw Codex body never contained cwd, home, and user")
	}
	outText := stdout.String()
	for _, want := range []string{cwd + "/notes.md", home + "/profile", user} {
		if !strings.Contains(outText, want) {
			t.Fatalf("Codex restored output missing %q: %s", want, outText)
		}
	}
	if strings.Contains(outText, "__vmi1_") || strings.Contains(outText, "\u27eavmi1_") {
		t.Fatalf("Codex output retained un-restored alias: %s", outText)
	}
}

func splitInSmallPieces(text string, size int) []string {
	runes := []rune(text)
	var parts []string
	for start := 0; start < len(runes); start += size {
		end := start + size
		if end > len(runes) {
			end = len(runes)
		}
		parts = append(parts, string(runes[start:end]))
	}
	return parts
}
