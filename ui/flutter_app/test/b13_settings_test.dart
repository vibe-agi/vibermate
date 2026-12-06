import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/server_deployment_guide.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/features/workbench/workbench_shell.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

Future<WorkbenchController> _mountSettings(
  WidgetTester tester, {
  required bool server,
  required bool terminal,
  bool rootTrust = false,
  bool preview = true,
  AppLanguage language = AppLanguage.english,
  PreviewControlApi? api,
  String runtimeTarget = '127.0.0.1:9666',
  int initialTab = 0,
}) async {
  final source = api ?? PreviewControlApi();
  final controller = WorkbenchController(
    api: source,
    terminalCommands: PreviewTerminalCommandService(),
    previewMode: preview,
    serverManagement: server,
    terminalManagement: terminal,
    rootTrustManagement: rootTrust,
    runtimeTarget: runtimeTarget,
    closeRuntime: source.close,
    initialPreferences: WorkbenchPreferences(
      section: WorkbenchSection.settings,
      language: language,
    ),
  );
  await controller.initialize();
  if (initialTab > 0) controller.selectSettingsTab(initialTab);
  await tester.pumpWidget(
    MaterialApp(
      theme: ViberTheme.light(),
      home: WorkbenchShell(controller: controller),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _selectTab(WidgetTester tester, String tabKey) async {
  final tab = find.byKey(Key('settings-tab-$tabKey'));
  if (tab.evaluate().isNotEmpty) {
    await tester.tap(tab.first);
    await tester.pumpAndSettle();
    return;
  }
  await tester.tap(find.byKey(const Key('settings-section-picker')));
  await tester.pumpAndSettle();
  final option = switch (tabKey) {
    'general' => 'preferences',
    _ => tabKey,
  };
  await tester.tap(find.byKey(Key('settings-option-$option')).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'B13 settings-6, settings-7, settings-8: Safety order, storage summary, '
    'loopback connection security, and isolated red archive deletion',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = await _mountSettings(
        tester,
        server: true,
        terminal: true,
        rootTrust: true,
        runtimeTarget: '127.0.0.1:9666',
      );
      controller.serverAccess = const RuntimeServerAccess(
        transport: 'http',
        authentication: 'runtime_user_password',
        sessionPolicy: 'reusable_until_logout_disable_or_expiry',
        targets: ['127.0.0.1:9666'],
      );
      await _selectTab(tester, 'safety');

      // settings-8: on Mac app, Certificate -> Storage -> Connection security -> Delete all.
      final certTop = tester
          .getTopLeft(find.byKey(const Key('root-ca-settings-panel')))
          .dy;
      final storageTop = tester
          .getTopLeft(find.byKey(const Key('storage-disclosure-panel')))
          .dy;
      expect(certTop, lessThan(storageTop));

      // settings-7: summary line + 4 visible disclosures; SQLite metrics hidden.
      expect(find.byKey(const Key('storage-summary-line')), findsOneWidget);
      expect(
        find.textContaining('ViberMate data on this Mac: 201.0 MiB'),
        findsOneWidget,
      );
      expect(find.textContaining('not encrypted at rest'), findsOneWidget);
      expect(find.textContaining('stored as sent'), findsOneWidget);
      expect(find.byKey(const Key('storage-capacity')), findsNothing);
      expect(
        find.textContaining('3 requests and 12 raw HTTP records'),
        findsOneWidget,
      );

      // Expand Technical details -> paths and SQLite metrics appear.
      final detailsToggle = find.byKey(
        const Key('storage-technical-details-toggle'),
      );
      await Scrollable.ensureVisible(
        tester.element(detailsToggle),
        alignment: 0.4,
      );
      await tester.pumpAndSettle();
      await tester.tap(detailsToggle);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('storage-capacity')), findsOneWidget);

      // Scroll to Connection security (below Storage on Mac app).
      final safetyScroll = find.descendant(
        of: find.byKey(const Key('settings-safety-scroll')),
        matching: find.byType(Scrollable),
      );
      final connPanel = find.byKey(
        const Key('server-connection-settings-panel'),
      );
      await tester.scrollUntilVisible(
        connPanel,
        240,
        scrollable: safetyScroll.first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Connection security'), findsOneWidget);
      expect(find.text('Local HTTP'), findsOneWidget);
      expect(
        find.byKey(const Key('server-connection-local-http-note')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('server-connection-open-remote')),
        findsOneWidget,
      );
      // settings-8: HTTP deployment note is reachable for loopbackHttp.
      await tester.tap(find.byKey(const Key('server-connection-details')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('HTTP has no server certificate.'),
        findsOneWidget,
      );

      // settings-6: Delete all recorded data sits alone at bottom, in red,
      // with plain counts and red confirm button.
      final deleteSection = find.byKey(const Key('storage-delete-all-section'));
      await tester.scrollUntilVisible(
        deleteSection,
        240,
        scrollable: safetyScroll.first,
      );
      await tester.pumpAndSettle();
      final clearTrigger = find.byKey(const Key('storage-clear-archive'));
      expect(find.text('Delete all recorded data…'), findsOneWidget);
      await tester.tap(clearTrigger);
      await tester.pumpAndSettle();
      expect(find.text('Delete all recorded data?'), findsOneWidget);
      expect(
        find.textContaining(
          'Deletes 20 sessions with all their requests, usage and approvals.',
        ),
        findsOneWidget,
      );
      final confirmButton = tester.widget<FilledButton>(
        find.byKey(const Key('deletion-confirm')),
      );
      expect(
        confirmButton.style?.backgroundColor?.resolve(<WidgetState>{}),
        ViberColors.light.danger,
      );
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      // Routine cleanup uses non-destructive confirm style.
      final cleanupTrigger = find.byKey(const Key('storage-cleanup-expired'));
      await tester.scrollUntilVisible(
        cleanupTrigger,
        -240,
        scrollable: safetyScroll.first,
      );
      await tester.pumpAndSettle();
      await tester.tap(cleanupTrigger);
      await tester.pumpAndSettle();
      final cleanupConfirm = tester.widget<FilledButton>(
        find.byKey(const Key('deletion-confirm')),
      );
      expect(
        cleanupConfirm.style?.backgroundColor?.resolve(<WidgetState>{}),
        isNot(ViberColors.light.danger),
      );
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B13 settings-5, settings-10, settings-design-3: Owner policy read-only, '
    'Add user opens chooser, labelled actions + overflow menu, Mac empty state',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Part 1: Mac empty state says no account needed & uses outlined Create owner.
      final emptyApi = PreviewControlApi(seedRuntimeUsers: false);
      final emptyController = await _mountSettings(
        tester,
        server: true,
        terminal: true,
        api: emptyApi,
      );
      await _selectTab(tester, 'users');
      expect(
        find.byKey(const Key('runtime-users-empty-local')),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          "You don't need an account to use ViberMate on this Mac.",
        ),
        findsOneWidget,
      );
      expect(
        tester.widget(find.byKey(const Key('runtime-user-add'))),
        isA<OutlinedButton>(),
      );
      emptyController.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // Part 2: Seeded owner + adding a new member triggers chooser + notices.
      final api = PreviewControlApi();
      final controller = await _mountSettings(
        tester,
        server: true,
        terminal: true,
        api: api,
      );
      await _selectTab(tester, 'users');
      final owner = controller.runtimeUsers!.single;

      // Owner row shows StatusPill + Access and alerts + overflow menu.
      expect(
        find.byKey(Key('runtime-user-status-${owner.id}')),
        findsOneWidget,
      );
      expect(find.text('Access and alerts'), findsOneWidget);
      expect(find.byKey(Key('runtime-user-more-${owner.id}')), findsOneWidget);

      // Owner policy dialog shows read-only owner line and NO checkbox warning.
      await tester.tap(find.byKey(Key('runtime-user-policy-${owner.id}')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('runtime-user-policy-owner-all')),
        findsOneWidget,
      );
      expect(find.text('Owner: can use every routing set'), findsOneWidget);
      expect(find.byKey(const Key('runtime-user-policy-all')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Add a new member -> dialog titled 'Add user', then immediately opens
      // 'Choose what bob can use'. Skipping leaves amber warning + Choose routing sets.
      await tester.tap(find.byKey(const Key('runtime-user-add')));
      await tester.pumpAndSettle();
      expect(find.text('Add user'), findsWidgets);
      await tester.enterText(
        find.byKey(const Key('runtime-user-username')),
        'bob',
      );
      await tester.enterText(
        find.byKey(const Key('runtime-user-password')),
        'strong-pass-123',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('runtime-user-create')));
      await tester.pumpAndSettle();

      // Immediately opens 'Choose what bob can use'.
      expect(find.text('Choose what bob can use'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Dismissible notice + amber 'Can't start sessions yet' + inline button.
      expect(find.byKey(const Key('runtime-users-feedback')), findsOneWidget);
      expect(find.text('bob was added.'), findsOneWidget);
      expect(find.text("Can't start sessions yet"), findsOneWidget);
      expect(find.text('Choose routing sets'), findsOneWidget);

      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B13 settings-design-6, settings-14, settings-design-5: Narrow Settings '
    'omits duplicate pane title, monoStyle bundles LiberationMono, and '
    'Let\'s Encrypt terms renders as link with open_in_new',
    (tester) async {
      // settings-14: bundled OFL monospace fallback present after Menlo.
      expect(monoStyle.fontFamily, 'Menlo');
      expect(monoStyle.fontFamilyFallback, contains('LiberationMono'));

      // settings-design-6 at 390 px: picker + (i), no duplicate pane header.
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final narrowController = await _mountSettings(
        tester,
        server: true,
        terminal: true,
      );
      expect(find.byKey(const Key('settings-section-picker')), findsOneWidget);
      expect(find.byKey(const Key('settings-section-help')), findsOneWidget);
      // 'Preferences' appears in the picker, not duplicated in a pane header.
      expect(find.text('Preferences'), findsOneWidget);
      narrowController.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // settings-design-6 at 800 px: tab bar + (i), no duplicate pane header.
      await tester.binding.setSurfaceSize(const Size(800, 768));
      final midController = await _mountSettings(
        tester,
        server: true,
        terminal: true,
      );
      expect(find.byKey(const Key('settings-tab-general')), findsOneWidget);
      expect(find.byKey(const Key('settings-section-help')), findsOneWidget);
      expect(find.text('Preferences'), findsOneWidget);
      midController.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // settings-design-5: Let's Encrypt terms link shows Icons.open_in_new.
      await tester.binding.setSurfaceSize(const Size(800, 900));
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ServerDeploymentGuide(
                copy: AppCopy.forLanguage(AppLanguage.english),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('server-deployment-open')));
      await tester.pumpAndSettle();
      final terms = find.byKey(const Key('deployment-read-terms'));
      expect(terms, findsOneWidget);
      expect(
        find.descendant(of: terms, matching: find.byIcon(Icons.open_in_new)),
        findsOneWidget,
      );
    },
  );
}
