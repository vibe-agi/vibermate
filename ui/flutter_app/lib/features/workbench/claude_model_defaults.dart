/// Default upstream model preferences for the "Use Claude Code with OpenAI
/// models" quick-setup preset.
///
/// The preference order comes from the embedded Codex 0.171.0 model catalog
/// (`codex-0.171.0-embedded-models.json`), paired with current OpenAI API model
/// IDs when newer Astra/Sol/Luna models are absent from an account's live list.
/// The preset always consults the selected account's live model catalog first
/// and never guesses when the catalog loads without any matching candidate.
final class ClaudeModelPresetRow {
  const ClaudeModelPresetRow({
    required this.id,
    required this.labelKey,
    required this.globs,
    required this.preferredModels,
  });

  final String id;
  final String labelKey;
  final List<String> globs;
  final List<String> preferredModels;
}

const claudeOpenAIPresetRows = <ClaudeModelPresetRow>[
  ClaudeModelPresetRow(
    id: 'opus',
    labelKey: 'preset.claude_openai.model.opus',
    globs: ['claude-*opus*', 'claude-*fable*'],
    preferredModels: ['gpt-6.2-astra', 'gpt-6-astra', 'gpt-6.2-sol'],
  ),
  ClaudeModelPresetRow(
    id: 'sonnet',
    labelKey: 'preset.claude_openai.model.sonnet',
    globs: ['claude-*sonnet*'],
    preferredModels: ['gpt-6.2-sol', 'gpt-6.1-sol', 'gpt-6-sol'],
  ),
  ClaudeModelPresetRow(
    id: 'haiku',
    labelKey: 'preset.claude_openai.model.haiku',
    globs: ['claude-*haiku*'],
    preferredModels: ['gpt-6-luna', 'gpt-5.6-luna', 'gpt-6.2-sol'],
  ),
  ClaudeModelPresetRow(
    id: 'other',
    labelKey: 'preset.claude_openai.model.other',
    globs: ['claude-*'],
    preferredModels: ['gpt-6.2-sol', 'gpt-6.1-sol', 'gpt-6-sol'],
  ),
];

/// Prefilled selection state for the four Claude model family rows.
final class ClaudePresetModelSelection {
  const ClaudePresetModelSelection({
    required this.values,
    required this.missingRows,
    required this.checkedAgainstAccount,
  });

  final Map<String, String> values;
  final Set<String> missingRows;
  final bool checkedAgainstAccount;
}

/// Picks initial model IDs for the four preset rows.
///
/// When [availableModelIds] is non-null (live list loaded), every row picks the
/// first candidate present in [availableModelIds] (with `other` following
/// `sonnet`). If none is present, that row starts empty and is recorded in
/// [ClaudePresetModelSelection.missingRows] so the user must choose explicitly.
///
/// When [availableModelIds] is null (live list failed to load), each row is
/// prefilled with its first suggested candidate and marked unchecked.
ClaudePresetModelSelection pickClaudePresetModelDefaults(
  List<String>? availableModelIds,
) {
  final values = <String, String>{};
  final missing = <String>{};
  if (availableModelIds == null) {
    for (final row in claudeOpenAIPresetRows) {
      values[row.id] = row.preferredModels.first;
    }
    return ClaudePresetModelSelection(
      values: Map.unmodifiable(values),
      missingRows: const <String>{},
      checkedAgainstAccount: false,
    );
  }
  final available = availableModelIds.toSet();
  for (final row in claudeOpenAIPresetRows) {
    if (row.id == 'other') {
      final sonnet = values['sonnet'] ?? '';
      if (sonnet.isNotEmpty) {
        values[row.id] = sonnet;
        continue;
      }
    }
    final match = row.preferredModels.where(available.contains).firstOrNull;
    if (match != null) {
      values[row.id] = match;
    } else {
      values[row.id] = '';
      missing.add(row.id);
    }
  }
  return ClaudePresetModelSelection(
    values: Map.unmodifiable(values),
    missingRows: Set.unmodifiable(missing),
    checkedAgainstAccount: true,
  );
}
