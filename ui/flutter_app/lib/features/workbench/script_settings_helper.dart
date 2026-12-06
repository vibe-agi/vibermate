import 'dart:convert';
import 'dart:math';

/// Public example placeholder shipped in javascript/hide-agent-ids/request.js.
const builtInAgentIdPlaceholderKey = 'replace this with your own key text';

final _settingsBlockPattern = RegExp(
  r'^[ \t]*// settings:begin\r?\n[\s\S]*?^[ \t]*// settings:end(?:\r?\n|$)',
  multiLine: true,
);

/// Strips the `// settings:begin` .. `// settings:end` section from a script
/// before computing its template digest so user-specific settings never count
/// as code drift.
String stripScriptSettingsBlock(String source) =>
    source.replaceAll(_settingsBlockPattern, '// settings:omitted\n');

/// Extracts the full `// settings:begin` .. `// settings:end` block if present.
String? extractScriptSettingsBlock(String source) =>
    _settingsBlockPattern.firstMatch(source)?.group(0);

/// Copies a user's `// settings:begin` .. `// settings:end` block (or legacy
/// pre-marker Hide agent IDs / Replace client metadata settings) into a newer
/// template so updates never overwrite the user's private key or switches.
String preserveScriptSettingsOnUpdate({
  required String currentSource,
  required String updatedTemplate,
}) {
  final currentBlock = extractScriptSettingsBlock(currentSource);
  if (currentBlock != null && _settingsBlockPattern.hasMatch(updatedTemplate)) {
    return updatedTemplate.replaceFirst(_settingsBlockPattern, currentBlock);
  }
  final agentSettings = parseHideAgentIdsSettings(currentSource);
  if (agentSettings != null &&
      parseHideAgentIdsSettings(updatedTemplate) != null) {
    return applyHideAgentIdsSettings(updatedTemplate, agentSettings);
  }
  final metadataSettings = parseClientMetadataSettings(currentSource);
  if (metadataSettings != null &&
      parseClientMetadataSettings(updatedTemplate) != null) {
    return applyClientMetadataSettings(updatedTemplate, metadataSettings);
  }
  return updatedTemplate;
}

/// Generates a random 32-character printable ASCII key (unambiguous URL-safe
/// letters, digits, and safe symbols) using a cryptographically secure source.
String generatePrivateAgentIdKey({int length = 32, Random? random}) {
  const alphabet =
      'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%^&*-_=+';
  final rng = random ?? Random.secure();
  return List.generate(
    length,
    (_) => alphabet[rng.nextInt(alphabet.length)],
  ).join();
}

/// Returns true if [source] still contains the public example placeholder key
/// for Hide agent IDs.
bool usesPublicAgentIdPlaceholder(String source) {
  final settings = parseHideAgentIdsSettings(source);
  if (settings == null) return false;
  return settings.key == builtInAgentIdPlaceholderKey;
}

/// Validates a Hide agent IDs secret key: 16 to 256 printable ASCII chars
/// (0x20..0x7e), no non-ASCII / Chinese characters, and not the public example.
enum AgentIdKeyValidation { valid, placeholder, invalidCharactersOrLength }

AgentIdKeyValidation validateAgentIdKey(String key) {
  if (key == builtInAgentIdPlaceholderKey) {
    return AgentIdKeyValidation.placeholder;
  }
  if (key.length < 16 || key.length > 256) {
    return AgentIdKeyValidation.invalidCharactersOrLength;
  }
  for (final code in key.codeUnits) {
    if (code < 0x20 || code > 0x7e) {
      return AgentIdKeyValidation.invalidCharactersOrLength;
    }
  }
  return AgentIdKeyValidation.valid;
}

final class HideAgentIdsSettings {
  const HideAgentIdsSettings({
    required this.key,
    required this.claudePromptId,
    required this.claudeDeviceId,
    required this.codexInstallationId,
  });

  final String key;
  final bool claudePromptId;
  final bool claudeDeviceId;
  final bool codexInstallationId;

  HideAgentIdsSettings copyWith({
    String? key,
    bool? claudePromptId,
    bool? claudeDeviceId,
    bool? codexInstallationId,
  }) => HideAgentIdsSettings(
    key: key ?? this.key,
    claudePromptId: claudePromptId ?? this.claudePromptId,
    claudeDeviceId: claudeDeviceId ?? this.claudeDeviceId,
    codexInstallationId: codexInstallationId ?? this.codexInstallationId,
  );
}

final _agentKeyLinePattern = RegExp(
  r'''^([ \t]*const\s+key\s*=\s*)("((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)')(\s*;?)''',
  multiLine: true,
);
final _boolPropPattern = {
  'claudePromptId': RegExp(
    r'([ \t]*claudePromptId\s*:\s*)(true|false)',
    multiLine: true,
  ),
  'claudeDeviceId': RegExp(
    r'([ \t]*claudeDeviceId\s*:\s*)(true|false)',
    multiLine: true,
  ),
  'codexInstallationId': RegExp(
    r'([ \t]*codexInstallationId\s*:\s*)(true|false)',
    multiLine: true,
  ),
};

