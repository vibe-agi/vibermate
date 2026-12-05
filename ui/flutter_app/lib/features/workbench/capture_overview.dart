import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'usage_dashboard_view.dart';
import 'session_ledger.dart';
import 'workbench_controller.dart';
import 'native_tool_reader.dart';

/// Request evidence and optional usage have independent retention. Both use the
/// same explicit launch/session scope, but their totals are never conflated.
final class CaptureRequestOverview extends StatefulWidget {
  const CaptureRequestOverview({
    required this.controller,
    required this.copy,
    required this.withoutBodies,
    required this.onShowRecords,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool withoutBodies;
  final VoidCallback onShowRecords;

  @override
  State<CaptureRequestOverview> createState() => _CaptureRequestOverviewState();
}

final class _CaptureRequestOverviewState extends State<CaptureRequestOverview>
    with WidgetsBindingObserver {
  Timer? _poller;
  ActivitySummaryScope? _scope;
  ExchangeSummary? _requests;
  RuntimeUsageReport? _usage;
  bool _loading = false;
  bool _failed = false;
  bool _usageFailed = false;
  int _generation = 0;
  int _refreshRevision = 0;
  int? _credentialRevision;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshRevision = widget.controller.captureOverviewRefresh;
    unawaited(_load(forceUsage: true));
    _poller = Timer.periodic(const Duration(seconds: 15), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) {
        // Quiet polls refresh request counts; usage is expensive and only
        // needed while the Capture is still producing observations.
        unawaited(_load());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_load(forceUsage: true));
    }
  }

