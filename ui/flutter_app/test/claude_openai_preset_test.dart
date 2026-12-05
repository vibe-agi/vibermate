import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/account_facts_models.dart';
import 'package:vibermate_app/core/api/control_api.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/bootstrap/runtime_connection.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/claude_model_defaults.dart';
import 'package:vibermate_app/features/workbench/claude_openai_preset.dart';
import 'package:vibermate_app/features/workbench/environments_view.dart';
import 'package:vibermate_app/features/workbench/openai_context_windows.dart';
import 'package:vibermate_app/features/workbench/provider_accounts_view.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

final class _PresetControlApi extends Fake
    implements ControlApi, ProtocolPathReader {
  _PresetControlApi({
    this.returnNullProtocolPaths = false,
    this.modelsOverride,
    this.failModels = false,
  }) : preview = PreviewControlApi();

  final PreviewControlApi preview;
  final bool returnNullProtocolPaths;
  final List<UpstreamModel>? modelsOverride;
  final bool failModels;

  @override
  Future<DashboardData> loadDashboard() => preview.loadDashboard();

  @override
  Future<List<ApprovalRecord>> pendingApprovals() => preview.pendingApprovals();

  @override
  Future<List<ProtocolPathCapability>?> protocolPaths() async {
    if (returnNullProtocolPaths) return null;
    return preview.protocolPaths();
  }

  @override
  Future<UpstreamModelCatalog> upstreamModels(
    String endpointId, {
    required String accountId,
    bool refresh = false,
    bool codexCapabilities = false,
  }) async {
    if (failModels) {
      throw const ControlProblem(
        status: 502,
        reasonCode: 'upstream_models_unavailable',
        messageKey: 'error.control_result_unknown',
      );
    }
    final catalog = await preview.upstreamModels(
      endpointId,
      accountId: accountId,
      refresh: refresh,
      codexCapabilities: codexCapabilities,
    );
    if (modelsOverride == null) return catalog;
    return UpstreamModelCatalog(
      endpointId: catalog.endpointId,
      endpointRevision: catalog.endpointRevision,
      accountId: catalog.accountId,
      accountRevision: catalog.accountRevision,
      credentialEpoch: catalog.credentialEpoch,
      observedAt: catalog.observedAt,
      availabilitySource: catalog.availabilitySource,
      models: modelsOverride!,
    );
  }

  @override
  Future<ProviderAccount> createProviderAccount({
    required String id,
    required String displayName,
    required String upstreamEndpointId,
    bool unlinked = false,
    required String kind,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
  }) => preview.createProviderAccount(
    id: id,
    displayName: displayName,
    upstreamEndpointId: upstreamEndpointId,
    unlinked: unlinked,
    kind: kind,
    secret: secret,
    codexAuthJson: codexAuthJson,
    headerPolicy: headerPolicy,
  );

  @override
  Future<ProviderAccount> setProviderAccountSettings(
    ProviderAccount account, {
    required EgressProfileRevision? egressProfile,
    required bool automaticRefresh,
    String? cyberAccessProgram,
    bool? allowTranslatedClients,
  }) => preview.setProviderAccountSettings(
    account,
    egressProfile: egressProfile,
    automaticRefresh: automaticRefresh,
    cyberAccessProgram: cyberAccessProgram,
    allowTranslatedClients: allowTranslatedClients,
  );

  @override
  Future<EnvironmentDraft> environmentDraft(String environmentId) =>
      preview.environmentDraft(environmentId);

  @override
  Future<EnvironmentDraft> saveEnvironmentDraft({
    required String environmentId,
    required int expectedBaseRevision,
    required EnvironmentDraftInput input,
  }) => preview.saveEnvironmentDraft(
    environmentId: environmentId,
    expectedBaseRevision: expectedBaseRevision,
    input: input,
  );

  @override
  Future<EnvironmentImpact> previewEnvironmentDraft(
    String environmentId,
    int draftRevision,
  ) => preview.previewEnvironmentDraft(environmentId, draftRevision);

  @override
  Future<EnvironmentPublishResult> publishEnvironmentDraft(
    String environmentId,
    int draftRevision,
  ) => preview.publishEnvironmentDraft(environmentId, draftRevision);

  @override
  Future<AccountFacts> accountFacts(String id, {bool history = false}) =>
      preview.accountFacts(id, history: history);

  @override
  Future<CodeLibraryCatalog> codeLibrary() => preview.codeLibrary();

  @override
  Future<void> close() => preview.close();
}

