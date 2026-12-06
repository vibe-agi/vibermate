import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'account_selector_editor.dart';
import 'built_in_script_templates.g.dart';
import 'deletion_dialog.dart';
import 'environment_editing.dart';
import 'launch_command.dart';
import 'message_transform_editor.dart';
import 'routing_agent_label.dart';
import 'routing_set_name.dart';
import 'script_settings_helper.dart';
import 'session_title_helper.dart';
import 'workbench_controller.dart';

const _builtInExamplesId = '__built_in_examples__';
const _builtInSelectorExamplesId = '__built_in_selector_examples__';

final class CodeLibraryView extends StatefulWidget {
  const CodeLibraryView({
    required this.controller,
    required this.copy,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<CodeLibraryView> createState() => _CodeLibraryViewState();
}

final class _CodeLibraryViewState extends State<CodeLibraryView> {
  CodeLibraryCatalog? _catalog;
  String? _selectedTransformId;
  String? _selectedSelectorId;
  CodeLibraryTransformRevision? _viewingTransformRevision;
  CodeLibraryAccountSelectorRevision? _viewingSelectorRevision;
  bool _loadingRevision = false;
  double _masterWidth = ViberMetrics.masterPaneWidth;
  String? _errorKey;
  String? _errorDetail;
  bool _loading = true;
  bool _mutating = false;
  int _lastManualRefreshGeneration = 0;
  String _testWireProtocol = 'anthropic_messages';
  _LibraryKind _kind = _LibraryKind.transforms;

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _lastManualRefreshGeneration = widget.controller.manualRefreshGeneration;
    widget.controller.addListener(_onControllerChanged);
    _testWireProtocol =
        widget.controller.capturedMessageTransformSample?.wireProtocol ??
        _testWireProtocol;
    unawaited(_load());
    scheduleMicrotask(() {
      if (mounted) unawaited(widget.controller.refreshScriptActivity());
    });
  }

  @override
  void didUpdateWidget(covariant CodeLibraryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastManualRefreshGeneration = widget.controller.manualRefreshGeneration;
      unawaited(_load());
      scheduleMicrotask(() {
        if (mounted) unawaited(widget.controller.refreshScriptActivity());
      });
    } else {
      _onControllerChanged();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final generation = widget.controller.manualRefreshGeneration;
    if (generation == _lastManualRefreshGeneration) return;
    _lastManualRefreshGeneration = generation;
    // Reload only the script lists; never touch an open editor dialog or
    // unsaved draft (`shell-9`).
    unawaited(_load(preserveCurrent: true));
    unawaited(widget.controller.refreshScriptActivity());
  }

  Future<void> _load({bool preserveCurrent = false}) async {
    setState(() {
      if (!preserveCurrent || _catalog == null) {
        _loading = true;
      }
      _errorKey = null;
      _errorDetail = null;
    });
    try {
      final catalog = await widget.controller.codeLibrary(refresh: true);
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _loading = false;
        final selectedExists =
            _selectedTransformId == _builtInExamplesId ||
            catalog.transforms.any((item) => item.id == _selectedTransformId);
        if (!selectedExists) {
          _selectedTransformId = catalog.transforms.firstOrNull?.id;
          _viewingTransformRevision = null;
        }
        final selectedSelectorExists =
            _selectedSelectorId == _builtInSelectorExamplesId ||
            catalog.accountSelectors.any(
              (item) => item.id == _selectedSelectorId,
            );
        if (!selectedSelectorExists) {
          _selectedSelectorId = catalog.accountSelectors.firstOrNull?.id;
          _viewingSelectorRevision = null;
        }
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorKey = 'code_library.error.load';
        _errorDetail = error.toString();
      });
    }
  }

  CodeLibraryTransformRevision? get _selected {
    if (_selectedTransformId == _builtInExamplesId) return null;
    return _catalog?.transforms
        .where((item) => item.id == _selectedTransformId)
        .firstOrNull;
  }

  CodeLibraryAccountSelectorRevision? get _selectedSelector {
    if (_selectedSelectorId == _builtInSelectorExamplesId) return null;
    return _catalog?.accountSelectors
        .where((item) => item.id == _selectedSelectorId)
        .firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          title: copy('code_library.title'),
          help: copy('code_library.subtitle'),
          summary: copy('code_library.subtitle'),
          copy: copy,
          trailing: _newScriptMenu(context),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: CompactSegmentedControl<_LibraryKind>(
                expanded: true,
                segments: [
                  CompactSegment(
                    value: _LibraryKind.transforms,
                    label: copy('code_library.kind.transforms'),
                    icon: Icons.data_object_rounded,
                  ),
                  CompactSegment(
                    value: _LibraryKind.accountSelectors,
                    label: copy('code_library.kind.account_selectors'),
                    icon: Icons.account_tree_outlined,
                  ),
                ],
                selected: _kind,
                onSelected: (value) => setState(() => _kind = value),
              ),
            ),
          ),
        ),
        const Divider(height: 1),
        if (_errorKey case final errorKey?)
          _LibraryFailureNotice(
            message: copy(errorKey),
            detail: _errorDetail,
            copy: copy,
            onRetry: () => unawaited(_load()),
          ),
        if (_kind == _LibraryKind.transforms)
          if (widget.controller.capturedMessageTransformSample
              case final captured?)
            _CapturedSampleBanner(
              captured: captured,
              label: _formatCapturedSample(captured),
              copy: copy,
              onClear: () =>
                  setState(widget.controller.clearMessageTransformSample),
            ),
        Expanded(child: _body(context)),
      ],
    );
  }

  Widget _newScriptMenu(BuildContext context) {
    final colors = context.viberColors;
    return PopupMenuButton<_LibraryAction>(
      key: const Key('code-library-add'),
      tooltip: copy('code_library.new_menu'),
      enabled: !_mutating,
      position: PopupMenuPosition.under,
      onSelected: (action) => switch (action) {
        _LibraryAction.transform => unawaited(_createTransform()),
        _LibraryAction.accountSelector => unawaited(_createAccountSelector()),
        _LibraryAction.browseExamples => setState(() {
          _kind = _LibraryKind.transforms;
          _selectedTransformId = _builtInExamplesId;
          _viewingTransformRevision = null;
        }),
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          key: const Key('code-library-create-transform-menu'),
          value: _LibraryAction.transform,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.data_object_rounded, size: 15),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  copy('code_library.transform.create'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          key: const Key('code-library-create-selector-menu'),
          value: _LibraryAction.accountSelector,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.account_tree_outlined, size: 15),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  copy('code_library.selector.create'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          key: const Key('code-library-browse-examples-menu'),
          value: _LibraryAction.browseExamples,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.auto_awesome_outlined, size: 15),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  copy('code_library.browse_examples'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
      child: AbsorbPointer(
        child: FilledButton(
          onPressed: _mutating ? null : () {},
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, ViberMetrics.controlHeight),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            backgroundColor: _mutating ? colors.divider : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.add_rounded, size: 15),
              const SizedBox(width: 5),
              Text(copy('code_library.new_menu')),
              const SizedBox(width: 2),
              const Icon(Icons.arrow_drop_down_rounded, size: 17),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return CompactLoadingMessage(label: copy('common.loading'));
    }
    final catalog = _catalog;
    if (catalog == null) return const SizedBox.shrink();
    if (_kind == _LibraryKind.accountSelectors) {
      return _accountSelectorBody(catalog);
    }
    final addedStarters = _detectAddedTransformStarters(catalog.transforms);
    if (catalog.transforms.isEmpty) {
      return _StarterGallery(
        copy: copy,
        wireProtocol: _testWireProtocol,
        enabled: !_mutating,
        addedStarters: addedStarters,
        onStartBlank: () => unawaited(_createTransform()),
        onUse: (starter) => unawaited(_previewTransformStarter(starter)),
        onViewCode: (starter) => unawaited(_previewTransformStarter(starter)),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final showExamples = _selectedTransformId == _builtInExamplesId;
        final current = _selected;
        final viewing =
            _viewingTransformRevision != null &&
                _viewingTransformRevision!.id == current?.id
            ? _viewingTransformRevision
            : null;
        final detail = showExamples
            ? _StarterGallery(
                copy: copy,
                wireProtocol: _testWireProtocol,
                enabled: !_mutating,
                addedStarters: addedStarters,
                onStartBlank: () => unawaited(_createTransform()),
                onUse: (starter) =>
                    unawaited(_previewTransformStarter(starter)),
                onViewCode: (starter) =>
                    unawaited(_previewTransformStarter(starter)),
              )
            : _LibraryDetail(
                controller: widget.controller,
                transform: viewing ?? current,
                latestRevision: current?.revision,
                viewingHistorical: viewing != null,
                loadingRevision: _loadingRevision,
                activity: current == null
                    ? null
                    : widget.controller.scriptActivity?.forScript(current.id),
                activityWindow: widget.controller.scriptActivity,
                usage: current == null
                    ? const []
                    : scriptUsage(
                        widget.controller.data?.environments ?? const [],
                        current.id,
                        copy: copy,
                      ),
                copy: copy,
                enabled: !_mutating,
                onEdit: current == null
                    ? null
                    : () => unawaited(_edit(current)),
                onTurnOn: current == null
                    ? null
                    : () => unawaited(_showTurnOnDialog(current)),
                onTurnOff: current == null
                    ? null
                    : () =>
                          unawaited(_showTurnOnDialog(current, turnOff: true)),
                onUpdateEnvironment: current == null
                    ? null
                    : (envId) => _openRoutingUpdateForTransform(current, envId),
                onReviewTemplate: current == null
                    ? null
                    : (template) => unawaited(
                        _edit(
                          current,
                          initialPolicy: TrafficTransformPolicy(
                            requestJavaScript: preserveScriptSettingsOnUpdate(
                              currentSource: current.policy.requestJavaScript,
                              updatedTemplate: template.request,
                            ),
                            responseJavaScript: template.response,
                          ),
                        ),
                      ),
                onSelectRevision: current == null
                    ? null
                    : (rev) =>
                          unawaited(_selectTransformRevision(current, rev)),
                onBackToCurrent: () =>
                    setState(() => _viewingTransformRevision = null),
                onRename: current == null
                    ? null
                    : () => unawaited(_renameTransform(current)),
                onRemove: current == null
                    ? null
                    : () => unawaited(_removeTransform(current)),
              );
        if (constraints.maxWidth < 680) {
          return Column(
            children: [
              _compactDirectoryStrip(
                context,
                catalog: catalog,
                kind: _LibraryKind.transforms,
                selectedId: _selectedTransformId,
                onSelected: (id) => setState(() {
                  _selectedTransformId = id;
                  _viewingTransformRevision = null;
                }),
              ),
              Expanded(child: detail),
            ],
          );
        }
        final clampedWidth = _masterWidth
            .clamp(
              ViberMetrics.masterPaneMinWidth,
              math.min(
                ViberMetrics.masterPaneMaxWidth,
                constraints.maxWidth * 0.45,
              ),
            )
            .toDouble();
        return Row(
          children: [
            SizedBox(
              width: clampedWidth,
              child: _LibraryTree(
                catalog: catalog,
                kind: _LibraryKind.transforms,
                selectedId: _selectedTransformId,
                copy: copy,
                onSelected: (id) => setState(() {
                  _selectedTransformId = id;
                  _viewingTransformRevision = null;
                }),
              ),
            ),
            WorkbenchPaneDivider(
              onDrag: (delta) => setState(() {
                _masterWidth = (_masterWidth + delta)
                    .clamp(
                      ViberMetrics.masterPaneMinWidth,
                      ViberMetrics.masterPaneMaxWidth,
                    )
                    .toDouble();
              }),
              label: copy('common.resize_directory'),
            ),
            Expanded(child: detail),
          ],
        );
      },
    );
  }

  Widget _accountSelectorBody(CodeLibraryCatalog catalog) {
    if (catalog.accountSelectors.isEmpty) {
      return _AccountSelectorStarterGallery(
        copy: copy,
        enabled: !_mutating,
        onUse: (starter) => unawaited(_previewAccountSelectorStarter(starter)),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final showExamples = _selectedSelectorId == _builtInSelectorExamplesId;
        final current = _selectedSelector;
        final viewing =
            _viewingSelectorRevision != null &&
                _viewingSelectorRevision!.id == current?.id
            ? _viewingSelectorRevision
            : null;
        final detail = showExamples
            ? _AccountSelectorStarterGallery(
                copy: copy,
                enabled: !_mutating,
                onUse: (starter) =>
                    unawaited(_previewAccountSelectorStarter(starter)),
              )
            : _AccountSelectorDetail(
                controller: widget.controller,
                selector: viewing ?? current,
                latestRevision: current?.revision,
                viewingHistorical: viewing != null,
                loadingRevision: _loadingRevision,
                usage: current == null
                    ? const []
                    : selectorUsage(
                        widget.controller.data?.environments ?? const [],
                        current.id,
                        copy: copy,
                      ),
                copy: copy,
                enabled: !_mutating,
                onEdit: current == null
                    ? null
                    : () => unawaited(_editAccountSelector(current)),
                onSelectRevision: current == null
                    ? null
                    : (rev) => unawaited(_selectSelectorRevision(current, rev)),
                onBackToCurrent: () =>
                    setState(() => _viewingSelectorRevision = null),
                onRename: current == null
                    ? null
                    : () => unawaited(_renameSelector(current)),
                onRemove: current == null
                    ? null
                    : () => unawaited(_removeSelector(current)),
              );
        if (constraints.maxWidth < 680) {
          return Column(
            children: [
              _compactDirectoryStrip(
                context,
                catalog: catalog,
                kind: _LibraryKind.accountSelectors,
                selectedId: _selectedSelectorId,
                onSelected: (id) => setState(() {
                  _selectedSelectorId = id;
                  _viewingSelectorRevision = null;
                }),
              ),
              Expanded(child: detail),
            ],
          );
        }
        final clampedWidth = _masterWidth
            .clamp(
              ViberMetrics.masterPaneMinWidth,
              math.min(
                ViberMetrics.masterPaneMaxWidth,
                constraints.maxWidth * 0.45,
              ),
            )
            .toDouble();
        return Row(
          children: [
            SizedBox(
              width: clampedWidth,
              child: _LibraryTree(
                catalog: catalog,
                kind: _LibraryKind.accountSelectors,
                selectedId: _selectedSelectorId,
                copy: copy,
                onSelected: (id) => setState(() {
                  _selectedSelectorId = id;
                  _viewingSelectorRevision = null;
                }),
              ),
            ),
            WorkbenchPaneDivider(
              onDrag: (delta) => setState(() {
                _masterWidth = (_masterWidth + delta)
                    .clamp(
                      ViberMetrics.masterPaneMinWidth,
                      ViberMetrics.masterPaneMaxWidth,
                    )
                    .toDouble();
              }),
              label: copy('common.resize_directory'),
            ),
            Expanded(child: detail),
          ],
        );
      },
    );
  }

  Widget _compactDirectoryStrip(
    BuildContext context, {
    required CodeLibraryCatalog catalog,
    required _LibraryKind kind,
    required String? selectedId,
    required ValueChanged<String> onSelected,
  }) {
    final colors = context.viberColors;
    Widget chip({
      required Key key,
      required String label,
      required bool selected,
      required VoidCallback onTap,
      IconData? icon,
    }) => InkWell(
      key: key,
      onTap: onTap,
      borderRadius: ViberMetrics.controlRadius,
      child: Container(
        height: ViberMetrics.compactControlHeight,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? colors.selection : colors.panelRaised,
          border: Border.all(color: selected ? colors.route : colors.divider),
          borderRadius: ViberMetrics.controlRadius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13,
                color: selected ? colors.route : colors.textMuted,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: selected ? colors.route : colors.text,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );

    final isTransforms = kind == _LibraryKind.transforms;
    final builtInKey = isTransforms
        ? _builtInExamplesId
        : _builtInSelectorExamplesId;
    return CompactDirectoryStrip(
      items: [
        chip(
          key: Key(
            isTransforms
                ? 'code-library-built-in-examples'
                : 'code-library-selector-built-in-examples',
          ),
          icon: Icons.auto_awesome_outlined,
          label: copy('code_library.starters.title'),
          selected: selectedId == builtInKey,
          onTap: () => onSelected(builtInKey),
        ),
        if (isTransforms)
          for (final transform in catalog.transforms)
            chip(
              key: Key('code-library-transform-${transform.id}'),
              label: transform.displayName,
              selected: transform.id == selectedId,
              onTap: () => onSelected(transform.id),
            )
        else
          for (final selector in catalog.accountSelectors)
            chip(
              key: Key('code-library-selector-${selector.id}'),
              label: selector.displayName,
              selected: selector.id == selectedId,
              onTap: () => onSelected(selector.id),
            ),
      ],
    );
  }

  Future<CodeLibraryCatalog?> _ensureCollection() async {
    final catalog = _catalog;
    if (catalog == null || catalog.collections.isNotEmpty) return catalog;
    await _mutate(
      () => widget.controller.createCodeLibraryCollection(
        displayName: copy('code_library.default_collection'),
      ),
    );
    return _catalog;
  }

  /// Generates a fresh copy policy for [starter], replacing Hide agent IDs'
  /// public placeholder with a random 32-character private key (`scripts-2`).
  TrafficTransformPolicy _freshStarterPolicy(
    _TransformStarter starter,
    String wireProtocol,
  ) {
    final base = _starterPolicy(starter, wireProtocol);
    if (starter == _TransformStarter.agentIds) {
      final parsed = parseHideAgentIdsSettings(base.requestJavaScript);
      if (parsed != null) {
        return TrafficTransformPolicy(
          requestJavaScript: applyHideAgentIdsSettings(
            base.requestJavaScript,
            parsed.copyWith(key: generatePrivateAgentIdKey()),
          ),
          responseJavaScript: base.responseJavaScript,
        );
      }
    }
    return base;
  }

  /// One-step create and publish directly from a built-in example (`scripts-5`),
  /// followed immediately by the Turn on dialog (`scripts-1`).
  Future<void> _previewTransformStarter(_TransformStarter starter) async {
    final catalog = await _ensureCollection();
    if (!mounted) return;
    if (catalog == null || catalog.collections.isEmpty) return;
    var chosenName = _starterLabel(copy, starter);
    var chosenCollectionId = catalog.collections.first.id;
    final initialPolicy = _freshStarterPolicy(starter, _testWireProtocol);
    final captured = _capturedFor(_testWireProtocol);
    final policy = await Navigator.of(context).push<TrafficTransformPolicy>(
      MaterialPageRoute(
        builder: (context) => MessageTransformEditorDialog(
          planId: 'starter-preview-${starter.name}',
          displayName: chosenName,
          wireProtocol: _testWireProtocol,
          initial: initialPolicy,
          initialSample:
              captured?.sample ??
              _starterTestSample(starter, _testWireProtocol),
          initialSampleExchangeId: captured?.exchangeId,
          initialSampleLabel: captured != null
              ? _formatCapturedSample(captured)
              : null,
          formatCapturedSample: _formatCapturedSample,
          copy: copy,
          testTransform: widget.controller.testMessageTransform,
          pickCapturedSample: _pickCapturedSample,
          onTestWireProtocolChanged: _rememberTestWireProtocol,
          sampleForWireProtocol: (wireProtocol) =>
              _starterTestSample(starter, wireProtocol),
          starterPolicyForProtocol: (wireProtocol) =>
              _freshStarterPolicy(starter, wireProtocol),
          editableName: true,
          collections: catalog.collections,
          initialCollectionId: chosenCollectionId,
          onDraftMetadata: (name, collectionId) {
            chosenName = name;
            chosenCollectionId = collectionId;
          },
          primaryActionLabel: copy('code_library.starters.use'),
          headerDetail: copy(_starterDetailKey(starter)),
        ),
      ),
    );
    if (policy == null || !mounted) return;
    CodeLibraryTransformRevision? created;
    await _mutate(() async {
      created = await widget.controller.createCodeLibraryTransform(
        collectionId: chosenCollectionId,
        displayName: chosenName,
        policy: policy,
      );
      _selectedTransformId = created!.id;
      _viewingTransformRevision = null;
      return created;
    });
    if (created != null && mounted) {
      await _showTurnOnDialog(created!);
    }
  }

  Future<void> _previewAccountSelectorStarter(
    _AccountSelectorStarter starter,
  ) async {
    final policy = await Navigator.of(context).push<AccountSelectorPolicy>(
      MaterialPageRoute(
        builder: (context) => AccountSelectorEditorDialog(
          selectorId: 'starter-preview-${starter.name}',
          title: _accountSelectorStarterLabel(copy, starter),
          initial: _accountSelectorStarterPolicy(starter),
          availableAccounts: widget.controller.data?.accounts ?? const [],
          copy: copy,
          testSelector: widget.controller.testAccountSelector,
          primaryActionLabel: copy('code_library.starters.use'),
          headerDetail: copy(
            'code_library.selector.starter.${starter.name}.detail',
          ),
        ),
      ),
    );
    if (policy != null && mounted) {
      await _createAccountSelector(
        initialStarter: starter,
        initialPolicy: policy,
      );
    }
  }

  Future<void> _createTransform({
    _TransformStarter initialStarter = _TransformStarter.blank,
    bool starterLocked = false,
    TrafficTransformPolicy? initialPolicy,
  }) async {
    final catalog = await _ensureCollection();
    if (!mounted) return;
    if (catalog == null || catalog.collections.isEmpty) return;
    final availableCatalog = catalog;
    final draft = await showDialog<_TransformDraft>(
      context: context,
      builder: (context) => _TransformDraftDialog(
        collections: availableCatalog.collections,
        initialWireProtocol:
            widget.controller.capturedMessageTransformSample?.wireProtocol ??
            _testWireProtocol,
        initialStarter: initialStarter,
        starterLocked: starterLocked,
        initialPolicy: initialPolicy,
        freshStarterPolicy: _freshStarterPolicy,
        copy: copy,
      ),
    );
    if (draft == null || !mounted) return;
    final captured = _capturedFor(draft.wireProtocol);
    final policy = await Navigator.of(context).push<TrafficTransformPolicy>(
      MaterialPageRoute(
        builder: (context) => MessageTransformEditorDialog(
          planId: 'new-transform',
          displayName: draft.displayName,
          wireProtocol: draft.wireProtocol,
          initial: draft.policy,
          initialSample:
              captured?.sample ??
              _starterTestSample(draft.starter, draft.wireProtocol),
          initialSampleExchangeId: captured?.exchangeId,
          initialSampleLabel: captured != null
              ? _formatCapturedSample(captured)
              : null,
          formatCapturedSample: _formatCapturedSample,
          sampleForWireProtocol: (wp) => _starterTestSample(draft.starter, wp),
          copy: copy,
          testTransform: widget.controller.testMessageTransform,
          pickCapturedSample: _pickCapturedSample,
          onTestWireProtocolChanged: _rememberTestWireProtocol,
          primaryActionLabel: copy('code_library.create_publish'),
        ),
      ),
    );
    if (policy == null || !mounted) return;
    CodeLibraryTransformRevision? created;
    await _mutate(() async {
      created = await widget.controller.createCodeLibraryTransform(
        collectionId: draft.collectionId,
        displayName: draft.displayName,
        policy: policy,
      );
      _selectedTransformId = created!.id;
      _viewingTransformRevision = null;
      _testWireProtocol = draft.wireProtocol;
      return created;
    });
    if (created != null && mounted) {
      await _showTurnOnDialog(created!);
    }
  }

  Future<void> _edit(
    CodeLibraryTransformRevision current, {
    TrafficTransformPolicy? initialPolicy,
  }) async {
    final captured = _capturedFor(_testWireProtocol);
    final policy = await Navigator.of(context).push<TrafficTransformPolicy>(
      MaterialPageRoute(
        builder: (context) => MessageTransformEditorDialog(
          planId: current.id,
          displayName: current.displayName,
          baseRevision: current.revision,
          wireProtocol: _testWireProtocol,
          initial: initialPolicy ?? current.policy,
          initialSample: captured?.sample,
          initialSampleExchangeId: captured?.exchangeId,
          initialSampleLabel: captured != null
              ? _formatCapturedSample(captured)
              : null,
          formatCapturedSample: _formatCapturedSample,
          copy: copy,
          testTransform: widget.controller.testMessageTransform,
          pickCapturedSample: _pickCapturedSample,
          onTestWireProtocolChanged: _rememberTestWireProtocol,
          primaryActionLabel: copy('code_library.publish_revision'),
        ),
      ),
    );
    if (policy == null || !mounted) return;
    CodeLibraryTransformRevision? published;
    await _mutate(() async {
      published = await widget.controller.publishCodeLibraryTransform(
        id: current.id,
        expectedRevision: current.revision,
        collectionId: current.collectionId,
        displayName: current.displayName,
        policy: policy,
      );
      _viewingTransformRevision = null;
      return published;
    });
    if (published != null && mounted) {
      await _promptUpdateOutdatedSets(published!);
    }
  }

  Future<void> _promptUpdateOutdatedSets(
    CodeLibraryTransformRevision published,
  ) async {
    final environments = widget.controller.data?.environments ?? const [];
    final usage = scriptUsage(environments, published.id, copy: copy);
    final outdated = usage
        .where(
          (entry) =>
              !_isSystemOwned(environments, entry.environmentId) &&
              entry.revisions.any((rev) => rev < published.revision),
        )
        .toList(growable: false);
    if (outdated.isEmpty) return;
    final chosenEnvironmentId = await showUpdateUsedInRoutingSetsSheet(
      context,
      copy: copy,
      publishedRevision: published.revision,
      targets: [
        for (final entry in outdated)
          OutdatedRoutingSetTarget(
            environmentId: entry.environmentId,
            environmentName: routingSetDisplayName(
              entry.environmentId,
              entry.environmentName,
              copy,
            ),
            oldRevisions: (entry.revisions.toList()..sort()),
          ),
      ],
    );
    if (chosenEnvironmentId != null && mounted) {
      _openRoutingUpdateForTransform(published, chosenEnvironmentId);
    }
  }

  bool _isSystemOwned(
    List<EnvironmentRecord> environments,
    String environmentId,
  ) =>
      environments
          .where((env) => env.id == environmentId)
          .firstOrNull
          ?.systemOwned ??
      false;

  /// Replaces any older version of [transform] inside [environmentId]'s
  /// protocol plans in place (preserving execution order) and jumps straight
  /// into Routing's Impact Review (`scripts-1`/`scripts-3`).
  void _openRoutingUpdateForTransform(
    CodeLibraryTransformRevision transform,
    String environmentId,
  ) {
    final env = (widget.controller.data?.environments ?? const [])
        .where((candidate) => candidate.id == environmentId)
        .firstOrNull;
    if (env == null || env.systemOwned) return;
    var updated = env.clientEndpoints;
    for (final endpoint in env.clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        if (!plan.transforms.any((t) => t.id == transform.id)) continue;
        final nextTransforms = plan.transforms
            .map((t) => t.id == transform.id ? transform : t)
            .toList(growable: false);
        updated = assignEnvironmentProtocolTransforms(
          endpoints: updated,
          clientEndpointId: endpoint.id,
          protocolPlanId: plan.id,
          transforms: nextTransforms,
        );
      }
    }
    widget.controller.openRoutingWithPendingEdit(
      PendingRoutingEdit(
        environmentId: env.id,
        clientEndpoints: updated,
        openReviewImmediately: true,
      ),
    );
  }

  Future<void> _showTurnOnDialog(
    CodeLibraryTransformRevision transform, {
    bool turnOff = false,
  }) async {
    final environments = widget.controller.data?.environments ?? const [];
    final editableSets = environments
        .where((env) => !env.systemOwned)
        .toList(growable: false);
    final result = await showDialog<_TurnOnResult>(
      context: context,
      builder: (context) => _TurnOnScriptDialog(
        controller: widget.controller,
        transform: transform,
        editableSets: editableSets,
        turnOff: turnOff,
        copy: copy,
      ),
    );
    if (result == null || !mounted) return;
    if (result.createNewSet) {
      final nonceBase = 'script${DateTime.now().microsecondsSinceEpoch}';
      var endpoints = <EnvironmentClientEndpoint>[];
      final defaults = [
        (
          Uri.parse('https://api.anthropic.com'),
          'anthropic_messages',
          'claude',
        ),
        (Uri.parse('https://api.openai.com'), 'openai_responses', 'codexapi'),
        (Uri.parse('https://chatgpt.com'), 'openai_responses', 'codexweb'),
      ];
      for (final (origin, protocol, suffix) in defaults) {
        endpoints = appendEnvironmentOriginalDestination(
          endpoints: endpoints,
          clientOrigin: origin,
          clientProtocol: protocol,
          identityNonce: '$nonceBase$suffix',
        );
      }
      for (final endpoint in List.of(endpoints)) {
        for (final plan in endpoint.protocolPlans) {
          endpoints = assignEnvironmentProtocolTransforms(
            endpoints: endpoints,
            clientEndpointId: endpoint.id,
            protocolPlanId: plan.id,
            transforms: [transform],
          );
        }
      }
      widget.controller.openRoutingWithPendingEdit(
        PendingRoutingEdit(
          createNew: true,
          initialName: copy('code_library.turn_on.default_set_name'),
          clientEndpoints: endpoints,
        ),
      );
      return;
    }
    final env = editableSets
        .where((candidate) => candidate.id == result.environmentId)
        .firstOrNull;
    if (env == null) return;
    var updated = env.clientEndpoints;
    for (final endpoint in env.clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        final pathKey = '${endpoint.id}::${plan.id}';
        final ticked = result.selectedPathKeys.contains(pathKey);
        final hasScript = plan.transforms.any((t) => t.id == transform.id);
        if (!turnOff && ticked && !hasScript) {
          updated = assignEnvironmentProtocolTransforms(
            endpoints: updated,
            clientEndpointId: endpoint.id,
            protocolPlanId: plan.id,
            transforms: [...plan.transforms, transform],
          );
        } else if (turnOff && !ticked && hasScript) {
          updated = assignEnvironmentProtocolTransforms(
            endpoints: updated,
            clientEndpointId: endpoint.id,
            protocolPlanId: plan.id,
            transforms: plan.transforms
                .where((t) => t.id != transform.id)
                .toList(growable: false),
          );
        }
      }
    }
    widget.controller.openRoutingWithPendingEdit(
      PendingRoutingEdit(
        environmentId: env.id,
        clientEndpoints: updated,
        openReviewImmediately: true,
      ),
    );
  }

  Future<void> _selectTransformRevision(
    CodeLibraryTransformRevision current,
    int revision,
  ) async {
    if (revision == current.revision) {
      setState(() => _viewingTransformRevision = null);
      return;
    }
    setState(() => _loadingRevision = true);
    try {
      final loaded = await widget.controller.codeLibraryTransformRevision(
        current.id,
        revision,
      );
      if (!mounted) return;
      setState(() {
        _viewingTransformRevision = loaded;
        _loadingRevision = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingRevision = false;
        _errorKey = 'code_library.error.load';
        _errorDetail = error.toString();
      });
    }
  }

  Future<void> _selectSelectorRevision(
    CodeLibraryAccountSelectorRevision current,
    int revision,
  ) async {
    if (revision == current.revision) {
      setState(() => _viewingSelectorRevision = null);
      return;
    }
    setState(() => _loadingRevision = true);
    try {
      final loaded = await widget.controller.codeLibraryAccountSelectorRevision(
        current.id,
        revision,
      );
      if (!mounted) return;
      setState(() {
        _viewingSelectorRevision = loaded;
        _loadingRevision = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingRevision = false;
        _errorKey = 'code_library.error.load';
        _errorDetail = error.toString();
      });
    }
  }

  Future<void> _renameTransform(CodeLibraryTransformRevision current) async {
    final nextName = await _showRenameDialog(current.displayName);
    if (nextName == null || nextName == current.displayName || !mounted) return;
    await _mutate(
      () => widget.controller.publishCodeLibraryTransform(
        id: current.id,
        expectedRevision: current.revision,
        collectionId: current.collectionId,
        displayName: nextName,
        policy: current.policy,
      ),
    );
  }

  Future<void> _renameSelector(
    CodeLibraryAccountSelectorRevision current,
  ) async {
    final nextName = await _showRenameDialog(current.displayName);
    if (nextName == null || nextName == current.displayName || !mounted) return;
    await _mutate(
      () => widget.controller.publishCodeLibraryAccountSelector(
        id: current.id,
        expectedRevision: current.revision,
        collectionId: current.collectionId,
        displayName: nextName,
        policy: current.policy,
      ),
    );
  }

  Future<String?> _showRenameDialog(String initialName) => showDialog<String>(
    context: context,
    builder: (context) =>
        _RenameScriptDialog(initialName: initialName, copy: copy),
  );

  Future<void> _removeTransform(CodeLibraryTransformRevision current) async {
    final usage = scriptUsage(
      widget.controller.data?.environments ?? const [],
      current.id,
      copy: copy,
    );
    final blocker = usage.isEmpty
        ? null
        : copy.format('code_library.remove.in_use', {
            'sets': usage
                .map(
                  (u) => routingSetDisplayName(
                    u.environmentId,
                    u.environmentName,
                    copy,
                  ),
                )
                .join(', '),
          });
    final outcome = await showDialog<DeletionOutcome>(
      context: context,
      builder: (context) => DeletionConfirmation(
        title: copy.format('code_library.remove.title', {
          'name': current.displayName,
        }),
        subject: current.displayName,
        consequence: copy('code_library.remove.consequence'),
        confirmLabel: copy('code_library.remove.action'),
        blocker: blocker,
        copy: copy,
        onConfirm: () => widget.controller.deleteCodeLibraryTransform(
          id: current.id,
          expectedRevision: current.revision,
        ),
      ),
    );
    if (outcome?.deleted == true && mounted) {
      _viewingTransformRevision = null;
      await _load();
    }
  }

  Future<void> _removeSelector(
    CodeLibraryAccountSelectorRevision current,
  ) async {
    final usage = selectorUsage(
      widget.controller.data?.environments ?? const [],
      current.id,
      copy: copy,
    );
    final blocker = usage.isEmpty
        ? null
        : copy.format('code_library.remove.in_use', {
            'sets': usage
                .map(
                  (u) => routingSetDisplayName(
                    u.environmentId,
                    u.environmentName,
                    copy,
                  ),
                )
                .join(', '),
          });
    final outcome = await showDialog<DeletionOutcome>(
      context: context,
      builder: (context) => DeletionConfirmation(
        title: copy.format('code_library.remove.title', {
          'name': current.displayName,
        }),
        subject: current.displayName,
        consequence: copy('code_library.remove.consequence'),
        confirmLabel: copy('code_library.remove.action'),
        blocker: blocker,
        copy: copy,
        onConfirm: () => widget.controller.deleteCodeLibraryAccountSelector(
          id: current.id,
          expectedRevision: current.revision,
        ),
      ),
    );
    if (outcome?.deleted == true && mounted) {
      _viewingSelectorRevision = null;
      await _load();
    }
  }

  Future<void> _createAccountSelector({
    _AccountSelectorStarter initialStarter = _AccountSelectorStarter.loginUser,
    AccountSelectorPolicy? initialPolicy,
  }) async {
    final catalog = await _ensureCollection();
    if (!mounted) return;
    if (catalog == null || catalog.collections.isEmpty) return;
    final draft = await showDialog<_AccountSelectorDraft>(
      context: context,
      builder: (context) => _AccountSelectorDraftDialog(
        collections: catalog.collections,
        initialStarter: initialStarter,
        copy: copy,
      ),
    );
    if (draft == null || !mounted) return;
    final policy = await Navigator.of(context).push<AccountSelectorPolicy>(
      MaterialPageRoute(
        builder: (context) => AccountSelectorEditorDialog(
          selectorId: 'new-selector',
          title: draft.displayName,
          initial:
              initialPolicy ?? _accountSelectorStarterPolicy(initialStarter),
          availableAccounts: widget.controller.data?.accounts ?? const [],
          copy: copy,
          testSelector: widget.controller.testAccountSelector,
          primaryActionLabel: copy('code_library.create_publish'),
        ),
      ),
    );
    if (policy == null || !mounted) return;
    await _mutate(() async {
      final created = await widget.controller.createCodeLibraryAccountSelector(
        collectionId: draft.collectionId,
        displayName: draft.displayName,
        policy: policy,
      );
      _kind = _LibraryKind.accountSelectors;
      _selectedSelectorId = created.id;
      _viewingSelectorRevision = null;
      return created;
    });
  }

  Future<void> _editAccountSelector(
    CodeLibraryAccountSelectorRevision current,
  ) async {
    final policy = await Navigator.of(context).push<AccountSelectorPolicy>(
      MaterialPageRoute(
        builder: (context) => AccountSelectorEditorDialog(
          selectorId: current.id,
          title: current.displayName,
          initial: current.policy,
          availableAccounts: widget.controller.data?.accounts ?? const [],
          copy: copy,
          testSelector: widget.controller.testAccountSelector,
          primaryActionLabel: copy('code_library.publish_revision'),
        ),
      ),
    );
    if (policy == null || !mounted) return;
    await _mutate(() async {
      final published = await widget.controller
          .publishCodeLibraryAccountSelector(
            id: current.id,
            expectedRevision: current.revision,
            collectionId: current.collectionId,
            displayName: current.displayName,
            policy: policy,
          );
      _viewingSelectorRevision = null;
      return published;
    });
  }

  CapturedMessageTransformSample? _capturedFor(String wireProtocol) {
    final captured = widget.controller.capturedMessageTransformSample;
    return captured?.wireProtocol == wireProtocol ? captured : null;
  }

  String _formatCapturedSample(CapturedMessageTransformSample captured) {
    final captures = [
      ...widget.controller.runningCaptures,
      ...widget.controller.historicalCaptures,
    ];
    final selectedCapture = captures
        .where((c) => c.key == widget.controller.selectedCaptureKey)
        .firstOrNull;
    final occurredAt =
        captured.sample.runtime?.turnStartedAt ?? DateTime.now().toUtc();
    return formatCapturedSampleSource(selectedCapture, occurredAt, copy);
  }

  Future<CapturedMessageTransformSample?> _pickCapturedSample() =>
      showDialog<CapturedMessageTransformSample>(
        context: context,
        builder: (context) => _CapturedExchangePickerDialog(
          controller: widget.controller,
          copy: copy,
        ),
      );

  void _rememberTestWireProtocol(String value) {
    if (mounted && value != _testWireProtocol) {
      setState(() => _testWireProtocol = value);
    }
  }

  Future<void> _mutate(Future<Object?> Function() action) async {
    setState(() {
      _mutating = true;
      _errorKey = null;
      _errorDetail = null;
    });
    try {
      await action();
      if (mounted) await _load();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _errorKey = 'code_library.error.change';
        _errorDetail = error.toString();
      });
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }
}

