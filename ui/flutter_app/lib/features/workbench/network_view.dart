import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/control_models.dart';
import '../../core/api/native_tool_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'control_failure_notice.dart';
import 'native_tool_approval_row.dart';
import 'routing_set_name.dart';
import 'workbench_controller.dart';

const String _rememberedRulePrefix = 'remembered.';

final class NetworkView extends StatefulWidget {
  const NetworkView({required this.controller, required this.copy, super.key});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<NetworkView> createState() => _NetworkViewState();
}

final class _NetworkViewState extends State<NetworkView> {
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(() {
      if (!mounted) return;
      widget.controller.setNativeApprovalsVisible(
        widget.controller.networkPanel == NetworkViewPanel.approvals,
      );
    });
  }

  @override
  void didUpdateWidget(covariant NetworkView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.setNativeApprovalsVisible(false);
      scheduleMicrotask(() {
        if (!mounted) return;
        widget.controller.setNativeApprovalsVisible(
          widget.controller.networkPanel == NetworkViewPanel.approvals,
        );
      });
    }
  }

  @override
  void dispose() {
    widget.controller.setNativeApprovalsVisible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final copy = widget.copy;
    final data = controller.networkData;
    final panel = controller.networkPanel;
    return Column(
      children: [
        PageHeading(
          title: copy('network.title'),
          help: copy('network.subtitle'),
          copy: copy,
        ),
        const Divider(height: 1),
        _NetworkTabs(
          selected: panel,
          data: data,
          controller: controller,
          copy: copy,
          onSelected: controller.selectNetworkPanel,
        ),
        const Divider(height: 1),
        if (data != null && controller.networkError != null)
          ControlFailureNotice(
            message: controller.networkError!,
            diagnostic: controller.networkErrorDiagnostic,
            copy: copy,
          ),
        if (controller.networkNotice case final notice?)
          InlineNotice(
            message: controller.networkNoticeParams.isEmpty
                ? copy('notice.$notice')
                : copy.format('notice.$notice', controller.networkNoticeParams),
            onDismiss: controller.clearNetworkNotice,
            dismissLabel: copy('common.dismiss'),
          ),
        Expanded(child: _body(data, panel)),
      ],
    );
  }

  Widget _body(NetworkData? data, NetworkViewPanel panel) {
    final controller = widget.controller;
    final copy = widget.copy;
    if (data == null) {
      if (controller.networkLoading) {
        return CompactLoadingMessage(label: copy('common.loading'));
      }
      return CenteredMessage(
        icon: Icons.cloud_off_outlined,
        title:
            copy.maybe(controller.networkError ?? '') ??
            copy('network.unavailable'),
        action: OutlinedButton.icon(
          key: const Key('network-retry'),
          onPressed: () => unawaited(controller.refreshNetwork()),
          icon: const Icon(Icons.refresh_rounded, size: 15),
          label: Text(copy('common.retry')),
        ),
      );
    }
    return switch (panel) {
      NetworkViewPanel.approvals => _ApprovalsPane(
        approvals: data.approvals,
        controller: controller,
        copy: copy,
      ),
      NetworkViewPanel.connections => _ConnectionsPane(
        page: data.connections,
        controller: controller,
        copy: copy,
      ),
      NetworkViewPanel.egress => _EgressPane(
        page: data.egressAttempts,
        controller: controller,
        copy: copy,
      ),
      NetworkViewPanel.rules => _RulesPane(
        key: const ValueKey('network-rules-pane'),
        data: data,
        controller: controller,
        copy: copy,
      ),
    };
  }
}

final class _NetworkTabs extends StatelessWidget {
  const _NetworkTabs({
    required this.selected,
    required this.data,
    required this.controller,
    required this.copy,
    required this.onSelected,
  });

  final NetworkViewPanel selected;
  final NetworkData? data;
  final WorkbenchController controller;
  final AppCopy copy;
  final ValueChanged<NetworkViewPanel> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final partialNative =
        controller.nativeApprovalAttention &&
        !controller.nativeApprovalScanComplete;
    final waitingCount = controller.pendingApprovalCount;
    final counts = <NetworkViewPanel, int?>{
      NetworkViewPanel.approvals: waitingCount,
      NetworkViewPanel.connections: data?.connections.items.length,
      NetworkViewPanel.egress: data?.egressAttempts.items.length,
      NetworkViewPanel.rules: data?.rules.rules.length,
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 600) {
          Widget optionRow(
            NetworkViewPanel panel, {
            bool highlightWarn = false,
          }) {
            final label = copy('network.tab.${panel.name}');
            final count = counts[panel];
            final badge = panel == NetworkViewPanel.approvals && partialNative
                ? '•'
                : count == null
                ? null
                : '$count';
            final warn =
                panel == NetworkViewPanel.approvals &&
                (partialNative || (waitingCount ?? 0) > 0);
            final showDot =
                panel == NetworkViewPanel.rules &&
                controller.connectionRulesDraftDirty;
            return ColoredBox(
              color: Colors.transparent,
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      '·',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: colors.textFaint),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      badge,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: highlightWarn && warn
                            ? colors.warning
                            : colors.textMuted,
                        fontWeight: highlightWarn && warn
                            ? FontWeight.w600
                            : FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  if (showDot) ...[
                    const SizedBox(width: 6),
                    Container(
                      key: const Key('network-tab-rules-draft-dot'),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: colors.warning,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            );
          }

          return Material(
            color: colors.panel,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Semantics(
                label: copy('network.section'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<NetworkViewPanel>(
                    key: const Key('network-section-picker'),
                    isExpanded: true,
                    value: selected,
                    selectedItemBuilder: (_) => [
                      for (final panel in NetworkViewPanel.values)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: optionRow(panel, highlightWarn: true),
                        ),
                    ],
                    items: [
                      for (final panel in NetworkViewPanel.values)
                        DropdownMenuItem<NetworkViewPanel>(
                          key: Key('network-tab-${panel.name}'),
                          value: panel,
                          child: optionRow(panel, highlightWarn: true),
                        ),
                    ],
                    onChanged: (panel) {
                      if (panel != null) onSelected(panel);
                    },
                  ),
                ),
              ),
            ),
          );
        }
        return UnderlineTabBar<NetworkViewPanel>(
          selected: selected,
          onSelected: onSelected,
          items: [
            for (final panel in NetworkViewPanel.values)
              UnderlineTabItem<NetworkViewPanel>(
                key: Key('network-tab-${panel.name}'),
                value: panel,
                label: copy('network.tab.${panel.name}'),
                count: counts[panel],
                badgeText: panel == NetworkViewPanel.approvals && partialNative
                    ? '•'
                    : null,
                warnCount:
                    panel == NetworkViewPanel.approvals &&
                    (partialNative || (waitingCount ?? 0) > 0),
                showDraftDot:
                    panel == NetworkViewPanel.rules &&
                    controller.connectionRulesDraftDirty,
                draftDotKey: const Key('network-tab-rules-draft-dot'),
              ),
          ],
        );
      },
    );
  }
}

final class _ApprovalsPane extends StatefulWidget {
  const _ApprovalsPane({
    required this.approvals,
    required this.controller,
    required this.copy,
  });

  final List<ApprovalRecord> approvals;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_ApprovalsPane> createState() => _ApprovalsPaneState();
}

