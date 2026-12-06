import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/control_models.dart';
import '../../core/bootstrap/platform_runtime.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'claude_model_defaults.dart';
import 'control_failure_notice.dart';
import 'environment_editing.dart';
import 'launch_command.dart';
import 'openai_context_windows.dart';
import 'provider_account_editor.dart';
import 'workbench_controller.dart';

/// Minimum runtime version that exposes the Claude Code -> OpenAI Responses
/// translation path.
const String claudeResponsesMinRuntimeVersion = '0.1.40';

/// Opens the framed one-step setup sheet for running Claude Code against OpenAI
/// Responses (public OpenAI API, Responses-compatible services, or an opted-in
/// ChatGPT plan on a local/owner runtime).
Future<void> showClaudeOpenAIPresetSheet(
  BuildContext context, {
  required WorkbenchController controller,
  required AppCopy copy,
  String? initialAccountId,
  bool? localUnrecognizedPlatformOverride,
}) => showDialog<void>(
  context: context,
  builder: (_) => ClaudeOpenAIPresetDialog(
    controller: controller,
    copy: copy,
    initialAccountId: initialAccountId,
    localUnrecognizedPlatformOverride: localUnrecognizedPlatformOverride,
  ),
);

/// Builds the [EnvironmentDraftInput] created by the Claude Code -> OpenAI
/// Responses quick-setup preset. Exposed for deterministic testing.
EnvironmentDraftInput buildClaudeOpenAIPresetDraft({
  required String name,
  required UpstreamEndpoint endpoint,
  required ProviderAccount account,
  required Map<String, String> rowModels,
  required List<ProviderAccount> availableAccounts,
  required List<ProtocolPathCapability>? protocolPaths,
  required String identityNonce,
}) {
  final isChatGPT = isChatGPTPlanEndpoint(endpoint);
  final mappings = <EnvironmentModelMapping>[
    for (final row in claudeOpenAIPresetRows)
      for (final glob in row.globs)
        EnvironmentModelMapping(
          requestedModel: glob,
          upstreamModel: (rowModels[row.id] ?? '').trim(),
          match: EnvironmentModelMatch.glob,
        ),
  ];
  final modelPolicy = EnvironmentModelPolicy(
    revision: 1,
    mode: 'map',
    mappings: List.unmodifiable(mappings),
  );
  final endpoints = appendEnvironmentUpstreamEndpoint(
    endpoints: const [],
    upstreamEndpoint: endpoint,
    accountPolicy: fixedRouteAccountPolicy(account),
    availableAccounts: availableAccounts,
    clientProtocol: 'anthropic_messages',
    backendProtocol: 'openai_responses',
    wireProfileRef: isChatGPT ? 'follow-client' : 'vibermate',
    modelPolicy: modelPolicy,
    protocolPaths: protocolPaths,
    clientOrigin: Uri.parse('https://api.anthropic.com'),
    identityNonce: identityNonce,
  );
  final setEnv = <String, String>{
    'CLAUDE_CODE_ATTRIBUTION_HEADER': '0',
    'CLAUDE_STREAM_IDLE_TIMEOUT_MS': '1800000',
    'CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS': '180000',
  };
  final compactWindow = isChatGPT
      ? null
      : openAIAutoCompactWindow([
          rowModels['opus'] ?? '',
          rowModels['sonnet'] ?? '',
        ]);
  if (compactWindow != null) {
    setEnv['CLAUDE_CODE_AUTO_COMPACT_WINDOW'] = '$compactWindow';
  }
  return EnvironmentDraftInput(
    expectedDraftRevision: 0,
    name: name.trim(),
    state: 'active',
    clientEndpoints: endpoints,
    pluginBindings: const [],
    budgetPolicy: const EnvironmentBudgetPolicy(id: '', revision: 0),
    contentRecording: const EnvironmentContentRecordingPolicy(
      mode: 'full',
      retentionDays: 30,
    ),
    launchEnvironment: EnvironmentLaunchPolicy(
      setEnv: Map.unmodifiable(setEnv),
      deleteEnv: const [],
    ),
    policySet: const EnvironmentPolicySet(toolMode: 'observe'),
  );
}

/// Computes a non-colliding environment ID derived from [baseId].
String nextAvailablePresetEnvironmentId(
  String baseId,
  Iterable<EnvironmentRecord> existing,
) {
  final used = existing.map((item) => item.id).toSet();
  if (!used.contains(baseId)) return baseId;
  var suffix = 2;
  while (used.contains('$baseId-$suffix')) {
    suffix++;
  }
  return '$baseId-$suffix';
}