Set<_TransformStarter> _detectAddedTransformStarters(
  List<CodeLibraryTransformRevision> transforms,
) {
  final added = <_TransformStarter>{};
  for (final item in transforms) {
    final templateMatch = _matchingScriptTemplate(item.policy);
    if (templateMatch != null) {
      switch (templateMatch.template.id) {
        case 'hide-local-identity':
          added.add(_TransformStarter.localIdentity);
        case 'hide-client-metadata':
          added.add(_TransformStarter.clientMetadata);
        case 'hide-agent-ids':
          added.add(_TransformStarter.agentIds);
      }
      continue;
    }
    for (final starter in const [
      _TransformStarter.blockSecrets,
      _TransformStarter.privateContacts,
      _TransformStarter.turnTime,
      _TransformStarter.replyLanguage,
      _TransformStarter.workspaceRules,
      _TransformStarter.responseModel,
    ]) {
      final candidate = _starterPolicy(starter, 'anthropic_messages');
      if (item.policy.requestJavaScript == candidate.requestJavaScript &&
          item.policy.responseJavaScript == candidate.responseJavaScript) {
        added.add(starter);
      }
    }
  }
  return added;
}

final class _RenameScriptDialog extends StatefulWidget {
  const _RenameScriptDialog({required this.initialName, required this.copy});