HideAgentIdsSettings? parseHideAgentIdsSettings(String source) {
  final keyMatch = _agentKeyLinePattern.firstMatch(source);
  final promptMatch = _boolPropPattern['claudePromptId']!.firstMatch(source);
  final deviceMatch = _boolPropPattern['claudeDeviceId']!.firstMatch(source);
  final codexMatch = _boolPropPattern['codexInstallationId']!.firstMatch(
    source,
  );
  if (keyMatch == null ||
      promptMatch == null ||
      deviceMatch == null ||
      codexMatch == null) {
    return null;
  }
  final rawLiteral = keyMatch.group(2)!;
  final decodedKey = _decodeJsStringLiteral(rawLiteral);
  if (decodedKey == null) return null;
  return HideAgentIdsSettings(
    key: decodedKey,
    claudePromptId: promptMatch.group(2) == 'true',
    claudeDeviceId: deviceMatch.group(2) == 'true',
    codexInstallationId: codexMatch.group(2) == 'true',
  );
}

String applyHideAgentIdsSettings(String source, HideAgentIdsSettings settings) {
  var updated = source.replaceFirstMapped(
    _agentKeyLinePattern,
    (match) => '${match.group(1)}${jsonEncode(settings.key)}${match.group(5)}',
  );
  updated = updated.replaceFirstMapped(
    _boolPropPattern['claudePromptId']!,
    (match) => '${match.group(1)}${settings.claudePromptId}',
  );
  updated = updated.replaceFirstMapped(
    _boolPropPattern['claudeDeviceId']!,
    (match) => '${match.group(1)}${settings.claudeDeviceId}',
  );
  updated = updated.replaceFirstMapped(
    _boolPropPattern['codexInstallationId']!,
    (match) => '${match.group(1)}${settings.codexInstallationId}',
  );
  return updated;
}

/// Replaces the `const key = "..."` secret value with `••••` for read-only
/// code display and template comparison unless revealed.
String maskAgentIdKeyInCode(String source) {
  final settings = parseHideAgentIdsSettings(source);
  if (settings == null || settings.key == builtInAgentIdPlaceholderKey) {
    return source;
  }
  return source.replaceFirstMapped(
    _agentKeyLinePattern,
    (match) => '${match.group(1)}"••••••••"${match.group(5)}',
  );
}

final class ClientMetadataSettings {
  const ClientMetadataSettings({
    required this.version,
    required this.installId,
    required this.userAgent,
  });

  /// Null means "Leave unchanged" (`null` in JS).
  final String? version;
  final String? installId;
  final String? userAgent;

  ClientMetadataSettings copyWith({
    String? Function()? version,
    String? Function()? installId,
    String? Function()? userAgent,
  }) => ClientMetadataSettings(
    version: version != null ? version() : this.version,
    installId: installId != null ? installId() : this.installId,
    userAgent: userAgent != null ? userAgent() : this.userAgent,
  );
}

final _metadataBlockPattern = RegExp(
  r'const\s+replacement\s*=\s*\{([\s\S]*?)\}\s*;',
  multiLine: true,
);

RegExp _nullableFieldPattern(String name) => RegExp(
  '([ \\t]*$name\\s*:\\s*)(null|"(?:\\\\.|[^"\\\\])*"|\'(?:\\\\.|[^\'\\\\])*\')',
  multiLine: true,
);

ClientMetadataSettings? parseClientMetadataSettings(String source) {
  final block = _metadataBlockPattern.firstMatch(source)?.group(1);
  if (block == null) return null;
  final versionMatch = _nullableFieldPattern('version').firstMatch(block);
  final installMatch = _nullableFieldPattern('installId').firstMatch(block);
  final uaMatch = _nullableFieldPattern('userAgent').firstMatch(block);
  if (versionMatch == null || installMatch == null || uaMatch == null) {
    return null;
  }
  String? parseValue(String literal) =>
      literal == 'null' ? null : _decodeJsStringLiteral(literal);
  return ClientMetadataSettings(
    version: parseValue(versionMatch.group(2)!),
    installId: parseValue(installMatch.group(2)!),
    userAgent: parseValue(uaMatch.group(2)!),
  );
}

String applyClientMetadataSettings(
  String source,
  ClientMetadataSettings settings,
) {
  String encode(String? value) => value == null ? 'null' : jsonEncode(value);
  return source.replaceFirstMapped(_metadataBlockPattern, (blockMatch) {
    var inner = blockMatch.group(1)!;
    inner = inner.replaceFirstMapped(
      _nullableFieldPattern('version'),
      (m) => '${m.group(1)}${encode(settings.version)}',
    );
    inner = inner.replaceFirstMapped(
      _nullableFieldPattern('installId'),
      (m) => '${m.group(1)}${encode(settings.installId)}',
    );
    inner = inner.replaceFirstMapped(
      _nullableFieldPattern('userAgent'),
      (m) => '${m.group(1)}${encode(settings.userAgent)}',
    );
    return 'const replacement = {$inner};';
  });
}