final class _ApprovalsPaneState extends State<_ApprovalsPane> {
  final Map<String, GlobalKey> _rowKeys = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _scheduleFocusIfPending();
  }

  @override
  void didUpdateWidget(covariant _ApprovalsPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleFocusIfPending();
  }

  void _scheduleFocusIfPending() {
    final target = widget.controller.consumePendingApprovalFocusTarget();
    if (target == null) return;
    final match = widget.approvals
        .where(
          (approval) =>
              approval.target != null &&
              approval.target!.host.toLowerCase() == target.host &&
              approval.target!.port == target.port,
        )
        .firstOrNull;
    if (match == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rowContext = _rowKeys[match.id]?.currentContext;
      if (rowContext != null) {
        unawaited(
          Scrollable.ensureVisible(
            rowContext,
            duration: const Duration(milliseconds: 220),
            alignment: 0.1,
          ),
        );
      }
    });
  }

  GlobalKey _keyForApproval(String id) =>
      _rowKeys.putIfAbsent(id, GlobalKey.new);

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final copy = widget.copy;
    // Render oldest first (expiry order) so new arrivals append below and
    // never shift an existing card under the pointer (`approvals-3`).
    final orderedApprovals = List<ApprovalRecord>.of(widget.approvals)
      ..sort((left, right) {
        final created = left.createdAt.compareTo(right.createdAt);
        return created == 0 ? left.id.compareTo(right.id) : created;
      });
    final decided = controller.decidedApprovals ?? const <ApprovalRecord>[];
    final nativeListed =
        controller.nativeApprovalsForAllSessions ||
        controller.selectedCaptureKey != null;
    final nativeBySession = <String, List<NativeApproval>>{};
    for (final approval in controller.nativeApprovals) {
      (nativeBySession[approval.captureKey] ??= []).add(approval);
    }
    final isMonitorMode =
        (controller.networkData?.rules.mode ?? 'monitor') == 'monitor';
    if (decided.isEmpty &&
        orderedApprovals.isEmpty &&
        !controller.nativeApprovalAttention &&
        (!nativeListed ||
            controller.nativeApprovalScanComplete &&
                controller.nativeApprovalError == null)) {
      return CenteredMessage(
        icon: Icons.task_alt,
        title: copy('network.approval.empty.title'),
        detail: isMonitorMode
            ? copy('network.approval.empty.monitor_detail')
            : copy('network.approval.empty.detail'),
        action: isMonitorMode
            ? OutlinedButton(
                key: const Key('waiting-ask-new-hosts'),
                onPressed: () =>
                    controller.openRulesWithModeDraft('ask_unknown'),
                child: Text(copy('network.approval.empty.ask_action')),
              )
            : null,
      );
    }
    final waitingCount =
        controller.pendingApprovalCount ??
        (orderedApprovals.length + controller.nativeApprovals.length);
    return Column(
      children: [
        SectionLabel(label: copy('network.tab.approvals'), count: waitingCount),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              if (orderedApprovals.isEmpty &&
                  !controller.nativeApprovalAttention)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isMonitorMode
                            ? copy('network.approval.empty.monitor_detail')
                            : copy('network.approval.empty.title'),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (isMonitorMode) ...[
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('waiting-ask-new-hosts'),
                          onPressed: () =>
                              controller.openRulesWithModeDraft('ask_unknown'),
                          child: Text(
                            copy('network.approval.empty.ask_action'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              for (final approval in orderedApprovals)
                Container(
                  key: _keyForApproval(approval.id),
                  child: _ApprovalRow(
                    key: ValueKey(approval.id),
                    approval: approval,
                    controller: controller,
                    copy: copy,
                  ),
                ),
              for (final MapEntry(key: session, value: questions)
                  in nativeBySession.entries) ...[
                Padding(
                  key: Key('native-session-$session'),
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                  child: Text(
                    _nativeSessionLabel(session, questions.length),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final approval in questions)
                  NativeToolApprovalRow(
                    key: ValueKey('native-${approval.id}'),
                    approval: approval,
                    clientName: _nativeClientName(session),
                    profileName:
                        controller.data?.environments
                            .where(
                              (environment) =>
                                  environment.id == approval.environment.id,
                            )
                            .firstOrNull
                            ?.name ??
                        copy('native.profile'),
                    copy: copy,
                    onDecision: (decision) => unawaited(
                      controller.decideNativeApproval(approval, decision),
                    ),
                  ),
              ],
              if (controller.nativeApprovalError != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(copy('native.unavailable')),
                ),
              if (nativeListed && !controller.nativeApprovalScanComplete)
                TextButton(
                  onPressed: controller.nativeApprovalsLoading
                      ? null
                      : () => unawaited(controller.refreshNativeApprovals()),
                  child: Text(copy('native.loadMore')),
                ),
              if (decided.isNotEmpty) ...[
                const SizedBox(height: 16),
                SectionLabel(
                  key: const Key('approvals-decided'),
                  label: copy('approval.decided.title'),
                  count: decided.length,
                ),
                const Divider(height: 1),
                for (final approval in decided)
                  _DecidedApprovalRow(
                    key: ValueKey('decided-${approval.id}'),
                    approval: approval,
                    controller: controller,
                    copy: copy,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  String _nativeClientName(String captureKey) {
    final capture = widget.controller.data?.captures
        .where((value) => value.key == captureKey)
        .firstOrNull;
    return widget.controller.nativeSessionName(captureKey) ??
        capture?.displayName ??
        widget.copy('native.selectedCapture');
  }

  /// The session a group of tool questions waits in, as the session list
  /// names it; its workspace tells apart two runs of the same client.
  String _nativeSessionLabel(String captureKey, int count) {
    final controller = widget.controller;
    final copy = widget.copy;
    final capture = controller.data?.captures
        .where((value) => value.key == captureKey)
        .firstOrNull;
    final workspace = capture?.managedRun?.workspaceLabel;
    return [
      controller.nativeSessionName(captureKey) ??
          capture?.displayName ??
          copy('native.selectedCapture'),
      if (workspace != null && workspace.isNotEmpty) workspace,
      controller.nativeApprovalScanComplete
          ? copy.format('native.pendingCount', {'count': count})
          : copy('native.pending'),
    ].join(' · ');
  }
}

final class _ApprovalRow extends StatefulWidget {
  const _ApprovalRow({
    required this.approval,
    required this.controller,
    required this.copy,
    super.key,
  });

  final ApprovalRecord approval;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_ApprovalRow> createState() => _ApprovalRowState();
}

final class _ApprovalRowState extends State<_ApprovalRow> {
  ApprovalChoice? _pendingChoice;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _syncCountdownTimer();
  }

  @override
  void didUpdateWidget(covariant _ApprovalRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.approval.id != widget.approval.id ||
        oldWidget.approval.expiresAt != widget.approval.expiresAt) {
      _syncCountdownTimer();
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _syncCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (widget.approval.kind != 'client_root_ask') return;
    final remaining = widget.approval.expiresAt
        .difference(DateTime.now().toUtc())
        .inSeconds;
    if (remaining <= 0) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final left = widget.approval.expiresAt
          .difference(DateTime.now().toUtc())
          .inSeconds;
      if (left <= 0) timer.cancel();
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final approval = widget.approval;
    final copy = widget.copy;
    final controller = widget.controller;
    final expiresCompact = TimeFormat(copy).compact(approval.expiresAt);
    final pending = _pendingChoice;
    final immediateChoices = approval.choices
        .where((choice) => choice.scope == 'request')
        .toList(growable: false);
    final permanentChoices = approval.choices
        .where((choice) => choice.scope != 'request')
        .toList(growable: false);

    final fullTarget = approval.target == null
        ? null
        : '${approval.target!.host}:${approval.target!.port}';
    final displayHost = approval.target == null
        ? null
        : approval.target!.port == 443
        ? approval.target!.host
        : '${approval.target!.host}:${approval.target!.port}';

    final String title;
    final String summary;
    final String confirmTarget;
    final List<Widget> meta;

    if (approval.kind == 'network_ask' && approval.target != null) {
      final host = displayHost!;
      title = _networkHeadline(approval.sourceLabels, host, copy);
      summary = approval.waiterCount == 1
          ? copy.format('network.approval.network_summary_one', {
              'time': expiresCompact,
            })
          : copy.format('network.approval.network_summary', {
              'count': approval.waiterCount,
              'time': expiresCompact,
            });
      confirmTarget = fullTarget!;
      meta = [
        if (!(approval.requestCount == 1 && approval.waiterCount == 1)) ...[
          ApprovalMetaChip(
            icon: Icons.call_split,
            text: copy.plural(
              'network.approval.requests',
              approval.requestCount,
            ),
          ),
          ApprovalMetaChip(
            icon: Icons.hourglass_top,
            text: copy.format('network.approval.waiters', {
              'count': approval.waiterCount,
            }),
          ),
        ],
        ApprovalMetaChip(
          icon: Icons.schedule,
          text: copy.format('network.approval.expires', {
            'time': expiresCompact,
          }),
        ),
      ];
    } else if (approval.kind == 'tool_intent') {
      final toolsLabel = approval.subjectLabels.isNotEmpty
          ? approval.subjectLabels.join(', ')
          : copy('network.approval.kind.tool_intent');
      title = copy(approval.titleKey);
      summary = copy.format('network.approval.tool_summary', {
        'time': expiresCompact,
      });
      confirmTarget = toolsLabel;
      meta = [
        ApprovalMetaChip(
          icon: Icons.build_outlined,
          text: copy.format('network.approval.tools_chip', {
            'tools': toolsLabel,
          }),
        ),
        ApprovalMetaChip(
          icon: Icons.schedule,
          text: copy.format('network.approval.expires', {
            'time': expiresCompact,
          }),
        ),
      ];
    } else if (approval.kind == 'client_root_ask') {
      final appName = _clientRootAppName(approval, copy);
      final signerLabel = approval.subjectLabels.isNotEmpty
          ? approval.subjectLabels.first
          : appName;
      title = appName != null
          ? copy.format('network.approval.root_title_app', {'app': appName})
          : copy(approval.titleKey);
      summary = copy(approval.summaryKey);
      confirmTarget = appName ?? copy('network.approval.kind.client_root_ask');
      final remainingSeconds = approval.expiresAt
          .difference(DateTime.now().toUtc())
          .inSeconds
          .clamp(0, 86400);
      meta = [
        if (signerLabel != null && signerLabel.isNotEmpty)
          ApprovalMetaChip(
            icon: Icons.verified_user_outlined,
            text: copy.format('network.approval.root_signed_by', {
              'signer': signerLabel,
            }),
          ),
        ApprovalMetaChip(
          icon: Icons.schedule,
          text: copy.format('network.approval.root_countdown', {
            'seconds': remainingSeconds,
          }),
        ),
      ];
    } else {
      final fallbackTarget = approval.subjectLabels.isNotEmpty
          ? approval.subjectLabels.join(', ')
          : copy.localized('network.approval.kind', approval.kind);
      title = copy(approval.titleKey);
      summary = copy(approval.summaryKey);
      confirmTarget = fallbackTarget;
      meta = [
        ApprovalMetaChip(
          icon: Icons.schedule,
          text: copy.format('network.approval.expires', {
            'time': expiresCompact,
          }),
        ),
      ];
    }

    // Hide subjectLabels when it only repeats the host on network questions
    // or is already represented in tool/Root chips (`approvals-2`, `approvals-6`).
    final showSubjectLine =
        approval.kind == 'network_ask' &&
        approval.subjectLabels.isNotEmpty &&
        !_subjectLabelsRepeatHost(approval.subjectLabels, approval.target);

    final actions = pending == null
        ? Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final choice in immediateChoices)
                OutlinedButton.icon(
                  key: Key(
                    'approval-${approval.id}-${choice.decision}-${choice.scope}',
                  ),
                  onPressed: controller.networkMutating
                      ? null
                      : () => _handleChoice(choice, confirmTarget),
                  icon: Icon(
                    choice.decision == 'deny' ? Icons.block : Icons.play_arrow,
                    size: 14,
                  ),
                  label: Text(copy(choice.labelKey)),
                ),
              if (permanentChoices.isNotEmpty)
                MenuAnchor(
                  menuChildren: [
                    for (final choice in permanentChoices)
                      MenuItemButton(
                        key: Key(
                          'approval-${approval.id}-${choice.decision}-${choice.scope}',
                        ),
                        onPressed: controller.networkMutating
                            ? null
                            : () => _handleChoice(choice, confirmTarget),
                        child: Text(copy(choice.labelKey)),
                      ),
                  ],
                  builder: (context, menuController, child) =>
                      OutlinedButton.icon(
                        key: Key('approval-${approval.id}-permanent-menu'),
                        onPressed: controller.networkMutating
                            ? null
                            : () => menuController.isOpen
                                  ? menuController.close()
                                  : menuController.open(),
                        icon: const Icon(Icons.rule_outlined, size: 14),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(copy('network.approval.permanent_options')),
                            const SizedBox(width: 2),
                            const Icon(Icons.arrow_drop_down, size: 16),
                          ],
                        ),
                      ),
                ),
            ],
          )
        : _buildConfirmation(
            approval: approval,
            choice: pending,
            target: confirmTarget,
            copy: copy,
            busy: controller.networkMutating,
            onCancel: () => setState(() => _pendingChoice = null),
            onConfirm: () => unawaited(_confirm(pending, confirmTarget)),
          );

    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (approval.kind == 'network_ask' &&
            fullTarget != null &&
            pending == null) ...[
          const SizedBox(height: 2),
          Text(
            copy.format(
              approval.waiterCount == 1
                  ? 'network.approval.once_hint_one'
                  : 'network.approval.once_hint',
              {'count': approval.waiterCount, 'target': fullTarget},
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textMuted,
            ),
          ),
        ],
        const SizedBox(height: 2),
        CompactDisclosure(
          toggleKey: Key('approval-technical-${approval.id}'),
          label: copy('common.technical_details'),
          child: _buildTechnicalDetails(context, approval, fullTarget),
        ),
      ],
    );

    return ApprovalQuestionCard(
      title: title,
      summary: summary,
      kindLabel: copy.localized('network.approval.kind', approval.kind),
      meta: meta,
      body: showSubjectLine
          ? Text(
              approval.subjectLabels.join('  ·  '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            )
          : null,
      actions: actions,
      footer: footer,
    );
  }

  Widget _buildConfirmation({
    required ApprovalRecord approval,
    required ApprovalChoice choice,
    required String target,
    required AppCopy copy,
    required bool busy,
    required VoidCallback onCancel,
    required VoidCallback onConfirm,
  }) {
    final allowing = choice.decision != 'deny';
    final permanent = choice.scope == 'host_port' && approval.target != null;
    final String title;
    final String detail;
    final String actionLabel;
    if (permanent) {
      final host = approval.target!.host;
      final port = approval.target!.port;
      title = copy.format(
        allowing
            ? 'network.approval.confirm.always_allow.title'
            : 'network.approval.confirm.always_block.title',
        {'target': target},
      );
      detail = copy.format(
        allowing
            ? 'network.approval.confirm.always_allow.detail'
            : 'network.approval.confirm.always_block.detail',
        {'host': host, 'port': port},
      );
      actionLabel = copy(
        allowing
            ? 'network.approval.confirm.always_allow.action'
            : 'network.approval.confirm.always_block.action',
      );
    } else if (approval.kind == 'tool_intent') {
      title = copy.format('network.approval.confirm.tool_allow.title', {
        'target': target,
      });
      detail = copy('network.approval.confirm.tool_allow.detail');
      actionLabel = copy(choice.labelKey);
    } else if (approval.kind == 'client_root_ask') {
      title = copy.format('network.approval.confirm.root_allow.title', {
        'target': target,
      });
      detail = copy('network.approval.confirm.root_allow.detail');
      actionLabel = copy(choice.labelKey);
    } else {
      title = copy('network.approval.confirm.title');
      detail = copy.format('network.approval.confirm.detail', {
        'action': copy(choice.labelKey),
        'target': target,
      });
      actionLabel = copy(choice.labelKey);
    }
    return InlineConfirmation(
      containerKey: const Key('approval-confirmation'),
      confirmKey: const Key('approval-confirm-action'),
      tone: allowing
          ? InlineConfirmationTone.warning
          : InlineConfirmationTone.neutral,
      icon: permanent ? Icons.rule_outlined : Icons.verified_user_outlined,
      title: title,
      detail: detail,
      confirmLabel: actionLabel,
      cancelLabel: copy('common.cancel'),
      busy: busy,
      onCancel: onCancel,
      onConfirm: onConfirm,
    );
  }

  Widget _buildTechnicalDetails(
    BuildContext context,
    ApprovalRecord approval,
    String? fullTarget,
  ) {
    final copy = widget.copy;
    final controller = widget.controller;
    final envName = approval.environmentId == null
        ? null
        : routingSetDisplayName(
            approval.environmentId!,
            controller.data?.environments
                .where((env) => env.id == approval.environmentId)
                .firstOrNull
                ?.name,
            copy,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (approval.sessionKeys.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  copy('network.approval.details.sessions'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: context.viberColors.textFaint,
                    fontSize: ViberType.micro,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final sessionKey in approval.sessionKeys)
                  TextButton.icon(
                    key: Key('approval-session-${approval.id}-$sessionKey'),
                    style: TextButton.styleFrom(
                      foregroundColor: context.viberColors.route,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => unawaited(
                      controller.openSessionFromApproval(sessionKey),
                    ),
                    icon: const Icon(Icons.open_in_new, size: 12),
                    label: Text(_sessionDisplayLabel(controller, sessionKey)),
                  ),
              ],
            ),
          ),
        if (approval.environmentId != null &&
            approval.environmentRevision != null &&
            approval.environmentDigest != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: TextButton.icon(
              key: Key('approval-environment-${approval.id}'),
              style: TextButton.styleFrom(
                foregroundColor: context.viberColors.route,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: controller.environmentRevisionLoading
                  ? null
                  : () => unawaited(
                      controller.inspectEnvironmentRevision(
                        approval.environmentId!,
                        approval.environmentRevision!,
                        expectedDigest: approval.environmentDigest,
                      ),
                    ),
              icon: const Icon(Icons.history, size: 12),
              label: Text(
                copy.format('network.approval.routing_set_link', {
                  'name': envName ?? approval.environmentId!,
                  'revision': approval.environmentRevision!,
                }),
              ),
            ),
          ),
        _EvidenceDetails(
          facts: [
            if (fullTarget != null)
              (copy('network.approval.details.target'), fullTarget),
            if (approval.kind == 'network_ask')
              (
                copy('network.approval.details.connections_asked'),
                '${approval.requestCount}',
              ),
            (copy('network.approval.id'), approval.id),
            (copy('network.approval.revision'), '${approval.revision}'),
            if (approval.target == null)
              (
                copy('network.approval.details.aggregate_key'),
                approval.aggregateKey,
              ),
          ],
        ),
      ],
    );
  }

  void _handleChoice(ApprovalChoice choice, String targetLabel) {
    final immediateSafe =
        choice.scope == 'request' &&
        (choice.decision == 'deny' || widget.approval.kind == 'network_ask');
    if (immediateSafe) {
      unawaited(_confirm(choice, targetLabel));
      return;
    }
    setState(() => _pendingChoice = choice);
  }

  Future<void> _confirm(ApprovalChoice choice, String targetLabel) async {
    final resolved = await widget.controller.decideApproval(
      widget.approval,
      choice,
      targetLabel: targetLabel,
    );
    if (!mounted || resolved) return;
    setState(() => _pendingChoice = null);
  }
}