/// Reports whether [account] (given [endpoints] and [controller]) can open the
/// "Use with Claude Code" preset directly from the Accounts page.
bool accountSupportsClaudeCodePreset(
  ProviderAccount account, {
  required List<UpstreamEndpoint> endpoints,
  required WorkbenchController controller,
}) {
  if (!account.usable) return false;
  final linked = endpoints.where(
    (endpoint) =>
        endpoint.state == 'active' &&
        account.isLinkedTo(endpoint.id) &&
        endpoint.backendProtocols.contains('openai_responses'),
  );
  for (final endpoint in linked) {
    if (!isChatGPTPlanEndpoint(endpoint)) return true;
    if (account.allowTranslatedClients &&
        controller.canUseTranslatedChatGPTPreset &&
        _supportsChatGPTOptIn(controller.protocolPaths)) {
      return true;
    }
  }
  return false;
}

bool _supportsChatGPTOptIn(List<ProtocolPathCapability>? protocolPaths) =>
    protocolPaths?.any(
      (path) =>
          path.clientProtocol == 'anthropic_messages' &&
          path.backendProtocol == 'openai_responses' &&
          path.chatgptTarget == 'opt_in',
    ) ??
    false;

final class _PresetAccountCandidate {
  const _PresetAccountCandidate({
    required this.account,
    required this.endpoint,
    required this.isChatGPT,
    required this.selectable,
  });

  final ProviderAccount account;
  final UpstreamEndpoint endpoint;
  final bool isChatGPT;
  final bool selectable;
}

final class ClaudeOpenAIPresetDialog extends StatefulWidget {
  const ClaudeOpenAIPresetDialog({
    required this.controller,
    required this.copy,
    this.initialAccountId,
    this.localUnrecognizedPlatformOverride,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final String? initialAccountId;
  final bool? localUnrecognizedPlatformOverride;

  @override
  State<ClaudeOpenAIPresetDialog> createState() =>
      _ClaudeOpenAIPresetDialogState();
}

final class _ClaudeOpenAIPresetDialogState
    extends State<ClaudeOpenAIPresetDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _idController = TextEditingController();
  final _apiKeyController = TextEditingController();
  final Map<String, TextEditingController> _modelControllers = {
    for (final row in claudeOpenAIPresetRows) row.id: TextEditingController(),
  };

  String? _selectedAccountId;
  bool _nameEditedByUser = false;
  bool _idEditedByUser = false;
  bool _pasteKeyOpen = false;
  bool _savingKey = false;
  bool _chatGPTAck = false;
  bool _loadingModels = false;
  bool _modelsFailed = false;
  List<String>? _liveModels;
  Set<String> _missingRows = const <String>{};
  int _modelLoadGeneration = 0;
  bool _publishing = false;
  String? _publishedEnvironmentId;
  String? _localError;

  WorkbenchController get controller => widget.controller;
  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _syncInitialSelection(initial: true);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _idController.dispose();
    _apiKeyController.dispose();
    for (final field in _modelControllers.values) {
      field.dispose();
    }
    super.dispose();
  }

  List<_PresetAccountCandidate> _candidates() {
    final endpoints = controller.data?.endpoints ?? const <UpstreamEndpoint>[];
    final accounts = controller.data?.accounts ?? const <ProviderAccount>[];
    final chatGPTOptInSupported = _supportsChatGPTOptIn(
      controller.protocolPaths,
    );
    final result = <_PresetAccountCandidate>[];
    for (final account in accounts) {
      if (!account.usable) continue;
      final linkedEndpoints = endpoints
          .where(
            (endpoint) =>
                endpoint.state == 'active' &&
                account.isLinkedTo(endpoint.id) &&
                endpoint.backendProtocols.contains('openai_responses'),
          )
          .toList(growable: false);
      if (linkedEndpoints.isEmpty) continue;
      // Prefer a non-ChatGPT endpoint if an account is linked to multiple.
      final nonChatGPT = linkedEndpoints
          .where((endpoint) => !isChatGPTPlanEndpoint(endpoint))
          .firstOrNull;
      final endpoint = nonChatGPT ?? linkedEndpoints.first;
      final isChatGPT = isChatGPTPlanEndpoint(endpoint);
      final selectable =
          !isChatGPT ||
          (chatGPTOptInSupported &&
              account.allowTranslatedClients &&
              controller.canUseTranslatedChatGPTPreset);
      result.add(
        _PresetAccountCandidate(
          account: account,
          endpoint: endpoint,
          isChatGPT: isChatGPT,
          selectable: selectable,
        ),
      );
    }
    // Keep selectable OpenAI API accounts first, then opted-in ChatGPT, then
    // disabled ChatGPT accounts.
    result.sort((a, b) {
      if (a.selectable != b.selectable) return a.selectable ? -1 : 1;
      if (a.isChatGPT != b.isChatGPT) return a.isChatGPT ? 1 : -1;
      return a.account.displayName.toLowerCase().compareTo(
        b.account.displayName.toLowerCase(),
      );
    });
    return result;
  }

