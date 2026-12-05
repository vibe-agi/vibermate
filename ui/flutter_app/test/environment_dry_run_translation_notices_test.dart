import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_api.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/environment_dry_run_dialog.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

class _TranslationNoticesDryRunApi implements ControlApi {
  _TranslationNoticesDryRunApi(this.environment, this.notices);

  final EnvironmentRecord environment;
  final List<String> notices;

  @override
  Future<EnvironmentDryRun> dryRunEnvironment(
    EnvironmentDryRunInput input,
  ) async => EnvironmentDryRun(
    source: input.source,
    publishedRevision: environment.revision,
    draftRevision: 1,
    decision: EnvironmentDryRunDecision(
      environmentId: environment.id,
      environmentRevision: environment.revision,
      destinationKind: 'upstream',
      providerOrigin: 'https://api.openai.com',
      routeId: 'route.openai',
      accountId: 'account.openai',
      requestedModel: 'claude-opus-4-6',
      effectiveModel: 'gpt-6.2-astra',
      modelMapped: true,
      networkExitId: 'profile.direct',
      bodyChanged: false,
      protocolChangedTopLevelFields: const ['input', 'model'],
      translationNotices: notices,
      changedHeaderNames: const [],
      changedTopLevelFields: const [],
      unverified: const ['credential', 'dns', 'tls'],
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, Object?> _dryRunResultJson({List<String>? translationNotices}) => {
  'evaluatedAt': '2026-11-22T00:00:00Z',
  'environmentId': 'work',
  'environmentRevision': 2,
  'environmentDigest': List.filled(64, 'a').join(),
  'destinationKind': 'upstream',
  'providerOrigin': 'https://api.openai.com',
  'routeId': 'route.openai',
  'routeRevision': 1,
  'accountId': 'account.openai',
  'accountRevision': 1,
  'requestedModel': 'claude-opus-4-6',
  'effectiveModel': 'gpt-6.2-astra',
  'modelMapped': true,
  'networkExitId': 'profile.direct',
  'networkExitRevision': 1,
  'providerMethod': 'POST',
  'providerPath': '/v1/responses',
  'bodyChanged': false,
  'protocolChangedTopLevelFields': const ['input', 'model'],
  'translationNotices': ?translationNotices,
  'changedHeaderNames': const <String>[],
  'changedTopLevelFields': const <String>[],
  'unverified': const ['credential'],
};

void main() {
  test('EnvironmentDryRunDecision parses optional translationNotices', () {
    final absent = EnvironmentDryRunDecision.fromJson(_dryRunResultJson());
    expect(absent.translationNotices, isEmpty);

    const codes = [
      'client_attribution_not_forwarded',
      'cache_control_not_forwarded',
      'metadata_not_forwarded',
      'reasoning_not_replayed',
      'tool_schema_normalized',
    ];
    final present = EnvironmentDryRunDecision.fromJson(
      _dryRunResultJson(translationNotices: codes),
    );
    expect(present.translationNotices, codes);
  });

  test(
    'formatDryRunTranslationNotice falls back cleanly for unknown codes',
    () {
      final en = AppCopy.forLanguage(AppLanguage.english);
      final zh = AppCopy.forLanguage(AppLanguage.simplifiedChinese);
      expect(
        formatDryRunTranslationNotice(en, 'future_option_not_forwarded'),
        'Not sent to the upstream: future option not forwarded',
      );
      expect(
        formatDryRunTranslationNotice(zh, 'future_option_not_forwarded'),
        '未发送给上游：future option not forwarded',
      );
      expect(
        formatDryRunTranslationNotice(en, 'future_shape_normalized'),
        'Adjusted for the upstream: future shape normalized',
      );
    },
  );

  for (final chinese in [false, true]) {
    testWidgets(
      'Dry-run result renders translation notices in ${chinese ? "zh" : "EN"}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = PreviewControlApi(seedCaptures: false);
        final environment = (await fixture.loadDashboard()).environments
            .firstWhere((value) => value.id == 'work');
        const notices = [
          'client_attribution_not_forwarded',
          'cache_control_not_forwarded',
          'reasoning_not_replayed',
          'tool_schema_normalized',
        ];
        final controller = WorkbenchController(
          api: _TranslationNoticesDryRunApi(environment, notices),
          terminalCommands: PreviewTerminalCommandService(),
          previewMode: true,
          closeRuntime: fixture.close,
        );
        addTearDown(controller.dispose);
        final draft = EnvironmentDraft(
          environmentId: environment.id,
          baseRevision: environment.revision,
          draftRevision: 1,
          candidateDigest: List.filled(64, 'b').join(),
          candidate: environment,
        );
        final copy = AppCopy.forLanguage(
          chinese ? AppLanguage.simplifiedChinese : AppLanguage.english,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ViberTheme.light(),
            home: Scaffold(
              body: EnvironmentDryRunDialog(
                controller: controller,
                environment: environment,
                reviewedDraft: draft,
                copy: copy,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('environment-dry-run-run')));
        await tester.pumpAndSettle();

        final result = find.byKey(const Key('environment-dry-run-result'));
        expect(result, findsOneWidget);
        expect(
          find.descendant(
            of: result,
            matching: find.text(
              chinese
                  ? '未发送给上游：Claude Code 来源标记'
                  : 'Not sent to the upstream: Claude Code attribution line',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: result,
            matching: find.text(
              chinese
                  ? '未发送给上游：显式提示缓存断点'
                  : 'Not sent to the upstream: explicit prompt cache breakpoints',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: result,
            matching: find.text(
              chinese
                  ? '已为上游调整：已规范化工具定义'
                  : 'Adjusted for the upstream: tool schemas normalized',
            ),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