String _networkHeadline(List<String> sourceLabels, String host, AppCopy copy) {
  final sources = [
    for (final label in sourceLabels)
      if (label.trim().isNotEmpty) label.trim(),
  ];
  if (sources.isEmpty) {
    return copy.format('network.approval.network_headline.unknown', {
      'host': host,
    });
  }
  if (sources.length == 1) {
    return copy.format('network.approval.network_headline.source', {
      'source': sources.first,
      'host': host,
    });
  }
  final joined = sources.length == 2
      ? copy.format('network.approval.source_join_and', {
          'first': sources[0],
          'second': sources[1],
        })
      : copy.format('network.approval.source_join_and', {
          'first': sources.take(sources.length - 1).join(', '),
          'second': sources.last,
        });
  return copy.format('network.approval.network_headline.sources', {
    'sources': joined,
    'host': host,
  });
}

String? _clientRootAppName(ApprovalRecord approval, AppCopy copy) {
  String? raw;
  for (final ref in approval.subjectRefs) {
    if (ref.startsWith('client-signer:')) {
      raw = ref.substring('client-signer:'.length);
      break;
    }
  }
  raw ??= approval.subjectLabels.firstOrNull;
  if (raw == null || raw.trim().isEmpty) return null;
  final normalized = raw.trim().toLowerCase();
  if (normalized.contains('claude')) return 'Claude Code';
  if (normalized.contains('codex')) return 'Codex';
  return raw.trim();
}

bool _subjectLabelsRepeatHost(List<String> labels, ApprovalTarget? target) {
  if (target == null) return false;
  final host = target.host.toLowerCase();
  final hostPort = '$host:${target.port}';
  return labels.every((label) {
    final value = label.trim().toLowerCase();
    return value == host || value == hostPort;
  });
}

String _sessionDisplayLabel(WorkbenchController controller, String sessionKey) {
  final capture = controller.data?.captures
      .where((item) => item.key == sessionKey)
      .firstOrNull;
  if (capture == null) return sessionKey;
  final workspace = capture.managedRun?.workspaceLabel;
  if (workspace != null && workspace.isNotEmpty) {
    return '${capture.displayName} · $workspace';
  }
  return capture.displayName;
}

