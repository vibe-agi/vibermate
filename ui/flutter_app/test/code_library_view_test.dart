import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_api.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/account_selector_editor.dart';
import 'package:vibermate_app/features/workbench/built_in_script_templates.g.dart';
import 'package:vibermate_app/features/workbench/code_library_view.dart';
import 'package:vibermate_app/features/workbench/script_settings_helper.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

import 'code_library_contract.dart';

const _protocolLabels = <String, String>{
  'anthropic_messages': 'Claude Code · Anthropic Messages',
  'openai_responses': 'Codex · OpenAI Responses',
  'openai_chat': 'OpenAI Chat · Chat Completions',
};

const _transformLabels = <String, String>{
  'localIdentity': 'Hide local identity',
  'clientMetadata': 'Replace client metadata',
  'agentIds': 'Hide agent IDs',
  'blockSecrets': 'Block secret leakage',
  'privateContacts': 'Hide email and private IP',
  'turnTime': 'Show request time',
  'replyLanguage': 'Set default reply language',
  'workspaceRules': 'Apply Workspace rules',
  'responseModel': 'Show actual response model',
};

void main() {
  for (final starter in transformSourceContracts.entries) {
    for (final protocol in starter.value.entries) {
      testWidgets(
        '${starter.key} exposes exact ${protocol.key} source in the public editor',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(820, 760));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final api = PreviewControlApi();
          final controller = WorkbenchController(
            api: api,
            terminalCommands: PreviewTerminalCommandService(),
            previewMode: true,
            closeRuntime: api.close,
          );
          addTearDown(controller.dispose);
          addTearDown(api.close);

          await tester.pumpWidget(
            MaterialApp(
              theme: ViberTheme.light(),
              home: Scaffold(
                body: CodeLibraryView(
                  controller: controller,
                  copy: AppCopy.forLanguage(AppLanguage.english),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('code-library-add')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('code-library-create-transform-menu')),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('code-library-transform-name')),
            '${starter.key}-${protocol.key}',
          );
          await tester.tap(
            find.byKey(const Key('code-library-transform-protocol')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(_protocolLabels[protocol.key]!).last);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('code-library-transform-starter')),
          );
          await tester.pumpAndSettle();
          final starterOption = find.text(_transformLabels[starter.key]!).last;
          await tester.ensureVisible(starterOption);
          await tester.pumpAndSettle();
          await tester.tap(starterOption);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('code-library-transform-next')),
          );
          await tester.pumpAndSettle();

          final request = tester.widget<TextField>(
            find.byKey(
              const Key('environment-transform-request-new-transform'),
            ),
          );
          if (starter.key == 'agentIds') {
            expect(
              stripScriptSettingsBlock(request.controller!.text),
              stripScriptSettingsBlock(protocol.value.request),
            );
            expect(
              usesPublicAgentIdPlaceholder(request.controller!.text),
              isFalse,
            );
          } else {
            expect(request.controller?.text, protocol.value.request);
          }
          await tester.tap(
            find.byKey(
              const Key('environment-transform-tab-response-new-transform'),
            ),
          );
          await tester.pumpAndSettle();
          final response = tester.widget<TextField>(
            find.byKey(
              const Key('environment-transform-response-new-transform'),
            ),
          );
          expect(response.controller?.text, protocol.value.response);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'template updates show a diff and publish only after explicit review',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi();
      await api.createCodeLibraryCollection(
        id: 'privacy',
        displayName: 'Privacy',
      );
      final customized = await api.publishCodeLibraryTransform(
        id: 'transform.template',
        expectedRevision: 0,
        collectionId: 'privacy',
        displayName: 'Identity template',
        policy: const TrafficTransformPolicy(
          requestJavaScript:
              '$builtInHideLocalIdentityRequest// local change\n',
          responseJavaScript: builtInHideLocalIdentityResponse,
        ),
      );
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
      );
      addTearDown(controller.dispose);
      addTearDown(api.close);
      await controller.initialize();

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: CodeLibraryView(
              controller: controller,
              copy: AppCopy.forLanguage(AppLanguage.english),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('code-library-template-status')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Nothing changes automatically'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('code-library-template-compare')));
      await tester.pumpAndSettle();
      final diff = find.byKey(const Key('code-library-template-diff'));
      expect(diff, findsOneWidget);
      expect(
        find.descendant(
          of: diff,
          matching: find.textContaining('// local change'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: diff, matching: find.text('Response')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('This stage already matches the current template.'),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: diff, matching: find.text('Request')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('code-library-template-review')));
      await tester.pumpAndSettle();
      final request = tester.widget<TextField>(
        find.byKey(
          const Key('environment-transform-request-transform.template'),
        ),
      );
      expect(request.controller?.text, builtInHideLocalIdentityRequest);
      expect(
        (await api.codeLibrary()).transforms.single.revision,
        customized.revision,
      );
      await tester.tap(
        find.byKey(const Key('environment-transform-save-transform.template')),
      );
      await tester.pumpAndSettle();
      final published = (await api.codeLibrary()).transforms.single;
      expect(published.revision, 2);
      expect(
        published.policy.requestJavaScript,
        builtInHideLocalIdentityRequest,
      );
      expect(
        find.textContaining('Same as the tested built-in'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('code-library-template-compare')),
        findsNothing,
      );
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  for (final languageCase in [
    (
      language: AppLanguage.english,
      title: 'Scripts',
      transforms: 'Message scripts',
      selectors: 'Account rules',
      createTransform: 'New message script',
      createSelector: 'New account rule',
      viewCode: 'View code',
      createFromExample: 'Create and publish',
      dismiss: 'Close',
    ),
    (
      language: AppLanguage.simplifiedChinese,
      title: '脚本库',
      transforms: '消息脚本',
      selectors: '账号规则',
      createTransform: '新建消息脚本',
      createSelector: '新建账号规则',
      viewCode: '查看代码',
      createFromExample: '新建并发布',
      dismiss: '关闭',
    ),
  ]) {
    testWidgets(
      '${languageCase.language.name} Script library names objects and effects',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1000, 760));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = PreviewControlApi();
        final controller = WorkbenchController(
          api: api,
          terminalCommands: PreviewTerminalCommandService(),
          previewMode: true,
          closeRuntime: api.close,
        );
        addTearDown(controller.dispose);
        addTearDown(api.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: ViberTheme.light(),
            home: Scaffold(
              body: CodeLibraryView(
                controller: controller,
                copy: AppCopy.forLanguage(languageCase.language),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(languageCase.title), findsOneWidget);
        expect(find.text(languageCase.transforms), findsOneWidget);
        expect(find.text(languageCase.selectors), findsOneWidget);
        expect(find.text(languageCase.viewCode), findsNWidgets(9));
        await tester.tap(
          find.byKey(const Key('code-library-starter-localIdentity')),
        );
        await tester.pumpAndSettle();
        expect(find.text(languageCase.createFromExample), findsOneWidget);
        await tester.tap(find.byTooltip(languageCase.dismiss));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('code-library-add')));
        await tester.pumpAndSettle();
        expect(find.text(languageCase.createTransform), findsOneWidget);
        expect(find.text(languageCase.createSelector), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.tap(find.text(languageCase.selectors));
        await tester.pumpAndSettle();
        expect(find.text(languageCase.viewCode), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Script library keeps raw failures behind technical details', (
    tester,
  ) async {
    final controller = WorkbenchController(
      api: _FailingCodeLibraryApi(),
      terminalCommands: PreviewTerminalCommandService(),
      previewMode: false,
      closeRuntime: () async {},
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: CodeLibraryView(
            controller: controller,
            copy: AppCopy.forLanguage(AppLanguage.english),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Scripts could not be loaded. Nothing was changed. Try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('library-secret'), findsNothing);
    await tester.tap(find.text('Technical details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('library-secret'), findsOneWidget);
  });

  testWidgets(
    'wide built-in examples align exact selectable highlighted source',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1180, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi();
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
      );
      addTearDown(controller.dispose);
      addTearDown(api.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: CodeLibraryView(
              controller: controller,
              copy: AppCopy.forLanguage(AppLanguage.english),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final actions = [
        find.byKey(const Key('code-library-starter-localIdentity')),
        find.byKey(const Key('code-library-starter-clientMetadata')),
        find.byKey(const Key('code-library-starter-agentIds')),
        find.byKey(const Key('code-library-starter-blockSecrets')),
        find.byKey(const Key('code-library-starter-privateContacts')),
        find.byKey(const Key('code-library-starter-turnTime')),
        find.byKey(const Key('code-library-starter-replyLanguage')),
        find.byKey(const Key('code-library-starter-workspaceRules')),
        find.byKey(const Key('code-library-starter-responseModel')),
      ];
      expect(actions, everyElement(findsOneWidget));
      expect(
        actions.take(3).map((finder) => tester.getTopLeft(finder).dy).toSet(),
        hasLength(1),
      );
      expect(find.text('Privacy'), findsOneWidget);
      expect(find.text('Reply helpers'), findsOneWidget);
      expect(find.text('/Users/alice → /__vmi1_home__'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'account-selection cards explain when to use them and open the rule editor',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1180, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi();
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
      );
      addTearDown(controller.dispose);
      addTearDown(api.close);
      final copy = AppCopy.forLanguage(AppLanguage.english);

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: CodeLibraryView(controller: controller, copy: copy),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(copy('code_library.kind.account_selectors')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('code-library-selector-starter-loginUser')),
        findsOneWidget,
      );
      expect(find.text('Pick an account per person'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('code-library-selector-starter-loginUser')),
      );
      await tester.pumpAndSettle();
      final editor = tester.widget<TextField>(
        find.byKey(
          const Key('account-selector-source-starter-preview-loginUser'),
        ),
      );
      expect(
        editor.controller?.text,
        accountSelectorSourceContracts['loginUser'],
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local-path example preserves exact source through publish and reopen',
    (tester) async {
      String? copiedSource;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedSource =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.binding.setSurfaceSize(const Size(1000, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi();
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
      );
      addTearDown(controller.dispose);
      addTearDown(api.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: CodeLibraryView(
              controller: controller,
              copy: AppCopy.forLanguage(AppLanguage.english),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('code-library-starter-localIdentity')),
      );
      await tester.pumpAndSettle();
      final request = tester.widget<TextField>(
        find.byKey(
          const Key(
            'environment-transform-request-starter-preview-localIdentity',
          ),
        ),
      );
      expect(request.controller?.text, localIdentityContract.request);
      await tester.tap(
        find.byKey(
          const Key(
            'environment-transform-tab-response-starter-preview-localIdentity',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final response = tester.widget<TextField>(
        find.byKey(
          const Key(
            'environment-transform-response-starter-preview-localIdentity',
          ),
        ),
      );
      expect(response.controller?.text, localIdentityContract.response);

      await tester.tap(
        find.byKey(
          const Key('environment-transform-save-starter-preview-localIdentity'),
        ),
      );
      await tester.pumpAndSettle();
      // Dismiss the post-publish Turn on dialog.
      await tester.tap(find.byKey(const Key('code-library-turn-on-not-now')));
      await tester.pumpAndSettle();

      final published = (await api.codeLibrary()).transforms.single;
      final reopened = await api.codeLibraryTransformRevision(published.id, 1);
      expect(published.policy.requestJavaScript, localIdentityContract.request);
      expect(
        published.policy.responseJavaScript,
        localIdentityContract.response,
      );
      expect(reopened.policy, published.policy);

      // Expand the collapsed code panel in the detail view.
      await tester.tap(find.byKey(const Key('code-library-show-code')));
      await tester.pumpAndSettle();

      final readOnlyRequest = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .where(
            (widget) =>
                widget.textSpan?.toPlainText() == localIdentityContract.request,
          );
      expect(readOnlyRequest, hasLength(1));
      final colors = <Color>{};
      readOnlyRequest.single.textSpan!.visitChildren((span) {
        if (span.style?.color case final color?) colors.add(color);
        return true;
      });
      expect(colors.length, greaterThanOrEqualTo(3));
      await tester.tap(find.byTooltip('Copy Request'));
      await tester.pump();
      expect(copiedSource, localIdentityContract.request);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('built-in code can be inspected before creating a copy', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = PreviewControlApi();
    final controller = WorkbenchController(
      api: api,
      terminalCommands: PreviewTerminalCommandService(),
      previewMode: true,
      closeRuntime: api.close,
    );
    addTearDown(controller.dispose);
    addTearDown(api.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: CodeLibraryView(
            controller: controller,
            copy: AppCopy.forLanguage(AppLanguage.english),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('code-library-starter-localIdentity')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('code-library-starter-turnTime')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('code-library-starter-replyLanguage')),
      findsOneWidget,
    );
    expect((await api.codeLibrary()).transforms, isEmpty);

    await tester.tap(find.byKey(const Key('code-library-starter-blank')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('code-library-starter-preview-blank')),
      findsNothing,
    );
    expect(find.text('New message script'), findsOneWidget);
    expect(
      find.byKey(const Key('code-library-transform-name')),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('code-library-starter-localIdentity')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('message-transform-editor-page')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const Key(
          'environment-transform-request-starter-preview-localIdentity',
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        const Key('environment-transform-sample-starter-preview-localIdentity'),
      ),
    );
    await tester.pumpAndSettle();
    final starterSampleBody = tester.widget<TextField>(
      find.byKey(const Key('environment-transform-sample-request-body')),
    );
    expect(starterSampleBody.controller?.text, contains('/Users/example-user'));
    final sampleRequest =
        jsonDecode(starterSampleBody.controller!.text) as Map<String, dynamic>;
    expect(sampleRequest['messages'], isList);
    expect(sampleRequest.containsKey('home'), isFalse);
    await tester.tap(
      find.byKey(const Key('environment-transform-sample-tab-response')),
    );
    await tester.pumpAndSettle();
    final starterSampleResponse = tester.widget<TextField>(
      find.byKey(const Key('environment-transform-sample-response-body')),
    );
    expect(
      starterSampleResponse.controller?.text,
      contains('/__vmi1_workspace__'),
    );
    expect(starterSampleResponse.controller?.text, contains('/__vmi1_home__'));
    expect(starterSampleResponse.controller?.text, contains('⟪vmi1_user⟫'));
    expect(
      starterSampleResponse.controller?.text,
      isNot(contains('/Users/guest')),
    );
    await tester.tap(
      find.byKey(const Key('environment-transform-sample-tab-runtime')),
    );
    await tester.pumpAndSettle();
    final starterRuntimeUser = tester.widget<TextField>(
      find.byKey(const Key('environment-transform-sample-runtime-user-name')),
    );
    expect(starterRuntimeUser.controller?.text, 'example-user');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(
        const Key(
          'environment-transform-request-starter-preview-localIdentity',
        ),
      ),
      '${localIdentityContract.request}\n// local experiment',
    );
    await tester.pump();
    expect(
      find.byKey(
        const Key('environment-transform-test-starter-preview-localIdentity'),
      ),
      findsOneWidget,
    );
    expect((await api.codeLibrary()).transforms, isEmpty);

    // Dirty close prompts discard confirmation.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discard-changes-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-changes-discard')));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('code-library-starter-localIdentity')),
    );
    await tester.pumpAndSettle();
    final reopenedRequest = tester.widget<TextField>(
      find.byKey(
        const Key(
          'environment-transform-request-starter-preview-localIdentity',
        ),
      ),
    );
    expect(reopenedRequest.controller?.text, localIdentityContract.request);
    await tester.enterText(
      find.byKey(
        const Key(
          'environment-transform-request-starter-preview-localIdentity',
        ),
      ),
      '${localIdentityContract.request}\n// local experiment',
    );
    await tester.pump();
    // One-step Create and publish publishes directly and opens Turn on.
    await tester.tap(
      find.byKey(
        const Key('environment-transform-save-starter-preview-localIdentity'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('code-library-turn-on-dialog')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('code-library-turn-on-not-now')));
    await tester.pumpAndSettle();
    final published = (await api.codeLibrary()).transforms.single;
    expect(published.displayName, 'Hide local identity');
    expect(published.policy.requestJavaScript, contains('user.homeDirectory'));
    expect(published.policy.requestJavaScript, contains('// local experiment'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'built-in preview can import a real captured conversation Exchange',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi();
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.selectCapture('managed_run:run-1');

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: CodeLibraryView(
              controller: controller,
              copy: AppCopy.forLanguage(AppLanguage.english),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('code-library-starter-localIdentity')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const Key(
            'environment-transform-sample-starter-preview-localIdentity',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('environment-transform-sample-pick-captured')),
      );
      await tester.pump();

      expect(
        find.byKey(const Key('code-library-captured-exchange-picker')),
        findsOneWidget,
      );
      expect(find.text('Choose a real conversation record'), findsOneWidget);
      await tester.tap(find.byKey(const Key('code-library-sample-capture')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find
            .descendant(
              of: find.byType(MenuItemButton),
              matching: find.textContaining('Codex'),
            )
            .first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(
        find.byKey(const Key('code-library-real-exchange-run-2-exchange-24')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('code-library-captured-exchange-picker')),
        findsNothing,
      );
      expect(find.textContaining('From a real request'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(
                const Key('environment-transform-sample-request-body'),
              ),
            )
            .controller
            ?.text,
        contains('claude-sonnet-4-5'),
      );
      await tester.tap(
        find.byKey(const Key('environment-transform-sample-tab-runtime')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(
                const Key('environment-transform-sample-runtime-user-name'),
              ),
            )
            .controller
            ?.text,
        'mira',
      );
      expect(tester.takeException(), isNull);
      controller.dispose();
    },
  );

  testWidgets('390px Code Library publishes a new immutable revision', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = PreviewControlApi();
    final controller = WorkbenchController(
      api: api,
      terminalCommands: PreviewTerminalCommandService(),
      previewMode: true,
      closeRuntime: api.close,
    );
    addTearDown(controller.dispose);
    addTearDown(api.close);
    controller.capturedMessageTransformSample =
        const CapturedMessageTransformSample(
          exchangeId: 'exchange-private-sample',
          wireProtocol: 'anthropic_messages',
          sample: MessageTransformTestSample(
            request: MessageTransformTestRequest(
              method: 'POST',
              path: '/v1/messages',
              headers: {
                'content-type': ['application/json'],
              },
              body: '{"prompt":"private"}',
            ),
            response: MessageTransformTestResponse(
              statusCode: 200,
              streaming: false,
              headers: {
                'content-type': ['application/json'],
              },
              body: '{"type":"message"}',
            ),
          ),
        );

    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: CodeLibraryView(
            controller: controller,
            copy: AppCopy.forLanguage(AppLanguage.english),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('code-library-captured-sample')),
      findsOneWidget,
    );
    expect(find.textContaining('From a real request'), findsOneWidget);

    await tester.tap(find.byKey(const Key('code-library-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New message script'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('code-library-transform-name')),
      'Home redaction',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('code-library-transform-next')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('environment-transform-sample-new-transform')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('environment-transform-request-new-transform')),
      'request.body = request.body.replaceAll("/Users/mira", "/Users/guest");',
    );
    await tester.tap(
      find.byKey(const Key('environment-transform-save-new-transform')),
    );
    await tester.pumpAndSettle();
    // Dismiss Turn on dialog after publishing.
    await tester.tap(find.byKey(const Key('code-library-turn-on-not-now')));
    await tester.pumpAndSettle();

    final first = (await api.codeLibrary()).transforms.single;
    expect(first.revision, 1);
    expect(find.text('Home redaction'), findsWidgets);
    expect(first.policy.requestJavaScript, contains('/Users/guest'));
    expect(find.byKey(Key('code-library-detail-${first.id}')), findsOneWidget);
    final editAction = find.byKey(const Key('code-library-edit'));
    expect(find.byKey(const Key('code-library-test-format')), findsNothing);
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(editAction);
    await tester.pumpAndSettle();
    expect(find.text('Publish new version'), findsOneWidget);
    final testFormat = find.byKey(
      Key('environment-transform-test-format-${first.id}'),
    );
    final runSample = find.byKey(Key('environment-transform-test-${first.id}'));
    expect(testFormat, findsOneWidget);
    expect(find.text('Test format · Anthropic Messages'), findsOneWidget);
    expect(
      find.byTooltip(
        'Selects the format for test inputs. It does not bind this code to a protocol.',
      ),
      findsOneWidget,
    );
    expect(tester.getSize(testFormat).height, tester.getSize(runSample).height);
    expect(tester.getTopLeft(testFormat).dy, tester.getTopLeft(runSample).dy);
    await tester.tap(
      find.byKey(Key('environment-transform-tab-response-${first.id}')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(Key('environment-transform-response-${first.id}')),
      'response.body = response.body.replaceAll("/Users/guest", "/Users/mira");',
    );
    await tester.tap(find.byKey(Key('environment-transform-save-${first.id}')));
    await tester.pumpAndSettle();

    final latest = (await api.codeLibrary()).transforms.single;
    final historical = await api.codeLibraryTransformRevision(first.id, 1);
    expect(latest.revision, 2);
    expect(latest.policy.responseJavaScript, contains('/Users/mira'));
    expect(historical.policy.responseJavaScript, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('starter examples open as ordinary editable transforms', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = PreviewControlApi();
    final controller = WorkbenchController(
      api: api,
      terminalCommands: PreviewTerminalCommandService(),
      previewMode: true,
      closeRuntime: api.close,
    );
    addTearDown(controller.dispose);
    addTearDown(api.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: CodeLibraryView(
            controller: controller,
            copy: AppCopy.forLanguage(AppLanguage.english),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> openStarter(String label) async {
      await tester.tap(find.byKey(const Key('code-library-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New message script'));
      await tester.pumpAndSettle();
      expect(find.text('Agent request format'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('code-library-transform-name')),
        label,
      );
      await tester.tap(find.byKey(const Key('code-library-transform-starter')));
      await tester.pumpAndSettle();
      expect(find.text('Blank'), findsWidgets);
      expect(find.text('Hide local identity'), findsWidgets);
      expect(find.text('Replace client metadata'), findsWidgets);
      expect(find.text('Block secret leakage'), findsWidgets);
      expect(find.text('Hide email and private IP'), findsWidgets);
      expect(find.text('Show request time'), findsWidgets);
      expect(find.text('Set default reply language'), findsWidgets);
      expect(find.text('Apply Workspace rules'), findsWidgets);
      expect(find.text('Show actual response model'), findsWidgets);
      final option = find.text(label).last;
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('code-library-transform-next')));
      await tester.pumpAndSettle();
    }

    await openStarter('Hide local identity');
    final privacyRequest = tester
        .widget<TextField>(
          find.byKey(const Key('environment-transform-request-new-transform')),
        )
        .controller!
        .text;
    expect(privacyRequest, contains('ViberMate local identity v1'));
    expect(privacyRequest, contains('vibermateLocalIdentityV1'));
    expect(privacyRequest, contains('user.homeDirectory'));
    await tester.tap(
      find.byKey(const Key('environment-transform-tab-response-new-transform')),
    );
    await tester.pumpAndSettle();
    final privacyResponse = tester
        .widget<TextField>(
          find.byKey(const Key('environment-transform-response-new-transform')),
        )
        .controller!
        .text;
    expect(privacyResponse, contains('ViberMate local identity v1'));
    expect(privacyResponse, contains('vibermateLocalIdentityV1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await openStarter('Show request time');
    await tester.tap(
      find.byKey(const Key('environment-transform-tab-response-new-transform')),
    );
    await tester.pumpAndSettle();
    final timeResponse = tester
        .widget<TextField>(
          find.byKey(const Key('environment-transform-response-new-transform')),
        )
        .controller!
        .text;
    expect(timeResponse, contains('runtime.annotations.create'));
    expect(timeResponse, contains('runtime.turn.startedAt'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await openStarter('Set default reply language');
    final systemRequest = tester
        .widget<TextField>(
          find.byKey(const Key('environment-transform-request-new-transform')),
        )
        .controller!
        .text;
    expect(systemRequest, contains('payload.system'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'account selection rule sample uses the exact read-only Turn contract',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(820, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      AccountSelectorTestSample? observed;

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: AccountSelectorEditorDialog(
              selectorId: 'selector.test',
              initial: const AccountSelectorPolicy(
                javaScript: 'selection.accountId = accounts[0].id;',
              ),
              copy: AppCopy.forLanguage(AppLanguage.english),
              testSelector: ({required policy, required sample}) async {
                observed = sample;
                return AccountSelectorTestResult(
                  accountId: sample.accounts.last.id,
                  skippedAccountIds: [sample.accounts.first.id],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('account-selector-suggestion-6')),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('account-selector-suggestions')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('request.protocol'), findsOneWidget);
      await tester.tap(find.byKey(const Key('account-selector-sample')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('account-selector-sample-accounts')),
        'account.red, account.blue',
      );
      await tester.enterText(
        find.byKey(const Key('account-selector-sample-workspace')),
        'blue-workspace',
      );
      await tester.tap(
        find.byKey(const Key('account-selector-test-selector.test')),
      );
      await tester.pumpAndSettle();

      expect(observed?.accounts.map((account) => account.id), [
        'account.red',
        'account.blue',
      ]);
      expect(observed?.runtime.workspaceLabel, 'blue-workspace');
      expect(observed?.request.clientProtocol, 'anthropic_messages');
      expect(find.text('Selected account.blue'), findsOneWidget);
      expect(
        find.text('Not selected by this rule: account.red'),
        findsOneWidget,
      );
      expect(
        find.textContaining('never silently switch accounts'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('account-selector-sample-accounts')),
        'account.red',
      );
      await tester.pump();
      expect(find.text('Selected account.blue'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('built-in ViberMate login selector passes its default sample', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(820, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: AccountSelectorEditorDialog(
            selectorId: 'selector.user',
            initial: const AccountSelectorPolicy(
              javaScript: '''const accountByLogin = {
  "alice": "account.team-a",
  "bob": "account.team-b",
};
selection.accountId = accountByLogin[runtime.login.username];''',
            ),
            copy: AppCopy.forLanguage(AppLanguage.english),
            testSelector: ({required policy, required sample}) async {
              if (!sample.accounts.any(
                (account) => account.id == 'account.team-a',
              )) {
                throw StateError('account.team-a is absent from the sample');
              }
              expect(sample.runtime.loginUsername, 'alice');
              expect(sample.runtime.userName, 'local-user');
              return const AccountSelectorTestResult(
                accountId: 'account.team-a',
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('account-selector-test-selector.user')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Selected account.team-a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expanded account selection sample scrolls above fixed actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(820, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: AccountSelectorEditorDialog(
            selectorId: 'selector.layout',
            initial: const AccountSelectorPolicy(
              javaScript: 'selection.accountId = accounts[0].id;',
            ),
            copy: AppCopy.forLanguage(AppLanguage.english),
            testSelector: ({required policy, required sample}) async =>
                AccountSelectorTestResult(accountId: sample.accounts.first.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account-selector-body-scroll')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('account-selector-sample')));
    await tester.pumpAndSettle();

    final protocol = find.byKey(const Key('account-selector-sample-protocol'));
    await tester.ensureVisible(protocol);
    await tester.pumpAndSettle();

    expect(protocol.hitTestable(), findsOneWidget);
    expect(
      find
          .byKey(const Key('account-selector-save-selector.layout'))
          .hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('390px Script library publishes account selection revisions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = PreviewControlApi();
    final controller = WorkbenchController(
      api: api,
      terminalCommands: PreviewTerminalCommandService(),
      previewMode: true,
      closeRuntime: api.close,
    );
    addTearDown(controller.dispose);
    addTearDown(api.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: CodeLibraryView(
            controller: controller,
            copy: AppCopy.forLanguage(AppLanguage.english),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'initial library layout');

    await tester.tap(find.text('Account rules'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'selector starter layout');
    expect(
      find.byKey(const Key('code-library-selector-starter-loginUser')),
      findsOneWidget,
    );
    expect(find.text('Pick an account per person'), findsOneWidget);

    final loginStarter = find.byKey(
      const Key('code-library-selector-starter-loginUser'),
    );
    await tester.ensureVisible(loginStarter);
    await tester.tap(loginStarter);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account-selector-editor-page')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('code-library-selector-name')), findsNothing);
    await tester.tap(
      find.byKey(const Key('account-selector-save-starter-preview-loginUser')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'selector naming layout');
    expect(find.text('New collection'), findsNothing);
    final starterName = tester.widget<TextField>(
      find.byKey(const Key('code-library-selector-name')),
    );
    expect(starterName.controller?.text, 'Choose by ViberMate login');
    await tester.enterText(
      find.byKey(const Key('code-library-selector-name')),
      'Login account',
    );
    await tester.tap(find.byKey(const Key('code-library-selector-next')));
    await tester.pumpAndSettle();
    expect(
      tester.takeException(),
      isNull,
      reason: 'new selector editor layout',
    );
    expect(
      find.byKey(const Key('account-selector-editor-page')),
      findsOneWidget,
    );
    expect(find.text('Create and publish'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(
      find.byKey(const Key('account-selector-source-new-selector')),
      findsOneWidget,
    );
    final source = tester.widget<TextField>(
      find.byKey(const Key('account-selector-source-new-selector')),
    );
    expect(source.controller?.text, contains('runtime.login.username'));
    await tester.tap(
      find.byKey(const Key('account-selector-save-new-selector')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'selector detail layout');

    final first = (await api.codeLibrary()).accountSelectors.single;
    expect(first.revision, 1);
    expect(first.displayName, 'Login account');
    expect(
      find.byKey(Key('code-library-selector-detail-${first.id}')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('code-library-selector-edit')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'revision editor layout');
    expect(find.text('Publish new version'), findsOneWidget);
    await tester.enterText(
      find.byKey(Key('account-selector-source-${first.id}')),
      'selection.accountId = accounts[accounts.length - 1].id;',
    );
    await tester.tap(find.byKey(Key('account-selector-save-${first.id}')));
    await tester.pumpAndSettle();

    final latest = (await api.codeLibrary()).accountSelectors.single;
    final historical = await api.codeLibraryAccountSelectorRevision(
      first.id,
      1,
    );
    expect(latest.revision, 2);
    expect(latest.policy.javaScript, contains('accounts.length - 1'));
    expect(historical.policy.javaScript, isNot(contains('accounts.length')));
    expect(tester.takeException(), isNull);
  });
}

final class _FailingCodeLibraryApi implements ControlApi {
  @override
  Future<CodeLibraryCatalog> codeLibrary() =>
      Future.error(StateError('library-secret'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
