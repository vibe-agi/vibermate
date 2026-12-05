import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'conversation_timeline.dart';
import 'raw_evidence_diff_dialog.dart';
import 'workbench_controller.dart';

export 'workbench_controller.dart' show SessionLedgerFilter;

/// What happened to one request, as the audit sees it. A script decision
/// outranks the upstream result: a blocked request is "blocked", not "failed".
enum LedgerResult {
  inProgress,
  forwarded,
  changed,
  blocked,
  scriptFailed,
  failed,
  canceled,
}

LedgerResult ledgerResultOf(ActivityRecord activity) {
  if (activity.reasonCode == 'message_transform_blocked' ||
      activity.scripts.any((script) => script.blocked)) {
    return LedgerResult.blocked;
  }
  if (activity.scripts.any((script) => script.failed)) {
    return LedgerResult.scriptFailed;
  }
  switch (activity.status) {
    case 'failed':
      return LedgerResult.failed;
    case 'canceled':
      return LedgerResult.canceled;
    case 'pending':
      return LedgerResult.inProgress;
  }
  if (activity.scripts.any((script) => script.changedMessage)) {
    return LedgerResult.changed;
  }
  return LedgerResult.forwarded;
}

/// Refines a failure reason code with HTTP status when available (401/403 vs
/// 429) so the list, inspector, and full request show the same human cause.
String? ledgerReasonCodeFor(
  ActivityRecord activity, {
  int? detailProviderStatus,
}) {
  final code = activity.reasonCode;
  if (code == null) return null;
  if (code == 'provider_status_rejected') {
    final status = detailProviderStatus != null && detailProviderStatus > 0
        ? detailProviderStatus
        : activity.providerStatus;
    if (status == 401 || status == 403) {
      return 'provider_status_rejected_auth';
    }
    if (status == 429) {
      return 'provider_status_rejected_rate_limit';
    }
  }
  return code;
}

bool ledgerFilterMatches(SessionLedgerFilter filter, ActivityRecord activity) {
  switch (filter) {
    case SessionLedgerFilter.all:
      return true;
    case SessionLedgerFilter.changed:
      // A request can be changed by one script and then fail upstream; it
      // still belongs under "changed".
      return activity.scripts.any((script) => script.changedMessage);
    case SessionLedgerFilter.blocked:
      return ledgerResultOf(activity) == LedgerResult.blocked;
    case SessionLedgerFilter.failed:
      final result = ledgerResultOf(activity);
      return result == LedgerResult.failed ||
          result == LedgerResult.scriptFailed;
  }
}

/// The requests of one session as a ledger: one row per request with what the
/// audit did to it. It reads only the request list already held by the
/// controller, so opening it costs no request per row.
final class SessionLedger extends StatefulWidget {
  const SessionLedger({
    required this.controller,
    required this.copy,
    required this.activities,
    required this.canLoadEarlier,
    required this.loadingEarlier,
    required this.onLoadEarlier,
    this.onReadConversation,
    this.wholeSessionOnly = false,
    this.showScopePicker = true,
    this.onInspectorChanged,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final List<ActivityRecord> activities;
  final bool canLoadEarlier;
  final bool loadingEarlier;
  final VoidCallback onLoadEarlier;

  /// Null when the session has no conversation to read.
  final VoidCallback? onReadConversation;

  /// A session recorded without content has no per-conversation request
  /// list, so its ledger always covers the whole session.
  final bool wholeSessionOnly;

  /// Set false when the parent Showing picker owns scope selection.
  final bool showScopePicker;

  /// Notifies CapturesView when the inspector opens or closes so it can
  /// collapse the session list at laptop widths (1024-1280 px).
  final ValueChanged<bool>? onInspectorChanged;

  @override
  State<SessionLedger> createState() => _SessionLedgerState();
}

final class _SessionLedgerState extends State<SessionLedger> {
  bool _comparing = false;
  int _autoLoadPages = 0;
  bool _lastInspectorOpen = false;
  String? _detailRequestedId;

  /// Opens the stage comparison for one request: what the agent sent next to
  /// what reached the provider, and the response both ways.
  Future<void> _compare(ActivityRecord activity) async {
    if (_comparing) return;
    _comparing = true;
    try {
      final page = await widget.controller.loadRawEvidence(activity.id);
      if (!mounted) return;
      if (page == null || page.items.isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(widget.copy('ledger.detail.compare_unavailable')),
          ),
        );
        return;
      }
      await showRawEvidenceDiffDialog(
        context,
        controller: widget.controller,
        exchangeId: activity.id,
        page: page,
        copy: widget.copy,
        agentName: activity.sourceName,
        serviceName: widget.controller.activityEndpointLabel(activity),
        scripts: activity.scripts,
      );
    } finally {
      _comparing = false;
    }
  }

  static const _wideLayout = 900.0;

