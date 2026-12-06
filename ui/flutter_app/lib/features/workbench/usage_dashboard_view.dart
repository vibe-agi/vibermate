import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/material.dart';

import '../../core/api/control_api.dart' show ControlProblem;
import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'workbench_controller.dart';

enum _UsageChartMetric { requests, tokens, cost }

typedef UsagePageLoader =
    Future<RuntimeUsageReport> Function(RuntimeUsageQuery query);

final class UsageDashboardView extends StatelessWidget {
  const UsageDashboardView({
    required this.controller,
    required this.copy,
    super.key,
  });
  final WorkbenchController controller;
  final AppCopy copy;
  @override
  Widget build(BuildContext context) => _UsageDashboard(
    copy: copy,
    report: controller.runtimeUsage,
    loading: controller.usageLoading,
    error: controller.usageError,
    timeZoneFallback: controller.usageTimeZoneFallback,
    onRefresh: () => unawaited(controller.refreshUsage()),
    rangeDays: controller.usageRangeDays,
    onRangeChanged: (days) => unawaited(controller.setUsageRange(days)),
    loadPage: controller.loadUsagePage,
    controller: controller,
  );
}

/// The server owns personal visibility; the presentation is shared.
final class PersonalUsageDashboard extends StatelessWidget {
  const PersonalUsageDashboard({
    required this.report,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.copy,
    required this.loadPage,
    this.rangeDays = 7,
    this.onRangeChanged,
    this.timeZoneFallback = false,
    super.key,
  });
  final RuntimeUsageReport? report;
  final bool loading;
  final String? error;
  final VoidCallback onRefresh;
  final AppCopy copy;
  final UsagePageLoader loadPage;
  final int rangeDays;
  final ValueChanged<int>? onRangeChanged;
  final bool timeZoneFallback;
  @override
  Widget build(BuildContext context) => _UsageDashboard(
    copy: copy,
    report: report,
    loading: loading,
    error: error,
    timeZoneFallback: timeZoneFallback,
    onRefresh: onRefresh,
    rangeDays: rangeDays,
    onRangeChanged: onRangeChanged,
    loadPage: loadPage,
  );
}

final class _UsageDashboard extends StatefulWidget {
  const _UsageDashboard({
    required this.copy,
    required this.report,
    required this.loading,
    required this.error,
    required this.timeZoneFallback,
    required this.onRefresh,
    required this.rangeDays,
    required this.onRangeChanged,
    required this.loadPage,
    this.controller,
  });
  final AppCopy copy;
  final RuntimeUsageReport? report;
  final bool loading;
  final String? error;
  final bool timeZoneFallback;
  final VoidCallback onRefresh;
  final int rangeDays;
  final ValueChanged<int>? onRangeChanged;
  final UsagePageLoader loadPage;
  final WorkbenchController? controller;
  @override
  State<_UsageDashboard> createState() => _UsageDashboardState();
}

final class _UsageDashboardState extends State<_UsageDashboard> {
  _UsageChartMetric _chartMetric = _UsageChartMetric.requests;
  String _tableSortBy = 'calls';
  bool _calendarExpanded = true;

  void _selectChartMetric(_UsageChartMetric value) {
    if (value == _chartMetric) return;
    setState(() {
      _chartMetric = value;
      // Default breakdown order follows the Cost chart when selected.
      _tableSortBy = value == _UsageChartMetric.cost ? 'cost' : 'calls';
    });
  }