  final String initialName;
  final AppCopy copy;

  @override
  State<_RenameScriptDialog> createState() => _RenameScriptDialogState();
}

final class _RenameScriptDialogState extends State<_RenameScriptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName)
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final trimmed = _controller.text.trim();
    final canSubmit = trimmed.isNotEmpty && trimmed != widget.initialName;
    return AlertDialog(
      key: const Key('code-library-rename-dialog'),
      title: Text(copy('code_library.rename.title')),
      content: SizedBox(
        width: ViberMetrics.dialogCompactWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CompactLabeledControl(
              label: copy('code_library.name'),
              child: TextField(
                key: const Key('code-library-rename-input'),
                controller: _controller,
                autofocus: true,
                onSubmitted: (_) {
                  if (canSubmit) Navigator.of(context).pop(trimmed);
                },
              ),
            ),
            if (trimmed.isEmpty) ...[
              const SizedBox(height: 4),
              Text(
                copy('code_library.name.required'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('code-library-rename-confirm'),
          onPressed: canSubmit
              ? () => Navigator.of(context).pop(trimmed)
              : null,
          child: Text(copy('code_library.rename.action')),
        ),
      ],
    );
  }
}

final class _TurnOnResult {
  const _TurnOnResult({
    this.createNewSet = false,
    this.environmentId,
    this.selectedPathKeys = const {},
  });

  final bool createNewSet;
  final String? environmentId;
  final Set<String> selectedPathKeys;
}

final class _TurnOnScriptDialog extends StatefulWidget {
  const _TurnOnScriptDialog({
    required this.controller,
    required this.transform,
    required this.editableSets,
    required this.turnOff,
    required this.copy,
  });

  final WorkbenchController controller;
  final CodeLibraryTransformRevision transform;
  final List<EnvironmentRecord> editableSets;
  final bool turnOff;
  final AppCopy copy;

  @override
  State<_TurnOnScriptDialog> createState() => _TurnOnScriptDialogState();
}

final class _TurnOnScriptDialogState extends State<_TurnOnScriptDialog> {
  String? _selectedEnvId;
  final Set<String> _selectedPaths = {};

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    if (widget.editableSets.isNotEmpty) {
      final runningEnvIds = widget.controller.runningCaptures
          .map((c) => c.environment?.id)
          .whereType<String>()
          .toSet();
      EnvironmentRecord chosen;
      if (widget.turnOff) {
        chosen =
            widget.editableSets.where(_envUsesScript).firstOrNull ??
            widget.editableSets.first;
      } else {
        chosen =
            widget.editableSets
                .where((env) => runningEnvIds.contains(env.id))
                .firstOrNull ??
            widget.editableSets.first;
      }
      _selectEnvironment(chosen.id);
    }
  }

  bool _envUsesScript(EnvironmentRecord env) => env.clientEndpoints.any(
    (e) => e.protocolPlans.any(
      (p) => p.transforms.any((t) => t.id == widget.transform.id),
    ),
  );

  void _selectEnvironment(String envId) {
    _selectedEnvId = envId;
    _selectedPaths.clear();
    final env = widget.editableSets.where((e) => e.id == envId).firstOrNull;
    if (env == null) return;
    for (final endpoint in env.clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        final key = '${endpoint.id}::${plan.id}';
        final hasScript = plan.transforms.any(
          (t) => t.id == widget.transform.id,
        );
        if (widget.turnOff) {
          if (hasScript) _selectedPaths.add(key);
        } else {
          _selectedPaths.add(key);
        }
      }
    }
  }

  EnvironmentRecord? get _selectedEnv =>
      widget.editableSets.where((e) => e.id == _selectedEnvId).firstOrNull;

  bool _hasActionableChange(EnvironmentRecord env) {
    for (final endpoint in env.clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        final key = '${endpoint.id}::${plan.id}';
        final hasScript = plan.transforms.any(
          (t) => t.id == widget.transform.id,
        );
        final ticked = _selectedPaths.contains(key);
        if (!widget.turnOff && ticked && !hasScript) return true;
        if (widget.turnOff && !ticked && hasScript) return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final title = copy.format(
      widget.turnOff
          ? 'code_library.turn_off.title'
          : 'code_library.turn_on.title',
      {'name': widget.transform.displayName},
    );
    if (widget.editableSets.isEmpty) {
      return AlertDialog(
        key: const Key('code-library-turn-on-dialog'),
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: ViberMetrics.dialogCompactWidth,
          ),
          child: Text(copy('code_library.turn_on.only_builtin')),
        ),
        actions: [
          TextButton(
            key: const Key('code-library-turn-on-not-now'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(copy('code_library.turn_on.not_now')),
          ),
          FilledButton(
            key: const Key('code-library-turn-on-new-set'),
            onPressed: () => Navigator.of(
              context,
            ).pop(const _TurnOnResult(createNewSet: true)),
            child: Text(copy('code_library.turn_on.new_set')),
          ),
        ],
      );
    }

    final env = _selectedEnv!;
    final paths =
        <({EnvironmentClientEndpoint endpoint, EnvironmentProtocolPlan plan})>[
          for (final endpoint in env.clientEndpoints)
            for (final plan in endpoint.protocolPlans)
              (endpoint: endpoint, plan: plan),
        ];
    final runningOnSet = widget.controller.runningCaptures
        .where((c) => c.environment?.id == env.id)
        .length;
    final canContinue = _hasActionableChange(env);

    return AlertDialog(
      key: const Key('code-library-turn-on-dialog'),
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ViberMetrics.dialogStandardWidth,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                copy(
                  widget.turnOff
                      ? 'code_library.turn_off.detail'
                      : 'code_library.turn_on.detail',
                ),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 12),
              CompactLabeledControl(
                label: copy('code_library.turn_on.routing_set'),
                child: CompactSelectField<String>(
                  key: const Key('code-library-turn-on-set-select'),
                  initialValue: _selectedEnvId,
                  isExpanded: true,
                  items: [
                    for (final item in widget.editableSets)
                      DropdownMenuItem(
                        value: item.id,
                        child: Text(
                          routingSetDisplayName(item.id, item.name, copy),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _selectEnvironment(value));
                    }
                  },
                ),
              ),
              const SizedBox(height: 12),
              Text(
                copy('code_library.turn_on.paths'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
              if (paths.isEmpty)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.panelRaised,
                    borderRadius: ViberMetrics.controlRadius,
                  ),
                  child: Text(
                    copy('code_library.turn_on.no_paths'),
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
                  ),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.divider),
                    borderRadius: ViberMetrics.controlRadius,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, path) in paths.indexed) ...[
                        if (index > 0) const Divider(height: 1),
                        Builder(
                          builder: (context) {
                            final pathKey =
                                '${path.endpoint.id}::${path.plan.id}';
                            final alreadyOn = path.plan.transforms.any(
                              (t) => t.id == widget.transform.id,
                            );
                            final disabled = !widget.turnOff && alreadyOn;
                            final label = agentLabelForClientPlan(
                              path.endpoint.clientOrigin,
                              path.plan.clientProtocol,
                              copy,
                            );
                            final detail = alreadyOn && !widget.turnOff
                                ? '${path.endpoint.clientOrigin.host} · ${copy('code_library.turn_on.already_on')}'
                                : path.endpoint.clientOrigin.host;
                            return CompactCheckboxOption(
                              key: Key('code-library-turn-on-path-$index'),
                              value: disabled
                                  ? true
                                  : _selectedPaths.contains(pathKey),
                              label: label,
                              detail: detail,
                              onChanged: disabled
                                  ? null
                                  : (checked) => setState(() {
                                      if (checked) {
                                        _selectedPaths.add(pathKey);
                                      } else {
                                        _selectedPaths.remove(pathKey);
                                      }
                                    }),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                copy('code_library.turn_on.applies_note'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 8),
              LaunchCommandCard(
                controller: widget.controller,
                copy: copy,
                routingSetId: env.id,
                keyPrefix: 'turn-on-launch',
                lead: false,
                requirement: false,
                installHint: false,
              ),
              if (runningOnSet > 0) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('code-library-turn-on-open-sessions'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.controller.selectSection(
                        WorkbenchSection.captures,
                      );
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 14),
                    label: Text(copy('code_library.turn_on.open_sessions')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('code-library-turn-on-not-now'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy('code_library.turn_on.not_now')),
        ),
        FilledButton(
          key: const Key('code-library-turn-on-continue'),
          onPressed: canContinue
              ? () => Navigator.of(context).pop(
                  _TurnOnResult(
                    environmentId: env.id,
                    selectedPathKeys: Set.of(_selectedPaths),
                  ),
                )
              : null,
          child: Text(copy('common.continue')),
        ),
      ],
    );
  }
}