  _PresetAccountCandidate? _selectedCandidate(
    List<_PresetAccountCandidate> candidates,
  ) {
    if (_selectedAccountId == null) return null;
    return candidates
        .where(
          (candidate) =>
              candidate.selectable &&
              candidate.account.id == _selectedAccountId,
        )
        .firstOrNull;
  }

  void _syncInitialSelection({bool initial = false}) {
    final candidates = _candidates();
    _PresetAccountCandidate? chosen;
    if (widget.initialAccountId != null && initial) {
      chosen = candidates
          .where(
            (candidate) =>
                candidate.selectable &&
                candidate.account.id == widget.initialAccountId,
          )
          .firstOrNull;
    }
    chosen ??= _selectedCandidate(candidates);
    chosen ??= candidates
        .where((candidate) => candidate.selectable)
        .firstOrNull;
    _selectedAccountId = chosen?.account.id;
    _applyDefaultNameAndId(isChatGPT: chosen?.isChatGPT ?? false);
    if (chosen != null) {
      unawaited(_loadModelsFor(chosen));
    } else {
      _applyModelSelection(pickClaudePresetModelDefaults(null));
      _modelsFailed = false;
      _liveModels = null;
    }
  }

  void _applyDefaultNameAndId({required bool isChatGPT}) {
    final existing =
        controller.data?.environments ?? const <EnvironmentRecord>[];
    if (!_nameEditedByUser) {
      _nameController.text = isChatGPT
          ? 'Claude Code · ChatGPT'
          : 'Claude Code · OpenAI';
    }
    if (!_idEditedByUser) {
      _idController.text = nextAvailablePresetEnvironmentId(
        isChatGPT ? 'claude-chatgpt' : 'claude-openai',
        existing,
      );
    }
  }

  void _applyModelSelection(ClaudePresetModelSelection selection) {
    for (final row in claudeOpenAIPresetRows) {
      _modelControllers[row.id]!.text = selection.values[row.id] ?? '';
    }
    _missingRows = selection.missingRows;
  }

  Future<void> _loadModelsFor(_PresetAccountCandidate candidate) async {
    final generation = ++_modelLoadGeneration;
    setState(() {
      _loadingModels = true;
      _modelsFailed = false;
      _liveModels = null;
    });
    try {
      final catalog = await controller.upstreamModels(
        candidate.endpoint.id,
        accountId: candidate.account.id,
      );
      if (!mounted || generation != _modelLoadGeneration) return;
      final ids = catalog.models
          .map((model) => model.id)
          .toList(growable: false);
      final selection = pickClaudePresetModelDefaults(ids);
      setState(() {
        _loadingModels = false;
        _modelsFailed = false;
        _liveModels = ids;
        _applyModelSelection(selection);
      });
    } catch (_) {
      if (!mounted || generation != _modelLoadGeneration) return;
      final selection = pickClaudePresetModelDefaults(null);
      setState(() {
        _loadingModels = false;
        _modelsFailed = true;
        _liveModels = null;
        _applyModelSelection(selection);
      });
    }
  }

