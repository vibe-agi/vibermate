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
import 'package:vibermate_app/features/workbench/message_transform_editor.dart';
import 'package:vibermate_app/features/workbench/script_settings_helper.dart';
import 'package:vibermate_app/features/workbench/session_title_helper.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

void main() {
  test(
    'script settings helper strips markers, validates keys, preserves on update',
    () {
      final generated = generatePrivateAgentIdKey();
      expect(generated.length, 32);
      expect(validateAgentIdKey(generated), AgentIdKeyValidation.valid);
      expect(
        validateAgentIdKey(builtInAgentIdPlaceholderKey),
        AgentIdKeyValidation.placeholder,
      );
      expect(
        validateAgentIdKey('short'),
        AgentIdKeyValidation.invalidCharactersOrLength,
      );
      expect(
        validateAgentIdKey('中文密钥测试中文密钥测试中文密钥测试'),
        AgentIdKeyValidation.invalidCharactersOrLength,
      );

      final parsed = parseHideAgentIdsSettings(builtInHideAgentIdsRequest)!;
      final customized = applyHideAgentIdsSettings(
        builtInHideAgentIdsRequest,
        parsed.copyWith(key: generated, claudeDeviceId: false),
      );
      expect(
        stripScriptSettingsBlock(customized),
        stripScriptSettingsBlock(builtInHideAgentIdsRequest),
      );
      expect(maskAgentIdKeyInCode(customized), contains('••••••••'));
      expect(maskAgentIdKeyInCode(customized), isNot(contains(generated)));

      final updated = preserveScriptSettingsOnUpdate(
        currentSource: customized,
        updatedTemplate: '$builtInHideAgentIdsRequest\n// v2 fix',
      );
      final preserved = parseHideAgentIdsSettings(updated)!;
      expect(preserved.key, generated);
      expect(preserved.claudeDeviceId, isFalse);
      expect(updated, contains('// v2 fix'));
    },
  );

  testWidgets('scripts-design-8: javaScriptTextSpan uses neutral colors', (
    tester,
  ) async {
    late ViberColors palette;
    late TextSpan span;
    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Builder(
          builder: (context) {
            palette = context.viberColors;
            span = javaScriptTextSpan(
              context,
              'const x = "hello"; // note\nrequest.body = x;',
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final colors = <Color>{};
    span.visitChildren((child) {
      if (child.style?.color case final c?) colors.add(c);
      return true;
    });
    expect(colors, isNot(contains(palette.warning)));
    expect(colors, isNot(contains(palette.verified)));
    expect(colors, contains(palette.route));
    expect(colors, contains(palette.text));
    expect(colors, contains(palette.textMuted));
  });

  testWidgets(
    'scripts-6: test result panel shows Blocked, Changed, No change, and Failed',
    (tester) async {
      final copy = AppCopy.forLanguage(AppLanguage.english);
      final sample = MessageTransformTestSample.example('anthropic_messages');
      late Future<MessageTransformTestResult> Function() responder;

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: MessageTransformEditorDialog(
            planId: 'outcomes',
            displayName: 'Block secrets',
            wireProtocol: 'anthropic_messages',
            initial: const TrafficTransformPolicy(
              requestJavaScript: 'runtime.block("secret-detected");',
              responseJavaScript: '',
            ),
            copy: copy,
            testTransform: ({required wireProtocol, required policy, sample}) =>
                responder(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) Blocked
      responder = () async => MessageTransformTestResult(
        wireProtocol: 'anthropic_messages',
        requestBefore: sample.request,
        requestAfter: sample.request,
        responseBefore: sample.response,
        responseAfter: sample.response,
        outcome: 'blocked',
        reason: 'secret-detected',
        stage: 'request',
      );
      await tester.tap(
        find.byKey(const Key('environment-transform-test-outcomes')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Blocked: secret-detected. This request would not be sent.'),
        findsOneWidget,
      );

      // 2) Changed with field list + collapsed diff
      responder = () async => MessageTransformTestResult(
        wireProtocol: 'anthropic_messages',
        requestBefore: sample.request,
        requestAfter: MessageTransformTestRequest(
          method: sample.request.method,
          path: sample.request.path,
          headers: {
            ...sample.request.headers,
            'x-added': ['yes'],
          },
          body: sample.request.body,
        ),
        responseBefore: sample.response,
        responseAfter: sample.response,
        outcome: 'changed',
      );
      await tester.tap(
        find.byKey(const Key('environment-transform-test-outcomes')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Changed 1 value in the request.'), findsOneWidget);
      expect(find.textContaining('/headers/x-added'), findsOneWidget);
      expect(
        find.byKey(const Key('environment-transform-request-diff')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const Key('environment-transform-show-full-diff')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('environment-transform-request-diff')),
        findsOneWidget,
      );

      // 3) Failed
      responder = () => Future.error(
        const ControlProblem(
          status: 422,
          reasonCode: 'message_transform_test_failed',
          messageKey: 'error.message_transform_test_failed',
          detail: 'request · ReferenceError',
        ),
      );
      await tester.tap(
        find.byKey(const Key('environment-transform-test-outcomes')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Failed: request · ReferenceError'), findsOneWidget);
    },
  );

  testWidgets(
    'scripts-2: Hide agent IDs form blocks placeholder key until valid',
    (tester) async {
      final copy = AppCopy.forLanguage(AppLanguage.english);
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: MessageTransformEditorDialog(
            planId: 'agent-ids',
            displayName: 'Hide agent IDs',
            wireProtocol: 'anthropic_messages',
            initial: const TrafficTransformPolicy(
              requestJavaScript: builtInHideAgentIdsRequest,
              responseJavaScript: '',
            ),
            copy: copy,
            testTransform: ({required wireProtocol, required policy, sample}) =>
                throw UnimplementedError(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('script-settings-hide-agent-ids')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('environment-transform-key-notice')),
        findsOneWidget,
      );
      final saveButton = tester.widget<FilledButton>(
        find.byKey(const Key('environment-transform-save-agent-ids')),
      );
      expect(saveButton.onPressed, isNull);

      // Generate a valid key via the confirmation dialog.
      await tester.tap(find.byKey(const Key('script-settings-generate-key')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('script-settings-generate-key-confirm')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('script-settings-generate-key-ok')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('environment-transform-key-notice')),
        findsNothing,
      );
      final enabledSave = tester.widget<FilledButton>(
        find.byKey(const Key('environment-transform-save-agent-ids')),
      );
      expect(enabledSave.onPressed, isNotNull);
    },
  );

  testWidgets(
    'scripts-1 & scripts-3: pipeline picker excludes duplicates and updates outdated version in place',
    (tester) async {
      final copy = AppCopy.forLanguage(AppLanguage.english);
      final alphaV1 = CodeLibraryTransformRevision(
        id: 'transform.alpha',
        revision: 1,
        collectionId: 'col.1',
        displayName: 'Alpha',
        policy: const TrafficTransformPolicy.disabled(),
        publishedAt: DateTime.utc(2026, 8, 10, 12, 0),
      );
      final alphaV2 = CodeLibraryTransformRevision(
        id: 'transform.alpha',
        revision: 2,
        collectionId: 'col.1',
        displayName: 'Alpha',
        policy: const TrafficTransformPolicy.disabled(),
        publishedAt: DateTime.utc(2026, 8, 11, 12, 0),
      );
      final betaV1 = CodeLibraryTransformRevision(
        id: 'transform.beta',
        revision: 1,
        collectionId: 'col.1',
        displayName: 'Beta',
        policy: const TrafficTransformPolicy.disabled(),
        publishedAt: DateTime.utc(2026, 8, 10, 12, 0),
      );
      List<CodeLibraryTransformRevision>? saved;

      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const Key('open'),
                onPressed: () async {
                  saved = await showDialog<List<CodeLibraryTransformRevision>>(
                    context: context,
                    builder: (context) => MessageTransformPipelineDialog(
                      planId: 'plan-1',
                      initial: [alphaV1, betaV1],
                      copy: copy,
                      loadLibrary: () async => CodeLibraryCatalog(
                        collections: const [
                          CodeLibraryCollection(
                            id: 'col.1',
                            displayName: 'My code',
                          ),
                        ],
                        transforms: [alphaV2, betaV1],
                        accountSelectors: const [],
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();

      // Alpha is NOT duplicated in Your scripts; its selected row offers Update.
      expect(
        find.byKey(
          const Key('environment-transform-pipeline-add-transform.alpha-2'),
        ),
        findsNothing,
      );
      expect(find.text('v1 · v2 available'), findsOneWidget);
      // Collection ID is hidden when only one collection exists.
      expect(find.textContaining('col.1'), findsNothing);

      await tester.tap(
        find.byKey(
          const Key('environment-transform-pipeline-update-transform.alpha'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('environment-transform-pipeline-save-plan-1')),
      );
      await tester.pumpAndSettle();

      expect(saved?.map((t) => '${t.id}:${t.revision}'), [
        'transform.alpha:2',
        'transform.beta:1',
      ]);
    },
  );

  testWidgets(
    'scripts-8 & scripts-14: Built-in examples stays pinned, rename and remove work',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi();
      await api.createCodeLibraryCollection(
        id: 'col.1',
        displayName: 'My code',
      );
      final created = await api.publishCodeLibraryTransform(
        id: 'transform.one',
        expectedRevision: 0,
        collectionId: 'col.1',
        displayName: 'Hide local identity',
        policy: const TrafficTransformPolicy(
          requestJavaScript: builtInHideLocalIdentityRequest,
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

      // Built-in examples row is pinned at top and shows Added on copied template.
      await tester.tap(find.byKey(const Key('code-library-built-in-examples')));
      await tester.pumpAndSettle();
      expect(find.text('Added'), findsOneWidget);

      // Back to script detail: rename via more menu.
      await tester.tap(find.byKey(Key('code-library-transform-${created.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('code-library-more-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('code-library-menu-rename')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('code-library-rename-input')),
        'My privacy script',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('code-library-rename-confirm')));
      await tester.pumpAndSettle();
      expect(
        (await api.codeLibrary()).transforms.single.displayName,
        'My privacy script',
      );
      expect((await api.codeLibrary()).transforms.single.revision, 2);

      // Remove unused script via more menu + DeletionConfirmation.
      await tester.tap(find.byKey(const Key('code-library-more-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('code-library-menu-remove')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove script'));
      await tester.pumpAndSettle();
      expect((await api.codeLibrary()).transforms, isEmpty);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'scripts-10 & scripts-11: account rule editor protects unsaved edits and shows login form',
    (tester) async {
      final copy = AppCopy.forLanguage(AppLanguage.english);
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const Key('open'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => AccountSelectorEditorDialog(
                      selectorId: 'sel-1',
                      title: 'Team account picker',
                      initial: const AccountSelectorPolicy(
                        javaScript: '''const accountByLogin = {
  "alice": "account.team-a",
};
selection.accountId = accountByLogin[runtime.login.username];''',
                      ),
                      copy: copy,
                      testSelector:
                          ({required policy, required sample}) async =>
                              const AccountSelectorTestResult(
                                accountId: 'account.team-a',
                              ),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();

      expect(find.text('Team account picker'), findsOneWidget);
      expect(
        find.byKey(const Key('account-selector-login-form')),
        findsOneWidget,
      );
      expect(find.text('Run test'), findsOneWidget);
      // Test sample is expanded by default.
      expect(
        find.byKey(const Key('account-selector-sample-accounts')),
        findsOneWidget,
      );

      // Editing triggers discard confirmation on Escape.
      await tester.enterText(
        find.byKey(const Key('account-selector-login-user-0')),
        'carol',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('discard-changes-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-changes-discard')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('account-selector-editor-page')),
        findsNothing,
      );
    },
  );

  test(
    'scripts-beginner-2: session picker labels format running and ended sessions cleanly',
    () {
      final en = AppCopy.forLanguage(AppLanguage.english);
      final zh = AppCopy.forLanguage(AppLanguage.simplifiedChinese);
      final running = CaptureRecord(
        key: 'managed_run:run-1',
        id: 'run-1',
        kind: 'managed_run',
        displayName: 'Claude Code',
        state: 'attached',
        observation: 'observed',
        createdAt: DateTime(2026, 8, 10, 17, 2),
        updatedAt: DateTime(2026, 8, 10, 17, 5),
        managedRun: ManagedRunSummary(
          executableLabel: 'claude',
          cwd: '/Users/alice/vibermate',
          canonicalExecutablePath: '/usr/local/bin/claude',
          recognition: 'verified',
          expiresAt: DateTime(2026, 8, 11, 17, 2),
          workspaceLabel: 'vibermate',
          processId: 1234,
          firstObservedAt: DateTime(2026, 8, 10, 17, 2),
        ),
      );
      expect(
        formatSessionPickerLabel(running, en),
        'Claude Code · vibermate · running · started 17:02',
      );
      expect(
        formatSessionPickerLabel(running, zh),
        'Claude Code · vibermate · 运行中 · 17:02 开始',
      );
    },
  );
}