final class _CapturedExchangePickerDialog extends StatefulWidget {
  const _CapturedExchangePickerDialog({
    required this.controller,
    required this.copy,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_CapturedExchangePickerDialog> createState() =>
      _CapturedExchangePickerDialogState();
}

final class _CapturedExchangePickerDialogState
    extends State<_CapturedExchangePickerDialog> {
  String? _loadingExchangeId;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        key: const Key('code-library-captured-exchange-picker'),
        width: math.max(280, math.min(720, viewport.width - 48)),
        height: math.max(420, math.min(620, viewport.height - 48)),
        child: AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) => _content(context),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final copy = widget.copy;
    final controller = widget.controller;
    final running = [...controller.runningCaptures]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final historical = [...controller.historicalCaptures]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final captures = [...running, ...historical];
    final conversations = controller.captureConversations;
    final activities = [...controller.selectedActivities]
      ..sort((left, right) => right.occurredAt.compareTo(left.occurredAt));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
          child: Row(
            children: [
              Icon(
                Icons.history_rounded,
                size: 19,
                color: context.viberColors.route,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy('code_library.sample.picker.title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      copy('code_library.sample.picker.detail'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.viberColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: copy('common.dismiss'),
                onPressed: _loadingExchangeId == null
                    ? () => Navigator.of(context).pop()
                    : null,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final capture = _captureField(captures);
              final conversation = _conversationField(conversations);
              if (constraints.maxWidth < 560) {
                return Column(
                  children: [capture, const SizedBox(height: 10), conversation],
                );
              }
              return Row(
                children: [
                  Expanded(child: capture),
                  const SizedBox(width: 10),
                  Expanded(child: conversation),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            copy('code_library.sample.picker.calls'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              error,
              key: const Key('code-library-captured-exchange-error'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.viberColors.danger,
              ),
            ),
          ),
        Expanded(
          child: controller.captureActivitiesLoading
              ? const Center(child: CompactProgressIndicator())
              : activities.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      captures.isEmpty
                          ? copy('code_library.sample.picker.empty_captures')
                          : copy('code_library.sample.picker.empty_calls'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: context.viberColors.textMuted,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: activities.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) =>
                      _activityTile(context, activities[index]),
                ),
        ),
      ],
    );
  }

  Widget _captureField(List<CaptureRecord> captures) => CompactLabeledControl(
    label: widget.copy('code_library.sample.picker.capture'),
    child: CompactSelectField<String>(
      key: const Key('code-library-sample-capture'),
      initialValue:
          captures.any((c) => c.key == widget.controller.selectedCaptureKey)
          ? widget.controller.selectedCaptureKey
          : null,
      isExpanded: true,
      items: [
        for (final capture in captures)
          DropdownMenuItem(
            value: capture.key,
            child: Tooltip(
              message: capture.id,
              waitDuration: const Duration(milliseconds: 500),
              child: Text(
                formatSessionPickerLabel(capture, widget.copy),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
      onChanged: _loadingExchangeId == null
          ? (value) {
              if (value != null) {
                setState(() => _error = null);
                unawaited(widget.controller.selectCapture(value));
              }
            }
          : null,
    ),
  );

  Widget _conversationField(List<ConversationSummary> conversations) {
    final formatter = TimeFormat(widget.copy);
    return CompactLabeledControl(
      label: widget.copy('code_library.sample.picker.conversation'),
      child: CompactSelectField<String>(
        key: const Key('code-library-sample-conversation'),
        initialValue:
            conversations.any(
              (c) => c.key == widget.controller.selectedCaptureConversationKey,
            )
            ? widget.controller.selectedCaptureConversationKey
            : null,
        isExpanded: true,
        items: [
          for (final (index, conversation) in conversations.indexed)
            DropdownMenuItem(
              value: conversation.key,
              child: Text(
                '${captureConversationTitle(widget.copy, conversation, index)} · ${formatter.compact(conversation.firstObservedAt)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: _loadingExchangeId == null
            ? (value) {
                if (value != null) {
                  setState(() => _error = null);
                  unawaited(widget.controller.selectCaptureConversation(value));
                }
              }
            : null,
      ),
    );
  }

  Widget _activityTile(BuildContext context, ActivityRecord activity) {
    final loading = _loadingExchangeId == activity.id;
    final preview = activity.requestPreview?.text;
    final timeLabel = TimeFormat(widget.copy).compact(activity.occurredAt);
    return Material(
      color: context.viberColors.panelRaised.withValues(alpha: 0.42),
      borderRadius: ViberMetrics.controlRadius,
      child: ListTile(
        key: Key('code-library-real-exchange-${activity.id}'),
        enabled: _loadingExchangeId == null,
        dense: true,
        leading: const Icon(Icons.chat_bubble_outline_rounded, size: 17),
        title: Text(
          preview == null || preview.isEmpty ? activity.title : preview,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(timeLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: loading
            ? const CompactProgressIndicator()
            : const Icon(Icons.chevron_right_rounded, size: 18),
        onTap: _loadingExchangeId == null
            ? () => unawaited(_select(activity))
            : null,
      ),
    );
  }

  Future<void> _select(ActivityRecord activity) async {
    setState(() {
      _loadingExchangeId = activity.id;
      _error = null;
    });
    final captured = await widget.controller.loadMessageTransformSample(
      activity.id,
      activity: activity,
    );
    if (!mounted) return;
    if (captured != null) {
      Navigator.of(context).pop(captured);
      return;
    }
    setState(() {
      _loadingExchangeId = null;
      _error = widget.copy('code_library.sample.picker.unavailable');
    });
  }
}

final class _CapturedSampleBanner extends StatelessWidget {
  const _CapturedSampleBanner({
    required this.captured,
    required this.label,
    required this.copy,
    required this.onClear,
  });

  final CapturedMessageTransformSample captured;
  final String label;
  final AppCopy copy;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('code-library-captured-sample'),
    color: context.viberColors.selection.withValues(alpha: 0.38),
    padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
    child: Row(
      children: [
        Icon(
          Icons.science_outlined,
          size: 16,
          color: context.viberColors.route,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        IconButton(
          key: const Key('code-library-captured-sample-clear'),
          tooltip: copy('code_library.sample.clear'),
          onPressed: onClear,
          icon: const Icon(Icons.close, size: 16),
        ),
      ],
    ),
  );
}

enum _LibraryKind { transforms, accountSelectors }

enum _LibraryAction { transform, accountSelector, browseExamples }

final class _LibraryFailureNotice extends StatelessWidget {
  const _LibraryFailureNotice({
    required this.message,
    required this.detail,
    required this.copy,
    required this.onRetry,
  });

  final String message;
  final String? detail;
  final AppCopy copy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      InlineNotice(message: message, error: true),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            if (detail case final value?)
              Expanded(
                child: CompactDisclosure(
                  toggleKey: const Key('code-library-technical-details'),
                  label: copy('common.technical_details'),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: SelectableText(value, style: monoStyle),
                  ),
                ),
              )
            else
              const Spacer(),
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(copy('common.retry')),
            ),
          ],
        ),
      ),
    ],
  );
}

final class _StarterGallery extends StatelessWidget {
  const _StarterGallery({
    required this.copy,
    required this.wireProtocol,
    required this.enabled,
    required this.addedStarters,
    required this.onStartBlank,
    required this.onUse,
    required this.onViewCode,
  });

  final AppCopy copy;
  final String wireProtocol;
  final bool enabled;
  final Set<_TransformStarter> addedStarters;
  final VoidCallback onStartBlank;
  final ValueChanged<_TransformStarter> onUse;
  final ValueChanged<_TransformStarter> onViewCode;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 740),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy('code_library.starters.title'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        copy('code_library.starters.detail'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  key: const Key('code-library-starter-blank'),
                  onPressed: enabled ? onStartBlank : null,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: Text(copy('code_library.starters.blank_action')),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              copy('code_library.starters.group.privacy'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            _ExampleGrid(
              children: [
                for (final starter in const [
                  _TransformStarter.localIdentity,
                  _TransformStarter.clientMetadata,
                  _TransformStarter.agentIds,
                  _TransformStarter.blockSecrets,
                  _TransformStarter.privateContacts,
                ])
                  _StarterCard(
                    starter: starter,
                    wireProtocol: wireProtocol,
                    copy: copy,
                    enabled: enabled,
                    added: addedStarters.contains(starter),
                    onUse: () => onUse(starter),
                    onViewCode: () => onViewCode(starter),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              copy('code_library.starters.group.helpers'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            _ExampleGrid(
              children: [
                for (final starter in const [
                  _TransformStarter.turnTime,
                  _TransformStarter.replyLanguage,
                  _TransformStarter.workspaceRules,
                  _TransformStarter.responseModel,
                ])
                  _StarterCard(
                    starter: starter,
                    wireProtocol: wireProtocol,
                    copy: copy,
                    enabled: enabled,
                    added: addedStarters.contains(starter),
                    onUse: () => onUse(starter),
                    onViewCode: () => onViewCode(starter),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

final class _StarterCard extends StatelessWidget {
  const _StarterCard({
    required this.starter,
    required this.wireProtocol,
    required this.copy,
    required this.enabled,
    required this.added,
    required this.onUse,
    required this.onViewCode,
  });

  final _TransformStarter starter;
  final String wireProtocol;
  final AppCopy copy;
  final bool enabled;
  final bool added;
  final VoidCallback onUse;
  final VoidCallback onViewCode;

  @override
  Widget build(BuildContext context) {
    final policy = _starterPolicy(starter, wireProtocol);
    final requestStage = policy.requestJavaScript.isNotEmpty;
    final responseStage = policy.responseJavaScript.isNotEmpty;
    final stageLine = requestStage && responseStage
        ? copy('code_library.starters.stage.both')
        : copy(
            requestStage
                ? 'code_library.starters.stage.request'
                : 'code_library.starters.stage.response',
          );
    final (badgeText, badgeWarning) = switch (starter) {
      _TransformStarter.clientMetadata => (
        copy('code_library.starters.badge.needs_values'),
        true,
      ),
      _TransformStarter.workspaceRules => (
        copy('code_library.starters.badge.needs_instructions'),
        true,
      ),
      _TransformStarter.agentIds => (
        copy('code_library.starters.badge.private_key'),
        false,
      ),
      _ => (copy('code_library.starters.badge.works'), false),
    };
    final beforeAfter = switch (starter) {
      _TransformStarter.localIdentity => '/Users/alice → /__vmi1_home__',
      _TransformStarter.clientMetadata => 'User-Agent → your value',
      _TransformStarter.agentIds => 'device_id → private stand-in',
      _TransformStarter.blockSecrets => 'sk-ant-… → request stopped',
      _TransformStarter.privateContacts =>
        'alice@example.com → redacted-email-1@example.invalid',
      _TransformStarter.turnTime => 'Reply → [17:42] Reply',
      _TransformStarter.replyLanguage => 'System → Simplified Chinese',
      _TransformStarter.workspaceRules => 'work → your project note',
      _TransformStarter.responseModel => 'Reply → [model] Reply',
      _TransformStarter.blank => '',
    };
    return _ExampleCard(
      icon: switch (starter) {
        _TransformStarter.localIdentity => Icons.visibility_off_outlined,
        _TransformStarter.clientMetadata => Icons.fingerprint_outlined,
        _TransformStarter.agentIds => Icons.badge_outlined,
        _TransformStarter.blockSecrets => Icons.key_off_outlined,
        _TransformStarter.privateContacts => Icons.contact_page_outlined,
        _TransformStarter.turnTime => Icons.schedule_outlined,
        _TransformStarter.replyLanguage => Icons.translate_outlined,
        _TransformStarter.workspaceRules => Icons.workspaces_outline,
        _TransformStarter.responseModel => Icons.model_training_outlined,
        _TransformStarter.blank => Icons.add_rounded,
      },
      label: _starterLabel(copy, starter),
      statusBadge: added ? copy('code_library.starters.added') : badgeText,
      statusAdded: added,
      statusWarning: !added && badgeWarning,
      detail: copy(_starterDetailKey(starter)),
      beforeAfter: beforeAfter,
      stageLine: stageLine,
      actionKey: Key('code-library-starter-${starter.name}'),
      viewCodeKey: Key('code-library-starter-view-${starter.name}'),
      useLabel: copy('code_library.starters.use_this'),
      viewCodeLabel: copy('code_library.starters.view'),
      enabled: enabled,
      onUse: onUse,
      onViewCode: onViewCode,
    );
  }
}

final class _AccountSelectorStarterGallery extends StatelessWidget {
  const _AccountSelectorStarterGallery({
    required this.copy,
    required this.enabled,
    required this.onUse,
  });

  final AppCopy copy;
  final bool enabled;
  final ValueChanged<_AccountSelectorStarter> onUse;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy('code_library.selector.starters.title'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              copy('code_library.selector.starters.detail'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.viberColors.textMuted,
              ),
            ),
            const SizedBox(height: 16),
            _ExampleGrid(
              children: [
                for (final starter in _AccountSelectorStarter.values)
                  _ExampleCard(
                    icon: Icons.person_outline,
                    label: _accountSelectorStarterLabel(copy, starter),
                    statusBadge: copy(
                      'code_library.starters.badge.needs_values',
                    ),
                    statusAdded: false,
                    statusWarning: true,
                    detail: copy(
                      'code_library.selector.starter.${starter.name}.detail',
                    ),
                    beforeAfter: 'alice → account.team-a',
                    stageLine: copy('code_library.kind.account_selectors'),
                    actionKey: Key(
                      'code-library-selector-starter-${starter.name}',
                    ),
                    viewCodeKey: Key(
                      'code-library-selector-starter-view-${starter.name}',
                    ),
                    useLabel: copy('code_library.starters.use_this'),
                    viewCodeLabel: copy('code_library.starters.view'),
                    enabled: enabled,
                    onUse: () => onUse(starter),
                    onViewCode: () => onUse(starter),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

final class _ExampleGrid extends StatelessWidget {
  const _ExampleGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 900
          ? 3
          : constraints.maxWidth >= 620
          ? 2
          : 1;
      return Column(
        children: [
          for (var start = 0; start < children.length; start += columns) ...[
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) const SizedBox(width: 12),
                    Expanded(
                      child: start + column < children.length
                          ? children[start + column]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
            if (start + columns < children.length) const SizedBox(height: 12),
          ],
        ],
      );
    },
  );
}

final class _ExampleCard extends StatelessWidget {
  const _ExampleCard({
    required this.icon,
    required this.label,
    required this.statusBadge,
    required this.statusAdded,
    required this.statusWarning,
    required this.detail,
    required this.beforeAfter,
    required this.stageLine,
    required this.actionKey,
    required this.viewCodeKey,
    required this.useLabel,
    required this.viewCodeLabel,
    required this.enabled,
    required this.onUse,
    required this.onViewCode,
  });

  final IconData icon;
  final String label;
  final String statusBadge;
  final bool statusAdded;
  final bool statusWarning;
  final String detail;
  final String beforeAfter;
  final String stageLine;
  final Key actionKey;
  final Key viewCodeKey;
  final String useLabel;
  final String viewCodeLabel;
  final bool enabled;
  final VoidCallback onUse;
  final VoidCallback onViewCode;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final dotColor = statusAdded
        ? colors.verified
        : statusWarning
        ? colors.warning
        : null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border.all(color: colors.divider),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: 17, color: colors.route),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 175),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (dotColor != null) ...[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        statusBadge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: statusAdded
                              ? colors.verified
                              : colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            detail,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
          ),
          if (beforeAfter.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: colors.panelRaised,
                borderRadius: ViberMetrics.controlRadius,
              ),
              child: Text(
                beforeAfter,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle.copyWith(
                  fontSize: 11,
                  color: colors.textMuted,
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            stageLine,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.textFaint),
          ),
          const SizedBox(height: 10),
          const Spacer(),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                key: actionKey,
                onPressed: enabled ? onUse : null,
                child: Text(useLabel),
              ),
              TextButton.icon(
                key: viewCodeKey,
                onPressed: enabled ? onViewCode : null,
                icon: const Icon(Icons.code_rounded, size: 15),
                label: Text(viewCodeLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _LibraryTree extends StatelessWidget {
  const _LibraryTree({
    required this.catalog,
    required this.kind,
    required this.selectedId,
    required this.copy,
    required this.onSelected,
  });

  final CodeLibraryCatalog catalog;
  final _LibraryKind kind;
  final String? selectedId;
  final AppCopy copy;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final visibleCollections = catalog.collections
        .where((collection) {
          return kind == _LibraryKind.transforms
              ? catalog.transforms.any(
                  (item) => item.collectionId == collection.id,
                )
              : catalog.accountSelectors.any(
                  (item) => item.collectionId == collection.id,
                );
        })
        .toList(growable: false);
    if (visibleCollections.isEmpty) {
      return CenteredMessage(
        icon: Icons.data_object_rounded,
        title: copy('code_library.empty'),
        detail: copy('code_library.empty.detail'),
      );
    }
    final showCollectionNames = visibleCollections.length > 1;
    final isTransforms = kind == _LibraryKind.transforms;
    final builtInKey = isTransforms
        ? _builtInExamplesId
        : _builtInSelectorExamplesId;
    return ListView(
      key: Key('code-library-tree-${kind.name}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: [
        _directoryRow(
          context,
          key: Key(
            isTransforms
                ? 'code-library-built-in-examples'
                : 'code-library-selector-built-in-examples',
          ),
          icon: Icons.auto_awesome_outlined,
          title: copy('code_library.starters.title'),
          selected: selectedId == builtInKey,
          onTap: () => onSelected(builtInKey),
        ),
        const Divider(height: 12),
        for (final collection in visibleCollections) ...[
          if (showCollectionNames)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
              child: Text(
                collection.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ),
          if (isTransforms)
            for (final transform in catalog.transforms.where(
              (item) => item.collectionId == collection.id,
            ))
              _directoryRow(
                context,
                key: Key('code-library-transform-${transform.id}'),
                icon: Icons.data_object_rounded,
                title: transform.displayName,
                subtitle: copy.format('common.revision', {
                  'revision': transform.revision,
                }),
                selected: transform.id == selectedId,
                onTap: () => onSelected(transform.id),
              )
          else
            for (final selector in catalog.accountSelectors.where(
              (item) => item.collectionId == collection.id,
            ))
              _directoryRow(
                context,
                key: Key('code-library-selector-${selector.id}'),
                icon: Icons.account_tree_outlined,
                title: selector.displayName,
                subtitle: copy.format('common.revision', {
                  'revision': selector.revision,
                }),
                selected: selector.id == selectedId,
                onTap: () => onSelected(selector.id),
              ),
        ],
      ],
    );
  }

  Widget _directoryRow(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String title,
    String? subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colors = context.viberColors;
    return Material(
      color: selected ? colors.selection : Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: selected ? colors.route : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? colors.route : colors.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.titleSmall?.copyWith(color: colors.text),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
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

final class _LibraryDetail extends StatefulWidget {
  const _LibraryDetail({
    required this.controller,
    required this.transform,
    required this.latestRevision,
    required this.viewingHistorical,
    required this.loadingRevision,
    required this.activity,
    required this.activityWindow,
    required this.usage,
    required this.copy,
    required this.enabled,
    required this.onEdit,
    required this.onTurnOn,
    required this.onTurnOff,
    required this.onUpdateEnvironment,
    required this.onReviewTemplate,
    required this.onSelectRevision,
    required this.onBackToCurrent,
    required this.onRename,
    required this.onRemove,
  });

  final WorkbenchController controller;
  final CodeLibraryTransformRevision? transform;
  final int? latestRevision;
  final bool viewingHistorical;
  final bool loadingRevision;
  final List<ScriptUsage> usage;
  final ScriptTally? activity;
  final ScriptActivity? activityWindow;
  final AppCopy copy;
  final bool enabled;
  final VoidCallback? onEdit;
  final VoidCallback? onTurnOn;
  final VoidCallback? onTurnOff;
  final ValueChanged<String>? onUpdateEnvironment;
  final ValueChanged<_ScriptTemplate>? onReviewTemplate;
  final ValueChanged<int>? onSelectRevision;
  final VoidCallback? onBackToCurrent;
  final VoidCallback? onRename;
  final VoidCallback? onRemove;

  @override
  State<_LibraryDetail> createState() => _LibraryDetailState();
}

final class _LibraryDetailState extends State<_LibraryDetail> {
  int _codeStage = 0;

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final value = widget.transform;
    if (value == null) {
      return CenteredMessage(
        icon: Icons.data_object_rounded,
        title: copy('code_library.select'),
        detail: copy('code_library.select.detail'),
      );
    }
    final latestRev = widget.latestRevision ?? value.revision;
    final template = _matchingScriptTemplate(value.policy);
    final usesPlaceholderKey = usesPublicAgentIdPlaceholder(
      value.policy.requestJavaScript,
    );
    final reqLines = value.policy.requestJavaScript.isEmpty
        ? 0
        : value.policy.requestJavaScript.split('\n').length;
    final resLines = value.policy.responseJavaScript.isEmpty
        ? 0
        : value.policy.responseJavaScript.split('\n').length;
    final totalLines = reqLines + resLines;
    final showCodeLabel = totalLines == 1
        ? copy('code_library.detail.show_code_one')
        : copy.format('code_library.detail.show_code', {'count': totalLines});
    final colors = context.viberColors;
    final formattedDate = TimeFormat(copy).compact(value.publishedAt);
    final fullTimestamp = TimeFormat(copy).dateTime(value.publishedAt);
    final inUseSets = widget.usage
        .map(
          (u) =>
              routingSetDisplayName(u.environmentId, u.environmentName, copy),
        )
        .join(', ');

    return ListView(
      key: Key('code-library-detail-${value.id}'),
      padding: const EdgeInsets.all(14),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final metaWidget = latestRev > 1 && widget.onSelectRevision != null
                ? PopupMenuButton<int>(
                    key: const Key('code-library-version-picker'),
                    tooltip: copy('code_library.history.title'),
                    onSelected: widget.onSelectRevision,
                    itemBuilder: (context) => [
                      for (var rev = latestRev; rev >= 1; rev--)
                        PopupMenuItem(
                          value: rev,
                          child: Text(
                            rev == latestRev
                                ? '${copy.format('common.revision', {'revision': rev})} · ${copy('environment.history.current_badge')}'
                                : copy.format('common.revision', {
                                    'revision': rev,
                                  }),
                          ),
                        ),
                    ],
                    child: Tooltip(
                      message: fullTimestamp,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            copy.format('code_library.detail.meta', {
                              'revision': value.revision,
                              'date': formattedDate,
                            }),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.textMuted),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 16,
                            color: colors.textMuted,
                          ),
                        ],
                      ),
                    ),
                  )
                : Tooltip(
                    message: fullTimestamp,
                    child: Text(
                      copy.format('code_library.detail.meta', {
                        'revision': value.revision,
                        'date': formattedDate,
                      }),
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
                    ),
                  );
            final identity = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value.displayName,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 2),
                metaWidget,
              ],
            );
            final actions = Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const Key('code-library-edit'),
                  onPressed: widget.enabled && !widget.viewingHistorical
                      ? widget.onEdit
                      : null,
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  label: Text(copy('code_library.edit_publish')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, ViberMetrics.controlHeight),
                  ),
                ),
                PopupMenuButton<_DetailMenuAction>(
                  key: const Key('code-library-more-menu'),
                  tooltip: copy('common.more'),
                  enabled: widget.enabled,
                  onSelected: (action) => switch (action) {
                    _DetailMenuAction.history => _openVersionHistoryDialog(
                      context,
                      latestRevision: latestRev,
                      currentRevision: value.revision,
                      onSelect: widget.onSelectRevision,
                    ),
                    _DetailMenuAction.rename => widget.onRename?.call(),
                    _DetailMenuAction.remove => widget.onRemove?.call(),
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      key: const Key('code-library-menu-history'),
                      value: _DetailMenuAction.history,
                      enabled: latestRev > 1,
                      child: Text(copy('code_library.menu.history')),
                    ),
                    PopupMenuItem(
                      key: const Key('code-library-menu-rename'),
                      value: _DetailMenuAction.rename,
                      child: Text(copy('code_library.menu.rename')),
                    ),
                    PopupMenuItem(
                      key: const Key('code-library-menu-remove'),
                      value: _DetailMenuAction.remove,
                      enabled: widget.usage.isEmpty,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(copy('code_library.menu.remove')),
                          if (widget.usage.isNotEmpty)
                            Text(
                              copy.format('code_library.remove.in_use', {
                                'sets': inUseSets,
                              }),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.textMuted),
                            ),
                        ],
                      ),
                    ),
                  ],
                  icon: const Icon(Icons.more_horiz_rounded, size: 18),
                ),
              ],
            );
            if (constraints.maxWidth < 560) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [identity, const SizedBox(height: 10), actions],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: identity),
                const SizedBox(width: 8),
                actions,
              ],
            );
          },
        ),
        if (widget.loadingRevision) ...[
          const SizedBox(height: 8),
          CompactLoadingMessage(
            label: copy.format('code_library.history.loading', {
              'revision': value.revision,
            }),
          ),
        ],
        if (widget.viewingHistorical) ...[
          const SizedBox(height: 10),
          InlineNotice(
            key: const Key('code-library-historical-banner'),
            message: copy.format('code_library.history.banner', {
              'revision': value.revision,
            }),
            actionLabel: copy('code_library.history.back_to_current'),
            onAction: widget.onBackToCurrent,
          ),
        ],
        const SizedBox(height: 12),
        _ScriptStatusSection(
          key: const Key('code-library-used-by'),
          controller: widget.controller,
          usage: widget.usage,
          current: latestRev,
          usesPlaceholderKey: usesPlaceholderKey,
          copy: copy,
          enabled: widget.enabled && !widget.viewingHistorical,
          onTurnOn: widget.onTurnOn,
          onTurnOff: widget.onTurnOff,
          onUpdateEnvironment: widget.onUpdateEnvironment,
          onSetPrivateKey: widget.onEdit,
        ),
        if (widget.activityWindow case final window?) ...[
          const SizedBox(height: 12),
          _ScriptActivityPanel(
            key: const Key('code-library-activity'),
            tally: widget.activity,
            window: window,
            copy: copy,
          ),
        ],
        if (template case final match?) ...[
          const SizedBox(height: 12),
          _TemplateStatusCard(
            current: value.policy,
            match: match,
            copy: copy,
            enabled: widget.enabled && !widget.viewingHistorical,
            onReview: widget.onReviewTemplate == null
                ? null
                : () => widget.onReviewTemplate!(match.template),
          ),
        ],
        const SizedBox(height: 12),
        CompactDisclosure(
          toggleKey: const Key('code-library-show-code'),
          label: showCodeLabel,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: CompactSegmentedControl<int>(
                      expanded: true,
                      selected: _codeStage,
                      segments: [
                        CompactSegment(
                          value: 0,
                          key: const Key('code-library-code-tab-request'),
                          label: copy('environment.transform.request'),
                        ),
                        CompactSegment(
                          value: 1,
                          key: const Key('code-library-code-tab-response'),
                          label: copy('environment.transform.response'),
                        ),
                      ],
                      onSelected: (stage) => setState(() => _codeStage = stage),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (_codeStage == 0)
                  _SourcePanel(
                    title: copy('environment.transform.request'),
                    source: value.policy.requestJavaScript,
                    emptyLabel: copy('code_library.no_changes'),
                    copy: copy,
                  )
                else
                  _SourcePanel(
                    title: copy('environment.transform.response'),
                    source: value.policy.responseJavaScript,
                    emptyLabel: copy('code_library.no_changes'),
                    copy: copy,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _openVersionHistoryDialog(
    BuildContext context, {
    required int latestRevision,
    required int currentRevision,
    required ValueChanged<int>? onSelect,
  }) {
    if (onSelect == null) return;
    final copy = widget.copy;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('code-library-history-dialog'),
          title: Text(copy('code_library.history.title')),
          content: SizedBox(
            width: ViberMetrics.dialogCompactWidth,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (var rev = latestRevision; rev >= 1; rev--)
                  ListTile(
                    key: Key('code-library-history-rev-$rev'),
                    dense: true,
                    selected: rev == currentRevision,
                    title: Text(
                      copy.format('common.revision', {'revision': rev}),
                    ),
                    trailing: rev == latestRevision
                        ? Text(
                            copy('environment.history.current_badge'),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: context.viberColors.route),
                          )
                        : null,
                    onTap: () {
                      Navigator.of(context).pop();
                      onSelect(rev);
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(copy('common.dismiss')),
            ),
          ],
        ),
      ),
    );
  }
}