  void _selectTableSort(String value) {
    if (value == _tableSortBy) return;
    setState(() => _tableSortBy = value);
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final copy = widget.copy;
    final controller = widget.controller;
    final isRangeSwitching =
        report != null &&
        widget.loading &&
        _periodDates(report.period).length != widget.rangeDays;
    final emptyReport =
        report != null &&
        report.days.isEmpty &&
        (report.total?.agentApiCalls ?? 0) == 0;
    final neverUsed =
        controller != null && (controller.data?.captures.isEmpty ?? true);

    final refreshButton = IconButton(
      key: const Key('usage-refresh'),
      tooltip: copy('usage.refresh.hint'),
      onPressed: widget.loading ? null : widget.onRefresh,
      constraints: const BoxConstraints.tightFor(
        width: ViberMetrics.controlHeight,
        height: ViberMetrics.controlHeight,
      ),
      padding: EdgeInsets.zero,
      icon: widget.loading
          ? const CompactProgressIndicator()
          : const Icon(Icons.refresh, size: 16),
    );

    final headingTrailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (controller != null && report != null) ...[
          OutlinedButton.icon(
            key: const Key('usage-collection-settings'),
            onPressed: controller.runtimeUserMutating
                ? null
                : () => unawaited(
                    _editUsageCollection(context, controller, copy),
                  ),
            icon: const Icon(Icons.manage_history_outlined, size: 15),
            label: Text(copy('usage.collection.settings')),
          ),
          const SizedBox(width: ViberSpacing.sm),
        ],
        refreshButton,
      ],
    );

    return Column(
      key: Key(
        controller == null ? 'personal-usage-dashboard' : 'usage-dashboard',
      ),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeading(
          title: copy(
            controller == null ? 'usage.personal.title' : 'usage.title',
          ),
          help: copy(
            controller == null ? 'usage.personal.subtitle' : 'usage.subtitle',
          ),
          copy: copy,
          trailing: headingTrailing,
        ),
        const Divider(height: 1),
        Expanded(
          child: report == null
              ? widget.loading
                    ? Center(
                        child: CompactLoadingMessage(
                          label: copy('usage.loading'),
                        ),
                      )
                    : _UsageUnavailable(
                        copy: copy,
                        detail: widget.error,
                        onRetry: widget.onRefresh,
                      )
              : SingleChildScrollView(
                  key: Key(
                    controller == null
                        ? 'personal-usage-scroll'
                        : 'usage-dashboard-scroll',
                  ),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.onRangeChanged != null) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: SegmentedButton<int>(
                            key: const Key('usage-range'),
                            showSelectedIcon: false,
                            segments: [
                              for (final days in [7, 30, 90, 365])
                                ButtonSegment(
                                  value: days,
                                  label: Text(
                                    copy.format('usage.range', {
                                      'days': '$days',
                                    }),
                                  ),
                                ),
                            ],
                            selected: {widget.rangeDays},
                            onSelectionChanged: (values) =>
                                widget.onRangeChanged!(values.single),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      SizedBox(
                        height: 2,
                        child: isRangeSwitching
                            ? const LinearProgressIndicator()
                            : null,
                      ),
                      if (isRangeSwitching) const SizedBox(height: 6),
                      if (!report.collection.enabled) ...[
                        InlineNotice(
                          key: const Key('usage-collection-off-notice'),
                          tone: InlineNoticeTone.info,
                          message: copy('usage.collection.off_notice'),
                          actionLabel: controller == null
                              ? null
                              : copy('usage.collection.turn_on'),
                          onAction: controller == null
                              ? null
                              : () => unawaited(
                                  controller.setUsageCollection(
                                    enabled: true,
                                    retentionDays:
                                        report.collection.retentionDays,
                                  ),
                                ),
                          actionEnabled:
                              controller != null &&
                              !controller.runtimeUserMutating &&
                              !widget.loading,
                        ),
                        const SizedBox(height: 8),
                      ],
                      _UsageStatusLine(
                        report: report,
                        copy: copy,
                        timeZoneFallback: widget.timeZoneFallback,
                      ),
                      if (widget.error != null) ...[
                        const SizedBox(height: 8),
                        InlineNotice(
                          message: copy('usage.refresh.failed'),
                          error: true,
                        ),
                      ],
                      const SizedBox(height: 18),
                      IgnorePointer(
                        ignoring: isRangeSwitching,
                        child: Opacity(
                          opacity: isRangeSwitching ? 0.5 : 1.0,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              UsageHeadlineStats(
                                report: report,
                                copy: copy,
                                muted: emptyReport,
                              ),
                              const SizedBox(height: 26),
                              if (emptyReport)
                                _UsageEmptyState(
                                  copy: copy,
                                  neverUsed: neverUsed,
                                  rangeDays: widget.rangeDays,
                                  onRangeChanged: widget.onRangeChanged,
                                  controller: controller,
                                )
                              else ...[
                                _UsageTrend(
                                  report: report,
                                  copy: copy,
                                  metric: _chartMetric,
                                  onMetricChanged: _selectChartMetric,
                                  calendarExpanded: _calendarExpanded,
                                  onToggleCalendar: () => setState(
                                    () =>
                                        _calendarExpanded = !_calendarExpanded,
                                  ),
                                ),
                                const SizedBox(height: 28),
                                UsageGroupTable(
                                  report: report,
                                  copy: copy,
                                  loadPage: widget.loadPage,
                                  onRefresh: widget.onRefresh,
                                  sortBy: _tableSortBy,
                                  onSortChanged: _selectTableSort,
                                ),
                              ],
                              const SizedBox(height: 8),
                              UsagePricingNote(report: report, copy: copy),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

final class _UsageEmptyState extends StatelessWidget {
  const _UsageEmptyState({
    required this.copy,
    required this.neverUsed,
    required this.rangeDays,
    required this.onRangeChanged,
    required this.controller,
  });

  final AppCopy copy;
  final bool neverUsed;
  final int rangeDays;
  final ValueChanged<int>? onRangeChanged;
  final WorkbenchController? controller;

  int? get _nextRange => switch (rangeDays) {
    7 => 30,
    30 => 90,
    90 => 365,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    if (neverUsed && controller != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: CenteredMessage(
          key: const Key('usage-empty-state'),
          icon: Icons.query_stats_outlined,
          title: copy('usage.empty.never_title'),
          detail: copy('usage.empty.never_body'),
          action: FilledButton(
            key: const Key('usage-empty-connect'),
            onPressed: controller!.showSetupGuide,
            child: Text(copy('usage.empty.connect_agents')),
          ),
        ),
      );
    }
    final nextRange = _nextRange;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: CenteredMessage(
        key: const Key('usage-empty-state'),
        icon: Icons.query_stats_outlined,
        title: copy.format('usage.empty.range_title', {'days': '$rangeDays'}),
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (nextRange != null && onRangeChanged != null)
              FilledButton(
                key: const Key('usage-empty-show-longer'),
                onPressed: () => onRangeChanged!(nextRange),
                child: Text(
                  copy.format('usage.empty.show_range', {'days': '$nextRange'}),
                ),
              ),
            if (controller != null)
              OutlinedButton(
                key: const Key('usage-empty-go-sessions'),
                onPressed: () =>
                    controller!.selectSection(WorkbenchSection.captures),
                child: Text(copy('usage.empty.go_sessions')),
              ),
          ],
        ),
      ),
    );
  }
}

final class _UsageUnavailable extends StatelessWidget {
  const _UsageUnavailable({
    required this.copy,
    required this.detail,
    required this.onRetry,
  });

  final AppCopy copy;
  final String? detail;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.all(ViberSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.query_stats_outlined,
              size: 30,
              color: context.viberColors.textMuted,
            ),
            const SizedBox(height: ViberSpacing.md),
            Text(
              copy('usage.unavailable'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (detail != null) ...[
              const SizedBox(height: ViberSpacing.sm),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
            const SizedBox(height: ViberSpacing.md),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 15),
              label: Text(copy('common.retry')),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _editUsageCollection(
  BuildContext context,
  WorkbenchController controller,
  AppCopy copy,
) async {
  final policy = controller.runtimeUsage!.collection;
  var enabled = policy.enabled;
  var days = policy.retentionDays;
  final today = controller.usageTodayCivilDate();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final shortening = days < policy.retentionDays;
        final cutoffDate = _civilDay(
          copy,
          today.subtract(Duration(days: days)),
        );
        return AlertDialog(
          insetPadding: ViberDialogInsets.inset,
          titlePadding: ViberDialogInsets.title,
          contentPadding: ViberDialogInsets.content,
          actionsPadding: ViberDialogInsets.actions,
          constraints: const BoxConstraints(
            maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
          ),
          title: ViberDialogHeader(
            title: copy('usage.collection.settings'),
            copy: copy,
          ),
          content: SizedBox(
            width: ViberMetrics.dialogStandardWidth,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(copy('usage.collection.explanation')),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(child: Text(copy('usage.collection.enable'))),
                      Semantics(
                        label: copy('usage.collection.enable'),
                        child: CompactSwitch(
                          switchKey: const Key('usage-collection-enabled'),
                          value: enabled,
                          onChanged: (value) => setState(() => enabled = value),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  CompactLabeledControl(
                    label: copy('usage.collection.keep_for'),
                    child: CompactSelectField<int>(
                      key: const Key('usage-retention'),
                      initialValue: days,
                      isExpanded: true,
                      items: [
                        for (final value in ({
                          7,
                          30,
                          90,
                          365,
                          days,
                        }.toList()..sort()))
                          DropdownMenuItem(
                            value: value,
                            child: Text(
                              copy.format('usage.range', {'days': '$value'}),
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => days = value);
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    copy('usage.collection.retention_hint'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                  if (shortening) ...[
                    const SizedBox(height: 12),
                    InlineNotice(
                      key: const Key('usage-retention-cutoff-notice'),
                      message: copy.format('usage.collection.shorter_cutoff', {
                        'date': cutoffDate,
                      }),
                      error: true,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(copy('common.cancel')),
            ),
            FilledButton(
              key: const Key('usage-collection-save'),
              style: shortening ? dangerFilledButtonStyle(context) : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                copy(
                  shortening
                      ? 'usage.collection.delete_and_save'
                      : 'common.save',
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (confirmed == true) {
    await controller.setUsageCollection(enabled: enabled, retentionDays: days);
  }
}

final class _UsageTrend extends StatelessWidget {
  const _UsageTrend({
    required this.report,
    required this.copy,
    required this.metric,
    required this.onMetricChanged,
    required this.calendarExpanded,
    required this.onToggleCalendar,
  });

  final RuntimeUsageReport report;
  final AppCopy copy;
  final _UsageChartMetric metric;
  final ValueChanged<_UsageChartMetric> onMetricChanged;
  final bool calendarExpanded;
  final VoidCallback onToggleCalendar;

  @override
  Widget build(BuildContext context) {
    final dates = _periodDates(report.period);
    final monthly = dates.length > 90;
    final headingKey = switch (metric) {
      _UsageChartMetric.requests =>
        monthly ? 'usage.trend.monthly' : 'usage.trend',
      _UsageChartMetric.tokens =>
        monthly ? 'usage.tokens.monthly' : 'usage.tokens.daily',
      _UsageChartMetric.cost =>
        monthly ? 'usage.cost.monthly' : 'usage.cost.daily',
    };
    final retentionShorter = dates.length > report.collection.retentionDays;
    return LayoutBuilder(
      builder: (context, constraints) {
        final showCalendar = monthly && constraints.maxWidth >= 640;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: ViberSpacing.md,
              runSpacing: ViberSpacing.sm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  copy(headingKey),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SegmentedButton<_UsageChartMetric>(
                  key: const Key('usage-trend-metric'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: _UsageChartMetric.requests,
                      label: Text(copy('usage.trend.requests')),
                    ),
                    ButtonSegment(
                      value: _UsageChartMetric.tokens,
                      label: Text(copy('usage.activity.metric.tokens')),
                    ),
                    ButtonSegment(
                      value: _UsageChartMetric.cost,
                      label: Text(copy('usage.cost.short')),
                    ),
                  ],
                  selected: {metric},
                  onSelectionChanged: (values) =>
                      onMetricChanged(values.single),
                ),
              ],
            ),
            if (metric == _UsageChartMetric.tokens) ...[
              const SizedBox(height: 4),
              Text(
                copy('usage.tokens.all_caption'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
            if (retentionShorter) ...[
              const SizedBox(height: 6),
              Text(
                copy.format('usage.band.retention_note', {
                  'days': '${report.collection.retentionDays}',
                }),
                key: const Key('usage-retention-note'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
            const SizedBox(height: 12),
            _UsageDailyBars(report: report, copy: copy, metric: metric),
            if (showCalendar) ...[
              const SizedBox(height: 22),
              _DailyCalendarSection(
                report: report,
                copy: copy,
                metric: metric,
                expanded: calendarExpanded,
                onToggle: onToggleCalendar,
              ),
            ],
          ],
        );
      },
    );
  }
}

enum _BucketAvailability { collected, notCollected, expired }

final class _UsageChartPoint {
  _UsageChartPoint(this.key, this.firstDate, this.lastDate);
  final String key;
  final DateTime firstDate;
  DateTime lastDate;
  int calls = 0;
  int failed = 0;
  int tokens = 0;
  bool tokensComplete = true;
  RuntimeCostEstimate cost = const RuntimeCostEstimate();
  _BucketAvailability availability = _BucketAvailability.collected;
}

final class _UsageDailyBars extends StatelessWidget {
  const _UsageDailyBars({
    required this.report,
    required this.copy,
    required this.metric,
  });

  final RuntimeUsageReport report;
  final AppCopy copy;
  final _UsageChartMetric metric;

  int _pointValue(_UsageChartPoint point) => switch (metric) {
    _UsageChartMetric.requests => point.calls,
    _UsageChartMetric.tokens => point.tokens,
    _UsageChartMetric.cost => point.cost.nanoUsd,
  };

  String _formatPeak(int peak, int costDigits) => switch (metric) {
    _UsageChartMetric.requests => _integer(peak),
    _UsageChartMetric.tokens => _integer(peak),
    _UsageChartMetric.cost => formatUsageCost(
      RuntimeCostEstimate(nanoUsd: peak, pricedCalls: 1),
      digits: costDigits,
    ),
  };

  String _formatBarValue(_UsageChartPoint point, int costDigits) =>
      switch (metric) {
        _UsageChartMetric.requests => _integer(point.calls),
        _UsageChartMetric.tokens =>
          '${point.tokensComplete ? '' : '≥ '}${_integer(point.tokens)}',
        _UsageChartMetric.cost => formatUsageCost(
          point.cost,
          digits: costDigits,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final dates = _periodDates(report.period);
    final monthly = dates.length > 90;
    final colors = context.viberColors;
    final collectionCutoff = _collectingSinceCivilDate(
      report.collection,
      report.period.timeZone,
    );
    final retentionCutoff = _retentionCutoffCivilDate(
      report.period,
      report.collection.retentionDays,
    );
    String bucketKey(DateTime date) {
      final iso = _civilDate(date);
      return monthly ? iso.substring(0, 7) : iso;
    }

    final byKey = <String, _UsageChartPoint>{};
    for (final date in dates) {
      final key = bucketKey(date);
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = _UsageChartPoint(key, date, date);
      } else {
        existing.lastDate = date;
      }
    }
    for (final day in report.days) {
      final date = _parseCivilDate(day.date);
      final point = byKey[bucketKey(date)];
      if (point == null) continue;
      point.calls += day.agentApiCalls;
      point.failed += day.failed;
      point.tokens += _dayTokens(day);
      if (!_dayTokensComplete(day)) point.tokensComplete = false;
      point.cost = point.cost.add(day.cost);
    }
    final points = byKey.values.toList(growable: false);
    for (final point in points) {
      if (point.calls > 0) {
        point.availability = _BucketAvailability.collected;
      } else if (retentionCutoff != null &&
          point.lastDate.isBefore(retentionCutoff)) {
        point.availability = _BucketAvailability.expired;
      } else if (collectionCutoff != null &&
          point.lastDate.isBefore(collectionCutoff)) {
        point.availability = _BucketAvailability.notCollected;
      } else {
        point.availability = _BucketAvailability.collected;
      }
    }

    if (report.days.isEmpty ||
        (metric == _UsageChartMetric.cost &&
            _reportCost(report).pricedCalls == 0)) {
      return Container(
        key: const Key('usage-daily-trend'),
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text(
          copy(
            report.days.isEmpty ? 'usage.empty.window' : 'usage.cost.no_priced',
          ),
          style: TextStyle(color: colors.textMuted),
        ),
      );
    }

    final peak = points.fold<int>(
      1,
      (value, point) => math.max(value, _pointValue(point)),
    );
    final costDigits = usageCostDigits([
      _reportCost(report),
      for (final point in points) point.cost,
    ]);

    // Identify contiguous stretches of expired or notCollected empty buckets.
    final bands = <({int start, int end, _BucketAvailability kind})>[];
    var i = 0;
    while (i < points.length) {
      final kind = points[i].availability;
      if (kind == _BucketAvailability.collected) {
        i++;
        continue;
      }
      var end = i;
      while (end + 1 < points.length && points[end + 1].availability == kind) {
        end++;
      }
      bands.add((start: i, end: end, kind: kind));
      i = end + 1;
    }

    const barMaxHeight = 96.0;
    const valueRowHeight = 18.0;
    const axisRowHeight = 18.0;

    return Container(
      key: const Key('usage-daily-trend'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final totalWidth = constraints.maxWidth;
              final slotWidth = points.isEmpty
                  ? totalWidth
                  : totalWidth / points.length;
              final showBarValues = points.length <= 13 && slotWidth >= 36;
              final plotTop = showBarValues ? valueRowHeight + 4.0 : 4.0;
              final totalHeight = plotTop + barMaxHeight + 6.0 + axisRowHeight;

              return SizedBox(
                height: totalHeight,
                child: Stack(
                  children: [
                    // Continuous neutral bands for uncollected / expired stretches.
                    for (final band in bands)
                      Builder(
                        builder: (context) {
                          final left = band.start * slotWidth;
                          final width = (band.end - band.start + 1) * slotWidth;
                          final bandLabel =
                              band.kind == _BucketAvailability.expired
                              ? copy.format('usage.band.deleted_after', {
                                  'days': '${report.collection.retentionDays}',
                                })
                              : copy('usage.band.not_collected');
                          return Positioned(
                            left: left,
                            top: plotTop,
                            width: width,
                            height: barMaxHeight,
                            child: Container(
                              key: Key(
                                'usage-band-${band.kind.name}-${band.start}',
                              ),
                              decoration: BoxDecoration(
                                color: colors.dividerSoft.withValues(
                                  alpha: 0.55,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                              padding: const EdgeInsets.fromLTRB(6, 4, 4, 4),
                              alignment: Alignment.topLeft,
                              child: width >= 80
                                  ? Text(
                                      bandLabel,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(color: colors.textMuted),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          );
                        },
                      ),
                    // Top peak gridline + peak value label.
                    Positioned(
                      left: 0,
                      right: 0,
                      top: plotTop,
                      child: Divider(height: 1, color: colors.dividerSoft),
                    ),
                    Positioned(
                      right: 0,
                      top: math.max(0, plotTop - 14),
                      child: IgnorePointer(
                        child: Text(
                          _formatPeak(peak, costDigits),
                          key: const Key('usage-chart-peak'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: colors.textFaint,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                    ),
                    // Baseline.
                    Positioned(
                      left: 0,
                      right: 0,
                      top: plotTop + barMaxHeight,
                      child: Divider(height: 1, color: colors.dividerSoft),
                    ),
                    // Interactive bar columns.
                    Positioned.fill(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var index = 0; index < points.length; index++)
                            Expanded(
                              child: Builder(
                                builder: (context) {
                                  final point = points[index];
                                  final value = _pointValue(point);
                                  final dateLabel = monthly
                                      ? _monthTickLabel(
                                          copy,
                                          point.key,
                                          includeYear: true,
                                        )
                                      : point.key;
                                  final tooltip = _bucketTooltip(
                                    point: point,
                                    dateLabel: dateLabel,
                                    costDigits: costDigits,
                                  );
                                  final barHeight = value == 0
                                      ? 0.0
                                      : math.max(
                                          3.0,
                                          barMaxHeight * value / peak,
                                        );
                                  return Tooltip(
                                    message: tooltip,
                                    child: Semantics(
                                      label: tooltip,
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: points.length > 30
                                              ? 1
                                              : 3,
                                        ),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.end,
                                          children: [
                                            if (showBarValues)
                                              SizedBox(
                                                height: valueRowHeight,
                                                child: Center(
                                                  child: value == 0
                                                      ? const SizedBox.shrink()
                                                      : Text(
                                                          _formatBarValue(
                                                            point,
                                                            costDigits,
                                                          ),
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: Theme.of(context)
                                                              .textTheme
                                                              .labelSmall
                                                              ?.copyWith(
                                                                color: colors
                                                                    .textMuted,
                                                                fontFeatures:
                                                                    const [
                                                                      FontFeature.tabularFigures(),
                                                                    ],
                                                              ),
                                                        ),
                                                ),
                                              ),
                                            const SizedBox(height: 4),
                                            SizedBox(
                                              height: barMaxHeight,
                                              child: Align(
                                                alignment:
                                                    Alignment.bottomCenter,
                                                child: value > 0
                                                    ? Container(
                                                        height: barHeight,
                                                        constraints:
                                                            const BoxConstraints(
                                                              maxWidth: 44,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: colors.route
                                                              .withValues(
                                                                alpha: 0.72,
                                                              ),
                                                          borderRadius:
                                                              const BorderRadius.vertical(
                                                                top:
                                                                    Radius.circular(
                                                                      2.5,
                                                                    ),
                                                              ),
                                                        ),
                                                        child:
                                                            metric ==
                                                                    _UsageChartMetric
                                                                        .requests &&
                                                                point.failed > 0
                                                            ? Align(
                                                                alignment:
                                                                    Alignment
                                                                        .topCenter,
                                                                child: FractionallySizedBox(
                                                                  heightFactor:
                                                                      (point.failed /
                                                                              point.calls)
                                                                          .clamp(
                                                                            0.0,
                                                                            1.0,
                                                                          ),
                                                                  child: Container(
                                                                    decoration: BoxDecoration(
                                                                      color: Theme.of(
                                                                        context,
                                                                      ).colorScheme.error,
                                                                      borderRadius:
                                                                          const BorderRadius.vertical(
                                                                            top: Radius.circular(
                                                                              2.5,
                                                                            ),
                                                                          ),
                                                                    ),
                                                                  ),
                                                                ),
                                                              )
                                                            : null,
                                                      )
                                                    : point.availability ==
                                                          _BucketAvailability
                                                              .collected
                                                    ? Container(
                                                        height: 1,
                                                        constraints:
                                                            const BoxConstraints(
                                                              maxWidth: 44,
                                                            ),
                                                        color:
                                                            colors.dividerSoft,
                                                      )
                                                    : const SizedBox.shrink(),
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            SizedBox(
                                              height: axisRowHeight,
                                              child: points.length <= 13
                                                  ? FittedBox(
                                                      fit: BoxFit.scaleDown,
                                                      child: Text(
                                                        monthly
                                                            ? _monthTickLabel(
                                                                copy,
                                                                point.key,
                                                                includeYear:
                                                                    index ==
                                                                        0 ||
                                                                    point.key
                                                                        .endsWith(
                                                                          '-01',
                                                                        ),
                                                              )
                                                            : _civilDay(
                                                                copy,
                                                                point.firstDate,
                                                              ),
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .labelSmall
                                                            ?.copyWith(
                                                              color: colors
                                                                  .textMuted,
                                                            ),
                                                        maxLines: 1,
                                                      ),
                                                    )
                                                  : null,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          if (points.length > 13 && dates.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _civilDay(copy, dates.first),
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: colors.textMuted),
                ),
                Text(
                  _civilDay(copy, dates.last),
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          if (metric == _UsageChartMetric.requests) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                _LegendSwatch(
                  color: colors.route.withValues(alpha: 0.72),
                  label: copy('usage.trend.requests'),
                ),
                const SizedBox(width: ViberSpacing.md),
                _LegendSwatch(
                  color: Theme.of(context).colorScheme.error,
                  label: copy('usage.failed'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _bucketTooltip({
    required _UsageChartPoint point,
    required String dateLabel,
    required int costDigits,
  }) {
    if (point.calls == 0) {
      return switch (point.availability) {
        _BucketAvailability.expired => copy.format(
          'usage.calendar.tooltip.expired',
          {'date': dateLabel, 'days': '${report.collection.retentionDays}'},
        ),
        _BucketAvailability.notCollected => copy.format(
          'usage.calendar.tooltip.uncollected',
          {'date': dateLabel},
        ),
        _BucketAvailability.collected =>
          '$dateLabel · ${copy('usage.empty.window')}',
      };
    }
    return switch (metric) {
      _UsageChartMetric.requests => copy.format('usage.bar.tooltip.requests', {
        'date': dateLabel,
        'count': usageIntegerLabel(point.calls),
        'failed': usageIntegerLabel(point.failed),
      }),
      _UsageChartMetric.tokens =>
        '$dateLabel · ${point.tokensComplete ? '' : '≥ '}${usageIntegerLabel(point.tokens)} ${copy('usage.activity.metric.tokens')}',
      _UsageChartMetric.cost =>
        '$dateLabel · ${formatUsageCost(point.cost, digits: costDigits)} USD · ${_costCoverage(point.cost, copy)}',
    };
  }
}

final class _LegendSwatch extends StatelessWidget {
  const _LegendSwatch({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 5),
      Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: context.viberColors.textMuted),
      ),
    ],
  );
}

final class _DailyCalendarSection extends StatelessWidget {
  const _DailyCalendarSection({
    required this.report,
    required this.copy,
    required this.metric,
    required this.expanded,
    required this.onToggle,
  });

  final RuntimeUsageReport report;
  final AppCopy copy;
  final _UsageChartMetric metric;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return Column(
      key: const Key('usage-team-heatmap'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                copy('usage.per_day'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const Key('usage-calendar-toggle'),
              tooltip: copy(
                expanded ? 'usage.calendar.hide' : 'usage.calendar.show',
              ),
              onPressed: onToggle,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              padding: EdgeInsets.zero,
              icon: Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
        if (expanded) ...[
          Text(
            copy('usage.activity.team.detail'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: 10),
          _CalendarHeatmap(
            report: report,
            metric: metric,
            copy: copy,
            keyPrefix: 'usage-team-day',
          ),
        ],
      ],
    );
  }
}

final class _CalendarHeatmap extends StatefulWidget {
  const _CalendarHeatmap({
    required this.report,
    required this.metric,
    required this.copy,
    required this.keyPrefix,
  });

  final RuntimeUsageReport report;
  final _UsageChartMetric metric;
  final AppCopy copy;
  final String keyPrefix;

  @override
  State<_CalendarHeatmap> createState() => _CalendarHeatmapState();
}

final class _CalendarHeatmapState extends State<_CalendarHeatmap> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final period = widget.report.period;
    final days = widget.report.days;
    final metric = widget.metric;
    final copy = widget.copy;
    final keyPrefix = widget.keyPrefix;
    final dates = _periodDates(period);
    const gap = 3.0;
    const weekdayAxisWidth = 24.0;
    const monthAxisHeight = 16.0;
    final byDate = {for (final day in days) day.date: day};
    final collectionCutoff = _collectingSinceCivilDate(
      widget.report.collection,
      period.timeZone,
    );
    final retentionCutoff = _retentionCutoffCivilDate(
      period,
      widget.report.collection.retentionDays,
    );
    final leading = dates.isEmpty ? 0 : dates.first.weekday - DateTime.monday;
    final cells = leading + dates.length;
    final weekCount = math.max(1, (cells + 6) ~/ 7);
    final maxValue = math.max(
      1,
      days.fold<int>(
        0,
        (value, day) => math.max(value, _dayMetricValue(day, metric)),
      ),
    );
    final costDigits = usageCostDigits([
      _reportCost(widget.report),
      for (final day in days) day.cost,
    ]);

    _BucketAvailability availabilityFor(DateTime date, RuntimeDayUsage? day) {
      if (day != null) return _BucketAvailability.collected;
      if (retentionCutoff != null && date.isBefore(retentionCutoff)) {
        return _BucketAvailability.expired;
      }
      if (collectionCutoff != null && date.isBefore(collectionCutoff)) {
        return _BucketAvailability.notCollected;
      }
      return _BucketAvailability.collected;
    }

    final hasUncollected = dates.any(
      (date) =>
          availabilityFor(date, byDate[_civilDate(date)]) !=
          _BucketAvailability.collected,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableGridWidth = math.max(
          120.0,
          constraints.maxWidth - weekdayAxisWidth,
        );
        final cellSize =
            ((availableGridWidth - (weekCount - 1) * gap) / weekCount).clamp(
              11.0,
              18.0,
            );
        final gridWidth = weekCount * cellSize + (weekCount - 1) * gap;
        final overflows = gridWidth > availableGridWidth + 0.5;

        final monthStartEntries = dates.indexed
            .where((entry) => entry.$2.day == 1)
            .toList(growable: false);
        final monthMarkers = [
          for (var i = 0; i < monthStartEntries.length; i++)
            () {
              final entry = monthStartEntries[i];
              final date = entry.$2;
              final week = (leading + entry.$1) ~/ 7;
              final ym =
                  '${date.year}-${date.month.toString().padLeft(2, '0')}';
              return (
                date: date,
                left: week * (cellSize + gap),
                label: _monthTickLabel(
                  copy,
                  ym,
                  includeYear: i == 0 || date.month == 1,
                ),
              );
            }(),
        ];

        final dayGrid = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var week = 0; week < weekCount; week += 1) ...[
              Column(
                children: [
                  for (var weekday = 0; weekday < 7; weekday += 1) ...[
                    Builder(
                      builder: (context) {
                        final dateIndex = week * 7 + weekday - leading;
                        if (dateIndex < 0 || dateIndex >= dates.length) {
                          return SizedBox(width: cellSize, height: cellSize);
                        }
                        final date = dates[dateIndex];
                        final label = _civilDate(date);
                        final day = byDate[label];
                        return _HeatCell(
                          key: Key('$keyPrefix-$label'),
                          date: label,
                          day: day,
                          availability: availabilityFor(date, day),
                          retentionDays: widget.report.collection.retentionDays,
                          metric: metric,
                          maximum: maxValue,
                          costDigits: costDigits,
                          copy: copy,
                          size: cellSize,
                        );
                      },
                    ),
                    if (weekday != 6) const SizedBox(height: gap),
                  ],
                ],
              ),
              if (week != weekCount - 1) const SizedBox(width: gap),
            ],
          ],
        );

        final grid = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: gridWidth,
              height: monthAxisHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final marker in monthMarkers)
                    Positioned(
                      key: Key(
                        '$keyPrefix-month-${marker.date.year}-'
                        '${marker.date.month.toString().padLeft(2, '0')}',
                      ),
                      left: marker.left,
                      child: Semantics(
                        label:
                            '${marker.date.year}-'
                            '${marker.date.month.toString().padLeft(2, '0')}',
                        child: Text(
                          marker.label,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                fontSize: ViberType.micro,
                                color: context.viberColors.textFaint,
                              ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: ViberSpacing.xxs),
            dayGrid,
          ],
        );

        final scrollArea = Scrollbar(
          controller: _scrollController,
          thumbVisibility: overflows,
          child: SingleChildScrollView(
            key: Key('$keyPrefix-scroll'),
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            reverse: overflows,
            padding: EdgeInsets.only(bottom: overflows ? 12 : 0),
            child: grid,
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: weekdayAxisWidth,
                  child: Column(
                    children: [
                      const SizedBox(
                        height: monthAxisHeight + ViberSpacing.xxs,
                      ),
                      for (var weekday = 0; weekday < 7; weekday += 1) ...[
                        SizedBox(
                          height: cellSize,
                          child: weekday == 0 || weekday == 2 || weekday == 4
                              ? Text(
                                  copy('usage.activity.weekday.${weekday + 1}'),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        fontSize: ViberType.micro,
                                        color: context.viberColors.textFaint,
                                      ),
                                )
                              : null,
                        ),
                        if (weekday != 6) const SizedBox(height: gap),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: overflows
                      ? Stack(
                          children: [
                            scrollArea,
                            Positioned(
                              left: 0,
                              top: monthAxisHeight + ViberSpacing.xxs,
                              bottom: 12,
                              child: IgnorePointer(
                                child: Container(
                                  width: 48,
                                  alignment: Alignment.centerLeft,
                                  padding: const EdgeInsets.only(left: 2),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        context.viberColors.panel.withValues(
                                          alpha: 0.92,
                                        ),
                                        context.viberColors.panel.withValues(
                                          alpha: 0.0,
                                        ),
                                      ],
                                    ),
                                  ),
                                  child: Text(
                                    copy('usage.calendar.earlier'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          fontSize: ViberType.micro,
                                          color: context.viberColors.textFaint,
                                        ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      : scrollArea,
                ),
              ],
            ),
            const SizedBox(height: ViberSpacing.sm),
            _HeatmapLegend(
              metric: metric,
              copy: copy,
              showUncollected: hasUncollected,
            ),
          ],
        );
      },
    );
  }
}

final class _HeatCell extends StatelessWidget {
  const _HeatCell({
    required this.date,
    required this.day,
    required this.availability,
    required this.retentionDays,
    required this.metric,
    required this.maximum,
    required this.costDigits,
    required this.copy,
    required this.size,
    super.key,
  });

  final String date;
  final RuntimeDayUsage? day;
  final _BucketAvailability availability;
  final int retentionDays;
  final _UsageChartMetric metric;
  final int maximum;
  final int costDigits;
  final AppCopy copy;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final label = _dayEvidenceLabel(
      day: day,
      date: date,
      availability: availability,
      retentionDays: retentionDays,
      metric: metric,
      costDigits: costDigits,
      copy: copy,
    );
    if (day == null && availability != _BucketAvailability.collected) {
      return Tooltip(
        message: label,
        child: Semantics(
          label: label,
          child: CustomPaint(
            size: Size.square(size),
            painter: _DashedCellPainter(color: colors.divider),
          ),
        ),
      );
    }
    final value = day == null ? 0 : _dayMetricValue(day!, metric);
    final incomplete = day != null && !_dayMetricComplete(day!, metric);
    final level = value == 0
        ? 0
        : math.max(1, math.min(4, (value * 4 / maximum).ceil()));
    final color = level == 0
        ? colors.panelRaised
        : Color.alphaBlend(
            colors.route.withValues(alpha: 0.16 + level * 0.16),
            colors.panel,
          );
    final borderColor = day != null && day!.failed > 0
        ? colors.danger
        : incomplete
        ? colors.warning
        : colors.dividerSoft;
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: borderColor, width: incomplete ? 1.2 : 1),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

final class _DashedCellPainter extends CustomPainter {
  const _DashedCellPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rect = Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1);
    const dash = 2.5;
    const gap = 2.0;
    void drawDashedLine(Offset a, Offset b) {
      final total = (b - a).distance;
      if (total <= 0) return;
      final dir = (b - a) / total;
      var distance = 0.0;
      while (distance < total) {
        final end = math.min(distance + dash, total);
        canvas.drawLine(a + dir * distance, a + dir * end, paint);
        distance += dash + gap;
      }
    }

    drawDashedLine(rect.topLeft, rect.topRight);
    drawDashedLine(rect.topRight, rect.bottomRight);
    drawDashedLine(rect.bottomRight, rect.bottomLeft);
    drawDashedLine(rect.bottomLeft, rect.topLeft);
  }

  @override
  bool shouldRepaint(_DashedCellPainter oldDelegate) =>
      oldDelegate.color != color;
}

final class _HeatmapLegend extends StatelessWidget {
  const _HeatmapLegend({
    required this.metric,
    required this.copy,
    required this.showUncollected,
  });

  final _UsageChartMetric metric;
  final AppCopy copy;
  final bool showUncollected;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final style = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: colors.textFaint);
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: ViberSpacing.md,
      runSpacing: ViberSpacing.xs,
      children: [
        if (showUncollected)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size.square(10),
                painter: _DashedCellPainter(color: colors.divider),
              ),
              const SizedBox(width: ViberSpacing.xs),
              Text(copy('usage.calendar.not_collected'), style: style),
            ],
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(copy('usage.activity.legend.less'), style: style),
            const SizedBox(width: ViberSpacing.xs),
            for (var level = 0; level <= 4; level += 1) ...[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: level == 0
                      ? colors.panelRaised
                      : Color.alphaBlend(
                          colors.route.withValues(alpha: 0.16 + level * 0.16),
                          colors.panel,
                        ),
                  border: Border.all(color: colors.dividerSoft),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              if (level != 4) const SizedBox(width: 3),
            ],
            const SizedBox(width: ViberSpacing.xs),
            Text(copy('usage.activity.legend.more'), style: style),
          ],
        ),
        if (metric == _UsageChartMetric.tokens)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  border: Border.all(color: colors.warning, width: 1.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: ViberSpacing.xs),
              Text(copy('usage.activity.legend.partial'), style: style),
            ],
          ),
      ],
    );
  }
}

final class UsageGroupTable extends StatefulWidget {
  const UsageGroupTable({
    required this.report,
    required this.copy,
    required this.loadPage,
    required this.onRefresh,
    this.modelsOnly = false,
    this.showRefresh = true,
    this.sortBy,
    this.onSortChanged,
    super.key,
  });
  final RuntimeUsageReport report;
  final AppCopy copy;
  final UsagePageLoader loadPage;
  final VoidCallback onRefresh;
  final bool modelsOnly;
  final bool showRefresh;
  final String? sortBy;
  final ValueChanged<String>? onSortChanged;
  @override
  State<UsageGroupTable> createState() => _UsageGroupTableState();
}

final class _UsageGroupTableState extends State<UsageGroupTable> {
  static const _chipOrder = [
    'project',
    'client',
    'profile',
    'account',
    'model',
    'caller',
    'source',
  ];

  static const _labels = {
    'client': 'clients',
    'profile': 'profiles',
    'account': 'accounts',
    'model': 'models',
    'source': 'sources',
    'caller': 'callers',
    'project': 'projects',
  };

  final _horizontalScroll = ScrollController();
  final _rowsScroll = ScrollController();
  final List<RuntimeUsageGroup> _trail = [];
  final List<String> _cursors = [''];
  String _groupBy = 'project';
  bool _byBranch = false;
  late String _sortBy;
  bool _loading = true;
  bool _updatesPending = false;
  bool _snapshotExpired = false;
  String? _error;
  _UsageTarget? _failedTarget;
  bool _failedRefresh = false;
  double? _heldLoadingHeight;
  RuntimeUsageReport? _page;
  RuntimeUsageGroup? _subtotal;
  late String _snapshot;
  int _generation = 0;

  bool get _pagingBlocked => _loading || _updatesPending || _snapshotExpired;

  _UsageTarget get _committed => _UsageTarget(
    groupBy: _groupBy,
    byBranch: _byBranch,
    sortBy: _sortBy,
    trail: List.of(_trail),
    cursors: List.of(_cursors),
  );

  @override
  void initState() {
    super.initState();
    _snapshot = widget.report.snapshot;
    _sortBy = widget.sortBy ?? 'calls';
    if (widget.modelsOnly) _groupBy = 'model';
    unawaited(_load(_committed));
  }

  @override
  void dispose() {
    _horizontalScroll.dispose();
    _rowsScroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant UsageGroupTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    final period = widget.report.period;
    final previous = oldWidget.report.period;
    final externalSort = widget.sortBy;
    final sortChangedExternally =
        externalSort != null &&
        externalSort != oldWidget.sortBy &&
        externalSort != _sortBy;
    if (period.from != previous.from ||
        period.until != previous.until ||
        period.timeZone != previous.timeZone ||
        !mapEquals(widget.report.filters, oldWidget.report.filters)) {
      _trail.clear();
      _cursors
        ..clear()
        ..add('');
      if (sortChangedExternally) _sortBy = externalSort;
      _page = null;
      _refresh();
    } else if (sortChangedExternally) {
      _navigate(_trail.length, sortBy: externalSort);
    } else if (widget.report.snapshot != oldWidget.report.snapshot) {
      if (_page?.snapshot == widget.report.snapshot) {
        _updatesPending = false;
      } else if (_trail.isEmpty && _cursors.length == 1 && !_loading) {
        unawaited(_load(_committed, snapshot: widget.report.snapshot));
      } else {
        _updatesPending = true;
      }
    }
  }

  void _refresh() {
    unawaited(_load(_committed, refreshPage: true));
  }

  double _contentTableHeight(RuntimeUsageReport page, {required bool scrolls}) {
    const headerHeight = 36.0;
    const rowHeight = 52.0;
    final rowCount = page.groups.length + (_subtotal == null ? 0 : 1);
    final raw = headerHeight + rowCount * rowHeight + (scrolls ? 12.0 : 0.0);
    return math.min(480.0, raw);
  }

  Future<void> _load(
    _UsageTarget target, {
    RuntimeUsageGroup? knownSubtotal,
    String? snapshot,
    bool renewable = true,
    bool refreshPage = false,
  }) async {
    final generation = ++_generation;
    void begin() {
      if (_page != null) {
        _heldLoadingHeight = _contentTableHeight(_page!, scrolls: false);
      }
      _loading = true;
      _error = null;
      _failedTarget = null;
    }

    if (_page == null && generation == 1) {
      begin();
    } else {
      setState(begin);
    }
    final period = widget.report.period;
    final rootSnapshot = widget.report.snapshot;
    final requestedSnapshot = snapshot ?? _snapshot;
    final filters = target.filters(widget.report.filters);
    final dimension = target.dimensions[target.trail.length];
    final cursor = target.cursors.last;
    RuntimeUsageQuery query({
      bool summary = false,
      required String snapshot,
      String? pageCursor,
    }) => RuntimeUsageQuery(
      from: period.from,
      until: period.until,
      timeZone: period.timeZone,
      groupBy: summary ? '' : dimension,
      sortBy: summary || target.sortBy == 'calls' ? '' : target.sortBy,
      filters: filters,
      snapshot: snapshot,
      cursor: summary ? '' : pageCursor ?? cursor,
    );
    final renewals = renewable && (refreshPage || cursor.isEmpty) ? 2 : 0;
    for (var attempt = 0; attempt <= renewals; attempt++) {
      try {
        RuntimeUsageReport page;
        RuntimeUsageGroup? subtotal;
        var cursors = target.cursors;
        if (refreshPage) {
          final summary = await widget.loadPage(
            query(summary: true, snapshot: ''),
          );
          if (!mounted || generation != _generation) return;
          subtotal = summary.total;
          cursors = [''];
          page = await widget.loadPage(
            query(snapshot: summary.snapshot, pageCursor: ''),
          );
          while (cursors.length < target.cursors.length &&
              page.nextCursor.isNotEmpty) {
            if (!mounted || generation != _generation) return;
            cursors.add(page.nextCursor);
            page = await widget.loadPage(
              query(snapshot: summary.snapshot, pageCursor: cursors.last),
            );
          }
        } else if (attempt == 0) {
          subtotal =
              knownSubtotal ??
              (target.trail.isEmpty && requestedSnapshot == rootSnapshot
                  ? widget.report.total
                  : null);
          final results = await Future.wait([
            widget.loadPage(query(snapshot: requestedSnapshot)),
            if (subtotal == null)
              widget.loadPage(
                query(summary: true, snapshot: requestedSnapshot),
              ),
          ]);
          page = results.first;
          subtotal ??= results.last.total;
        } else {
          final summary = await widget.loadPage(
            query(summary: true, snapshot: ''),
          );
          if (!mounted || generation != _generation) return;
          page = await widget.loadPage(query(snapshot: summary.snapshot));
          subtotal = summary.total;
        }
        if (!mounted || generation != _generation) return;
        final pageChanged =
            _cursors.last != target.cursors.last ||
            !listEquals(_trail, target.trail) ||
            _groupBy != target.groupBy ||
            _byBranch != target.byBranch ||
            _sortBy != target.sortBy;
        setState(() {
          _groupBy = target.groupBy;
          _byBranch = target.byBranch;
          _sortBy = target.sortBy;
          _trail
            ..clear()
            ..addAll(target.trail);
          _cursors
            ..clear()
            ..addAll(cursors);
          _page = page;
          _snapshot = page.snapshot;
          _subtotal = subtotal;
          _heldLoadingHeight = null;
          _loading = false;
          _snapshotExpired = false;
          _updatesPending =
              widget.report.snapshot != rootSnapshot &&
              widget.report.snapshot != page.snapshot;
        });
        if (pageChanged && _rowsScroll.hasClients) _rowsScroll.jumpTo(0);
        return;
      } on Object catch (error) {
        if (!mounted || generation != _generation) return;
        final expired =
            error is ControlProblem &&
            error.reasonCode == 'usage_snapshot_changed';
        if (expired && attempt < renewals) continue;
        setState(() {
          _loading = false;
          _heldLoadingHeight = null;
          if (expired) {
            _snapshotExpired = true;
          } else {
            _error = 'usage.page.failed';
            _failedTarget = target;
            _failedRefresh = refreshPage;
          }
        });
        return;
      }
    }
  }

  void _navigate(
    int depth, {
    RuntimeUsageGroup? child,
    String? groupBy,
    bool? byBranch,
    String? sortBy,
  }) {
    final regrouped =
        (groupBy != null && groupBy != _groupBy) ||
        (byBranch != null && byBranch != _byBranch);
    final trail = regrouped ? <RuntimeUsageGroup>[] : _trail.sublist(0, depth);
    if (child != null) trail.add(child);
    final nextSort = sortBy ?? _sortBy;
    if (sortBy != null && sortBy != _sortBy) {
      widget.onSortChanged?.call(sortBy);
    }
    unawaited(
      _load(
        _UsageTarget(
          groupBy: groupBy ?? _groupBy,
          byBranch: byBranch ?? _byBranch,
          sortBy: nextSort,
          trail: trail,
          cursors: const [''],
        ),
        knownSubtotal: regrouped || sortBy != null ? _subtotal : child,
        snapshot: _page?.snapshot ?? _snapshot,
      ),
    );
  }

  void _turnPage(List<String> cursors) {
    unawaited(
      _load(
        _UsageTarget(
          groupBy: _groupBy,
          byBranch: _byBranch,
          sortBy: _sortBy,
          trail: List.of(_trail),
          cursors: cursors,
        ),
        knownSubtotal: _subtotal,
        renewable: false,
      ),
    );
  }

  String _dimensionLabel(String dimension) {
    if (dimension == 'client') return widget.copy('environment.path.agent');
    if (dimension == 'branch') return widget.copy('usage.branch.launch');
    return widget.copy('usage.group.${_labels[dimension]}');
  }

  String _label(RuntimeUsageGroup group) {
    if (group.dimension == 'client') {
      return switch (group.id) {
        'claude' => 'Claude Code',
        'codex' => 'Codex',
        '' => widget.copy('usage.client.other'),
        _ => group.label.isNotEmpty ? group.label : group.id,
      };
    }
    if (group.dimension == 'source' && group.id.isNotEmpty) {
      return widget.copy('usage.source.${group.id}');
    }
    if (group.evidence == 'detached') {
      return widget.copy('usage.branch.detached');
    }
    return group.label.isNotEmpty
        ? group.label
        : group.id.isEmpty
        ? widget.copy('usage.unknown')
        : group.id;
  }

  String _rowDetail(RuntimeUsageGroup group, {required bool total}) {
    if (total) {
      if (_trail.isEmpty) return '';
      return widget.copy.format('usage.subtotal.within', {
        'trail': _trail.map(_label).join(' › '),
      });
    }
    return switch (group.evidence) {
      'member' => widget.copy('usage.caller.member'),
      'local' => widget.copy(
        group.dimension == 'project'
            ? 'usage.project.local'
            : 'usage.caller.local',
      ),
      'remote' => widget.copy('usage.project.remote'),
      _ => '',
    };
  }

  String _drillDimensionWord(String dim) {
    final label = dim == 'branch'
        ? widget.copy('usage.branch.short')
        : _dimensionLabel(dim);
    return widget.copy.isChinese ? label : label.toLowerCase();
  }

  String _expandTooltip(String name) {
    final nextIndex = _trail.length + 1;
    if (nextIndex >= _committed.dimensions.length) {
      return '${widget.copy('usage.expand')} $name';
    }
    return widget.copy.format('usage.drill.show_by', {
      'name': name,
      'next': _drillDimensionWord(_committed.dimensions[nextIndex]),
    });
  }

  String? _drillNextHint() {
    final remaining = _committed.dimensions.sublist(_trail.length + 1);
    if (remaining.isEmpty) return null;
    final names = [for (final dim in remaining) _drillDimensionWord(dim)];
    return switch (names.length) {
      1 => widget.copy.format('usage.drill.hint_one', {'first': names[0]}),
      2 => widget.copy.format('usage.drill.hint_two', {
        'first': names[0],
        'second': names[1],
      }),
      _ => widget.copy.format('usage.drill.hint_three', {
        'first': names[0],
        'second': names[1],
        'third': names[2],
      }),
    };
  }

  DataRow _row(
    RuntimeUsageGroup group,
    List<String> headers,
    int costDigits, {
    bool total = false,
  }) {
    final expandable =
        !total && _trail.length + 1 < _committed.dimensions.length;
    final name = total
        ? widget.copy(_trail.isEmpty ? 'usage.total' : 'usage.subtotal')
        : _label(group);
    final detail = _rowDetail(group, total: total);
    final formattedCost = formatUsageCost(group.cost, digits: costDigits);
    return DataRow(
      key: ValueKey('usage-row-${total ? 'total' : group.id}'),
      color: total ? WidgetStatePropertyAll(context.viberColors.panel) : null,
      cells: [
        DataCell(
          Row(
            children: [
              if (expandable)
                IconButton(
                  key: Key('usage-expand-${group.id}'),
                  tooltip: _expandTooltip(name),
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => _navigate(_trail.length, child: group),
                  icon: const Icon(Icons.chevron_right, size: 17),
                )
              else
                const SizedBox(width: 28),
              Expanded(
                child: Tooltip(
                  message: name,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (detail.isNotEmpty)
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.viberColors.textFaint),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          onTap: expandable
              ? () => _navigate(_trail.length, child: group)
              : null,
        ),
        DataCell(
          _headed(
            headers[1],
            Tooltip(
              message:
                  '${_costCoverage(group.cost, widget.copy)}\n$formattedCost',
              child: Text(
                formattedCost,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: context.viberColors.route,
                ),
              ),
            ),
          ),
        ),
        DataCell(
          _headed(headers[2], Text(usageIntegerLabel(group.agentApiCalls))),
        ),
        DataCell(_headed(headers[3], Text(usageIntegerLabel(group.failed)))),
        for (final (index, value) in [
          group.tokens.output,
          group.tokens.inputUncached,
          group.tokens.cacheRead,
          group.tokens.cacheWrite,
        ].indexed)
          DataCell(
            _headed(
              headers[4 + index],
              Tooltip(
                message: widget.copy('usage.legend.summary'),
                child: Text(
                  value.observed
                      ? '${value.complete ? '' : '≥ '}${usageIntegerLabel(value.tokens)}'
                      : '—',
                ),
              ),
            ),
          ),
      ],
    );
  }

  static Widget _headed(String header, Widget child) => MergeSemantics(
    child: Semantics(label: header, child: child),
  );

  Widget _narrowList(
    RuntimeUsageReport page,
    List<String> headers,
    int costDigits,
  ) {
    final colors = context.viberColors;
    final items = <(RuntimeUsageGroup, bool)>[
      for (final group in page.groups) (group, false),
      if (_subtotal case final total?) (total, true),
    ];

    Widget buildCard(RuntimeUsageGroup group, bool total) {
      final expandable =
          !total && _trail.length + 1 < _committed.dimensions.length;
      final name = total
          ? widget.copy(_trail.isEmpty ? 'usage.total' : 'usage.subtotal')
          : _label(group);
      final detail = _rowDetail(group, total: total);
      final formattedCost = formatUsageCost(group.cost, digits: costDigits);
      String tokenText(RuntimeTokenAggregate value) => value.observed
          ? '${value.complete ? '' : '≥ '}${usageIntegerLabel(value.tokens)}'
          : '—';

      final card = Container(
        key: ValueKey('usage-row-${total ? 'total' : group.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: total ? colors.panel : Colors.transparent,
          border: Border(bottom: BorderSide(color: colors.dividerSoft)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (detail.isNotEmpty)
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.textFaint),
                        ),
                    ],
                  ),
                ),
                if (expandable)
                  IconButton(
                    key: Key('usage-expand-${group.id}'),
                    tooltip: _expandTooltip(name),
                    constraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () => _navigate(_trail.length, child: group),
                    icon: const Icon(Icons.chevron_right, size: 18),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _headed(
                  headers[1],
                  Text(
                    formattedCost,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.route,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Text('·', style: TextStyle(color: colors.textFaint)),
                _headed(
                  headers[2],
                  Text(
                    '${usageIntegerLabel(group.agentApiCalls)} ${widget.copy.isChinese ? widget.copy('usage.trend.requests') : widget.copy('usage.trend.requests').toLowerCase()}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (group.failed > 0) ...[
                  Text('·', style: TextStyle(color: colors.textFaint)),
                  _headed(
                    headers[3],
                    Text(
                      '${usageIntegerLabel(group.failed)} ${widget.copy.isChinese ? widget.copy('usage.failed') : widget.copy('usage.failed').toLowerCase()}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.danger,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 10,
              runSpacing: 2,
              children: [
                for (final (header, agg) in [
                  (headers[4], group.tokens.output),
                  (headers[5], group.tokens.inputUncached),
                  (headers[6], group.tokens.cacheRead),
                  (headers[7], group.tokens.cacheWrite),
                ])
                  _headed(
                    header,
                    Text(
                      '$header: ${tokenText(agg)}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.textMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
      if (!expandable) return card;
      return InkWell(
        onTap: () => _navigate(_trail.length, child: group),
        child: card,
      );
    }

    return Container(
      key: const Key('usage-breakdown-viewport'),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.dividerSoft)),
      ),
      child: Column(
        key: const Key('usage-breakdown-table'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final (group, total) in items) buildCard(group, total)],
      ),
    );
  }

  Widget _table(RuntimeUsageReport page) => LayoutBuilder(
    builder: (context, constraints) {
      final colors = context.viberColors;
      final currentDimension = _committed.dimensions[_trail.length];
      final headers = [
        _dimensionLabel(currentDimension),
        widget.copy('usage.table.cost'),
        widget.copy('usage.metric.api_calls'),
        widget.copy('usage.failed'),
        widget.copy('usage.table.output'),
        widget.copy('usage.table.input'),
        widget.copy('usage.cache_read'),
        widget.copy('usage.tokens.cache_write'),
      ];
      final costDigits = usageCostDigits([
        if (widget.report.total case final reportTotal?) reportTotal.cost,
        if (_subtotal case final sub?) sub.cost,
        for (final group in page.groups) group.cost,
      ]);

      if (constraints.maxWidth < 640) {
        return _narrowList(page, headers, costDigits);
      }

      final minTableWidth = widget.modelsOnly ? 780.0 : 840.0;
      final tableWidth = math.max(minTableWidth, constraints.maxWidth);
      final scrollsHorizontally = tableWidth > constraints.maxWidth + 0.5;
      final targetHeight =
          _heldLoadingHeight ??
          _contentTableHeight(page, scrolls: scrollsHorizontally);
      final headerStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
        color: colors.textMuted,
        fontWeight: FontWeight.w600,
      );

      Widget headerLabel(int index) {
        final sortableTarget = index == 1
            ? 'cost'
            : index == 2
            ? 'calls'
            : null;
        final text = Flexible(
          child: Text(
            headers[index],
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: index > 0 ? TextAlign.right : TextAlign.left,
            style: sortableTarget == _sortBy
                ? headerStyle?.copyWith(color: colors.route)
                : headerStyle,
          ),
        );
        if (sortableTarget == null) return text;
        final active = _sortBy == sortableTarget;
        return Flexible(
          child: InkWell(
            key: Key('usage-sort-header-$sortableTarget'),
            borderRadius: ViberMetrics.controlRadius,
            onTap: _loading
                ? null
                : () => _navigate(_trail.length, sortBy: sortableTarget),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (active) ...[
                  Icon(Icons.arrow_downward, size: 12, color: colors.route),
                  const SizedBox(width: 2),
                ],
                text,
              ],
            ),
          ),
        );
      }

      List<DataColumn> columns({required bool heading}) => [
        for (var i = 0; i < headers.length; i++)
          DataColumn(
            numeric: i > 0,
            columnWidth: switch (i) {
              0 => const MaxColumnWidth(
                FixedColumnWidth(180),
                FlexColumnWidth(2),
              ),
              1 => const FlexColumnWidth(1.35),
              2 => const FlexColumnWidth(1.1),
              3 => const FlexColumnWidth(0.75),
              _ => const FlexColumnWidth(1.0),
            },
            label: heading ? headerLabel(i) : const SizedBox.shrink(),
          ),
      ];

      final tableContent = SizedBox(
        width: tableWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DataTable(
              headingRowHeight: 36,
              headingTextStyle: headerStyle,
              headingRowColor: WidgetStatePropertyAll(colors.panelRaised),
              horizontalMargin: 12,
              columnSpacing: 14,
              columns: columns(heading: true),
              rows: const [],
            ),
            Expanded(
              child: Scrollbar(
                controller: _rowsScroll,
                thumbVisibility:
                    page.groups.length + (_subtotal == null ? 0 : 1) > 8,
                child: SingleChildScrollView(
                  controller: _rowsScroll,
                  child: DataTable(
                    key: const Key('usage-breakdown-table'),
                    headingRowHeight: 0,
                    dataRowMinHeight: 44,
                    dataRowMaxHeight: 52,
                    horizontalMargin: 12,
                    columnSpacing: 14,
                    dataTextStyle: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                    columns: columns(heading: false),
                    rows: [
                      for (final group in page.groups)
                        _row(group, headers, costDigits),
                      if (_subtotal case final total?)
                        _row(total, headers, costDigits, total: true),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );

      return AnimatedSize(
        duration: const Duration(milliseconds: 160),
        alignment: Alignment.topCenter,
        child: SizedBox(
          key: const Key('usage-breakdown-viewport'),
          height: targetHeight,
          child: scrollsHorizontally
              ? Scrollbar(
                  controller: _horizontalScroll,
                  thumbVisibility: true,
                  notificationPredicate: (notification) =>
                      notification.depth == 0,
                  child: SingleChildScrollView(
                    key: const Key('usage-breakdown-scroll'),
                    controller: _horizontalScroll,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(bottom: 12),
                    child: tableContent,
                  ),
                )
              : tableContent,
        ),
      );
    },
  );

  Widget _buildBreadcrumbAndPath(BuildContext context) {
    final colors = context.viberColors;
    final bodySmall = Theme.of(context).textTheme.bodySmall;
    final dims = _committed.dimensions;
    final compactButtonStyle = TextButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );

    final crumbs = <Widget>[];
    void addSeparator() {
      crumbs.add(Icon(Icons.chevron_right, size: 14, color: colors.textFaint));
    }

    if (_trail.isEmpty) {
      crumbs.add(
        Semantics(
          selected: true,
          child: Text(
            _dimensionLabel(dims[0]),
            style: bodySmall?.copyWith(
              color: colors.text,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    } else {
      crumbs.add(
        TextButton(
          style: compactButtonStyle,
          onPressed: () => _navigate(0),
          child: Text(_dimensionLabel(dims[0]), style: bodySmall),
        ),
      );
      for (var i = 0; i < _trail.length; i++) {
        addSeparator();
        final isCurrent = i == _trail.length - 1;
        final text = _label(_trail[i]);
        if (isCurrent) {
          crumbs.add(
            Semantics(
              selected: true,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: bodySmall?.copyWith(
                    color: colors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );
        } else {
          crumbs.add(
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: TextButton(
                style: compactButtonStyle,
                onPressed: () => _navigate(i + 1),
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: bodySmall,
                ),
              ),
            ),
          );
        }
      }
    }

    for (var i = _trail.length + 1; i < dims.length; i++) {
      addSeparator();
      crumbs.add(
        Text(
          _dimensionLabel(dims[i]),
          style: bodySmall?.copyWith(color: colors.textMuted),
        ),
      );
    }

    final nextHint = _drillNextHint();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          key: const Key('usage-breadcrumb-path'),
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: crumbs,
        ),
        if (nextHint != null) ...[
          const SizedBox(height: 2),
          Text(
            nextHint,
            key: const Key('usage-drill-hint'),
            style: bodySmall?.copyWith(color: colors.textMuted),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final colors = context.viberColors;
    final hasPager =
        _page != null && (_cursors.length > 1 || _page!.nextCursor.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                copy('usage.breakdown.title'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (!widget.modelsOnly && _groupBy == 'project') ...[
              const SizedBox(width: 4),
              ContextHelpButton(
                title: copy('usage.group.projects'),
                message: copy('usage.projects.hint'),
                copy: copy,
                compact: true,
              ),
            ],
          ],
        ),
        if (!widget.modelsOnly) ...[
          const SizedBox(height: 8),
          Semantics(
            container: true,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final dimension in _chipOrder)
                  Semantics(
                    inMutuallyExclusiveGroup: true,
                    selected: dimension == _groupBy,
                    child: ChoiceChip(
                      key: Key('usage-group-${_labels[dimension]}'),
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      label: Text(_dimensionLabel(dimension)),
                      selected: dimension == _groupBy,
                      onSelected: (_) => _navigate(0, groupBy: dimension),
                    ),
                  ),
                if (_groupBy == 'project') ...[
                  SizedBox(
                    height: 20,
                    child: VerticalDivider(
                      width: 8,
                      thickness: 1,
                      color: colors.divider,
                    ),
                  ),
                  Tooltip(
                    message: copy('usage.branch.breakdown.tooltip'),
                    child: MergeSemantics(
                      child: InkWell(
                        borderRadius: ViberMetrics.controlRadius,
                        onTap: () => _navigate(0, byBranch: !_byBranch),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox.square(
                                dimension: 24,
                                child: Transform.scale(
                                  scale: 16 / 18,
                                  child: Checkbox(
                                    key: const Key('usage-branch-checkbox'),
                                    value: _byBranch,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    onChanged: (value) =>
                                        _navigate(0, byBranch: value ?? false),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                copy('usage.branch.breakdown'),
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(color: colors.text),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!widget.modelsOnly) _buildBreadcrumbAndPath(context),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  copy.format('usage.page.as_of', {
                    'time': TimeFormat(
                      copy,
                    ).compact((_page ?? widget.report).generatedAt),
                  }),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
                ),
                SegmentedButton<String>(
                  key: const Key('usage-sort-order'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 'calls',
                      label: Text(copy('usage.sort.calls')),
                    ),
                    ButtonSegment(
                      value: 'cost',
                      label: Text(copy('usage.sort.cost')),
                    ),
                  ],
                  selected: {_sortBy},
                  onSelectionChanged: _loading
                      ? null
                      : (values) =>
                            _navigate(_trail.length, sortBy: values.single),
                ),
              ],
            ),
          ],
        ),
        if (_snapshotExpired || _updatesPending) ...[
          const SizedBox(height: 8),
          InlineNotice(
            key: const Key('usage-breakdown-stale-notice'),
            tone: _snapshotExpired
                ? InlineNoticeTone.error
                : InlineNoticeTone.info,
            message: copy(
              _snapshotExpired ? 'usage.page.changed' : 'usage.page.updated',
            ),
            actionKey: const Key('usage-breakdown-update'),
            actionLabel: widget.showRefresh
                ? copy('usage.page.update_table')
                : null,
            onAction: widget.showRefresh ? _refresh : null,
            actionEnabled: !_loading,
          ),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: 8),
          InlineNotice(
            key: const Key('usage-breakdown-error'),
            message: copy(error),
            error: true,
            actionLabel: copy('common.retry'),
            onAction: () {
              final target = _failedTarget;
              if (target != null) {
                unawaited(_load(target, refreshPage: _failedRefresh));
              }
            },
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          height: 2,
          child: _loading ? const LinearProgressIndicator() : null,
        ),
        if (_loading && _page == null)
          SizedBox(
            height: 88,
            child: Center(
              child: CompactLoadingMessage(label: copy('usage.loading')),
            ),
          )
        else if (_page case final page?) ...[
          if (page.groups.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                copy('usage.empty.window'),
                style: TextStyle(color: colors.textMuted),
              ),
            )
          else
            _table(page),
          if (hasPager)
            SizedBox(
              height: 40,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: copy('usage.page.previous'),
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _pagingBlocked || _cursors.length == 1
                        ? null
                        : () => _turnPage(
                            _cursors.sublist(0, _cursors.length - 1),
                          ),
                  ),
                  Text(
                    copy.format('usage.page.number', {
                      'page': _cursors.length.toString(),
                    }),
                  ),
                  IconButton(
                    tooltip: copy('usage.page.next'),
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _pagingBlocked || page.nextCursor.isEmpty
                        ? null
                        : () => _turnPage([..._cursors, page.nextCursor]),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 8),
        if (hasPager)
          Text(
            copy('usage.page.hint'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
          ),
        Text(
          copy('usage.legend.summary'),
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: colors.textFaint),
        ),
      ],
    );
  }
}

String usageIntegerLabel(int value) =>
    '$value'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// Chooses one consistent decimal precision (2 at $1+, otherwise 4) across a
/// set of cost figures so headlines and breakdown columns line up cleanly.
int usageCostDigits(Iterable<RuntimeCostEstimate> costs) {
  var maxNano = 0;
  for (final cost in costs) {
    if (cost.pricedCalls > 0 && cost.nanoUsd > maxNano) {
      maxNano = cost.nanoUsd;
    }
  }
  return maxNano >= 1000000000 ? 2 : 4;
}

String formatUsageCost(RuntimeCostEstimate cost, {required int digits}) {
  if (cost.pricedCalls == 0) return '—';
  final unit = digits == 2 ? 10000000 : 100000;
  final divisor = digits == 2 ? 100 : 10000;
  if (!cost.partial && cost.nanoUsd > 0 && cost.nanoUsd < unit) {
    return digits == 2 ? '< \$0.01' : '< \$0.0001';
  }
  final scaled = cost.partial
      ? cost.nanoUsd ~/ unit
      : (cost.nanoUsd + unit ~/ 2) ~/ unit;
  final whole = scaled ~/ divisor;
  final frac = (scaled % divisor).toString().padLeft(digits, '0');
  return '${cost.partial ? '≥ ' : ''}\$${usageIntegerLabel(whole)}.$frac';
}

String usageCostLabel(RuntimeCostEstimate cost, {int? digits}) {
  if (cost.pricedCalls == 0) return '—';
  final resolvedDigits = digits ?? (cost.nanoUsd >= 1000000000 ? 2 : 4);
  return formatUsageCost(cost, digits: resolvedDigits);
}

/// One status line under the range row: local period and update time (with the
/// IANA time zone in a tooltip, or an explicit UTC fallback note), paired with
/// a compact collection status when collection is on.
final class _UsageStatusLine extends StatelessWidget {
  const _UsageStatusLine({
    required this.report,
    required this.copy,
    required this.timeZoneFallback,
  });

  final RuntimeUsageReport report;
  final AppCopy copy;
  final bool timeZoneFallback;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final muted = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: colors.textMuted);
    final parts = [
      _periodLabel(copy, report.period),
      copy.format('usage.generated', {
        'time': TimeFormat(copy).compact(report.generatedAt),
      }),
      if (timeZoneFallback) copy('usage.timezone.utc_fallback'),
    ];
    final tooltipMessage = timeZoneFallback
        ? copy('usage.timezone.utc_fallback')
        : copy.format('usage.timezone.local', {'zone': report.period.timeZone});
    final collectingDate = _collectingSinceCivilDate(
      report.collection,
      report.period.timeZone,
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: ViberSpacing.md,
      runSpacing: ViberSpacing.xs,
      children: [
        Tooltip(
          message: tooltipMessage,
          child: Text(
            parts.join(' · '),
            key: const Key('usage-status'),
            style: muted,
          ),
        ),
        if (report.collection.enabled && collectingDate != null)
          InlineStatus(
            key: const Key('usage-collection-status'),
            label: copy.format('usage.collection.status_compact', {
              'date': _civilDay(copy, collectingDate),
              'days': '${report.collection.retentionDays}',
            }),
            color: colors.textMuted,
          ),
      ],
    );
  }
}

/// Shared 4-figure flat headline used on both Usage and Sessions › Overview:
/// Model requests · Estimated API cost (ⓘ) · Input tokens · Output tokens.
final class UsageHeadlineStats extends StatelessWidget {
  const UsageHeadlineStats({
    required this.report,
    required this.copy,
    this.muted = false,
    super.key,
  });

  final RuntimeUsageReport report;
  final AppCopy copy;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final total = report.total;
    final agentApiCalls =
        total?.agentApiCalls ??
        report.days.fold<int>(0, (sum, day) => sum + day.agentApiCalls);
    final succeeded =
        total?.succeeded ??
        report.days.fold<int>(0, (sum, day) => sum + day.succeeded);
    final failed =
        total?.failed ??
        report.days.fold<int>(0, (sum, day) => sum + day.failed);
    final canceled =
        total?.canceled ??
        report.days.fold<int>(0, (sum, day) => sum + day.canceled);
    final input = total != null
        ? _ObservedTotal.fromAggregate(total.tokens.inputUncached)
        : _sumDayTokens(report.days, (tokens) => tokens.inputUncached);
    final output = total != null
        ? _ObservedTotal.fromAggregate(total.tokens.output)
        : _sumDayTokens(report.days, (tokens) => tokens.output);
    final cacheRead = total != null
        ? _ObservedTotal.fromAggregate(total.tokens.cacheRead)
        : _sumDayTokens(report.days, (tokens) => tokens.cacheRead);
    final cacheWrite = total != null
        ? _ObservedTotal.fromAggregate(total.tokens.cacheWrite)
        : _sumDayTokens(report.days, (tokens) => tokens.cacheWrite);
    final cost = _reportCost(report);

    final inputDetail = cacheWrite.knownCalls > 0
        ? copy.format('usage.metric.input.detail', {
            'read': cacheRead.label,
            'write': cacheWrite.label,
          })
        : cacheRead.knownCalls > 0
        ? copy.format('usage.metric.input.detail_read_only', {
            'read': cacheRead.label,
          })
        : copy('usage.metric.protocol_declared');

    final costInfoButton = SizedBox(
      width: 24,
      height: 24,
      child: IconButton(
        key: const Key('usage-cost-info'),
        tooltip: copy('usage.cost.about'),
        constraints: const BoxConstraints.tightFor(width: 24, height: 24),
        padding: EdgeInsets.zero,
        onPressed: () =>
            unawaited(showUsageCostExplanation(context, report, copy)),
        icon: Icon(
          Icons.info_outline,
          size: 14,
          color: context.viberColors.textMuted,
        ),
      ),
    );

    final stats = [
      UsageStat(
        key: const Key('usage-total-api-calls'),
        label: copy('usage.metric.api_calls'),
        value: _integer(agentApiCalls),
        detail: copy.format('usage.calls.outcomes', {
          'succeeded': _integer(succeeded),
          'failed': _integer(failed),
          'canceled': _integer(canceled),
        }),
        help: copy('usage.metric.api_calls.detail'),
        muted: muted,
      ),
      UsageStat(
        key: const Key('usage-estimated-cost'),
        label: copy('usage.cost.title'),
        labelTrailing: costInfoButton,
        value: usageCostLabel(cost),
        detail: copy.format('usage.cost.coverage_short', {
          'known': _integer(cost.completeCalls),
          'total': _integer(agentApiCalls),
        }),
        help: _costCoverage(cost, copy),
        muted: muted,
      ),
      UsageStat(
        key: const Key('usage-input-tokens'),
        label: copy('usage.metric.input'),
        value: input.label,
        detail: inputDetail,
        muted: muted,
      ),
      UsageStat(
        key: const Key('usage-output-tokens'),
        label: copy('usage.metric.output'),
        value: output.label,
        detail: copy('usage.metric.protocol_declared'),
        muted: muted,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 880
            ? 4
            : constraints.maxWidth >= 300
            ? 2
            : 1;
        final rows = <Widget>[];
        for (var start = 0; start < stats.length; start += columns) {
          final row = stats.sublist(
            start,
            math.min(start + columns, stats.length),
          );
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var index = 0; index < columns; index++) ...[
                    if (index > 0)
                      VerticalDivider(
                        width: ViberSpacing.xl,
                        thickness: 1,
                        color: context.viberColors.dividerSoft,
                      ),
                    Expanded(
                      child: index < row.length
                          ? row[index]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: ViberSpacing.lg,
          children: rows,
        );
      },
    );
  }
}

/// A headline figure: a 24 px label row, the number on a shared baseline, and
/// one muted caption within two lines.
final class UsageStat extends StatelessWidget {
  const UsageStat({
    required this.label,
    required this.value,
    required this.detail,
    this.help,
    this.muted = false,
    this.labelTrailing,
    super.key,
  });

  final String label;
  final String value;
  final String detail;
  final String? help;
  final bool muted;
  final Widget? labelTrailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final colors = context.viberColors;
    final labelRow = SizedBox(
      height: 24,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.labelMedium?.copyWith(color: colors.textMuted),
            ),
          ),
          if (labelTrailing case final trailing?) ...[
            const SizedBox(width: 2),
            trailing,
          ],
        ],
      ),
    );
    final figure = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: ViberSpacing.xxs),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.headlineSmall?.copyWith(
            color: muted ? colors.textFaint : colors.text,
            fontSize: 26,
            height: 34 / 26,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: ViberSpacing.xxs),
        Text(
          detail,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.bodySmall?.copyWith(color: colors.textMuted),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        labelRow,
        help == null ? figure : Tooltip(message: help!, child: figure),
      ],
    );
  }
}

/// Explains what the estimated API cost figure represents, in short headed
/// sections with selectable text. Shared by Usage and Sessions › Overview.
Future<void> showUsageCostExplanation(
  BuildContext context,
  RuntimeUsageReport report,
  AppCopy copy,
) {
  final pricing = report.pricing;
  final priceLabel = _pricingStatusLabel(pricing, copy);
  final cost = _reportCost(report);

  Widget section(BuildContext context, String heading, List<String> lines) {
    final theme = Theme.of(context).textTheme;
    final colors = context.viberColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: theme.titleSmall),
        const SizedBox(height: ViberSpacing.xs),
        for (var i = 0; i < lines.length; i++) ...[
          if (i > 0) const SizedBox(height: ViberSpacing.xs),
          Text(lines[i], style: theme.bodySmall?.copyWith(color: colors.text)),
        ],
      ],
    );
  }

  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('usage-cost-explanation-dialog'),
      insetPadding: ViberDialogInsets.inset,
      titlePadding: ViberDialogInsets.title,
      contentPadding: ViberDialogInsets.content,
      actionsPadding: ViberDialogInsets.actions,
      constraints: const BoxConstraints(
        maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
      ),
      title: ViberDialogHeader(title: copy('usage.cost.title'), copy: copy),
      content: SizedBox(
        width: ViberMetrics.dialogStandardWidth,
        child: SingleChildScrollView(
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                section(context, copy('usage.cost.section.what'), [
                  copy('usage.cost.section.what_body'),
                ]),
                const SizedBox(height: ViberSpacing.md),
                section(context, copy('usage.cost.section.completeness'), [
                  _costCoverage(cost, copy),
                  copy('usage.cost.section.at_least'),
                ]),
                const SizedBox(height: ViberSpacing.md),
                section(context, copy('usage.cost.section.calculation'), [
                  copy('usage.cost.formula'),
                  copy('usage.cost.limits'),
                ]),
                const SizedBox(height: ViberSpacing.md),
                section(context, copy('usage.cost.section.prices'), [
                  priceLabel,
                ]),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(copy('common.dismiss')),
        ),
      ],
    ),
  );
}

String _pricingStatusLabel(RuntimePricingInfo pricing, AppCopy copy) {
  final state = pricing.state;
  return state == 'unavailable'
      ? copy('usage.cost.unavailable')
      : '${copy.format('usage.cost.updated', {'time': TimeFormat(copy).dateTime(pricing.updatedAt!)})}'
            '${state == 'stale' ? ' · ${copy('usage.cost.stale')}' : ''}';
}

final class UsagePricingNote extends StatelessWidget {
  const UsagePricingNote({required this.report, required this.copy, super.key});
  final RuntimeUsageReport report;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final pricing = report.pricing;
    final label = _pricingStatusLabel(pricing, copy);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 2,
        children: [
          Text(
            label,
            key: const Key('usage-price-status'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: pricing.state == 'ready'
                  ? context.viberColors.textFaint
                  : context.viberColors.warning,
            ),
          ),
          TextButton.icon(
            key: const Key('usage-price-basis'),
            onPressed: () =>
                unawaited(showUsageCostExplanation(context, report, copy)),
            icon: const Icon(Icons.info_outline, size: 14),
            label: Text(copy('usage.cost.basis')),
          ),
        ],
      ),
    );
  }
}

RuntimeCostEstimate _reportCost(RuntimeUsageReport report) =>
    report.total!.cost;

String _costCoverage(RuntimeCostEstimate cost, AppCopy copy) =>
    copy.format('usage.cost.coverage_detail', {
      'complete': '${cost.completeCalls}',
      'partial': '${cost.partialCalls}',
      'unpriced': '${cost.unpricedCalls}',
    });

String _periodLabel(AppCopy copy, RuntimeUsagePeriod period) {
  final until = _parseCivilDate(period.until).subtract(const Duration(days: 1));
  return '${_civilDay(copy, _parseCivilDate(period.from))} – '
      '${_civilDay(copy, until)}';
}

/// A report day by its calendar date. Day buckets are civil dates in the
/// report's time zone, so they are not shifted a second time.
String _civilDay(AppCopy copy, DateTime day) =>
    TimeFormat(copy).date(DateTime(day.year, day.month, day.day));

String _monthTickLabel(
  AppCopy copy,
  String yearMonth, {
  required bool includeYear,
}) {
  final year = yearMonth.substring(0, 4);
  final month = copy('time.month.${int.parse(yearMonth.substring(5, 7))}');
  if (!includeYear) return month;
  return copy.format('usage.month_year', {'month': month, 'year': year});
}

DateTime? _collectingSinceCivilDate(
  RuntimeUsageCollection collection,
  String timeZone,
) {
  final since = collection.collectingSince;
  if (since == null) return null;
  final localized = timeZone == 'UTC' || timeZone == 'Etc/UTC'
      ? since.toUtc()
      : since.toLocal();
  return DateTime.utc(localized.year, localized.month, localized.day);
}

DateTime? _retentionCutoffCivilDate(
  RuntimeUsagePeriod period,
  int retentionDays,
) {
  if (retentionDays <= 0) return null;
  final until = _parseCivilDate(period.until);
  return until.subtract(Duration(days: retentionDays));
}

List<DateTime> _periodDates(RuntimeUsagePeriod period) {
  final from = _parseCivilDate(period.from);
  final until = _parseCivilDate(period.until);
  final result = <DateTime>[];
  for (
    var value = from;
    value.isBefore(until);
    value = value.add(const Duration(days: 1))
  ) {
    result.add(value);
  }
  return result;
}

DateTime _parseCivilDate(String value) => DateTime.utc(
  int.parse(value.substring(0, 4)),
  int.parse(value.substring(5, 7)),
  int.parse(value.substring(8, 10)),
);

String _civilDate(DateTime value) => [
  value.year.toString().padLeft(4, '0'),
  value.month.toString().padLeft(2, '0'),
  value.day.toString().padLeft(2, '0'),
].join('-');

int _dayTokens(RuntimeDayUsage day) =>
    day.tokens.inputUncached.tokens +
    day.tokens.cacheWrite.tokens +
    day.tokens.cacheRead.tokens +
    day.tokens.output.tokens;

bool _dayTokensComplete(RuntimeDayUsage day) => [
  day.tokens.inputUncached,
  day.tokens.cacheWrite,
  day.tokens.cacheRead,
  day.tokens.output,
].every((value) => value.complete);

int _dayMetricValue(RuntimeDayUsage day, _UsageChartMetric metric) =>
    switch (metric) {
      _UsageChartMetric.requests => day.agentApiCalls,
      _UsageChartMetric.tokens => _dayTokens(day),
      _UsageChartMetric.cost => day.cost.nanoUsd,
    };

bool _dayMetricComplete(RuntimeDayUsage day, _UsageChartMetric metric) =>
    switch (metric) {
      _UsageChartMetric.requests => true,
      _UsageChartMetric.tokens => _dayTokensComplete(day),
      _UsageChartMetric.cost => !day.cost.partial,
    };

String _dayEvidenceLabel({
  required RuntimeDayUsage? day,
  required String date,
  required _BucketAvailability availability,
  required int retentionDays,
  required _UsageChartMetric metric,
  required int costDigits,
  required AppCopy copy,
}) {
  if (day == null) {
    return switch (availability) {
      _BucketAvailability.expired => copy.format(
        'usage.calendar.tooltip.expired',
        {'date': date, 'days': '$retentionDays'},
      ),
      _BucketAvailability.notCollected => copy.format(
        'usage.calendar.tooltip.uncollected',
        {'date': date},
      ),
      _BucketAvailability.collected => copy.format('usage.activity.cell.zero', {
        'date': date,
      }),
    };
  }
  if (metric == _UsageChartMetric.cost) {
    return '$date · ${formatUsageCost(day.cost, digits: costDigits)} USD · ${_costCoverage(day.cost, copy)}';
  }
  return copy.format('usage.activity.cell.value', {
    'date': date,
    'value': _integer(_dayMetricValue(day, metric)),
    'metric': copy(
      metric == _UsageChartMetric.requests
          ? 'usage.activity.metric.api_calls'
          : 'usage.activity.metric.tokens',
    ),
    'failed': '${day.failed}',
    'evidence': _dayMetricComplete(day, metric)
        ? copy('usage.activity.evidence.complete')
        : copy('usage.activity.evidence.partial'),
  });
}

final class _ObservedTotal {
  const _ObservedTotal({
    required this.tokens,
    required this.knownCalls,
    required this.unknownCalls,
  });

  factory _ObservedTotal.fromAggregate(RuntimeTokenAggregate value) =>
      _ObservedTotal(
        tokens: value.tokens,
        knownCalls: value.knownCalls,
        unknownCalls: value.unknownCalls,
      );

  final int tokens;
  final int knownCalls;
  final int unknownCalls;

  String get label {
    if (knownCalls == 0) return '—';
    return '${unknownCalls > 0 ? '≥ ' : ''}${_integer(tokens)}';
  }
}

_ObservedTotal _sumDayTokens(
  List<RuntimeDayUsage> days,
  RuntimeTokenAggregate Function(RuntimeTokenUsage) select,
) {
  var tokens = 0;
  var known = 0;
  var unknown = 0;
  for (final day in days) {
    final value = select(day.tokens);
    tokens += value.tokens;
    known += value.knownCalls;
    unknown += value.unknownCalls;
  }
  return _ObservedTotal(
    tokens: tokens,
    knownCalls: known,
    unknownCalls: unknown,
  );
}

String _integer(int value) {
  if (value >= 1000000000) {
    return '${(value / 1000000000).toStringAsFixed(1)}B';
  }
  if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
  if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
  return '$value';
}

/// One requested breakdown view: grouping, sort, drill-down path and cursors.
final class _UsageTarget {
  const _UsageTarget({
    required this.groupBy,
    required this.byBranch,
    required this.sortBy,
    required this.trail,
    required this.cursors,
  });

  final String groupBy;
  final bool byBranch;
  final String sortBy;
  final List<RuntimeUsageGroup> trail;
  final List<String> cursors;

  List<String> get dimensions => switch (groupBy) {
    'project' => ['project', if (byBranch) 'branch', 'caller', 'model'],
    'model' => ['model', 'caller'],
    _ => [groupBy, 'model'],
  };

  Map<String, String> filters(Map<String, String> base) => {
    ...base,
    for (var i = 0; i < trail.length; i++) dimensions[i]: trail[i].id,
  };
}