final class _EvidenceFilterField extends StatelessWidget {
  const _EvidenceFilterField({
    required this.controller,
    required this.label,
    required this.clearLabel,
    required this.onChanged,
    required this.onClear,
    this.moreHint,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final String clearLabel;
  final String? moreHint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: context.viberColors.panel,
      padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: CompactSearchField(
              controller: controller,
              hintText: label,
              onChanged: onChanged,
              onClear: controller.text.isEmpty ? null : onClear,
              clearLabel: clearLabel,
            ),
          ),
          if (moreHint case final hint?) ...[
            const SizedBox(height: 4),
            Text(hint, style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}

final class _ConnectionsPane extends StatefulWidget {
  const _ConnectionsPane({
    required this.page,
    required this.controller,
    required this.copy,
  });

  final ConnectionPage page;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_ConnectionsPane> createState() => _ConnectionsPaneState();
}

final class _ConnectionsPaneState extends State<_ConnectionsPane> {
  late final TextEditingController _filterController;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _filterController = TextEditingController();
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final controller = widget.controller;
    final copy = widget.copy;
    final rules =
        controller.networkData?.rules.rules ?? const <ConnectionRule>[];
    final query = _query.trim().toLowerCase();
    final visible = query.isEmpty
        ? page.items
        : page.items
              .where(
                (record) =>
                    _connectionSearchText(record, rules, copy).contains(query),
              )
              .toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 760;
        return Column(
          children: [
            SectionLabel(
              label: copy('network.connections.title'),
              count: query.isEmpty ? page.items.length : visible.length,
              trailing: ContextHelpButton(
                title: copy('network.connections.title'),
                message: copy('network.connections.latest.detail'),
                copy: copy,
              ),
            ),
            Container(
              width: double.infinity,
              color: context.viberColors.panel,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Text(
                copy('network.connections.description'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            _EvidenceFilterField(
              key: const Key('connections-filter'),
              controller: _filterController,
              label: copy('network.filter.connections'),
              clearLabel: copy('network.filter.clear'),
              moreHint: query.isNotEmpty && page.nextCursor != null
                  ? copy('network.filter.more_hint')
                  : null,
              onChanged: (value) => setState(() => _query = value),
              onClear: () {
                _filterController.clear();
                setState(() => _query = '');
              },
            ),
            if (!compact) _ConnectionHeader(copy: copy),
            const Divider(height: 1),
            Expanded(
              child: page.items.isEmpty
                  ? CenteredMessage(
                      icon: Icons.lan_outlined,
                      title: copy('network.connections.empty'),
                    )
                  : visible.isEmpty
                  ? CenteredMessage(
                      icon: Icons.filter_alt_off_outlined,
                      title: copy('network.filter.no_match'),
                      action: page.nextCursor == null
                          ? null
                          : OutlinedButton.icon(
                              key: const Key('connections-load-more'),
                              onPressed: controller.networkLoading
                                  ? null
                                  : () => unawaited(
                                      controller.loadMoreConnections(),
                                    ),
                              icon: const Icon(Icons.expand_more, size: 14),
                              label: Text(
                                copy('network.connections.load_more'),
                              ),
                            ),
                    )
                  : ListView.builder(
                      itemCount:
                          visible.length + (page.nextCursor == null ? 0 : 1),
                      itemBuilder: (context, index) {
                        if (index == visible.length) {
                          return _LoadMoreRow(
                            key: const Key('connections-load-more'),
                            label: copy('network.connections.load_more'),
                            loading: controller.networkLoading,
                            onPressed: () =>
                                unawaited(controller.loadMoreConnections()),
                          );
                        }
                        return _ConnectionEvidenceRow(
                          key: ValueKey(visible[index].connectionId),
                          record: visible[index],
                          rules: rules,
                          controller: controller,
                          compact: compact,
                          copy: copy,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

final class _ConnectionHeader extends StatelessWidget {
  const _ConnectionHeader({required this.copy});

  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final style = ViberTableHeader.labelStyle(context);
    return Container(
      height: ViberMetrics.compactRowHeight,
      color: context.viberColors.panel,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          SizedBox(
            width: 136,
            child: Text(copy('network.connections.source'), style: style),
          ),
          Expanded(
            flex: 2,
            child: Text(copy('network.connections.destination'), style: style),
          ),
          SizedBox(
            width: 240,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(copy('network.connections.decided_by'), style: style),
            ),
          ),
          SizedBox(
            width: 78,
            child: Text(copy('network.connections.decision'), style: style),
          ),
          SizedBox(
            width: 82,
            child: Text(copy('network.connections.phase'), style: style),
          ),
          SizedBox(
            width: _startedWidth,
            child: Text(copy('network.connections.started'), style: style),
          ),
          const SizedBox(width: 20),
        ],
      ),
    );
  }
}

final class _ConnectionDecidedBy {
  const _ConnectionDecidedBy({required this.label, this.rule});

  final String label;
  final ConnectionRule? rule;
}

_ConnectionDecidedBy _resolveConnectionDecidedBy(
  ConnectionRecord record,
  List<ConnectionRule> rules,
  AppCopy copy,
) {
  final ruleId = record.ruleId;
  if (ruleId == null || ruleId.isEmpty) {
    return const _ConnectionDecidedBy(label: '—');
  }
  switch (ruleId) {
    case 'approval_expired':
      return _ConnectionDecidedBy(
        label: copy('network.connections.decided_by.expired'),
      );
    case 'denied':
    case 'user_denied':
      return _ConnectionDecidedBy(
        label: copy('network.connections.decided_by.user'),
      );
    case 'connection_canceled':
      return _ConnectionDecidedBy(
        label: copy('network.connections.decided_by.canceled'),
      );
    case 'mode.monitor':
      return _ConnectionDecidedBy(
        label: copy.format('network.connections.decided_by.mode', {
          'mode': copy('network.rules.mode.monitor'),
        }),
      );
    case 'mode.ask_unknown':
      if (record.decision == 'allow' && record.phase != 'asked') {
        return _ConnectionDecidedBy(
          label: copy('network.connections.decided_by.user'),
        );
      }
      return _ConnectionDecidedBy(
        label: copy.format('network.connections.decided_by.mode', {
          'mode': copy('network.rules.mode.ask_unknown'),
        }),
      );
    case 'mode.deny_unknown':
      return _ConnectionDecidedBy(
        label: copy.format('network.connections.decided_by.mode', {
          'mode': copy('network.rules.mode.deny_unknown'),
        }),
      );
  }
  final matchedRule = rules
      .where((candidate) => candidate.id == ruleId)
      .firstOrNull;
  if (matchedRule != null) {
    if (matchedRule.decision == 'ask' &&
        record.decision == 'allow' &&
        record.phase != 'asked') {
      return _ConnectionDecidedBy(
        label: copy('network.connections.decided_by.user'),
        rule: matchedRule,
      );
    }
    final hostLabel = matchedRule.port == null || matchedRule.port == 443
        ? matchedRule.host
        : '${matchedRule.host}:${matchedRule.port}';
    return _ConnectionDecidedBy(
      label: copy.format('network.connections.decided_by.rule', {
        'host': hostLabel,
        'decision': copy('network.rules.decision.${matchedRule.decision}'),
      }),
      rule: matchedRule,
    );
  }
  return _ConnectionDecidedBy(label: ruleId);
}

final class _ConnectionEvidenceRow extends StatefulWidget {
  const _ConnectionEvidenceRow({
    required this.record,
    required this.rules,
    required this.controller,
    required this.compact,
    required this.copy,
    super.key,
  });

  final ConnectionRecord record;
  final List<ConnectionRule> rules;
  final WorkbenchController controller;
  final bool compact;
  final AppCopy copy;

  @override
  State<_ConnectionEvidenceRow> createState() => _ConnectionEvidenceRowState();
}

final class _ConnectionEvidenceRowState extends State<_ConnectionEvidenceRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final copy = widget.copy;
    final source =
        record.sourceLabel ?? copy('network.connections.unknown_source');
    final environment = record.environmentId != null
        ? routingSetDisplayName(
            record.environmentId!,
            record.environmentName,
            copy,
          )
        : record.environmentName ??
              copy('network.connections.unknown_environment');
    final decision = record.decision == null
        ? copy('network.connections.undecided')
        : copy.localized('network.value.decision', record.decision!);
    final phase = copy.localized('network.value.phase', record.phase);
    final decidedBy = _resolveConnectionDecidedBy(record, widget.rules, copy);
    final contentRecorded =
        record.decryption == 'mitm' || record.decryption == 'cleartext';
    final isWaiting = record.phase == 'asked';
    return Column(
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          label: '$source, ${record.requestedHost}:${record.port}, $decision',
          child: Material(
            color: _expanded
                ? context.viberColors.panelRaised
                : Colors.transparent,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: widget.compact
                  ? _compactRow(source, decidedBy, decision, phase, isWaiting)
                  : _wideRow(source, decidedBy, decision, phase),
            ),
          ),
        ),
        if (_expanded)
          Container(
            key: Key('connection-evidence-table-${record.connectionId}'),
            width: double.infinity,
            decoration: BoxDecoration(
              color: context.viberColors.panel,
              border: Border(
                top: BorderSide(color: context.viberColors.dividerSoft),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isWaiting || decidedBy.rule != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (isWaiting)
                          OutlinedButton.icon(
                            key: Key(
                              'connection-answer-waiting-${record.connectionId}',
                            ),
                            onPressed: () =>
                                widget.controller.openWaitingForTarget(
                                  record.requestedHost,
                                  record.port,
                                ),
                            icon: const Icon(
                              Icons.question_answer_outlined,
                              size: 14,
                            ),
                            label: Text(
                              copy('network.connections.answer_in_waiting'),
                            ),
                          ),
                        if (decidedBy.rule case final matchedRule?)
                          TextButton.icon(
                            key: Key(
                              'connection-open-rule-${record.connectionId}',
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: context.viberColors.route,
                            ),
                            onPressed: () => widget.controller.openRuleInRules(
                              matchedRule.id,
                            ),
                            icon: const Icon(Icons.rule_outlined, size: 14),
                            label: Text(decidedBy.label),
                          ),
                      ],
                    ),
                  ),
                _EvidenceDetails(
                  borderedTop: false,
                  facts: [
                    (copy('network.fact.agent'), source),
                    (copy('network.connections.decided_by'), decidedBy.label),
                    (copy('network.connections.environment'), environment),
                    (
                      copy('network.fact.content_recorded'),
                      copy(
                        contentRecorded
                            ? 'network.fact.content_recorded.yes'
                            : 'network.fact.content_recorded.no',
                      ),
                    ),
                    (
                      copy('network.fact.sent_received'),
                      copy.format('network.connections.bytes', {
                        'up': _bytes(record.bytesUp),
                        'down': _bytes(record.bytesDown),
                      }),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
                  child: Text(
                    copy('common.technical_details'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                ),
                _EvidenceDetails(
                  borderedTop: false,
                  facts: [
                    (
                      copy('network.connections.started'),
                      TimeFormat(copy).full(record.startedAt),
                    ),
                    (copy('network.fact.connection_id'), record.connectionId),
                    (copy('network.fact.sequence'), '${record.sequence}'),
                    (
                      copy('network.fact.source_confidence'),
                      copy.localized(
                        'network.value.confidence',
                        record.sourceConfidence,
                      ),
                    ),
                    (
                      copy('network.fact.environment_id'),
                      record.environmentId ?? '',
                    ),
                    (
                      copy('network.fact.observed_sni'),
                      record.observedSni ?? '',
                    ),
                    (copy('network.fact.route_host'), record.routeHost ?? ''),
                    (copy('network.fact.resolved_ip'), record.ip ?? ''),
                    (copy('network.fact.rule'), record.ruleId ?? ''),
                    (
                      copy('network.fact.decryption'),
                      copy.localized(
                        'network.value.decryption',
                        record.decryption,
                      ),
                    ),
                    (
                      copy('network.fact.egress_authority'),
                      record.egressScope == null
                          ? ''
                          : copy.localized(
                              'network.value.scope',
                              record.egressScope!,
                            ),
                    ),
                    (
                      copy('network.fact.egress_source'),
                      record.egressSource == null
                          ? ''
                          : copy.localized(
                              'network.value.source',
                              record.egressSource!,
                            ),
                    ),
                    (
                      copy('network.fact.outcome'),
                      record.outcome == null
                          ? ''
                          : copy.localized(
                              'network.value.outcome',
                              record.outcome!,
                            ),
                    ),
                    (copy('network.fact.error'), record.errorClass ?? ''),
                  ],
                ),
              ],
            ),
          ),
        const Divider(height: 1),
      ],
    );
  }

  Widget _wideRow(
    String source,
    _ConnectionDecidedBy decidedBy,
    String decision,
    String phase,
  ) {
    final record = widget.record;
    return SizedBox(
      height: 38,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            SizedBox(
              width: 136,
              child: Text(source, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            Expanded(
              flex: 2,
              child: Text(
                '${record.requestedHost}:${record.port}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle.copyWith(color: context.viberColors.text),
              ),
            ),
            SizedBox(
              width: 240,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: decidedBy.rule == null
                    ? Text(
                        decidedBy.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      )
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: InkWell(
                          onTap: () => widget.controller.openRuleInRules(
                            decidedBy.rule!.id,
                          ),
                          child: Text(
                            decidedBy.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: context.viberColors.route),
                          ),
                        ),
                      ),
              ),
            ),
            SizedBox(
              width: 78,
              child: Text(
                decision,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: _decisionColor(context, record.decision),
                  fontSize: ViberType.supporting,
                ),
              ),
            ),
            SizedBox(width: 82, child: Text(phase)),
            SizedBox(
              width: _startedWidth,
              child: Text(
                TimeFormat(widget.copy).compact(record.startedAt),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle,
              ),
            ),
            SizedBox(
              width: 20,
              child: Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 16,
                color: context.viberColors.textFaint,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactRow(
    String source,
    _ConnectionDecidedBy decidedBy,
    String decision,
    String phase,
    bool isWaiting,
  ) {
    final record = widget.record;
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 8, 9, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        source,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    Text(
                      decision,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: _decisionColor(context, record.decision),
                        fontSize: ViberType.utility,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${record.requestedHost}:${record.port}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle.copyWith(color: context.viberColors.text),
                ),
                Text(
                  '${decidedBy.label}  ·  $phase  ·  ${TimeFormat(widget.copy).compact(record.startedAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (isWaiting) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: Key(
                        'connection-answer-waiting-compact-${record.connectionId}',
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: context.viberColors.route,
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => widget.controller.openWaitingForTarget(
                        record.requestedHost,
                        record.port,
                      ),
                      child: Text(
                        widget.copy('network.connections.answer_in_waiting'),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 5),
          Icon(
            _expanded ? Icons.expand_less : Icons.expand_more,
            size: 16,
            color: context.viberColors.textFaint,
          ),
        ],
      ),
    );
  }
}

final class _EgressPane extends StatefulWidget {
  const _EgressPane({
    required this.page,
    required this.controller,
    required this.copy,
  });

  final EgressAttemptPage page;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_EgressPane> createState() => _EgressPaneState();
}

final class _EgressPaneState extends State<_EgressPane> {
  late final TextEditingController _filterController;
  String _query = '';

  @override
  void initState() {
    super.initState();
    final initial = widget.controller.takePendingEgressFilter() ?? '';
    _query = initial;
    _filterController = TextEditingController(text: initial);
  }

  @override
  void didUpdateWidget(covariant _EgressPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pending = widget.controller.takePendingEgressFilter();
    if (pending != null && pending != _query) {
      _filterController.text = pending;
      _query = pending;
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final controller = widget.controller;
    final copy = widget.copy;
    final query = _query.trim().toLowerCase();
    final visible = query.isEmpty
        ? page.items
        : page.items
              .where(
                (record) => _egressSearchText(record, copy).contains(query),
              )
              .toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 760;
        return Column(
          children: [
            SectionLabel(
              label: copy('network.egress.title'),
              count: query.isEmpty ? page.items.length : visible.length,
              trailing: ContextHelpButton(
                title: copy('network.egress.title'),
                message: copy('network.egress.detail'),
                copy: copy,
              ),
            ),
            Container(
              width: double.infinity,
              color: context.viberColors.panel,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Text(
                copy('network.egress.description'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            _EvidenceFilterField(
              key: const Key('egress-filter'),
              controller: _filterController,
              label: copy('network.filter.egress'),
              clearLabel: copy('network.filter.clear'),
              moreHint: query.isNotEmpty && page.nextCursor != null
                  ? copy('network.filter.more_hint')
                  : null,
              onChanged: (value) => setState(() => _query = value),
              onClear: () {
                _filterController.clear();
                setState(() => _query = '');
              },
            ),
            if (!compact) _EgressHeader(copy: copy),
            const Divider(height: 1),
            Expanded(
              child: page.items.isEmpty
                  ? CenteredMessage(
                      icon: Icons.north_east,
                      title: copy('network.egress.empty'),
                    )
                  : visible.isEmpty
                  ? CenteredMessage(
                      icon: Icons.filter_alt_off_outlined,
                      title: copy('network.filter.no_match'),
                      action: page.nextCursor == null
                          ? null
                          : OutlinedButton.icon(
                              key: const Key('egress-load-more'),
                              onPressed: controller.networkLoading
                                  ? null
                                  : () => unawaited(
                                      controller.loadMoreEgressAttempts(),
                                    ),
                              icon: const Icon(Icons.expand_more, size: 14),
                              label: Text(copy('network.egress.load_more')),
                            ),
                    )
                  : ListView.builder(
                      itemCount:
                          visible.length + (page.nextCursor == null ? 0 : 1),
                      itemBuilder: (context, index) {
                        if (index == visible.length) {
                          return _LoadMoreRow(
                            key: const Key('egress-load-more'),
                            label: copy('network.egress.load_more'),
                            loading: controller.networkLoading,
                            onPressed: () =>
                                unawaited(controller.loadMoreEgressAttempts()),
                          );
                        }
                        return _EgressEvidenceRow(
                          key: ValueKey(visible[index].id),
                          record: visible[index],
                          compact: compact,
                          copy: copy,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

final class _EgressHeader extends StatelessWidget {
  const _EgressHeader({required this.copy});

  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final style = ViberTableHeader.labelStyle(context);
    return Container(
      height: ViberMetrics.compactRowHeight,
      color: context.viberColors.panel,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(copy('network.egress.caller'), style: style),
          ),
          Expanded(
            flex: 2,
            child: Text(copy('network.egress.target'), style: style),
          ),
          SizedBox(
            width: 130,
            child: Text(copy('network.egress.purpose'), style: style),
          ),
          SizedBox(
            width: 95,
            child: Text(copy('network.egress.authority'), style: style),
          ),
          SizedBox(
            width: 90,
            child: Text(copy('network.egress.outcome'), style: style),
          ),
          SizedBox(
            width: _startedWidth,
            child: Text(copy('network.egress.started'), style: style),
          ),
          const SizedBox(width: 20),
        ],
      ),
    );
  }
}

final class _EgressEvidenceRow extends StatefulWidget {
  const _EgressEvidenceRow({
    required this.record,
    required this.compact,
    required this.copy,
    super.key,
  });

  final EgressAttemptRecord record;
  final bool compact;
  final AppCopy copy;

  @override
  State<_EgressEvidenceRow> createState() => _EgressEvidenceRowState();
}

final class _EgressEvidenceRowState extends State<_EgressEvidenceRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final copy = widget.copy;
    final outcome = record.outcome == null
        ? copy('network.egress.running')
        : copy.localized('network.value.outcome', record.outcome!);
    final caller = copy.localized('network.value.caller', record.caller);
    final purpose = copy.localized('network.value.purpose', record.purpose);
    final authority = copy.localized(
      'network.value.authority',
      record.authority,
    );
    return Column(
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          label: '$caller, ${record.targetOrigin}, $outcome',
          child: Material(
            color: _expanded
                ? context.viberColors.panelRaised
                : Colors.transparent,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: widget.compact
                  ? _compactRow(outcome, caller, purpose, authority)
                  : _wideRow(outcome, caller, purpose, authority),
            ),
          ),
        ),
        if (_expanded)
          _EvidenceDetails(
            key: Key('egress-evidence-table-${record.id}'),
            facts: [
              (
                copy('network.egress.started'),
                TimeFormat(copy).full(record.startedAt),
              ),
              (copy('network.fact.attempt_id'), record.id),
              (copy('network.fact.sequence'), '${record.sequence}'),
              (copy('network.fact.connection_id'), record.connectionId ?? ''),
              (
                copy('network.fact.parent'),
                [
                  copy.localized('network.value.parent', record.parentKind),
                  ?record.parentId,
                ].join(' · '),
              ),
              (copy('network.fact.exchange'), record.exchangeId ?? ''),
              (copy('network.fact.caller_id'), record.callerId ?? ''),
              (
                copy('network.fact.payload'),
                copy.localized('network.value.payload', record.payloadClass),
              ),
              (
                copy('network.fact.policy'),
                record.policyId == null
                    ? ''
                    : '${record.policyId}@${record.policyRevision}',
              ),
              (copy('network.fact.rule'), record.ruleId ?? ''),
              (
                copy('network.fact.proxy'),
                record.proxyId == null
                    ? ''
                    : '${record.proxyId}${record.proxyRevision == null ? '' : '@${record.proxyRevision}'}',
              ),
              if (record.accountId case final account?)
                (
                  copy('network.fact.account_settings'),
                  '$account@${record.accountSettingsRevision}',
                ),
              (
                copy('network.fact.transport'),
                record.reusedTransport
                    ? copy('network.egress.reused')
                    : copy('network.egress.fresh'),
              ),
              (
                copy('network.fact.bytes'),
                copy.format('network.egress.bytes', {
                  'out': _bytes(record.bytesOut),
                  'in': _bytes(record.bytesIn),
                }),
              ),
              (copy('network.fact.error'), record.errorClass ?? ''),
            ],
          ),
        const Divider(height: 1),
      ],
    );
  }

  Widget _wideRow(
    String outcome,
    String caller,
    String purpose,
    String authority,
  ) {
    final record = widget.record;
    return SizedBox(
      height: 38,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            SizedBox(width: 110, child: Text(caller)),
            Expanded(
              flex: 2,
              child: Text(
                record.targetOrigin,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle.copyWith(color: context.viberColors.text),
              ),
            ),
            SizedBox(
              width: 130,
              child: Text(purpose, overflow: TextOverflow.ellipsis),
            ),
            SizedBox(width: 95, child: Text(authority)),
            SizedBox(
              width: 90,
              child: Text(
                outcome,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: _outcomeColor(context, record.outcome),
                  fontSize: ViberType.supporting,
                ),
              ),
            ),
            SizedBox(
              width: _startedWidth,
              child: Text(
                TimeFormat(widget.copy).compact(record.startedAt),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle,
              ),
            ),
            SizedBox(
              width: 20,
              child: Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 16,
                color: context.viberColors.textFaint,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactRow(
    String outcome,
    String caller,
    String purpose,
    String authority,
  ) {
    final record = widget.record;
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 8, 9, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        purpose,
                        style: Theme.of(context).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      outcome,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: _outcomeColor(context, record.outcome),
                        fontSize: ViberType.utility,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  record.targetOrigin,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle.copyWith(color: context.viberColors.text),
                ),
                Text(
                  '$caller  ·  $authority  ·  ${TimeFormat(widget.copy).compact(record.startedAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          Icon(
            _expanded ? Icons.expand_less : Icons.expand_more,
            size: 16,
            color: context.viberColors.textFaint,
          ),
        ],
      ),
    );
  }
}

final class _EvidenceDetails extends StatelessWidget {
  const _EvidenceDetails({
    required this.facts,
    this.borderedTop = true,
    super.key,
  });

  final List<(String, String)> facts;
  final bool borderedTop;

  @override
  Widget build(BuildContext context) {
    final visibleFacts = facts
        .where((fact) => fact.$2.trim().isNotEmpty && fact.$2 != '—')
        .toList(growable: false);
    if (visibleFacts.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final groupsPerRow = constraints.maxWidth >= 1320
            ? 3
            : constraints.maxWidth >= 720
            ? 2
            : 1;
        final rows = <TableRow>[];
        for (
          var start = 0;
          start < visibleFacts.length;
          start += groupsPerRow
        ) {
          final rowIndex = rows.length;
          rows.add(
            TableRow(
              decoration: BoxDecoration(
                color: rowIndex.isEven
                    ? context.viberColors.panel
                    : context.viberColors.panelRaised,
              ),
              children: [
                for (var slot = 0; slot < groupsPerRow; slot++) ...[
                  if (start + slot < visibleFacts.length) ...[
                    _EvidenceLabelCell(label: visibleFacts[start + slot].$1),
                    _EvidenceValueCell(
                      label: visibleFacts[start + slot].$1,
                      value: visibleFacts[start + slot].$2,
                    ),
                  ] else ...[
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                  ],
                ],
              ],
            ),
          );
        }
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: context.viberColors.panel,
            border: borderedTop
                ? Border(
                    top: BorderSide(color: context.viberColors.dividerSoft),
                  )
                : null,
          ),
          padding: const EdgeInsets.fromLTRB(12, 5, 12, 7),
          child: Table(
            key: Key('evidence-table-$groupsPerRow-groups'),
            columnWidths: {
              for (var slot = 0; slot < groupsPerRow; slot++) ...{
                slot * 2: const FixedColumnWidth(130),
                slot * 2 + 1: const FlexColumnWidth(),
              },
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder(
              horizontalInside: BorderSide(
                color: context.viberColors.dividerSoft,
              ),
            ),
            children: rows,
          ),
        );
      },
    );
  }
}

final class _EvidenceLabelCell extends StatelessWidget {
  const _EvidenceLabelCell({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
      child: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.viberColors.textFaint,
          fontSize: ViberType.micro,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

final class _EvidenceValueCell extends StatelessWidget {
  const _EvidenceValueCell({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$label: $value',
      child: Tooltip(
        message: value,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 10, 6),
          child: SelectableText(
            value,
            textWidthBasis: TextWidthBasis.parent,
            style: monoStyle.copyWith(color: context.viberColors.text),
          ),
        ),
      ),
    );
  }
}

final class _LoadMoreRow extends StatelessWidget {
  const _LoadMoreRow({
    required this.label,
    required this.loading,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: OutlinedButton.icon(
          onPressed: loading ? null : onPressed,
          icon: loading
              ? const SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.4),
                )
              : const Icon(Icons.expand_more, size: 14),
          label: Text(label),
        ),
      ),
    );
  }
}

final class _RulesPane extends StatefulWidget {
  const _RulesPane({
    required this.data,
    required this.controller,
    required this.copy,
    super.key,
  });

