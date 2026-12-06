import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/provider_accounts_view.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

void main() {
  for (final language in [AppLanguage.english, AppLanguage.simplifiedChinese]) {
    for (final isChatGPT in [true, false]) {
      testWidgets('account guidance $language ChatGPT=$isChatGPT', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(
          Size(language == AppLanguage.english ? 1050 : 390, 800),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = PreviewControlApi();
        addTearDown(api.close);
        final endpoint = await api.createUpstreamEndpoint(
          id: 'target.test',
          displayName: 'Test service',
          origin: isChatGPT ? 'https://chatgpt.com' : 'https://api.openai.com',
          backendProtocols: ['openai_responses'],
        );
        await api.createProviderAccount(
          id: 'account.test',
          displayName: 'Test account',
          upstreamEndpointId: endpoint.id,
          kind: 'bearer_token',
          secret: 'synthetic-not-a-real-token',
          headerPolicy: const ProviderAccountHeaderPolicy(),
        );
        final controller = WorkbenchController(
          api: api,
          terminalCommands: PreviewTerminalCommandService(),
          previewMode: true,
          closeRuntime: api.close,
        );
        addTearDown(controller.dispose);
        await controller.initialize();
        controller.selectEndpoint(endpoint.id);
        final copy = AppCopy.forLanguage(language);
        await tester.pumpWidget(
          MaterialApp(
            theme: ViberTheme.dark(),
            home: Scaffold(
              body: ProviderAccountsView(controller: controller, copy: copy),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('provider-accounts-search')),
          'Test account',
        );
        await tester.pumpAndSettle();
        for (final action in [
          'provider-accounts-add',
          'account-update-account.test',
        ]) {
          final button = find.byKey(Key(action));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
          if (action == 'provider-accounts-add') {
            expect(find.byKey(const Key('codex-oauth-start')), findsOneWidget);
            await tester.tap(find.byKey(const Key('account-entry-manual')));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const Key('account-editor-service')));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Test service').last);
            await tester.pumpAndSettle();
          }
          expect(
            find.byKey(const Key('account-editor-chatgpt-hint')),
            isChatGPT ? findsOneWidget : findsNothing,
          );
          if (isChatGPT) {
            expect(
              find.text(copy('routes.account.chatgpt_hint')),
              findsOneWidget,
            );
          }
          final secret = tester.widget<TextFormField>(
            find.byKey(const Key('account-editor-secret')),
          );
          expect(secret.controller!.text, isEmpty);
          expect(find.text('synthetic-not-a-real-token'), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        controller.dispose();
      });
    }
  }

  testWidgets('Codex OAuth import is distinct and shows only safe identity', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = PreviewControlApi();
    addTearDown(api.close);
    const authJSON =
        '{"auth_mode":"chatgpt","tokens":{"id_token":"id-private","access_token":"access-private","refresh_token":"refresh-private","account_id":"workspace-42"},"last_refresh":"2026-09-21T11:00:00Z"}';
    await api.createProviderAccount(
      id: 'account.codex.work',
      displayName: 'Codex Work',
      upstreamEndpointId: 'target.codex.official',
      kind: 'codex_oauth',
      secret: '',
      codexAuthJson: authJSON,
      headerPolicy: const ProviderAccountHeaderPolicy(),
    );
    final controller = WorkbenchController(
      api: api,
      terminalCommands: PreviewTerminalCommandService(),
      previewMode: true,
      closeRuntime: api.close,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.selectEndpoint('target.codex.official');
    final copy = AppCopy.forLanguage(AppLanguage.english);
    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.dark(),
        home: Scaffold(
          body: ProviderAccountsView(controller: controller, copy: copy),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('provider-accounts-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('codex-oauth-start')), findsOneWidget);
    await tester.tap(find.byKey(const Key('account-entry-import')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account-editor-load-auth-json')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('account-editor-codex-auth-json')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('account-editor-secret')), findsNothing);
    expect(
      find.byKey(const Key('account-editor-codex-ownership')),
      findsOneWidget,
    );
    expect(find.text('refresh-private'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('account-update-account.codex.work')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account-editor-codex-profile')),
      findsOneWidget,
    );
    expect(find.textContaining('workspace-42'), findsWidgets);
    expect(find.text('access-private'), findsNothing);
    expect(find.text('refresh-private'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    controller.dispose();
  });
}