  Future<void> _savePastedApiKey() async {
    final secret = _apiKeyController.text.trim();
    if (secret.isEmpty) return;
    final endpoints = controller.data?.endpoints ?? const <UpstreamEndpoint>[];
    final openAI = endpoints
        .where(
          (endpoint) =>
              endpoint.id == 'target.openai.official' &&
              endpoint.state == 'active',
        )
        .firstOrNull;
    if (openAI == null) return;
    setState(() {
      _savingKey = true;
      _localError = null;
    });
    final created = await controller.createProviderAccount(
      endpoint: openAI,
      displayName: 'OpenAI API key',
      kind: 'bearer_token',
      secret: secret,
      headerPolicy: const ProviderAccountHeaderPolicy(),
      unlinked: false,
    );
    if (!mounted) return;
    if (created == null) {
      setState(() {
        _savingKey = false;
        _localError =
            controller.inventoryError ?? 'error.control_result_unknown';
      });
      return;
    }
    _apiKeyController.clear();
    setState(() {
      _savingKey = false;
      _pasteKeyOpen = false;
      _selectedAccountId = created.id;
      _chatGPTAck = false;
      _applyDefaultNameAndId(isChatGPT: false);
    });
    final candidate = _selectedCandidate(_candidates());
    if (candidate != null) {
      unawaited(_loadModelsFor(candidate));
    }
  }

  Future<void> _openOtherService() async {
    final beforeIds = (controller.data?.accounts ?? const <ProviderAccount>[])
        .map((account) => account.id)
        .toSet();
    await showProviderAccountEditor(
      context,
      controller: controller,
      copy: copy,
    );
    if (!mounted) return;
    final candidates = _candidates();
    final added = candidates
        .where(
          (candidate) =>
              candidate.selectable && !beforeIds.contains(candidate.account.id),
        )
        .firstOrNull;
    if (added != null) {
      setState(() {
        _selectedAccountId = added.account.id;
        _chatGPTAck = false;
        _applyDefaultNameAndId(isChatGPT: added.isChatGPT);
      });
      unawaited(_loadModelsFor(added));
    } else {
      setState(() {});
    }
  }

  bool _allModelsFilled() => claudeOpenAIPresetRows.every(
    (row) => _modelControllers[row.id]!.text.trim().isNotEmpty,
  );

  bool _showLocalUnrecognizedNote() {
    if (widget.localUnrecognizedPlatformOverride case final override?) {
      return override;
    }
    return controller.terminalManagement &&
        platformLocalUnrecognizedClaudePlatform();
  }