  final NetworkData data;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_RulesPane> createState() => _RulesPaneState();
}

final class _RulesPaneState extends State<_RulesPane> {
  bool _confirmingReload = false;

  @override
  void initState() {
    super.initState();
    _schedulePendingRuleEdit();
  }

  @override
  void didUpdateWidget(covariant _RulesPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.controller.connectionRulesDraftConflict) {
      _confirmingReload = false;
    }
    _schedulePendingRuleEdit();
  }

  void _schedulePendingRuleEdit() {
    final pendingId = widget.controller.consumePendingRuleEditId();
    if (pendingId == null) return;
    final match = widget.controller.rulesDraft
        .where((rule) => rule.id == pendingId)
        .firstOrNull;
    if (match == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_editRule(match));
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final copy = widget.copy;
    final base = controller.rulesDraftBase ?? widget.data.rules;
    final draft = controller.rulesDraft;
    final mode = controller.rulesDraftMode;
    final dirty = controller.connectionRulesDraftDirty;
    final conflict = controller.connectionRulesDraftConflict;
    final addedIds = controller.rulesDraftAddedIds;
    final changedIds = controller.rulesDraftChangedIds;
    final removed = controller.rulesDraftRemoved;
    final recentUnmatched =
        controller.connectionRulesShowRecentHostsPrompt &&
            (mode == 'ask_unknown' || mode == 'deny_unknown')
        ? _collectUnmatchedRecentHosts(
            connections: widget.data.connections.items,
            rules: draft,
            environments: controller.data?.environments ?? const [],
          )
        : const <_RecentHostCandidate>[];

    final displayEntries =
        <({ConnectionRule rule, bool removed})>[
          for (final rule in draft) (rule: rule, removed: false),
          for (final rule in removed) (rule: rule, removed: true),
        ]..sort((left, right) {
          final priority = right.rule.priority.compareTo(left.rule.priority);
          return priority == 0
              ? left.rule.id.compareTo(right.rule.id)
              : priority;
        });

    return Column(
      children: [
        _RulesToolbar(
          revision: base.revision,
          count: draft.length,
          dirty: dirty,
          conflict: conflict,
          busy: controller.networkMutating,
          copy: copy,
          onAdd: () => unawaited(_editRule()),
          onDiscard: controller.discardConnectionRulesDraft,
          onSave: () => unawaited(controller.saveConnectionRulesDraft()),
        ),
        const Divider(height: 1),
        if (dirty && !conflict)
          _RulesDraftBar(
            summary: _draftSummary(
              added: addedIds.length,
              changed: changedIds.length,
              removed: removed.length,
              modeChanged: controller.rulesDraftModeChanged,
              mode: mode,
              copy: copy,
            ),
            copy: copy,
          ),
        if (conflict)
          _RuleConflictBanner(
            copy: copy,
            confirming: _confirmingReload,
            onReload: () => setState(() => _confirmingReload = true),
            onCancel: () => setState(() => _confirmingReload = false),
            onConfirm: () {
              setState(() => _confirmingReload = false);
              controller.reloadConnectionRulesFromPublished();
            },
          ),
        _ModeEditor(
          mode: mode,
          copy: copy,
          enabled: !controller.networkMutating,
          onChanged: controller.setConnectionRulesDraftMode,
        ),
        if (recentUnmatched.isNotEmpty)
          _RecentHostsProtectionBox(
            mode: mode,
            candidates: recentUnmatched,
            enabled: !controller.networkMutating,
            copy: copy,
            onAllowSelected: (selected) => _allowRecentHosts(selected, draft),
          ),
        const Divider(height: 1),
        SectionLabel(label: copy('network.tab.rules'), count: draft.length),
        const Divider(height: 1),
        Expanded(
          child: displayEntries.isEmpty
              ? CenteredMessage(
                  icon: Icons.rule_outlined,
                  title: copy.format('network.rules.empty', {
                    'mode': copy('network.rules.mode.$mode'),
                  }),
                  action: OutlinedButton.icon(
                    key: const Key('rules-empty-add'),
                    onPressed: controller.networkMutating
                        ? null
                        : () => unawaited(_editRule()),
                    icon: const Icon(Icons.add, size: 14),
                    label: Text(copy('network.rules.add')),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 650;
                    return Column(
                      children: [
                        if (!compact) ...[
                          _RuleHeader(copy: copy),
                          const Divider(height: 1),
                        ],
                        Expanded(
                          child: ListView.separated(
                            itemCount: displayEntries.length,
                            separatorBuilder: (context, index) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final entry = displayEntries[index];
                              final rule = entry.rule;
                              final badge = entry.removed
                                  ? _RuleDraftStatus.removed
                                  : addedIds.contains(rule.id)
                                  ? _RuleDraftStatus.added
                                  : changedIds.contains(rule.id)
                                  ? _RuleDraftStatus.changed
                                  : _RuleDraftStatus.unchanged;
                              return _RuleRow(
                                rule: rule,
                                status: badge,
                                compact: compact,
                                copy: copy,
                                enabled: !controller.networkMutating,
                                onEdit: () => unawaited(_editRule(rule)),
                                onRemove: () => controller
                                    .removeConnectionRuleDraft(rule.id),
                                onUndo: () => controller
                                    .undoRemoveConnectionRuleDraft(rule.id),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _allowRecentHosts(
    List<_RecentHostCandidate> selected,
    List<ConnectionRule> currentDraft,
  ) {
    final existing = List<ConnectionRule>.of(currentDraft);
    var nextPriority = existing.isEmpty
        ? 10
        : existing
                  .map((rule) => rule.priority)
                  .reduce((a, b) => a > b ? a : b) +
              10;
    final added = <ConnectionRule>[];
    for (final candidate in selected) {
      final id = _nextRuleId([...existing, ...added]);
      added.add(
        ConnectionRule(
          id: id,
          priority: nextPriority,
          decision: 'allow',
          match: 'exact_host_port',
          host: candidate.host,
          port: candidate.port,
        ),
      );
      nextPriority += 10;
    }
    widget.controller.addConnectionRulesToDraft(added);
  }

  Future<void> _editRule([ConnectionRule? existing]) async {
    final updated = await _showRuleEditor(
      context: context,
      existing: existing,
      rules: widget.controller.rulesDraft,
      copy: widget.copy,
    );
    if (!mounted || updated == null) return;
    widget.controller.upsertConnectionRuleDraft(
      updated,
      previousId: existing?.id,
    );
  }
}

String _draftSummary({
  required int added,
  required int changed,
  required int removed,
  required bool modeChanged,
  required String mode,
  required AppCopy copy,
}) {
  final parts = <String>[
    if (added > 0) copy.plural('network.rules.draft_added', added),
    if (changed > 0) copy.plural('network.rules.draft_changed', changed),
    if (removed > 0) copy.plural('network.rules.draft_removed', removed),
    if (modeChanged)
      copy.format('network.rules.draft_mode', {
        'mode': copy('network.rules.mode.$mode'),
      }),
  ];
  return parts.join(', ');
}

final class _RulesDraftBar extends StatelessWidget {
  const _RulesDraftBar({required this.summary, required this.copy});

  final String summary;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        key: const Key('rules-draft-bar'),
        width: double.infinity,
        decoration: BoxDecoration(
          color: colors.warning.withValues(alpha: 0.08),
          border: Border(
            bottom: BorderSide(color: colors.warning.withValues(alpha: 0.28)),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.rule, size: 15, color: colors.warning),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                copy.format('network.rules.draft_bar', {'summary': summary}),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _RecentHostCandidate {
  const _RecentHostCandidate({
    required this.host,
    required this.port,
    required this.agents,
    required this.isModelService,
  });

  final String host;
  final int port;
  final List<String> agents;
  final bool isModelService;

  String get key => '$host:$port';
}

List<_RecentHostCandidate> _collectUnmatchedRecentHosts({
  required List<ConnectionRecord> connections,
  required List<ConnectionRule> rules,
  required List<EnvironmentRecord> environments,
}) {
  final envById = {for (final env in environments) env.id: env};

  Set<String> modelHostPortsFor(EnvironmentRecord env) {
    final result = <String>{};
    for (final client in env.clientEndpoints) {
      final uri = client.clientOrigin;
      final host = uri.host.toLowerCase();
      if (host.isEmpty) continue;
      final port = uri.hasPort
          ? uri.port
          : (uri.scheme.toLowerCase() == 'http' ? 80 : 443);
      result.add('$host:$port');
    }
    return result;
  }

  bool hasMatchingRule(String host, int port) {
    final lower = host.toLowerCase();
    for (final rule in rules) {
      if (rule.host.toLowerCase() != lower) continue;
      if (rule.match == 'exact_host') return true;
      if (rule.match == 'exact_host_port' && rule.port == port) return true;
    }
    return false;
  }

  final byKey =
      <String, ({String host, int port, Set<String> agents, bool model})>{};
  for (final connection in connections) {
    final host = connection.requestedHost.toLowerCase();
    final port = connection.port;
    if (hasMatchingRule(host, port)) continue;
    final key = '$host:$port';
    final env = connection.environmentId == null
        ? null
        : envById[connection.environmentId!];
    final isModel = env != null && modelHostPortsFor(env).contains(key);
    final existing = byKey[key];
    final agents = <String>{...?existing?.agents};
    if (connection.sourceLabel case final label? when label.trim().isNotEmpty) {
      agents.add(label.trim());
    }
    byKey[key] = (
      host: host,
      port: port,
      agents: agents,
      model: (existing?.model ?? false) || isModel,
    );
  }
  final list =
      [
        for (final entry in byKey.values)
          _RecentHostCandidate(
            host: entry.host,
            port: entry.port,
            agents: entry.agents.toList(growable: false)..sort(),
            isModelService: entry.model,
          ),
      ]..sort((left, right) {
        if (left.isModelService != right.isModelService) {
          return left.isModelService ? -1 : 1;
        }
        return left.key.compareTo(right.key);
      });
  return list;
}

final class _RecentHostsProtectionBox extends StatefulWidget {
  const _RecentHostsProtectionBox({
    required this.mode,
    required this.candidates,
    required this.enabled,
    required this.copy,
    required this.onAllowSelected,
  });

  final String mode;
  final List<_RecentHostCandidate> candidates;
  final bool enabled;
  final AppCopy copy;
  final ValueChanged<List<_RecentHostCandidate>> onAllowSelected;

  @override
  State<_RecentHostsProtectionBox> createState() =>
      _RecentHostsProtectionBoxState();
}

final class _RecentHostsProtectionBoxState
    extends State<_RecentHostsProtectionBox> {
  final Set<String> _selected = <String>{};
  final Set<String> _seen = <String>{};

  @override
  void initState() {
    super.initState();
    _syncCandidates();
  }

  @override
  void didUpdateWidget(covariant _RecentHostsProtectionBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCandidates();
  }

  void _syncCandidates() {
    final currentKeys = {for (final item in widget.candidates) item.key};
    _selected.removeWhere((key) => !currentKeys.contains(key));
    for (final item in widget.candidates) {
      if (_seen.add(item.key) && item.isModelService) {
        _selected.add(item.key);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final copy = widget.copy;
    final selectedItems = [
      for (final item in widget.candidates)
        if (_selected.contains(item.key)) item,
    ];
    return Container(
      key: const Key('rules-recent-hosts-box'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: 0.08),
        border: Border.all(color: colors.warning.withValues(alpha: 0.35)),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: colors.warning,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  copy(
                    widget.mode == 'deny_unknown'
                        ? 'network.rules.recent_hosts.block'
                        : 'network.rules.recent_hosts.ask',
                  ),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final item in widget.candidates)
            InkWell(
              onTap: !widget.enabled
                  ? null
                  : () => setState(() {
                      if (!_selected.remove(item.key)) {
                        _selected.add(item.key);
                      }
                    }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Checkbox(
                        key: Key('recent-host-check-${item.key}'),
                        value: _selected.contains(item.key),
                        onChanged: !widget.enabled
                            ? null
                            : (checked) => setState(() {
                                if (checked == true) {
                                  _selected.add(item.key);
                                } else {
                                  _selected.remove(item.key);
                                }
                              }),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            item.agents.isEmpty
                                ? item.key
                                : '${item.key} (${item.agents.join(', ')})',
                            style: monoStyle.copyWith(color: colors.text),
                          ),
                          if (item.isModelService)
                            StatusPill(
                              label: copy(
                                'network.rules.recent_hosts.model_service',
                              ),
                              color: colors.route,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('rules-allow-selected-hosts'),
            onPressed: !widget.enabled || selectedItems.isEmpty
                ? null
                : () => widget.onAllowSelected(selectedItems),
            child: Text(copy('network.rules.recent_hosts.allow_selected')),
          ),
        ],
      ),
    );
  }
}

final class _RulesToolbar extends StatelessWidget {
  const _RulesToolbar({
    required this.revision,
    required this.count,
    required this.dirty,
    required this.conflict,
    required this.busy,
    required this.copy,
    required this.onAdd,
    required this.onDiscard,
    required this.onSave,
  });

  final int revision;
  final int count;
  final bool dirty;
  final bool conflict;
  final bool busy;
  final AppCopy copy;
  final VoidCallback onAdd;
  final VoidCallback onDiscard;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: context.viberColors.panel,
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final actions = Wrap(
            spacing: 7,
            runSpacing: 7,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const Key('rules-add'),
                onPressed: busy ? null : onAdd,
                icon: const Icon(Icons.add, size: 14),
                label: Text(copy('network.rules.add')),
              ),
              if (dirty)
                TextButton(
                  key: const Key('rules-discard'),
                  onPressed: busy ? null : onDiscard,
                  child: Text(copy('network.rules.discard')),
                ),
              FilledButton.icon(
                key: const Key('rules-save'),
                onPressed: !dirty || conflict || busy ? null : onSave,
                icon: busy
                    ? SizedBox.square(
                        dimension: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      )
                    : const Icon(Icons.save_outlined, size: 14),
                label: Text(copy('network.rules.save')),
              ),
            ],
          );
          final heading = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tooltip(
                message: copy.format('network.rules.revision', {
                  'revision': revision,
                }),
                child: Text(
                  copy('network.rules.title'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                copy.plural('network.rules.subtitle', count),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          );
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [heading, const SizedBox(height: 8), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: heading),
              actions,
            ],
          );
        },
      ),
    );
  }
}

final class _ModeEditor extends StatelessWidget {
  const _ModeEditor({
    required this.mode,
    required this.copy,
    required this.enabled,
    required this.onChanged,
  });

  final String mode;
  final AppCopy copy;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    const modes = ['monitor', 'ask_unknown', 'deny_unknown'];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final description = Text(
            copy('network.rules.mode.$mode.detail'),
            style: Theme.of(context).textTheme.bodySmall,
          );
          if (constraints.maxWidth < 680) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy('network.rules.mode'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 6),
                CompactSelectField<String>(
                  key: const Key('rules-mode'),
                  initialValue: mode,
                  isExpanded: true,
                  items: [
                    for (final value in modes)
                      DropdownMenuItem(
                        value: value,
                        child: Text(copy('network.rules.mode.$value')),
                      ),
                  ],
                  onChanged: enabled ? (value) => onChanged(value!) : null,
                ),
                const SizedBox(height: 6),
                description,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy('network.rules.mode'),
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 4),
                    description,
                  ],
                ),
              ),
              const SizedBox(width: 14),
              CompactSegmentedControl<String>(
                key: const Key('rules-mode'),
                minSegmentWidth: 68,
                segments: [
                  for (final value in modes)
                    CompactSegment(
                      value: value,
                      label: copy('network.rules.mode.$value'),
                    ),
                ],
                selected: mode,
                onSelected: enabled ? onChanged : null,
              ),
            ],
          );
        },
      ),
    );
  }
}