  @override
  void didUpdateWidget(covariant CaptureRequestOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_credentialRevision !=
            widget
                .controller
                .selectedCapture
                ?.manualCapture
                ?.credentialRevision ||
        _scope != widget.controller.captureSummaryScope ||
        _refreshRevision != widget.controller.captureOverviewRefresh) {
      _refreshRevision = widget.controller.captureOverviewRefresh;
      unawaited(_load(forceUsage: true));
    }
  }

  @override
  void dispose() {
    _poller?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load({bool forceUsage = false}) async {
    final scope = widget.controller.captureSummaryScope;
    final credentialRevision =
        widget.controller.selectedCapture?.manualCapture?.credentialRevision;
    if (scope == null ||
        (_loading &&
            scope == _scope &&
            credentialRevision == _credentialRevision)) {
      return;
    }
    final generation = ++_generation;
    final scopeChanged =
        scope != _scope || credentialRevision != _credentialRevision;
    _credentialRevision = credentialRevision;
    setState(() {
      if (scopeChanged) {
        _requests = null;
        _usage = null;
      }
      _scope = scope;
      _loading = true;
      _failed = false;
      if (forceUsage || scopeChanged) _usageFailed = false;
    });
    try {
      final requests = await widget.controller.loadActivitySummary(scope);
      if (!mounted || generation != _generation) return;
      setState(() => _requests = requests);
      final captureRunning = widget.controller.selectedCapture?.running == true;
      final needUsage =
          forceUsage ||
          scopeChanged ||
          _usage == null ||
          _usageFailed ||
          captureRunning;
      if (!needUsage) return;
      try {
        final usage = await widget.controller.loadCaptureUsage(
          scope,
          requests.generatedAt,
        );
        if (!mounted || generation != _generation) return;
        setState(() => _usage = usage);
      } on Object {
        if (mounted && generation == _generation) {
          setState(() => _usageFailed = true);
        }
      }
    } on Object {
      if (mounted && generation == _generation) setState(() => _failed = true);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final summary = _requests;
    final usage = _usage;
    final session = _scope?.sessionId.isNotEmpty == true;
    final sessionAvailable =
        widget
            .controller
            .selectedCaptureConversation
            ?.conversation
            .clientIdentity !=
        null;
    final hasNativeActivity =
        !widget.withoutBodies &&
        (widget.controller.nativeOperations.isNotEmpty ||
            widget.controller.nativeOperationsError != null);
    final countingHelpParts = <String>[
      copy('capture.summary.request_basis'),
      if (usage != null)
        copy.format('capture.summary.coverage', {
          'count': usageIntegerLabel(usage.total!.agentApiCalls),
          'days': '${usage.collection.retentionDays}',
        }),
      if (usage?.collection.collectingSince case final since?)
        copy.format('usage.collection.since', {
          'time': _time(copy, since),
          'days': '${usage!.collection.retentionDays}',
        }),
    ];
    final failureEntries = [
      if (summary != null)
        for (final entry in summary.failures.entries)
          if (entry.key != 'message_transform_blocked') entry,
    ];
    return SingleChildScrollView(
      key: const Key('capture-request-overview'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (!widget.controller.captureLedgerWholeSession && !session)
                    Text(
                      copy('capture.summary.whole_session_note'),
                      key: const Key('capture-summary-whole-session-note'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.viberColors.textMuted,
                      ),
                    ),
                  if (sessionAvailable)
                    TextButton(
                      key: const Key('capture-summary-scope'),
                      onPressed: () => widget.controller
                          .selectCaptureSummarySession(!session),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      child: Text(
                        copy(
                          session
                              ? 'capture.summary.this_launch_only'
                              : 'capture.summary.include_earlier_launches',
                        ),
                      ),
                    ),
                  ContextHelpButton(
                    key: const Key('capture-summary-how-counted'),
                    title: copy('capture.summary.how_counted'),
                    message: countingHelpParts.join('\n\n'),
                    copy: copy,
                  ),
                ],
              ),
              IconButton(
                key: const Key('capture-summary-refresh'),
                tooltip: copy('status.refresh'),
                onPressed: _loading
                    ? null
                    : () => unawaited(_load(forceUsage: true)),
                icon: _loading
                    ? const CompactProgressIndicator()
                    : const Icon(Icons.refresh, size: 18),
              ),
            ],
          ),
          if (widget.withoutBodies) ...[
            const SizedBox(height: 6),
            Text(
              copy('capture.summary.hint'),
              style: TextStyle(color: context.viberColors.textFaint),
            ),
          ],
          if (_failed)
            InlineNotice(
              message: copy('capture.summary.load_failed'),
              error: true,
            ),
          if (summary == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: _loading
                  ? CompactLoadingMessage(label: copy('common.loading'))
                  : TextButton(
                      onPressed: () => unawaited(_load(forceUsage: true)),
                      child: Text(copy('common.retry')),
                    ),
            )
          else ...[
            const SizedBox(height: 16),
            _RequestStatus(
              summary: summary,
              usage: usage,
              copy: copy,
              onOpenFailed: () => widget.controller.openCaptureRequestsFiltered(
                SessionLedgerFilter.failed,
              ),
              onOpenBlocked: () => widget.controller
                  .openCaptureRequestsFiltered(SessionLedgerFilter.blocked),
            ),
            const SizedBox(height: 24),
            Text(
              copy('capture.summary.collected_usage'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_usageFailed)
              InlineNotice(message: copy('usage.refresh.failed'), error: true),
            if (usage == null)
              Text(
                copy(
                  _loading
                      ? 'usage.loading'
                      : 'capture.summary.usage_unavailable',
                ),
              )
            else ...[
              Text(
                copy.format('usage.generated', {
                  'time': _time(copy, usage.generatedAt),
                }),
                key: const Key('capture-usage-updated'),
                style: TextStyle(
                  color: context.viberColors.textFaint,
                  fontSize: 12,
                ),
              ),
              if (!usage.collection.enabled)
                InlineNotice(message: copy('usage.collection.disabled')),
              const SizedBox(height: 12),
              _CollectedUsage(report: usage, copy: copy),
              UsagePricingNote(report: usage, copy: copy),
              const SizedBox(height: 12),
              UsageGroupTable(
                key: ValueKey(_scope),
                report: usage,
                copy: copy,
                modelsOnly: true,
                showRefresh: false,
                loadPage: widget.controller.loadUsagePage,
                onRefresh: () => unawaited(_load(forceUsage: true)),
              ),
            ],
            const SizedBox(height: 24),
            Text(
              copy('capture.summary.failure_types'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (summary.failedExcludingBlocked == 0 && failureEntries.isEmpty)
              Text(copy('capture.summary.no_failures')),
            for (final failure in failureEntries)
              InkWell(
                key: Key('capture-summary-failure-${failure.key}'),
                onTap: () => widget.controller.openCaptureRequestsFiltered(
                  SessionLedgerFilter.failed,
                ),
                borderRadius: ViberMetrics.controlRadius,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 4,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 16,
                        color: context.viberColors.outcomeColor(
                          RequestOutcomeTone.failed,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Tooltip(
                          message: failure.key,
                          child: Text(
                            failure.key.isEmpty
                                ? copy('usage.unknown')
                                : ledgerReasonText(copy, failure.key),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        usageIntegerLabel(failure.value),
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (summary.otherFailures > 0)
              Text(
                copy.format('capture.summary.other_failures', {
                  'count': usageIntegerLabel(summary.otherFailures),
                }),
              ),
            if (!widget.withoutBodies) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: widget.onShowRecords,
                  icon: const Icon(Icons.list_alt, size: 16),
                  label: Text(copy('capture.summary.selected_records')),
                ),
              ),
            ],
          ],
          if (hasNativeActivity) ...[
            const SizedBox(height: 24),
            NativeToolReader(controller: widget.controller, copy: copy),
          ],
        ],
      ),
    );
  }
}

/// In local time, matching the status lines on Usage and Settings.
String _time(AppCopy copy, DateTime value) => TimeFormat(copy).compact(value);

