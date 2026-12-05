import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/client_protections.dart';
import '../../core/api/control_models.dart';
import '../../core/api/acp_models.dart';
import '../../core/design/agent_identity.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'capture_conversation_tree.dart';
import 'capture_overview.dart';
import 'acp_view.dart';
import 'agent_connection.dart';
import 'conversation_timeline.dart';
import 'deletion_dialog.dart';
import 'evidence_search_dialog.dart';
import 'session_ledger.dart';
import 'settings_view.dart' show rootCAErrorMessage;
import 'setup_guide.dart';
import 'workbench_controller.dart';
import 'control_failure_notice.dart';
import 'routing_set_name.dart';

final class CapturesView extends StatefulWidget {
  const CapturesView({required this.controller, required this.copy, super.key});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<CapturesView> createState() => _CapturesViewState();
}

final class _CapturesViewState extends State<CapturesView> {
  final TextEditingController _filterController = TextEditingController();
  String _filter = '';
  bool _narrowDetail = false;
  bool _confirmRevoke = false;
  bool _masterVisible = true;
  double _masterWidth = ViberMetrics.masterPaneWidth;

  /// The session last marked as completing the setup guide. Seeded from the
  /// controller so returning to Sessions does not open it again.
  String? _connectedKey;

  @override
  void initState() {
    super.initState();
    _connectedKey = widget.controller.setupConnectedCaptureKey;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 760;
        final connected = widget.controller.setupConnectedCaptureKey;
        if (connected != _connectedKey) {
          _connectedKey = connected;
          // The guide's first request just arrived. The wide layout opens
          // its session in place of the guide; at phone width, open it too,
          // so the Connected notice shows instead of a bare list row.
          if (connected != null && narrow) _narrowDetail = true;
        }
        // The setup guide is decided from every loaded session; a filter
        // that matches nothing is a search result, never a fresh install.
        final guideActive =
            widget.controller.setupGuideEligible && _filter.trim().isEmpty;
        final connectOtherApp = _canCreateManual(widget.controller)
            ? () => _openCreateManualCapture(context)
            : null;
        final master = _CaptureMaster(
          controller: widget.controller,
          copy: widget.copy,
          guide: guideActive && narrow,
          guideActive: guideActive,
          onConnectOtherApp: connectOtherApp,
          filter: _filter,
          filterController: _filterController,
          onFilter: (value) => setState(() => _filter = value),
          onClearFilter: () => setState(() {
            _filterController.clear();
            _filter = '';
          }),
          onSearch: () => _openEvidenceSearch(context),
          onSearchFor: (text) => _openEvidenceSearch(context, query: text),
          onCreateManual: () => _openCreateManualCapture(context),
          onSelect: (key) {
            unawaited(widget.controller.selectCapture(key));
            if (narrow) setState(() => _narrowDetail = true);
          },
        );
        final detail = _CaptureDetail(
          controller: widget.controller,
          copy: widget.copy,
          guideActive: guideActive && !narrow,
          onConnectOtherApp: connectOtherApp,
          showBack: narrow,
          confirmRevoke: _confirmRevoke,
          onBack: () => setState(() {
            _narrowDetail = false;
            _confirmRevoke = false;
          }),
          onConfirmRevoke: (value) => setState(() => _confirmRevoke = value),
          onRotateManual: () => _openRotateManualCapture(context),
          onDeleteCapture: () => _confirmDeleteCapture(context),
          masterVisible: _masterVisible,
          onToggleMaster: narrow
              ? null
              : () => setState(() => _masterVisible = !_masterVisible),
        );
        final Widget content;
        if (narrow) {
          content = AnimatedSwitcher(
            duration: const Duration(milliseconds: 140),
            child: _narrowDetail && widget.controller.selectedCapture != null
                ? KeyedSubtree(
                    key: const ValueKey('capture-detail'),
                    child: detail,
                  )
                : KeyedSubtree(
                    key: const ValueKey('capture-master'),
                    child: master,
                  ),
          );
        } else {
          final maxWidth = math.min(
            ViberMetrics.masterPaneMaxWidth,
            constraints.maxWidth * 0.45,
          );
          final masterWidth = _masterWidth
              .clamp(ViberMetrics.masterPaneMinWidth, maxWidth)
              .toDouble();
          content = Row(
            children: [
              if (_masterVisible) ...[
                SizedBox(
                  key: const Key('capture-master-pane'),
                  width: masterWidth,
                  child: master,
                ),
                WorkbenchPaneDivider(
                  key: const Key('capture-master-divider'),
                  label: widget.copy('common.resize_directory'),
                  onDrag: (delta) => setState(() {
                    _masterWidth = (_masterWidth + delta)
                        .clamp(ViberMetrics.masterPaneMinWidth, maxWidth)
                        .toDouble();
                  }),
                ),
              ],
              Expanded(child: detail),
            ],
          );
        }
        final notice = widget.controller.inventoryNotice;
        final noticeText = notice == null
            ? null
            : widget.copy.maybe('notice.inventory.$notice');
        if (noticeText == null) return content;
        return Column(
          children: [
            InlineNotice(
              message: noticeText,
              onDismiss: widget.controller.clearInventoryNotice,
              dismissLabel: widget.copy('common.dismiss'),
            ),
            Expanded(child: content),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  void _openCreateManualCapture(BuildContext context) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => _ManualCaptureCreateDialog(
          controller: widget.controller,
          copy: widget.copy,
        ),
      ),
    );
  }

  void _openEvidenceSearch(BuildContext context, {String query = ''}) {
    unawaited(
      showEvidenceSearchDialog(
        context,
        controller: widget.controller,
        copy: widget.copy,
        initialQuery: query,
      ),
    );
  }

  void _confirmDeleteCapture(BuildContext context) {
    final capture = widget.controller.selectedCapture;
    if (capture == null) return;
    final subject = _deletionSubject(widget.controller, capture, widget.copy);
    unawaited(
      showDialog<DeletionOutcome>(
        context: context,
        builder: (_) => DeletionConfirmation(
          copy: widget.copy,
          title: widget.copy('deletion.capture.title'),
          subject: subject.join(' · '),
          subjectParts: subject,
          consequence: widget.copy('deletion.capture.consequence'),
          technicalDetails: widget.copy('deletion.capture.retention'),
          confirmLabel: widget.copy('deletion.capture.confirm'),
          onConfirm: () async {
            final result = await widget.controller.deleteCapture(capture.key);
            if (result == null) {
              throw widget.controller.inventoryFailure;
            }
            return result;
          },
        ),
      ),
    );
  }

  void _openRotateManualCapture(BuildContext context) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => _ManualCaptureRotateDialog(
          controller: widget.controller,
          copy: widget.copy,
        ),
      ),
    );
  }
}

bool _canCreateManual(WorkbenchController controller) =>
    (controller.webPrincipal == null || controller.webPrincipal!.owner) &&
    (controller.data?.environments.any(
          (environment) => environment.state == 'active',
        ) ??
        false);

