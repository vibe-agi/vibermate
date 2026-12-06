import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_api.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/features/workbench/workbench_shell.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

final class _ControllableUsageApi extends Fake implements ControlApi {
  _ControllableUsageApi({PreviewControlApi? delegate})
    : delegate = delegate ?? PreviewControlApi();

  final PreviewControlApi delegate;
  final List<RuntimeUsageQuery> queries = [];
  Completer<RuntimeUsageReport>? gate;
  bool failNextSummary = false;
  bool emptyPeriod = false;
  bool detachedBranch = false;

  @override
  Future<DashboardData> loadDashboard() => delegate.loadDashboard();

  @override
  Future<RuntimeUsageReport> runtimeUsage(RuntimeUsageQuery query) async {
    queries.add(query);
    if (query.groupBy.isEmpty) {
      if (gate != null) {
        final pending = gate!;
        gate = null;
        return pending.future;
      }
      if (failNextSummary) {
        failNextSummary = false;
        throw const ControlProblem(
          status: 503,
          reasonCode: 'runtime_unavailable',
          messageKey: 'runtime_unavailable',
        );
      }
      if (emptyPeriod) {
        final base = await delegate.runtimeUsage(query);
        const zero = RuntimeTokenAggregate(
          tokens: 0,
          knownCalls: 0,
          unknownCalls: 0,
        );
        return RuntimeUsageReport(
          generatedAt: base.generatedAt,
          period: base.period,
          snapshot: base.snapshot,
          collection: base.collection,
          pricing: base.pricing,
          total: const RuntimeUsageGroup(
            id: 'all',
            label: 'All',
            agentApiCalls: 0,
            succeeded: 0,
            failed: 0,
            canceled: 0,
            tokens: RuntimeTokenUsage(
              inputUncached: zero,
              cacheWrite: zero,
              cacheRead: zero,
              output: zero,
              reasoning: zero,
            ),
            cost: RuntimeCostEstimate(),
          ),
          days: const [],
        );
      }
    }
    if (detachedBranch && query.groupBy == 'branch') {
      final base = await delegate.runtimeUsage(query);
      final first = base.groups.first;
      return RuntimeUsageReport(
        generatedAt: base.generatedAt,
        period: base.period,
        snapshot: base.snapshot,
        collection: base.collection,
        pricing: base.pricing,
        dimension: base.dimension,
        filters: base.filters,
        total: null,
        groups: [
          RuntimeUsageGroup(
            id: 'detached',
            label: '',
            dimension: 'branch',
            evidence: 'detached',
            agentApiCalls: first.agentApiCalls,
            succeeded: first.succeeded,
            failed: first.failed,
            canceled: first.canceled,
            tokens: first.tokens,
            cost: first.cost,
          ),
        ],
      );
    }
    return delegate.runtimeUsage(query);
  }

  @override
  Future<RuntimeUsageCollection> setUsageCollection({
    required bool enabled,
    required int retentionDays,
    required int revision,
  }) => delegate.setUsageCollection(
    enabled: enabled,
    retentionDays: retentionDays,
    revision: revision,
  );

  @override
  Future<List<RuntimeUser>> runtimeUsers() => delegate.runtimeUsers();

  @override
  Future<void> close() => delegate.close();
}