enum _DetailMenuAction { history, rename, remove }

final class _ScriptStatusSection extends StatelessWidget {
  const _ScriptStatusSection({
    required this.controller,
    required this.usage,
    required this.current,
    required this.usesPlaceholderKey,
    required this.copy,
    required this.enabled,
    required this.onTurnOn,
    required this.onTurnOff,
    required this.onUpdateEnvironment,
    required this.onSetPrivateKey,
    super.key,
  });

  final WorkbenchController controller;
  final List<ScriptUsage> usage;
  final int current;
  final bool usesPlaceholderKey;
  final AppCopy copy;
  final bool enabled;
  final VoidCallback? onTurnOn;
  final VoidCallback? onTurnOff;
  final ValueChanged<String>? onUpdateEnvironment;
  final VoidCallback? onSetPrivateKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final textTheme = Theme.of(context).textTheme;
    final runningByEnv = <String, int>{};
    for (final capture in controller.runningCaptures) {
      final envId = capture.environment?.id;
      if (envId != null) {
        runningByEnv[envId] = (runningByEnv[envId] ?? 0) + 1;
      }
    }
    final totalRunning = usage.fold<int>(
      0,
      (sum, entry) => sum + (runningByEnv[entry.environmentId] ?? 0),
    );
    final outdated = usage
        .where((entry) => entry.revisions.any((rev) => rev < current))
        .toList(growable: false);

