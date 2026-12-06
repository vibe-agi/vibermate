import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/environment_dry_run_dialog.dart';
import 'package:vibermate_app/features/workbench/environment_editing.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

// The dry-run sample names a model the route maps. A pattern is not a model
// ID, so an exact mapping is preferred, and a glob-only route samples its
// first pattern with each * matching nothing.
void main() {
  sampleTest(
    'glob-only route samples a model its first pattern matches',
    const [
      EnvironmentModelMapping(
        requestedModel: 'claude-*opus*',
        upstreamModel: 'gpt-6.2-astra',
        match: EnvironmentModelMatch.glob,
      ),
      EnvironmentModelMapping(
        requestedModel: 'claude-*',
        upstreamModel: 'gpt-6.2-sol',
        match: EnvironmentModelMatch.glob,
      ),
    ],
    'claude-',
  );
  sampleTest('an exact mapping wins over a pattern for the sample', const [
    EnvironmentModelMapping(
      requestedModel: 'claude-*',
      upstreamModel: 'gpt-6.2-sol',
      match: EnvironmentModelMatch.glob,
    ),
    EnvironmentModelMapping(
      requestedModel: 'claude-sonnet-5-5',
      upstreamModel: 'gpt-6.2-sol',
    ),
  ], 'claude-sonnet-5-5');
}

void sampleTest(
  String name,
  List<EnvironmentModelMapping> mappings,
  String model,
) {
  testWidgets(name, (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = PreviewControlApi(seedCaptures: false);
    addTearDown(api.close);
    final work = (await api.loadDashboard()).environments.firstWhere(
      (value) => value.id == 'work',
    );
    final endpoint = work.clientEndpoints.first;
    final plan = endpoint.protocolPlans.first;
    final edited = work.copyWith(
      clientEndpoints: assignEnvironmentRouteModelMappings(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: plan.routes.first.id,
        mappings: mappings,
      ),
    );
    final controller = WorkbenchController(
      api: api,
      terminalCommands: PreviewTerminalCommandService(),
      previewMode: true,
      closeRuntime: api.close,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: EnvironmentDryRunDialog(
            controller: controller,
            environment: work,
            reviewedDraft: EnvironmentDraft(
              environmentId: work.id,
              baseRevision: work.revision,
              draftRevision: 1,
              candidateDigest: List.filled(64, 'a').join(),
              candidate: edited,
            ),
            copy: AppCopy.forLanguage(AppLanguage.english),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('environment-dry-run-advanced')));
    await tester.pumpAndSettle();
    final body = tester.widget<TextField>(
      find.byKey(const Key('environment-dry-run-body')),
    );
    expect(body.controller!.text, contains('"model":"$model"'));
    expect(tester.takeException(), isNull);
  });
}
