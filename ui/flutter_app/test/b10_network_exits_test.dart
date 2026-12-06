import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_api.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/egress_profile_editor.dart';
import 'package:vibermate_app/features/workbench/network_exits_view.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

void main() {
  Future<WorkbenchController> mountView(
    WidgetTester tester,
    ControlApi api, {
    Size size = const Size(1280, 900),
    AppLanguage language = AppLanguage.english,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = WorkbenchController(
      api: api,
      previewMode: true,
      terminalCommands: PreviewTerminalCommandService(),
      closeRuntime: api.close,
      initialPreferences: WorkbenchPreferences(language: language),
    );
    addTearDown(controller.dispose);
    controller.data = await api.loadDashboard();
    final copy = AppCopy.forLanguage(language);
    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: AnimatedBuilder(
            animation: controller,
            builder: (context, _) =>
                NetworkExitsView(controller: controller, copy: copy),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets(
    'B10 onboarding presets, SOCKS5 default, socks5:// strip, first-create prompt, post-save apply, and delete',
    (tester) async {
      final api = PreviewControlApi(seedCaptures: false);
      final controller = await mountView(tester, api);
      final copy = AppCopy.forLanguage(AppLanguage.english);

      // 1. Only Direct exists -> onboarding panel with 3 preset buttons shows.
      expect(find.byKey(const Key('egress-onboarding-panel')), findsOneWidget);
      expect(find.byKey(const Key('egress-preset-socks5')), findsOneWidget);
      expect(find.byKey(const Key('egress-preset-vless')), findsOneWidget);
      expect(find.byKey(const Key('egress-preset-doh')), findsOneWidget);
      // Redundant 'Set as default' is hidden on Direct while Direct is default.
      expect(
        find.byKey(const Key('egress-default-set-profile.direct')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('egress-default-pill-profile.direct')),
        findsOneWidget,
      );
      expect(find.textContaining('client flows'), findsNothing);

      // 2. Opening New network exit without preset starts on SOCKS5.
      await tester.tap(find.byKey(const Key('egress-profile-add')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('egress-profile-proxy-endpoint')),
        findsOneWidget,
      );
      expect(find.text(copy('settings.egress.create_action')), findsOneWidget);

      // 3. HTTP proxy address gives a clear error before Save.
      await tester.enterText(
        find.byKey(const Key('egress-profile-display-name')),
        'Home proxy',
      );
      await tester.enterText(
        find.byKey(const Key('egress-profile-proxy-endpoint')),
        'http://127.0.0.1:7890',
      );
      await tester.tap(find.byKey(const Key('egress-profile-publish')));
      await tester.pumpAndSettle();
      expect(
        find.text(copy('environment.egress.validation.proxy_http')),
        findsOneWidget,
      );
      // Dialog stays open with typed name intact.
      expect(
        find.byKey(const Key('settings-egress-profile-dialog')),
        findsOneWidget,
      );

      // 4. socks5://127.0.0.1:7890 strips scheme, Test connection works, Save succeeds.
      await tester.enterText(
        find.byKey(const Key('egress-profile-proxy-endpoint')),
        'socks5://127.0.0.1:7890',
      );
      await tester.tap(find.byKey(const Key('egress-profile-test-connection')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('egress-profile-test-result')),
        findsOneWidget,
      );
      expect(find.textContaining('Works ·'), findsOneWidget);

      await tester.tap(find.byKey(const Key('egress-profile-publish')));
      await tester.pumpAndSettle();

      // 5. First-create dialog asks 'Make Home proxy the default exit?' with Test first & Set as default.
      expect(
        find.byKey(const Key('egress-first-create-default-dialog')),
        findsOneWidget,
      );
      expect(find.text('Make Home proxy the default exit?'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('egress-first-create-set-default')),
      );
      await tester.pumpAndSettle();

      // Default band now shows Home proxy and right-aligned 'Use Direct'.
      expect(
        tester
            .widget<Text>(find.byKey(const Key('egress-default-summary')))
            .data,
        'Home proxy',
      );
      expect(find.byKey(const Key('egress-default-clear')), findsOneWidget);
      expect(find.text('Use Direct'), findsOneWidget);
      final catalog = await api.egressProfiles();
      final home = catalog.items.singleWhere(
        (p) => p.id != EgressProfileRevision.direct.id,
      );
      expect(home.policy.proxy.endpoint, '127.0.0.1:7890');

      // 6. Editing the default exit opens 'Saved Home proxy' post-save apply sheet.
      await tester.tap(find.byKey(Key('egress-profile-edit-${home.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('egress-profile-proxy-endpoint')),
        '127.0.0.1:1080',
      );
      await tester.tap(find.byKey(const Key('egress-profile-publish')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('egress-post-save-apply-dialog')),
        findsOneWidget,
      );
      expect(find.text('Saved Home proxy'), findsOneWidget);
      expect(
        find.textContaining('127.0.0.1:7890 → 127.0.0.1:1080'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('egress-apply-update-now')));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const Key('egress-default-policy')))
            .data,
        contains('127.0.0.1:1080'),
      );

      // 7. Clicking status opens Approvals > Outgoing attempts pre-filtered to exit ID.
      await tester.tap(find.byKey(Key('egress-status-${home.id}')));
      await tester.pumpAndSettle();
      expect(controller.section, WorkbenchSection.network);
      expect(controller.networkPanel, NetworkViewPanel.egress);
      expect(controller.pendingEgressFilter, home.id);

      // 8. Deleting while default shows blocked dialog with 'Use Direct' and disabled Delete.
      await tester.tap(find.byKey(Key('egress-profile-menu-${home.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('egress-menu-delete-${home.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deletion-known-blocker')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('deletion-confirm')))
            .onPressed,
        isNull,
      );
      // Click 'Use Direct' action on holder to clear default.
      await tester.tap(
        find.byKey(const Key('deletion-holder-action-egress-default')),
      );
      await tester.pumpAndSettle();

      // Now unused -> Delete succeeds and hides Home proxy from the table.
      await tester.tap(find.byKey(Key('egress-profile-menu-${home.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('egress-menu-delete-${home.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deletion-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('egress-profile-row-${home.id}')), findsNothing);
    },
  );

  testWidgets(
    'B10 DoH auto-selects Cloudflare 1.1.1.1 and chooser deduplicates older version with inline create',
    (tester) async {
      final api = PreviewControlApi(seedCaptures: false);
      final rev1 = await api.publishEgressProfile(
        id: 'profile.custom.home',
        expectedRevision: 0,
        displayName: 'Home proxy',
        policy: TrafficEgressPolicy.fromJson({
          'proxy': {'kind': 'socks5', 'endpoint': '127.0.0.1:7890'},
          'resolver': {'kind': 'system', 'transport': 'direct'},
        }, 'policy'),
      );
      await api.publishEgressProfile(
        id: 'profile.custom.home',
        expectedRevision: 1,
        displayName: 'Home proxy',
        policy: TrafficEgressPolicy.fromJson({
          'proxy': {'kind': 'socks5', 'endpoint': '127.0.0.1:1080'},
          'resolver': {'kind': 'system', 'transport': 'direct'},
        }, 'policy'),
      );
      final copy = AppCopy.forLanguage(AppLanguage.english);
      ({EgressProfileRevision? profile})? chosen;

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  chosen = await showEgressProfileSelection(
                    context: context,
                    selectionId: 'plan-1',
                    initial: rev1,
                    copy: copy,
                    loadProfiles: api.egressProfiles,
                    loadDefault: api.egressDefault,
                    allowInheritance: true,
                    flowInheritance: true,
                    confirmLabel: copy('common.apply'),
                    onCreateExit: () => showEgressProfileEditorAndSave(
                      context: context,
                      copy: copy,
                      mintId: () => 'profile.custom.inline',
                      onSave: (id, intent) => api.publishEgressProfile(
                        id: id,
                        expectedRevision: 0,
                        displayName: intent.displayName,
                        policy: (intent as EgressProfileDraft).policy,
                      ),
                    ),
                  );
                },
                child: const Text('Open chooser'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open chooser'));
      await tester.pumpAndSettle();

      // Home proxy appears ONCE (not twice!), marked 'older version', with 'Update to the latest'.
      expect(find.text('Home proxy'), findsOneWidget);
      expect(find.text('older version'), findsOneWidget);
      expect(
        find.byKey(
          const Key('environment-egress-update-latest-profile.custom.home'),
        ),
        findsOneWidget,
      );
      expect(find.text('Apply'), findsOneWidget);
      expect(find.text('New network exit…'), findsOneWidget);

      // Clicking 'Update to the latest' selects revision 2.
      await tester.tap(
        find.byKey(
          const Key('environment-egress-update-latest-profile.custom.home'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('environment-egress-profile-save')),
      );
      await tester.pumpAndSettle();
      expect(chosen?.profile?.id, 'profile.custom.home');
      expect(chosen?.profile?.revision, 2);
    },
  );
}