void main() {
  testWidgets(
    'B12 usage-3 & usage-beginner-1: fresh install empty state, collection off notice, and local time zone',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = _ControllableUsageApi(
        delegate: PreviewControlApi.freshInstall(),
      );
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: false,
        serverManagement: true,
        localTimeZone: 'Asia/Shanghai',
        clock: () => DateTime.utc(2026, 8, 26, 12),
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          section: WorkbenchSection.usage,
        ),
      );
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: WorkbenchShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Local IANA time zone sent to API, no 'UTC' in visible status line.
      expect(api.queries.first.timeZone, 'Asia/Shanghai');
      final statusText = tester.widget<Text>(
        find.byKey(const Key('usage-status')),
      );
      expect(statusText.data, isNot(contains('UTC')));

      // Fresh install empty state (never used) hides table and links to setup guide.
      expect(find.byKey(const Key('usage-empty-state')), findsOneWidget);
      expect(find.text('No model requests yet'), findsOneWidget);
      expect(find.text('Connect Claude Code or Codex'), findsOneWidget);
      expect(find.byKey(const Key('usage-breakdown-table')), findsNothing);

      // Turning collection off shows info-tone InlineNotice with working 'Turn on'.
      await controller.setUsageCollection(enabled: false, retentionDays: 365);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('usage-collection-off-notice')),
        findsOneWidget,
      );
      expect(
        find.text('Usage collection is off, so new requests aren\'t counted.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(controller.runtimeUsage!.collection.enabled, isTrue);
      expect(
        find.byKey(const Key('usage-collection-off-notice')),
        findsNothing,
      );

      // Connect CTA opens Sessions on the setup guide.
      await tester.tap(find.byKey(const Key('usage-empty-connect')));
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.captures);
      expect(controller.setupGuideEligible, isTrue);

      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B12 usage-design-1 & usage-3: range switch dims in place, keeps metric, reverts on error, empty range offers longer range',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = _ControllableUsageApi();
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: false,
        serverManagement: true,
        localTimeZone: 'America/Los_Angeles',
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          section: WorkbenchSection.usage,
        ),
      );
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: WorkbenchShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Switch chart metric to Cost — keeps metric across range changes.
      final metric = find.byKey(const Key('usage-trend-metric'));
      await tester.tap(
        find.descendant(of: metric, matching: find.text('Cost')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Estimated API cost per day (USD)'), findsOneWidget);

      // Hold the 30-day load on a gate: page stays on screen (no centred loader).
      final gate = Completer<RuntimeUsageReport>();
      api.gate = gate;
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('usage-range')),
          matching: find.text('30 days'),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('usage-estimated-cost')), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsWidgets);

      final thirtyDay = await api.delegate.runtimeUsage(
        RuntimeUsageQuery(
          from: api.queries.last.from,
          until: api.queries.last.until,
          timeZone: 'America/Los_Angeles',
        ),
      );
      gate.complete(thirtyDay);
      await tester.pumpAndSettle();
      expect(controller.usageRangeDays, 30);
      expect(find.text('Estimated API cost per day (USD)'), findsOneWidget);

      // Failed range switch keeps old report and reverts range picker to 30 days.
      api.failNextSummary = true;
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('usage-range')),
          matching: find.text('90 days'),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.usageRangeDays, 30);
      expect(
        find.text('Refresh failed; showing the last successful report.'),
        findsOneWidget,
      );

      // Empty range when sessions exist offers 'Show 90 days' and 'Go to Sessions'.
      api.emptyPeriod = true;
      await controller.refreshUsage();
      await tester.pumpAndSettle();
      expect(
        find.text('No model requests in the last 30 days'),
        findsOneWidget,
      );
      expect(find.text('Show 90 days'), findsOneWidget);
      expect(find.text('Go to Sessions'), findsOneWidget);

      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B12 usage-4, usage-7, usage-8, usage-9, usage-13, usage-beginner-2/3/4: cost dialog, danger retention, Agent cost sort, cache write, detached HEAD',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = _ControllableUsageApi()..detachedBranch = true;
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: false,
        serverManagement: true,
        localTimeZone: 'Asia/Shanghai',
        clock: () => DateTime.utc(2026, 8, 26, 12),
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          section: WorkbenchSection.usage,
        ),
      );
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: WorkbenchShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // usage-4: ⓘ next to Estimated API cost opens the 4-section dialog.
      await tester.tap(find.byKey(const Key('usage-cost-info')));
      await tester.pumpAndSettle();
      expect(find.text('What this is'), findsOneWidget);
      expect(find.text('How complete it is'), findsOneWidget);
      expect(find.text('How it\'s calculated'), findsOneWidget);
      expect(find.text('Prices'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // usage-13 + usage-beginner-2 + usage-beginner-3: Agent chip splits
      // Claude Code (with cache write) and Codex ('—'), and cost sort puts
      // Claude Code (higher cost, fewer calls) above Codex.
      final agentChip = find.byKey(const Key('usage-group-clients'));
      await tester.ensureVisible(agentChip);
      await tester.tap(agentChip);
      await tester.pumpAndSettle();
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('Codex'), findsOneWidget);
      expect(find.text('3,840'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Codex')).dy,
        lessThan(tester.getTopLeft(find.text('Claude Code')).dy),
      );

      final sortOrder = find.byKey(const Key('usage-sort-order'));
      await tester.ensureVisible(sortOrder);
      await tester.tap(
        find.descendant(
          of: sortOrder,
          matching: find.text('Highest cost first'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Claude Code')).dy,
        lessThan(tester.getTopLeft(find.text('Codex')).dy),
      );

      // usage-8 + usage-9 + usage-beginner-4: Split by branch checkbox,
      // branch level in breadcrumb & hint, 'Within ...' subtotal, localized detached HEAD.
      final projectChip = find.byKey(const Key('usage-group-projects'));
      await tester.ensureVisible(projectChip);
      await tester.tap(projectChip);
      await tester.pumpAndSettle();
      final branchCheckbox = find.byKey(const Key('usage-branch-checkbox'));
      await tester.ensureVisible(branchCheckbox);
      await tester.tap(branchCheckbox);
      await tester.pumpAndSettle();
      expect(
        find.text('Select a row to see it by branch, then user, then model.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('usage-expand-project-one')));
      await tester.pumpAndSettle();
      expect(find.text('No branch (detached HEAD)'), findsOneWidget);
      expect(find.text('Within vibe-agi/vibermate'), findsOneWidget);

      // usage-7: Usage collection dialog shows cutoff date and red danger button when shortening.
      await tester.tap(find.byKey(const Key('usage-collection-settings')));
      await tester.pumpAndSettle();
      expect(find.text('Keep usage for'), findsOneWidget);
      expect(find.text('Save changes'), findsOneWidget);
      await tester.tap(find.byKey(const Key('usage-retention')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('7 days').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('usage-retention-cutoff-notice')),
        findsOneWidget,
      );
      expect(find.text('Delete older usage and save'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // usage-5 + usage-6 + usage-11: 365 days shows monthly bars, peak label,
      // 'Not collected yet' band before Jan 1, and collapsible 'Per day' calendar.
      await controller.setUsageRange(365);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('usage-chart-peak')), findsOneWidget);
      expect(find.byKey(const Key('usage-team-heatmap')), findsOneWidget);
      expect(find.text('Per day'), findsOneWidget);
      expect(find.text('Not collected yet'), findsOneWidget);
      await tester.tap(find.byKey(const Key('usage-calendar-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('usage-team-day-scroll')), findsNothing);

      // usage-beginner-4 in Chinese.
      controller.setLanguage(AppLanguage.simplifiedChinese);
      await tester.pumpAndSettle();
      expect(find.text('按分支细分'), findsOneWidget);

      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