final class _RuleConflictBanner extends StatelessWidget {
  const _RuleConflictBanner({
    required this.copy,
    required this.confirming,
    required this.onReload,
    required this.onCancel,
    required this.onConfirm,
  });

  final AppCopy copy;
  final bool confirming;
  final VoidCallback onReload;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    if (confirming) {
      return InlineConfirmation(
        tone: InlineConfirmationTone.danger,
        bordered: false,
        icon: Icons.sync_problem,
        title: copy('network.rules.conflict'),
        detail: copy('network.rules.conflict.detail'),
        confirmLabel: copy('network.rules.reload'),
        cancelLabel: copy('common.cancel'),
        confirmKey: const Key('rules-reload-confirm'),
        destructive: true,
        onCancel: onCancel,
        onConfirm: onConfirm,
      );
    }
    return Container(
      width: double.infinity,
      color: context.viberColors.danger.withValues(alpha: 0.09),
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.sync_problem,
              size: 15,
              color: context.viberColors.danger,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy('network.rules.conflict'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  copy('network.rules.conflict.detail'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          OutlinedButton(
            onPressed: onReload,
            child: Text(copy('network.rules.reload')),
          ),
        ],
      ),
    );
  }
}

enum _RuleDraftStatus { unchanged, added, changed, removed }