String? _decodeJsStringLiteral(String literal) {
  if (literal.startsWith('"') && literal.endsWith('"')) {
    try {
      final decoded = jsonDecode(literal);
      return decoded is String ? decoded : null;
    } catch (_) {
      return null;
    }
  }
  if (literal.startsWith("'") && literal.endsWith("'")) {
    return literal
        .substring(1, literal.length - 1)
        .replaceAll(r"\'", "'")
        .replaceAll(r'\\', r'\');
  }
  return null;
}

/// Line entry for unified −/+ template comparison diffs (`scripts-design-7`).
enum UnifiedDiffKind { context, removed, added }

final class UnifiedDiffLine {
  const UnifiedDiffLine({
    required this.kind,
    required this.text,
    this.oldLine,
    this.newLine,
  });

  final UnifiedDiffKind kind;
  final String text;
  final int? oldLine;
  final int? newLine;
}

/// Computes a unified line-by-line diff between [before] and [after] using LCS
/// with line numbers for both sides.
List<UnifiedDiffLine> computeUnifiedDiffLines(String before, String after) {
  final oldLines = before.isEmpty ? const <String>[] : before.split('\n');
  final newLines = after.isEmpty ? const <String>[] : after.split('\n');
  final m = oldLines.length;
  final n = newLines.length;
  // Cap DP size for huge custom scripts by falling back to prefix/suffix diff.
  if (m * n > 250000) {
    return _fallbackUnifiedDiff(oldLines, newLines);
  }
  final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
  for (var i = m - 1; i >= 0; i--) {
    for (var j = n - 1; j >= 0; j--) {
      if (oldLines[i] == newLines[j]) {
        dp[i][j] = dp[i + 1][j + 1] + 1;
      } else {
        dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
      }
    }
  }
  final result = <UnifiedDiffLine>[];
  var i = 0;
  var j = 0;
  while (i < m && j < n) {
    if (oldLines[i] == newLines[j]) {
      result.add(
        UnifiedDiffLine(
          kind: UnifiedDiffKind.context,
          text: oldLines[i],
          oldLine: i + 1,
          newLine: j + 1,
        ),
      );
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      result.add(
        UnifiedDiffLine(
          kind: UnifiedDiffKind.removed,
          text: oldLines[i],
          oldLine: i + 1,
        ),
      );
      i++;
    } else {
      result.add(
        UnifiedDiffLine(
          kind: UnifiedDiffKind.added,
          text: newLines[j],
          newLine: j + 1,
        ),
      );
      j++;
    }
  }
  while (i < m) {
    result.add(
      UnifiedDiffLine(
        kind: UnifiedDiffKind.removed,
        text: oldLines[i],
        oldLine: i + 1,
      ),
    );
    i++;
  }
  while (j < n) {
    result.add(
      UnifiedDiffLine(
        kind: UnifiedDiffKind.added,
        text: newLines[j],
        newLine: j + 1,
      ),
    );
    j++;
  }
  return List.unmodifiable(result);
}

List<UnifiedDiffLine> _fallbackUnifiedDiff(
  List<String> oldLines,
  List<String> newLines,
) {
  var prefix = 0;
  final minLen = oldLines.length < newLines.length
      ? oldLines.length
      : newLines.length;
  while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < minLen - prefix &&
      oldLines[oldLines.length - 1 - suffix] ==
          newLines[newLines.length - 1 - suffix]) {
    suffix++;
  }
  final result = <UnifiedDiffLine>[];
  for (var i = 0; i < prefix; i++) {
    result.add(
      UnifiedDiffLine(
        kind: UnifiedDiffKind.context,
        text: oldLines[i],
        oldLine: i + 1,
        newLine: i + 1,
      ),
    );
  }
  for (var i = prefix; i < oldLines.length - suffix; i++) {
    result.add(
      UnifiedDiffLine(
        kind: UnifiedDiffKind.removed,
        text: oldLines[i],
        oldLine: i + 1,
      ),
    );
  }
  for (var j = prefix; j < newLines.length - suffix; j++) {
    result.add(
      UnifiedDiffLine(
        kind: UnifiedDiffKind.added,
        text: newLines[j],
        newLine: j + 1,
      ),
    );
  }
  for (var k = 0; k < suffix; k++) {
    final oldIdx = oldLines.length - suffix + k;
    final newIdx = newLines.length - suffix + k;
    result.add(
      UnifiedDiffLine(
        kind: UnifiedDiffKind.context,
        text: oldLines[oldIdx],
        oldLine: oldIdx + 1,
        newLine: newIdx + 1,
      ),
    );
  }
  return List.unmodifiable(result);
}