    Widget dot(Color color) => Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );

    Widget statusRow;
    if (usage.isEmpty) {
      statusRow = Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              dot(colors.textMuted),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  copy('code_library.used_by.none'),
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          if (onTurnOn != null)
            OutlinedButton(
              key: const Key('code-library-turn-on'),
              onPressed: enabled ? onTurnOn : null,
              child: Text(copy('code_library.turn_on')),
            ),
        ],
      );
    } else {
      final first = usage.first;
      final firstName = routingSetDisplayName(
        first.environmentId,
        first.environmentName,
        copy,
      );
      final allNames = usage
          .map(
            (u) =>
                routingSetDisplayName(u.environmentId, u.environmentName, copy),
          )
          .join(', ');
      final String summaryText;
      if (usage.length == 1) {
        if (totalRunning == 0) {
          summaryText = copy.format('code_library.used_by.on_unused', {
            'set': firstName,
          });
        } else if (totalRunning == 1) {
          summaryText = copy.format('code_library.used_by.on_running_one', {
            'set': firstName,
          });
        } else {
          summaryText = copy.format('code_library.used_by.on_running', {
            'set': firstName,
            'count': totalRunning,
          });
        }
      } else {
        summaryText = totalRunning == 0
            ? copy.format('code_library.used_by.on_many_unused', {
                'sets': allNames,
              })
            : copy.format('code_library.used_by.on_many', {
                'sets': allNames,
                'count': totalRunning,
              });
      }
      statusRow = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  dot(colors.route),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(summaryText, style: textTheme.bodyMedium),
                  ),
                ],
              ),
              if (onTurnOff != null)
                OutlinedButton(
                  key: const Key('code-library-turn-off'),
                  onPressed: enabled ? onTurnOff : null,
                  child: Text(copy('code_library.turn_off')),
                ),
              if (onTurnOn != null)
                TextButton(
                  key: const Key('code-library-turn-on'),
                  onPressed: enabled ? onTurnOn : null,
                  child: Text(copy('code_library.turn_on')),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                copy('code_library.used_by'),
                style: textTheme.bodySmall?.copyWith(color: colors.textMuted),
              ),
              for (final entry in usage)
                InkWell(
                  key: Key('code-library-usage-link-${entry.environmentId}'),
                  borderRadius: ViberMetrics.controlRadius,
                  onTap: () {
                    controller.selectEnvironment(entry.environmentId);
                    controller.selectSection(WorkbenchSection.environments);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Text(
                      entry.agents.isEmpty
                          ? routingSetDisplayName(
                              entry.environmentId,
                              entry.environmentName,
                              copy,
                            )
                          : '${routingSetDisplayName(entry.environmentId, entry.environmentName, copy)} (${entry.agents.join(', ')})',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.route,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (totalRunning == 0) ...[
            const SizedBox(height: 10),
            LaunchCommandCard(
              controller: controller,
              copy: copy,
              routingSetId: first.environmentId,
              keyPrefix: 'script-detail-launch',
              lead: false,
              requirement: false,
              installHint: false,
            ),
          ],
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.panelRaised.withValues(alpha: 0.4),
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          statusRow,
          for (final entry in outdated) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                dot(colors.warning),
                Text(
                  copy.format('code_library.used_by.pinned', {
                    'set': routingSetDisplayName(
                      entry.environmentId,
                      entry.environmentName,
                      copy,
                    ),
                    'revisions': (entry.revisions.toList()..sort()).join(', '),
                  }),
                  style: textTheme.bodySmall?.copyWith(color: colors.warning),
                ),
                if (onUpdateEnvironment != null)
                  TextButton(
                    key: Key('code-library-update-${entry.environmentId}'),
                    onPressed: enabled
                        ? () => onUpdateEnvironment!(entry.environmentId)
                        : null,
                    child: Text(copy('code_library.update_action')),
                  ),
              ],
            ),
          ],
          if (usesPlaceholderKey) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                dot(colors.warning),
                Text(
                  copy('code_library.template.public_key_warning'),
                  style: textTheme.bodySmall?.copyWith(color: colors.warning),
                ),
                if (onSetPrivateKey != null)
                  TextButton(
                    key: const Key('code-library-set-private-key'),
                    onPressed: enabled ? onSetPrivateKey : null,
                    child: Text(copy('code_library.template.set_private_key')),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

final class _TemplateStatusCard extends StatelessWidget {
  const _TemplateStatusCard({
    required this.current,
    required this.match,
    required this.copy,
    required this.enabled,
    required this.onReview,
  });

  final TrafficTransformPolicy current;
  final _ScriptTemplateMatch match;
  final AppCopy copy;
  final bool enabled;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final template = match.template;
    final label = copy(template.labelKey);
    final statusText = match.current
        ? copy.format(
            match.withUserSettings
                ? 'code_library.template.current_with_settings'
                : 'code_library.template.current',
            {'name': label, 'version': template.version},
          )
        : copy.format(
            match.newerTemplateAvailable
                ? 'code_library.template.update_available'
                : 'code_library.template.changed',
            {'name': label, 'version': template.version},
          );
    return Container(
      key: const Key('code-library-template-status'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised,
        border: Border(
          left: BorderSide(
            color: match.current
                ? context.viberColors.verified
                : context.viberColors.warning,
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Text(
                  statusText,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (!match.current)
                OutlinedButton.icon(
                  key: const Key('code-library-template-compare'),
                  onPressed: enabled
                      ? () => unawaited(
                          _showTemplateDiff(
                            context,
                            current: current,
                            template: template,
                            copy: copy,
                            onReview: onReview,
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.difference_outlined, size: 15),
                  label: Text(copy('code_library.template.compare')),
                ),
            ],
          ),
          CompactDisclosure(
            toggleKey: const Key('code-library-template-technical-details'),
            label: copy('common.technical_details'),
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SelectableText(
                copy.format('code_library.template.digest_label', {
                  'digest': template.digest.substring(0, 12),
                }),
                style: monoStyle.copyWith(
                  fontSize: 11,
                  color: context.viberColors.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _showTemplateDiff(
  BuildContext context, {
  required TrafficTransformPolicy current,
  required _ScriptTemplate template,
  required AppCopy copy,
  required VoidCallback? onReview,
}) => showDialog<void>(
  context: context,
  builder: (context) => _TemplateDiffDialog(
    current: current,
    template: template,
    copy: copy,
    onReview: onReview,
  ),
);

final class _TemplateDiffDialog extends StatefulWidget {
  const _TemplateDiffDialog({
    required this.current,
    required this.template,
    required this.copy,
    required this.onReview,
  });

  final TrafficTransformPolicy current;
  final _ScriptTemplate template;
  final AppCopy copy;
  final VoidCallback? onReview;

  @override
  State<_TemplateDiffDialog> createState() => _TemplateDiffDialogState();
}

final class _TemplateDiffDialogState extends State<_TemplateDiffDialog> {
  int _stage = 0;
  bool _showKey = false;

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final hasKey =
        parseHideAgentIdsSettings(widget.current.requestJavaScript) != null &&
        !usesPublicAgentIdPlaceholder(widget.current.requestJavaScript);
    final displayCurrentReq = _showKey
        ? widget.current.requestJavaScript
        : maskAgentIdKeyInCode(widget.current.requestJavaScript);
    final currentText = _stage == 0
        ? displayCurrentReq
        : widget.current.responseJavaScript;
    final latestText = _stage == 0
        ? widget.template.request
        : widget.template.response;
    final exactCurrent = _stage == 0
        ? widget.current.requestJavaScript
        : widget.current.responseJavaScript;

    return AlertDialog(
      title: Text(
        copy.format('code_library.template.compare_title', {
          'name': copy(widget.template.labelKey),
          'version': widget.template.version,
        }),
      ),
      content: ConstrainedBox(
        key: const Key('code-library-template-diff'),
        constraints: BoxConstraints(
          maxWidth: 840,
          maxHeight: math.min(MediaQuery.sizeOf(context).height * 0.72, 620),
        ),
        child: SizedBox(
          width: 840,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                copy('code_library.template.compare_detail'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  CompactSegmentedControl<int>(
                    selected: _stage,
                    segments: [
                      CompactSegment(
                        value: 0,
                        label: copy('environment.transform.request'),
                      ),
                      CompactSegment(
                        value: 1,
                        label: copy('environment.transform.response'),
                      ),
                    ],
                    onSelected: (value) => setState(() => _stage = value),
                  ),
                  Wrap(
                    spacing: 4,
                    children: [
                      if (hasKey && _stage == 0)
                        TextButton.icon(
                          key: const Key('code-library-diff-toggle-key'),
                          onPressed: () => setState(() => _showKey = !_showKey),
                          icon: Icon(
                            _showKey
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 14,
                          ),
                          label: Text(
                            copy(
                              _showKey
                                  ? 'code_library.settings.hide_key'
                                  : 'code_library.settings.show_key',
                            ),
                          ),
                        ),
                      TextButton.icon(
                        onPressed: () => unawaited(
                          Clipboard.setData(ClipboardData(text: exactCurrent)),
                        ),
                        icon: const Icon(Icons.copy_outlined, size: 14),
                        label: Text(
                          copy('code_library.template.current_revision'),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => unawaited(
                          Clipboard.setData(ClipboardData(text: latestText)),
                        ),
                        icon: const Icon(Icons.copy_outlined, size: 14),
                        label: Text(copy('code_library.template.latest')),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: _UnifiedTemplateDiffView(
                  current: currentText,
                  latest: latestText,
                  copy: copy,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy('common.dismiss')),
        ),
        if (widget.onReview != null)
          FilledButton(
            key: const Key('code-library-template-review'),
            onPressed: () {
              Navigator.of(context).pop();
              widget.onReview!();
            },
            child: Text(copy('code_library.template.review')),
          ),
      ],
    );
  }
}

final class _UnifiedTemplateDiffView extends StatelessWidget {
  const _UnifiedTemplateDiffView({
    required this.current,
    required this.latest,
    required this.copy,
  });

  final String current;
  final String latest;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    if (current == latest) {
      return CenteredMessage(
        icon: Icons.check_circle_outline,
        title: copy('code_library.template.stage_same'),
      );
    }
    final colors = context.viberColors;
    final allLines = computeUnifiedDiffLines(current, latest);
    const contextRadius = 3;
    final changedIndices = <int>[
      for (var i = 0; i < allLines.length; i++)
        if (allLines[i].kind != UnifiedDiffKind.context) i,
    ];
    final entries = <({UnifiedDiffLine? line, int skipped})>[];
    if (changedIndices.isEmpty) {
      for (final line in allLines) {
        entries.add((line: line, skipped: 0));
      }
    } else {
      final keep = List<bool>.filled(allLines.length, false);
      for (final idx in changedIndices) {
        final start = math.max(0, idx - contextRadius);
        final end = math.min(allLines.length - 1, idx + contextRadius);
        for (var k = start; k <= end; k++) {
          keep[k] = true;
        }
      }
      var i = 0;
      while (i < allLines.length) {
        if (keep[i]) {
          entries.add((line: allLines[i], skipped: 0));
          i++;
        } else {
          var skipped = 0;
          while (i < allLines.length && !keep[i]) {
            skipped++;
            i++;
          }
          entries.add((line: null, skipped: skipped));
        }
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: colors.panelRaised,
        border: Border.all(color: colors.divider),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final entry = entries[index];
          final line = entry.line;
          if (line == null) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Text(
                '··· ${entry.skipped} ···',
                style: monoStyle.copyWith(
                  fontSize: 10.5,
                  color: colors.textFaint,
                ),
              ),
            );
          }
          final (marker, fg, bg) = switch (line.kind) {
            UnifiedDiffKind.removed => (
              '−',
              colors.danger,
              colors.danger.withValues(alpha: 0.09),
            ),
            UnifiedDiffKind.added => (
              '+',
              colors.verified,
              colors.verified.withValues(alpha: 0.09),
            ),
            UnifiedDiffKind.context => (' ', colors.textMuted, null),
          };
          final lineNo = '${line.oldLine ?? line.newLine ?? ''}'.padLeft(4);
          return Container(
            color: bg,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lineNo,
                  style: monoStyle.copyWith(
                    fontSize: 11,
                    color: colors.textFaint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  marker,
                  style: monoStyle.copyWith(
                    fontSize: 11,
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SelectableText(
                    line.text,
                    style: monoStyle.copyWith(fontSize: 11, color: fg),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

final class _AccountSelectorDetail extends StatelessWidget {
  const _AccountSelectorDetail({
    required this.controller,
    required this.selector,
    required this.latestRevision,
    required this.viewingHistorical,
    required this.loadingRevision,
    required this.usage,
    required this.copy,
    required this.enabled,
    required this.onEdit,
    required this.onSelectRevision,
    required this.onBackToCurrent,
    required this.onRename,
    required this.onRemove,
  });

  final WorkbenchController controller;
  final CodeLibraryAccountSelectorRevision? selector;
  final int? latestRevision;
  final bool viewingHistorical;
  final bool loadingRevision;
  final List<ScriptUsage> usage;
  final AppCopy copy;
  final bool enabled;
  final VoidCallback? onEdit;
  final ValueChanged<int>? onSelectRevision;
  final VoidCallback? onBackToCurrent;
  final VoidCallback? onRename;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final value = selector;
    if (value == null) {
      return CenteredMessage(
        icon: Icons.account_tree_outlined,
        title: copy('code_library.selector.select'),
        detail: copy('code_library.selector.select.detail'),
      );
    }
    final colors = context.viberColors;
    final latestRev = latestRevision ?? value.revision;
    final lineCount = value.policy.javaScript.isEmpty
        ? 0
        : value.policy.javaScript.split('\n').length;
    final showCodeLabel = lineCount == 1
        ? copy('code_library.detail.show_code_one')
        : copy.format('code_library.detail.show_code', {'count': lineCount});
    final inUseSets = usage
        .map(
          (u) =>
              routingSetDisplayName(u.environmentId, u.environmentName, copy),
        )
        .join(', ');

    return ListView(
      key: Key('code-library-selector-detail-${value.id}'),
      padding: const EdgeInsets.all(14),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final identity = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value.displayName,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 2),
                Tooltip(
                  message: TimeFormat(copy).dateTime(value.publishedAt),
                  child: Text(
                    copy.format('code_library.detail.meta', {
                      'revision': value.revision,
                      'date': TimeFormat(copy).compact(value.publishedAt),
                    }),
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
                  ),
                ),
              ],
            );
            final actions = Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const Key('code-library-selector-edit'),
                  onPressed: enabled && !viewingHistorical ? onEdit : null,
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  label: Text(copy('code_library.edit_publish')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, ViberMetrics.controlHeight),
                  ),
                ),
                PopupMenuButton<_DetailMenuAction>(
                  key: const Key('code-library-selector-more-menu'),
                  tooltip: copy('common.more'),
                  enabled: enabled,
                  onSelected: (action) => switch (action) {
                    _DetailMenuAction.history => onSelectRevision?.call(
                      value.revision > 1 ? value.revision - 1 : latestRev,
                    ),
                    _DetailMenuAction.rename => onRename?.call(),
                    _DetailMenuAction.remove => onRemove?.call(),
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: _DetailMenuAction.history,
                      enabled: latestRev > 1,
                      child: Text(copy('code_library.menu.history')),
                    ),
                    PopupMenuItem(
                      value: _DetailMenuAction.rename,
                      child: Text(copy('code_library.menu.rename')),
                    ),
                    PopupMenuItem(
                      value: _DetailMenuAction.remove,
                      enabled: usage.isEmpty,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(copy('code_library.menu.remove')),
                          if (usage.isNotEmpty)
                            Text(
                              copy.format('code_library.remove.in_use', {
                                'sets': inUseSets,
                              }),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.textMuted),
                            ),
                        ],
                      ),
                    ),
                  ],
                  icon: const Icon(Icons.more_horiz_rounded, size: 18),
                ),
              ],
            );
            if (constraints.maxWidth < 560) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [identity, const SizedBox(height: 10), actions],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: identity),
                const SizedBox(width: 8),
                actions,
              ],
            );
          },
        ),
        if (viewingHistorical) ...[
          const SizedBox(height: 10),
          InlineNotice(
            message: copy.format('code_library.history.banner', {
              'revision': value.revision,
            }),
            actionLabel: copy('code_library.history.back_to_current'),
            onAction: onBackToCurrent,
          ),
        ],
        const SizedBox(height: 12),
        _ScriptStatusSection(
          key: const Key('code-library-selector-used-by'),
          controller: controller,
          usage: usage,
          current: latestRev,
          usesPlaceholderKey: false,
          copy: copy,
          enabled: enabled && !viewingHistorical,
          onTurnOn: null,
          onTurnOff: null,
          onUpdateEnvironment: null,
          onSetPrivateKey: null,
        ),
        const SizedBox(height: 12),
        CompactDisclosure(
          toggleKey: const Key('code-library-selector-show-code'),
          label: showCodeLabel,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _SourcePanel(
              title: copy('code_library.selector.source'),
              source: value.policy.javaScript,
              emptyLabel: copy('code_library.no_changes'),
              copy: copy,
            ),
          ),
        ),
      ],
    );
  }
}

final class _SourcePanel extends StatefulWidget {
  const _SourcePanel({
    required this.title,
    required this.source,
    required this.emptyLabel,
    required this.copy,
  });

  final String title;
  final String source;
  final String emptyLabel;
  final AppCopy copy;

  @override
  State<_SourcePanel> createState() => _SourcePanelState();
}