final class _RuleHeader extends StatelessWidget {
  const _RuleHeader({required this.copy});

  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final style = ViberTableHeader.labelStyle(context);
    return Container(
      height: ViberMetrics.compactRowHeight,
      color: context.viberColors.panel,
      padding: const EdgeInsets.only(left: 12, right: 5),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Text(copy('network.rules.col.destination'), style: style),
          ),
          SizedBox(
            width: 92,
            child: Text(copy('network.rules.col.decision'), style: style),
          ),
          SizedBox(
            width: 72,
            child: Tooltip(
              message: copy('network.rules.col.priority_tooltip'),
              child: Text(copy('network.rules.col.priority'), style: style),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(copy('network.rules.col.name'), style: style),
          ),
          const SizedBox(width: 84),
        ],
      ),
    );
  }
}

final class _RuleRow extends StatelessWidget {
  const _RuleRow({
    required this.rule,
    required this.status,
    required this.compact,
    required this.copy,
    required this.enabled,
    required this.onEdit,
    required this.onRemove,
    required this.onUndo,
  });

  final ConnectionRule rule;
  final _RuleDraftStatus status;
  final bool compact;
  final AppCopy copy;
  final bool enabled;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final removed = status == _RuleDraftStatus.removed;
    final destination = rule.port == null
        ? '${rule.host} · ${copy('network.rules.any_port')}'
        : '${rule.host}:${rule.port}';
    final isRemembered = rule.id.startsWith(_rememberedRulePrefix);
    final displayName = isRemembered
        ? copy('network.rules.remembered_name')
        : rule.id;
    final decisionLabel = copy('network.rules.decision.${rule.decision}');
    final strike = removed ? TextDecoration.lineThrough : null;
    final destStyle = monoStyle.copyWith(
      color: removed ? colors.textFaint : colors.text,
      decoration: strike,
    );
    final decisionStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: removed
          ? colors.textFaint
          : _decisionColor(context, rule.decision),
      fontSize: ViberType.supporting,
      decoration: strike,
    );
    final nameWidget = Tooltip(
      message: rule.id,
      child: Text(
        displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style:
            (isRemembered ? Theme.of(context).textTheme.bodySmall : monoStyle)
                ?.copyWith(color: colors.textFaint, decoration: strike),
      ),
    );
    final statusPill = switch (status) {
      _RuleDraftStatus.added => StatusPill(
        label: copy('network.rules.pill.new'),
        color: colors.warning,
      ),
      _RuleDraftStatus.changed => StatusPill(
        label: copy('network.rules.pill.changed'),
        color: colors.warning,
      ),
      _ => null,
    };
    final actions = removed
        ? SizedBox(
            width: 84,
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: Key('rule-undo-${rule.id}'),
                onPressed: enabled ? onUndo : null,
                child: Text(copy('network.rules.undo')),
              ),
            ),
          )
        : SizedBox(
            width: 84,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  key: Key('rule-edit-${rule.id}'),
                  onPressed: enabled ? onEdit : null,
                  tooltip: copy('network.rules.edit'),
                  icon: const Icon(Icons.edit_outlined, size: 15),
                ),
                IconButton(
                  key: Key('rule-remove-${rule.id}'),
                  onPressed: enabled ? onRemove : null,
                  tooltip: copy('network.rules.remove'),
                  icon: const Icon(Icons.remove_circle_outline, size: 15),
                ),
              ],
            ),
          );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 5, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          destination,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: destStyle,
                        ),
                      ),
                      if (statusPill case final pill?) ...[
                        const SizedBox(width: 6),
                        pill,
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(decisionLabel, style: decisionStyle),
                      const SizedBox(width: 8),
                      Text(
                        copy.format('network.rules.priority_compact', {
                          'priority': rule.priority,
                        }),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                          decoration: strike,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  nameWidget,
                ],
              ),
            ),
            actions,
          ],
        ),
      );
    }
    return SizedBox(
      height: 42,
      child: Padding(
        padding: const EdgeInsets.only(left: 12, right: 5),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      destination,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: destStyle,
                    ),
                  ),
                  if (statusPill case final pill?) ...[
                    const SizedBox(width: 6),
                    pill,
                  ],
                ],
              ),
            ),
            SizedBox(
              width: 92,
              child: Text(
                decisionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: decisionStyle,
              ),
            ),
            SizedBox(
              width: 72,
              child: Text(
                '${rule.priority}',
                style: monoStyle.copyWith(
                  color: removed ? colors.textFaint : colors.textMuted,
                  decoration: strike,
                ),
              ),
            ),
            Expanded(flex: 2, child: nameWidget),
            actions,
          ],
        ),
      ),
    );
  }
}

Future<ConnectionRule?> _showRuleEditor({
  required BuildContext context,
  required ConnectionRule? existing,
  required List<ConnectionRule> rules,
  required AppCopy copy,
}) => showDialog<ConnectionRule>(
  context: context,
  builder: (context) =>
      _RuleEditorDialog(existing: existing, rules: rules, copy: copy),
);

final class _RuleEditorDialog extends StatefulWidget {
  const _RuleEditorDialog({
    required this.existing,
    required this.rules,
    required this.copy,
  });

  final ConnectionRule? existing;
  final List<ConnectionRule> rules;
  final AppCopy copy;

  @override
  State<_RuleEditorDialog> createState() => _RuleEditorDialogState();
}