final class _CaptureMaster extends StatelessWidget {
  const _CaptureMaster({
    required this.controller,
    required this.copy,
    required this.guide,
    required this.guideActive,
    required this.onConnectOtherApp,
    required this.filter,
    required this.filterController,
    required this.onFilter,
    required this.onClearFilter,
    required this.onSearch,
    required this.onSearchFor,
    required this.onCreateManual,
    required this.onSelect,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  /// Narrow layout: the setup guide sits at the top of the list body.
  final bool guide;

  /// The setup guide is on screen here or in the wide pane.
  final bool guideActive;
  final VoidCallback? onConnectOtherApp;
  final String filter;
  final TextEditingController filterController;
  final ValueChanged<String> onFilter;
  final VoidCallback onClearFilter;
  final VoidCallback onSearch;

  /// Opens Search with this text filled in and searched.
  final ValueChanged<String> onSearchFor;
  final VoidCallback onCreateManual;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final query = filter.trim().toLowerCase();
    bool matches(CaptureRecord capture) {
      if (query.isEmpty) return true;
      final managed = capture.managedRun;
      return [
        capture.displayName,
        capture.id,
        managed?.workspaceLabel ?? '',
        managed?.deviceName ?? '',
        managed?.cwd ?? '',
      ].any((value) => value.toLowerCase().contains(query));
    }

    final running = controller.runningCaptures
        .where(matches)
        .toList(growable: false);
    final history = controller.historicalCaptures
        .where(matches)
        .toList(growable: false);
    final canCreateManual = _canCreateManual(controller);
    final environments =
        controller.data?.environments ?? const <EnvironmentRecord>[];
    final noMatch = query.isNotEmpty && running.isEmpty && history.isEmpty;
    final webOwner = controller.webPrincipal?.owner == true && canCreateManual;
    // On this Mac the empty list leads to the Terminal command; elsewhere
    // the agent runs on another computer, so to the remote guide.
    final accessFocus = controller.terminalManagement
        ? AccessFocus.terminal
        : AccessFocus.remote;
    final accessLabel = Text(
      copy(
        controller.terminalManagement
            ? 'capture.empty.action'
            : 'capture.empty.web.action',
      ),
    );
    // A Web owner's main path is signing in and running an agent from a
    // computer, so the access guide is the filled button there.
    final accessGuide = webOwner
        ? FilledButton.icon(
            key: const Key('capture-empty-open-terminal-settings'),
            onPressed: () => controller.openAccessSettings(focus: accessFocus),
            icon: const Icon(Icons.terminal, size: 15),
            label: accessLabel,
          )
        : TextButton.icon(
            key: const Key('capture-empty-open-terminal-settings'),
            onPressed: () => controller.openAccessSettings(focus: accessFocus),
            icon: const Icon(Icons.terminal, size: 15),
            label: accessLabel,
          );
    final showGuide = TextButton(
      key: const Key('capture-empty-show-guide'),
      onPressed: controller.showSetupGuide,
      child: Text(copy('setup.show')),
    );
    return ColoredBox(
      color: context.viberColors.panel,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    textField: true,
                    label: copy('capture.search'),
                    child: CompactSearchField(
                      key: const Key('capture-filter'),
                      controller: filterController,
                      hintText: copy('capture.search'),
                      onChanged: onFilter,
                      onClear: filter.isEmpty ? null : onClearFilter,
                      clearLabel: copy('capture.search.clear'),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: const Key('evidence-search-open'),
                  onPressed: onSearch,
                  tooltip: copy('evidence_search.open'),
                  constraints: const BoxConstraints.tightFor(
                    width: ViberMetrics.controlHeight,
                    height: ViberMetrics.controlHeight,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.manage_search, size: 17),
                ),
                const SizedBox(width: 2),
                IconButton(
                  key: const Key('manual-capture-create'),
                  onPressed: canCreateManual ? onCreateManual : null,
                  tooltip: copy('capture.manual.create'),
                  constraints: const BoxConstraints.tightFor(
                    width: ViberMetrics.controlHeight,
                    height: ViberMetrics.controlHeight,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.add_link, size: 17),
                ),
              ],
            ),
          ),
          Expanded(
            child: guideActive && !guide && running.isEmpty && history.isEmpty
                ? Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        ViberSpacing.lg,
                        ViberSpacing.lg,
                        ViberSpacing.lg,
                        0,
                      ),
                      child: Text(
                        copy('capture.empty'),
                        key: const Key('capture-empty-guide-placeholder'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  )
                : !guide &&
                      query.isEmpty &&
                      running.isEmpty &&
                      history.isEmpty &&
                      controller.data?.captureNextCursor == null
                ? CenteredMessage(
                    // The filter icon belongs to a filter that matched
                    // nothing; an empty list is just empty.
                    icon: Icons.adjust,
                    title: copy('capture.empty'),
                    detail: copy(
                      webOwner
                          ? 'capture.empty.web.detail'
                          : 'capture.empty.detail',
                    ),
                    action: webOwner
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              accessGuide,
                              const SizedBox(height: ViberSpacing.sm),
                              OutlinedButton.icon(
                                key: const Key('capture-empty-create-manual'),
                                onPressed: onCreateManual,
                                icon: const Icon(Icons.add_link, size: 16),
                                label: Text(copy('capture.manual.create')),
                              ),
                              showGuide,
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [accessGuide, showGuide],
                          ),
                  )
                : ListView(
                    children: [
                      if (guide) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            ViberSpacing.xl,
                            ViberSpacing.xl,
                            ViberSpacing.xl,
                            ViberSpacing.lg,
                          ),
                          child: SetupGuide(
                            controller: controller,
                            copy: copy,
                            onConnectOtherApp: onConnectOtherApp,
                          ),
                        ),
                      ],
                      if ((!guide && !noMatch) || running.isNotEmpty)
                        SectionLabel(
                          label: copy('capture.running'),
                          count: running.length,
                        ),
                      for (final capture in running)
                        _CaptureRow(
                          capture: capture,
                          copy: copy,
                          cannotConnect: agentCannotConnect(
                            capture,
                            captureEnvironment(capture, environments),
                          ),
                          activityAt: _activityAt(capture),
                          selected:
                              capture.key == controller.selectedCaptureKey,
                          onPressed: () => onSelect(capture.key),
                        ),
                      if ((!guide && !noMatch) || history.isNotEmpty)
                        SectionLabel(
                          label: copy('capture.history'),
                          count: history.length,
                        ),
                      for (final capture in history)
                        _CaptureRow(
                          capture: capture,
                          copy: copy,
                          cannotConnect: agentCannotConnect(
                            capture,
                            captureEnvironment(capture, environments),
                          ),
                          activityAt: _activityAt(capture),
                          selected:
                              capture.key == controller.selectedCaptureKey,
                          onPressed: () => onSelect(capture.key),
                        ),
                      if (noMatch)
                        // A filter that matches nothing is a search result,
                        // never the first-run state.
                        CenteredMessage(
                          key: const Key('capture-filter-no-match'),
                          icon: Icons.filter_alt_off,
                          title: copy.format('capture.search.no_match', {
                            'filter': filter.trim(),
                          }),
                          detail: copy.sentences([
                            copy('capture.search.hint'),
                            if (controller.data?.captureNextCursor != null)
                              copy('capture.search.load_hint'),
                          ]),
                          action: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              OutlinedButton.icon(
                                key: const Key('capture-filter-clear'),
                                onPressed: onClearFilter,
                                icon: const Icon(
                                  Icons.filter_alt_off,
                                  size: 15,
                                ),
                                label: Text(
                                  copy('capture.search.clear_action'),
                                ),
                              ),
                              const SizedBox(height: ViberSpacing.xs),
                              TextButton.icon(
                                key: const Key(
                                  'capture-filter-search-requests',
                                ),
                                onPressed: () => onSearchFor(filter.trim()),
                                icon: const Icon(Icons.manage_search, size: 15),
                                label: Text(
                                  copy.format('capture.search.requests', {
                                    'filter': filter.trim(),
                                  }),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (controller.captureDirectoryError case final error?)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                          child: InlineNotice(message: error, error: true),
                        ),
                      if (controller.data?.captureNextCursor != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 9, 8, 0),
                          child: OutlinedButton.icon(
                            key: const Key('captures-load-more'),
                            onPressed: controller.captureDirectoryLoading
                                ? null
                                : () =>
                                      unawaited(controller.loadMoreCaptures()),
                            icon: controller.captureDirectoryLoading
                                ? const SizedBox.square(
                                    dimension: 12,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.5,
                                    ),
                                  )
                                : const Icon(Icons.history, size: 14),
                            label: Text(copy('capture.load_more')),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  DateTime _activityAt(CaptureRecord capture) => capture.activityAt;
}

final class _CaptureRow extends StatelessWidget {
  const _CaptureRow({
    required this.capture,
    required this.copy,
    required this.activityAt,
    required this.selected,
    required this.onPressed,
    this.cannotConnect = false,
  });

  final CaptureRecord capture;

  /// The agent cannot connect through ViberMate (see agentCannotConnect).
  final bool cannotConnect;
  final AppCopy copy;
  final DateTime activityAt;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final managed = capture.managedRun;
    final subtitle =
        managed?.workspaceLabel ??
        managed?.cwd ??
        capture.manualCapture?.clientClass ??
        capture.id;
    final activity = TimeFormat(copy).age(activityAt);
    final state = copy.localized('capture.state', capture.state);
    // The slot under the time carries the session's outcome; a launch that
    // stopped before its agent started is the one outcome shown here.
    final outcome = capture.stoppedBeforeStart
        ? copy('capture.launch_incomplete.badge')
        : cannotConnect
        ? copy('capture.cannot_connect.badge')
        : null;
    return Semantics(
      key: Key('capture-row-${capture.key}'),
      selected: selected,
      button: true,
      label: [capture.displayName, subtitle, state, ?outcome].join(', '),
      child: Material(
        color: selected ? context.viberColors.selection : Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          canRequestFocus: true,
          focusColor: context.viberColors.focus.withValues(alpha: 0.15),
          child: Container(
            height: 8 + 40 * MediaQuery.textScalerOf(context).scale(13) / 13,
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  width: 2,
                  color: selected
                      ? context.viberColors.route
                      : Colors.transparent,
                ),
                bottom: BorderSide(color: context.viberColors.dividerSoft),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(8, 4, 7, 4),
            child: Row(
              children: [
                _CaptureGlyph(capture: capture),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              capture.isACP
                                  ? '${capture.displayName} · ACP'
                                  : capture.displayName,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          Text(
                            activity,
                            key: Key('capture-activity-${capture.key}'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          if (outcome case final value?) ...[
                            const SizedBox(width: ViberSpacing.sm),
                            Text(
                              value,
                              key: Key('capture-outcome-${capture.key}'),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    // "Didn't start" is a failed outcome, as
                                    // in the ledger; "Can't connect" is red.
                                    color: capture.stoppedBeforeStart
                                        ? context.viberColors.warning
                                        : context.viberColors.danger,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _CaptureGlyph extends StatelessWidget {
  const _CaptureGlyph({
    required this.capture,
    this.size = ViberMetrics.controlHeight,
    this.glyphSize = 16,
  });

  final CaptureRecord capture;
  final double size;
  final double glyphSize;

  @override
  Widget build(BuildContext context) {
    final color = capture.isManual
        ? context.viberColors.warning
        : context.viberColors.route;
    return AgentIdentityMark(
      candidates: [capture.displayName, capture.managedRun?.executableLabel],
      fallbackLabel: capture.displayName,
      fallbackIcon: capture.isManual ? Icons.link : Icons.terminal,
      fallbackColor: color,
      muted: !capture.running,
      size: size,
      glyphSize: glyphSize,
    );
  }
}

final class _CaptureDetail extends StatelessWidget {
  const _CaptureDetail({
    required this.controller,
    required this.copy,
    required this.guideActive,
    required this.onConnectOtherApp,
    required this.showBack,
    required this.confirmRevoke,
    required this.onBack,
    required this.onConfirmRevoke,
    required this.onRotateManual,
    required this.onDeleteCapture,
    required this.masterVisible,
    required this.onToggleMaster,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  /// The setup guide owns this pane while nothing is selected.
  final bool guideActive;
  final VoidCallback? onConnectOtherApp;
  final bool showBack;
  final bool confirmRevoke;
  final VoidCallback onBack;
  final ValueChanged<bool> onConfirmRevoke;
  final VoidCallback onRotateManual;
  final VoidCallback onDeleteCapture;
  final bool masterVisible;
  final VoidCallback? onToggleMaster;

  @override
  Widget build(BuildContext context) {
    final capture = controller.selectedCapture;
    if (capture == null && guideActive) {
      // The detail pane sits in a Row that does not stretch its children.
      return SizedBox.expand(
        child: ColoredBox(
          color: context.viberColors.panel,
          child: SingleChildScrollView(
            key: const Key('setup-guide-pane'),
            padding: const EdgeInsets.fromLTRB(
              ViberSpacing.xxl,
              40,
              ViberSpacing.xxl,
              ViberSpacing.xxl,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: SetupGuide(
                  controller: controller,
                  copy: copy,
                  onConnectOtherApp: onConnectOtherApp,
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (capture == null) {
      return CenteredMessage(icon: Icons.adjust, title: copy('capture.select'));
    }
    final assignment = controller.selectedAssignment;
    final environment = controller.data?.environments
        .where((candidate) => candidate.id == assignment?.environmentId)
        .firstOrNull;
    final route = _routeForCapture(capture, environment);
    final endpoint = controller.data?.endpoints
        .where((candidate) => candidate.id == route?.endpointId)
        .firstOrNull;
    final account = controller.data?.accounts
        .where(
          (candidate) => candidate.id == route?.accountPolicy.fixedAccountId,
        )
        .firstOrNull;
    final accountPolicy = route?.accountPolicy;
    final frozenFixedAccount = accountPolicy?.accounts
        .where((candidate) => candidate.id == accountPolicy.fixedAccountId)
        .firstOrNull;
    final selector = accountPolicy?.selector;
    final accountAuthority = switch (accountPolicy?.mode) {
      _ when assignment == null => copy(
        controller.selectedCaptureLaunchIncomplete
            ? 'capture.assignment.missing'
            : controller.detailLoading
            ? 'common.loading'
            : 'capture.assignment.unavailable',
      ),
      'fixed' =>
        account?.displayName ??
            frozenFixedAccount?.displayName ??
            accountPolicy!.fixedAccountId,
      'javascript' when selector != null =>
        '${copy('environment.account.javascript')} · ${selector.displayName} · ${copy.format('common.revision.short', {'revision': selector.revision})}',
      _ => copy('common.client_passthrough'),
    };
    final accountMatches =
        route == null ||
        route.accountPolicy.mode != 'fixed' ||
        account != null && endpoint != null && account.isLinkedTo(endpoint.id);
    final notice = controller.operationNotice;
    return ColoredBox(
      color: context.viberColors.canvas,
      child: Column(
        children: [
          // The way back stays while the session opened from the guide
          // shows its Connected notice, so its header does not jump up the
          // moment the first request arrives.
          if (guideActive ||
              (!showBack && controller.keepsSetupBack(capture.key)))
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
              color: context.viberColors.panel,
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('setup-back'),
                onPressed: controller.backToSetupGuide,
                icon: const Icon(Icons.arrow_back, size: 14),
                label: Text(copy('setup.back')),
              ),
            ),
          if (controller.captureInspectionFailure case final failure?)
            ControlFailureNotice(
              message: failure.messageKey,
              diagnostic: failure.diagnostic,
              copy: copy,
            ),
          if (controller.errorMessage case final message?)
            InlineNotice(message: message, error: true),
          if (notice case final value? when copy.maybe('notice.$value') != null)
            InlineNotice(
              message: copy('notice.$value'),
              onDismiss: controller.clearNotice,
              dismissLabel: copy('common.dismiss'),
            ),
          _CaptureContext(
            acp: controller.selectedACP,
            capture: capture,
            assignment: assignment,
            protections: controller.selectedCaptureProtections,
            environments: controller.data?.environments ?? const [],
            conversations: controller.captureConversations,
            conversationsLoaded:
                controller.selectedCaptureConversations != null,
            hasEarlierConversations:
                controller.selectedCaptureConversations?.nextCursor != null,
            copy: copy,
            showBack: showBack,
            confirmRevoke: confirmRevoke,
            mutating: controller.mutating,
            onBack: onBack,
            onConfirmRevoke: onConfirmRevoke,
            onRotate: onRotateManual,
            onDelete: onDeleteCapture,
            onApplyLatestEnvironment: () =>
                unawaited(controller.applyLatestSelectedCaptureEnvironment()),
            routeDetail: [
              if (endpoint != null) endpoint.displayName,
              accountAuthority,
            ].join('  ·  '),
            masterVisible: masterVisible,
            onToggleMaster: onToggleMaster,
            onSearch: () => unawaited(
              showEvidenceSearchDialog(
                context,
                controller: controller,
                copy: copy,
              ),
            ),
            onRevoke: () async {
              final success = await controller.revokeSelectedManualCapture();
              if (success) onConfirmRevoke(false);
            },
          ),
          if (controller.setupConnectedCaptureKey == capture.key)
            SetupConnectedNotice(
              capture: capture,
              controller: controller,
              copy: copy,
            ),
          if (!accountMatches)
            InlineNotice(
              message: copy('environment.account.invalid'),
              error: true,
            ),
          Expanded(
            child: controller.detailLoading
                ? const Center(child: CompactProgressIndicator())
                : controller.captureDetailError != null &&
                      (controller.selectedCaptureConversations == null ||
                          controller.selectedCapturePage == null) &&
                      controller.selectedACP == null
                ? CenteredMessage(
                    icon: Icons.error_outline,
                    title: copy('capture.detail.unavailable'),
                    detail: copy('capture.detail.unavailable.detail'),
                    action: OutlinedButton.icon(
                      key: const Key('capture-detail-retry'),
                      onPressed: () => unawaited(controller.refresh()),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text(copy('common.retry')),
                    ),
                  )
                : controller.selectedCaptureLaunchIncomplete
                ? _LaunchStoppedMessage(
                    capture: capture,
                    controller: controller,
                    copy: copy,
                  )
                : controller.selectedACP == null &&
                      controller.captureConversations.isEmpty &&
                      agentCannotConnect(capture, environment)
                ? _CannotConnectMessage(
                    capture: capture,
                    controller: controller,
                    copy: copy,
                  )
                : controller.selectedACP != null
                ? ACPObservationView(
                    record: controller.selectedACP!,
                    copy: copy,
                    running: capture.running,
                  )
                : _CaptureConversationWorkspace(
                    controller: controller,
                    copy: copy,
                  ),
          ),
        ],
      ),
    );
  }

  static EnvironmentRoute? _routeForCapture(
    CaptureRecord capture,
    EnvironmentRecord? environment,
  ) {
    if (environment == null) return null;
    final executable = capture.managedRun?.executableLabel.toLowerCase() ?? '';
    final desired = executable.contains('codex')
        ? 'openai'
        : executable.contains('claude')
        ? 'anthropic'
        : '';
    for (final endpoint in environment.clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        if (desired.isNotEmpty && !plan.clientProtocol.contains(desired)) {
          continue;
        }
        final upstream = plan.destination.upstream;
        if (upstream == null) continue;
        return upstream.routes
                .where((route) => route.id == upstream.defaultRouteId)
                .firstOrNull ??
            upstream.routes.firstOrNull;
      }
    }
    return environment.routes.firstOrNull;
  }
}

/// In place of the empty request list of an agent that cannot connect.
final class _CannotConnectMessage extends StatelessWidget {
  const _CannotConnectMessage({
    required this.capture,
    required this.controller,
    required this.copy,
  });

  final CaptureRecord capture;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => CenteredMessage(
    key: const Key('capture-cannot-connect'),
    icon: Icons.error_outline,
    title: copy('capture.client.compatibility.blocked'),
    detail: cannotConnectDetail(copy, controller, capture),
  );
}

/// In place of the request list of a launch that stopped before its agent
/// started: why, and the one action that helps. Delete stays in the header.
final class _LaunchStoppedMessage extends StatelessWidget {
  const _LaunchStoppedMessage({
    required this.capture,
    required this.controller,
    required this.copy,
  });

  final CaptureRecord capture;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final needsRoot = launchNeedsRoot(controller, capture);
    final action = launchStoppedAction(
      controller: controller,
      copy: copy,
      capture: capture,
      keyPrefix: 'capture-launch',
    );
    return CenteredMessage(
      key: const Key('capture-launch-stopped'),
      icon: Icons.error_outline,
      title: copy.format('capture.launch_incomplete', {
        'agent': capture.displayName,
      }),
      detail: launchStoppedDetail(copy, controller, capture),
      action: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?action,
          if (controller.rootCAError case final error? when needsRoot) ...[
            const SizedBox(height: ViberSpacing.sm),
            Text(
              rootCAErrorMessage(copy, error),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.viberColors.danger,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

final class _CaptureConversationWorkspace extends StatefulWidget {
  const _CaptureConversationWorkspace({
    required this.controller,
    required this.copy,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_CaptureConversationWorkspace> createState() =>
      _CaptureConversationWorkspaceState();
}

final class _CaptureConversationWorkspaceState
    extends State<_CaptureConversationWorkspace> {
  static const _minimumDirectoryWidth = 196.0;
  static const _maximumDirectoryWidth = 420.0;

  double _directoryWidth = 260;
  final Set<String> _collapsed = <String>{};
  final _conversationStorage = PageStorageBucket();
  String? _captureKey;
  String? _selectedSessionKey;
  bool _ledgerWithoutBodies = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final copy = widget.copy;
    final conversations = controller.captureConversations;
    final nextCaptureKey = controller.selectedCapture?.key;
    if (_captureKey != nextCaptureKey) {
      _captureKey = nextCaptureKey;
      _selectedSessionKey = null;
      _ledgerWithoutBodies = false;
      _collapsed.clear();
    }
    final sessions = _captureSessionGroups(conversations);
    // Capture-wide only: launch-summary EXISTS or every directory latest is
    // known-absent. The selected conversation's timeline must not hide retained
    // bodies that still exist on other conversations.
    final withoutBodies = controller.captureBodiesKnownAbsent;
    final selected = controller.selectedCaptureConversation;
    final selectedConversationSession = sessions
        .where(
          (session) => session.conversations.any(
            (conversation) => conversation.key == selected?.key,
          ),
        )
        .firstOrNull;
    if (!sessions.any((session) => session.key == _selectedSessionKey)) {
      _selectedSessionKey =
          selectedConversationSession?.key ?? sessions.firstOrNull?.key;
    }
    final selectedSession = sessions
        .where((session) => session.key == _selectedSessionKey)
        .firstOrNull;
    final visibleConversations =
        selectedSession?.conversations ?? conversations;
    final tree = _captureConversationTree(visibleConversations);
    // No retained bodies: statistics only. Do not mount the conversation
    // directory, timeline, or Overview/Records chrome — those loads are wasted.
    if (withoutBodies) {
      // Statistics first, as before. What the scripts did to each request is
      // recorded without content, so the ledger is still available.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<bool>(
                key: const Key('capture-ledger-mode'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: false,
                    label: Text(
                      copy('capture.summary.overview'),
                      softWrap: false,
                    ),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text(
                      copy('capture.summary.requests'),
                      softWrap: false,
                    ),
                  ),
                ],
                selected: {_ledgerWithoutBodies},
                onSelectionChanged: (value) =>
                    setState(() => _ledgerWithoutBodies = value.single),
              ),
            ),
          ),
          Expanded(
            child: _ledgerWithoutBodies
                ? SessionLedger(
                    key: ValueKey(
                      'session-ledger:${controller.selectedCaptureKey ?? 'empty'}',
                    ),
                    controller: controller,
                    copy: copy,
                    activities: const [],
                    canLoadEarlier: false,
                    loadingEarlier: false,
                    onLoadEarlier: () {},
                    onReadConversation: null,
                    wholeSessionOnly: true,
                  )
                : CaptureRequestOverview(
                    controller: controller,
                    copy: copy,
                    withoutBodies: true,
                    onShowRecords: () {},
                  ),
          ),
        ],
      );
    }
    final timelineTitle = selected?.exchangeScoped == true
        ? copy('conversation.exchanges_title')
        : copy('capture.conversation');
    Widget timeline =
        controller.captureActivitiesLoading &&
            controller.selectedCapturePage == null
        ? CompactLoadingMessage(label: copy('common.loading'))
        : ConversationReadingView(
            storage: _conversationStorage,
            key: ValueKey(
              'capture-timeline:${controller.selectedCaptureConversationKey ?? 'empty'}',
            ),
            controller: controller,
            activities: controller.selectedActivities,
            copy: copy,
            title: timelineTitle,
            canLoadEarlier: controller.selectedCapturePage?.nextCursor != null,
            loadingEarlier: controller.captureActivitiesLoading,
            exchangeScoped: selected?.exchangeScoped ?? false,
            onLoadEarlier: () =>
                unawaited(controller.loadMoreSelectedCapture()),
          );
    final Widget ledger =
        !controller.captureLedgerWholeSession &&
            controller.captureActivitiesLoading &&
            controller.selectedCapturePage == null
        ? CompactLoadingMessage(label: copy('common.loading'))
        : SessionLedger(
            // Across the whole session the ledger keeps its filter and
            // selection when the conversation above changes.
            key: ValueKey(
              controller.captureLedgerWholeSession
                  ? 'session-ledger:${controller.selectedCaptureKey ?? 'empty'}'
                  : 'session-ledger:${controller.selectedCaptureConversationKey ?? 'empty'}',
            ),
            controller: controller,
            copy: copy,
            activities: controller.selectedActivities,
            canLoadEarlier: controller.selectedCapturePage?.nextCursor != null,
            loadingEarlier: controller.captureActivitiesLoading,
            onLoadEarlier: () =>
                unawaited(controller.loadMoreSelectedCapture()),
            onReadConversation: () => controller.selectCaptureDetailMode(
              CaptureDetailMode.conversation,
            ),
          );
    timeline = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerLeft,
            // On the Web the first layout can run before the CJK fallback font
            // arrives, and equal-width segments keep that narrow measurement.
            // A minimum width keeps either language's label whole.
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 264),
              child: SegmentedButton<CaptureDetailMode>(
                key: const Key('capture-evidence-mode'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: CaptureDetailMode.requests,
                    label: Text(
                      copy('capture.summary.requests'),
                      softWrap: false,
                    ),
                  ),
                  ButtonSegment(
                    value: CaptureDetailMode.conversation,
                    label: Text(
                      copy('capture.summary.records'),
                      softWrap: false,
                    ),
                  ),
                  ButtonSegment(
                    value: CaptureDetailMode.overview,
                    label: Text(
                      copy('capture.summary.overview'),
                      softWrap: false,
                    ),
                  ),
                ],
                selected: {controller.captureDetailMode},
                onSelectionChanged: (value) =>
                    controller.selectCaptureDetailMode(value.single),
              ),
            ),
          ),
        ),
        Expanded(
          child: switch (controller.captureDetailMode) {
            CaptureDetailMode.requests => ledger,
            CaptureDetailMode.conversation => timeline,
            CaptureDetailMode.overview => CaptureRequestOverview(
              controller: controller,
              copy: copy,
              withoutBodies: withoutBodies,
              onShowRecords: () => controller.selectCaptureRequestRecords(true),
            ),
          },
        ),
      ],
    );
    final hasExactSession = sessions.any(
      (session) => session.sessionId != null,
    );
    if (conversations.length <= 1 && !hasExactSession) return timeline;

    void selectSession(String key) {
      final session = sessions.where((value) => value.key == key).firstOrNull;
      if (session == null) return;
      setState(() {
        _selectedSessionKey = key;
        _collapsed.clear();
      });
      final preferred = _preferredSessionConversation(session.conversations);
      if (preferred != null) {
        unawaited(controller.selectCaptureConversation(preferred.key));
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 1040) {
          return Column(
            children: [
              _CaptureSessionSelector(
                sessions: sessions,
                selectedKey: _selectedSessionKey,
                copy: copy,
                onSelected: selectSession,
              ),
              if (visibleConversations.length > 1)
                _CaptureConversationSelector(
                  conversations: tree,
                  selectedKey: controller.selectedCaptureConversationKey,
                  copy: copy,
                  onSelected: (key) =>
                      unawaited(controller.selectCaptureConversation(key)),
                ),
              Expanded(child: timeline),
            ],
          );
        }
        final maximumWidth = math.min(
          _maximumDirectoryWidth,
          constraints.maxWidth * 0.42,
        );
        final directoryWidth = _directoryWidth
            .clamp(_minimumDirectoryWidth, maximumWidth)
            .toDouble();
        return Row(
          children: [
            SizedBox(
              key: const Key('capture-conversation-pane'),
              width: directoryWidth,
              child: _CaptureConversationDirectory(
                conversations: tree,
                sessions: sessions,
                selectedSessionKey: _selectedSessionKey,
                collapsed: _collapsed,
                selectedKey: controller.selectedCaptureConversationKey,
                copy: copy,
                onSelected: (key) =>
                    unawaited(controller.selectCaptureConversation(key)),
                onSessionSelected: selectSession,
                onToggleBranch: (key) => setState(() {
                  if (!_collapsed.add(key)) _collapsed.remove(key);
                }),
              ),
            ),
            WorkbenchPaneDivider(
              key: const Key('capture-conversation-divider'),
              label: copy('common.resize_directory'),
              onDrag: (delta) => setState(() {
                _directoryWidth = (_directoryWidth + delta)
                    .clamp(_minimumDirectoryWidth, maximumWidth)
                    .toDouble();
              }),
            ),
            Expanded(child: timeline),
          ],
        );
      },
    );
  }
}

final class _CaptureSessionGroup {
  const _CaptureSessionGroup({
    required this.key,
    required this.client,
    required this.sessionId,
    required this.conversations,
  });

  final String key;
  final String? client;
  final String? sessionId;
  final List<ConversationSummary> conversations;
}

const _unresolvedCaptureSessionKey = 'unresolved';

List<_CaptureSessionGroup> _captureSessionGroups(
  List<ConversationSummary> conversations,
) {
  final grouped = <String, List<ConversationSummary>>{};
  final identities = <String, ({String? client, String? sessionId})>{};
  for (final conversation in conversations) {
    final identity = conversation.conversation.clientIdentity;
    final exact = identity != null && identity.sessionId.isNotEmpty;
    final key = exact
        ? '${identity.client}:${identity.sessionId}'
        : _unresolvedCaptureSessionKey;
    (grouped[key] ??= []).add(conversation);
    identities[key] = (
      client: exact ? identity.client : null,
      sessionId: exact ? identity.sessionId : null,
    );
  }
  final result = grouped.entries
      .map((entry) {
        final identity = identities[entry.key]!;
        return _CaptureSessionGroup(
          key: entry.key,
          client: identity.client,
          sessionId: identity.sessionId,
          conversations: List.unmodifiable(entry.value),
        );
      })
      .toList(growable: false);
  result.sort((left, right) {
    final leftTime = left.conversations
        .map((value) => value.latest.occurredAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final rightTime = right.conversations
        .map((value) => value.latest.occurredAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final byTime = rightTime.compareTo(leftTime);
    return byTime != 0 ? byTime : left.key.compareTo(right.key);
  });
  return List.unmodifiable(result);
}

ConversationSummary? _preferredSessionConversation(
  List<ConversationSummary> values,
) =>
    values.where((value) => value.conversation.kind == 'main').firstOrNull ??
    values.where((value) => value.conversation.kind == 'agent').firstOrNull ??
    values.firstOrNull;

String _captureSessionTitle(AppCopy copy, _CaptureSessionGroup session) {
  final sessionId = session.sessionId;
  if (sessionId == null) return copy('capture.session_unavailable');
  final client = switch (session.client) {
    'codex' => 'Codex',
    'claude' => 'Claude',
    final value? => value,
    null => 'Agent',
  };
  return '$client  ·  ${_compactOpaqueIdentity(sessionId)}';
}

String _compactOpaqueIdentity(String value) {
  if (value.length <= 16) return value;
  return '${value.substring(0, 6)}…${value.substring(value.length - 8)}';
}

final class _CaptureSessionSelector extends StatelessWidget {
  const _CaptureSessionSelector({
    required this.sessions,
    required this.selectedKey,
    required this.copy,
    required this.onSelected,
  });

  final List<_CaptureSessionGroup> sessions;
  final String? selectedKey;
  final AppCopy copy;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final field = CompactSelectField<String>(
      key: ValueKey('capture-session-select:$selectedKey'),
      initialValue: selectedKey,
      isExpanded: true,
      items: [
        for (final session in sessions)
          DropdownMenuItem(
            key: Key('capture-session-option-${session.key}'),
            value: session.key,
            child: Text(
              _captureSessionTitle(copy, session),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: sessions.length < 2
          ? null
          : (value) {
              if (value != null) onSelected(value);
            },
    );
    final label = Text(
      copy('capture.session'),
      style: Theme.of(
        context,
      ).textTheme.labelSmall?.copyWith(color: context.viberColors.textMuted),
    );
    final help = ContextHelpButton(
      key: const Key('capture-session-help'),
      tooltip: copy('capture.session_scope'),
      title: copy('capture.session'),
      message: copy('capture.session_scope'),
      copy: copy,
    );
    return Container(
      key: const Key('capture-session-selector'),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border(bottom: BorderSide(color: context.viberColors.divider)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          if (constraints.maxWidth < 520 * scale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: label),
                    help,
                  ],
                ),
                const SizedBox(height: 2),
                field,
              ],
            );
          }
          return Row(
            children: [
              label,
              const SizedBox(width: 10),
              Expanded(child: field),
              const SizedBox(width: 4),
              help,
            ],
          );
        },
      ),
    );
  }
}

final class _CaptureConversationSelector extends StatelessWidget {
  const _CaptureConversationSelector({
    required this.conversations,
    required this.selectedKey,
    required this.copy,
    required this.onSelected,
  });

  final List<CaptureConversationTreeEntry<ConversationSummary>> conversations;
  final String? selectedKey;
  final AppCopy copy;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('capture-conversation-selector'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border(bottom: BorderSide(color: context.viberColors.divider)),
      ),
      child: Row(
        children: [
          Text(
            copy('capture.conversations'),
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              label: copy('capture.conversation_select'),
              child: CompactSelectField<String>(
                key: ValueKey('capture-conversation-select:$selectedKey'),
                initialValue: selectedKey,
                isExpanded: true,
                items: [
                  for (final entry in conversations.indexed)
                    DropdownMenuItem(
                      value: entry.$2.value.key,
                      child: Text(
                        '${entry.$2.depth == 0 ? '' : '${'  ' * entry.$2.depth}\u21b3 '}'
                        '${_captureConversationTitle(copy, entry.$2.value, entry.$1)}  ·  '
                        '${copy.plural('conversations.turn_count', entry.$2.value.turnCount)}',
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) onSelected(value);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _CaptureConversationDirectory extends StatelessWidget {
  const _CaptureConversationDirectory({
    required this.conversations,
    required this.sessions,
    required this.selectedSessionKey,
    required this.collapsed,
    required this.selectedKey,
    required this.copy,
    required this.onSelected,
    required this.onSessionSelected,
    required this.onToggleBranch,
  });

  final List<CaptureConversationTreeEntry<ConversationSummary>> conversations;
  final List<_CaptureSessionGroup> sessions;
  final String? selectedSessionKey;
  final Set<String> collapsed;
  final String? selectedKey;
  final AppCopy copy;
  final ValueChanged<String> onSelected;
  final ValueChanged<String> onSessionSelected;
  final ValueChanged<String> onToggleBranch;

  @override
  Widget build(BuildContext context) {
    final byKey = <String, CaptureConversationTreeEntry<ConversationSummary>>{
      for (final entry in conversations) entry.key: entry,
    };
    bool visible(CaptureConversationTreeEntry<ConversationSummary> entry) {
      var parentKey = entry.parentKey;
      while (parentKey != null) {
        if (collapsed.contains(parentKey)) return false;
        parentKey = byKey[parentKey]?.parentKey;
      }
      return true;
    }

    final visibleConversations = conversations.where(visible).toList();
    return ColoredBox(
      color: context.viberColors.panel,
      child: Column(
        children: [
          _CaptureSessionSelector(
            sessions: sessions,
            selectedKey: selectedSessionKey,
            copy: copy,
            onSelected: onSessionSelected,
          ),
          SectionLabel(
            label: copy('capture.conversations'),
            count: conversations.length,
          ),
          Expanded(
            child: ListView.builder(
              itemCount: visibleConversations.length,
              itemBuilder: (context, index) {
                final treeEntry = visibleConversations[index];
                final conversation = treeEntry.value;
                final selected = conversation.key == selectedKey;
                final title = _captureConversationTitle(
                  copy,
                  conversation,
                  conversations.indexOf(treeEntry),
                );
                final subtitle = [
                  copy.plural(
                    'conversations.turn_count',
                    conversation.turnCount,
                  ),
                  TimeFormat(copy).age(conversation.latest.occurredAt),
                ].join('  ·  ');
                final statusLabel = copy('activity.status.${treeEntry.status}');
                return Tooltip(
                  message: _captureConversationTooltip(
                    copy,
                    conversation,
                    title,
                    subtitle,
                    statusLabel,
                  ),
                  waitDuration: const Duration(milliseconds: 450),
                  child: Semantics(
                    selected: selected,
                    button: true,
                    label: '$title, $subtitle, $statusLabel',
                    child: Material(
                      color: selected
                          ? context.viberColors.selection
                          : Colors.transparent,
                      child: InkWell(
                        key: Key('capture-conversation-${conversation.key}'),
                        onTap: () => onSelected(conversation.key),
                        child: Container(
                          height: 46,
                          padding: const EdgeInsets.fromLTRB(7, 5, 8, 5),
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(
                                width: 2,
                                color: selected
                                    ? context.viberColors.route
                                    : Colors.transparent,
                              ),
                              bottom: BorderSide(
                                color: context.viberColors.dividerSoft,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              _ConversationTreeLeading(
                                entry: treeEntry,
                                conversation: conversation,
                                collapsed: collapsed.contains(treeEntry.key),
                                selected: selected,
                                copy: copy,
                                onToggle: () => onToggleBranch(treeEntry.key),
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleSmall,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 5),
                              _ConversationBranchStatus(
                                status: treeEntry.status,
                                label: statusLabel,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

final class _ConversationBranchStatus extends StatelessWidget {
  const _ConversationBranchStatus({required this.status, required this.label});

  final String status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'pending' => context.viberColors.warning,
      'failed' => context.viberColors.danger,
      'canceled' => context.viberColors.textFaint,
      _ => context.viberColors.verified,
    };
    final icon = switch (status) {
      'pending' => Icons.hourglass_top_rounded,
      'failed' => Icons.error_outline_rounded,
      'canceled' => Icons.cancel_outlined,
      _ => Icons.check_circle_outline_rounded,
    };
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        child: Icon(icon, size: 14, color: color),
      ),
    );
  }
}

final class _ConversationTreeLeading extends StatelessWidget {
  const _ConversationTreeLeading({
    required this.entry,
    required this.conversation,
    required this.collapsed,
    required this.selected,
    required this.copy,
    required this.onToggle,
  });

  final CaptureConversationTreeEntry<ConversationSummary> entry;
  final ConversationSummary conversation;
  final bool collapsed;
  final bool selected;
  final AppCopy copy;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    const indent = 14.0;
    const iconWidth = 18.0;
    final depth = math.min(entry.depth, 8);
    final color = selected
        ? context.viberColors.route
        : context.viberColors.textMuted;
    final icon = entry.hasChildren
        ? IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(
              width: iconWidth,
              height: 26,
            ),
            tooltip: collapsed
                ? copy('capture.conversation_expand_branch')
                : copy('capture.conversation_collapse_branch'),
            onPressed: onToggle,
            icon: Icon(
              collapsed ? Icons.chevron_right : Icons.expand_more,
              size: 16,
            ),
          )
        : Icon(
            entry.depth > 0
                ? Icons.subdirectory_arrow_right
                : _captureConversationIcon(conversation),
            size: 15,
            color: color,
          );
    return SizedBox(
      key: Key('capture-conversation-tree-leading-${entry.key}'),
      width: depth * indent + iconWidth,
      height: 30,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _ConversationTreeGuidePainter(
                depth: depth,
                ancestorHasNextSibling: entry.ancestorHasNextSibling,
                isLastSibling: entry.isLastSibling,
                color: context.viberColors.divider,
              ),
            ),
          ),
          Positioned(right: 0, top: 2, bottom: 2, child: icon),
        ],
      ),
    );
  }
}

final class _ConversationTreeGuidePainter extends CustomPainter {
  const _ConversationTreeGuidePainter({
    required this.depth,
    required this.ancestorHasNextSibling,
    required this.isLastSibling,
    required this.color,
  });

  final int depth;
  final List<bool> ancestorHasNextSibling;
  final bool isLastSibling;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (depth == 0) return;
    const indent = 14.0;
    const branchCenter = 7.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    final middle = size.height / 2;
    final ancestorCount = math.min(depth - 1, ancestorHasNextSibling.length);
    for (var index = 0; index < ancestorCount; index += 1) {
      if (!ancestorHasNextSibling[index]) continue;
      final x = index * indent + branchCenter;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    final x = (depth - 1) * indent + branchCenter;
    canvas.drawLine(Offset(x, 0), Offset(x, middle), paint);
    if (!isLastSibling) {
      canvas.drawLine(Offset(x, middle), Offset(x, size.height), paint);
    }
    canvas.drawLine(Offset(x, middle), Offset(depth * indent, middle), paint);
  }

  @override
  bool shouldRepaint(covariant _ConversationTreeGuidePainter oldDelegate) =>
      depth != oldDelegate.depth ||
      isLastSibling != oldDelegate.isLastSibling ||
      color != oldDelegate.color ||
      !_sameBoolList(
        ancestorHasNextSibling,
        oldDelegate.ancestorHasNextSibling,
      );
}

bool _sameBoolList(List<bool> left, List<bool> right) {
  if (identical(left, right)) return true;
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index += 1) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

List<CaptureConversationTreeEntry<ConversationSummary>>
_captureConversationTree(List<ConversationSummary> conversations) {
  return buildCaptureConversationTree(
    conversations.map((conversation) {
      final identity = conversation.conversation.clientIdentity;
      return CaptureConversationTreeSeed<ConversationSummary>(
        value: conversation,
        key: conversation.key,
        client: identity?.client,
        sessionId: identity?.sessionId,
        actorId: identity?.actorId,
        parentActorIds: _nativeParentActorIds(identity),
        firstObservedAt: conversation.firstObservedAt,
        status: conversation.latest.status,
      );
    }),
  );
}

List<String> _nativeParentActorIds(AgentClientIdentity? identity) {
  if (identity == null) return const [];
  final names = switch (identity.client) {
    'claude' => const {'claude.parent_agent_id'},
    'codex' => const {'codex.parent_thread_id', 'codex.forked_from_thread_id'},
    _ => const <String>{},
  };
  return [
    for (final evidence in identity.protocolIds)
      if (names.contains(evidence.name)) evidence.value,
  ];
}

String _captureConversationTitle(
  AppCopy copy,
  ConversationSummary conversation,
  int index,
) {
  final displayName = conversation.conversation.displayName?.trim();
  final identity = conversation.conversation.clientIdentity;
  final actorLabel = identity?.actorLabel?.trim();
  final actorId = identity?.actorId?.trim();
  return switch (conversation.conversation.kind) {
    'main' => copy('capture.conversation_main'),
    'agent' when actorLabel != null && actorLabel.isNotEmpty => actorLabel,
    'agent'
        when displayName != null &&
            displayName.isNotEmpty &&
            displayName != actorId =>
      displayName,
    'agent'
        when identity?.actorIsSubagent == true &&
            actorId != null &&
            actorId.isNotEmpty =>
      'subagent · ${_compactNativeIdentity(actorId)}',
    'agent' when actorId != null && actorId.isNotEmpty =>
      '${identity?.client ?? 'agent'} · ${_compactNativeIdentity(actorId)}',
    'isolated_subagent' => copy.format('capture.conversation_subagent', {
      'time': TimeFormat(copy).compact(conversation.firstObservedAt),
    }),
    'pending_exchange' => copy.format('capture.conversation_pending', {
      'time': TimeFormat(
        copy,
      ).compact(conversation.firstObservedAt, seconds: true),
    }),
    'isolated_exchange' => copy.format('capture.conversation_exchange', {
      'time': TimeFormat(
        copy,
      ).compact(conversation.firstObservedAt, seconds: true),
    }),
    _ when displayName != null && displayName.isNotEmpty => displayName,
    _ => copy.format('capture.conversation_numbered', {'number': index + 1}),
  };
}

String _captureConversationTooltip(
  AppCopy copy,
  ConversationSummary conversation,
  String title,
  String subtitle,
  String statusLabel,
) {
  final lines = <String>[title, subtitle, statusLabel];
  final identity = conversation.conversation.clientIdentity;
  if (identity == null) return lines.join('\n');
  lines.add(
    '${copy('exchange.client.field.session_id')}: ${identity.sessionId}',
  );
  if (identity.actorId case final actorId?) {
    final label = copy(
      identity.client == 'codex'
          ? 'exchange.client.field.thread_id'
          : 'exchange.client.field.agent_id',
    );
    lines.add('$label: $actorId');
  }
  final parentNames = switch (identity.client) {
    'claude' => const {'claude.parent_agent_id'},
    'codex' => const {'codex.parent_thread_id', 'codex.forked_from_thread_id'},
    _ => const <String>{},
  };
  for (final evidence in identity.protocolIds) {
    if (!parentNames.contains(evidence.name)) continue;
    lines.add(
      '${copy('exchange.client.field.parent_agent_id')}: ${evidence.value}',
    );
  }
  return lines.join('\n');
}

String _compactNativeIdentity(String value) {
  if (value.length <= 14) return value;
  return '${value.substring(0, 8)}…${value.substring(value.length - 4)}';
}

IconData _captureConversationIcon(ConversationSummary conversation) =>
    switch (conversation.conversation.kind) {
      'main' => Icons.forum_outlined,
      'agent' => Icons.account_tree_outlined,
      'isolated_subagent' => Icons.subdirectory_arrow_right,
      'pending_exchange' => Icons.pending_outlined,
      _ => Icons.swap_horiz,
    };

final class _CaptureContext extends StatelessWidget {
  const _CaptureContext({
    this.acp,
    required this.capture,
    required this.assignment,
    this.protections,
    required this.environments,
    required this.conversations,
    required this.conversationsLoaded,
    required this.hasEarlierConversations,
    required this.copy,
    required this.showBack,
    required this.confirmRevoke,
    required this.mutating,
    required this.onBack,
    required this.onConfirmRevoke,
    required this.onRevoke,
    required this.onRotate,
    required this.onDelete,
    required this.onApplyLatestEnvironment,
    required this.routeDetail,
    required this.masterVisible,
    required this.onToggleMaster,
    required this.onSearch,
  });

  final CaptureRecord capture;
  final ACPRecord? acp;
  final CaptureAssignment? assignment;
  final CaptureClientProtections? protections;
  final List<EnvironmentRecord> environments;
  final List<ConversationSummary> conversations;
  final bool conversationsLoaded;
  final bool hasEarlierConversations;
  final AppCopy copy;
  final bool showBack;
  final bool confirmRevoke;
  final bool mutating;
  final VoidCallback onBack;
  final ValueChanged<bool> onConfirmRevoke;
  final VoidCallback onRevoke;
  final VoidCallback onRotate;
  final VoidCallback onDelete;
  final VoidCallback onApplyLatestEnvironment;
  final String routeDetail;
  final bool masterVisible;
  final VoidCallback? onToggleMaster;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final source = acp != null || capture.isACP
        ? 'vibermate acp'
        : capture.isManual
        ? copy('capture.source.manual.short')
        : copy('capture.source.managed.short');
    final detail = acp != null || capture.isACP
        ? copy('acp.transport')
        : capture.isManual
        ? copy('capture.source.manual')
        : copy('capture.source.managed');
    final aggregate = acp != null
        ? copy.format('acp.counts', {
            'sessions': acp!.sessions.length,
            'prompts': acp!.prompts.length,
          })
        : capture.isACP
        ? copy('acp.transport')
        : !conversationsLoaded
        ? '—'
        : _captureAggregate(
            copy,
            conversations,
            exchangeScoped: capture.isManual,
            hasEarlier: hasEarlierConversations,
          );
    return Container(
      color: context.viberColors.panel,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 7),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Manual Captures have multiple longer actions. Give their Wrap the
          // full pane width instead of letting an unbounded Row crowd out the
          // Capture identity.
          final compact = constraints.maxWidth < 520 || capture.isManual;
          final canManage =
              capture.isManual && capture.running && !confirmRevoke;
          final revokeButton = OutlinedButton.icon(
            key: const Key('manual-capture-revoke'),
            onPressed: mutating ? null : () => onConfirmRevoke(true),
            icon: const Icon(Icons.link_off, size: 14),
            label: Text(copy('capture.revoke')),
            style: OutlinedButton.styleFrom(
              foregroundColor: context.viberColors.warning,
            ),
          );
          // Deleting a Capture is the one action here that removes evidence,
          // so it is offered only once the Capture has stopped: while it runs
          // its own writer is still adding to what would be deleted.
          // Neutral at rest: the red is kept for the dialog's last step.
          final deleteButton = OutlinedButton.icon(
            key: const Key('capture-delete'),
            onPressed: mutating || capture.running ? null : () => onDelete(),
            icon: const Icon(Icons.delete_outline, size: 14),
            label: Text(copy('deletion.capture.confirm')),
          );
          final hasHeaderActions = canManage || !capture.running;
          final headerActions = Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (canManage) ...[
                OutlinedButton.icon(
                  key: const Key('manual-capture-rotate'),
                  onPressed: mutating ? null : onRotate,
                  icon: const Icon(Icons.sync_lock, size: 14),
                  label: Text(copy('capture.manual.rotate')),
                ),
                revokeButton,
              ],
              if (!capture.running) deleteButton,
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (onToggleMaster case final toggle?) ...[
                    IconButton(
                      key: const Key('capture-directory-toggle'),
                      onPressed: toggle,
                      tooltip: copy(
                        masterVisible
                            ? 'common.hide_directory'
                            : 'common.show_directory',
                      ),
                      icon: Icon(Icons.view_sidebar_outlined, size: 15),
                      constraints: const BoxConstraints.tightFor(
                        width: 24,
                        height: 24,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                    const SizedBox(width: 4),
                  ],
                  if (showBack) ...[
                    IconButton(
                      onPressed: onBack,
                      tooltip: copy('common.back'),
                      icon: const Icon(Icons.arrow_back, size: 17),
                      constraints: const BoxConstraints.tightFor(
                        width: 30,
                        height: 30,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                    const SizedBox(width: 4),
                  ],
                  IconButton(
                    key: const Key('evidence-search-open-detail'),
                    onPressed: onSearch,
                    tooltip: copy('evidence_search.open'),
                    icon: const Icon(Icons.manage_search, size: 17),
                    constraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                  const SizedBox(width: 4),
                  _CaptureGlyph(capture: capture, size: 30, glyphSize: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                capture.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineSmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        _CaptureSummaryLine(
                          metadata: _captureMetadata(copy, capture, source),
                          aggregate: aggregate,
                          detail: detail,
                        ),
                        if (acp == null &&
                            !capture.isACP &&
                            conversationsLoaded &&
                            capture.managedRun != null) ...[
                          const SizedBox(height: 3),
                          _CaptureClientCompatibility(
                            key: Key(
                              'capture-client-compatibility-${capture.key}',
                            ),
                            capture: capture,
                            managed: capture.managedRun!,
                            conversations: conversations,
                            copy: copy,
                            blocked: agentCannotConnect(
                              capture,
                              captureEnvironment(
                                capture,
                                environments,
                                assignedId: assignment?.environmentId,
                              ),
                            ),
                          ),
                          if (protections case final value?
                              when value.captureKey == capture.key &&
                                  value.protections.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            _CaptureClientProtections(
                              key: Key(
                                'capture-client-protections-${capture.key}',
                              ),
                              protections: value.protections,
                              copy: copy,
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  if (hasHeaderActions && !compact) ...[
                    const SizedBox(width: 8),
                    headerActions,
                  ],
                ],
              ),
              if (hasHeaderActions && compact) ...[
                const SizedBox(height: 7),
                Align(alignment: Alignment.centerLeft, child: headerActions),
              ],
              const SizedBox(height: 6),
              if (acp == null && !capture.isACP)
                _EnvironmentScopeControls(
                  capture: capture,
                  assignment: assignment,
                  environments: environments,
                  copy: copy,
                  routeDetail: routeDetail,
                  mutating: mutating,
                  onApplyLatest: onApplyLatestEnvironment,
                ),
              if (confirmRevoke) ...[
                const SizedBox(height: 9),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: context.viberColors.warning.withValues(alpha: 0.08),
                    border: Border.all(
                      color: context.viberColors.warning.withValues(
                        alpha: 0.32,
                      ),
                    ),
                    borderRadius: ViberMetrics.surfaceRadius,
                  ),
                  child: compact
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.info_outline,
                                  size: 16,
                                  color: context.viberColors.warning,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    copy('capture.revoke.confirm'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              copy('capture.revoke.detail'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 7),
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  TextButton(
                                    key: const Key(
                                      'manual-capture-revoke-cancel',
                                    ),
                                    onPressed: mutating
                                        ? null
                                        : () => onConfirmRevoke(false),
                                    child: Text(copy('common.cancel')),
                                  ),
                                  FilledButton(
                                    key: const Key(
                                      'manual-capture-revoke-confirm',
                                    ),
                                    onPressed: mutating ? null : onRevoke,
                                    style: dangerFilledButtonStyle(context),
                                    child: Text(copy('capture.revoke.action')),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 16,
                              color: context.viberColors.warning,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    copy('capture.revoke.confirm'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                  ),
                                  Text(
                                    copy('capture.revoke.detail'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              key: const Key('manual-capture-revoke-cancel'),
                              onPressed: mutating
                                  ? null
                                  : () => onConfirmRevoke(false),
                              child: Text(copy('common.cancel')),
                            ),
                            const SizedBox(width: 4),
                            FilledButton(
                              key: const Key('manual-capture-revoke-confirm'),
                              onPressed: mutating ? null : onRevoke,
                              style: dangerFilledButtonStyle(context),
                              child: Text(copy('capture.revoke.action')),
                            ),
                          ],
                        ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

final class _CaptureSummaryLine extends StatelessWidget {
  const _CaptureSummaryLine({
    required this.metadata,
    required this.aggregate,
    required this.detail,
  });

  final String metadata;
  final String aggregate;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '$aggregate. $metadata. $detail',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stats = Text(
            aggregate,
            key: const Key('capture-aggregate-summary'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: context.viberColors.text),
          );
          final contextText = Text(
            metadata,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          );
          if (constraints.maxWidth < 520) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [stats, const SizedBox(height: 1), contextText],
            );
          }
          return Row(
            children: [
              Flexible(flex: 3, child: stats),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: contextText),
            ],
          );
        },
      ),
    );
  }
}

/// The agent build under the session title: its version and what ViberMate
/// knows about that build, in words that say whether anything needs doing.
final class _CaptureClientCompatibility extends StatelessWidget {
  const _CaptureClientCompatibility({
    required this.capture,
    required this.managed,
    required this.conversations,
    required this.copy,
    required this.blocked,
    super.key,
  });

  final CaptureRecord capture;
  final ManagedRunSummary managed;
  final List<ConversationSummary> conversations;
  final AppCopy copy;

  /// The agent cannot connect: unchecked, under a routing set that decrypts
  /// its service.
  final bool blocked;

  @override
  Widget build(BuildContext context) {
    final adapter = managed.clientAdapter;
    final reportedVersions = conversations
        .expand(
          (value) =>
              value.conversation.clientIdentity?.attributes ??
              const <AgentClientEvidenceValue>[],
        )
        .where((value) => value.name == 'codex.cli_version')
        .map((value) => value.value)
        .where(
          (value) =>
              RegExp(r'^\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?$').hasMatch(value),
        )
        .toSet();
    final reported = reportedVersions.length == 1
        ? reportedVersions.single
        : null;
    final version = adapter?.version != null
        ? copy.format('capture.client.version', {'version': adapter!.version})
        : reported != null
        ? '${copy.format('capture.client.version', {'version': reported})} · '
              '${copy('capture.client.version_reported')}'
        : copy('capture.client.version_unknown');
    final state = blocked ? 'blocked' : managed.recognition;
    final status = copy('capture.client.compatibility.$state');
    final colors = context.viberColors;
    // Only a build that cannot work is a warning or worse. An official build
    // that is not listed yet is common after an update and needs nothing.
    final color = switch (state) {
      'verified' => colors.verified,
      'blocked' => colors.danger,
      'unverified' => colors.warning,
      _ => colors.textMuted,
    };
    final icon = switch (state) {
      'verified' => Icons.verified_outlined,
      'blocked' => Icons.error_outline,
      'unverified' => Icons.warning_amber_rounded,
      _ => Icons.info_outline,
    };
    final publisher = agentPublisher(capture);
    final help = [
      copy.format('capture.client.version_help', {
        'agent': capture.displayName,
      }),
      if (state == 'recognized' && publisher != null)
        copy.format('capture.client.recognized_help', {'publisher': publisher}),
      if (blocked)
        copy.format('capture.cannot_connect.detail', {
          'agent': capture.displayName,
        }),
    ].join('\n\n');
    final line = '$version · $status';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Tooltip(
            message: state == 'recognized' && publisher != null
                ? copy.format('capture.client.recognized_help', {
                    'publisher': publisher,
                  })
                : status,
            child: Text(
              line,
              key: const Key('capture-client-line'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
        ),
        const SizedBox(width: 2),
        // The explanation opens on click as well as on hover.
        IconButton(
          key: const Key('capture-client-help'),
          tooltip: copy('capture.client.version_title'),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              constraints: const BoxConstraints(maxWidth: 560),
              title: Text(copy('capture.client.version_title')),
              content: SelectionArea(child: Text(help)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(copy('common.dismiss')),
                ),
              ],
            ),
          ),
          icon: Icon(Icons.help_outline, size: 12, color: colors.textFaint),
          constraints: const BoxConstraints.tightFor(width: 18, height: 18),
          padding: EdgeInsets.zero,
        ),
      ],
    );
  }
}

/// The client protections under the agent build line: each one's short name
/// and a glyph for whether it acts on this session. Hovering an entry shows
/// what it does and why; a click or tap shows the same for every entry.
final class _CaptureClientProtections extends StatelessWidget {
  const _CaptureClientProtections({
    required this.protections,
    required this.copy,
    super.key,
  });

  final List<CaptureClientProtection> protections;
  final AppCopy copy;

  static IconData _glyph(ClientProtectionState state) => switch (state) {
    ClientProtectionState.on => Icons.check,
    ClientProtectionState.inactive => Icons.remove,
    ClientProtectionState.off => Icons.close,
  };

  // Outcome colours only: a protection that is withheld is worth a look, one
  // the routing set gives nothing to act on is not.
  static Color _colour(ViberColors colors, ClientProtectionState state) =>
      switch (state) {
        ClientProtectionState.on => colors.verified,
        ClientProtectionState.inactive => colors.textMuted,
        ClientProtectionState.off => colors.warning,
      };

  String _name(CaptureClientProtection protection) =>
      copy('capture.protection.${protection.id.wire}');

  String _state(CaptureClientProtection protection) =>
      copy('capture.protection.state.${protection.state.wire}');

  /// What it does, why the client receives it, and why it is not on or who
  /// sets it.
  List<String> _explanation(CaptureClientProtection protection) => [
    copy('capture.protection.${protection.id.wire}.detail'),
    copy('capture.protection.basis.${protection.basis.wire}'),
    if (protection.reason case final reason?)
      copy('capture.protection.reason.${reason.wire}')
    else if (protection.appliedBy == ClientProtectionApplier.launcher)
      copy('capture.protection.applied_by.launcher'),
  ];

  void _explain(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('capture-client-protections-help'),
          constraints: const BoxConstraints(maxWidth: 560),
          scrollable: true,
          title: Text(copy('capture.protections.title')),
          content: SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, protection) in protections.indexed) ...[
                  if (index > 0) const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          _glyph(protection.state),
                          size: 14,
                          color: _colour(colors, protection.state),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: _name(protection),
                                style: theme.titleSmall,
                              ),
                              TextSpan(
                                text: ' · ${_state(protection)}',
                                style: theme.labelMedium?.copyWith(
                                  color: _colour(colors, protection.state),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  for (final line in _explanation(protection))
                    Padding(
                      padding: const EdgeInsets.only(left: 20, top: 3),
                      child: Text(line, style: theme.bodySmall),
                    ),
                ],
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

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final style = Theme.of(context).textTheme.labelSmall;
    return Wrap(
      spacing: 10,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          copy('capture.protections.title'),
          style: style?.copyWith(color: colors.textFaint),
        ),
        for (final protection in protections)
          // The name and the state word are what a screen reader announces;
          // the explanation is one tap away for everyone.
          Semantics(
            button: true,
            label: '${_name(protection)}, ${_state(protection)}',
            onTap: () => _explain(context),
            excludeSemantics: true,
            child: Tooltip(
              message: _explanation(protection).join('\n'),
              child: InkWell(
                key: Key('capture-protection-${protection.id.wire}'),
                onTap: () => _explain(context),
                borderRadius: BorderRadius.circular(3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _glyph(protection.state),
                      size: 12,
                      color: _colour(colors, protection.state),
                    ),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        _name(protection),
                        style: style?.copyWith(
                          color: _colour(colors, protection.state),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

final class _EnvironmentScopeControls extends StatelessWidget {
  const _EnvironmentScopeControls({
    required this.capture,
    required this.assignment,
    required this.environments,
    required this.copy,
    required this.routeDetail,
    required this.mutating,
    required this.onApplyLatest,
  });

  final CaptureRecord capture;
  final CaptureAssignment? assignment;
  final List<EnvironmentRecord> environments;
  final AppCopy copy;
  final String routeDetail;
  final bool mutating;
  final VoidCallback onApplyLatest;

  @override
  Widget build(BuildContext context) {
    final assigned = assignment?.environmentId;
    final assignedName = environments
        .where((environment) => environment.id == assigned)
        .map((environment) => environmentDisplayName(environment, copy))
        .firstOrNull;
    final latest = environments
        .where((environment) => environment.id == assigned)
        .firstOrNull;
    final updateAvailable =
        capture.running &&
        assignment != null &&
        latest != null &&
        latest.state == 'active' &&
        latest.revision > assignment!.environmentRevision;
    final revisions = assignment == null
        ? null
        : copy.format(
            updateAvailable
                ? 'capture.environment.revisions_update'
                : 'capture.environment.revisions',
            {
              'launch': assignment!.launchEnvironmentRevision,
              'current': assignment!.environmentRevision,
              if (latest != null) 'latest': latest.revision,
            },
          );
    final visibleDetails = [
      if (routeDetail.isNotEmpty) routeDetail,
      ?revisions,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _EnvironmentScopeRow(
          key: const Key('capture-environment-scope'),
          icon: Icons.adjust,
          tone: context.viberColors.route,
          title: copy('capture.environment.current'),
          visibleDetail: visibleDetails.isEmpty
              ? null
              : visibleDetails.join(' · '),
          detail: [
            if (routeDetail.isNotEmpty) routeDetail,
            copy(
              capture.running
                  ? 'capture.environment.help'
                  : 'capture.environment.history',
            ),
          ].join('. '),
          control: _ReadOnlyEnvironmentValue(
            key: const Key('capture-environment-readonly'),
            name: assignedName ?? assigned ?? '—',
          ),
        ),
        if (updateAvailable)
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('capture-environment-apply-latest'),
                onPressed: mutating ? null : onApplyLatest,
                icon: const Icon(Icons.update, size: 14),
                label: Text(copy('capture.environment.apply_latest')),
              ),
            ),
          ),
      ],
    );
  }
}

final class _ReadOnlyEnvironmentValue extends StatelessWidget {
  const _ReadOnlyEnvironmentValue({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: ViberMetrics.controlHeight,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: context.viberColors.canvas,
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.titleSmall?.copyWith(color: context.viberColors.textMuted),
      ),
    );
  }
}

final class _EnvironmentScopeRow extends StatelessWidget {
  const _EnvironmentScopeRow({
    required this.icon,
    required this.tone,
    required this.title,
    required this.detail,
    required this.control,
    this.visibleDetail,
    super.key,
  });

  final IconData icon;
  final Color tone;
  final String title;
  final String detail;
  final Widget control;
  final String? visibleDetail;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$title. $detail',
      container: true,
      child: Tooltip(
        message: detail,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 280;
              final label = Row(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: 0.08),
                      borderRadius: ViberMetrics.controlRadius,
                    ),
                    child: Icon(icon, size: 13, color: tone),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (visibleDetail case final value?)
                          Text(
                            value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    Icons.info_outline,
                    size: 12,
                    color: context.viberColors.textFaint,
                  ),
                ],
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    label,
                    if (control is! SizedBox) ...[
                      const SizedBox(height: 4),
                      control,
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: label),
                  const SizedBox(width: 8),
                  SizedBox(width: 170, child: control),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

final class _ManualCaptureCreateDialog extends StatefulWidget {
  const _ManualCaptureCreateDialog({
    required this.controller,
    required this.copy,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_ManualCaptureCreateDialog> createState() =>
      _ManualCaptureCreateDialogState();
}

final class _ManualCaptureCreateDialogState
    extends State<_ManualCaptureCreateDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  late String _environmentId;
  String _clientClass = 'desktop_app';
  String _lifetime = 'until_revoked';
  int _temporarySeconds = 3600;
  int _loadGeneration = 0;
  bool _loadingContext = true;
  bool _submitted = false;
  ManualCaptureContext? _context;
  ManualCaptureGrantStateTag? _created;

  @override
  void initState() {
    super.initState();
    final environments = widget.controller.data!.environments
        .where((environment) => environment.state == 'active')
        .toList(growable: false);
    _environmentId =
        environments
            .where((environment) => environment.id == 'system_transparent')
            .firstOrNull
            ?.id ??
        environments.first.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadContext());
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _created = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final created = _created;
    if (created != null) {
      return _ManualDeliveryDialog(
        title: copy('capture.manual.delivery.title'),
        grant: created.grant,
        controller: widget.controller,
        copy: copy,
      );
    }
    final environments = widget.controller.data!.environments
        .where((environment) => environment.state == 'active')
        .toList(growable: false);
    return AlertDialog(
      title: Text(copy('capture.manual.create.title')),
      content: SizedBox(
        width: 470,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy('capture.manual.create.intro'),
                  key: const Key('manual-capture-intro'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 11),
                CompactLabeledControl(
                  label: copy('capture.manual.name'),
                  child: TextFormField(
                    key: const Key('manual-capture-name'),
                    controller: _name,
                    autofocus: true,
                    maxLength: 256,
                    decoration: InputDecoration(
                      hintText: copy('capture.manual.name.placeholder'),
                      counterText: '',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? copy('capture.manual.name.required')
                        : null,
                  ),
                ),
                const SizedBox(height: 7),
                CompactLabeledControl(
                  label: copy('capture.environment'),
                  child: CompactSelectField<String>(
                    key: const Key('manual-capture-environment'),
                    initialValue: _environmentId,
                    decoration: InputDecoration(),
                    items: [
                      for (final environment in environments)
                        DropdownMenuItem(
                          value: environment.id,
                          child: Text(
                            environmentDisplayName(environment, copy),
                          ),
                        ),
                    ],
                    onChanged: widget.controller.mutating
                        ? null
                        : (value) {
                            setState(() {
                              _environmentId = value!;
                              _context = null;
                              _loadingContext = true;
                              _submitted = false;
                            });
                            unawaited(_loadContext());
                          },
                  ),
                ),
                const SizedBox(height: 9),
                CompactLabeledControl(
                  label: copy('capture.manual.client_class'),
                  child: CompactSelectField<String>(
                    initialValue: _clientClass,
                    decoration: InputDecoration(),
                    items: [
                      for (final value in const ['desktop_app', 'cli', 'other'])
                        DropdownMenuItem(
                          value: value,
                          child: Text(
                            copy('capture.manual.client_class.$value'),
                          ),
                        ),
                    ],
                    onChanged: widget.controller.mutating
                        ? null
                        : (value) => setState(() => _clientClass = value!),
                  ),
                ),
                const SizedBox(height: 9),
                CompactLabeledControl(
                  label: copy('capture.manual.lifetime'),
                  child: CompactSelectField<String>(
                    initialValue: _lifetime,
                    decoration: InputDecoration(),
                    items: [
                      for (final value in const ['until_revoked', 'temporary'])
                        DropdownMenuItem(
                          value: value,
                          child: Text(copy('capture.manual.lifetime.$value')),
                        ),
                    ],
                    onChanged: widget.controller.mutating
                        ? null
                        : (value) => setState(() => _lifetime = value!),
                  ),
                ),
                if (_lifetime == 'temporary' && _context != null) ...[
                  const SizedBox(height: 9),
                  CompactLabeledControl(
                    label: copy('capture.manual.duration'),
                    child: CompactSelectField<int>(
                      key: const Key('manual-capture-duration'),
                      initialValue: _temporarySeconds,
                      decoration: InputDecoration(),
                      items: [
                        for (final seconds in _durationOptions(_context!))
                          DropdownMenuItem(
                            value: seconds,
                            child: Text(_durationLabel(seconds, copy)),
                          ),
                      ],
                      onChanged: widget.controller.mutating
                          ? null
                          : (value) =>
                                setState(() => _temporarySeconds = value!),
                    ),
                  ),
                ],
                const SizedBox(height: 11),
                if (_loadingContext)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: CompactProgressIndicator(),
                    ),
                  )
                else if (_context case final captureContext?)
                  _ManualContextReview(
                    context: captureContext,
                    environment: environments
                        .where(
                          (value) => value.id == captureContext.environmentId,
                        )
                        .firstOrNull,
                    copy: copy,
                  )
                else
                  InlineNotice(
                    message:
                        widget.controller.errorMessage ?? copy('common.retry'),
                    error: true,
                  ),
                if (_submitted && widget.controller.errorMessage != null) ...[
                  const SizedBox(height: 9),
                  InlineNotice(
                    message: widget.controller.errorMessage!,
                    error: true,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: widget.controller.mutating
              ? null
              : () => Navigator.pop(context),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('manual-capture-create-confirm'),
          onPressed: widget.controller.mutating || _context == null
              ? null
              : _create,
          child: widget.controller.mutating
              ? const SizedBox.square(
                  dimension: 13,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                )
              : Text(copy('capture.manual.create.action')),
        ),
      ],
    );
  }

  Future<void> _loadContext() async {
    final generation = ++_loadGeneration;
    final environmentId = _environmentId;
    final value = await widget.controller.loadManualCaptureContext(
      environmentId,
    );
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _context = value;
      _loadingContext = false;
      if (value != null) {
        _temporarySeconds = value.defaultTemporarySeconds;
      }
    });
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitted = true);
    final created = await widget.controller.createManualCapture(
      context: _context!,
      displayName: _name.text,
      clientClass: _clientClass,
      lifetime: _lifetime,
      expiresInSeconds: _lifetime == 'temporary' ? _temporarySeconds : null,
    );
    if (!mounted) return;
    setState(() => _created = created);
  }

  static List<int> _durationOptions(ManualCaptureContext context) {
    final values = {
      context.defaultTemporarySeconds,
      3600,
      8 * 3600,
      24 * 3600,
    }.where((value) => value <= context.maxTemporarySeconds).toList()..sort();
    return values;
  }
}

final class _ManualCaptureRotateDialog extends StatefulWidget {
  const _ManualCaptureRotateDialog({
    required this.controller,
    required this.copy,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_ManualCaptureRotateDialog> createState() =>
      _ManualCaptureRotateDialogState();
}

final class _ManualCaptureRotateDialogState
    extends State<_ManualCaptureRotateDialog> {
  ManualCaptureGrantStateTag? _rotated;
  bool _submitted = false;

  @override
  void dispose() {
    _rotated = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final rotated = _rotated;
    if (rotated != null) {
      return _ManualDeliveryDialog(
        title: copy('capture.manual.delivery.rotated.title'),
        grant: rotated.grant,
        controller: widget.controller,
        copy: copy,
      );
    }
    return AlertDialog(
      title: Text(copy('capture.manual.rotate.title')),
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy('capture.manual.rotate.detail'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (_submitted && widget.controller.errorMessage != null) ...[
              const SizedBox(height: 9),
              InlineNotice(
                message: widget.controller.errorMessage!,
                error: true,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: widget.controller.mutating
              ? null
              : () => Navigator.pop(context),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('manual-capture-rotate-confirm'),
          onPressed: widget.controller.mutating ? null : _rotate,
          child: widget.controller.mutating
              ? const SizedBox.square(
                  dimension: 13,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                )
              : Text(copy('capture.manual.rotate.action')),
        ),
      ],
    );
  }

  Future<void> _rotate() async {
    setState(() => _submitted = true);
    final rotated = await widget.controller.rotateSelectedManualCapture();
    if (!mounted) return;
    setState(() => _rotated = rotated);
  }
}

/// The one place a proxy login's password is shown. It closes only from its
/// own buttons, once the person says the values are saved: a click beside
/// it or Escape would lose the password for good.
final class _ManualDeliveryDialog extends StatelessWidget {
  const _ManualDeliveryDialog({
    required this.title,
    required this.grant,
    required this.controller,
    required this.copy,
  });

  final String title;
  final ManualCaptureGrant grant;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 470,
        child: _ManualGrantDelivery(
          grant: grant,
          controller: controller,
          copy: copy,
        ),
      ),
      actions: [
        if (controller.accessSettingsAvailable)
          OutlinedButton(
            key: const Key('manual-capture-delivery-done-guide'),
            onPressed: () {
              Navigator.pop(context);
              controller.openAccessSettings();
            },
            child: Text(copy('capture.manual.delivery.done_open_guide')),
          ),
        FilledButton(
          key: const Key('manual-capture-delivery-done'),
          onPressed: () => Navigator.pop(context),
          child: Text(copy('capture.manual.delivery.done')),
        ),
      ],
    ),
  );
}

/// What the proxy login lets ViberMate see, as a neutral panel: the routing
/// set by name and what it does with the app's requests, then the services
/// it decrypts and records.
final class _ManualContextReview extends StatelessWidget {
  const _ManualContextReview({
    required this.context,
    required this.environment,
    required this.copy,
  });

  final ManualCaptureContext context;
  final EnvironmentRecord? environment;
  final AppCopy copy;

  @override
  Widget build(BuildContext buildContext) {
    final semantic = context.root != null;
    final colors = buildContext.viberColors;
    final set = environment == null
        ? routingSetDisplayName(context.environmentId, null, copy)
        : environmentDisplayName(environment!, copy);
    final summary = copy.format(
      !semantic
          ? 'capture.manual.review.connection_only'
          : context.environmentId == builtInRoutingSetId
          ? 'capture.manual.review.builtin'
          : 'capture.manual.review.semantic',
      {'set': set},
    );
    return Container(
      key: const Key('manual-capture-review'),
      width: double.infinity,
      padding: const EdgeInsets.all(ViberSpacing.lg),
      decoration: BoxDecoration(
        color: colors.rail,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            copy('capture.manual.review.title'),
            style: Theme.of(buildContext).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Tooltip(
            // The exact version stays one hover away for whoever needs it.
            message:
                '${context.environmentId} · ${copy.format('common.revision', {'revision': context.environmentRevision})}',
            child: Text(
              summary,
              style: Theme.of(buildContext).textTheme.bodySmall,
            ),
          ),
          if (semantic && context.protectedAuthorities.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              copy.format('capture.manual.review.hosts', {
                'hosts': context.protectedAuthorities
                    .map(_withoutDefaultPort)
                    .join(', '),
              }),
              key: const Key('manual-capture-review-hosts'),
              style: Theme.of(
                buildContext,
              ).textTheme.bodySmall?.copyWith(color: colors.text),
            ),
          ],
          const SizedBox(height: 6),
          Text(context.proxyAddress, style: monoStyle),
          if (context.socksAddress case final address?)
            Text(
              '${copy('settings.access.socks')}: $address',
              style: monoStyle,
            ),
        ],
      ),
    );
  }

  static String _withoutDefaultPort(String authority) =>
      authority.endsWith(':443')
      ? authority.substring(0, authority.length - 4)
      : authority;
}

final class _ManualGrantDelivery extends StatefulWidget {
  const _ManualGrantDelivery({
    required this.grant,
    required this.controller,
    required this.copy,
  });

  final ManualCaptureGrant grant;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_ManualGrantDelivery> createState() => _ManualGrantDeliveryState();
}

final class _ManualGrantDeliveryState extends State<_ManualGrantDelivery> {
  String? _copied;
  String? _rootError;
  bool _savingRoot = false;
  bool _savedRoot = false;

  @override
  Widget build(BuildContext context) {
    final grant = widget.grant;
    final copy = widget.copy;
    final proxy = Uri.parse(grant.proxyAddress);
    final socks = grant.socksAddress == null
        ? null
        : SocksProxyAddress.parse(grant.socksAddress!);
    return Semantics(
      container: true,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            InlineNotice(message: copy('capture.manual.delivery.once')),
            const SizedBox(height: 10),
            // Where each value goes, before the values themselves.
            for (final (index, step) in [
              copy('capture.manual.delivery.steps.proxy'),
              copy('capture.manual.delivery.steps.login'),
              if (grant.root != null)
                copy('capture.manual.delivery.steps.root'),
            ].indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 18,
                      child: Text(
                        '${index + 1}.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        step,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            _ManualValueRow(
              label: copy('capture.manual.delivery.proxy'),
              value: grant.proxyAddress,
              copyTooltip: copy.format('common.copy', {
                'field': copy('capture.manual.delivery.proxy'),
              }),
              onCopy: () => _copy('proxy', grant.proxyAddress),
            ),
            if (socks != null) ...[
              _ManualValueRow(
                label: copy('capture.manual.delivery.socks_host'),
                value: socks.host,
                copyTooltip: copy.format('common.copy', {
                  'field': copy('capture.manual.delivery.socks_host'),
                }),
                onCopy: () => _copy('socks_host', socks.host),
              ),
              _ManualValueRow(
                label: copy('capture.manual.delivery.socks_port'),
                value: '${socks.port}',
                copyTooltip: copy.format('common.copy', {
                  'field': copy('capture.manual.delivery.socks_port'),
                }),
                onCopy: () => _copy('socks_port', '${socks.port}'),
              ),
            ],
            _ManualValueRow(
              label: copy('capture.manual.delivery.username'),
              value: grant.proxyUsername,
              copyTooltip: copy.format('common.copy', {
                'field': copy('capture.manual.delivery.username'),
              }),
              onCopy: () => _copy('username', grant.proxyUsername),
            ),
            _ManualValueRow(
              label: copy('capture.manual.delivery.password'),
              value: grant.proxyPassword,
              copyTooltip: copy.format('common.copy', {
                'field': copy('capture.manual.delivery.password'),
              }),
              onCopy: () => _copy('password', grant.proxyPassword),
            ),
            if (socks != null) ...[
              const SizedBox(height: 8),
              Text(
                copy('capture.manual.delivery.socks_shared'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                copy('capture.manual.delivery.socks_udp'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (!const {'127.0.0.1', '::1', 'localhost'}.contains(socks.host))
                Text(
                  copy('capture.manual.delivery.socks_remote'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.warning,
                  ),
                ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: Text(
                  copy('capture.manual.delivery.socks_advanced'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                children: [
                  Text(
                    copy('capture.manual.delivery.socks_control'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              Text(
                copy('capture.manual.delivery.socks_ca'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (grant.root case final root? when root.kind == 'local_path')
              _ManualValueRow(
                label: copy('capture.manual.delivery.root'),
                value: root.pemPath!,
                copyTooltip: copy.format('common.copy', {
                  'field': copy('capture.manual.delivery.root'),
                }),
                onCopy: () => _copy('root', root.pemPath!),
              ),
            if (grant.root case final root?
                when root.kind == 'server_download') ...[
              const SizedBox(height: 8),
              Text(
                copy('capture.manual.delivery.root_server'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Semantics(
                label:
                    '${copy('capture.manual.delivery.fingerprint')}: ${root.derSha256}',
                child: SelectableText(root.derSha256, style: monoStyle),
              ),
              const SizedBox(height: 7),
              OutlinedButton.icon(
                key: const Key('manual-capture-download-root'),
                onPressed: _savingRoot ? null : _downloadRoot,
                icon: _savingRoot
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      )
                    : const Icon(Icons.download_outlined, size: 16),
                label: Text(copy('capture.manual.delivery.download_root')),
              ),
              if (_savedRoot) Text(copy('capture.manual.delivery.root_saved')),
              if (_rootError != null)
                InlineNotice(
                  message: copy('capture.manual.delivery.$_rootError'),
                  error: true,
                ),
            ],
            if (grant.proxyAddress.startsWith('https://'))
              Text(
                copy('capture.manual.delivery.server_tls'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (proxy.scheme == 'http' &&
                !const {'127.0.0.1', '::1', 'localhost'}.contains(proxy.host))
              Text(
                copy('capture.manual.delivery.http_warning'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 7),
            Text(
              copy('capture.manual.delivery.evidence'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_copied case final copied?) ...[
              const SizedBox(height: 6),
              Text(
                copy.format('capture.manual.delivery.copied', {
                  'field': copy('capture.manual.delivery.$copied'),
                }),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.verified,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _copy(String field, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) setState(() => _copied = field);
  }

  Future<void> _downloadRoot() async {
    final root = widget.grant.root;
    if (root == null || root.kind != 'server_download' || _savingRoot) return;
    setState(() {
      _savingRoot = true;
      _rootError = null;
      _savedRoot = false;
    });
    try {
      final certificate = await widget.controller.loadRuntimeRootCA();
      if (certificate.fingerprint != root.derSha256) {
        if (mounted) setState(() => _rootError = 'root_changed');
        return;
      }
      final saved = await widget.controller.saveRuntimeRootCA(certificate);
      if (mounted) setState(() => _savedRoot = saved);
    } catch (_) {
      if (mounted) setState(() => _rootError = 'root_download_failed');
    } finally {
      if (mounted) setState(() => _savingRoot = false);
    }
  }
}

final class _ManualValueRow extends StatelessWidget {
  const _ManualValueRow({
    required this.label,
    required this.value,
    required this.copyTooltip,
    required this.onCopy,
  });

  final String label;
  final String value;
  final String copyTooltip;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: context.viberColors.dividerSoft),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 112,
            child: Text(label, style: Theme.of(context).textTheme.labelMedium),
          ),
          Expanded(
            child: Semantics(
              label: '$label: $value',
              child: SelectableText(
                value,
                style: monoStyle.copyWith(color: context.viberColors.text),
              ),
            ),
          ),
          IconButton(
            onPressed: onCopy,
            tooltip: copyTooltip,
            icon: const Icon(Icons.copy, size: 14),
          ),
        ],
      ),
    );
  }
}

String _durationLabel(int seconds, AppCopy copy) {
  if (seconds % 3600 == 0) {
    return copy.format('capture.manual.duration.hours', {
      'count': seconds ~/ 3600,
    });
  }
  return copy.format('capture.manual.duration.minutes', {
    'count': math.max(1, seconds ~/ 60),
  });
}

String _captureMetadata(AppCopy copy, CaptureRecord capture, String source) {
  final managed = capture.managedRun;
  final parts = <String>[
    if (_usefulLabel(managed?.workspaceLabel)) managed!.workspaceLabel!,
    if (_usefulLabel(managed?.deviceName)) managed!.deviceName!,
    if (_usefulLabel(managed?.localUserLabel)) managed!.localUserLabel!,
    if (capture.isManual && capture.manualCapture != null)
      copy('capture.manual.client_class.${capture.manualCapture!.clientClass}'),
    source,
    copy.localized('capture.state', capture.state),
  ];
  return parts.join('  ·  ');
}

/// Names the one session the dialog deletes, so it can't be mistaken for
/// another 'Codex': its agent, where it ran, how many requests it holds and
/// when it ended. The parts are kept apart so that a line breaks only
/// between them.
List<String> _deletionSubject(
  WorkbenchController controller,
  CaptureRecord capture,
  AppCopy copy,
) {
  final managed = capture.managedRun;
  final page = controller.selectedCaptureConversations;
  final requests = _requestTotal(
    controller.captureConversations,
    hasEarlier: page?.nextCursor != null,
  );
  final times = TimeFormat(copy);
  final ago = times.ago(capture.activityAt);
  return [
    capture.displayName,
    if (_usefulLabel(managed?.workspaceLabel)) managed!.workspaceLabel!,
    if (page != null && requests.total > 0)
      requests.total == 1 && !requests.hasEarlier
          ? copy('deletion.capture.requests_one')
          : copy.format('deletion.capture.requests', {'count': requests.label}),
    // Within a day, how long ago; after that, the date it ended.
    if (!capture.running)
      ago == null
          ? copy.format('deletion.capture.ended_at', {
              'time': times.dateTime(capture.activityAt),
            })
          : copy.format('deletion.capture.ended', {'time': ago}),
  ];
}

/// The requests across [conversations], with a '+' while earlier ones
/// aren't loaded: '24', or '24+'.
({int total, bool hasEarlier, String label}) _requestTotal(
  List<ConversationSummary> conversations, {
  required bool hasEarlier,
}) {
  final total = conversations.fold<int>(
    0,
    (total, conversation) => total + conversation.turnCount,
  );
  return (
    total: total,
    hasEarlier: hasEarlier,
    label: '$total${hasEarlier ? '+' : ''}',
  );
}

String _captureAggregate(
  AppCopy copy,
  List<ConversationSummary> conversations, {
  required bool exchangeScoped,
  required bool hasEarlier,
}) {
  final count = _requestTotal(conversations, hasEarlier: hasEarlier).label;
  final values = <String>[
    copy.format(
      exchangeScoped ? 'conversation.exchanges' : 'conversation.turns',
      {'count': count},
    ),
  ];
  if (!exchangeScoped && conversations.length > 1) {
    values.add(
      copy.format('capture.conversation_count', {
        'count': '${conversations.length}${hasEarlier ? '+' : ''}',
      }),
    );
  }
  return values.join('  ·  ');
}

bool _usefulLabel(String? value) {
  final normalized = value?.trim();
  return normalized != null &&
      normalized.isNotEmpty &&
      normalized.toLowerCase() != 'null';
}