final class _RequestStatus extends StatelessWidget {
  const _RequestStatus({
    required this.summary,
    required this.usage,
    required this.copy,
    required this.onOpenFailed,
    required this.onOpenBlocked,
  });
  final ExchangeSummary summary;
  final RuntimeUsageReport? usage;
  final AppCopy copy;
  final VoidCallback onOpenFailed;
  final VoidCallback onOpenBlocked;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final blockedCount = summary.blockedCount;
    final failedCount = summary.failedExcludingBlocked;
    final completed = summary.requests - summary.pending;
    final states = [
      (
        'succeeded',
        copy('activity.status.succeeded'),
        summary.succeeded,
        colors.outcomeColor(RequestOutcomeTone.succeeded, forChart: true),
        null as VoidCallback?,
      ),
      if (blockedCount > 0)
        (
          'blocked',
          copy('capture.summary.blocked'),
          blockedCount,
          colors.outcomeColor(RequestOutcomeTone.blocked),
          onOpenBlocked,
        ),
      (
        'failed',
        copy('activity.status.failed'),
        failedCount,
        colors.outcomeColor(RequestOutcomeTone.failed),
        failedCount > 0 ? onOpenFailed : null,
      ),
      (
        'canceled',
        copy('activity.status.canceled'),
        summary.canceled,
        colors.textMuted,
        null as VoidCallback?,
      ),
      (
        'pending',
        copy('activity.status.pending'),
        summary.pending,
        colors.outcomeColor(RequestOutcomeTone.inProgress),
        null as VoidCallback?,
      ),
    ];
    final costLabel = usage?.total == null
        ? null
        : usageCostLabel(usage!.total!.cost);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              copy.format('capture.summary.calls', {
                'count': usageIntegerLabel(summary.requests),
              }),
              key: const Key('capture-summary-total'),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              copy.format('capture.summary.success_rate', {
                'rate': completed == 0
                    ? '—'
                    : '${(summary.succeeded * 100 / completed).toStringAsFixed(1)}%',
              }),
              style: TextStyle(color: colors.textMuted),
            ),
            if (costLabel != null)
              Text(
                costLabel,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (summary.captureObservation case final observation?)
          Text(
            copy.format('capture.summary.authorization_observed', {
              'first': observation.firstObservedAt == null
                  ? copy('capture.summary.unknown_time')
                  : _time(copy, observation.firstObservedAt!),
              'last': observation.lastObservedAt == null
                  ? copy('capture.summary.unknown_time')
                  : _time(copy, observation.lastObservedAt!),
            }),
            key: const Key('capture-authorization-observation'),
          ),
        if (summary.firstObservedAt case final first?)
          Text(
            copy.format('capture.summary.observed_range', {
              'from': _time(copy, first),
              'until': _time(copy, summary.lastObservedAt!),
            }),
            style: TextStyle(color: colors.textFaint, fontSize: 12),
          ),
        const SizedBox(height: 12),
        if (summary.requests > 0)
          ExcludeSemantics(
            child: SizedBox(
              height: 6,
              child: Row(
                children: [
                  for (final (_, _, count, color, _) in states)
                    if (count > 0)
                      Expanded(
                        flex: count,
                        child: ColoredBox(
                          color: color,
                          child: const SizedBox.expand(),
                        ),
                      ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 680
                ? states.length.clamp(2, 5)
                : 2;
            final width = (constraints.maxWidth - 12 * (columns - 1)) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final (key, label, count, color, onTap) in states)
                  SizedBox(
                    width: width,
                    child: InkWell(
                      onTap: onTap,
                      borderRadius: ViberMetrics.controlRadius,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Icon(Icons.circle, size: 7, color: color),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                label,
                                style: onTap == null
                                    ? null
                                    : TextStyle(
                                        color: color,
                                        decoration: TextDecoration.underline,
                                      ),
                              ),
                            ),
                            Text(
                              usageIntegerLabel(count),
                              key: Key('capture-summary-$key'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        Text(
          copy.format('capture.summary.updated', {
            'time': _time(copy, summary.generatedAt),
          }),
          style: TextStyle(color: colors.textFaint, fontSize: 12),
        ),
      ],
    );
  }
}

final class _CollectedUsage extends StatelessWidget {
  const _CollectedUsage({required this.report, required this.copy});
  final RuntimeUsageReport report;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 820 ? 4 : 2;
      final width = (constraints.maxWidth - 16 * (columns - 1)) / columns;
      final total = report.total!;
      return Wrap(
        spacing: 16,
        runSpacing: 12,
        children: [
          for (final (key, tokens) in [
            ('usage.metric.input', total.tokens.inputUncached),
            ('usage.cache_read', total.tokens.cacheRead),
            ('usage.metric.output', total.tokens.output),
          ])
            SizedBox(
              width: width,
              child: UsageStat(
                label: copy(key),
                value: tokens.observed
                    ? '${tokens.complete ? '' : '≥ '}${usageIntegerLabel(tokens.tokens)}'
                    : '—',
                detail: copy('usage.metric.protocol_declared'),
              ),
            ),
          SizedBox(
            width: width,
            child: UsageStat(
              label: copy('usage.cost.title'),
              value: usageCostLabel(total.cost),
              detail: copy.format('usage.cost.coverage', {
                'known': '${total.cost.completeCalls}',
                'total': '${total.agentApiCalls}',
              }),
            ),
          ),
        ],
      );
    },
  );
}