  bool get _whole =>
      widget.wholeSessionOnly || widget.controller.captureLedgerWholeSession;

  @override
  void initState() {
    super.initState();
    widget.controller.captureLedgerViewers += 1;
    _ensureSessionLoaded();
  }

  @override
  void dispose() {
    widget.controller.captureLedgerViewers -= 1;
    if (_lastInspectorOpen) {
      _lastInspectorOpen = false;
      final cb = widget.onInspectorChanged;
      if (cb != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => cb(false));
      }
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(SessionLedger oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureSessionLoaded();
  }

  // The whole-session list is fetched once, when the ledger first needs it.
  void _ensureSessionLoaded() {
    final controller = widget.controller;
    if (!_whole ||
        controller.captureLedgerPage != null ||
        controller.captureLedgerLoading ||
        controller.captureLedgerFailed) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) controller.loadCaptureLedger();
    });
  }

  void _notifyInspectorState(bool open) {
    if (_lastInspectorOpen == open) return;
    _lastInspectorOpen = open;
    final cb = widget.onInspectorChanged;
    if (cb != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) cb(open);
      });
    }
  }

  void _ensureInspectorDetail(ActivityRecord? selected) {
    if (selected == null || _detailRequestedId == selected.id) return;
    _detailRequestedId = selected.id;
    if (widget.controller.exchangeDetail(selected.id) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(widget.controller.loadExchangeDetail(selected.id));
        }
      });
    }
  }

  Future<void> _showInConversation(ActivityRecord activity) async {
    final found = await widget.controller.showRequestInConversation(activity);
    if (!mounted || found) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          widget.copy('ledger.detail.show_in_conversation.fallback'),
        ),
      ),
    );
  }

  Future<void> _loadAll({
    required bool whole,
    required VoidCallback loadMore,
  }) async {
    if (whole) {
      for (var step = 0; step < 20; step += 1) {
        if (!mounted ||
            widget.controller.captureLedgerPage?.nextCursor == null) {
          break;
        }
        await widget.controller.loadCaptureLedger(more: true);
      }
    } else {
      loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final controller = widget.controller;
    final whole = _whole;
    final filter = controller.captureLedgerFilter;
    final selectedId = controller.captureLedgerSelectedId;
    final openedId = controller.captureLedgerOpenedId;
    final sessionPage = controller.captureLedgerPage;
    final severalConversations =
        !widget.wholeSessionOnly && controller.captureConversations.length > 1;
    if (whole && sessionPage == null) {
      return controller.captureLedgerFailed
          ? CenteredMessage(
              icon: Icons.error_outline,
              title: copy('ledger.load_failed'),
              action: TextButton(
                key: const Key('ledger-retry'),
                onPressed: () => controller.loadCaptureLedger(),
                child: Text(copy('common.retry')),
              ),
            )
          : CompactLoadingMessage(label: copy('common.loading'));
    }
    final activities = whole ? sessionPage!.items : widget.activities;
    final canLoadEarlier = whole
        ? sessionPage!.nextCursor != null
        : widget.canLoadEarlier;
    final loadingEarlier = whole
        ? controller.captureLedgerLoading
        : widget.loadingEarlier;
    final VoidCallback onLoadEarlier = whole
        ? () => controller.loadCaptureLedger(more: true)
        : widget.onLoadEarlier;
    final ordered = [...activities]
      ..sort((left, right) => right.occurredAt.compareTo(left.occurredAt));
    // A running session that has not sent anything yet is waiting, not
    // empty: say what makes its first request appear.
    final selectedCapture = controller.selectedCapture;
    final finishedRefreshed =
        selectedCapture != null &&
        !selectedCapture.running &&
        controller.captureFinishedRefreshed;
    final waiting =
        selectedCapture != null &&
            selectedCapture.kind == 'managed_run' &&
            selectedCapture.running &&
            selectedCapture.observation == 'waiting_for_traffic'
        ? selectedCapture
        : null;
    final scopeSummary = controller.captureLedgerScopeSummary;
    final exactCounts = scopeSummary != null && scopeSummary.hasScriptCounts;
    final counts = exactCounts
        ? <SessionLedgerFilter, int>{
            SessionLedgerFilter.all: scopeSummary.requests,
            SessionLedgerFilter.changed: scopeSummary.changedCount,
            SessionLedgerFilter.blocked: scopeSummary.blockedCount,
            SessionLedgerFilter.failed: scopeSummary.failedExcludingBlocked,
          }
        : <SessionLedgerFilter, int>{
            for (final candidate in SessionLedgerFilter.values)
              candidate: ordered
                  .where((activity) => ledgerFilterMatches(candidate, activity))
                  .length,
          };
    final visible = ordered
        .where((activity) => ledgerFilterMatches(filter, activity))
        .toList(growable: false);
    if (filter != SessionLedgerFilter.all &&
        canLoadEarlier &&
        !loadingEarlier &&
        visible.length < 12 &&
        _autoLoadPages < 5) {
      _autoLoadPages += 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) onLoadEarlier();
      });
    } else if (filter == SessionLedgerFilter.all) {
      _autoLoadPages = 0;
    }
    final selected = ordered
        .where((activity) => activity.id == selectedId)
        .firstOrNull;
    final opened = ordered
        .where((activity) => activity.id == openedId)
        .firstOrNull;
    _notifyInspectorState(selected != null && opened == null);
    _ensureInspectorDetail(selected);

    if (opened != null) {
      // The full request reuses the request-record view, so everything it
      // offers (content, raw record, routing) is available from a row.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('ledger-back'),
              onPressed: () =>
                  controller.selectCaptureLedgerRequest(selectedId),
              icon: const Icon(Icons.arrow_back, size: 16),
              label: Text(copy('ledger.back')),
            ),
          ),
          Expanded(
            child: EvidenceConversationTimeline(
              key: ValueKey('ledger-exchange-${opened.id}'),
              controller: widget.controller,
              activities: [opened],
              copy: copy,
              exchangeScoped: true,
              showCount: false,
              title: copy.format('exchange.request_at', {
                'time': ledgerClockTime(opened.occurredAt),
              }),
            ),
          ),
        ],
      );
    }

    final currentConversationName =
        controller.selectedCaptureConversation?.conversation.displayName ??
        copy('capture.showing.other');

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _wideLayout;
        final narrowRows = constraints.maxWidth < 1024;
        final compactRows = constraints.maxWidth < 560;
        final list = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _LedgerToolbar(
              copy: copy,
              filter: filter,
              counts: counts,
              partial: canLoadEarlier && !exactCounts,
              wholeSession: widget.showScopePicker && severalConversations
                  ? whole
                  : null,
              conversationName: currentConversationName,
              onScope: controller.selectCaptureLedgerScope,
              onFilter: (next) {
                _autoLoadPages = 0;
                controller.selectCaptureLedgerFilter(next);
              },
            ),
            if (visible.isNotEmpty && !compactRows)
              _LedgerColumnHeader(copy: copy),
            Expanded(
              child: visible.isEmpty
                  ? CenteredMessage(
                      icon: Icons.receipt_long_outlined,
                      title: ordered.isEmpty && waiting != null
                          ? copy('ledger.waiting')
                          : copy(
                              ordered.isEmpty
                                  ? 'ledger.empty'
                                  : 'ledger.empty_filter',
                            ),
                      detail: ordered.isEmpty && waiting != null
                          ? copy.format('ledger.waiting.detail', {
                              'agent': waiting.displayName,
                            })
                          : null,
                    )
                  : ListView.builder(
                      key: const Key('session-ledger-list'),
                      itemCount: visible.length + 1,
                      itemBuilder: (context, index) {
                        if (index == visible.length) {
                          return _LedgerFooter(
                            copy: copy,
                            canLoadEarlier: canLoadEarlier,
                            loading: loadingEarlier,
                            loadedCount: ordered.length,
                            totalCount: scopeSummary?.requests,
                            onLoadEarlier: onLoadEarlier,
                            onLoadAll: () => unawaited(
                              _loadAll(whole: whole, loadMore: onLoadEarlier),
                            ),
                          );
                        }
                        final activity = visible[index];
                        return _LedgerRow(
                          key: ValueKey('ledger-row-${activity.id}'),
                          activity: activity,
                          copy: copy,
                          subtitle: _routeLabel(
                            activity,
                            withConversation: whole && severalConversations,
                          ),
                          selected: activity.id == selectedId,
                          compact: compactRows,
                          wrapResult: narrowRows,
                          finishedRefreshed: finishedRefreshed,
                          onTap: () => controller.selectCaptureLedgerRequest(
                            activity.id == selectedId ? null : activity.id,
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
        if (selected == null) return list;
        final inspector = _LedgerInspector(
          key: ValueKey('ledger-inspector-${selected.id}'),
          activity: selected,
          detail: controller.exchangeDetail(selected.id),
          copy: copy,
          endpoint: widget.controller.activityEndpointLabel(selected),
          account: widget.controller.activityAccountLabel(selected),
          finishedRefreshed: finishedRefreshed,
          onClose: () => controller.selectCaptureLedgerRequest(null),
          onOpen: () => controller.selectCaptureLedgerRequest(
            selected.id,
            openFull: true,
          ),
          onShowInConversation: widget.onReadConversation == null
              ? null
              : () => unawaited(_showInConversation(selected)),
          onCompare: () => unawaited(_compare(selected)),
          onOpenScript: controller.openScriptInLibrary,
          onOpenAccount: () =>
              controller.openAccountInAccounts(selected.accountId),
          onOpenExit: (exitId) => controller.openNetworkExitInExits(exitId),
        );
        if (!wide) return inspector;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: list),
            VerticalDivider(width: 1, color: context.viberColors.divider),
            SizedBox(width: ViberMetrics.sidePanelWidth, child: inspector),
          ],
        );
      },
    );
  }

  String _routeLabel(ActivityRecord activity, {bool withConversation = false}) {
    final endpoint = widget.controller.activityEndpointLabel(activity);
    final account = widget.controller.activityAccountLabel(activity);
    final route = [
      endpoint,
      account,
    ].where((part) => part.isNotEmpty).join(' › ');
    if (!withConversation) return route;
    // Across a whole session, say whose request this was using the picker name.
    final rawName = activity.conversation.displayName?.trim() ?? '';
    final conversation = rawName.isEmpty
        ? widget.copy('capture.showing.other')
        : rawName;
    return [conversation, route].where((part) => part.isNotEmpty).join(' · ');
  }
}

