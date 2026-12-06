import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/control_api.dart';
import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'code_library_view.dart';
import 'raw_evidence_diff.dart';
import 'script_settings_helper.dart';

typedef MessageTransformTestCallback =
    Future<MessageTransformTestResult> Function({
      required String wireProtocol,
      required TrafficTransformPolicy policy,
      MessageTransformTestSample? sample,
    });

typedef CapturedMessageTransformSamplePicker =
    Future<CapturedMessageTransformSample?> Function();

typedef CodeLibraryLoader = Future<CodeLibraryCatalog> Function();

typedef BuiltInTransformPublisher =
    Future<CodeLibraryTransformRevision?> Function(
      String collectionId,
      BuiltInTransformStarter starter,
    );

/// Selects the ordered, immutable Transform revisions frozen by one protocol.
final class MessageTransformPipelineButton extends StatelessWidget {
  const MessageTransformPipelineButton({
    required this.plan,
    required this.copy,
    required this.enabled,
    required this.loadLibrary,
    required this.onChanged,
    this.publishStarter,
    this.onOpenScripts,
    super.key,
  });

  final EnvironmentProtocolPlan plan;
  final AppCopy copy;
  final bool enabled;
  final CodeLibraryLoader loadLibrary;
  final ValueChanged<List<CodeLibraryTransformRevision>> onChanged;
  final BuiltInTransformPublisher? publishStarter;
  final VoidCallback? onOpenScripts;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: context.viberColors.panelRaised.withValues(alpha: 0.34),
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
      child: CompactLabeledControl(
        label: copy('environment.transform.label'),
        help: copy('environment.transform.detail'),
        copy: copy,
        child: SizedBox(
          width: double.infinity,
          height: ViberMetrics.controlHeight,
          child: OutlinedButton.icon(
            key: Key('environment-transform-${plan.id}'),
            onPressed: enabled ? () => unawaited(_edit(context)) : null,
            icon: const Icon(Icons.data_object_rounded, size: 14),
            label: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _summary(copy, plan.transforms),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 9),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    final selection = await showDialog<List<CodeLibraryTransformRevision>>(
      context: context,
      barrierDismissible: true,
      builder: (context) => MessageTransformPipelineDialog(
        planId: plan.id,
        wireProtocol: plan.clientProtocol,
        initial: plan.transforms,
        copy: copy,
        loadLibrary: loadLibrary,
        publishStarter: publishStarter,
        onOpenScripts: onOpenScripts,
      ),
    );
    if (selection != null) onChanged(selection);
  }

  static String _summary(
    AppCopy copy,
    List<CodeLibraryTransformRevision> transforms,
  ) {
    if (transforms.isEmpty) return copy('environment.transform.summary.off');
    if (transforms.length == 1) {
      final transform = transforms.single;
      return copy.format('environment.transform.pipeline.item', {
        'name': transform.displayName,
        'revision': transform.revision,
      });
    }
    return copy.format('environment.transform.pipeline.count', {
      'count': transforms.length,
    });
  }
}

final class MessageTransformPipelineDialog extends StatefulWidget {
  const MessageTransformPipelineDialog({
    required this.planId,
    required this.initial,
    required this.copy,
    required this.loadLibrary,
    this.wireProtocol = 'anthropic_messages',
    this.publishStarter,
    this.onOpenScripts,
    super.key,
  });

  final String planId;
  final String wireProtocol;
  final List<CodeLibraryTransformRevision> initial;
  final AppCopy copy;
  final CodeLibraryLoader loadLibrary;
  final BuiltInTransformPublisher? publishStarter;
  final VoidCallback? onOpenScripts;

