import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/api/provider_origin.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/endpoints_view.dart';
import 'package:vibermate_app/features/workbench/provider_account_editor.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/features/workbench/workbench_shell.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

void main() {
  test(
    'suggestCanonicalProviderOrigin fixes trailing noise without stripping path',
    () {
      expect(
        suggestCanonicalProviderOrigin('https://relay.example.com/'),
        'https://relay.example.com',
      );
      expect(
        suggestCanonicalProviderOrigin('https://relay.example.com:443/v1/'),
        'https://relay.example.com/v1',
      );
      expect(
        suggestCanonicalProviderOrigin(
          'https://relay.example.com/v1?foo=bar#baz',
        ),
        'https://relay.example.com/v1',
      );
      expect(
        suggestCanonicalProviderOrigin('http://127.0.0.1:80/v1/'),
        'http://127.0.0.1/v1',
      );
      expect(
        suggestCanonicalProviderOrigin('https://relay.example.com/v1'),
        isNull,
      );
      expect(
        suggestCanonicalProviderOrigin('https://relay.example.com'),
        isNull,
      );
      expect(suggestCanonicalProviderOrigin('not-a-url'), isNull);
    },
  );

  testWidgets(
    'accounts-1: adding an account links by default, unticking stays unlinked, and in-place link targets matching service only',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi(seedCaptures: false);
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          language: AppLanguage.english,
          section: WorkbenchSection.providerAccounts,
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: WorkbenchShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Open Add account from header -> defaults to ChatGPT sign-in with checkbox ticked.
      await tester.tap(find.byKey(const Key('provider-accounts-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('codex-oauth-start')), findsOneWidget);
      expect(
        find.byKey(const Key('account-editor-link-on-create')),
        findsOneWidget,
      );

      // Switch to API key or token, pick Anthropic API, create linked by default.
      await tester.tap(find.byKey(const Key('account-entry-manual')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-editor-service')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anthropic API').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account-editor-kind-hint')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('account-editor-name')),
        'B08 Linked Key',
      );
      await tester.enterText(
        find.byKey(const Key('account-editor-secret')),
        'sk-ant-b08-linked',
      );
      await tester.tap(find.byKey(const Key('account-editor-save')));
      await tester.pumpAndSettle();
      // Let the 2s highlight timer expire cleanly.
      await tester.pump(const Duration(seconds: 3));

      final linked = controller.data!.accounts.singleWhere(
        (a) => a.displayName == 'B08 Linked Key',
      );
      expect(linked.linkedEndpointIds, ['target.anthropic.official']);
      expect(controller.inventoryNotice, 'account_created_linked');
      expect(find.text('Open Routing'), findsOneWidget);

      // Create an unlinked OpenAI account by unticking the checkbox.
      await tester.tap(find.byKey(const Key('provider-accounts-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-entry-manual')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-editor-service')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI API').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-editor-link-on-create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('account-editor-name')),
        'B08 Unlinked Key',
      );
      await tester.enterText(
        find.byKey(const Key('account-editor-secret')),
        'sk-openai-b08-unlinked',
      );
      await tester.tap(find.byKey(const Key('account-editor-save')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));

      final unlinked = controller.data!.accounts.singleWhere(
        (a) => a.displayName == 'B08 Unlinked Key',
      );
      expect(unlinked.linkedEndpointIds, isEmpty);

      // Select Anthropic as selectedEndpointId; in-place link on OpenAI account
      // MUST still offer 'Link to OpenAI API', never Anthropic API.
      controller.selectEndpoint('target.anthropic.official');
      await tester.enterText(
        find.byKey(const Key('provider-accounts-search')),
        'B08 Unlinked Key',
      );
      await tester.pumpAndSettle();
      expect(find.text('Link to OpenAI API'), findsOneWidget);
      await tester.tap(
        find.byKey(Key('provider-account-service-${unlinked.id}')),
      );
      await tester.pumpAndSettle();
      // Link dialog opened in place for OpenAI API without leaving Accounts.
      expect(controller.section, WorkbenchSection.providerAccounts);
      expect(find.byKey(Key('account-link-${unlinked.id}')), findsOneWidget);
      await tester.tap(find.byKey(Key('account-link-${unlinked.id}')));
      await tester.pumpAndSettle();
      expect(
        controller.data!.accounts
            .singleWhere((a) => a.id == unlinked.id)
            .linkedEndpointIds,
        ['target.openai.official'],
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'accounts-beginner-1 and accounts-6: relay creation notice, empty state primary CTA, URL fix, and dirty guard',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi(seedCaptures: false);
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          language: AppLanguage.english,
          section: WorkbenchSection.routes,
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: WorkbenchShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Open Add service dialog, test URL fix + dirty discard guard.
      await tester.tap(find.byKey(const Key('endpoints-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('endpoint-editor-name')),
        'Orbit Relay',
      );
      await tester.enterText(
        find.byKey(const Key('endpoint-editor-origin')),
        'https://orbit.example.com/v1/',
      );
      await tester.pumpAndSettle();
      // Dirty Esc shows discard confirmation; Keep editing returns to form.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Discard this service?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();

      // One-click fix strips trailing slash while keeping /v1.
      final fixButton = find.byKey(const Key('endpoint-editor-origin-fix'));
      expect(fixButton, findsOneWidget);
      expect(find.text('Use https://orbit.example.com/v1'), findsOneWidget);
      await tester.tap(fixButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('endpoint-editor-protocol-anthropic_messages')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('endpoint-editor-save')));
      await tester.pumpAndSettle();

      // New service notice has Add account action, and empty state leads with Add account for Orbit Relay.
      expect(
        find.textContaining('Service created. Next, add an account for it'),
        findsOneWidget,
      );
      expect(find.text('Add account for Orbit Relay'), findsOneWidget);

      // Opening Link account shows incompatible explanation + Add account for Orbit Relay CTA.
      await tester.tap(find.byKey(const Key('accounts-link')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('account-link-none-compatible')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('account-link-add-for-service')),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'accounts-3 and accounts-beginner-5: row statuses and state-driven actions match account health',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final copy = AppCopy.forLanguage(AppLanguage.english);
      ProviderAccount makeAccount({
        required String id,
        required String kind,
        required String credentialState,
        bool automaticRefresh = true,
        String? oauthState,
      }) => ProviderAccount(
        id: id,
        displayName: id,
        credentialOrigin: kind == 'codex_oauth'
            ? 'https://chatgpt.com'
            : 'https://api.openai.com',
        linkedEndpointIds: const ['target.codex.official'],
        associationRevision: 1,
        kind: kind,
        realmId: 'openai',
        state: 'active',
        revision: 1,
        credentialState: credentialState,
        credentialEpoch: 1,
        setHeaderNames: const [],
        deleteHeaderNames: const [],
        settingsRevision: 1,
        automaticRefresh: automaticRefresh,
        supportsAutomaticRefresh: kind == 'codex_oauth',
        codexOAuth: oauthState == null
            ? null
            : CodexOAuthAccount(
                chatgptAccountId: 'ws-$id',
                email: '$id@example.test',
                userId: 'u-$id',
                planType: 'plus',
                fedRamp: false,
                expiresAt: DateTime.utc(2030),
                lastRefresh: DateTime.utc(2026),
                state: oauthState,
              ),
      );

      final readyOAuth = makeAccount(
        id: 'oauth-ready',
        kind: 'codex_oauth',
        credentialState: 'ready',
        oauthState: 'ready',
      );
      final dueAutoOn = makeAccount(
        id: 'oauth-due-on',
        kind: 'codex_oauth',
        credentialState: 'ready',
        automaticRefresh: true,
        oauthState: 'refresh_due',
      );
      final dueAutoOff = makeAccount(
        id: 'oauth-due-off',
        kind: 'codex_oauth',
        credentialState: 'ready',
        automaticRefresh: false,
        oauthState: 'refresh_due',
      );
      final expired = makeAccount(
        id: 'oauth-expired',
        kind: 'codex_oauth',
        credentialState: 'ready',
        oauthState: 'reconnect_required',
      );
      final missingKey = makeAccount(
        id: 'key-missing',
        kind: 'bearer_token',
        credentialState: 'credential_missing',
      );
      final unavailableKey = makeAccount(
        id: 'key-unavail',
        kind: 'bearer_token',
        credentialState: 'credential_unavailable',
      );

      var renewed = false;
      var retried = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: ListView(
              children: [
                for (final account in [
                  readyOAuth,
                  dueAutoOn,
                  dueAutoOff,
                  expired,
                  missingKey,
                  unavailableKey,
                ])
                  ProviderAccountRow(
                    account: account,
                    compact: false,
                    copy: copy,
                    busy: false,
                    showServiceColumn: false,
                    onReplace: () {},
                    onDelete: () {},
                    onSignInAgain: () {},
                    onRenewNow: () => renewed = true,
                    onRetryUnavailable: () => retried = true,
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Ready OAuth shows Credential ready and NO Sign in again button.
      expect(find.text('Credential ready'), findsOneWidget);
      expect(
        find.byKey(const Key('account-sign-in-again-oauth-ready')),
        findsNothing,
      );
      // refresh_due with Keep signed in ON -> status only, no Renew now.
      expect(
        find.byKey(const Key('account-renew-now-oauth-due-on')),
        findsNothing,
      );
      // refresh_due with Keep signed in OFF -> Renew now button.
      expect(
        find.byKey(const Key('account-renew-now-oauth-due-off')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('account-renew-now-oauth-due-off')),
      );
      expect(renewed, isTrue);
      // reconnect_required -> Sign in expired + Sign in again.
      expect(find.text('Sign-in expired'), findsOneWidget);
      expect(
        find.byKey(const Key('account-sign-in-again-oauth-expired')),
        findsOneWidget,
      );
      // credential_missing -> Saved key is missing + Replace.
      expect(find.text('Saved key is missing'), findsOneWidget);
      expect(
        find.byKey(const Key('account-replace-missing-key-missing')),
        findsOneWidget,
      );
      // credential_unavailable -> Can't read the saved key right now + Try again.
      expect(find.text("Can't read the saved key right now"), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('account-retry-unavailable-key-unavail')),
      );
      expect(retried, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'accounts-7: deleting a service with linked accounts shows blockers by name with Delete disabled',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi(seedCaptures: false);
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          language: AppLanguage.english,
          section: WorkbenchSection.routes,
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      controller.selectEndpoint('target.anthropic.official');
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: AnimatedBuilder(
              animation: controller,
              builder: (_, _) => EndpointsView(
                controller: controller,
                copy: AppCopy.forLanguage(AppLanguage.english),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final linkedCount = controller.data!.accounts
          .where((a) => a.isLinkedTo('target.anthropic.official'))
          .length;
      expect(linkedCount, greaterThan(0));
      await tester.tap(find.byKey(const Key('endpoint-delete')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Linked accounts: $linkedCount. Unlink them on this page first.',
        ),
        findsOneWidget,
      );
      final confirm = tester.widget<FilledButton>(
        find.byKey(const Key('deletion-confirm')),
      );
      expect(confirm.onPressed, isNull);
      await tester.tap(find.byKey(const Key('deletion-cancel')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'accounts-8, accounts-beginner-4 and accounts-12: collapsed headers, routing usage links, and Codex-style quota labels',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi(seedCaptures: false);
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          language: AppLanguage.english,
          section: WorkbenchSection.providerAccounts,
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: WorkbenchShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Quota cell renders Codex-style window limit titles & '1 reset available' chip.
      expect(find.textContaining('5-hour limit'), findsWidgets);
      expect(find.textContaining('% used'), findsWidgets);
      expect(find.text('1 reset available'), findsWidgets);

      // Routing usage line appears on row and clicking a routing set opens Routing on it.
      expect(find.text('Used by'), findsWidgets);
      await tester.tap(find.byKey(const Key('provider-accounts-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-entry-manual')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-editor-service')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI API').last);
      await tester.pumpAndSettle();
      // Custom headers start collapsed for a new OpenAI key.
      expect(
        find.byKey(const Key('account-editor-headers-toggle')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('account-header-add-set')), findsNothing);
      await tester.tap(find.byKey(const Key('account-editor-headers-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account-header-add-set')), findsOneWidget);
      expect(find.text('Set headers'), findsOneWidget);

      // Switch to ChatGPT service -> ChatGPT bearer hint auto-opens headers.
      final headersToggle = find.byKey(
        const Key('account-editor-headers-toggle'),
      );
      await tester.ensureVisible(headersToggle);
      await tester.pumpAndSettle();
      await tester.tap(headersToggle);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account-header-add-set')), findsNothing);
      await tester.ensureVisible(
        find.byKey(const Key('account-editor-service')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-editor-service')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ChatGPT').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('account-editor-chatgpt-hint')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('account-header-add-set')), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.pump();
    },
  );
}
