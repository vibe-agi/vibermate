import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/api/account_facts_models.dart';
import 'package:vibermate_app/core/api/control_api.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/api/native_tool_models.dart';
import 'package:vibermate_app/core/api/runtime_storage.dart';
import 'package:vibermate_app/core/bootstrap/desktop_shell_bridge.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/runtime_connection_guide.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/features/workbench/workbench_shell.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

final class _RecordingShellBridge implements DesktopShellBridge {
  ShellNavigationHandler? navigationHandler;
  final List<int> badgeCounts = [];
  final List<({String id, String title, String body})> notifications = [];
  final List<({int count, String quitTitle, String quitBody})> activeRuns = [];

  @override
  void setNavigationHandler(ShellNavigationHandler? handler) {
    navigationHandler = handler;
  }

  @override
  Future<void> setApprovalBadge(int count) async {
    badgeCounts.add(count);
  }

  @override
  Future<void> notifyApproval({
    required String id,
    required String title,
    required String body,
  }) async {
    notifications.add((id: id, title: title, body: body));
  }

  @override
  Future<void> setActiveRuns({
    required int count,
    required String quitTitle,
    required String quitBody,
    required String cancelLabel,
    required String quitLabel,
  }) async {
    activeRuns.add((count: count, quitTitle: quitTitle, quitBody: quitBody));
  }

  @override
  Future<String?> localTimeZone() async => 'UTC';

  @override
  void dispose() {
    navigationHandler = null;
  }
}

final class _ControllableApi extends Fake
    implements ControlApi, RuntimeStatusReader {
  final PreviewControlApi delegate = PreviewControlApi();
  bool failStatus = false;
  bool failDashboard = false;
  RuntimeStatus? overrideStatus;
  int codeLibraryReads = 0;
  int egressProfileReads = 0;

  @override
  Future<void> close() => delegate.close();

  @override
  Future<DashboardData> loadDashboard() async {
    if (failDashboard) {
      throw const ControlProblem(
        status: 503,
        reasonCode: 'runtime_unavailable',
        messageKey: 'error.runtime_unavailable',
        detail: 'daemon unavailable',
      );
    }
    final data = await delegate.loadDashboard();
    if (overrideStatus == null) return data;
    return DashboardData(
      status: overrideStatus!,
      captures: data.captures,
      captureNextCursor: data.captureNextCursor,
      environments: data.environments,
      endpoints: data.endpoints,
      accounts: data.accounts,
    );
  }

  @override
  Future<RuntimeStatus> loadRuntimeStatus() async {
    if (failStatus) {
      throw const ControlProblem(
        status: 503,
        reasonCode: 'runtime_unavailable',
        messageKey: 'error.runtime_unavailable',
        detail: 'poll failed',
      );
    }
    return overrideStatus ?? await delegate.loadRuntimeStatus();
  }

  @override
  Future<CapturePage> captures({String? cursor, int limit = 50}) =>
      delegate.captures(cursor: cursor, limit: limit);

  @override
  Future<ConversationPage> conversations({
    String? cursor,
    int limit = 50,
    String? captureRunId,
    String? manualCaptureId,
  }) => delegate.conversations(
    cursor: cursor,
    limit: limit,
    captureRunId: captureRunId,
    manualCaptureId: manualCaptureId,
  );

  @override
  Future<CaptureAssignment> captureAssignment(String captureKey) =>
      delegate.captureAssignment(captureKey);

  @override
  Future<ActivityPage> activities({
    String? cursor,
    int limit = 50,
    String? captureRunId,
    String? manualCaptureId,
    String? environmentId,
    String? conversationId,
  }) => delegate.activities(
    cursor: cursor,
    limit: limit,
    captureRunId: captureRunId,
    manualCaptureId: manualCaptureId,
    environmentId: environmentId,
    conversationId: conversationId,
  );

  @override
  Future<ExchangeSummary> activitySummary(ActivitySummaryScope scope) =>
      delegate.activitySummary(scope);

  @override
  Future<NetworkData> loadNetwork() => delegate.loadNetwork();

  @override
  Future<List<ApprovalRecord>> pendingApprovals() =>
      delegate.pendingApprovals();

  @override
  Future<List<ApprovalRecord>> decidedApprovals() =>
      delegate.decidedApprovals();

  @override
  Future<NativeSessionApprovalPage> nativeApprovalsAcrossSessions({
    String cursor = '',
    int limit = 50,
  }) => delegate.nativeApprovalsAcrossSessions(cursor: cursor, limit: limit);

  @override
  Future<NativeApprovalPage> nativeApprovals(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  }) => delegate.nativeApprovals(captureKey, cursor: cursor, limit: limit);

  @override
  Future<NativeToolOperationPage> nativeToolOperations(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  }) => delegate.nativeToolOperations(captureKey, cursor: cursor, limit: limit);

  @override
  Future<ConnectionPage> connections({String? cursor, int limit = 50}) =>
      delegate.connections(cursor: cursor, limit: limit);

  @override
  Future<EgressAttemptPage> egressAttempts({
    String? cursor,
    int limit = 50,
    String? proxyId,
  }) => delegate.egressAttempts(cursor: cursor, limit: limit, proxyId: proxyId);

  @override
  Future<CodeLibraryCatalog> codeLibrary() async {
    codeLibraryReads++;
    return delegate.codeLibrary();
  }

  @override
  Future<EgressProfileCatalog> egressProfiles() async {
    egressProfileReads++;
    return delegate.egressProfiles();
  }

  @override
  Future<EgressDefaultSetting> egressDefault() => delegate.egressDefault();

  @override
  Future<RuntimeStorageLocation> storageLocation() =>
      delegate.storageLocation();

  @override
  Future<RuntimeServerAccess> serverAccess() => delegate.serverAccess();

  @override
  Future<ServerIpAllowlist> serverIpAllowlist() => delegate.serverIpAllowlist();

  @override
  Future<List<RuntimeUser>> runtimeUsers() => delegate.runtimeUsers();

  @override
  Future<RootCAStatus> rootCA() => delegate.rootCA();

  @override
  Future<RuntimeRootCertificate> runtimeRootCA() => delegate.runtimeRootCA();

  @override
  Future<RuntimeUsageReport> runtimeUsage(RuntimeUsageQuery query) =>
      delegate.runtimeUsage(query);

  @override
  Future<EvidenceSearchPage> searchEvidence(EvidenceSearchRequest request) =>
      delegate.searchEvidence(request);

  @override
  Future<AccountFacts> accountFacts(String accountId, {bool history = false}) =>
      delegate.accountFacts(accountId, history: history);

  @override
  Future<ProductUpdateMetadata> checkProductUpdate() =>
      delegate.checkProductUpdate();
}