final class _LedgerColumnHeader extends StatelessWidget {
  const _LedgerColumnHeader({required this.copy});
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: context.viberColors.textFaint);
    return Container(
      key: const Key('ledger-column-header'),
      padding: const EdgeInsets.symmetric(
        horizontal: ViberSpacing.lg,
        vertical: ViberSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised.withValues(alpha: 0.45),
        border: Border(
          bottom: BorderSide(color: context.viberColors.dividerSoft),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 68,
            child: Text(copy('ledger.header.time'), style: style),
          ),
          Expanded(
            flex: 5,
            child: Text(copy('ledger.header.request'), style: style),
          ),
          const SizedBox(width: ViberSpacing.lg),
          Expanded(
            flex: 3,
            child: Text(copy('ledger.header.result'), style: style),
          ),
        ],
      ),
    );
  }
}

final class _LedgerToolbar extends StatelessWidget {
  const _LedgerToolbar({
    required this.copy,
    required this.filter,
    required this.counts,
    required this.partial,
    required this.wholeSession,
    required this.conversationName,
    required this.onScope,
    required this.onFilter,
  });

  final AppCopy copy;
  final SessionLedgerFilter filter;
  final Map<SessionLedgerFilter, int> counts;
  final bool partial;

  /// Null when the session has a single conversation or parent Showing picker
  /// owns scope selection.
  final bool? wholeSession;
  final String conversationName;
  final ValueChanged<bool> onScope;
  final ValueChanged<SessionLedgerFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final text = Theme.of(context).textTheme;
    Widget tab(SessionLedgerFilter value, String label, Color? accent) {
      final selected = value == filter;
      final count = counts[value] ?? 0;
      final shown = partial ? '$count+' : '$count';
      final countText = Text(
        shown,
        style: text.bodyMedium?.copyWith(
          color: count > 0 && accent != null ? accent : colors.textMuted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      return Semantics(
        button: true,
        selected: selected,
        label: '$label $shown',
        child: InkWell(
          key: Key('ledger-filter-${value.name}'),
          onTap: () => onFilter(value),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: ViberSpacing.md,
              vertical: ViberSpacing.md,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: selected ? colors.text : Colors.transparent,
                ),
              ),
            ),
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: text.bodyMedium?.copyWith(
                      color: selected ? colors.text : colors.textMuted,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  const SizedBox(width: ViberSpacing.sm),
                  if (partial)
                    Tooltip(
                      message: copy('ledger.partial.tooltip'),
                      child: countText,
                    )
                  else
                    countText,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: ViberSpacing.lg),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.dividerSoft)),
      ),
      child: Wrap(
        spacing: ViberSpacing.lg,
        runSpacing: ViberSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(
            children: [
              tab(SessionLedgerFilter.all, copy('ledger.filter.all'), null),
              tab(
                SessionLedgerFilter.changed,
                copy('ledger.filter.changed'),
                colors.outcomeColor(RequestOutcomeTone.changed),
              ),
              tab(
                SessionLedgerFilter.blocked,
                copy('ledger.filter.blocked'),
                colors.outcomeColor(RequestOutcomeTone.blocked),
              ),
              tab(
                SessionLedgerFilter.failed,
                copy('ledger.filter.failed'),
                colors.outcomeColor(RequestOutcomeTone.failed),
              ),
            ],
          ),
          if (wholeSession != null)
            SizedBox(
              width: 220,
              child: DropdownButtonHideUnderline(
                child: DropdownButton<bool>(
                  key: const Key('ledger-scope'),
                  value: wholeSession,
                  isDense: true,
                  isExpanded: true,
                  style: text.bodyMedium,
                  items: [
                    DropdownMenuItem(
                      value: true,
                      child: Text(
                        copy('capture.showing.all_plain'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: false,
                      child: Text(
                        copy.format('capture.showing.only', {
                          'conversation': conversationName,
                        }),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) onScope(value);
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

final class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    required this.activity,
    required this.copy,
    required this.subtitle,
    required this.selected,
    required this.compact,
    required this.wrapResult,
    required this.finishedRefreshed,
    required this.onTap,
    super.key,
  });

  final ActivityRecord activity;
  final AppCopy copy;
  final String subtitle;
  final bool selected;
  final bool compact;
  final bool wrapResult;
  final bool finishedRefreshed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final text = Theme.of(context).textTheme;
    final preview = activity.requestPreview;
    final title = preview == null
        ? activity.title
        : preview.kind == 'tool_call'
        ? copy.format('ledger.row.tool_result', {
            'tool': '${preview.text}${preview.truncated ? '…' : ''}',
          })
        : '${preview.text}${preview.truncated ? '…' : ''}';
    final result = _LedgerResultLabel(
      activity: activity,
      copy: copy,
      maxLines: wrapResult ? 2 : 1,
      finishedRefreshed: finishedRefreshed,
    );
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ViberSpacing.lg,
            vertical: ViberSpacing.md,
          ),
          decoration: BoxDecoration(
            color: selected ? colors.selection : null,
            border: Border(bottom: BorderSide(color: colors.dividerSoft)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 68,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ledgerClockTime(activity.occurredAt),
                      style: text.bodySmall?.copyWith(
                        color: colors.textMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    // An earlier day's request says which day, under its
                    // time, so yesterday's session can't read as today's.
                    if (ledgerDay(copy, activity.occurredAt) case final day?)
                      Text(
                        day,
                        key: Key('ledger-row-day-${activity.id}'),
                        // A day in another year takes a second line.
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: colors.textFaint,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium,
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    if (compact)
                      Padding(
                        padding: const EdgeInsets.only(top: ViberSpacing.xs),
                        child: result,
                      ),
                  ],
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: ViberSpacing.lg),
                Expanded(
                  flex: 3,
                  child: Align(alignment: Alignment.centerLeft, child: result),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

final class _LedgerResultLabel extends StatelessWidget {
  const _LedgerResultLabel({
    required this.activity,
    required this.copy,
    this.maxLines = 1,
    this.finishedRefreshed = false,
  });

  final ActivityRecord activity;
  final AppCopy copy;
  final int maxLines;
  final bool finishedRefreshed;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final result = ledgerResultOf(activity);
    if (result == LedgerResult.inProgress && finishedRefreshed) {
      return Tooltip(
        message: copy('ledger.result.no_result.tooltip'),
        child: Text(
          copy('ledger.result.no_result'),
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colors.textMuted),
        ),
      );
    }
    final label = ledgerResultText(copy, activity);
    switch (result) {
      case LedgerResult.forwarded:
        return Text(
          label,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyMedium,
        );
      case LedgerResult.inProgress:
      case LedgerResult.canceled:
        return Text(
          label,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colors.textMuted),
        );
      case LedgerResult.changed:
        return _LedgerStatus(
          label: label,
          color: colors.outcomeColor(RequestOutcomeTone.changed),
          maxLines: maxLines,
        );
      case LedgerResult.blocked:
        return _LedgerStatus(
          label: label,
          color: colors.outcomeColor(RequestOutcomeTone.blocked),
          maxLines: maxLines,
        );
      case LedgerResult.scriptFailed:
      case LedgerResult.failed:
        return _LedgerStatus(
          label: label,
          color: colors.outcomeColor(RequestOutcomeTone.failed),
          maxLines: maxLines,
        );
    }
  }
}

/// The one-line audit result of a request, e.g. "Changed · Mask secrets".
String ledgerResultText(AppCopy copy, ActivityRecord activity) {
  String named(String key, Iterable<ScriptOutcome> scripts, [String? detail]) {
    final names = scripts
        .map((script) => script.name ?? script.scriptId)
        .whereType<String>()
        .toSet()
        .toList(growable: false);
    final suffix =
        detail ??
        (names.isEmpty
            ? null
            : names.length == 1
            ? names.single
            : copy.format('ledger.result.scripts', {'count': names.length}));
    return suffix == null ? copy(key) : '${copy(key)} · $suffix';
  }

  switch (ledgerResultOf(activity)) {
    case LedgerResult.blocked:
      final blocking = activity.scripts
          .where((script) => script.blocked)
          .firstOrNull;
      if (blocking == null) return copy('ledger.result.blocked');
      return named('ledger.result.blocked', [blocking], blocking.blockReason);
    case LedgerResult.scriptFailed:
      return named(
        'ledger.result.script_failed',
        activity.scripts.where((script) => script.failed),
      );
    case LedgerResult.changed:
      return named(
        'ledger.result.changed',
        activity.scripts.where((script) => script.changedMessage),
      );
    case LedgerResult.failed:
      final reason = ledgerReasonCodeFor(activity);
      return reason == null
          ? copy('ledger.result.failed')
          : '${copy('ledger.result.failed')} · ${ledgerReasonText(copy, reason)}';
    case LedgerResult.canceled:
      return copy('ledger.result.canceled');
    case LedgerResult.inProgress:
      return copy('ledger.result.in_progress');
    case LedgerResult.forwarded:
      return copy('ledger.result.forwarded');
  }
}

/// A failure reason in words, using the same explanations as the
/// conversation view. An unknown code is shown as it is.
String ledgerReasonText(AppCopy copy, String reasonCode) {
  final title = copy.maybe('exchange.failure.$reasonCode.title');
  if (title == null) return reasonCode;
  return title.endsWith('.') || title.endsWith('。')
      ? title.substring(0, title.length - 1)
      : title;
}

/// The ledger is the one place that shows seconds: requests a few seconds
/// apart have to stay apart.
String ledgerClockTime(DateTime timestamp) =>
    TimeFormat.clock(timestamp, seconds: true);

/// The day of a request that wasn't made today ('Aug 10' / '8月10日'), shown
/// under its time; null for today's.
String? ledgerDay(AppCopy copy, DateTime timestamp) {
  final times = TimeFormat(copy);
  return times.isToday(timestamp) ? null : times.date(timestamp);
}

final class _LedgerFooter extends StatelessWidget {
  const _LedgerFooter({
    required this.copy,
    required this.canLoadEarlier,
    required this.loading,
    required this.loadedCount,
    required this.totalCount,
    required this.onLoadEarlier,
    required this.onLoadAll,
  });

  final AppCopy copy;
  final bool canLoadEarlier;
  final bool loading;
  final int loadedCount;
  final int? totalCount;
  final VoidCallback onLoadEarlier;
  final VoidCallback onLoadAll;

  @override
  Widget build(BuildContext context) {
    if (!canLoadEarlier) return const SizedBox(height: ViberSpacing.xl);
    return Padding(
      padding: const EdgeInsets.all(ViberSpacing.lg),
      child: Align(
        alignment: Alignment.centerLeft,
        child: loading
            ? CompactLoadingMessage(label: copy('common.loading'))
            : Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: ViberSpacing.md,
                runSpacing: ViberSpacing.xs,
                children: [
                  TextButton(
                    key: const Key('ledger-load-earlier'),
                    onPressed: onLoadEarlier,
                    child: Text(copy('ledger.load_earlier')),
                  ),
                  Text(
                    totalCount != null && totalCount! > loadedCount
                        ? copy.format('ledger.partial.numbered', {
                            'loaded': '$loadedCount',
                            'total': '$totalCount',
                          })
                        : copy('ledger.partial'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                  if (totalCount != null && totalCount! > loadedCount)
                    TextButton(
                      key: const Key('ledger-load-all'),
                      onPressed: onLoadAll,
                      child: Text(copy('ledger.partial.load_all')),
                    ),
                ],
              ),
      ),
    );
  }
}

final class _LedgerInspector extends StatelessWidget {
  const _LedgerInspector({
    required this.activity,
    required this.detail,
    required this.copy,
    required this.endpoint,
    required this.account,
    required this.finishedRefreshed,
    required this.onClose,
    required this.onOpen,
    required this.onShowInConversation,
    required this.onCompare,
    required this.onOpenScript,
    required this.onOpenAccount,
    required this.onOpenExit,
    super.key,
  });

  final ActivityRecord activity;
  final ExchangeDetail? detail;
  final AppCopy copy;
  final String endpoint;
  final String account;
  final bool finishedRefreshed;
  final VoidCallback onClose;
  final VoidCallback onOpen;
  final VoidCallback? onShowInConversation;
  final VoidCallback onCompare;
  final ValueChanged<String?> onOpenScript;
  final VoidCallback onOpenAccount;
  final ValueChanged<String?> onOpenExit;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final text = Theme.of(context).textTheme;
    final preview = activity.requestPreview;
    final result = ledgerResultOf(activity);
    final blocking = result == LedgerResult.blocked
        ? activity.scripts.where((script) => script.blocked).firstOrNull
        : null;
    final refinedReason = ledgerReasonCodeFor(
      activity,
      detailProviderStatus: detail?.diagnosis?.providerStatus,
    );
    final isFailure =
        result == LedgerResult.failed || result == LedgerResult.scriptFailed;
    final latestAttempt = detail?.processingTrace.attempts.lastOrNull;
    final exitLabel = latestAttempt == null
        ? null
        : (latestAttempt.proxyId != null && latestAttempt.proxyId!.isNotEmpty
              ? latestAttempt.proxyId!
              : copy('environment.egress.proxy.direct'));
    final durationLabel = _formatAttemptDuration(latestAttempt);

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(
        top: ViberSpacing.xl,
        bottom: ViberSpacing.sm,
      ),
      child: Text(
        title,
        style: text.bodySmall?.copyWith(color: colors.textMuted),
      ),
    );
    Widget step(
      String label,
      String value, {
      Widget? action,
      Color? valueColor,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: ViberSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.bodySmall?.copyWith(color: colors.textMuted)),
          Text(value, style: text.bodyMedium?.copyWith(color: valueColor)),
          if (action != null) ...[
            const SizedBox(height: ViberSpacing.xs),
            action,
          ],
        ],
      ),
    );

    final headingText = result == LedgerResult.inProgress && finishedRefreshed
        ? copy('ledger.result.no_result')
        : ledgerResultText(copy, activity);

    return Container(
      color: colors.panel,
      child: ListView(
        key: const Key('ledger-inspector'),
        padding: const EdgeInsets.all(ViberSpacing.xl),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  headingText,
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: result == LedgerResult.blocked
                        ? colors.outcomeColor(RequestOutcomeTone.blocked)
                        : null,
                  ),
                ),
              ),
              IconButton(
                key: const Key('ledger-inspector-close'),
                tooltip: copy('ledger.detail.close'),
                icon: const Icon(Icons.close, size: 16),
                onPressed: onClose,
              ),
            ],
          ),
          SelectableText(
            '${TimeFormat(copy).compact(activity.occurredAt, seconds: true)}'
            ' · ${activity.id}',
            maxLines: 1,
            style: text.bodySmall?.copyWith(color: colors.textMuted),
          ),
          if (preview != null) ...[
            const SizedBox(height: ViberSpacing.md),
            Text(
              '${preview.text}${preview.truncated ? '…' : ''}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: text.bodyMedium?.copyWith(color: colors.textMuted),
            ),
          ],
          const SizedBox(height: ViberSpacing.lg),
          Wrap(
            spacing: ViberSpacing.sm,
            runSpacing: ViberSpacing.sm,
            children: [
              FilledButton(
                key: const Key('ledger-inspector-open'),
                onPressed: onOpen,
                child: Text(copy('ledger.open_exchange')),
              ),
              if (onShowInConversation != null)
                OutlinedButton(
                  key: const Key('ledger-inspector-show-conversation'),
                  onPressed: onShowInConversation,
                  child: Text(copy('ledger.detail.show_in_conversation')),
                ),
            ],
          ),
          section(copy('ledger.detail.scripts')),
          if (activity.scripts.isEmpty)
            Text(copy('ledger.detail.no_scripts'), style: text.bodyMedium)
          else ...[
            for (final script in activity.scripts)
              _LedgerScriptOutcome(script: script, copy: copy),
            if (activity.scripts.any((script) => script.changed > 0))
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const Key('ledger-inspector-compare'),
                  onPressed: onCompare,
                  icon: const Icon(Icons.difference_outlined, size: 15),
                  label: Text(copy('ledger.detail.compare')),
                ),
              ),
          ],
          section(copy('ledger.detail.path')),
          step(copy('ledger.detail.agent'), activity.sourceName),
          if (endpoint.isNotEmpty)
            step(copy('ledger.detail.service'), endpoint),
          if (account.isNotEmpty) step(copy('ledger.detail.account'), account),
          if (exitLabel != null)
            step(copy('ledger.detail.leaves_through'), exitLabel),
          if (result == LedgerResult.blocked) ...[
            _blockedSummary(context, blocking, text, colors),
          ] else if (isFailure && refinedReason != null) ...[
            step(
              copy('ledger.detail.reason'),
              ledgerReasonText(copy, refinedReason),
              valueColor: colors.outcomeColor(RequestOutcomeTone.failed),
            ),
            step(
              copy('ledger.detail.what_to_do'),
              copy.maybe('exchange.failure.$refinedReason.action') ??
                  copy('exchange.failure.default.action'),
              action: _failureActionLink(refinedReason, latestAttempt?.proxyId),
            ),
            Padding(
              padding: const EdgeInsets.only(top: ViberSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      '${copy('ledger.detail.error_code')}: ${activity.reasonCode}',
                      key: const Key('ledger-inspector-error-code'),
                      style: monoStyle.copyWith(
                        fontSize: 11,
                        color: colors.textFaint,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: copy('common.copy'),
                    icon: const Icon(Icons.copy, size: 14),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Clipboard.setData(
                      ClipboardData(text: activity.reasonCode ?? ''),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (activity.status == 'succeeded') ...[
            step(
              copy('ledger.header.result'),
              durationLabel == null
                  ? copy('ledger.detail.reply_succeeded')
                  : copy.format('ledger.detail.reply_succeeded_duration', {
                      'duration': durationLabel,
                    }),
            ),
          ],
        ],
      ),
    );
  }

  Widget _blockedSummary(
    BuildContext context,
    ScriptOutcome? blocking,
    TextTheme text,
    ViberColors colors,
  ) {
    final scriptName =
        blocking?.name ?? blocking?.scriptId ?? copy('ledger.detail.script');
    final stageSentence = blocking != null && !blocking.isRequestStage
        ? copy.format('ledger.blocked.response_stage', {
            'agent': activity.sourceName,
          })
        : endpoint.isNotEmpty
        ? copy.format('ledger.blocked.request_stage', {
            'service': endpoint,
            'agent': activity.sourceName,
          })
        : copy.format('ledger.blocked.request_stage_no_service', {
            'agent': activity.sourceName,
          });
    return Padding(
      padding: const EdgeInsets.only(bottom: ViberSpacing.md),
      child: Column(
        key: const Key('ledger-inspector-blocked'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            copy.format('ledger.blocked.by', {'script': scriptName}),
            style: text.bodyMedium?.copyWith(
              color: colors.outcomeColor(RequestOutcomeTone.blocked),
              fontWeight: FontWeight.w600,
            ),
          ),
          if (blocking?.blockReason case final reason?
              when reason.isNotEmpty) ...[
            const SizedBox(height: ViberSpacing.xs),
            Text(
              copy.format('ledger.blocked.reason', {'reason': reason}),
              style: text.bodyMedium,
            ),
          ],
          const SizedBox(height: ViberSpacing.xs),
          Text(
            stageSentence,
            style: text.bodySmall?.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: ViberSpacing.xs),
          TextButton(
            key: const Key('ledger-inspector-open-script'),
            onPressed: () => onOpenScript(blocking?.scriptId),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
            ),
            child: Text(copy('ledger.blocked.open_script')),
          ),
        ],
      ),
    );
  }

  Widget? _failureActionLink(String refinedReason, String? proxyId) {
    if (refinedReason == 'message_transform_failed') {
      final failedScript = activity.scripts
          .where((script) => script.failed)
          .firstOrNull;
      return TextButton(
        onPressed: () => onOpenScript(failedScript?.scriptId),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
        ),
        child: Text(copy('ledger.blocked.open_script')),
      );
    }
    if (refinedReason.startsWith('provider_status_rejected') ||
        refinedReason == 'provider_credential_unavailable') {
      return TextButton(
        onPressed: onOpenAccount,
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
        ),
        child: Text(copy('ledger.detail.open_account')),
      );
    }
    if (refinedReason.startsWith('provider_transport')) {
      return TextButton(
        onPressed: () => onOpenExit(proxyId),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
        ),
        child: Text(copy('ledger.detail.open_exit')),
      );
    }
    return null;
  }

  String? _formatAttemptDuration(EgressAttemptRecord? attempt) {
    final completedAt = attempt?.completedAt;
    if (attempt == null || completedAt == null) return null;
    final ms = completedAt.difference(attempt.startedAt).inMilliseconds;
    if (ms <= 0) return null;
    if (ms < 1000) return '$ms ms';
    return '${(ms / 1000).toStringAsFixed(1)} s';
  }
}