final class _SourcePanelState extends State<_SourcePanel> {
  bool _showKey = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final hasMaskedKey =
        parseHideAgentIdsSettings(widget.source) != null &&
        !usesPublicAgentIdPlaceholder(widget.source);
    final displayedSource = hasMaskedKey && !_showKey
        ? maskAgentIdKeyInCode(widget.source)
        : widget.source;
    final lines = displayedSource.isEmpty
        ? const <String>[]
        : displayedSource.split('\n');
    return Container(
      decoration: BoxDecoration(
        color: colors.panelRaised,
        border: Border.all(color: colors.divider),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (hasMaskedKey)
                TextButton.icon(
                  key: const Key('code-library-source-toggle-key'),
                  onPressed: () => setState(() => _showKey = !_showKey),
                  icon: Icon(
                    _showKey
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 14,
                  ),
                  label: Text(
                    widget.copy(
                      _showKey
                          ? 'code_library.settings.hide_key'
                          : 'code_library.settings.show_key',
                    ),
                  ),
                ),
              if (widget.source.isNotEmpty)
                IconButton(
                  tooltip: widget.copy.format('common.copy', {
                    'field': widget.title,
                  }),
                  onPressed: () => unawaited(
                    Clipboard.setData(ClipboardData(text: widget.source)),
                  ),
                  icon: const Icon(Icons.content_copy_rounded, size: 15),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (lines.isEmpty)
            SelectableText(
              widget.emptyLabel,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Text(
                      [
                        for (var i = 1; i <= lines.length; i++)
                          i.toString().padLeft(3),
                      ].join('\n'),
                      style: monoStyle.copyWith(
                        color: colors.textFaint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  SelectableText.rich(
                    javaScriptTextSpan(
                      context,
                      displayedSource,
                      style: monoStyle.copyWith(color: colors.text),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

final class _AccountSelectorDraft {
  const _AccountSelectorDraft({
    required this.collectionId,
    required this.displayName,
  });

  final String collectionId;
  final String displayName;
}

final class _AccountSelectorDraftDialog extends StatefulWidget {
  const _AccountSelectorDraftDialog({
    required this.collections,
    required this.initialStarter,
    required this.copy,
  });

  final List<CodeLibraryCollection> collections;
  final _AccountSelectorStarter initialStarter;
  final AppCopy copy;

  @override
  State<_AccountSelectorDraftDialog> createState() =>
      _AccountSelectorDraftDialogState();
}

final class _AccountSelectorDraftDialogState
    extends State<_AccountSelectorDraftDialog> {
  late final TextEditingController _name;
  late String _collectionId = widget.collections.first.id;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(
      text: _accountSelectorStarterLabel(widget.copy, widget.initialStarter),
    )..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nameEmpty = _name.text.trim().isEmpty;
    return AlertDialog(
      title: Text(widget.copy('code_library.selector.create')),
      content: SizedBox(
        width: ViberMetrics.dialogCompactWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CompactLabeledControl(
              label: widget.copy('code_library.name'),
              child: TextField(
                key: const Key('code-library-selector-name'),
                controller: _name,
                autofocus: true,
                decoration: InputDecoration(),
                onSubmitted: (_) => _next(),
              ),
            ),
            if (nameEmpty) ...[
              const SizedBox(height: 4),
              Text(
                widget.copy('code_library.name.required'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
            if (widget.collections.length > 1) ...[
              const SizedBox(height: 10),
              CompactLabeledControl(
                label: widget.copy('code_library.collection'),
                child: CompactSelectField<String>(
                  initialValue: _collectionId,
                  isExpanded: true,
                  items: [
                    for (final collection in widget.collections)
                      DropdownMenuItem(
                        value: collection.id,
                        child: Text(collection.displayName),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _collectionId = value);
                  },
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('code-library-selector-next'),
          onPressed: nameEmpty ? null : _next,
          child: Text(widget.copy('common.continue')),
        ),
      ],
    );
  }

  void _next() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(
      _AccountSelectorDraft(collectionId: _collectionId, displayName: name),
    );
  }
}

final class _TransformDraft {
  const _TransformDraft({
    required this.collectionId,
    required this.displayName,
    required this.wireProtocol,
    required this.starter,
    required this.policy,
  });

  final String collectionId;
  final String displayName;
  final String wireProtocol;
  final _TransformStarter starter;
  final TrafficTransformPolicy policy;
}

enum _TransformStarter {
  blank,
  localIdentity,
  clientMetadata,
  agentIds,
  blockSecrets,
  privateContacts,
  turnTime,
  replyLanguage,
  workspaceRules,
  responseModel,
}

enum _AccountSelectorStarter { loginUser }

final class _ScriptTemplate {
  const _ScriptTemplate({
    required this.id,
    required this.version,
    required this.digest,
    required this.labelKey,
    required this.request,
    required this.response,
    required this.marker,
  });

  final String id;
  final String version;
  final String digest;
  final String labelKey;
  final String request;
  final String response;
  final String marker;

  TrafficTransformPolicy get policy => TrafficTransformPolicy(
    requestJavaScript: request,
    responseJavaScript: response,
  );
}

const _scriptTemplates = [
  _ScriptTemplate(
    id: 'hide-local-identity',
    version: builtInHideLocalIdentityVersion,
    digest: builtInHideLocalIdentityDigest,
    labelKey: 'code_library.starter.local_identity',
    request: builtInHideLocalIdentityRequest,
    response: builtInHideLocalIdentityResponse,
    marker: 'ViberMate local identity v',
  ),
  _ScriptTemplate(
    id: 'hide-client-metadata',
    version: builtInHideClientMetadataVersion,
    digest: builtInHideClientMetadataDigest,
    labelKey: 'code_library.starter.client_metadata',
    request: builtInHideClientMetadataRequest,
    response: '',
    marker: '客户端元信息替换 v',
  ),
  _ScriptTemplate(
    id: 'hide-agent-ids',
    version: builtInHideAgentIdsVersion,
    digest: builtInHideAgentIdsDigest,
    labelKey: 'code_library.starter.agent_ids',
    request: builtInHideAgentIdsRequest,
    response: '',
    marker: 'ViberMate agent IDs v',
  ),
];

typedef _ScriptTemplateMatch = ({
  _ScriptTemplate template,
  bool current,
  bool withUserSettings,
  bool newerTemplateAvailable,
});

_ScriptTemplateMatch? _matchingScriptTemplate(TrafficTransformPolicy policy) {
  for (final template in _scriptTemplates) {
    final exact =
        policy.requestJavaScript == template.request &&
        policy.responseJavaScript == template.response;
    final strippedMatch =
        !exact &&
        stripScriptSettingsBlock(policy.requestJavaScript) ==
            stripScriptSettingsBlock(template.request) &&
        policy.responseJavaScript == template.response;
    final markerBoundary = math.min(policy.requestJavaScript.length, 512);
    final headerSlice = policy.requestJavaScript.substring(0, markerBoundary);
    final marked = headerSlice.contains(template.marker);
    if (exact || strippedMatch || marked) {
      final verNumber = template.version.startsWith('v')
          ? template.version.substring(1)
          : template.version;
      final hasDifferentVersion =
          marked && !headerSlice.contains('${template.marker}$verNumber');
      return (
        template: template,
        current: exact || strippedMatch,
        withUserSettings: strippedMatch,
        newerTemplateAvailable: !exact && !strippedMatch && hasDifferentVersion,
      );
    }
  }
  return null;
}

final class _TransformDraftDialog extends StatefulWidget {
  const _TransformDraftDialog({
    required this.collections,
    required this.initialWireProtocol,
    required this.freshStarterPolicy,
    this.initialStarter = _TransformStarter.blank,
    this.starterLocked = false,
    this.initialPolicy,
    required this.copy,
  });

  final List<CodeLibraryCollection> collections;
  final String? initialWireProtocol;
  final TrafficTransformPolicy Function(_TransformStarter, String)
  freshStarterPolicy;
  final _TransformStarter initialStarter;
  final bool starterLocked;
  final TrafficTransformPolicy? initialPolicy;
  final AppCopy copy;

  @override
  State<_TransformDraftDialog> createState() => _TransformDraftDialogState();
}

final class _TransformDraftDialogState extends State<_TransformDraftDialog> {
  late final TextEditingController _name;
  late String _collectionId = widget.collections.first.id;
  late String _wireProtocol =
      widget.initialWireProtocol ?? 'anthropic_messages';
  late _TransformStarter _starter;

  @override
  void initState() {
    super.initState();
    _starter = widget.initialStarter;
    _name = TextEditingController(
      text: _starter == _TransformStarter.blank
          ? ''
          : _starterLabel(widget.copy, _starter),
    )..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nameEmpty = _name.text.trim().isEmpty;
    final colors = context.viberColors;
    return AlertDialog(
      title: Text(widget.copy('code_library.transform.create')),
      content: SizedBox(
        width: ViberMetrics.dialogCompactWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CompactLabeledControl(
              label: widget.copy('code_library.name'),
              child: TextField(
                key: const Key('code-library-transform-name'),
                controller: _name,
                autofocus: true,
                decoration: InputDecoration(),
              ),
            ),
            if (nameEmpty) ...[
              const SizedBox(height: 4),
              Text(
                widget.copy('code_library.name.required'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
              ),
            ],
            if (widget.collections.length > 1) ...[
              const SizedBox(height: 10),
              CompactLabeledControl(
                label: widget.copy('code_library.collection'),
                child: CompactSelectField<String>(
                  initialValue: _collectionId,
                  isExpanded: true,
                  items: [
                    for (final collection in widget.collections)
                      DropdownMenuItem(
                        value: collection.id,
                        child: Text(collection.displayName),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _collectionId = value);
                  },
                ),
              ),
            ],
            if (!widget.starterLocked) ...[
              const SizedBox(height: 10),
              CompactLabeledControl(
                label: widget.copy('code_library.starter.protocol'),
                child: CompactSelectField<String>(
                  key: const Key('code-library-transform-protocol'),
                  initialValue: _wireProtocol,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: 'anthropic_messages',
                      child: Text(
                        widget.copy('environment.transform.protocol.claude'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'openai_responses',
                      child: Text(
                        widget.copy('environment.transform.protocol.codex'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'openai_chat',
                      child: Text(
                        widget.copy('environment.transform.protocol.chat'),
                      ),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _wireProtocol = value);
                  },
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.copy('code_library.starter.protocol.hint'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 10),
              CompactLabeledControl(
                label: widget.copy('code_library.starter'),
                child: CompactSelectField<_TransformStarter>(
                  key: const Key('code-library-transform-starter'),
                  initialValue: _starter,
                  isExpanded: true,
                  menuMaxLines: 2,
                  menuItemHeight: 38,
                  selectedItemBuilder: (context, selected) => Text(
                    _starterLabel(widget.copy, selected.value ?? _starter),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  items: [
                    for (final starter in _TransformStarter.values)
                      DropdownMenuItem(
                        value: starter,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _starterLabel(widget.copy, starter),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              widget.copy(_starterDetailKey(starter)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    fontSize: 10.5,
                                    color: colors.textMuted,
                                  ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _starter = value);
                  },
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('code-library-transform-next'),
          onPressed: nameEmpty
              ? null
              : () {
                  final displayName = _name.text.trim();
                  if (displayName.isEmpty) return;
                  Navigator.of(context).pop(
                    _TransformDraft(
                      collectionId: _collectionId,
                      displayName: displayName,
                      wireProtocol: _wireProtocol,
                      starter: _starter,
                      policy:
                          widget.initialPolicy ??
                          widget.freshStarterPolicy(_starter, _wireProtocol),
                    ),
                  );
                },
          child: Text(widget.copy('common.continue')),
        ),
      ],
    );
  }
}

String _starterLabel(AppCopy copy, _TransformStarter starter) =>
    switch (starter) {
      _TransformStarter.blank => copy('code_library.starter.blank'),
      _TransformStarter.localIdentity => copy(
        'code_library.starter.local_identity',
      ),
      _TransformStarter.clientMetadata => copy(
        'code_library.starter.client_metadata',
      ),
      _TransformStarter.agentIds => copy('code_library.starter.agent_ids'),
      _TransformStarter.blockSecrets => copy(
        'code_library.starter.block_secrets',
      ),
      _TransformStarter.privateContacts => copy(
        'code_library.starter.private_contacts',
      ),
      _TransformStarter.turnTime => copy('code_library.starter.turn_time'),
      _TransformStarter.replyLanguage => copy(
        'code_library.starter.reply_language',
      ),
      _TransformStarter.workspaceRules => copy(
        'code_library.starter.workspace_rules',
      ),
      _TransformStarter.responseModel => copy(
        'code_library.starter.response_model',
      ),
    };

String _starterDetailKey(_TransformStarter starter) => switch (starter) {
  _TransformStarter.blank => 'code_library.empty.detail',
  _TransformStarter.localIdentity =>
    'code_library.starter.local_identity.detail',
  _TransformStarter.clientMetadata =>
    'code_library.starter.client_metadata.detail',
  _TransformStarter.agentIds => 'code_library.starter.agent_ids.detail',
  _TransformStarter.blockSecrets => 'code_library.starter.block_secrets.detail',
  _TransformStarter.privateContacts =>
    'code_library.starter.private_contacts.detail',
  _TransformStarter.turnTime => 'code_library.starter.turn_time.detail',
  _TransformStarter.replyLanguage =>
    'code_library.starter.reply_language.detail',
  _TransformStarter.workspaceRules =>
    'code_library.starter.workspace_rules.detail',
  _TransformStarter.responseModel =>
    'code_library.starter.response_model.detail',
};

String _accountSelectorStarterLabel(
  AppCopy copy,
  _AccountSelectorStarter starter,
) => copy('code_library.selector.starter.${starter.name}');

AccountSelectorPolicy _accountSelectorStarterPolicy(
  _AccountSelectorStarter starter,
) => AccountSelectorPolicy(
  javaScript: switch (starter) {
    _AccountSelectorStarter.loginUser =>
      r'''const accountByLogin = {
  "alice": "account.team-a",
  "bob": "account.team-b",
};
if (!runtime.login.username) {
  throw new Error("ViberMate login is required");
}
const accountId = accountByLogin[runtime.login.username];
if (!accounts.some(function (account) { return account.id === accountId; })) {
  throw new Error("No Account is configured for this ViberMate login");
}
selection.accountId = accountId;''',
  },
);

TrafficTransformPolicy _starterPolicy(
  _TransformStarter starter,
  String wireProtocol,
) => switch (starter) {
  _TransformStarter.blank => const TrafficTransformPolicy.disabled(),
  _TransformStarter.localIdentity => const TrafficTransformPolicy(
    requestJavaScript: builtInHideLocalIdentityRequest,
    responseJavaScript: builtInHideLocalIdentityResponse,
  ),
  _TransformStarter.clientMetadata => const TrafficTransformPolicy(
    requestJavaScript: builtInHideClientMetadataRequest,
    responseJavaScript: '',
  ),
  _TransformStarter.agentIds => const TrafficTransformPolicy(
    requestJavaScript: builtInHideAgentIdsRequest,
    responseJavaScript: '',
  ),
  _TransformStarter.blockSecrets => const TrafficTransformPolicy(
    requestJavaScript: _blockSecretsRequest,
    responseJavaScript: '',
  ),
  _TransformStarter.privateContacts => const TrafficTransformPolicy(
    requestJavaScript: _privateContactsRequest,
    responseJavaScript: _restoreRedactionsResponse,
  ),
  _TransformStarter.turnTime => _annotationPolicy(_turnTimeStarterUnified),
  _TransformStarter.replyLanguage => const TrafficTransformPolicy(
    requestJavaScript: _replyLanguageStarterUnified,
    responseJavaScript: '',
  ),
  _TransformStarter.workspaceRules => const TrafficTransformPolicy(
    requestJavaScript: _workspaceRulesStarterUnified,
    responseJavaScript: '',
  ),
  _TransformStarter.responseModel => _annotationPolicy(
    _responseModelStarterUnified,
  ),
};

// A title/task/schema request is a machine-readable result, not display prose.
// Store only this formatting decision, never account data or credentials.
const _responseAnnotationRequest = r'''const payload = JSON.parse(request.body);
const formats = [
  payload.text && payload.text.format,
  payload.response_format,
  payload.output_config && payload.output_config.format,
  payload.output_format,
];
context.vibermateStructuredOutput = formats.some(function (format) {
  return format != null && format.type !== "text";
});''';

TrafficTransformPolicy _annotationPolicy(
  String responseScript,
) => TrafficTransformPolicy(
  requestJavaScript: _responseAnnotationRequest,
  responseJavaScript:
      'if (context.vibermateStructuredOutput === false) {\n$responseScript\n}',
);

MessageTransformTestSample _starterTestSample(
  _TransformStarter starter,
  String wireProtocol,
) {
  final base = MessageTransformTestSample.example(wireProtocol);
  switch (starter) {
    case _TransformStarter.localIdentity:
      return MessageTransformTestSample.example(
        wireProtocol,
        userMessage:
            'My username is example-user. My home is /Users/example-user '
            'and my project is /Users/example-user/Code/example. Where should I put the config?',
        assistantMessage:
            'For ⟪vmi1_user⟫, put the project config in /__vmi1_workspace__ '
            'or the user config in /__vmi1_home__.',
      );
    case _TransformStarter.privateContacts:
      return MessageTransformTestSample.example(
        wireProtocol,
        userMessage:
            'Email alice@example.com from 10.0.0.8; public DNS is 8.8.8.8.',
        assistantMessage:
            'Contact redacted-email-1@example.invalid from 192.0.2.2; public DNS is 8.8.8.8.',
      );
    case _TransformStarter.blockSecrets:
      return MessageTransformTestSample.example(
        wireProtocol,
        userMessage:
            'Please check why this synthetic token sk-ant-api03-example0000000000000000 failed.',
      );
    case _TransformStarter.agentIds:
      if (wireProtocol == 'openai_responses') {
        final body = jsonEncode({
          'model': 'gpt-5',
          'input': 'Hello from Codex',
          'client_metadata': {
            'installation_id': '00000000-0000-4000-8000-000000000001',
          },
        });
        return MessageTransformTestSample(
          request: MessageTransformTestRequest(
            method: base.request.method,
            path: base.request.path,
            headers: {
              ...base.request.headers,
              'x-codex-installation-id': [
                '00000000-0000-4000-8000-000000000001',
              ],
            },
            body: body,
          ),
          response: base.response,
          runtime: base.runtime,
        );
      }
      final body = jsonEncode({
        'model': 'claude-sonnet-4-5',
        'max_tokens': 256,
        'system': [
          {
            'type': 'text',
            'text':
                'x-anthropic-billing-header: cc_version=2.1.0; cc_prompt_id=0123456789abcdef;',
          },
        ],
        'metadata': {
          'user_id': jsonEncode({
            'device_id': '00000000-0000-4000-8000-000000000002',
            'session_id': 'example-session',
          }),
        },
        'messages': [
          {'role': 'user', 'content': 'Hello from Claude Code'},
        ],
      });
      return MessageTransformTestSample(
        request: MessageTransformTestRequest(
          method: base.request.method,
          path: base.request.path,
          headers: base.request.headers,
          body: body,
        ),
        response: base.response,
        runtime: base.runtime,
      );
    case _TransformStarter.clientMetadata:
      return MessageTransformTestSample(
        request: MessageTransformTestRequest(
          method: base.request.method,
          path: base.request.path,
          headers: {
            ...base.request.headers,
            'user-agent': ['claude-cli/2.1.0 (external, cli)'],
            'x-stainless-package-version': ['0.52.0'],
            'x-codex-installation-id': ['00000000-0000-4000-8000-000000000003'],
          },
          body: base.request.body,
        ),
        response: base.response,
        runtime: base.runtime,
      );
    default:
      return base;
  }
}

const _blockSecretsRequest =
    r'''const privateKey = /-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----/;
const commonKey = /\b(?:sk-ant-[A-Za-z0-9_-]{16,}|sk-proj-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,}|github_pat_[A-Za-z0-9_]{16,}|gh[pousr]_[A-Za-z0-9]{16,}|xox[baprs]-[A-Za-z0-9-]{16,}|AKIA[A-Z0-9]{16})\b/;
if (privateKey.test(request.body)) {
  runtime.block("private-key");
}
if (commonKey.test(request.body)) {
  runtime.block("secret-detected");
}''';

const _privateContactsRequest = r'''context.redactions = [];
function hide(value, kind) {
  const existing = context.redactions.find(function (item) { return item[0] === value; });
  if (existing) return existing[1];
  const suffix = context.redactions.length + 1;
  const visible = kind === "email"
    ? "redacted-email-" + suffix + "@example.invalid"
    : "192.0.2." + suffix;
  context.redactions.push([value, visible]);
  return visible;
}
request.body = request.body.replace(
  /[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi,
  function (value) { return hide(value, "email"); }
);
request.body = request.body.replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, function (value) {
  const parts = value.split(".").map(Number);
  const privateAddress = parts.every(function (part) { return part >= 0 && part <= 255; }) &&
    (parts[0] === 10 || parts[0] === 127 ||
      (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31) ||
      (parts[0] === 192 && parts[1] === 168));
  return privateAddress ? hide(value, "ip") : value;
});''';

const _restoreRedactionsResponse = r'''if (Array.isArray(context.redactions)) {
  for (let index = 0; index < context.redactions.length; index += 1) {
    response.body = response.body
      .split(context.redactions[index][1])
      .join(context.redactions[index][0]);
  }
}''';

// Unified reply helpers branch on request/response shape so one published
// script works across Anthropic Messages, OpenAI Responses, and OpenAI Chat.
const _turnTimeStarterUnified = r'''const payload = JSON.parse(response.body);
const label = runtime.turn.startedAt + (runtime.device.timeZone ? " · " + runtime.device.timeZone : "");
const note = runtime.annotations.create("turn-time", label);
if (response.streaming) {
  if (!context.turnTimeShown) {
    if (payload.type === "response.output_text.delta" && typeof payload.delta === "string") {
      payload.delta = note + "\n" + payload.delta;
      context.turnTimeShown = true;
    } else if (payload.type === "content_block_delta" && payload.delta && payload.delta.type === "text_delta" && typeof payload.delta.text === "string") {
      payload.delta.text = note + "\n" + payload.delta.text;
      context.turnTimeShown = true;
    } else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].delta && typeof payload.choices[0].delta.content === "string") {
      payload.choices[0].delta.content = note + "\n" + payload.choices[0].delta.content;
      context.turnTimeShown = true;
    }
  }
} else if (Array.isArray(payload.output)) {
  for (let i = 0; i < payload.output.length; i += 1) {
    const item = payload.output[i];
    if (!Array.isArray(item.content)) continue;
    for (let j = 0; j < item.content.length; j += 1) {
      if (item.content[j].type === "output_text" && typeof item.content[j].text === "string") {
        item.content[j].text = note + "\n" + item.content[j].text;
        i = payload.output.length;
        break;
      }
    }
  }
} else if (Array.isArray(payload.content)) {
  payload.content.unshift({ type: "text", text: note });
} else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].message && typeof payload.choices[0].message.content === "string") {
  payload.choices[0].message.content = note + "\n" + payload.choices[0].message.content;
}
response.body = JSON.stringify(payload);''';

const _replyLanguageStarterUnified =
    r'''const payload = JSON.parse(request.body);
const guidance = "Reply in Simplified Chinese unless the user explicitly requests another language.";
if ("input" in payload || "instructions" in payload) {
  payload.instructions = typeof payload.instructions === "string"
    ? payload.instructions + "\n\n" + guidance
    : guidance;
} else if ("system" in payload || request.path.indexOf("/messages") !== -1) {
  if (typeof payload.system === "string") {
    payload.system += "\n\n" + guidance;
  } else if (Array.isArray(payload.system)) {
    payload.system.push({ type: "text", text: guidance });
  } else {
    payload.system = guidance;
  }
} else {
  if (!Array.isArray(payload.messages)) payload.messages = [];
  let message;
  for (let i = 0; i < payload.messages.length; i += 1) {
    if (payload.messages[i].role === "developer" || payload.messages[i].role === "system") {
      message = payload.messages[i];
      break;
    }
  }
  if (message && typeof message.content === "string") {
    message.content += "\n\n" + guidance;
  } else {
    payload.messages.unshift({ role: "developer", content: guidance });
  }
}
request.body = JSON.stringify(payload);''';

const _workspaceRulesStarterUnified =
    r'''const payload = JSON.parse(request.body);
const rules = {
  "example": "Treat workspace details as confidential and do not repeat secrets.",
  "work": "Treat workspace details as confidential and do not repeat secrets.",
  "personal": "Prefer concise answers and explain destructive steps before running them.",
};
const guidance = rules[runtime.workspace.label];
if (guidance) {
  if ("input" in payload || "instructions" in payload) {
    payload.instructions = typeof payload.instructions === "string"
      ? payload.instructions + "\n\n" + guidance
      : guidance;
  } else if ("system" in payload || request.path.indexOf("/messages") !== -1) {
    if (typeof payload.system === "string") {
      payload.system += "\n\n" + guidance;
    } else if (Array.isArray(payload.system)) {
      payload.system.push({ type: "text", text: guidance });
    } else {
      payload.system = guidance;
    }
  } else {
    if (!Array.isArray(payload.messages)) payload.messages = [];
    let message;
    for (let i = 0; i < payload.messages.length; i += 1) {
      if (payload.messages[i].role === "developer" || payload.messages[i].role === "system") {
        message = payload.messages[i];
        break;
      }
    }
    if (message && typeof message.content === "string") {
      message.content += "\n\n" + guidance;
    } else {
      payload.messages.unshift({ role: "developer", content: guidance });
    }
  }
  request.body = JSON.stringify(payload);
}''';

const _responseModelStarterUnified =
    r'''const payload = JSON.parse(response.body);
if (payload.type === "message_start" && payload.message && typeof payload.message.model === "string") {
  context.responseModel = payload.message.model;
}
if (payload.response && typeof payload.response.model === "string") {
  context.responseModel = payload.response.model;
}
if (typeof payload.model === "string") {
  context.responseModel = payload.model;
}
if (context.responseModel) {
  const note = runtime.annotations.create("response-model", context.responseModel);
  if (response.streaming) {
    if (!context.responseModelShown) {
      if (payload.type === "response.output_text.delta" && typeof payload.delta === "string") {
        payload.delta = note + "\n" + payload.delta;
        context.responseModelShown = true;
      } else if (payload.type === "content_block_delta" && payload.delta && payload.delta.type === "text_delta" && typeof payload.delta.text === "string") {
        payload.delta.text = note + "\n" + payload.delta.text;
        context.responseModelShown = true;
      } else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].delta && typeof payload.choices[0].delta.content === "string") {
        payload.choices[0].delta.content = note + "\n" + payload.choices[0].delta.content;
        context.responseModelShown = true;
      }
    }
  } else if (Array.isArray(payload.output)) {
    for (let i = 0; i < payload.output.length; i += 1) {
      const item = payload.output[i];
      if (!Array.isArray(item.content)) continue;
      for (let j = 0; j < item.content.length; j += 1) {
        if (item.content[j].type === "output_text" && typeof item.content[j].text === "string") {
          item.content[j].text = note + "\n" + item.content[j].text;
          i = payload.output.length;
          break;
        }
      }
    }
  } else if (Array.isArray(payload.content)) {
    payload.content.unshift({ type: "text", text: note });
  } else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].message && typeof payload.choices[0].message.content === "string") {
    payload.choices[0].message.content = note + "\n" + payload.choices[0].message.content;
  }
}
response.body = JSON.stringify(payload);''';

/// One routing set that runs a script or account rule: how many paths do,
/// which agents run it, and which versions they reference.
final class ScriptUsage {
  const ScriptUsage({
    required this.environmentId,
    required this.environmentName,
    required this.active,
    required this.flows,
    required this.revisions,
    this.agents = const [],
  });

  final String environmentId;
  final String environmentName;
  final bool active;
  final int flows;
  final Set<int> revisions;
  final List<String> agents;
}

/// Which routing sets run message script [transformId], active ones first.
List<ScriptUsage> scriptUsage(
  List<EnvironmentRecord> environments,
  String transformId, {
  AppCopy? copy,
}) {
  final usage = <ScriptUsage>[];
  for (final environment in environments) {
    var flows = 0;
    final revisions = <int>{};
    final agents = <String>[];
    for (final endpoint in environment.clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        final matched = plan.transforms.where((t) => t.id == transformId);
        if (matched.isEmpty) continue;
        flows += 1;
        revisions.addAll(matched.map((t) => t.revision));
        final agentName = copy != null
            ? shortAgentLabelForClientPlan(
                endpoint.clientOrigin,
                plan.clientProtocol,
                copy,
              )
            : endpoint.clientOrigin.host;
        if (!agents.contains(agentName)) agents.add(agentName);
      }
    }
    if (flows == 0) continue;
    usage.add(
      ScriptUsage(
        environmentId: environment.id,
        environmentName: environment.name,
        active: environment.state == 'active',
        flows: flows,
        revisions: revisions,
        agents: List.unmodifiable(agents),
      ),
    );
  }
  usage.sort((left, right) {
    if (left.active != right.active) return left.active ? -1 : 1;
    return left.environmentName.compareTo(right.environmentName);
  });
  return usage;
}

/// Which routing sets pick accounts with account rule [selectorId].
List<ScriptUsage> selectorUsage(
  List<EnvironmentRecord> environments,
  String selectorId, {
  AppCopy? copy,
}) {
  final usage = <ScriptUsage>[];
  for (final environment in environments) {
    var flows = 0;
    final revisions = <int>{};
    final agents = <String>[];
    for (final endpoint in environment.clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        for (final route in plan.routes) {
          final selector = route.accountPolicy.selector;
          if (selector == null || selector.id != selectorId) continue;
          flows += 1;
          revisions.add(selector.revision);
          final agentName = copy != null
              ? shortAgentLabelForClientPlan(
                  endpoint.clientOrigin,
                  plan.clientProtocol,
                  copy,
                )
              : endpoint.clientOrigin.host;
          if (!agents.contains(agentName)) agents.add(agentName);
        }
      }
    }
    if (flows == 0) continue;
    usage.add(
      ScriptUsage(
        environmentId: environment.id,
        environmentName: environment.name,
        active: environment.state == 'active',
        flows: flows,
        revisions: revisions,
        agents: List.unmodifiable(agents),
      ),
    );
  }
  usage.sort((left, right) {
    if (left.active != right.active) return left.active ? -1 : 1;
    return left.environmentName.compareTo(right.environmentName);
  });
  return usage;
}

/// What one script did to the last week's requests, as counts.
final class _ScriptActivityPanel extends StatelessWidget {
  const _ScriptActivityPanel({
    required this.tally,
    required this.window,
    required this.copy,
    super.key,
  });

  final ScriptTally? tally;
  final ScriptActivity window;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final text = Theme.of(context).textTheme;
    final title = window.truncated
        ? copy.format('code_library.activity.title_since', {
            'date': TimeFormat(copy).date(window.coveredFrom),
          })
        : copy.format('code_library.activity.title', {
            'days': window.generatedAt.difference(window.since).inDays,
          });
    Widget figure(String key, int value, Color? color, String label) => Column(
      key: Key(key),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$value',
          style: text.titleLarge?.copyWith(
            color: value > 0 ? color : null,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(label, style: text.bodySmall?.copyWith(color: colors.textMuted)),
      ],
    );
    final value = tally;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: colors.dividerSoft),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: text.titleSmall),
          const SizedBox(height: 8),
          if (value == null)
            Text(
              copy('code_library.activity.none'),
              style: text.bodySmall?.copyWith(color: colors.textMuted),
            )
          else ...[
            Wrap(
              spacing: 28,
              runSpacing: 8,
              children: [
                figure(
                  'code-library-activity-seen',
                  value.requests,
                  null,
                  copy('code_library.activity.seen'),
                ),
                figure(
                  'code-library-activity-changed',
                  value.changed,
                  colors.route,
                  copy('code_library.activity.changed'),
                ),
                figure(
                  'code-library-activity-blocked',
                  value.blocked,
                  colors.danger,
                  copy('code_library.activity.blocked'),
                ),
                figure(
                  'code-library-activity-failed',
                  value.failed,
                  colors.warning,
                  copy('code_library.activity.failed'),
                ),
              ],
            ),
            if (value.blockReasons.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '${copy('code_library.activity.reasons')} '
                '${value.blockReasons.map((r) => '${r.reason} × ${r.count}').join(' · ')}',
                style: text.bodySmall?.copyWith(color: colors.textMuted),
              ),
            ],
          ],
          const SizedBox(height: 6),
          Text(
            copy('code_library.activity.scope'),
            style: text.bodySmall?.copyWith(color: colors.textFaint),
          ),
        ],
      ),
    );
  }
}

/// Metadata and executable policy for one built-in transform starter, shared
/// with the Routing script picker so users can publish and attach a starter in
/// one step without leaving the routing editor.
final class BuiltInTransformStarter {
  const BuiltInTransformStarter({
    required this.key,
    required this.label,
    required this.detail,
    required this.policy,
  });

  final String key;
  final String label;
  final String detail;
  final TrafficTransformPolicy policy;
}

List<BuiltInTransformStarter> builtInTransformStarters(
  AppCopy copy, {
  String wireProtocol = 'anthropic_messages',
}) => [
  for (final starter in const [
    _TransformStarter.localIdentity,
    _TransformStarter.clientMetadata,
    _TransformStarter.agentIds,
    _TransformStarter.blockSecrets,
    _TransformStarter.privateContacts,
    _TransformStarter.turnTime,
    _TransformStarter.replyLanguage,
    _TransformStarter.workspaceRules,
    _TransformStarter.responseModel,
  ])
    BuiltInTransformStarter(
      key: starter.name,
      label: _starterLabel(copy, starter),
      detail: copy(_starterDetailKey(starter)),
      policy: starter == _TransformStarter.agentIds
          ? (() {
              final base = _starterPolicy(starter, wireProtocol);
              final parsed = parseHideAgentIdsSettings(base.requestJavaScript);
              if (parsed == null) return base;
              return TrafficTransformPolicy(
                requestJavaScript: applyHideAgentIdsSettings(
                  base.requestJavaScript,
                  parsed.copyWith(key: generatePrivateAgentIdKey()),
                ),
                responseJavaScript: base.responseJavaScript,
              );
            })()
          : _starterPolicy(starter, wireProtocol),
    ),
];