RuntimeStatus _statusCopy(
  RuntimeStatus base, {
  bool? ready,
  String? state,
  RuntimePersistenceFailure? storageFailure,
  RuntimePersistenceFailure? recordingFailure,
}) => RuntimeStatus(
  ready: ready ?? base.ready,
  productBuild: base.productBuild,
  state: state ?? base.state,
  host: base.host,
  schemaRevision: base.schemaRevision,
  storage: base.storage,
  environmentProjection: base.environmentProjection,
  unavailableEnvironments: base.unavailableEnvironments,
  offlineHold: base.offlineHold,
  instanceId: base.instanceId,
  startedAt: base.startedAt,
  stoppedAt: base.stoppedAt,
  stopReasonCode: base.stopReasonCode,
  storageFailure: storageFailure ?? base.storageFailure,
  recordingFailure: recordingFailure ?? base.recordingFailure,
  recordingMaintenanceFailure: base.recordingMaintenanceFailure,
  recording: base.recording,
  networkAccess: base.networkAccess,
);

Future<WorkbenchController> _mountShell(
  WidgetTester tester, {
  required _ControllableApi api,
  Size size = const Size(1440, 900),
  bool previewMode = false,
  bool serverManagement = true,
  bool terminalManagement = true,
  String runtimeTarget = 'This Mac',
  AppLanguage language = AppLanguage.english,
  WorkbenchSection section = WorkbenchSection.captures,
  ThemeMode themeMode = ThemeMode.light,
  DateTime Function()? clock,
  Future<void> Function()? restartRuntime,
  DesktopShellBridge? shellBridge,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = WorkbenchController(
    api: api,
    terminalCommands: PreviewTerminalCommandService(),
    previewMode: previewMode,
    serverManagement: serverManagement,
    terminalManagement: terminalManagement,
    runtimeTarget: runtimeTarget,
    restartRuntime: restartRuntime,
    clock: clock,
    shellBridge: shellBridge,
    closeRuntime: api.close,
    initialPreferences: WorkbenchPreferences(
      language: language,
      section: section,
    ),
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  await tester.pumpWidget(
    MaterialApp(
      theme: ViberTheme.light(),
      darkTheme: ViberTheme.dark(),
      themeMode: themeMode,
      home: WorkbenchShell(controller: controller),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets(
    'B11 shell-4: unified attention slot prioritizes problems, expands +more, and confirms desktop restart',
    (tester) async {
      final api = _ControllableApi();
      final base = await api.loadRuntimeStatus();
      api.overrideStatus = _statusCopy(
        base,
        ready: false,
        state: 'proxy_stopped',
        storageFailure: RuntimePersistenceFailure(
          operation: 'egress_complete',
          reason: 'write_failed',
          at: DateTime.utc(2026, 10, 1, 12, 0),
        ),
        recordingFailure: RuntimePersistenceFailure(
          operation: 'usage',
          reason: 'write_failed',
          at: DateTime.utc(2026, 10, 1, 12, 1),
        ),
      );
      var restarted = false;
      final controller = await _mountShell(
        tester,
        api: api,
        section: WorkbenchSection.environments,
        restartRuntime: () async {
          restarted = true;
        },
      );

      // Highest priority notice (storage failure) is shown; secondary notices
      // fold behind `+{count} more`.
      expect(find.byKey(const Key('runtime-storage-failure')), findsOneWidget);
      expect(find.byKey(const Key('runtime-recording-failure')), findsNothing);
      expect(
        find.byKey(const Key('attention-slot-toggle-more')),
        findsOneWidget,
      );
      expect(find.text('Needs attention'), findsOneWidget);
      expect(find.text('Open storage settings'), findsOneWidget);
      if (kIsWeb) {
        expect(find.text('Restart Runtime'), findsNothing);
        expect(find.text('Retry'), findsOneWidget);
      } else {
        expect(find.text('Restart Runtime'), findsOneWidget);
      }

      // Expanding `+more` reveals recording failure and waiting approvals.
      await tester.tap(find.byKey(const Key('attention-slot-toggle-more')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('runtime-recording-failure')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('approval-attention-slot')), findsOneWidget);

      if (!kIsWeb) {
        // Clicking Restart Runtime asks for confirmation first and explains
        // impact on running agents.
        await tester.tap(find.text('Restart Runtime'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('restart-runtime-confirm-dialog')),
          findsOneWidget,
        );
        expect(find.text('Restart ViberMate Runtime?'), findsOneWidget);
        expect(restarted, isFalse);

        await tester.tap(find.byKey(const Key('restart-runtime-confirm')));
        await tester.pumpAndSettle();
        expect(restarted, isTrue);
      }

      // Open storage settings navigates to Settings › Safety and data.
      await tester.tap(find.text('Open storage settings'));
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.settings);
      expect(
        controller.settingsDestinations[controller.settingsTab],
        SettingsDestination.safety,
      );
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B11 shell-4: remote runtime offers Retry and host guidance instead of Restart Runtime',
    (tester) async {
      final api = _ControllableApi();
      final base = await api.loadRuntimeStatus();
      api.overrideStatus = _statusCopy(
        base,
        ready: false,
        state: 'proxy_stopped',
        storageFailure: RuntimePersistenceFailure(
          operation: 'egress_complete',
          reason: 'write_failed',
          at: DateTime.utc(2026, 10, 1, 12, 0),
        ),
      );
      final controller = await _mountShell(
        tester,
        api: api,
        terminalManagement: false,
        runtimeTarget: 'https://ops.example.test:9666',
        section: WorkbenchSection.environments,
      );

      expect(find.byKey(const Key('runtime-storage-failure')), findsOneWidget);
      expect(find.text('Restart Runtime'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect(
        find.textContaining(
          'Ask whoever runs ViberMate on ops.example.test to restart it.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('workbench-brand-location')), findsOneWidget);
      expect(find.text('ops.example.test'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B11 shell-1: connection loss shows Reconnecting after 15s, keeps data visible, adds Restart after 60s, and clears on recovery',
    (tester) async {
      var now = DateTime(2026, 10, 1, 14, 0, 0);
      final api = _ControllableApi();
      final controller = await _mountShell(
        tester,
        api: api,
        section: WorkbenchSection.environments,
        clock: () => now,
        restartRuntime: () async {},
      );

      expect(controller.connectionStale, isFalse);
      expect(controller.lastSyncedAt, isNotNull);
      expect(find.byKey(const Key('environment-row-work')), findsOneWidget);
      expect(find.textContaining('Running · v'), findsOneWidget);

      // Fail polls and advance fake clock.
      api.failStatus = true;
      api.failDashboard = true;
      await tester.pump(const Duration(seconds: 5));
      expect(controller.consecutivePollFailures, greaterThanOrEqualTo(1));
      expect(controller.connectionStale, isFalse);

      // Advance 16 seconds on the failure clock so the 1s ticker marks stale.
      now = now.add(const Duration(seconds: 16));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(controller.connectionStale, isTrue);
      expect(controller.connectionStaleLong, isFalse);
      expect(find.byKey(const Key('runtime-connection-lost')), findsOneWidget);
      expect(find.text('Reconnecting…'), findsOneWidget);
      expect(find.text('Retry now'), findsOneWidget);
      expect(find.text('Restart Runtime'), findsNothing);
      // Existing data stays visible while stale.
      expect(find.byKey(const Key('environment-row-work')), findsOneWidget);

      // Advance past 60s on desktop to surface Restart Runtime.
      now = now.add(const Duration(seconds: 50));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(controller.connectionStaleLong, isTrue);
      expect(
        find.text('Restart Runtime'),
        kIsWeb ? findsNothing : findsOneWidget,
      );

      // Recover and confirm staleness clears.
      api.failStatus = false;
      api.failDashboard = false;
      now = now.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(controller.connectionStale, isFalse);
      expect(controller.consecutivePollFailures, 0);
      expect(find.byKey(const Key('runtime-connection-lost')), findsNothing);
      expect(find.textContaining('Running · v'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B11 shell-2: sidebar pill, dark/light rail badge contrast, slot dedupe, settings switch, and shell bridge',
    (tester) async {
      final api = _ControllableApi();
      final bridge = _RecordingShellBridge();
      final controller = await _mountShell(
        tester,
        api: api,
        size: const Size(1440, 900),
        section: WorkbenchSection.environments,
        shellBridge: bridge,
      );

      // Labelled sidebar shows tinted '{count} waiting' pill and attention slot
      // on non-Approvals screens.
      expect(find.byKey(const Key('approval-attention')), findsOneWidget);
      expect(find.textContaining('waiting'), findsWidgets);
      expect(find.byKey(const Key('approval-attention-slot')), findsOneWidget);
      expect(bridge.badgeCounts, isNotEmpty);
      expect(bridge.badgeCounts.last, greaterThan(0));
      expect(bridge.activeRuns, isNotEmpty);

      // Hidden on Approvals screen itself.
      controller.selectSection(WorkbenchSection.network);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('approval-attention-slot')), findsNothing);

      // Settings › Preferences exposes the notification switch, defaulting on.
      controller.selectSection(WorkbenchSection.settings);
      await tester.pumpAndSettle();
      final toggleFinder = find.byKey(const Key('settings-notify-approvals'));
      expect(toggleFinder, findsOneWidget);
      expect(controller.notifyApprovals, isTrue);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(controller.notifyApprovals, isFalse);

      // Dark 1024px captioned rail badge uses dark ink (#1A1205) on warning.
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          darkTheme: ViberTheme.dark(),
          themeMode: ThemeMode.dark,
          home: WorkbenchShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      final badgeText = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('approval-attention')),
          matching: find.byType(Text),
        ),
      );
      expect(badgeText.style?.color, const Color(0xFF1A1205));
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B11 shell-5 & shell-10: captioned rail at 1024, menu drawer at 390, brand location, footer popover, and copyable Instance ID',
    (tester) async {
      final api = _ControllableApi();
      final controller = await _mountShell(
        tester,
        api: api,
        previewMode: true,
        size: const Size(1440, 900),
      );

      // Brand row shows Sample data in preview mode; footer shows plain status.
      expect(find.byKey(const Key('workbench-brand-location')), findsOneWidget);
      expect(find.text('Sample data'), findsOneWidget);
      expect(find.textContaining('Running · v'), findsOneWidget);
      expect(find.textContaining('preview-instance'), findsNothing);

      // Footer popover shows location, updated time, and Open Settings.
      await tester.tap(find.byKey(const Key('workbench-footer-status')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('runtime-status-popover')), findsOneWidget);
      expect(find.textContaining('Updated '), findsOneWidget);
      await tester.tap(find.byKey(const Key('runtime-status-open-settings')));
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.settings);

      // Instance ID moved to Settings › Version and updates as a copyable value.
      expect(find.byKey(const Key('updates-instance-id')), findsOneWidget);
      expect(find.byKey(const Key('updates-instance-id-copy')), findsOneWidget);

      // 1024px shows captioned rail with Watch/Control and short captions.
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      await tester.pumpAndSettle();
      expect(find.text('Watch'), findsOneWidget);
      expect(find.text('Control'), findsOneWidget);
      expect(find.text('Exits'), findsOneWidget);

      // 390px shows 52px icon rail with ≡ Menu button opening labelled drawer.
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('workbench-nav-menu-button')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('workbench-nav-menu-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workbench-nav-drawer')), findsOneWidget);
      expect(find.text('Network exits'), findsOneWidget);
      // Selecting a destination in the drawer navigates and closes the drawer.
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('workbench-nav-drawer')),
          matching: find.byKey(const Key('workbench-tab-network-exits')),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.networkExits);
      expect(find.byKey(const Key('workbench-nav-drawer')), findsNothing);
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B11 shell-7: MaterialApp locale and bootstrap wording follow stored Chinese preference on English OS',
    (tester) async {
      final store = MemoryWorkbenchPreferencesStore(
        encoded: const WorkbenchPreferences(
          language: AppLanguage.simplifiedChinese,
          section: WorkbenchSection.captures,
        ).encode(),
      );
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ViberMateApp(
          previewMode: true,
          preferChinese: false,
          preferencesStore: store,
        ),
      );
      await tester.pumpAndSettle();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(
        app.locale,
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
      );
      expect(find.text('示例数据'), findsOneWidget);
      expect(find.textContaining('运行中 · v'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B11 shell-8 & shell-9: shortcuts navigate ⌘1-⌘7/⌘K and manual refresh reloads Scripts and Network exits with 2s check mark',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final api = _ControllableApi();
      final controller = await _mountShell(
        tester,
        api: api,
        size: const Size(1440, 900),
      );

      // ⌘2 -> Approvals, ⌘6 -> Scripts, ⌘7 -> Network exits.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.network);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit6);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.codeLibrary);
      final readsBeforeScriptRefresh = api.codeLibraryReads;

      // Press ⌘R on Scripts -> reloads script catalog and shows check icon.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(api.codeLibraryReads, greaterThan(readsBeforeScriptRefresh));
      expect(controller.manualRefreshRecentlySucceeded, isTrue);
      expect(find.byIcon(Icons.check), findsOneWidget);
      // After 2 seconds the check mark reverts to refresh.
      await tester.pump(const Duration(seconds: 3));
      expect(controller.manualRefreshRecentlySucceeded, isFalse);

      // Navigate to Network exits via ⌘7 and trigger manual refresh.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.networkExits);
      final readsBeforeExitRefresh = api.egressProfileReads;
      await controller.refresh(manual: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(api.egressProfileReads, greaterThan(readsBeforeExitRefresh));
      await tester.pump(const Duration(seconds: 3));

      // ⌘K opens Search requests from Network exits.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.text('Search requests'), findsWidgets);
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B11 shell-8: non-Apple desktop shortcuts use Ctrl instead of Meta',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      final api = _ControllableApi();
      final controller = await _mountShell(
        tester,
        api: api,
        size: const Size(1440, 900),
      );
      expect(find.text('Ctrl+K'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.environments);
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
