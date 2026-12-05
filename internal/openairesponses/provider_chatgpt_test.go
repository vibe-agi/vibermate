package openairesponses

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/protocolcore"
	"github.com/vibe-agi/vibermate/internal/protocolpath"
)

func TestChatGPTCodexProfileToolPlacementDeferredLoadsAndLite(t *testing.T) {
	t.Parallel()
	side, err := NewProviderSide(DefaultProviderSideOptions())
	if err != nil {
		t.Fatal(err)
	}
	bashSchema, err := protocolcore.NewJSONObject([]byte(`{"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"bash","type":"object","properties":{"command":{"type":"string"}},"required":["command"]}`), 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	webSchema, err := protocolcore.NewJSONObject([]byte(`{"type":"object","properties":{"url":{"type":"string"}}}`), 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	toolSearchSchema, err := protocolcore.NewJSONObject([]byte(`{"type":"object","properties":{"query":{"type":"string"}}}`), 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	args, err := protocolcore.NewJSONObject([]byte(`{"query":"web"}`), 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	callBlock, err := protocolcore.NewToolCallBlock(protocolcore.ToolCall{
		Key: callKey(t, "call_ts_1"), Kind: protocolcore.ToolKindFunction, Name: "ToolSearch", Arguments: args,
	})
	if err != nil {
		t.Fatal(err)
	}
	resultBlock, err := protocolcore.NewToolResultBlock(protocolcore.ToolResult{
		Key:     callKey(t, "call_ts_1"),
		Content: "Tool loaded.",
		Parts: &protocolcore.ToolResultParts{Items: []protocolcore.ToolResultPart{
			{Kind: protocolcore.ToolResultPartToolReference, ToolName: "WebFetch"},
			{Kind: protocolcore.ToolResultPartText, Text: "Tool loaded."},
		}},
	})
	if err != nil {
		t.Fatal(err)
	}
	temp := 0.7
	topP := 0.9
	req := protocolcore.Request{
		RequestedModel:  "claude-sonnet-4-6",
		EffectiveModel:  "gpt-6.2-sol",
		Stream:          true,
		MaxOutputTokens: 4096,
		Temperature:     &temp,
		TopP:            &topP,
		Reasoning: protocolcore.ReasoningIntent{
			Thinking: protocolcore.ThinkingModeAdaptive,
			Effort:   protocolcore.ReasoningEffortMedium,
		},
		System: []protocolcore.ContentBlock{textBlock(t, "You are a coding assistant.")},
		Tools: []protocolcore.ToolDefinition{
			{Kind: protocolcore.ToolKindFunction, Name: "Bash", Description: "Run shell command", InputSchema: bashSchema},
			{Kind: protocolcore.ToolKindFunction, Name: "ToolSearch", Description: "Load deferred tools", InputSchema: toolSearchSchema},
			{Kind: protocolcore.ToolKindFunction, Name: "WebFetch", Description: "Fetch web page", InputSchema: webSchema, DeferLoading: true},
		},
		Messages: []protocolcore.Message{
			{Role: protocolcore.RoleUser, Blocks: []protocolcore.ContentBlock{textBlock(t, "Search web tools")}},
			{Role: protocolcore.RoleAssistant, Blocks: []protocolcore.ContentBlock{
				textBlock(t, "Searching tools."),
				callBlock,
			}},
			{Role: protocolcore.RoleUser, Blocks: []protocolcore.ContentBlock{
				resultBlock,
			}},
		},
	}

	// Stage 1 (OpenAI Platform) keeps top-level tools and max_output_tokens below cap.
	platformEncoded, _, err := side.EncodeRequestFor(protocolpath.ProviderContext{Target: protocolpath.TargetOpenAIPlatform}, req)
	if err != nil {
		t.Fatalf("encode platform: %v", err)
	}
	var platformMap map[string]json.RawMessage
	if err := json.Unmarshal(platformEncoded.Body(), &platformMap); err != nil {
		t.Fatal(err)
	}
	if _, hasTools := platformMap["tools"]; !hasTools {
		t.Fatal("OpenAI Platform request missing top-level tools")
	}
	if _, hasMax := platformMap["max_output_tokens"]; !hasMax {
		t.Fatal("OpenAI Platform request missing max_output_tokens below cap")
	}

	// Stage 2 (ChatGPT Codex backend + Lite) moves tools to additional_tools,
	// appends deferred ToolSearch loads at the tool_reference site, omits
	// top-level tools / max_output_tokens / temperature / top_p, and sets Lite fields.
	chatGPTEncoded, _, err := side.EncodeRequestFor(protocolpath.ProviderContext{
		Target:           protocolpath.TargetChatGPTCodex,
		UseResponsesLite: true,
	}, req)
	if err != nil {
		t.Fatalf("encode chatgpt: %v", err)
	}
	if err := side.ValidateTransformedRequest(chatGPTEncoded.Body()); err != nil {
		t.Fatalf("re-admission rejected ChatGPT Lite body: %v\nbody=%s", err, chatGPTEncoded.Body())
	}
	var root map[string]json.RawMessage
	if err := json.Unmarshal(chatGPTEncoded.Body(), &root); err != nil {
		t.Fatal(err)
	}
	for _, forbidden := range []string{"tools", "max_output_tokens", "temperature", "top_p"} {
		if _, present := root[forbidden]; present {
			t.Errorf("ChatGPT request unexpectedly included %q", forbidden)
		}
	}
	var parallel bool
	if err := json.Unmarshal(root["parallel_tool_calls"], &parallel); err != nil || parallel {
		t.Errorf("Lite parallel_tool_calls = %s, want false", root["parallel_tool_calls"])
	}
	var reasoning struct {
		Effort  string `json:"effort"`
		Summary string `json:"summary"`
		Context string `json:"context"`
	}
	if err := json.Unmarshal(root["reasoning"], &reasoning); err != nil {
		t.Fatal(err)
	}
	if reasoning.Effort != "medium" || reasoning.Summary != "auto" || reasoning.Context != "all_turns" {
		t.Errorf("Lite reasoning = %+v, want effort=medium summary=auto context=all_turns", reasoning)
	}
	var input []struct {
		Type  string `json:"type"`
		Role  string `json:"role"`
		Tools []struct {
			Name string `json:"name"`
		} `json:"tools"`
	}
	if err := json.Unmarshal(root["input"], &input); err != nil {
		t.Fatal(err)
	}
	if len(input) < 5 {
		t.Fatalf("unexpected ChatGPT input length %d: %s", len(input), root["input"])
	}
	if input[0].Type != "additional_tools" || input[0].Role != "developer" || len(input[0].Tools) != 2 ||
		input[0].Tools[0].Name != "Bash" || input[0].Tools[1].Name != "ToolSearch" {
		t.Fatalf("leading additional_tools = %+v, want [Bash, ToolSearch]", input[0])
	}
	// Last item must be the appended additional_tools item right after function_call_output.
	last := input[len(input)-1]
	prev := input[len(input)-2]
	if prev.Type != "function_call_output" {
		t.Fatalf("expected function_call_output before appended additional_tools, got %+v", prev)
	}
	if last.Type != "additional_tools" || last.Role != "developer" || len(last.Tools) != 1 || last.Tools[0].Name != "WebFetch" {
		t.Fatalf("appended additional_tools = %+v, want [WebFetch]", last)
	}
}

func TestChatGPTErrorShapes(t *testing.T) {
	t.Parallel()
	side, err := NewProviderSide(DefaultProviderSideOptions())
	if err != nil {
		t.Fatal(err)
	}
	now := time.Unix(1800000000, 0).UTC()
	side.now = func() time.Time { return now }
	req := protocolcore.Request{RequestedModel: "claude-sonnet-4-6", EffectiveModel: "gpt-6.2-sol", Stream: true}

	t.Run("usage_limit_reached_detail_object_with_resets", func(t *testing.T) {
		body := []byte(`{"detail":{"type":"usage_limit_reached","message":"Limit reached","resets_at":1800003600,"resets_in_seconds":3600}}`)
		got := side.ClassifyRejection(req, http.StatusTooManyRequests, nil, body)
		if got.Class != protocolcore.ProviderErrorUsageLimit || got.Code != "usage_limit_reached" ||
			got.ResetsAt != 1800003600 || got.RetryAfter != 3600*time.Second {
			t.Fatalf("got %+v, want ProviderErrorUsageLimit with resets_at=1800003600 retry=3600s", got)
		}
	})
	t.Run("usage_limit_reached_error_with_resets_at_only", func(t *testing.T) {
		body := []byte(`{"error":{"code":"usage_limit_reached","resets_at":1800001200}}`)
		got := side.ClassifyRejection(req, http.StatusTooManyRequests, nil, body)
		if got.Class != protocolcore.ProviderErrorUsageLimit || got.Code != "usage_limit_reached" ||
			got.ResetsAt != 1800001200 || got.RetryAfter != 1200*time.Second {
			t.Fatalf("got %+v, want ProviderErrorUsageLimit with retry=1200s", got)
		}
	})
	t.Run("usage_not_included_string_detail", func(t *testing.T) {
		body := []byte(`{"detail":"usage_not_included"}`)
		got := side.ClassifyRejection(req, http.StatusBadRequest, nil, body)
		if got.Class != protocolcore.ProviderErrorPermission || got.Code != "usage_not_included" {
			t.Fatalf("got %+v, want ProviderErrorPermission code=usage_not_included", got)
		}
	})
	t.Run("plain_string_detail_does_not_fail_parsing", func(t *testing.T) {
		body := []byte(`{"detail":"Service temporarily unavailable"}`)
		got := side.ClassifyRejection(req, http.StatusServiceUnavailable, nil, body)
		if got.Class != protocolcore.ProviderErrorServer || got.Status != http.StatusServiceUnavailable {
			t.Fatalf("got %+v, want ProviderErrorServer 503", got)
		}
	})
}

// TestOfflineMockContractsQ1ThroughQ11 pins the offline mock contracts for
// design section 18.1 probes Q1-Q11 without requiring a live OpenAI account.
func TestOfflineMockContractsQ1ThroughQ11(t *testing.T) {
	t.Parallel()
	side, err := NewProviderSide(DefaultProviderSideOptions())
	if err != nil {
		t.Fatal(err)
	}
	binding := protocolpath.NewReasoningBinding("endpoint.chatgpt", "account.1")
	seal := protocolcore.ReasoningSeal{
		Format:  protocolcore.SealResponsesEncrypted,
		ItemID:  "rs_contract_1",
		Model:   "gpt-6.2-sol",
		Binding: binding,
		Opaque:  "ENC-CONTRACT-BLOB",
	}
	schema, err := protocolcore.NewJSONObject([]byte(`{"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"s1","type":"object","properties":{"x":{"type":"string"}},"additionalProperties":false}`), 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	outputIntent, err := protocolcore.NewJSONSchemaOutput([]byte(`{"type":"object","properties":{"x":{"type":"string"}},"additionalProperties":false}`))
	if err != nil {
		t.Fatal(err)
	}
	imgBlock, err := protocolcore.NewMediaBlock(protocolcore.Media{Kind: protocolcore.MediaImage, MediaType: "image/png", Data: "iVBORw0KGgo="})
	if err != nil {
		t.Fatal(err)
	}
	pdfBlock, err := protocolcore.NewMediaBlock(protocolcore.Media{Kind: protocolcore.MediaDocument, MediaType: "application/pdf", Data: "JVBERi0xLjQ=", Title: "spec.pdf"})
	if err != nil {
		t.Fatal(err)
	}
	req := protocolcore.Request{
		RequestedModel:  "claude-opus-4-6",
		EffectiveModel:  "gpt-6.2-sol",
		Stream:          true,
		MaxOutputTokens: 128000,
		ProtocolEvidence: []protocolcore.ProtocolEvidenceValue{
			{Name: "claude.session_id", Value: "sess-contract"},
		},
		Reasoning: protocolcore.ReasoningIntent{
			Thinking: protocolcore.ThinkingModeAdaptive,
			Effort:   protocolcore.ReasoningEffortHigh,
		},
		Output:          outputIntent,
		OutputVerbosity: protocolcore.TextVerbosityLow,
		Tools: []protocolcore.ToolDefinition{
			{Kind: protocolcore.ToolKindFunction, Name: "Read", InputSchema: schema},
		},
		Messages: []protocolcore.Message{
			{Role: protocolcore.RoleUser, Blocks: []protocolcore.ContentBlock{
				textBlock(t, "Inspect this PDF and image."),
				imgBlock,
				pdfBlock,
			}},
			{Role: protocolcore.RoleAssistant, Blocks: []protocolcore.ContentBlock{
				reasoningBlock(t, protocolcore.Reasoning{Text: "Plan step.", Seal: seal}),
				textBlock(t, "Done."),
			}},
		},
	}
	providerCtx := protocolpath.ProviderContext{
		Target:           protocolpath.TargetChatGPTCodex,
		ReasoningBinding: binding,
	}
	encoded, _, err := side.EncodeRequestFor(providerCtx, req)
	if err != nil {
		t.Fatalf("encode Q1-Q10 contract: %v", err)
	}
	bodyText := string(encoded.Body())
	// Q1: $schema/$id stripped, strict:false
	if strings.Contains(bodyText, `"$schema"`) || strings.Contains(bodyText, `"$id"`) {
		t.Fatal("Q1 violated: $schema or $id leaked into encoded body")
	}
	// Q2: assistant phase inferred
	if !strings.Contains(bodyText, `"phase":"final_answer"`) {
		t.Fatal("Q2 violated: missing assistant phase")
	}
	// Q3: deterministic prompt_cache_key
	if !strings.Contains(bodyText, `"prompt_cache_key":"vm1-`) {
		t.Fatal("Q3 violated: missing prompt_cache_key")
	}
	// Q4: vmr1 reasoning seal replayed with summary and encrypted_content
	if !strings.Contains(bodyText, `"id":"rs_contract_1"`) || !strings.Contains(bodyText, `"encrypted_content":"ENC-CONTRACT-BLOB"`) {
		t.Fatal("Q4 violated: reasoning seal was not replayed")
	}
	// Q5: inline image and PDF encoded
	if !strings.Contains(bodyText, `"type":"input_image"`) || !strings.Contains(bodyText, `"type":"input_file"`) {
		t.Fatal("Q5 violated: image or PDF media missing")
	}
	// Q6: encrypted reasoning included
	if !strings.Contains(bodyText, `"include":["reasoning.encrypted_content"]`) {
		t.Fatal("Q6 violated: include reasoning.encrypted_content missing")
	}
	// Q7/Q8/Q9: max_output_tokens omitted on ChatGPT, summary:auto, text.format + verbosity
	if strings.Contains(bodyText, `"max_output_tokens"`) || !strings.Contains(bodyText, `"summary":"auto"`) || !strings.Contains(bodyText, `"verbosity":"low"`) {
		t.Fatalf("Q7/Q8/Q9 violated: %s", bodyText)
	}
	if err := side.ValidateTransformedRequest(encoded.Body()); err != nil {
		t.Fatalf("re-admission rejected Q1-Q10 contract body: %v", err)
	}

	// Q11: ChatGPT-style SSE (keepalive + no response.created + item.done-only refusal) with StreamPreStarted=true
	encoder := &recordingContractEncoder{}
	stream, err := side.NewProviderStream(protocolpath.ProviderContext{
		Target:           protocolpath.TargetChatGPTCodex,
		ReasoningBinding: binding,
		StreamPreStarted: true,
	}, req, encoder)
	if err != nil {
		t.Fatal(err)
	}
	sse := strings.Join([]string{
		"event: keepalive\ndata: {\"type\":\"keepalive\"}\n\n",
		"event: response.output_item.done\ndata: {\"type\":\"response.output_item.done\",\"output_index\":0,\"item\":{\"type\":\"message\",\"id\":\"msg_1\",\"role\":\"assistant\",\"status\":\"completed\",\"content\":[{\"type\":\"refusal\",\"refusal\":\"cannot assist\"}]}}\n\n",
		"event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":{\"id\":\"resp_cg_1\",\"model\":\"gpt-6.2-sol\",\"status\":\"completed\",\"output\":[],\"usage\":{\"input_tokens\":10,\"output_tokens\":2,\"total_tokens\":12}}}\n\n",
	}, "")
	out, err := stream.Feed(context.Background(), []byte(sse))
	if err != nil {
		t.Fatalf("Q11 stream feed: %v", err)
	}
	if encoder.starts != 1 {
		t.Fatalf("Q11 StreamPreStarted Start count = %d, want 1 pre-start only", encoder.starts)
	}
	if strings.Contains(string(out), "START") {
		t.Fatalf("Q11 StreamPreStarted emitted duplicate Start bytes: %q", out)
	}
	if !strings.Contains(string(out), "cannot assist") {
		t.Fatalf("Q11 refusal text missing from streamed output: %q", out)
	}
	pending, err := stream.FinishDecoded(context.Background())
	if err != nil {
		t.Fatalf("Q11 finish: %v", err)
	}
	if _, err := pending.Approve(); err != nil {
		t.Fatalf("Q11 approve: %v", err)
	}
}

type recordingContractEncoder struct {
	starts int
}

func (e *recordingContractEncoder) Start(protocolpath.StreamStart) ([]byte, error) {
	e.starts++
	return []byte("START\n"), nil
}
func (*recordingContractEncoder) StartText(int) ([]byte, error) { return nil, nil }
func (*recordingContractEncoder) AppendText(_ int, text string) ([]byte, error) {
	return []byte(text), nil
}
func (*recordingContractEncoder) StopText(int) ([]byte, error) { return nil, nil }
func (*recordingContractEncoder) ToolCall(int, protocolcore.ToolCall) ([]byte, error) {
	return nil, nil
}
func (*recordingContractEncoder) Terminal(protocolcore.Response) ([]byte, error) {
	return []byte("TERM\n"), nil
}
func (*recordingContractEncoder) TranslationReport() protocolcore.TranslationReport {
	return protocolcore.TranslationReport{}
}