  @override
  State<MessageTransformPipelineDialog> createState() =>
      _MessageTransformPipelineDialogState();
}

final class _MessageTransformPipelineDialogState
    extends State<MessageTransformPipelineDialog> {
  late final List<CodeLibraryTransformRevision> _selected;
  CodeLibraryCatalog? _catalog;
  bool _loading = true;
  bool _failed = false;
  String? _publishingKey;
  String? _publishError;

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _selected = List.of(widget.initial);
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final catalog = await widget.loadLibrary();
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final width = math.max(280.0, math.min(640.0, viewport.width - 48));
    final height = math.max(420.0, math.min(580.0, viewport.height - 48));
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        key: Key('environment-transform-pipeline-dialog-${widget.planId}'),
        width: width,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
              child: Row(
                children: [
                  Icon(
                    Icons.data_object_rounded,
                    size: 19,
                    color: context.viberColors.route,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      copy('environment.transform.pipeline.title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: copy('common.dismiss'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(child: _content(context)),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(copy('common.cancel')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: Key(
                      'environment-transform-pipeline-save-${widget.planId}',
                    ),
                    onPressed: () => Navigator.of(context).pop(
                      List<CodeLibraryTransformRevision>.unmodifiable(
                        _selected,
                      ),
                    ),
                    child: Text(copy('common.save')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    if (_loading) return const Center(child: CompactProgressIndicator());
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(copy('environment.transform.pipeline.load_failed')),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => unawaited(_load()),
              child: Text(copy('common.retry')),
            ),
          ],
        ),
      );
    }
    final selectedIds = _selected.map((item) => item.id).toSet();
    final available = _catalog!.transforms
        .where((candidate) => !selectedIds.contains(candidate.id))
        .toList(growable: false);
    final latestById = {for (final item in _catalog!.transforms) item.id: item};
    final showStarters =
        _catalog!.transforms.isEmpty && widget.publishStarter != null;
    final starters = showStarters
        ? builtInTransformStarters(copy, wireProtocol: widget.wireProtocol)
        : const <BuiltInTransformStarter>[];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(
          copy('environment.transform.pipeline.selected'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        if (_selected.isEmpty)
          _empty(context, copy('environment.transform.pipeline.empty'))
        else
          for (final (index, transform) in _selected.indexed)
            _selectedRow(
              context,
              index,
              transform,
              latest: latestById[transform.id],
            ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                copy('environment.transform.pipeline.available'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (widget.onOpenScripts != null)
              TextButton.icon(
                key: const Key('environment-transform-pipeline-open-scripts'),
                onPressed: _publishingKey != null
                    ? null
                    : () {
                        Navigator.of(context).pop();
                        widget.onOpenScripts!();
                      },
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: Text(
                  copy('environment.transform.pipeline.open_scripts'),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (available.isEmpty)
          _empty(context, copy('environment.transform.pipeline.none_available'))
        else
          for (final transform in available) _availableRow(context, transform),
        if (_publishError case final error?) ...[
          const SizedBox(height: 8),
          InlineNotice(message: error, error: true),
        ],
        if (starters.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            copy('environment.transform.pipeline.builtin'),
            key: const Key('environment-transform-pipeline-builtin-section'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          for (final starter in starters) _starterRow(context, starter),
        ],
      ],
    );
  }

  Future<void> _publishStarter(BuiltInTransformStarter starter) async {
    final publisher = widget.publishStarter;
    final catalog = _catalog;
    if (publisher == null || catalog == null || _publishingKey != null) return;
    final collectionId = catalog.collections.isNotEmpty
        ? catalog.collections.first.id
        : 'collection.default';
    setState(() {
      _publishingKey = starter.key;
      _publishError = null;
    });
    try {
      final created = await publisher(collectionId, starter);
      if (!mounted) return;
      if (created == null) {
        setState(() {
          _publishingKey = null;
          _publishError = copy('environment.transform.pipeline.load_failed');
        });
        return;
      }
      final refreshed = await widget.loadLibrary();
      if (!mounted) return;
      setState(() {
        _catalog = refreshed;
        if (!_selected.contains(created)) _selected.add(created);
        _publishingKey = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _publishingKey = null;
        _publishError = copy('environment.transform.pipeline.load_failed');
      });
    }
  }

  Widget _starterRow(BuildContext context, BuiltInTransformStarter starter) {
    final busy = _publishingKey == starter.key;
    return Container(
      key: Key('environment-transform-pipeline-starter-${starter.key}'),
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
      decoration: BoxDecoration(
        border: Border.all(color: context.viberColors.divider),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  starter.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  starter.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: Key(
              'environment-transform-pipeline-starter-add-${starter.key}',
            ),
            onPressed: _publishingKey != null
                ? null
                : () => unawaited(_publishStarter(starter)),
            child: busy
                ? const SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  )
                : Text(copy('common.add')),
          ),
        ],
      ),
    );
  }

  Widget _selectedRow(
    BuildContext context,
    int index,
    CodeLibraryTransformRevision transform, {
    CodeLibraryTransformRevision? latest,
  }) {
    final newer = latest != null && latest.revision > transform.revision
        ? latest
        : null;
    return Container(
      key: Key(
        'environment-transform-pipeline-selected-${transform.id}-${transform.revision}',
      ),
      margin: const EdgeInsets.only(bottom: 5),
      decoration: BoxDecoration(
        border: Border.all(color: context.viberColors.divider),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Center(
              child: Text(
                '${index + 1}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: context.viberColors.route,
                ),
              ),
            ),
          ),
          Expanded(
            child: _transformLabel(
              context,
              transform,
              newerRevision: newer?.revision,
            ),
          ),
          if (newer != null)
            TextButton(
              key: Key('environment-transform-pipeline-update-${transform.id}'),
              onPressed: () => setState(() => _selected[index] = newer),
              child: Text(copy('environment.transform.pipeline.update')),
            ),
          _iconButton(
            key: Key(
              'environment-transform-pipeline-up-${transform.id}-${transform.revision}',
            ),
            tooltip: copy('environment.transform.pipeline.move_up'),
            icon: Icons.arrow_upward_rounded,
            onPressed: index == 0
                ? null
                : () => setState(() {
                    final item = _selected.removeAt(index);
                    _selected.insert(index - 1, item);
                  }),
          ),
          _iconButton(
            key: Key(
              'environment-transform-pipeline-down-${transform.id}-${transform.revision}',
            ),
            tooltip: copy('environment.transform.pipeline.move_down'),
            icon: Icons.arrow_downward_rounded,
            onPressed: index == _selected.length - 1
                ? null
                : () => setState(() {
                    final item = _selected.removeAt(index);
                    _selected.insert(index + 1, item);
                  }),
          ),
          _iconButton(
            key: Key(
              'environment-transform-pipeline-remove-${transform.id}-${transform.revision}',
            ),
            tooltip: copy('common.remove'),
            icon: Icons.close_rounded,
            onPressed: () => setState(() => _selected.removeAt(index)),
          ),
        ],
      ),
    );
  }

  Widget _availableRow(
    BuildContext context,
    CodeLibraryTransformRevision transform,
  ) => Container(
    margin: const EdgeInsets.only(bottom: 5),
    decoration: BoxDecoration(
      color: context.viberColors.panelRaised.withValues(alpha: 0.34),
      borderRadius: ViberMetrics.controlRadius,
    ),
    child: Row(
      children: [
        const SizedBox(width: 9),
        Expanded(child: _transformLabel(context, transform)),
        _iconButton(
          key: Key(
            'environment-transform-pipeline-add-${transform.id}-${transform.revision}',
          ),
          tooltip: copy('common.add'),
          icon: Icons.add_rounded,
          onPressed: () => setState(() => _selected.add(transform)),
        ),
      ],
    ),
  );

  String? _collectionDisplayName(String collectionId) {
    final collections = _catalog?.collections ?? const [];
    if (collections.length <= 1) return null;
    return collections
        .where((item) => item.id == collectionId)
        .firstOrNull
        ?.displayName;
  }

  Widget _transformLabel(
    BuildContext context,
    CodeLibraryTransformRevision transform, {
    int? newerRevision,
  }) {
    final colors = context.viberColors;
    final collectionName = _collectionDisplayName(transform.collectionId);
    final versionText = newerRevision != null
        ? copy.format('environment.transform.pipeline.outdated', {
            'old': transform.revision,
            'latest': newerRevision,
          })
        : copy.format('common.revision.short', {
            'revision': transform.revision,
          });
    final secondLine = collectionName != null
        ? '$collectionName · $versionText'
        : versionText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Tooltip(
        message: transform.collectionId,
        waitDuration: const Duration(milliseconds: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(transform.displayName, overflow: TextOverflow.ellipsis),
            Text(
              secondLine,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: newerRevision != null
                    ? colors.warning
                    : colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _empty(BuildContext context, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    color: context.viberColors.panelRaised.withValues(alpha: 0.34),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted),
    ),
  );

  Widget _iconButton({
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => SizedBox(
    width: 32,
    height: 32,
    child: IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      iconSize: 16,
      icon: Icon(icon),
    ),
  );
}

/// One bounded editor for the request and response halves of a single Turn.
final class MessageTransformEditorDialog extends StatefulWidget {
  const MessageTransformEditorDialog({
    required this.planId,
    required this.displayName,
    required this.wireProtocol,
    required this.initial,
    required this.copy,
    required this.testTransform,
    this.initialSample,
    this.baseRevision,
    this.onTestWireProtocolChanged,
    this.sampleForWireProtocol,
    this.starterPolicyForProtocol,
    this.pickCapturedSample,
    this.initialSampleExchangeId,
    this.initialSampleLabel,
    this.formatCapturedSample,
    this.primaryActionLabel,
    this.headerDetail,
    this.editableName = false,
    this.collections = const [],
    this.initialCollectionId,
    this.onDraftMetadata,
    super.key,
  });

  final String planId;
  final String displayName;
  final String wireProtocol;
  final TrafficTransformPolicy initial;
  final AppCopy copy;
  final MessageTransformTestCallback testTransform;
  final MessageTransformTestSample? initialSample;
  final int? baseRevision;
  final ValueChanged<String>? onTestWireProtocolChanged;
  final MessageTransformTestSample Function(String wireProtocol)?
  sampleForWireProtocol;
  final TrafficTransformPolicy Function(String wireProtocol)?
  starterPolicyForProtocol;
  final CapturedMessageTransformSamplePicker? pickCapturedSample;
  final String? initialSampleExchangeId;
  final String? initialSampleLabel;
  final String Function(CapturedMessageTransformSample)? formatCapturedSample;
  final String? primaryActionLabel;
  final String? headerDetail;
  final bool editableName;
  final List<CodeLibraryCollection> collections;
  final String? initialCollectionId;
  final void Function(String displayName, String collectionId)? onDraftMetadata;

  @override
  State<MessageTransformEditorDialog> createState() =>
      _MessageTransformEditorDialogState();
}

final class _MessageTransformEditorDialogState
    extends State<MessageTransformEditorDialog> {
  int _stageIndex = 0;
  late final JavaScriptEditingController _request;
  late final JavaScriptEditingController _response;
  late final TextEditingController _nameController;
  late String _collectionId;
  late String _wireProtocol;
  late MessageTransformTestSample? _sample;
  late String? _sampleExchangeId;
  late String? _sampleLabel;
  final Map<String, MessageTransformTestSample?> _samplesByProtocol = {};
  final Map<String, String?> _sampleExchangeIdsByProtocol = {};
  final Map<String, String?> _sampleLabelsByProtocol = {};
  MessageTransformTestResult? _result;
  String? _testFailureMessage;
  bool _testing = false;
  bool _allowClose = false;
  bool _syncingForm = false;
  bool _showSecretKey = false;
  String? _error;
  late (String, String) _lastSource;
  late TrafficTransformPolicy _baselinePolicy;
  int _editRevision = 0;

  // Settings form state (synced bidirectionally with `_request.text`).
  HideAgentIdsSettings? _agentIdSettings;
  ClientMetadataSettings? _clientMetadataSettings;
  late final TextEditingController _agentKeyController;
  late final TextEditingController _metaVersionController;
  late final TextEditingController _metaInstallIdController;
  late final TextEditingController _metaUserAgentController;

  bool get _dirty =>
      _request.text != _baselinePolicy.requestJavaScript ||
      _response.text != _baselinePolicy.responseJavaScript;

  String get _effectiveDisplayName {
    if (widget.editableName) {
      final trimmed = _nameController.text.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return widget.displayName;
  }

  String? get _agentKeyBlockNotice {
    final settings = _agentIdSettings;
    if (settings == null) return null;
    return switch (validateAgentIdKey(settings.key)) {
      AgentIdKeyValidation.valid => null,
      AgentIdKeyValidation.placeholder => copy(
        'code_library.settings.secret_key.placeholder_notice',
      ),
      AgentIdKeyValidation.invalidCharactersOrLength => copy(
        'code_library.settings.secret_key.validation',
      ),
    };
  }

  bool get _canSave {
    if (_testing) return false;
    if (_agentKeyBlockNotice != null) return false;
    if (widget.editableName && _nameController.text.trim().isEmpty) {
      return false;
    }
    return true;
  }

  void _syncSettingsFromSource() {
    _agentIdSettings = parseHideAgentIdsSettings(_request.text);
    if (_agentIdSettings case final s?) {
      if (_agentKeyController.text != s.key) {
        _agentKeyController.text = s.key;
      }
    }
    _clientMetadataSettings = parseClientMetadataSettings(_request.text);
    if (_clientMetadataSettings case final m?) {
      if (m.version != null && _metaVersionController.text != m.version) {
        _metaVersionController.text = m.version!;
      }
      if (m.installId != null && _metaInstallIdController.text != m.installId) {
        _metaInstallIdController.text = m.installId!;
      }
      if (m.userAgent != null && _metaUserAgentController.text != m.userAgent) {
        _metaUserAgentController.text = m.userAgent!;
      }
    }
  }

  void _writeRequestSource(String next) {
    if (next == _request.text) return;
    _syncingForm = true;
    _request.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(
        offset: math.min(
          _request.selection.baseOffset.clamp(0, next.length),
          next.length,
        ),
      ),
    );
    _syncingForm = false;
  }

  void _updateAgentIdSettings(HideAgentIdsSettings next) {
    setState(() {
      _agentIdSettings = next;
    });
    _writeRequestSource(applyHideAgentIdsSettings(_request.text, next));
  }

  void _updateClientMetadataSettings(ClientMetadataSettings next) {
    setState(() {
      _clientMetadataSettings = next;
    });
    _writeRequestSource(applyClientMetadataSettings(_request.text, next));
  }

  void _sourceChanged() {
    final source = (_request.text, _response.text);
    if (source == _lastSource) return;
    setState(() {
      _lastSource = source;
      _editRevision++;
      _result = null;
      _testFailureMessage = null;
      _error = null;
      if (!_syncingForm) {
        _syncSettingsFromSource();
      }
    });
  }

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _baselinePolicy = widget.initial;
    _request = JavaScriptEditingController(
      text: widget.initial.requestJavaScript,
    );
    _response = JavaScriptEditingController(
      text: widget.initial.responseJavaScript,
    );
    _nameController = TextEditingController(text: widget.displayName)
      ..addListener(() => setState(() {}));
    _collectionId =
        widget.initialCollectionId ??
        widget.collections.firstOrNull?.id ??
        'collection.default';
    _wireProtocol = widget.wireProtocol;
    _sample = _withDefaultRuntime(
      widget.initialSample ?? MessageTransformTestSample.example(_wireProtocol),
    );
    _sampleExchangeId = widget.initialSampleExchangeId;
    _sampleLabel = widget.initialSampleLabel;
    _samplesByProtocol[_wireProtocol] = _sample;
    _sampleExchangeIdsByProtocol[_wireProtocol] = _sampleExchangeId;
    _sampleLabelsByProtocol[_wireProtocol] = _sampleLabel;
    _lastSource = (_request.text, _response.text);
    _agentKeyController = TextEditingController();
    _metaVersionController = TextEditingController();
    _metaInstallIdController = TextEditingController();
    _metaUserAgentController = TextEditingController();
    _syncSettingsFromSource();
    _request.addListener(_sourceChanged);
    _response.addListener(_sourceChanged);
  }

  @override
  void dispose() {
    _request.dispose();
    _response.dispose();
    _nameController.dispose();
    _agentKeyController.dispose();
    _metaVersionController.dispose();
    _metaInstallIdController.dispose();
    _metaUserAgentController.dispose();
    super.dispose();
  }

  Future<void> _requestClose() async {
    if (_dirty) {
      await _handlePopInvoked(false);
    } else {
      await Navigator.of(context).maybePop();
    }
  }

  Future<void> _handlePopInvoked(bool didPop) async {
    if (didPop || !_dirty) return;
    final discard = await confirmDiscardChanges(
      context,
      copy: copy,
      name: _effectiveDisplayName,
    );
    if (discard && mounted) {
      setState(() => _allowClose = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final subtitle =
        widget.headerDetail ??
        '${widget.baseRevision == null ? copy('environment.transform.draft.new') : copy.format('environment.transform.draft.revision', {'revision': widget.baseRevision!})} · ${_protocolLabel(copy, _wireProtocol)}';
    final keyNotice = _agentKeyBlockNotice;
    return PopScope(
      canPop: _allowClose || !_dirty,
      onPopInvokedWithResult: (didPop, _) =>
          unawaited(_handlePopInvoked(didPop)),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              unawaited(_requestClose()),
        },
        child: Focus(
          autofocus: true,
          child: KeyedSubtree(
            key: const Key('message-transform-editor-page'),
            child: ScriptEditorFrame(
              key: Key('environment-transform-dialog-${widget.planId}'),
              icon: Icons.data_object_rounded,
              title: _headerTitle(context),
              subtitle: subtitle,
              closeKey: Key('environment-transform-close-${widget.planId}'),
              closeTooltip: copy('common.dismiss'),
              onClose: () => unawaited(_requestClose()),
              scopeStrip: _scope(context),
              errorBanner: _error != null
                  ? InlineNotice(
                      key: Key('environment-transform-error-${widget.planId}'),
                      message: _error!,
                      error: true,
                    )
                  : null,
              footerNotice: keyNotice != null
                  ? InlineNotice(
                      key: const Key('environment-transform-key-notice'),
                      message: keyNotice,
                      error: true,
                    )
                  : null,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: CompactSegmentedControl<int>(
                          expanded: true,
                          selected: _stageIndex,
                          segments: [
                            CompactSegment(
                              value: 0,
                              key: Key(
                                'environment-transform-tab-request-${widget.planId}',
                              ),
                              label: copy('environment.transform.request'),
                            ),
                            CompactSegment(
                              value: 1,
                              key: Key(
                                'environment-transform-tab-response-${widget.planId}',
                              ),
                              label: copy('environment.transform.response'),
                            ),
                          ],
                          onSelected: (value) =>
                              setState(() => _stageIndex = value),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: IndexedStack(
                      index: _stageIndex,
                      children: [
                        _ScriptPane(
                          planId: widget.planId,
                          stage: 'request',
                          controller: _request,
                          copy: copy,
                          settingsForm: _buildSettingsForm(context),
                          suggestions: const [
                            'request.body',
                            'request.headers["x-name"]',
                            'context.value',
                            'runtime.user.homeDirectory',
                            'runtime.user.name',
                            'runtime.workspace.root',
                            'runtime.block("reason-code")',
                            'JSON.parse(request.body)',
                          ],
                        ),
                        _ScriptPane(
                          planId: widget.planId,
                          stage: 'response',
                          controller: _response,
                          copy: copy,
                          suggestions: const [
                            'response.body',
                            'response.headers["x-name"]',
                            'context.value',
                            'runtime.turn.startedAt',
                            'runtime.device.timeZone',
                            'runtime.annotations.create("kind", "text")',
                            'runtime.block("reason-code")',
                            'JSON.parse(response.body)',
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_result != null || _testFailureMessage != null)
                    _ResultPanel(
                      planId: widget.planId,
                      result: _result,
                      failureMessage: _testFailureMessage,
                      copy: copy,
                    ),
                ],
              ),
              cancelButton: TextButton(
                onPressed: _testing ? null : () => unawaited(_requestClose()),
                child: Text(copy('common.cancel')),
              ),
              testControls: [
                if (widget.onTestWireProtocolChanged != null)
                  _TestProtocolMenu(
                    planId: widget.planId,
                    value: _wireProtocol,
                    copy: copy,
                    enabled: !_testing,
                    onChanged: _selectTestWireProtocol,
                  ),
                OutlinedButton.icon(
                  key: Key('environment-transform-test-${widget.planId}'),
                  onPressed: _testing ? null : () => unawaited(_runTest()),
                  icon: _testing
                      ? const CompactProgressIndicator()
                      : const Icon(Icons.play_arrow_rounded, size: 16),
                  label: Text(copy('environment.transform.test')),
                ),
              ],
              primaryButton: FilledButton(
                key: Key('environment-transform-save-${widget.planId}'),
                onPressed: _canSave ? _save : null,
                child: Text(widget.primaryActionLabel ?? copy('common.save')),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerTitle(BuildContext context) {
    if (!widget.editableName) {
      return Text(
        widget.displayName,
        key: Key('environment-transform-title-${widget.planId}'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.headlineSmall,
      );
    }
    final showCollection = widget.collections.length > 1;
    final nameEmpty = _nameController.text.trim().isEmpty;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 280,
          height: ViberMetrics.controlHeight,
          child: TextField(
            key: const Key('environment-transform-name-input'),
            controller: _nameController,
            style: Theme.of(context).textTheme.titleMedium,
            decoration: InputDecoration(
              hintText: nameEmpty
                  ? copy('code_library.name.required')
                  : copy('code_library.name'),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 6,
              ),
            ),
          ),
        ),
        if (showCollection)
          SizedBox(
            width: 190,
            child: CompactSelectField<String>(
              key: const Key('environment-transform-collection-select'),
              initialValue: _collectionId,
              isExpanded: true,
              items: [
                for (final collection in widget.collections)
                  DropdownMenuItem(
                    value: collection.id,
                    child: Text(
                      collection.displayName,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _collectionId = value);
              },
            ),
          ),
      ],
    );
  }

  Widget? _buildSettingsForm(BuildContext context) {
    if (_agentIdSettings case final settings?) {
      return _buildHideAgentIdsForm(context, settings);
    }
    if (_clientMetadataSettings case final settings?) {
      return _buildClientMetadataForm(context, settings);
    }
    return null;
  }

  Widget _buildHideAgentIdsForm(
    BuildContext context,
    HideAgentIdsSettings settings,
  ) {
    final colors = context.viberColors;
    final validation = validateAgentIdKey(settings.key);
    final helperColor = validation == AgentIdKeyValidation.valid
        ? colors.textMuted
        : colors.danger;
    final helperText = switch (validation) {
      AgentIdKeyValidation.valid => copy(
        'code_library.settings.secret_key.help',
      ),
      AgentIdKeyValidation.placeholder => copy(
        'code_library.settings.secret_key.placeholder_notice',
      ),
      AgentIdKeyValidation.invalidCharactersOrLength => copy(
        'code_library.settings.secret_key.validation',
      ),
    };
    return Container(
      key: const Key('script-settings-hide-agent-ids'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  copy('code_library.settings.secret_key'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              TextButton.icon(
                key: const Key('script-settings-generate-key'),
                onPressed: () => unawaited(_confirmGenerateNewKey(settings)),
                icon: const Icon(Icons.refresh_rounded, size: 14),
                label: Text(copy('code_library.settings.secret_key.generate')),
              ),
            ],
          ),
          const SizedBox(height: 4),
          TextField(
            key: const Key('script-settings-secret-key'),
            controller: _agentKeyController,
            obscureText: !_showSecretKey,
            style: monoStyle,
            decoration: InputDecoration(
              isDense: true,
              suffixIcon: IconButton(
                key: const Key('script-settings-secret-key-toggle'),
                tooltip: copy(
                  _showSecretKey
                      ? 'code_library.settings.hide_key'
                      : 'code_library.settings.show_key',
                ),
                onPressed: () =>
                    setState(() => _showSecretKey = !_showSecretKey),
                icon: Icon(
                  _showSecretKey
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 16,
                ),
              ),
            ),
            onChanged: (value) =>
                _updateAgentIdSettings(settings.copyWith(key: value)),
          ),
          const SizedBox(height: 4),
          Text(
            helperText,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: helperColor),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              _switchItem(
                context,
                key: const Key('script-settings-switch-prompt-id'),
                label: copy('code_library.settings.hide_prompt_id'),
                value: settings.claudePromptId,
                onChanged: (value) => _updateAgentIdSettings(
                  settings.copyWith(claudePromptId: value),
                ),
              ),
              _switchItem(
                context,
                key: const Key('script-settings-switch-device-id'),
                label: copy('code_library.settings.hide_device_id'),
                value: settings.claudeDeviceId,
                onChanged: (value) => _updateAgentIdSettings(
                  settings.copyWith(claudeDeviceId: value),
                ),
              ),
              _switchItem(
                context,
                key: const Key('script-settings-switch-codex-id'),
                label: copy('code_library.settings.hide_codex_id'),
                value: settings.codexInstallationId,
                onChanged: (value) => _updateAgentIdSettings(
                  settings.copyWith(codexInstallationId: value),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmGenerateNewKey(HideAgentIdsSettings settings) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('script-settings-generate-key-confirm'),
        title: Text(copy('code_library.settings.secret_key.generate_title')),
        content: Text(
          copy('code_library.settings.secret_key.generate_confirm'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(copy('common.cancel')),
          ),
          FilledButton(
            key: const Key('script-settings-generate-key-ok'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(copy('common.continue')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final generated = generatePrivateAgentIdKey();
    _agentKeyController.text = generated;
    _updateAgentIdSettings(settings.copyWith(key: generated));
  }

  Widget _buildClientMetadataForm(
    BuildContext context,
    ClientMetadataSettings settings,
  ) {
    final colors = context.viberColors;
    Widget row({
      required String fieldKey,
      required String label,
      required String? currentValue,
      required TextEditingController controller,
      required ValueChanged<String?> onChanged,
    }) {
      final leaveUnchanged = currentValue == null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            SizedBox(
              width: 96,
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Expanded(
              child: TextField(
                key: Key('script-settings-meta-$fieldKey'),
                controller: controller,
                enabled: !leaveUnchanged,
                style: monoStyle,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: leaveUnchanged
                      ? copy('code_library.settings.leave_unchanged')
                      : null,
                ),
                onChanged: onChanged,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              copy('code_library.settings.leave_unchanged'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
            ),
            CompactSwitch(
              switchKey: Key('script-settings-meta-unchanged-$fieldKey'),
              value: leaveUnchanged,
              onChanged: (unchanged) {
                if (unchanged) {
                  onChanged(null);
                } else {
                  onChanged(controller.text);
                }
              },
            ),
          ],
        ),
      );
    }

    return Container(
      key: const Key('script-settings-client-metadata'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row(
            fieldKey: 'version',
            label: copy('code_library.settings.client_version'),
            currentValue: settings.version,
            controller: _metaVersionController,
            onChanged: (v) => _updateClientMetadataSettings(
              settings.copyWith(version: () => v),
            ),
          ),
          row(
            fieldKey: 'install-id',
            label: copy('code_library.settings.client_install_id'),
            currentValue: settings.installId,
            controller: _metaInstallIdController,
            onChanged: (v) => _updateClientMetadataSettings(
              settings.copyWith(installId: () => v),
            ),
          ),
          row(
            fieldKey: 'user-agent',
            label: copy('code_library.settings.client_user_agent'),
            currentValue: settings.userAgent,
            controller: _metaUserAgentController,
            onChanged: (v) => _updateClientMetadataSettings(
              settings.copyWith(userAgent: () => v),
            ),
          ),
        ],
      ),
    );
  }

  Widget _switchItem(
    BuildContext context, {
    required Key key,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CompactSwitch(switchKey: key, value: value, onChanged: onChanged),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  Widget _scope(BuildContext context) {
    return Container(
      width: double.infinity,
      color: context.viberColors.selection.withValues(alpha: 0.48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            copy('environment.transform.scope'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                copy('environment.transform.context'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
              ContextHelpButton(
                title: copy('environment.transform.context'),
                message: copy('environment.transform.context.help'),
                copy: copy,
                compact: true,
              ),
            ],
          ),
          if (_sample != null)
            OutlinedButton.icon(
              key: Key('environment-transform-sample-${widget.planId}'),
              onPressed: _testing ? null : () => unawaited(_editSample()),
              icon: const Icon(Icons.science_outlined, size: 14),
              label: Text(
                copy.format('environment.transform.sample.summary', {
                  'path': _sample!.request.path,
                  'user': _sample!.runtime!.userName,
                }),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _editSample() async {
    final current = _sample;
    if (current == null) return;
    final edited = await showDialog<_MessageTransformSampleEdit>(
      context: context,
      builder: (context) => _MessageTransformSampleDialog(
        planId: widget.planId,
        initial: current,
        initialWireProtocol: _wireProtocol,
        initialExchangeId: _sampleExchangeId,
        initialSampleLabel: _sampleLabel,
        builtInSampleForProtocol: (protocol) => _withDefaultRuntime(
          widget.sampleForWireProtocol?.call(protocol) ??
              MessageTransformTestSample.example(protocol),
        ),
        pickCapturedSample: widget.pickCapturedSample,
        formatCapturedSample: widget.formatCapturedSample,
        copy: copy,
      ),
    );
    if (edited != null && mounted) {
      setState(() {
        _wireProtocol = edited.wireProtocol;
        _sample = edited.sample;
        _sampleExchangeId = edited.exchangeId;
        _sampleLabel = edited.sampleLabel;
        _samplesByProtocol[_wireProtocol] = _sample;
        _sampleExchangeIdsByProtocol[_wireProtocol] = _sampleExchangeId;
        _sampleLabelsByProtocol[_wireProtocol] = _sampleLabel;
        _result = null;
        _testFailureMessage = null;
        _error = null;
      });
      widget.onTestWireProtocolChanged?.call(_wireProtocol);
    }
  }

  void _selectTestWireProtocol(String value) {
    if (value == _wireProtocol) return;
    final swapStarterCode = !_dirty && widget.starterPolicyForProtocol != null;
    setState(() {
      _samplesByProtocol[_wireProtocol] = _sample;
      _sampleExchangeIdsByProtocol[_wireProtocol] = _sampleExchangeId;
      _sampleLabelsByProtocol[_wireProtocol] = _sampleLabel;
      _wireProtocol = value;
      _sample =
          _samplesByProtocol[value] ??
          _withDefaultRuntime(
            widget.sampleForWireProtocol?.call(value) ??
                MessageTransformTestSample.example(value),
          );
      _sampleExchangeId = _sampleExchangeIdsByProtocol[value];
      _sampleLabel = _sampleLabelsByProtocol[value];
      if (swapStarterCode) {
        final nextPolicy = widget.starterPolicyForProtocol!(value);
        _baselinePolicy = nextPolicy;
        _syncingForm = true;
        _request.text = nextPolicy.requestJavaScript;
        _response.text = nextPolicy.responseJavaScript;
        _lastSource = (_request.text, _response.text);
        _syncingForm = false;
        _syncSettingsFromSource();
      }
      _result = null;
      _testFailureMessage = null;
      _error = null;
    });
    widget.onTestWireProtocolChanged?.call(value);
  }

  TrafficTransformPolicy? _policy() {
    try {
      return TrafficTransformPolicy.fromJson({
        'requestJavaScript': _request.text,
        'responseJavaScript': _response.text,
      }, r'$.policy');
    } on ControlContractException {
      setState(() {
        _result = null;
        _testFailureMessage = null;
        _error = copy('environment.transform.invalid');
      });
      return null;
    }
  }

  Future<void> _runTest() async {
    final policy = _policy();
    if (policy == null) return;
    final revision = _editRevision;
    setState(() {
      _testing = true;
      _result = null;
      _testFailureMessage = null;
      _error = null;
    });
    try {
      final result = await widget.testTransform(
        wireProtocol: _wireProtocol,
        policy: policy,
        sample: _sample,
      );
      if (!mounted || revision != _editRevision) return;
      setState(() => _result = result);
    } on Object catch (error) {
      if (!mounted || revision != _editRevision) return;
      if (error is ControlProblem &&
          error.reasonCode == 'message_transform_test_failed') {
        final detail = error.detail?.trim();
        setState(() {
          _testFailureMessage = detail != null && detail.isNotEmpty
              ? detail
              : copy('environment.transform.test.failed');
        });
      } else {
        setState(() => _error = copy('environment.transform.test.unavailable'));
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _save() {
    if (!_canSave) return;
    final policy = _policy();
    if (policy == null) return;
    widget.onDraftMetadata?.call(_effectiveDisplayName, _collectionId);
    _allowClose = true;
    Navigator.of(context).pop(policy);
  }
}

final class _TestProtocolMenu extends StatelessWidget {
  const _TestProtocolMenu({
    required this.planId,
    required this.value,
    required this.copy,
    required this.enabled,
    required this.onChanged,
  });

  final String planId;
  final String value;
  final AppCopy copy;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final items = [
      DropdownMenuItem(
        value: 'anthropic_messages',
        child: Text(copy('environment.transform.protocol.claude')),
      ),
      DropdownMenuItem(
        value: 'openai_responses',
        child: Text(copy('environment.transform.protocol.codex')),
      ),
      DropdownMenuItem(
        value: 'openai_chat',
        child: Text(copy('environment.transform.protocol.chat')),
      ),
    ];
    return Tooltip(
      message: copy('code_library.test_protocol.detail'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 210, maxWidth: 292),
        child: CompactSelectField<String>(
          key: Key('environment-transform-test-format-$planId'),
          initialValue: value,
          isExpanded: true,
          items: items,
          selectedItemBuilder: (context, selectedItem) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.science_outlined,
                size: 13,
                color: context.viberColors.textMuted,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '${copy('code_library.test_protocol')} · ${_protocolLabel(copy, selectedItem.value ?? value)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          onChanged: enabled
              ? (next) {
                  if (next != null) onChanged(next);
                }
              : null,
        ),
      ),
    );
  }
}

MessageTransformTestSample _withDefaultRuntime(
  MessageTransformTestSample sample,
) {
  if (sample.runtime != null) return sample;
  return MessageTransformTestSample(
    request: sample.request,
    response: sample.response,
    runtime: MessageTransformTestRuntime.example(),
  );
}

final class _MessageTransformSampleDialog extends StatefulWidget {
  const _MessageTransformSampleDialog({
    required this.planId,
    required this.initial,
    required this.initialWireProtocol,
    required this.initialExchangeId,
    required this.initialSampleLabel,
    required this.builtInSampleForProtocol,
    required this.pickCapturedSample,
    required this.formatCapturedSample,
    required this.copy,
  });

  final String planId;
  final MessageTransformTestSample initial;
  final String initialWireProtocol;
  final String? initialExchangeId;
  final String? initialSampleLabel;
  final MessageTransformTestSample Function(String wireProtocol)
  builtInSampleForProtocol;
  final CapturedMessageTransformSamplePicker? pickCapturedSample;
  final String Function(CapturedMessageTransformSample)? formatCapturedSample;
  final AppCopy copy;

  @override
  State<_MessageTransformSampleDialog> createState() =>
      _MessageTransformSampleDialogState();
}

final class _MessageTransformSampleDialogState
    extends State<_MessageTransformSampleDialog> {
  int _tabIndex = 0;
  late final TextEditingController _requestHeaders;
  late final TextEditingController _requestBody;
  late final TextEditingController _responseHeaders;
  late final TextEditingController _responseBody;
  late final TextEditingController _status;
  late final TextEditingController _userName;
  late final TextEditingController _homeDirectory;
  late final TextEditingController _operatingSystem;
  late final TextEditingController _operatingSystemVersion;
  late final TextEditingController _architecture;
  late final TextEditingController _timeZone;
  late final TextEditingController _workspaceRoot;
  late final TextEditingController _workspaceLabel;
  late final TextEditingController _turnStartedAt;
  late String _method;
  late String _path;
  late String _wireProtocol;
  late String? _exchangeId;
  late String? _sampleLabel;
  late bool _streaming;
  bool _loadingCaptured = false;
  bool _invalid = false;

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _method = widget.initial.request.method;
    _path = widget.initial.request.path;
    _wireProtocol = widget.initialWireProtocol;
    _exchangeId = widget.initialExchangeId;
    _sampleLabel = widget.initialSampleLabel;
    const encoder = JsonEncoder.withIndent('  ');
    _requestHeaders = TextEditingController(
      text: encoder.convert(widget.initial.request.headers),
    );
    _requestBody = TextEditingController(text: widget.initial.request.body);
    _responseHeaders = TextEditingController(
      text: encoder.convert(widget.initial.response.headers),
    );
    _responseBody = TextEditingController(text: widget.initial.response.body);
    _status = TextEditingController(
      text: widget.initial.response.statusCode.toString(),
    );
    final runtime =
        widget.initial.runtime ?? MessageTransformTestRuntime.example();
    _userName = TextEditingController(text: runtime.userName);
    _homeDirectory = TextEditingController(text: runtime.homeDirectory);
    _operatingSystem = TextEditingController(text: runtime.operatingSystem);
    _operatingSystemVersion = TextEditingController(
      text: runtime.operatingSystemVersion,
    );
    _architecture = TextEditingController(text: runtime.architecture);
    _timeZone = TextEditingController(text: runtime.timeZone);
    _workspaceRoot = TextEditingController(text: runtime.workspaceRoot);
    _workspaceLabel = TextEditingController(text: runtime.workspaceLabel);
    _turnStartedAt = TextEditingController(
      text: runtime.turnStartedAt.toUtc().toIso8601String(),
    );
    _streaming = widget.initial.response.streaming;
  }

  @override
  void dispose() {
    _requestHeaders.dispose();
    _requestBody.dispose();
    _responseHeaders.dispose();
    _responseBody.dispose();
    _status.dispose();
    _userName.dispose();
    _homeDirectory.dispose();
    _operatingSystem.dispose();
    _operatingSystemVersion.dispose();
    _architecture.dispose();
    _timeZone.dispose();
    _workspaceRoot.dispose();
    _workspaceLabel.dispose();
    _turnStartedAt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final isCaptured = _exchangeId != null;
    final sourceCaption = isCaptured
        ? (_sampleLabel ??
              copy
                  .format('environment.transform.sample.source.captured', {
                    'source': _exchangeId!,
                    'time': '',
                  })
                  .replaceAll(RegExp(r'\s*·\s*$'), ''))
        : copy('environment.transform.sample.source.built_in');
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        key: Key('environment-transform-sample-dialog-${widget.planId}'),
        width: math.max(280, math.min(720, viewport.width - 48)),
        height: math.max(420, math.min(620, viewport.height - 48)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
              child: Row(
                children: [
                  const Icon(Icons.science_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          copy('environment.transform.sample.title'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          copy('environment.transform.sample.local_detail'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.viberColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: copy('common.dismiss'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Container(
              key: const Key('environment-transform-sample-source'),
              color: context.viberColors.panelRaised.withValues(alpha: 0.5),
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.pickCapturedSample != null) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 320),
                              child: CompactSegmentedControl<bool>(
                                expanded: true,
                                selected: isCaptured,
                                segments: [
                                  CompactSegment(
                                    value: false,
                                    key: const Key(
                                      'environment-transform-sample-use-builtin',
                                    ),
                                    label: copy(
                                      'environment.transform.sample.source.built_in_short',
                                    ),
                                  ),
                                  CompactSegment(
                                    value: true,
                                    key: const Key(
                                      'environment-transform-sample-pick-captured',
                                    ),
                                    label: copy(
                                      'environment.transform.sample.source.real_short',
                                    ),
                                  ),
                                ],
                                onSelected: _loadingCaptured
                                    ? null
                                    : (useReal) {
                                        if (!useReal) {
                                          _restoreBuiltIn();
                                        } else {
                                          unawaited(_pickCaptured());
                                        }
                                      },
                              ),
                            ),
                          ),
                        ),
                        if (_loadingCaptured) ...[
                          const SizedBox(width: 8),
                          const CompactProgressIndicator(),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  Text(
                    sourceCaption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: CompactSegmentedControl<int>(
                    expanded: true,
                    selected: _tabIndex,
                    segments: [
                      CompactSegment(
                        value: 0,
                        key: const Key(
                          'environment-transform-sample-tab-request',
                        ),
                        label: copy('environment.transform.request'),
                      ),
                      CompactSegment(
                        value: 1,
                        key: const Key(
                          'environment-transform-sample-tab-response',
                        ),
                        label: copy('environment.transform.response'),
                      ),
                      CompactSegment(
                        value: 2,
                        key: const Key(
                          'environment-transform-sample-tab-runtime',
                        ),
                        label: copy('environment.transform.sample.runtime'),
                      ),
                    ],
                    onSelected: (value) => setState(() => _tabIndex = value),
                  ),
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: [
                  _requestPane(context),
                  _responsePane(context),
                  _runtimePane(context),
                ],
              ),
            ),
            if (_invalid)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Text(
                  copy('environment.transform.sample.invalid'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.danger,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(copy('common.cancel')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('environment-transform-sample-save'),
                    onPressed: _save,
                    child: Text(copy('environment.transform.sample.save')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _restoreBuiltIn() {
    _replace(widget.builtInSampleForProtocol(_wireProtocol));
    setState(() {
      _exchangeId = null;
      _sampleLabel = null;
      _invalid = false;
    });
  }

  Widget _requestPane(BuildContext context) => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      SelectableText(
        '$_method $_path',
        style: monoStyle.copyWith(color: context.viberColors.textMuted),
      ),
      const SizedBox(height: 10),
      _sampleTextField(
        key: const Key('environment-transform-sample-request-headers'),
        controller: _requestHeaders,
        label: copy('environment.transform.sample.headers'),
        lines: 6,
      ),
      const SizedBox(height: 10),
      _sampleTextField(
        key: const Key('environment-transform-sample-request-body'),
        controller: _requestBody,
        label: copy('environment.transform.sample.body'),
        lines: 10,
      ),
    ],
  );

  Widget _responsePane(BuildContext context) => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      Row(
        children: [
          Expanded(
            child: CompactLabeledControl(
              label: copy('environment.transform.sample.status'),
              child: TextField(
                key: const Key('environment-transform-sample-response-status'),
                controller: _status,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: CheckboxListTile(
              key: const Key('environment-transform-sample-response-streaming'),
              value: _streaming,
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(copy('environment.transform.sample.streaming')),
              onChanged: (value) => setState(() => _streaming = value == true),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      _sampleTextField(
        key: const Key('environment-transform-sample-response-headers'),
        controller: _responseHeaders,
        label: copy('environment.transform.sample.headers'),
        lines: 6,
      ),
      const SizedBox(height: 10),
      _sampleTextField(
        key: const Key('environment-transform-sample-response-body'),
        controller: _responseBody,
        label: copy('environment.transform.sample.body'),
        lines: 10,
      ),
    ],
  );

  Widget _runtimePane(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final available = constraints.maxWidth - 28;
      final fieldWidth = available >= 560 ? (available - 10) / 2 : available;
      final fields = [
        (
          key: 'user-name',
          controller: _userName,
          label: copy('environment.transform.sample.runtime.user_name'),
        ),
        (
          key: 'home-directory',
          controller: _homeDirectory,
          label: copy('environment.transform.sample.runtime.home_directory'),
        ),
        (
          key: 'workspace-root',
          controller: _workspaceRoot,
          label: copy('environment.transform.sample.runtime.workspace_root'),
        ),
        (
          key: 'workspace-label',
          controller: _workspaceLabel,
          label: copy('environment.transform.sample.runtime.workspace_label'),
        ),
        (
          key: 'operating-system',
          controller: _operatingSystem,
          label: copy('environment.transform.sample.runtime.os'),
        ),
        (
          key: 'operating-system-version',
          controller: _operatingSystemVersion,
          label: copy('environment.transform.sample.runtime.os_version'),
        ),
        (
          key: 'architecture',
          controller: _architecture,
          label: copy('environment.transform.sample.runtime.architecture'),
        ),
        (
          key: 'time-zone',
          controller: _timeZone,
          label: copy('environment.transform.sample.runtime.time_zone'),
        ),
        (
          key: 'turn-started-at',
          controller: _turnStartedAt,
          label: copy('environment.transform.sample.runtime.turn_started_at'),
        ),
      ];
      return ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Text(
            copy('environment.transform.sample.runtime.detail'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textMuted,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final field in fields)
                SizedBox(
                  width: fieldWidth,
                  child: CompactLabeledControl(
                    label: field.label,
                    child: TextField(
                      key: Key(
                        'environment-transform-sample-runtime-${field.key}',
                      ),
                      controller: field.controller,
                      style: monoStyle,
                      decoration: InputDecoration(),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );

  Widget _sampleTextField({
    required Key key,
    required TextEditingController controller,
    required String label,
    required int lines,
  }) => CompactLabeledControl(
    label: label,
    child: TextField(
      key: key,
      controller: controller,
      minLines: lines,
      maxLines: lines,
      style: monoStyle,
      decoration: InputDecoration(alignLabelWithHint: true),
    ),
  );

  Future<void> _pickCaptured() async {
    final pick = widget.pickCapturedSample;
    if (pick == null) return;
    setState(() => _loadingCaptured = true);
    try {
      final captured = await pick();
      if (captured == null || !mounted) return;
      _replace(captured.sample);
      setState(() {
        _wireProtocol = captured.wireProtocol;
        _exchangeId = captured.exchangeId;
        _sampleLabel = widget.formatCapturedSample?.call(captured);
        _invalid = false;
      });
    } finally {
      if (mounted) setState(() => _loadingCaptured = false);
    }
  }

  void _replace(MessageTransformTestSample sample) {
    const encoder = JsonEncoder.withIndent('  ');
    final runtime = sample.runtime ?? MessageTransformTestRuntime.example();
    _method = sample.request.method;
    _path = sample.request.path;
    _requestHeaders.text = encoder.convert(sample.request.headers);
    _requestBody.text = sample.request.body;
    _responseHeaders.text = encoder.convert(sample.response.headers);
    _responseBody.text = sample.response.body;
    _status.text = sample.response.statusCode.toString();
    _streaming = sample.response.streaming;
    _userName.text = runtime.userName;
    _homeDirectory.text = runtime.homeDirectory;
    _operatingSystem.text = runtime.operatingSystem;
    _operatingSystemVersion.text = runtime.operatingSystemVersion;
    _architecture.text = runtime.architecture;
    _timeZone.text = runtime.timeZone;
    _workspaceRoot.text = runtime.workspaceRoot;
    _workspaceLabel.text = runtime.workspaceLabel;
    _turnStartedAt.text = runtime.turnStartedAt.toUtc().toIso8601String();
  }

  void _save() {
    try {
      final turnStartedAt = DateTime.parse(_turnStartedAt.text).toUtc();
      final sample = MessageTransformTestSample(
        request: MessageTransformTestRequest.fromJson({
          'method': _method,
          'path': _path,
          'headers': jsonDecode(_requestHeaders.text),
          'body': _requestBody.text,
        }, r'$.sample.request'),
        response: MessageTransformTestResponse.fromJson({
          'statusCode': int.tryParse(_status.text),
          'streaming': _streaming,
          'headers': jsonDecode(_responseHeaders.text),
          'body': _responseBody.text,
        }, r'$.sample.response'),
        runtime: MessageTransformTestRuntime(
          userName: _userName.text,
          homeDirectory: _homeDirectory.text,
          operatingSystem: _operatingSystem.text,
          operatingSystemVersion: _operatingSystemVersion.text,
          architecture: _architecture.text,
          timeZone: _timeZone.text,
          workspaceRoot: _workspaceRoot.text,
          workspaceLabel: _workspaceLabel.text,
          turnStartedAt: turnStartedAt,
        ),
      );
      Navigator.of(context).pop(
        _MessageTransformSampleEdit(
          sample: sample,
          wireProtocol: _wireProtocol,
          exchangeId: _exchangeId,
          sampleLabel: _sampleLabel,
        ),
      );
    } on Object {
      setState(() => _invalid = true);
    }
  }
}

final class _MessageTransformSampleEdit {
  const _MessageTransformSampleEdit({
    required this.sample,
    required this.wireProtocol,
    required this.exchangeId,
    this.sampleLabel,
  });

  final MessageTransformTestSample sample;
  final String wireProtocol;
  final String? exchangeId;
  final String? sampleLabel;
}

final class _ScriptPane extends StatefulWidget {
  const _ScriptPane({
    required this.planId,
    required this.stage,
    required this.controller,
    required this.copy,
    required this.suggestions,
    this.settingsForm,
  });

  final String planId;
  final String stage;
  final JavaScriptEditingController controller;
  final AppCopy copy;
  final List<String> suggestions;
  final Widget? settingsForm;

  @override
  State<_ScriptPane> createState() => _ScriptPaneState();
}

final class _ScriptPaneState extends State<_ScriptPane> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final byteLength = utf8.encode(widget.controller.text).length;
    const limitBytes = 65536;
    final showSize = byteLength >= (limitBytes * 0.75);
    final sizeWarning = byteLength >= (limitBytes * 0.90);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            widget.settingsForm != null || constraints.maxHeight < 260;
        final editorBox = DecoratedBox(
          decoration: BoxDecoration(
            color: context.viberColors.input,
            border: Border.all(color: context.viberColors.divider),
            borderRadius: ViberMetrics.controlRadius,
          ),
          child: TextField(
            key: Key('environment-transform-${widget.stage}-${widget.planId}'),
            controller: widget.controller,
            expands: true,
            minLines: null,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(
              fontFamily: 'Menlo',
              fontSize: 12,
              height: 1.45,
            ),
            decoration: InputDecoration(
              border: InputBorder.none,
              contentPadding: const EdgeInsets.all(10),
              hintText: copy('environment.transform.editor.hint'),
            ),
          ),
        );
        final footer = Row(
          children: [
            Icon(
              Icons.shield_outlined,
              size: 12,
              color: context.viberColors.textFaint,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                copy('environment.transform.sandbox'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textFaint,
                ),
              ),
            ),
            if (showSize) ...[
              const SizedBox(width: 12),
              Text(
                copy.format('code_library.script_size_kb', {
                  'used': (byteLength / 1024).ceil(),
                }),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: sizeWarning
                      ? context.viberColors.warning
                      : context.viberColors.textFaint,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        );
        final headerWidgets = <Widget>[
          ?widget.settingsForm,
          Text(
            copy('environment.transform.${widget.stage}.detail'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 28,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: widget.suggestions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 5),
              itemBuilder: (context, index) {
                final snippet = widget.suggestions[index];
                return ActionChip(
                  key: Key(
                    'environment-transform-suggestion-${widget.stage}-$index',
                  ),
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    snippet,
                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 10.5),
                  ),
                  onPressed: () => widget.controller.insertSnippet(snippet),
                );
              },
            ),
          ),
          const SizedBox(height: 7),
        ];
        if (compact) {
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...headerWidgets,
                SizedBox(
                  height: math.max(180, constraints.maxHeight - 240),
                  child: editorBox,
                ),
                const SizedBox(height: 4),
                footer,
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...headerWidgets,
              Expanded(child: editorBox),
              const SizedBox(height: 4),
              footer,
            ],
          ),
        );
      },
    );
  }
}

final class _ResultPanel extends StatelessWidget {
  const _ResultPanel({
    required this.planId,
    required this.result,
    required this.failureMessage,
    required this.copy,
  });

  final String planId;
  final MessageTransformTestResult? result;
  final String? failureMessage;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    if (failureMessage != null) {
      return Container(
        key: Key('environment-transform-error-$planId'),
        decoration: BoxDecoration(
          color: colors.warning.withValues(alpha: 0.10),
          border: Border(
            top: BorderSide(color: colors.divider),
            left: BorderSide(color: colors.warning, width: 2),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 15, color: colors.warning),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                copy.format('environment.transform.test.failed_message', {
                  'message': failureMessage!,
                }),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final testResult = result!;
    if (testResult.isBlocked) {
      final reason = (testResult.reason ?? '').trim();
      return Container(
        key: const Key('environment-transform-test-result'),
        decoration: BoxDecoration(
          color: colors.danger.withValues(alpha: 0.09),
          border: Border(
            top: BorderSide(color: colors.divider),
            left: BorderSide(color: colors.danger, width: 2),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        child: Row(
          children: [
            Icon(Icons.block_rounded, size: 15, color: colors.danger),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                copy.format('environment.transform.test.blocked', {
                  'reason': reason.isEmpty ? 'blocked' : reason,
                }),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: colors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final reqChanges = diffMessageTransformPayloads(
      beforeHeaders: testResult.requestBefore.headers,
      beforeBody: testResult.requestBefore.body,
      afterHeaders: testResult.requestAfter.headers,
      afterBody: testResult.requestAfter.body,
    );
    final resChanges = diffMessageTransformPayloads(
      beforeHeaders: testResult.responseBefore.headers,
      beforeBody: testResult.responseBefore.body,
      afterHeaders: testResult.responseAfter.headers,
      afterBody: testResult.responseAfter.body,
    );
    final reqChanged =
        reqChanges.isNotEmpty ||
        !_sameSnapshot(
          _requestSnapshot(testResult.requestBefore),
          _requestSnapshot(testResult.requestAfter),
        );
    final resChanged =
        resChanges.isNotEmpty ||
        !_sameSnapshot(
          _responseSnapshot(testResult.responseBefore),
          _responseSnapshot(testResult.responseAfter),
        );
    final anyChanged = reqChanged || resChanged;

    final Color tone = anyChanged ? colors.route : colors.textMuted;
    final IconData icon = anyChanged
        ? Icons.check_circle_outline
        : Icons.remove_circle_outline;
    final String headline;
    if (!anyChanged) {
      headline = copy('environment.transform.test.no_change');
    } else if (reqChanged && resChanged) {
      headline = copy.format('environment.transform.test.changed_both', {
        'requestCount': reqChanges.isEmpty ? 1 : reqChanges.length,
        'responseCount': resChanges.isEmpty ? 1 : resChanges.length,
      });
    } else if (reqChanged) {
      final count = reqChanges.isEmpty ? 1 : reqChanges.length;
      headline = count == 1
          ? copy('environment.transform.test.changed_one')
          : copy.format('environment.transform.test.changed', {'count': count});
    } else {
      final count = resChanges.isEmpty ? 1 : resChanges.length;
      headline = copy.format('environment.transform.test.changed_response', {
        'count': count,
      });
    }

    final previewChanges = [
      ...reqChanges.take(4),
      if (reqChanges.length < 4) ...resChanges.take(4 - reqChanges.length),
    ];

    return LayoutBuilder(
      builder: (context, panelConstraints) => Container(
        key: const Key('environment-transform-test-result'),
        constraints: BoxConstraints(
          maxHeight: panelConstraints.maxWidth < 560 ? 200 : 280,
        ),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: anyChanged ? 0.07 : 0.04),
          border: Border(
            top: BorderSide(color: colors.divider),
            left: BorderSide(color: tone, width: 2),
          ),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final request = _ResultDiff(
                key: const Key('environment-transform-request-diff'),
                title: copy('environment.transform.diff.request'),
                before: _requestSnapshot(testResult.requestBefore),
                after: _requestSnapshot(testResult.requestAfter),
                unchangedLabel: copy('environment.transform.diff.unchanged'),
              );
              final response = _ResultDiff(
                key: const Key('environment-transform-response-diff'),
                title: copy('environment.transform.diff.response'),
                before: _responseSnapshot(testResult.responseBefore),
                after: _responseSnapshot(testResult.responseAfter),
                unchangedLabel: copy('environment.transform.diff.unchanged'),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 15, color: tone),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          headline,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: tone,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ),
                  if (previewChanges.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    for (final change in previewChanges)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          '${change.path}: ${formatTrimmedChangeSnippet(change.before, change.after)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: monoStyle.copyWith(
                            fontSize: 11,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 2),
                  CompactDisclosure(
                    toggleKey: const Key(
                      'environment-transform-show-full-diff',
                    ),
                    label: copy('environment.transform.test.show_full_diff'),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: constraints.maxWidth >= 560
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: request),
                                const SizedBox(width: 8),
                                Expanded(child: response),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                request,
                                const SizedBox(height: 6),
                                response,
                              ],
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

bool _sameSnapshot(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

final class _ResultDiff extends StatelessWidget {
  const _ResultDiff({
    required this.title,
    required this.before,
    required this.after,
    required this.unchangedLabel,
    super.key,
  });

  final String title;
  final List<String> before;
  final List<String> after;
  final String unchangedLabel;

  @override
  Widget build(BuildContext context) {
    final lines = _diffLines(before, after);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border.all(color: context.viberColors.dividerSoft),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 6, 7, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: context.viberColors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectionArea(
                child: Text.rich(
                  TextSpan(
                    children: lines.isEmpty
                        ? [TextSpan(text: '  $unchangedLabel')]
                        : [
                            for (final line in lines)
                              TextSpan(
                                text: '${line.marker} ${line.text}\n',
                                style: TextStyle(
                                  color: switch (line.marker) {
                                    '-' => context.viberColors.danger,
                                    '+' => context.viberColors.verified,
                                    _ => context.viberColors.textMuted,
                                  },
                                  backgroundColor: switch (line.marker) {
                                    '-' =>
                                      context.viberColors.danger.withValues(
                                        alpha: 0.08,
                                      ),
                                    '+' =>
                                      context.viberColors.verified.withValues(
                                        alpha: 0.08,
                                      ),
                                    _ => null,
                                  },
                                ),
                              ),
                          ],
                  ),
                  style: const TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 10.5,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<String> _requestSnapshot(MessageTransformTestRequest request) => [
  '${request.method} ${request.path}',
  ..._headerLines(request.headers),
  '',
  ..._bodyLines(request.body),
];

List<String> _responseSnapshot(MessageTransformTestResponse response) => [
  'HTTP ${response.statusCode}',
  ..._headerLines(response.headers),
  '',
  ..._bodyLines(response.body),
];

List<String> _headerLines(Map<String, List<String>> headers) {
  final names = headers.keys.toList()..sort();
  return [for (final name in names) '$name: ${headers[name]!.join(', ')}'];
}

List<String> _bodyLines(String body) {
  try {
    return const JsonEncoder.withIndent(
      '  ',
    ).convert(jsonDecode(body)).split('\n');
  } on FormatException {
    return body.split('\n');
  }
}

List<({String marker, String text})> _diffLines(
  List<String> before,
  List<String> after,
) {
  if (before.length == after.length &&
      Iterable<int>.generate(
        before.length,
      ).every((index) => before[index] == after[index])) {
    return const [];
  }
  var prefix = 0;
  while (prefix < before.length &&
      prefix < after.length &&
      before[prefix] == after[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < before.length - prefix &&
      suffix < after.length - prefix &&
      before[before.length - suffix - 1] == after[after.length - suffix - 1]) {
    suffix++;
  }
  return [
    for (final line in before.take(prefix)) (marker: ' ', text: line),
    for (final line
        in before.skip(prefix).take(before.length - prefix - suffix))
      (marker: '-', text: line),
    for (final line in after.skip(prefix).take(after.length - prefix - suffix))
      (marker: '+', text: line),
    for (final line in before.skip(before.length - suffix))
      (marker: ' ', text: line),
  ];
}

String _protocolLabel(AppCopy copy, String protocol) => switch (protocol) {
  'anthropic_messages' => 'Anthropic Messages',
  'openai_responses' => 'OpenAI Responses',
  'openai_chat' => 'OpenAI Chat',
  _ => protocol,
};

final _javaScriptTokens = RegExp(
  r'''//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|\b(?:const|let|var|if|else|for|while|return|throw|new|delete|true|false|null|undefined)\b|\b(?:request|response|context|runtime|accounts|selection|JSON)\b''',
  multiLine: true,
);

TextSpan javaScriptTextSpan(
  BuildContext context,
  String source, {
  TextStyle? style,
}) {
  final palette = context.viberColors;
  final spans = <InlineSpan>[];
  var offset = 0;
  for (final match in _javaScriptTokens.allMatches(source)) {
    if (match.start > offset) {
      spans.add(TextSpan(text: source.substring(offset, match.start)));
    }
    final token = match.group(0)!;
    final tokenStyle = token.startsWith('//') || token.startsWith('/*')
        ? TextStyle(color: palette.textFaint, fontStyle: FontStyle.italic)
        : token.startsWith('"') ||
              token.startsWith("'") ||
              token.startsWith('`')
        ? TextStyle(color: palette.textMuted)
        : const {
            'request',
            'response',
            'context',
            'runtime',
            'accounts',
            'selection',
            'JSON',
          }.contains(token)
        ? TextStyle(color: palette.route, fontWeight: FontWeight.w600)
        : TextStyle(color: palette.text, fontWeight: FontWeight.w600);
    spans.add(TextSpan(text: token, style: tokenStyle));
    offset = match.end;
  }
  if (offset < source.length) {
    spans.add(TextSpan(text: source.substring(offset)));
  }
  return TextSpan(style: style, children: spans);
}

final class JavaScriptEditingController extends TextEditingController {
  JavaScriptEditingController({super.text});

  void insertSnippet(String snippet) {
    final current = value;
    final selection = current.selection.isValid
        ? current.selection
        : TextSelection.collapsed(offset: current.text.length);
    final replacement =
        selection.start > 0 &&
            !RegExp(r'\s').hasMatch(current.text[selection.start - 1])
        ? ' $snippet'
        : snippet;
    final next = current.text.replaceRange(
      selection.start,
      selection.end,
      replacement,
    );
    value = current.copyWith(
      text: next,
      selection: TextSelection.collapsed(
        offset: selection.start + replacement.length,
      ),
      composing: TextRange.empty,
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => javaScriptTextSpan(context, text, style: style);
}