final class _LedgerScriptOutcome extends StatelessWidget {
  const _LedgerScriptOutcome({required this.script, required this.copy});

  final ScriptOutcome script;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final text = Theme.of(context).textTheme;
    final name = script.name ?? script.scriptId ?? copy('ledger.detail.script');
    final revision = script.revision == null
        ? ''
        : ' · ${copy.format('common.revision.short', {'revision': script.revision!})}';
    final stage = copy(
      script.isRequestStage
          ? 'ledger.detail.stage.request'
          : 'ledger.detail.stage.response',
    );
    final color = script.blocked
        ? colors.danger
        : script.failed
        ? colors.warning
        : script.changedMessage
        ? colors.route
        : colors.textMuted;
    final facts = <String>[
      copy('ledger.outcome.${script.outcome}'),
      if (script.blockReason != null) script.blockReason!,
      if (script.changedMessage && script.headersChanged)
        copy('ledger.detail.headers'),
      if (script.changedMessage && script.bodyChanged)
        copy('ledger.detail.body'),
      if (script.bytesBefore != script.bytesAfter)
        copy.format('ledger.detail.bytes', {
          'before': script.bytesBefore,
          'after': script.bytesAfter,
        }),
      if (script.applications > 1)
        copy.format('ledger.detail.applications', {
          'changed': script.changed,
          'count': script.applications,
        }),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: ViberSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: ViberSpacing.md),
            child: Icon(Icons.circle, size: 6, color: color),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$name$revision · $stage', style: text.bodyMedium),
                Text(
                  facts.join(' · '),
                  style: text.bodySmall?.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A status dot and label that truncates instead of overflowing its column.
final class _LedgerStatus extends StatelessWidget {
  const _LedgerStatus({
    required this.label,
    required this.color,
    this.maxLines = 1,
  });

  final String label;
  final Color color;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      container: true,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Icon(Icons.circle, size: 6, color: color),
            ),
            const SizedBox(width: ViberSpacing.xs),
            Flexible(
              child: Text(
                label,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
