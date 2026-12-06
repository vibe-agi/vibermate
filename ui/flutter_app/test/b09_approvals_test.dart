import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/network_view.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

void main() {
  test(
    'normalizeRuleHostAndPort cleans URLs, paths, ports, and trailing dots',
    () {
      expect(normalizeRuleHostAndPort('https://GitHub.com/foo:8443'), (
        host: 'github.com',
        port: '8443',
      ));
      expect(
        normalizeRuleHostAndPort('https://API.Example.com:9443/v1?x=1#frag'),
        (host: 'api.example.com', port: '9443'),
      );
      expect(normalizeRuleHostAndPort('  api.openai.com.  '), (
        host: 'api.openai.com',
        port: null,
      ));
      expect(normalizeRuleHostAndPort('*.github.com'), (
        host: '*.github.com',
        port: null,
      ));
    },
  );

  testWidgets(
    'B09 rules draft survives tab and sidebar switches, supports Undo/Discard, and saves in one click',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('workbench-tab-network')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('network-tab-rules')));
      await tester.pumpAndSettle();

      // Header columns & remembered rule name (`approvals-8`).
      expect(find.text('Destination'), findsOneWidget);
      expect(find.text('Decision'), findsOneWidget);
      expect(find.text('Priority'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('github.com · any port'), findsOneWidget);
      expect(find.text('Saved from an approval'), findsOneWidget);

      // Add a rule with URL normalization (`approvals-9`).
      await tester.tap(find.byKey(const Key('rules-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('rule-editor-host')),
        'https://GitHub.com/foo:8443',
      );
      await tester.tap(find.byKey(const Key('rule-editor-save')));
      await tester.pumpAndSettle();

      expect(find.text('github.com:8443'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      expect(find.byKey(const Key('rules-draft-bar')), findsOneWidget);
      expect(
        find.text(
          'Not in force yet: 1 rule added. Save the rules to apply them.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('network-tab-rules-draft-dot')),
        findsOneWidget,
      );

      // Switch to Waiting tab and another sidebar page, then return (`approvals-1`).
      await tester.tap(find.byKey(const Key('network-tab-approvals')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workbench-tab-captures')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workbench-tab-network')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('network-tab-rules')));
      await tester.pumpAndSettle();

      expect(find.text('github.com:8443'), findsOneWidget);
      expect(find.byKey(const Key('rules-draft-bar')), findsOneWidget);

      // Remove a published rule, verify Undo restores it, then save in one click.
      await tester.tap(find.byKey(const Key('rule-remove-allow-anthropic')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('rule-undo-allow-anthropic')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('rule-undo-allow-anthropic')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('rule-undo-allow-anthropic')), findsNothing);

      await tester.tap(find.byKey(const Key('rules-save')));
      await tester.pumpAndSettle();
      expect(
        find.text('Rules saved. New connections use them now.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('rules-draft-bar')), findsNothing);
      expect(
        find.byKey(const Key('network-tab-rules-draft-dot')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'B09 switching mode to Block pre-checks only model service hosts and allows adding them',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('workbench-tab-network')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('network-tab-rules')));
      await tester.pumpAndSettle();

      expect(find.text('Hosts without a rule'), findsOneWidget);
      expect(find.byKey(const Key('rules-recent-hosts-box')), findsNothing);

      // Switch draft mode to Block (`approvals-4`, `approvals-beginner-1`).
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('rules-mode')),
          matching: find.text('Block'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('rules-recent-hosts-box')), findsOneWidget);
      final openaiCheck = tester.widget<Checkbox>(
        find.byKey(const Key('recent-host-check-api.openai.com:443')),
      );
      final relayCheck = tester.widget<Checkbox>(
        find.byKey(const Key('recent-host-check-tokyo.orbitrelay.example:443')),
      );
      expect(openaiCheck.value, isTrue);
      expect(relayCheck.value, isFalse);

      await tester.tap(find.byKey(const Key('rules-allow-selected-hosts')));
      await tester.pumpAndSettle();

      expect(find.text('api.openai.com:443'), findsOneWidget);
      expect(
        find.byKey(const Key('recent-host-check-api.openai.com:443')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'B09 Waiting shows source headline, Always menu confirmation, native tool card, and Decided Change rule',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('workbench-tab-network')));
      await tester.pumpAndSettle();

      // Network question (`approvals-2`, `approvals-13`).
      expect(
        find.text('Claude Code and Codex want to connect to github.com'),
        findsOneWidget,
      );
      expect(find.text('Network access'), findsWidgets);

      // Native tool question rendered in shared card (`approvals-7`).
      expect(find.text('Codex wants to use read_file'), findsOneWidget);
      expect(find.text("Uses the agent's own sign-in"), findsOneWidget);
      final showAllKey = Key('native-approval-${'a' * 32}-show-all-0');
      expect(find.byKey(showAllKey), findsOneWidget);

      // Always... MenuAnchor opens confirmation naming the action (`approvals-3`).
      await tester.tap(
        find.byKey(
          const Key('approval-approval-network-github-permanent-menu'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const Key('approval-approval-network-github-allow-once-host_port'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Always allow github.com:443?'), findsOneWidget);
      expect(find.text('Always allow'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Decided recently 'Change rule' opens Rules editor (`approvals-8`).
      final changeRule = find.byKey(
        const Key('decided-change-rule-approval-past-telemetry'),
      );
      await tester.dragUntilVisible(
        changeRule,
        find.byType(ListView).last,
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      await tester.tap(changeRule);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('rule-editor-frame')), findsOneWidget);
      final hostField = tester.widget<TextFormField>(
        find.byKey(const Key('rule-editor-host')),
      );
      expect(hostField.controller?.text, 'telemetry.example.net');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Connection log shows Decided by & Answer in Waiting (`approvals-12`, `approvals-beginner-4`).
      await tester.tap(find.byKey(const Key('network-tab-connections')));
      await tester.pumpAndSettle();
      expect(find.text('Decided by'), findsOneWidget);
      expect(find.text('Retained state'), findsNothing);
      expect(find.text('Rule: github.com (Ask me)'), findsOneWidget);
      expect(find.text('No rule: Allow and log'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('connection-8')));
      await tester.pumpAndSettle();
      final answerInWaiting = find.byKey(
        const Key('connection-answer-waiting-connection-8'),
      );
      expect(answerInWaiting, findsOneWidget);
      await tester.tap(answerInWaiting);
      await tester.pumpAndSettle();
      expect(
        find.text('Claude Code and Codex want to connect to github.com'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'B09 tool_intent and client_root_ask never leak aggregateKey and empty monitor mode offers Ask me',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi(seedCaptures: false);
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
      );
      await controller.initialize();
      final now = DateTime.now().toUtc();
      const toolDigest = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      const rootDigest = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
      controller.networkData = NetworkData(
        approvals: [
          ApprovalRecord(
            id: 'approval-tool-1',
            revision: 1,
            kind: 'tool_intent',
            state: 'pending',
            risk: 'high',
            titleKey: 'approval.toolIntent.title',
            summaryKey: 'approval.toolIntent.summary',
            aggregateKey: toolDigest,
            exchangeId: 'ex-1',
            environmentId: 'work',
            environmentRevision: 7,
            environmentDigest: 'a' * 64,
            routeId: 'route-1',
            routeRevision: 1,
            target: null,
            subjectRefs: const ['call-1', 'call-2'],
            subjectLabels: const ['Bash', 'Write'],
            requestCount: 1,
            waiterCount: 1,
            choices: const [
              ApprovalChoice(
                decision: 'allow-once',
                scope: 'request',
                labelKey: 'approval.toolIntent.choice.allowOnce',
              ),
              ApprovalChoice(
                decision: 'deny',
                scope: 'request',
                labelKey: 'approval.toolIntent.choice.deny',
              ),
            ],
            createdAt: now.subtract(const Duration(seconds: 20)),
            expiresAt: now.add(const Duration(minutes: 4)),
            resolvedAt: null,
            decision: null,
            decisionScope: null,
            terminalReason: null,
          ),
          ApprovalRecord(
            id: 'approval-root-1',
            revision: 1,
            kind: 'client_root_ask',
            state: 'pending',
            risk: 'high',
            titleKey: 'approval.clientRootAsk.title',
            summaryKey: 'approval.clientRootAsk.summary',
            aggregateKey: rootDigest,
            exchangeId: null,
            environmentId: null,
            environmentRevision: null,
            environmentDigest: null,
            routeId: null,
            routeRevision: null,
            target: null,
            subjectRefs: const ['client-signer:claude-code'],
            subjectLabels: const [
              '/Applications/Claude.app/Contents/MacOS/claude',
            ],
            requestCount: 1,
            waiterCount: 1,
            choices: const [
              ApprovalChoice(
                decision: 'allow-once',
                scope: 'request',
                labelKey: 'approval.clientRootAsk.choice.allowOnce',
              ),
              ApprovalChoice(
                decision: 'deny',
                scope: 'request',
                labelKey: 'approval.clientRootAsk.choice.denyOnce',
              ),
            ],
            createdAt: now.subtract(const Duration(seconds: 5)),
            expiresAt: now.add(const Duration(seconds: 25)),
            resolvedAt: null,
            decision: null,
            decisionScope: null,
            terminalReason: null,
          ),
        ],
        rules: const ConnectionRuleSet(revision: 1, rules: [], mode: 'monitor'),
        connections: const ConnectionPage(items: [], nextCursor: null),
        egressAttempts: const EgressAttemptPage(items: [], nextCursor: null),
      );
      controller.pendingApprovals = controller.networkData!.approvals;
      controller.decidedApprovals = const [];

      final copy = AppCopy.forLanguage(AppLanguage.english);
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: AnimatedBuilder(
              animation: controller,
              builder: (context, _) =>
                  NetworkView(controller: controller, copy: copy),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Tools: Bash, Write'), findsOneWidget);
      expect(find.text('Certificate'), findsOneWidget);
      expect(
        find.text(
          'Let ViberMate read Claude Code’s encrypted requests for this launch?',
        ),
        findsOneWidget,
      );
      expect(find.text('Allow for this launch'), findsOneWidget);
      expect(find.text('Start without it'), findsOneWidget);
      // Digests must never appear outside Technical details (`approvals-6`).
      expect(find.text(toolDigest), findsNothing);
      expect(find.text(rootDigest), findsNothing);

      // Opening Technical details reveals routing set link and aggregate key.
      await tester.tap(
        find.byKey(const Key('approval-technical-approval-tool-1')),
      );
      await tester.pump();
      expect(find.text('Routing set: Work · version 7'), findsOneWidget);
      expect(find.text(toolDigest), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'B09 empty Waiting in Allow and log mode offers Ask me about new hosts draft',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi(
        seedCaptures: false,
        seedConfiguration: false,
      );
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: true,
        closeRuntime: api.close,
      );
      await controller.initialize();
      await controller.refreshNetwork();

      final copy = AppCopy.forLanguage(AppLanguage.english);
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: AnimatedBuilder(
              animation: controller,
              builder: (context, _) =>
                  NetworkView(controller: controller, copy: copy),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Nothing is waiting. Right now your agents can connect to any host without asking you.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('waiting-ask-new-hosts')), findsOneWidget);
      await tester.tap(find.byKey(const Key('waiting-ask-new-hosts')));
      await tester.pumpAndSettle();

      expect(controller.networkPanel, NetworkViewPanel.rules);
      expect(controller.rulesDraftMode, 'ask_unknown');
      expect(controller.connectionRulesDraftDirty, isTrue);
      expect(find.byKey(const Key('rules-draft-bar')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.pump();
    },
  );
}