final class _RuleEditorDialogState extends State<_RuleEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _id;
  late final TextEditingController _priority;
  late final TextEditingController _host;
  late final TextEditingController _port;
  late String _decision;
  bool _advancedOpen = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final nextPriority = widget.rules.isEmpty
        ? 10
        : widget.rules
                  .map((rule) => rule.priority)
                  .reduce((a, b) => a > b ? a : b) +
              10;
    _id = TextEditingController(
      text: existing?.id ?? _nextRuleId(widget.rules),
    );
    _priority = TextEditingController(
      text: '${existing?.priority ?? nextPriority}',
    );
    _host = TextEditingController(text: existing?.host ?? '');
    _port = TextEditingController(text: existing?.port?.toString() ?? '');
    _decision = existing?.decision ?? 'allow';
  }

  @override
  void dispose() {
    _id.dispose();
    _priority.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  String? _validateId(String? value) {
    if (value == null ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$').hasMatch(value) ||
        const {
          'mode.monitor',
          'mode.ask_unknown',
          'mode.deny_unknown',
        }.contains(value)) {
      return widget.copy('network.rules.validation.id');
    }
    if (widget.rules.any(
      (rule) => rule.id == value && rule.id != widget.existing?.id,
    )) {
      return widget.copy('network.rules.validation.duplicate');
    }
    return null;
  }

  String? _validatePriority(String? value) {
    final parsed = int.tryParse(value ?? '');
    return parsed == null || parsed < 0 || parsed > 4294967295
        ? widget.copy('network.rules.validation.priority')
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    return AlertDialog(
      insetPadding: ViberDialogInsets.inset,
      titlePadding: ViberDialogInsets.title,
      contentPadding: ViberDialogInsets.content,
      actionsPadding: ViberDialogInsets.actions,
      title: Text(
        widget.existing == null
            ? copy('network.rules.add')
            : copy('network.rules.edit'),
      ),
      content: SizedBox(
        key: const Key('rule-editor-frame'),
        width: ViberMetrics.dialogStandardWidth,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                CompactLabeledControl(
                  label: copy('network.rules.field.host'),
                  child: TextFormField(
                    key: const Key('rule-editor-host'),
                    controller: _host,
                    autofocus: true,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: const InputDecoration(hintText: 'github.com'),
                    validator: (value) {
                      final normalized = normalizeRuleHostAndPort(value ?? '');
                      return _validCanonicalHost(normalized.host)
                          ? null
                          : copy('network.rules.validation.host');
                    },
                  ),
                ),
                const SizedBox(height: 12),
                CompactLabeledControl(
                  label: copy('network.rules.field.port'),
                  child: TextFormField(
                    key: const Key('rule-editor-port'),
                    controller: _port,
                    keyboardType: TextInputType.number,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      helperText: copy('network.rules.field.port_helper'),
                    ),
                    validator: (value) {
                      final trimmed = (value ?? '').trim();
                      if (trimmed.isEmpty) return null;
                      final parsed = int.tryParse(trimmed);
                      return parsed == null || parsed < 1 || parsed > 65535
                          ? copy('network.rules.validation.port')
                          : null;
                    },
                  ),
                ),
                const SizedBox(height: 12),
                CompactLabeledControl(
                  label: copy('network.rules.field.decision'),
                  child: CompactSegmentedControl<String>(
                    key: const Key('rule-editor-decision'),
                    minSegmentWidth: 72,
                    segments: [
                      for (final value in const ['allow', 'ask', 'deny'])
                        CompactSegment(
                          value: value,
                          label: copy('network.rules.decision.$value'),
                        ),
                    ],
                    selected: _decision,
                    onSelected: (value) => setState(() => _decision = value),
                  ),
                ),
                const SizedBox(height: 12),
                CompactDisclosure(
                  toggleKey: const Key('rule-editor-advanced'),
                  label: copy('network.rules.field.advanced'),
                  initiallyExpanded: _advancedOpen,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: ResponsiveFormGrid(
                      children: [
                        CompactLabeledControl(
                          label: copy('network.rules.field.id'),
                          child: TextFormField(
                            key: const Key('rule-editor-id'),
                            controller: _id,
                            textAlignVertical: TextAlignVertical.center,
                            decoration: const InputDecoration(),
                            validator: _validateId,
                          ),
                        ),
                        CompactLabeledControl(
                          label: copy('network.rules.field.priority'),
                          child: TextFormField(
                            key: const Key('rule-editor-priority'),
                            controller: _priority,
                            keyboardType: TextInputType.number,
                            textAlignVertical: TextAlignVertical.center,
                            decoration: const InputDecoration(),
                            validator: _validatePriority,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('rule-editor-save'),
          onPressed: _submit,
          child: Text(
            widget.existing == null
                ? copy('network.rules.dialog.add')
                : copy('network.rules.dialog.update'),
          ),
        ),
      ],
    );
  }

  void _submit() {
    final normalized = normalizeRuleHostAndPort(_host.text);
    if (normalized.host.isNotEmpty) {
      _host.text = normalized.host;
    }
    if (normalized.port != null) {
      _port.text = normalized.port!;
    }
    if (_validateId(_id.text) != null ||
        _validatePriority(_priority.text) != null) {
      setState(() => _advancedOpen = true);
    }
    if (!_formKey.currentState!.validate()) return;
    final portText = _port.text.trim();
    final port = portText.isEmpty ? null : int.parse(portText);
    Navigator.pop(
      context,
      ConnectionRule(
        id: _id.text.trim(),
        priority: int.parse(_priority.text.trim()),
        decision: _decision,
        match: port == null ? 'exact_host' : 'exact_host_port',
        host: _host.text.trim(),
        port: port,
      ),
    );
  }
}

/// Normalises ordinary host input (`https://GitHub.com/foo:8443`, trailing dot,
/// mixed case, scheme, path, query) into a canonical host and optional port
/// (`approvals-9`). Rejects wildcards and whitespace during validation.
({String host, String? port}) normalizeRuleHostAndPort(String raw) {
  var value = raw.trim().toLowerCase();
  if (value.isEmpty) return (host: '', port: null);
  if (value.contains(RegExp(r'[\s*]'))) {
    return (host: value, port: null);
  }
  value = value.replaceFirst(RegExp(r'^[a-z][a-z0-9+.-]*://'), '');
  value = value.split(RegExp(r'[?#]')).first;
  String? extractedPort;
  final slashIndex = value.indexOf('/');
  var hostPart = slashIndex < 0 ? value : value.substring(0, slashIndex);
  final hostPortMatch = RegExp(r'^([^:]+):(\d+)$').firstMatch(hostPart);
  if (hostPortMatch != null) {
    hostPart = hostPortMatch.group(1)!;
    extractedPort = hostPortMatch.group(2)!;
  } else if (slashIndex >= 0) {
    final trailingPortMatch = RegExp(r':(\d+)$').firstMatch(value);
    if (trailingPortMatch != null) {
      extractedPort = trailingPortMatch.group(1)!;
    }
  }
  while (hostPart.endsWith('.')) {
    hostPart = hostPart.substring(0, hostPart.length - 1);
  }
  return (host: hostPart, port: extractedPort);
}

String _nextRuleId(List<ConnectionRule> rules) {
  var index = rules.length + 1;
  while (rules.any((rule) => rule.id == 'rule-$index')) {
    index += 1;
  }
  return 'rule-$index';
}

bool _validCanonicalHost(String value) =>
    value.isNotEmpty &&
    value.length <= 253 &&
    value == value.toLowerCase() &&
    !value.contains(RegExp(r'[\s/*?:]')) &&
    !value.startsWith('.') &&
    !value.endsWith('.');

String _connectionSearchText(
  ConnectionRecord record,
  List<ConnectionRule> rules,
  AppCopy copy,
) {
  final decidedBy = _resolveConnectionDecidedBy(record, rules, copy);
  return <String?>[
    record.sourceLabel,
    record.sourceConfidence,
    record.environmentId,
    record.environmentName,
    if (record.environmentId case final id?)
      routingSetDisplayName(id, record.environmentName, copy),
    record.requestedHost,
    record.observedSni,
    record.routeHost,
    record.ip,
    record.decision,
    record.ruleId,
    decidedBy.label,
    record.egressScope,
    record.egressSource,
    record.decryption,
    record.phase,
    record.outcome,
    record.errorClass,
    if (record.decision != null)
      copy.localized('network.value.decision', record.decision!),
    copy.localized('network.value.phase', record.phase),
  ].whereType<String>().join(' ').toLowerCase();
}

String _egressSearchText(EgressAttemptRecord record, AppCopy copy) => <String?>[
  record.id,
  record.connectionId,
  record.purpose,
  record.payloadClass,
  record.parentKind,
  record.parentId,
  record.exchangeId,
  record.caller,
  record.callerId,
  record.targetOrigin,
  record.authority,
  record.policyId,
  record.ruleId,
  record.proxyId,
  record.outcome,
  record.errorClass,
  copy.localized('network.value.purpose', record.purpose),
  copy.localized('network.value.caller', record.caller),
  copy.localized('network.value.authority', record.authority),
  if (record.outcome != null)
    copy.localized('network.value.outcome', record.outcome!),
].whereType<String>().join(' ').toLowerCase();

/// Wide enough for a prior-year timestamp ('Dec 31, 2025, 23:59' /
/// '2025年12月31日 23:59') as well as today's '17:41', in either language.
const double _startedWidth = 136;

String _bytes(int value) {
  if (value < 1024) return '$value B';
  if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KiB';
  return '${(value / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

Color _decisionColor(BuildContext context, String? decision) =>
    switch (decision) {
      'allow' => context.viberColors.verified,
      'deny' => context.viberColors.danger,
      'ask' => context.viberColors.warning,
      _ => context.viberColors.textFaint,
    };

Color _outcomeColor(BuildContext context, String? outcome) => switch (outcome) {
  'completed' => context.viberColors.verified,
  'failed' => context.viberColors.danger,
  'canceled' => context.viberColors.warning,
  _ => context.viberColors.route,
};

/// Who or what settled a question. Until an automatic reviewer exists, an
/// answer always came from a person and everything else from the Runtime.
enum ApprovalDecider { person, nobody, runtime }

ApprovalDecider approvalDeciderOf(ApprovalRecord approval) =>
    switch (approval.state) {
      'allowed' || 'denied' => ApprovalDecider.person,
      'expired' => ApprovalDecider.nobody,
      _ => ApprovalDecider.runtime,
    };

/// The outcome of a settled question in words, e.g. "Always blocked".
String approvalOutcomeLabel(AppCopy copy, ApprovalRecord approval) {
  final remembered = approval.decisionScope == 'host_port';
  return copy(switch (approval.state) {
    'allowed' =>
      remembered
          ? 'approval.decided.always_allowed'
          : 'approval.decided.allowed',
    'denied' =>
      remembered
          ? 'approval.decided.always_refused'
          : 'approval.decided.refused',
    'expired' =>
      approval.kind == 'network_ask'
          ? 'approval.decided.expired_network'
          : 'approval.decided.expired',
    _ => 'approval.decided.canceled',
  });
}

final class _DecidedApprovalRow extends StatelessWidget {
  const _DecidedApprovalRow({
    required this.approval,
    required this.controller,
    required this.copy,
    super.key,
  });

  final ApprovalRecord approval;
  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final text = Theme.of(context).textTheme;
    final target = approval.target;
    final subject = target != null
        ? '${target.host}:${target.port}'
        : approval.subjectLabels.join(', ');
    final color = switch (approval.state) {
      'allowed' => colors.verified,
      'denied' => colors.danger,
      _ => colors.textMuted,
    };
    final resolved = approval.resolvedAt;
    final when = resolved == null ? '' : TimeFormat(copy).relative(resolved);
    final by = copy('approval.decided.by.${approvalDeciderOf(approval).name}');
    final canChangeRule =
        approval.decisionScope == 'host_port' && target != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: 8),
            child: Icon(Icons.circle, size: 6, color: color),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${approvalOutcomeLabel(copy, approval)} · $subject',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium,
                ),
                Text(
                  [
                    copy('network.approval.kind.${approval.kind}'),
                    by,
                    if (when.isNotEmpty) when,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
          if (canChangeRule)
            TextButton(
              key: Key('decided-change-rule-${approval.id}'),
              style: TextButton.styleFrom(foregroundColor: colors.route),
              onPressed: () =>
                  controller.openRuleForHostPort(target.host, target.port),
              child: Text(copy('approval.decided.change_rule')),
            ),
        ],
      ),
    );
  }
}