WorkbenchController _newController(
  _PresetControlApi api, {
  bool terminalManagement = true,
  RuntimeWebPrincipal? webPrincipal,
}) => WorkbenchController(
  api: api,
  terminalCommands: PreviewTerminalCommandService(),
  previewMode: true,
  terminalManagement: terminalManagement,
  webPrincipal: webPrincipal,
  closeRuntime: api.close,
);

Widget _wrap(Widget child) => MaterialApp(
  theme: ViberTheme.light(),
  home: Scaffold(body: child),
);

void main() {
  final english = AppCopy.forLanguage(AppLanguage.english);
  final chinese = AppCopy.forLanguage(AppLanguage.simplifiedChinese);

  test(
    'pickClaudePresetModelDefaults handles loaded, missing, and failed lists',
    () {
      final loaded = pickClaudePresetModelDefaults(const [
        'gpt-6.2-astra',
        'gpt-6.2-sol',
        'gpt-6-luna',
      ]);
      expect(loaded.checkedAgainstAccount, isTrue);
      expect(loaded.missingRows, isEmpty);
      expect(loaded.values['opus'], 'gpt-6.2-astra');
      expect(loaded.values['sonnet'], 'gpt-6.2-sol');
      expect(loaded.values['haiku'], 'gpt-6-luna');
      expect(loaded.values['other'], 'gpt-6.2-sol');

      final missing = pickClaudePresetModelDefaults(const ['custom-model-1']);
      expect(missing.checkedAgainstAccount, isTrue);
      expect(
        missing.missingRows,
        containsAll(['opus', 'sonnet', 'haiku', 'other']),
      );
      expect(missing.values['opus'], isEmpty);

      final failed = pickClaudePresetModelDefaults(null);
      expect(failed.checkedAgainstAccount, isFalse);
      expect(failed.missingRows, isEmpty);
      expect(failed.values['opus'], 'gpt-6.2-astra');
      expect(failed.values['sonnet'], 'gpt-6.2-sol');
      expect(failed.values['haiku'], 'gpt-6-luna');
      expect(failed.values['other'], 'gpt-6.2-sol');
    },
  );

  test(
    'openAIAutoCompactWindow computes smallest verified API window or null',
    () {
      expect(openAIAutoCompactWindow(const ['gpt-5.4', 'gpt-5.4']), 400000);
      expect(openAIAutoCompactWindow(const ['gpt-5.4', 'o3']), 200000);
      expect(
        openAIAutoCompactWindow(const ['gpt-6.2-astra', 'gpt-5.4']),
        isNull,
      );
      expect(openAIAutoCompactWindow(const []), isNull);
    },
  );

  test(
    'buildClaudeOpenAIPresetDraft emits exact globs, wire profile, and launch env',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final paths = (await api.protocolPaths())!;
      final openAI = dashboard.endpoints.firstWhere(
        (endpoint) => endpoint.id == 'target.openai.official',
      );
      final openAIAccount = dashboard.accounts.firstWhere(
        (account) => account.id == 'openai-work',
      );

      final draft = buildClaudeOpenAIPresetDraft(
        name: 'Claude Code · OpenAI',
        endpoint: openAI,
        account: openAIAccount,
        rowModels: const {
          'opus': 'gpt-5.4',
          'sonnet': 'o3',
          'haiku': 'gpt-5-mini',
          'other': 'o3',
        },
        availableAccounts: dashboard.accounts,
        protocolPaths: paths,
        identityNonce: 'preset-test',
      );

      expect(draft.name, 'Claude Code · OpenAI');
      expect(draft.clientEndpoints, hasLength(1));
      final client = draft.clientEndpoints.single;
      expect(client.clientOrigin, Uri.parse('https://api.anthropic.com'));
      final plan = client.protocolPlans.single;
      expect(plan.clientProtocol, 'anthropic_messages');
      final route = plan.routes.single;
      expect(route.endpointId, 'target.openai.official');
      expect(route.backendProtocol, 'openai_responses');
      expect(route.wireProfileRef, 'vibermate');
      expect(route.accountPolicy.mode, 'fixed');
      expect(route.accountPolicy.fixedAccountId, openAIAccount.id);
      expect(route.modelPolicy.mode, 'map');
      expect(
        route.modelPolicy.mappings.map(
          (mapping) =>
              (mapping.requestedModel, mapping.upstreamModel, mapping.match),
        ),
        const [
          ('claude-*opus*', 'gpt-5.4', EnvironmentModelMatch.glob),
          ('claude-*fable*', 'gpt-5.4', EnvironmentModelMatch.glob),
          ('claude-*sonnet*', 'o3', EnvironmentModelMatch.glob),
          ('claude-*haiku*', 'gpt-5-mini', EnvironmentModelMatch.glob),
          ('claude-*', 'o3', EnvironmentModelMatch.glob),
        ],
      );
      expect(draft.launchEnvironment.setEnv, const {
        'CLAUDE_CODE_ATTRIBUTION_HEADER': '0',
        'CLAUDE_STREAM_IDLE_TIMEOUT_MS': '1800000',
        'CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS': '180000',
        'CLAUDE_CODE_AUTO_COMPACT_WINDOW': '200000',
      });
    },
  );

  testWidgets(
    'Quick setup publishes a new Claude-on-OpenAI routing set and shows launch command and platform note',
    (tester) async {
      final api = _PresetControlApi();
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      await tester.pumpWidget(
        _wrap(
          ClaudeOpenAIPresetDialog(
            controller: controller,
            copy: english,
            localUnrecognizedPlatformOverride: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // OpenAI API account is selectable; un-opted-in ChatGPT account is shown disabled.
      expect(
        find.byKey(const Key('preset-account-openai-work')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('preset-account-codex-pro')), findsOneWidget);
      expect(
        find.text(english('preset.claude_openai.account.chatgpt')),
        findsOneWidget,
      );

      final publishButton = find.byKey(const Key('preset-create-publish'));
      await tester.ensureVisible(publishButton);
      await tester.tap(publishButton);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('preset-claude-openai-done')),
        findsOneWidget,
      );
      expect(
        find.text('vibermate run --env claude-openai -- claude'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('preset-unrecognized-note')), findsOneWidget);

      final published = controller.data!.environments.firstWhere(
        (env) => env.id == 'claude-openai',
      );
      expect(published.routes.single.backendProtocol, 'openai_responses');
      expect(published.routes.single.wireProfileRef, 'vibermate');
      expect(
        published.launchEnvironment.setEnv['CLAUDE_CODE_ATTRIBUTION_HEADER'],
        '0',
      );
    },
  );

  testWidgets('Done screen hides platform note when override is false', (
    tester,
  ) async {
    final api = _PresetControlApi();
    final controller = _newController(api);
    addTearDown(controller.dispose);
    await controller.refresh(selectDefaults: true);

    await tester.pumpWidget(
      _wrap(
        ClaudeOpenAIPresetDialog(
          controller: controller,
          copy: english,
          localUnrecognizedPlatformOverride: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final publishButton = find.byKey(const Key('preset-create-publish'));
    await tester.ensureVisible(publishButton);
    await tester.tap(publishButton);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('preset-claude-openai-done')), findsOneWidget);
    expect(find.byKey(const Key('preset-unrecognized-note')), findsNothing);
  });

  testWidgets(
    'Paste API key inline creates and selects an OpenAI API key account',
    (tester) async {
      final api = _PresetControlApi();
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      await tester.pumpWidget(
        _wrap(
          ClaudeOpenAIPresetDialog(
            controller: controller,
            copy: english,
            localUnrecognizedPlatformOverride: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preset-paste-api-key')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('preset-api-key-input')),
        'sk-test-inline-key-1234',
      );
      await tester.tap(find.byKey(const Key('preset-api-key-save')));
      await tester.pumpAndSettle();

      expect(
        controller.data!.accounts.any(
          (account) =>
              account.displayName == 'OpenAI API key' &&
              account.isLinkedTo('target.openai.official'),
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'Live model list without seed candidates blocks publish until user selects models',
    (tester) async {
      final api = _PresetControlApi(
        modelsOverride: const [
          UpstreamModel(
            id: 'custom-responses-model',
            displayName: 'Custom Model',
            ownedBy: 'custom',
            verifiedAvailable: true,
            contextLimit: 200000,
            outputLimit: 32000,
          ),
        ],
      );
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      await tester.pumpWidget(
        _wrap(ClaudeOpenAIPresetDialog(controller: controller, copy: english)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('preset-models-missing')), findsOneWidget);
      final publish = tester.widget<FilledButton>(
        find.byKey(const Key('preset-create-publish')),
      );
      expect(publish.onPressed, isNull);
    },
  );

  testWidgets(
    'Failed live model fetch marks rows unchecked and allows text editing',
    (tester) async {
      final api = _PresetControlApi(failModels: true);
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      await tester.pumpWidget(
        _wrap(ClaudeOpenAIPresetDialog(controller: controller, copy: english)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('preset-models-unchecked')), findsOneWidget);
      expect(find.byKey(const Key('preset-model-input-opus')), findsOneWidget);
      final publish = tester.widget<FilledButton>(
        find.byKey(const Key('preset-create-publish')),
      );
      expect(publish.onPressed, isNotNull);
    },
  );

  testWidgets(
    'Runtime without anthropic_messages -> openai_responses shows needs_runtime guard',
    (tester) async {
      final api = _PresetControlApi(returnNullProtocolPaths: true);
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      await tester.pumpWidget(
        _wrap(ClaudeOpenAIPresetDialog(controller: controller, copy: english)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('preset-needs-runtime-notice')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('preset-create-publish')), findsNothing);
    },
  );

  testWidgets(
    'Stage 2 opted-in ChatGPT account requires ack checkbox and publishes with follow-client',
    (tester) async {
      final api = _PresetControlApi();
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      final codexAccount = controller.data!.accounts.firstWhere(
        (account) => account.id == 'codex-pro',
      );
      await controller.setProviderAccountSettings(
        codexAccount,
        egressProfile: codexAccount.egressProfile,
        automaticRefresh: codexAccount.automaticRefresh,
        allowTranslatedClients: true,
      );

      await tester.pumpWidget(
        _wrap(
          ClaudeOpenAIPresetDialog(
            controller: controller,
            copy: english,
            initialAccountId: 'codex-pro',
            localUnrecognizedPlatformOverride: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('preset-chatgpt-terms-box')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('preset-create-publish')),
            )
            .onPressed,
        isNull,
      );

      final ack = find.byKey(const Key('preset-chatgpt-ack'));
      await tester.ensureVisible(ack);
      await tester.tap(ack);
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('preset-create-publish')),
            )
            .onPressed,
        isNotNull,
      );

      final publishButton = find.byKey(const Key('preset-create-publish'));
      await tester.ensureVisible(publishButton);
      await tester.tap(publishButton);
      await tester.pumpAndSettle();

      final published = controller.data!.environments.firstWhere(
        (env) => env.id == 'claude-chatgpt',
      );
      expect(published.routes.single.backendProtocol, 'openai_responses');
      expect(published.routes.single.wireProfileRef, 'follow-client');
      expect(published.routes.single.accountPolicy.mode, 'fixed');
      expect(published.routes.single.accountPolicy.fixedAccountId, 'codex-pro');
    },
  );

  testWidgets(
    'Non-owner remote user cannot select an opted-in ChatGPT account in the preset',
    (tester) async {
      final api = _PresetControlApi();
      final controller = _newController(
        api,
        terminalManagement: false,
        webPrincipal: const RuntimeWebPrincipal(
          id: 'member-1',
          username: 'teammate',
          role: RuntimeWebRole.member,
        ),
      );
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      final codexAccount = controller.data!.accounts.firstWhere(
        (account) => account.id == 'codex-pro',
      );
      await controller.setProviderAccountSettings(
        codexAccount,
        egressProfile: codexAccount.egressProfile,
        automaticRefresh: codexAccount.automaticRefresh,
        allowTranslatedClients: true,
      );
      expect(controller.canUseTranslatedChatGPTPreset, isFalse);

      await tester.pumpWidget(
        _wrap(
          ClaudeOpenAIPresetDialog(
            controller: controller,
            copy: english,
            initialAccountId: 'codex-pro',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Opted-in ChatGPT account remains disabled for non-owner remote users;
      // OpenAI API account is selected instead and ChatGPT terms box is hidden.
      expect(find.byKey(const Key('preset-chatgpt-terms-box')), findsNothing);
      expect(
        find.text(english('preset.claude_openai.account.chatgpt')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Routing composer offers Send as protocol selector and shows disabled ChatGPT entry',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _PresetControlApi();
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      await tester.pumpWidget(
        _wrap(EnvironmentsView(controller: controller, copy: english)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('environment-create')));
      await tester.pumpAndSettle();

      // Pick Anthropic Messages client flow and switch destination to Upstream.
      final target = find.byKey(const Key('environment-client-plan-target'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      await tester.tap(find.text('https://api.anthropic.com').last);
      await tester.pumpAndSettle();

      final destination = find.byKey(const Key('environment-destination-kind'));
      await tester.ensureVisible(destination);
      await tester.tap(
        find.descendant(
          of: destination,
          matching: find.text(
            english('environment.destination.upstream.short'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open the upstream service catalog: ChatGPT is shown disabled with reason,
      // and OpenAI API shows "Translated to OpenAI Chat".
      final catalog = find.byKey(const Key('environment-endpoint-catalog'));
      await tester.ensureVisible(catalog);
      await tester.tap(catalog);
      await tester.pumpAndSettle();
      expect(
        find.text(english('environment.endpoint.chatgpt_native_only')),
        findsOneWidget,
      );
      await tester.tap(find.textContaining('OpenAI API').last);
      await tester.pumpAndSettle();

      // Send as selector appears with both OpenAI Chat and OpenAI Responses.
      final sendAs = find.byKey(const Key('environment-endpoint-send-as'));
      expect(sendAs, findsOneWidget);
      await tester.ensureVisible(sendAs);
      await tester.tap(sendAs);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(english('environment.endpoint.send_as.responses')).last,
      );
      await tester.pumpAndSettle();

      final addRoute = find.byKey(const Key('environment-add-endpoint'));
      await tester.ensureVisible(addRoute);
      await tester.tap(addRoute);
      await tester.pumpAndSettle();

      expect(
        find.textContaining(english('routes.protocol.openai_responses')),
        findsWidgets,
      );
      expect(find.textContaining('openai_responses'), findsNothing);
    },
  );

  testWidgets(
    'Routing header Quick setup button and Accounts opt-in switch + Use with Claude Code action are wired',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _PresetControlApi();
      final controller = _newController(api);
      addTearDown(controller.dispose);
      await controller.refresh(selectDefaults: true);

      await tester.pumpWidget(
        _wrap(EnvironmentsView(controller: controller, copy: english)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('environment-quick-setup')), findsOneWidget);

      await tester.pumpWidget(
        _wrap(ProviderAccountsView(controller: controller, copy: english)),
      );
      await tester.pumpAndSettle();

      final toggleCodex = find.byKey(
        const Key('provider-account-details-toggle-codex-pro'),
      );
      await tester.ensureVisible(toggleCodex);
      await tester.tap(toggleCodex);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('account-allow-translated-codex-pro')),
        findsOneWidget,
      );

      final toggleOpenAI = find.byKey(
        const Key('provider-account-details-toggle-openai-work'),
      );
      await tester.ensureVisible(toggleOpenAI);
      await tester.tap(toggleOpenAI);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('account-use-claude-code-openai-work')),
        findsOneWidget,
      );
    },
  );

  test(
    'English and Chinese catalogs both define every new preset and composer key',
    () {
      for (final key in const [
        'environment.endpoint.send_as',
        'environment.endpoint.send_as.responses',
        'environment.endpoint.send_as.chat',
        'environment.endpoint.chatgpt_native_only',
        'preset.quick_setup',
        'preset.claude_openai.title',
        'preset.claude_openai.subtitle',
        'preset.claude_openai.account',
        'preset.claude_openai.account.paste',
        'preset.claude_openai.account.other',
        'preset.claude_openai.account.billing',
        'preset.claude_openai.account.chatgpt',
        'preset.claude_openai.models',
        'preset.claude_openai.model.opus',
        'preset.claude_openai.model.sonnet',
        'preset.claude_openai.model.haiku',
        'preset.claude_openai.model.other',
        'preset.claude_openai.models.hint',
        'preset.claude_openai.model.missing',
        'preset.claude_openai.model.unchecked',
        'preset.claude_openai.name',
        'preset.claude_openai.differences',
        'preset.claude_openai.create',
        'preset.claude_openai.ready',
        'preset.claude_openai.copy',
        'preset.claude_openai.unrecognized_note',
        'preset.claude_openai.needs_runtime',
        'preset.claude_chatgpt.title',
        'preset.claude_chatgpt.terms',
        'preset.claude_chatgpt.ack',
        'provider_accounts.allow_translated.label',
        'provider_accounts.allow_translated.detail',
        'provider_accounts.use_with_claude_code',
      ]) {
        expect(english.maybe(key), isNotNull, reason: 'missing EN $key');
        expect(chinese.maybe(key), isNotNull, reason: 'missing ZH $key');
      }
    },
  );
}