  Future<void> _createAndPublish(_PresetAccountCandidate candidate) async {
    if (!_formKey.currentState!.validate()) return;
    if (!_allModelsFilled()) return;
    if (candidate.isChatGPT && !_chatGPTAck) return;
    setState(() {
      _publishing = true;
      _localError = null;
    });
    final environmentId = _idController.text.trim();
    final rowModels = <String, String>{
      for (final row in claudeOpenAIPresetRows)
        row.id: _modelControllers[row.id]!.text.trim(),
    };
    final draft = buildClaudeOpenAIPresetDraft(
      name: _nameController.text,
      endpoint: candidate.endpoint,
      account: candidate.account,
      rowModels: rowModels,
      availableAccounts: controller.data?.accounts ?? const [],
      protocolPaths: controller.protocolPaths,
      identityNonce: controller.newEnvironmentChildIdentityNonce(),
    );
    final impact = await controller.reviewNewEnvironment(environmentId, draft);
    if (!mounted) return;
    if (impact == null) {
      setState(() {
        _publishing = false;
        _localError =
            controller.environmentError ?? 'error.control_result_unknown';
      });
      return;
    }
    final published = await controller.publishReviewedEnvironment();
    if (!mounted) return;
    if (published == null) {
      setState(() {
        _publishing = false;
        _localError =
            controller.environmentError ?? 'error.control_result_unknown';
      });
      return;
    }
    setState(() {
      _publishing = false;
      _publishedEnvironmentId = published.environment.id;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final candidates = _candidates();
        final selected = _selectedCandidate(candidates);
        final isChatGPT = selected?.isChatGPT ?? false;
        final supportsRuntime = controller.supportsClaudeOnResponses;
        final publishedId = _publishedEnvironmentId;

        if (!supportsRuntime) {
          final serverLabel = controller.runtimeServerURL.isNotEmpty
              ? controller.runtimeServerURL
              : copy('preset.claude_openai.this_computer');
          return AlertDialog(
            key: const Key('preset-claude-openai-dialog'),
            constraints: const BoxConstraints(
              maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
            ),
            insetPadding: ViberDialogInsets.inset,
            titlePadding: ViberDialogInsets.title,
            contentPadding: ViberDialogInsets.content,
            actionsPadding: ViberDialogInsets.actions,
            title: Text(copy('preset.claude_openai.title')),
            content: SizedBox(
              width: ViberMetrics.dialogStandardWidth,
              child: InlineNotice(
                key: const Key('preset-needs-runtime-notice'),
                message: copy.format('preset.claude_openai.needs_runtime', {
                  'version': claudeResponsesMinRuntimeVersion,
                  'server': serverLabel,
                }),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(copy('common.close')),
              ),
            ],
          );
        }

        if (publishedId != null) {
          final command = launchCommand(
            controller,
            'claude',
            routingSetId: publishedId,
          );
          final showPlatformNote = _showLocalUnrecognizedNote();
          return AlertDialog(
            key: const Key('preset-claude-openai-done'),
            constraints: const BoxConstraints(
              maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
            ),
            insetPadding: ViberDialogInsets.inset,
            titlePadding: ViberDialogInsets.title,
            contentPadding: ViberDialogInsets.content,
            actionsPadding: ViberDialogInsets.actions,
            title: Text(
              copy(
                isChatGPT
                    ? 'preset.claude_chatgpt.title'
                    : 'preset.claude_openai.title',
              ),
            ),
            content: SizedBox(
              width: ViberMetrics.dialogStandardWidth,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      copy('preset.claude_openai.ready'),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: ViberSpacing.md),
                    CommandBlock(
                      text: command,
                      textKey: const Key('preset-launch-command'),
                      copyKey: const Key('preset-copy-command'),
                      copyTooltip: copy('preset.claude_openai.copy'),
                      copiedLabel: copy('common.copied'),
                      copyFailedLabel: copy('common.copy_failed'),
                    ),
                    if (showPlatformNote) ...[
                      const SizedBox(height: ViberSpacing.md),
                      InlineNotice(
                        key: const Key('preset-unrecognized-note'),
                        message: copy('preset.claude_openai.unrecognized_note'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              FilledButton(
                key: const Key('preset-done-close'),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(copy('common.close')),
              ),
            ],
          );
        }

        final canSubmit =
            !_publishing &&
            !_loadingModels &&
            selected != null &&
            _allModelsFilled() &&
            (!isChatGPT || _chatGPTAck);

        final openAIEndpointAvailable = (controller.data?.endpoints ?? const [])
            .any(
              (endpoint) =>
                  endpoint.id == 'target.openai.official' &&
                  endpoint.state == 'active',
            );

        return AlertDialog(
          key: const Key('preset-claude-openai-dialog'),
          constraints: const BoxConstraints(
            maxWidth: ViberMetrics.dialogWideWidth + ViberSpacing.xl * 2,
          ),
          insetPadding: ViberDialogInsets.inset,
          titlePadding: ViberDialogInsets.title,
          contentPadding: ViberDialogInsets.content,
          actionsPadding: ViberDialogInsets.actions,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                copy(
                  isChatGPT
                      ? 'preset.claude_chatgpt.title'
                      : 'preset.claude_openai.title',
                ),
              ),
              const SizedBox(height: 4),
              Text(
                copy(
                  isChatGPT
                      ? 'preset.claude_chatgpt.subtitle'
                      : 'preset.claude_openai.subtitle',
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: ViberMetrics.dialogWideWidth,
            child: SingleChildScrollView(
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CompactFormSectionHeader(
                      title: copy('preset.claude_openai.account'),
                    ),
                    const SizedBox(height: 6),
                    if (candidates.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          copy('preset.claude_openai.account.empty'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.viberColors.textMuted),
                        ),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final candidate in candidates)
                            _PresetAccountTile(
                              candidate: candidate,
                              selected:
                                  selected?.account.id == candidate.account.id,
                              copy: copy,
                              onTap: candidate.selectable
                                  ? () {
                                      setState(() {
                                        _selectedAccountId =
                                            candidate.account.id;
                                        _chatGPTAck = false;
                                        _applyDefaultNameAndId(
                                          isChatGPT: candidate.isChatGPT,
                                        );
                                      });
                                      unawaited(_loadModelsFor(candidate));
                                    }
                                  : null,
                            ),
                        ],
                      ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (openAIEndpointAvailable)
                          OutlinedButton.icon(
                            key: const Key('preset-paste-api-key'),
                            onPressed: _publishing || _savingKey
                                ? null
                                : () => setState(
                                    () => _pasteKeyOpen = !_pasteKeyOpen,
                                  ),
                            icon: const Icon(Icons.key_outlined, size: 14),
                            label: Text(
                              copy('preset.claude_openai.account.paste'),
                            ),
                          ),
                        TextButton.icon(
                          key: const Key('preset-other-service'),
                          onPressed: _publishing || _savingKey
                              ? null
                              : () => unawaited(_openOtherService()),
                          icon: const Icon(Icons.add_circle_outline, size: 14),
                          label: Text(
                            copy('preset.claude_openai.account.other'),
                          ),
                        ),
                      ],
                    ),
                    if (_pasteKeyOpen) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: context.viberColors.panelRaised.withValues(
                            alpha: 0.45,
                          ),
                          border: Border.all(
                            color: context.viberColors.dividerSoft,
                          ),
                          borderRadius: ViberMetrics.controlRadius,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key('preset-api-key-input'),
                                controller: _apiKeyController,
                                obscureText: true,
                                autocorrect: false,
                                enableSuggestions: false,
                                decoration: InputDecoration(
                                  hintText: 'sk-...',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              key: const Key('preset-api-key-save'),
                              onPressed: _savingKey
                                  ? null
                                  : () => unawaited(_savePastedApiKey()),
                              child: Text(copy('common.save')),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (selected != null && !selected.isChatGPT) ...[
                      const SizedBox(height: 6),
                      Text(
                        copy('preset.claude_openai.account.billing'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.textMuted,
                        ),
                      ),
                    ],
                    if (isChatGPT) ...[
                      const SizedBox(height: 10),
                      Container(
                        key: const Key('preset-chatgpt-terms-box'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: context.viberColors.warning.withValues(
                            alpha: 0.08,
                          ),
                          border: Border.all(
                            color: context.viberColors.warning.withValues(
                              alpha: 0.45,
                            ),
                          ),
                          borderRadius: ViberMetrics.controlRadius,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              copy('preset.claude_chatgpt.terms'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 6),
                            CompactCheckboxOption(
                              key: const Key('preset-chatgpt-ack'),
                              label: copy('preset.claude_chatgpt.ack'),
                              detail: '',
                              value: _chatGPTAck,
                              onChanged: _publishing
                                  ? null
                                  : (value) =>
                                        setState(() => _chatGPTAck = value),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    CompactFormSectionHeader(
                      title: copy('preset.claude_openai.models'),
                    ),
                    const SizedBox(height: 6),
                    if (_loadingModels)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: CompactLoadingMessage(
                          label: copy('common.loading'),
                        ),
                      )
                    else ...[
                      if (_modelsFailed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InlineNotice(
                            key: const Key('preset-models-unchecked'),
                            message: copy(
                              'preset.claude_openai.model.unchecked',
                            ),
                          ),
                        ),
                      if (_missingRows.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InlineNotice(
                            key: const Key('preset-models-missing'),
                            message: copy('preset.claude_openai.model.missing'),
                          ),
                        ),
                      ResponsiveFormGrid(
                        maxColumns: 2,
                        children: [
                          for (final row in claudeOpenAIPresetRows)
                            _PresetModelRowField(
                              row: row,
                              controller: _modelControllers[row.id]!,
                              liveModels: _liveModels,
                              copy: copy,
                              enabled: !_publishing,
                              onChanged: () => setState(() {
                                if (_modelControllers[row.id]!.text
                                    .trim()
                                    .isNotEmpty) {
                                  _missingRows = _missingRows
                                      .where((id) => id != row.id)
                                      .toSet();
                                }
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        copy('preset.claude_openai.models.hint'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.textMuted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    CompactFormSectionHeader(
                      title: copy('environment.edit.identity'),
                    ),
                    const SizedBox(height: 6),
                    ResponsiveFormGrid(
                      maxColumns: 2,
                      children: [
                        CompactLabeledControl(
                          label: copy('preset.claude_openai.name'),
                          child: TextFormField(
                            key: const Key('preset-name-input'),
                            controller: _nameController,
                            enabled: !_publishing,
                            onChanged: (_) => _nameEditedByUser = true,
                            validator: (value) =>
                                (value == null || value.trim().isEmpty)
                                ? copy('environment.validation.name')
                                : null,
                          ),
                        ),
                        CompactLabeledControl(
                          label: copy('environment.field.id'),
                          child: TextFormField(
                            key: const Key('preset-id-input'),
                            controller: _idController,
                            enabled: !_publishing,
                            onChanged: (_) => _idEditedByUser = true,
                            validator: (value) {
                              final text = (value ?? '').trim();
                              if (text.isEmpty ||
                                  !RegExp(
                                    r'^[a-z0-9][a-z0-9._-]{0,63}$',
                                  ).hasMatch(text)) {
                                return copy('environment.validation.id');
                              }
                              final exists =
                                  (controller.data?.environments ?? const [])
                                      .any((env) => env.id == text);
                              if (exists) {
                                return copy('environment.validation.id');
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      copy('preset.claude_openai.differences'),
                      key: const Key('preset-differences-note'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.viberColors.textMuted,
                      ),
                    ),
                    if (_localError case final error?) ...[
                      const SizedBox(height: 10),
                      ControlFailureNotice(
                        message: error,
                        copy: copy,
                        diagnostic:
                            controller.environmentErrorDiagnostic ??
                            controller.inventoryErrorDiagnostic,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: _publishing ? null : () => Navigator.of(context).pop(),
              child: Text(copy('common.cancel')),
            ),
            FilledButton.icon(
              key: const Key('preset-create-publish'),
              onPressed: canSubmit
                  ? () => unawaited(_createAndPublish(selected))
                  : null,
              icon: _publishing
                  ? const SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    )
                  : const Icon(Icons.publish_outlined, size: 14),
              label: Text(copy('preset.claude_openai.create')),
            ),
          ],
        );
      },
    );
  }
}

final class _PresetAccountTile extends StatelessWidget {
  const _PresetAccountTile({
    required this.candidate,
    required this.selected,
    required this.copy,
    required this.onTap,
  });

  final _PresetAccountCandidate candidate;
  final bool selected;
  final AppCopy copy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final disabled = !candidate.selectable;
    return Container(
      key: Key('preset-account-${candidate.account.id}'),
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: selected
            ? colors.selection
            : disabled
            ? colors.panelRaised.withValues(alpha: 0.35)
            : colors.panel,
        border: Border.all(
          color: selected
              ? Theme.of(context).colorScheme.primary
              : colors.dividerSoft,
        ),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: ViberMetrics.controlRadius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  disabled
                      ? Icons.block_outlined
                      : selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 16,
                  color: disabled
                      ? colors.textFaint
                      : selected
                      ? Theme.of(context).colorScheme.primary
                      : colors.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          candidate.account.displayName,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: disabled ? colors.textFaint : null,
                                fontWeight: selected ? FontWeight.w600 : null,
                              ),
                        ),
                        Text(
                          candidate.endpoint.displayName,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.textMuted),
                        ),
                        if (candidate.isChatGPT && candidate.selectable)
                          StatusPill(
                            label: copy('preset.claude_chatgpt.badge'),
                            color: colors.warning,
                          ),
                      ],
                    ),
                    if (disabled && candidate.isChatGPT) ...[
                      const SizedBox(height: 3),
                      Text(
                        copy('preset.claude_openai.account.chatgpt'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _PresetModelRowField extends StatelessWidget {
  const _PresetModelRowField({
    required this.row,
    required this.controller,
    required this.liveModels,
    required this.copy,
    required this.enabled,
    required this.onChanged,
  });

  final ClaudeModelPresetRow row;
  final TextEditingController controller;
  final List<String>? liveModels;
  final AppCopy copy;
  final bool enabled;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final models = liveModels;
    if (models != null && models.isNotEmpty) {
      final current = controller.text.trim();
      final validCurrent = models.contains(current) ? current : null;
      return CompactLabeledControl(
        label: copy(row.labelKey),
        child: CompactSelectField<String>(
          key: Key('preset-model-select-${row.id}'),
          initialValue: validCurrent,
          isExpanded: true,
          placeholder: copy('preset.claude_openai.model.choose'),
          items: [
            for (final modelId in models)
              DropdownMenuItem(
                value: modelId,
                child: Text(modelId, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: enabled
              ? (value) {
                  if (value == null) return;
                  controller.text = value;
                  onChanged();
                }
              : null,
        ),
      );
    }
    return CompactLabeledControl(
      label: copy(row.labelKey),
      child: TextFormField(
        key: Key('preset-model-input-${row.id}'),
        controller: controller,
        enabled: enabled,
        onChanged: (_) => onChanged(),
        validator: (value) => (value == null || value.trim().isEmpty)
            ? copy('preset.claude_openai.model.choose')
            : null,
      ),
    );
  }
}
