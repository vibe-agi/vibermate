import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/workbench_widgets.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/environment_editing.dart';
import 'package:vibermate_app/features/workbench/routing_agent_label.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';

void main() {
  group('B06 environment_editing route operations', () {
    test(
      'setEnvironmentDefaultRoute and removeEnvironmentRoute advance revisions once when normalized',
      () async {
        final api = PreviewControlApi();
        final dashboard = await api.loadDashboard();
        final work = dashboard.environments.firstWhere((e) => e.id == 'work');
        final client = work.clientEndpoints.firstWhere(
          (c) => c.id == 'claude-client',
        );
        final plan = client.protocolPlans.first;
        expect(plan.routes.length, 2);
        expect(plan.destination.upstream!.defaultRouteId, 'anthropic-direct');

        final switched = setEnvironmentDefaultRoute(
          endpoints: work.clientEndpoints,
          clientEndpointId: client.id,
          protocolPlanId: plan.id,
          routeId: 'orbit-fallback',
        );
        final normSwitched = normalizeEnvironmentDraftRevisions(
          base: work.clientEndpoints,
          edited: switched,
        );
        final switchedClient = normSwitched.firstWhere(
          (c) => c.id == client.id,
        );
        final switchedPlan = switchedClient.protocolPlans.first;
        expect(
          switchedPlan.destination.upstream!.defaultRouteId,
          'orbit-fallback',
        );
        expect(switchedPlan.revision, plan.revision + 1);
        expect(
          switchedPlan.destination.upstream!.routeSet.revision,
          plan.destination.upstream!.routeSet.revision + 1,
        );

        final removed = removeEnvironmentRoute(
          endpoints: switched,
          clientEndpointId: client.id,
          protocolPlanId: plan.id,
          routeId: 'anthropic-direct',
        );
        final normRemoved = normalizeEnvironmentDraftRevisions(
          base: work.clientEndpoints,
          edited: removed,
        );
        final removedPlan = normRemoved
            .firstWhere((c) => c.id == client.id)
            .protocolPlans
            .first;
        expect(removedPlan.routes.length, 1);
        expect(removedPlan.routes.single.id, 'orbit-fallback');
        expect(removedPlan.revision, plan.revision + 1);
        expect(
          removedPlan.destination.upstream!.routeSet.revision,
          plan.destination.upstream!.routeSet.revision + 1,
        );

        // Removing the last route is refused.
        expect(
          () => removeEnvironmentRoute(
            endpoints: removed,
            clientEndpointId: client.id,
            protocolPlanId: plan.id,
            routeId: 'orbit-fallback',
          ),
          throwsArgumentError,
        );
      },
    );

    test(
      'replaceEnvironmentUpstreamEndpoint swaps default and preserves scripts and exit',
      () async {
        final api = PreviewControlApi();
        final dashboard = await api.loadDashboard();
        final work = dashboard.environments.firstWhere((e) => e.id == 'work');
        final client = work.clientEndpoints.firstWhere(
          (c) => c.id == 'claude-client',
        );
        final plan = client.protocolPlans.first;
        final openai = dashboard.endpoints.firstWhere(
          (e) => e.id == 'target.openai.official',
        );
        final openaiAccount = dashboard.accounts.firstWhere(
          (a) => a.isLinkedTo(openai.id) && a.usable,
        );
        final replaced = replaceEnvironmentUpstreamEndpoint(
          endpoints: work.clientEndpoints,
          clientEndpointId: client.id,
          protocolPlanId: plan.id,
          upstreamEndpoint: openai,
          accountPolicy: fixedRouteAccountPolicy(openaiAccount),
          availableAccounts: dashboard.accounts,
          protocolPaths: builtInLegacyProtocolPaths,
          identityNonce: 'nonce-replace-1',
        );
        final updatedPlan = replaced
            .firstWhere((c) => c.id == client.id)
            .protocolPlans
            .first;
        expect(
          updatedPlan.routes.any((r) => r.endpointId == openai.id),
          isTrue,
        );
        expect(
          updatedPlan.routes.any((r) => r.id == 'anthropic-direct'),
          isFalse,
        );
        expect(updatedPlan.egressProfile, plan.egressProfile);
        expect(updatedPlan.transforms, plan.transforms);
      },
    );
  });

  group('B06 Routing UI behavior', () {
    testWidgets(
      'routing-2, routing-7, routing-8, routing-10: directory subtitles, standby row, Change menu + Undo, and 5 columns at 1024px',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          const ViberMateApp(previewMode: true, preferChinese: false),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.tune).first);
        await tester.pumpAndSettle();

        // Directory shows 'Claude Code → Anthropic API · Codex → OpenAI API'
        await tester.tap(find.byKey(const Key('environment-row-work')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Claude Code → Anthropic API'),
          findsWidgets,
        );

        // Standby route renders as muted 'Not in use · requests go to Anthropic API'
        // with 'Use this service…' button.
        expect(
          find.byKey(const Key('environment-standby-route-orbit-fallback')),
          findsOneWidget,
        );
        expect(
          find.text('Not in use · requests go to Anthropic API'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('environment-route-use-orbit-fallback')),
          findsOneWidget,
        );

        // Account cell has 'Change' menu; switching shows notice with Undo and
        // Undo restores the previous account.
        final changeBtn = find.byKey(
          const Key('environment-account-change-anthropic-direct'),
        );
        expect(changeBtn, findsOneWidget);
        await tester.ensureVisible(changeBtn);
        await tester.pumpAndSettle();
        await tester.tap(changeBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(
            const Key('environment-account-original-anthropic-direct'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('environment-notice')), findsOneWidget);
        expect(find.text('Undo'), findsOneWidget);
        expect(find.textContaining("The agent's own login"), findsWidgets);

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Anthropic · Work'), findsWidgets);

        // Clicking link icon navigates to AI services with 'Back to Routing' tooltip.
        await tester.tap(
          find.byKey(const Key('environment-account-manage-anthropic-direct')),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Back to Routing'), findsOneWidget);
        await tester.tap(find.byKey(const Key('endpoints-back-to-accounts')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('environment-title')), findsOneWidget);
      },
    );

    testWidgets(
      'routing-9 & routing-12: dirty Esc prompts discard, no-op review disables publish',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          const ViberMateApp(previewMode: true, preferChinese: false),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.tune).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('environment-row-work')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('environment-edit')));
        await tester.pumpAndSettle();

        // Review with no edits shows 'No changes to publish' and disables Publish.
        await tester.tap(find.byKey(const Key('environment-review')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('environment-review-no-changes')),
          findsOneWidget,
        );
        expect(find.text('No changes to publish'), findsOneWidget);
        final publishButton = tester.widget<FilledButton>(
          find.byKey(const Key('environment-publish')),
        );
        expect(publishButton.onPressed, isNull);

        // Back to editing returns cleanly without marking dirty.
        expect(find.text('Back to editing'), findsOneWidget);
        await tester.tap(find.byKey(const Key('environment-impact-back')));
        await tester.pumpAndSettle();

        // Typing a new name makes it dirty; Escape opens discard confirmation.
        await tester.enterText(
          find.byKey(const Key('environment-editor-name')),
          'Work Renamed',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('discard-changes-dialog')), findsOneWidget);
        expect(find.text('Discard changes to Work?'), findsOneWidget);

        // Discard closes editor and clears abandoned review.
        await tester.tap(find.byKey(const Key('discard-changes-discard')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('environment-editor-page')), findsNothing);
      },
    );

    testWidgets(
      'routing-6, routing-3, routing-beginner-1: non-Latin ID fallback and strict Codex warning',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          const ViberMateApp(previewMode: true, preferChinese: false),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.tune).first);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('environment-create')));
        await tester.pumpAndSettle();

        // Chinese-only name gets auto-generated 'set-xxxx' ID.
        await tester.enterText(
          find.byKey(const Key('environment-create-name')),
          '工作环境',
        );
        await tester.pumpAndSettle();
        final idField = tester.widget<TextFormField>(
          find.byKey(const Key('environment-create-id')),
        );
        expect(
          RegExp(r'^set-[a-z0-9]{4}$').hasMatch(idField.controller!.text),
          isTrue,
        );

        // Policy tab: choosing strict shows warning; review shows Approvals link.
        await tester.tap(find.byKey(const Key('environment-tab-runtime')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('environment-create-tool-mode')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ask before tools run').last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('environment-policy-approvals-link')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('environment-create-tool-mode')));
        await tester.pumpAndSettle();
        await tester.tap(find.text("Refuse tools that can't be verified").last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('environment-policy-strict-warning')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'routing-3 & routing-4: translated route blocks publish without mappings until opted out, incompatible service is disabled',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          const ViberMateApp(previewMode: true, preferChinese: false),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.tune).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('environment-create')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('environment-create-name')),
          'Claude on OpenAI',
        );
        await tester.pumpAndSettle();

        // Pick Claude Code, switch destination to Another service, and choose
        // OpenAI API (translated route, no mappings yet).
        await tester.tap(
          find.byKey(const Key('environment-client-plan-target')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Claude Code').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Another service'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('environment-endpoint-catalog')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OpenAI API').last);
        await tester.pumpAndSettle();

        // Composer auto-applies complete choice on Review; Review must block
        // Publish until user maps models or opts in to sending names unchanged.
        await tester.tap(find.byKey(const Key('environment-create-review')));
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'environment-review-model-warning-',
                ),
          ),
          findsOneWidget,
        );
        var publishButton = tester.widget<FilledButton>(
          find.byKey(const Key('environment-create-publish')),
        );
        expect(publishButton.onPressed, isNull);

        await tester.tap(
          find.byKey(const Key('environment-review-send-models-unchanged')),
        );
        await tester.pumpAndSettle();
        publishButton = tester.widget<FilledButton>(
          find.byKey(const Key('environment-create-publish')),
        );
        expect(publishButton.onPressed, isNotNull);

        // Return to editor and switch composer agent to Codex: Anthropic API
        // appears in the menu as a disabled incompatible option.
        await tester.tap(
          find.byKey(const Key('environment-create-impact-back')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('environment-client-plan-target')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Codex').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Another service'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('environment-endpoint-catalog')));
        await tester.pumpAndSettle();
        expect(find.text('Anthropic API'), findsWidgets);
        final catalogField = tester.widget<CompactSelectField<String>>(
          find.byKey(const Key('environment-endpoint-catalog')),
        );
        final incompatibleItems = catalogField.items
            .where((item) => item.value == 'target.anthropic.official')
            .toList();
        expect(incompatibleItems, isNotEmpty);
        expect(incompatibleItems.first.enabled, isFalse);
      },
    );

    testWidgets('routing-14: 5 columns render at 1024px in EN and ZH', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1024, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final preferChinese in const [false, true]) {
        await tester.pumpWidget(
          ViberMateApp(
            key: ValueKey(preferChinese),
            previewMode: true,
            preferChinese: preferChinese,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.tune).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('environment-row-work')));
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'environment-path-columns-',
                ),
          ),
          findsWidgets,
        );
        expect(find.text(preferChinese ? '发送到' : 'Send to'), findsWidgets);
        expect(
          find.text(preferChinese ? '出口' : 'Leaves through'),
          findsWidgets,
        );
      }
    });

    test(
      'routing-7 & routing-10: diffEnvironmentDraft detects account, route, and model changes',
      () async {
        final api = PreviewControlApi();
        final dashboard = await api.loadDashboard();
        final work = dashboard.environments.firstWhere((e) => e.id == 'work');
        final copy = AppCopy.forLanguage(AppLanguage.english);

        final noOp = diffEnvironmentDraft(
          base: work,
          candidate: work,
          endpoints: dashboard.endpoints,
          accounts: dashboard.accounts,
          copy: copy,
        );
        expect(noOp.isEmpty, isTrue);
        expect(noOp.accountChanged, isFalse);

        final client = work.clientEndpoints.firstWhere(
          (c) => c.id == 'claude-client',
        );
        final plan = client.protocolPlans.first;
        final route = plan.routes.first;
        final lab = dashboard.accounts.firstWhere(
          (a) => a.id == 'anthropic-lab',
        );
        final updatedEndpoints = assignEnvironmentRouteAccountPolicy(
          endpoints: work.clientEndpoints,
          clientEndpointId: client.id,
          protocolPlanId: plan.id,
          routeId: route.id,
          policy: fixedRouteAccountPolicy(lab),
          availableAccounts: dashboard.accounts,
        );
        final candidate = EnvironmentRecord(
          id: work.id,
          revision: work.revision + 1,
          name: work.name,
          state: work.state,
          digest: work.digest,
          systemOwned: work.systemOwned,
          clientEndpoints: updatedEndpoints,
          pluginBindings: work.pluginBindings,
          budgetPolicy: work.budgetPolicy,
          contentRecording: work.contentRecording,
          launchEnvironment: work.launchEnvironment,
          policySet: work.policySet,
          clientToolAccess: work.clientToolAccess,
          captureScope: work.captureScope,
        );
        final diff = diffEnvironmentDraft(
          base: work,
          candidate: candidate,
          endpoints: dashboard.endpoints,
          accounts: dashboard.accounts,
          copy: copy,
        );
        expect(diff.isNotEmpty, isTrue);
        expect(diff.accountChanged, isTrue);
        expect(
          diff.entries.any((e) => e.summary.contains('Anthropic · Lab')),
          isTrue,
        );
      },
    );
  });
}
