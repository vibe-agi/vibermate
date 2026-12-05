package openairesponses

// ToolPlacement chooses whether translated tool definitions are placed at the
// root "tools" array (OpenAI Platform API) or inside a leading developer
// "additional_tools" input item (ChatGPT Codex backend).
type ToolPlacement uint8

const (
	toolPlacementUnknown ToolPlacement = iota
	// ToolPlacementTopLevel writes tools in the root "tools" array.
	ToolPlacementTopLevel
	// ToolPlacementAdditionalTools places all tools in a leading
	// {"type":"additional_tools","role":"developer","tools":[...]} input item
	// and omits the root "tools" array.
	ToolPlacementAdditionalTools
)

// MaxOutputTokensMode chooses whether max_output_tokens is written when below
// Claude Code's generic cap.
type MaxOutputTokensMode uint8

const (
	maxOutputTokensUnknown MaxOutputTokensMode = iota
	// MaxOutputTokensBelowCap sends max_output_tokens when below the cap.
	MaxOutputTokensBelowCap
	// MaxOutputTokensOmit never writes max_output_tokens (ChatGPT backend).
	MaxOutputTokensOmit
)

// ChatGPTCodexProfile is the stage-2 profile for the ChatGPT Codex Responses
// backend (chatgpt.com/backend-api/codex/responses): tools move to a leading
// developer additional_tools input item, and forbidden sampling and token-cap
// fields (max_output_tokens, temperature, top_p) are never sent.
func ChatGPTCodexProfile() ProviderRequestProfile {
	return ProviderRequestProfile{
		InstructionPlacement:      InstructionPlacementDeveloperMessage,
		AssistantPhase:            AssistantPhaseInfer,
		Sampling:                  SamplingDrop,
		IncludeEncryptedReasoning: IncludeEncryptedReasoningUnlessDisabled,
		ReplayReasoning:           ReplayReasoningSealed,
		ReplaySummary:             ReplaySummaryRebuilt,
		ToolOutputDocuments:       ToolOutputDocumentsInputFile,
		SchemaNormalizer:          SchemaNormalizerTopLevel,
		ToolPlacement:             ToolPlacementAdditionalTools,
		MaxOutputTokens:           MaxOutputTokensOmit,
	}
}
