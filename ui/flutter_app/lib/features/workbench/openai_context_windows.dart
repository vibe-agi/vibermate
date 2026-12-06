/// Verified OpenAI public API context windows (tokens) used by the Claude Code
/// quick-setup preset to compute `CLAUDE_CODE_AUTO_COMPACT_WINDOW`.
///
/// Only verified API windows (>= 100,000 tokens) are listed here; ChatGPT plan
/// catalog limits (such as 272k) are intentionally excluded so API users do not
/// compact prematurely. When any chosen primary model (Opus or Sonnet row) is
/// missing from this table, `CLAUDE_CODE_AUTO_COMPACT_WINDOW` is omitted and
/// reactive overflow recovery handles compaction instead.
const openaiApiContextWindows = <String, int>{
  'gpt-5.4': 400000,
  'gpt-5.3': 400000,
  'gpt-5.2': 400000,
  'gpt-5.1': 400000,
  'gpt-5': 400000,
  'gpt-5-mini': 400000,
  'gpt-5-nano': 400000,
  'gpt-4.1': 1047576,
  'gpt-4.1-mini': 1047576,
  'gpt-4.1-nano': 1047576,
  'o3': 200000,
  'o4-mini': 200000,
  'gpt-4o': 128000,
  'gpt-4o-mini': 128000,
};

const int minimumAutoCompactWindow = 100000;

/// Returns the smallest verified API context window across [primaryModels]
/// (Opus and Sonnet choices), or `null` if any model is unknown or below
/// [minimumAutoCompactWindow].
int? openAIAutoCompactWindow(Iterable<String> primaryModels) {
  int? smallest;
  var count = 0;
  for (final raw in primaryModels) {
    final model = raw.trim();
    if (model.isEmpty) return null;
    final window = openaiApiContextWindows[model];
    if (window == null || window < minimumAutoCompactWindow) {
      return null;
    }
    count++;
    if (smallest == null || window < smallest) {
      smallest = window;
    }
  }
  return count > 0 ? smallest : null;
}
