import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/features/workbench/environment_editing.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';

void main() {
  test(
    'client tool permission rejects incomplete enabled response and null',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final work = (await api.loadDashboard()).environments.firstWhere(
        (value) => value.id == 'work',
      );
      final legacy = work.toJson();
      expect(
        EnvironmentRecord.fromJson(
          legacy,
          'environment',
        ).toJson().containsKey('clientToolAccess'),
        isFalse,
      );
      for (final invalid in [
        null,
        true,
        {'enabled': true},
        {'enabled': 'true'},
        {'enabled': false, 'route': {}},
      ]) {
        expect(
          () => EnvironmentRecord.fromJson({
            ...legacy,
            'clientToolAccess': invalid,
          }, 'environment'),
          throwsA(isA<ControlContractException>()),
        );
      }
      // A strict parser must accept the additive explicit OFF field and omit it.
      final off = EnvironmentRecord.fromJson({
        ...legacy,
        'clientToolAccess': {'enabled': false},
      }, 'environment');
      expect(off.toJson().containsKey('clientToolAccess'), isFalse);
      final route = <String, Object?>{
        'id': 'client.tools.fixture',
        'revision': 1,
        'targetOrigin': 'https://chatgpt.com',
        'path': '/backend-api/ps/mcp',
        'credentialOwner': 'original_client',
        'egressProfile': EgressProfileRevision.direct.toJson(),
        'contract': 'codex_legacy_2025_06_18',
      };
      final on = EnvironmentRecord.fromJson({
        ...legacy,
        'clientToolAccess': {'enabled': true, 'route': route},
      }, 'environment');
      expect(on.clientToolAccessEnabled, isTrue);
      expect(on.toJson()['clientToolAccess'], {
        'enabled': true,
        'route': route,
      });
      expect(
        EnvironmentDraftInput.fromEnvironment(
          on,
          expectedDraftRevision: 0,
        ).toJson()['clientToolAccess'],
        {'enabled': true},
      );
      expect(
        EnvironmentDraftInput.fromEnvironment(
          on,
          expectedDraftRevision: 0,
          clientToolAccessEnabled: false,
        ).toJson().containsKey('clientToolAccess'),
        isFalse,
      );
      expect(
        EnvironmentDraftInput.fromEnvironment(
          on,
          expectedDraftRevision: 0,
        ).copyWith(expectedDraftRevision: 2).clientToolAccessEnabled,
        isTrue,
      );
      for (final field in route.keys) {
        final missing = {...route}..remove(field);
        expect(
          () => EnvironmentRecord.fromJson({
            ...legacy,
            'clientToolAccess': {'enabled': true, 'route': missing},
          }, 'environment'),
          throwsA(isA<ControlContractException>()),
        );
      }
      for (final replacement in <String, Object?>{
        'id': '',
        'revision': 0,
        'targetOrigin': 'https://chatgpt.com/',
        'path': '/guessed',
        'credentialOwner': 'managed_account',
        'contract': 'future',
        'egressProfile': null,
      }.entries) {
        expect(
          () => EnvironmentRecord.fromJson({
            ...legacy,
            'clientToolAccess': {
              'enabled': true,
              'route': {...route, replacement.key: replacement.value},
            },
          }, 'environment'),
          throwsA(isA<ControlContractException>()),
        );
      }
    },
  );
  test(
    'account history grant is explicit, revisioned and survives model edits',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final work = (await api.loadDashboard()).environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;
      final route = plan.routes.first;
      expect(route.allowAccountHistory, isFalse);
      final updated = assignEnvironmentRouteAccountHistory(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        allowed: true,
      );
      final next = updated.first.protocolPlans.first.routes.first;
      expect(next.allowAccountHistory, isTrue);
      expect(next.revision, route.revision + 1);
      expect(next.accountPolicy.revision, route.accountPolicy.revision);
      final parsed = EnvironmentRoute.fromJson(next.toJson(), 'route');
      expect(parsed.allowAccountHistory, isTrue);
      final mapped = assignEnvironmentRouteModelMappings(
        endpoints: updated,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        mappings: const [
          EnvironmentModelMapping(requestedModel: 'one', upstreamModel: 'two'),
        ],
      );
      expect(
        mapped.first.protocolPlans.first.routes.first.allowAccountHistory,
        isTrue,
      );
      final normalized = normalizeEnvironmentDraftRevisions(
        base: work.clientEndpoints,
        edited: mapped,
      );
      expect(
        normalized.first.protocolPlans.first.routes.first.allowAccountHistory,
        isTrue,
      );
      expect(
        normalized.first.protocolPlans.first.routes.first.revision,
        route.revision + 1,
      );
      final accounts = (await api.loadDashboard()).accounts;
      final original = accounts.firstWhere(
        (account) => account.id == route.accountPolicy.fixedAccountId,
      );
      final second = await api.createProviderAccount(
        id: 'account.history-other',
        displayName: 'Other account',
        upstreamEndpointId: route.endpointId,
        kind: original.kind,
        secret: 'synthetic-credential',
        headerPolicy: const ProviderAccountHeaderPolicy(),
      );
      final changed = assignEnvironmentRouteAccountPolicy(
        endpoints: normalized,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        policy: fixedRouteAccountPolicy(second),
        availableAccounts: [...accounts, second],
      );
      expect(
        changed.first.protocolPlans.first.routes.first.allowAccountHistory,
        isFalse,
      );
      final scoped = assignEnvironmentRouteAccountPolicy(
        endpoints: normalized,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        policy: fixedRouteAccountPolicy(
          original,
          accounts: [
            ...route.accountPolicy.accounts,
            RouteAccountReference(
              id: second.id,
              revision: second.revision,
              displayName: second.displayName,
            ),
          ],
        ),
        availableAccounts: [...accounts, second],
      );
      expect(
        scoped.first.protocolPlans.first.routes.first.allowAccountHistory,
        isTrue,
      );
      final revoked = assignEnvironmentRouteAccountHistory(
        endpoints: normalized,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        allowed: false,
      );
      expect(
        revoked.first.protocolPlans.first.routes.first.allowAccountHistory,
        isFalse,
      );
      expect(
        revoked.first.protocolPlans.first.routes.first.toJson().containsKey(
          'allowAccountHistory',
        ),
        isFalse,
      );
    },
  );
  test('egress profile selection advances only its protocol path', () async {
    final api = PreviewControlApi();
    addTearDown(api.close);
    final dashboard = await api.loadDashboard();
    final work = dashboard.environments.firstWhere(
      (value) => value.id == 'work',
    );
    final endpoint = work.clientEndpoints.first;
    final plan = endpoint.protocolPlans.first;
    final profile = EgressProfileRevision(
      id: 'profile.office',
      revision: 2,
      displayName: 'Office',
      policy: const TrafficEgressPolicy(
        proxy: TrafficProxyPolicy(kind: 'socks5', endpoint: '127.0.0.1:1080'),
        resolver: TrafficResolverPolicy(
          kind: 'doh',
          dohUrl: 'https://resolver.example/dns-query',
          transport: 'proxy',
        ),
      ),
      publishedAt: DateTime.utc(2026, 8, 27, 1, 2, 3),
    );

    final updated = assignEnvironmentProtocolEgressProfile(
      endpoints: work.clientEndpoints,
      clientEndpointId: endpoint.id,
      protocolPlanId: plan.id,
      profile: profile,
    );
    final nextEndpoint = updated.first;
    final nextPlan = nextEndpoint.protocolPlans.first;
    expect(nextEndpoint.revision, endpoint.revision + 1);
    expect(nextPlan.revision, plan.revision + 1);
    expect(nextPlan.egressProfile, profile);
    expect(
      assignEnvironmentProtocolEgressProfile(
        endpoints: updated,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        profile: profile,
      ),
      same(updated),
    );
  });

  test(
    'ordered transform revisions advance only their protocol path',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;
      final transforms = [
        CodeLibraryTransformRevision(
          id: 'redact-user',
          revision: 2,
          collectionId: 'privacy',
          displayName: 'Redact user',
          policy: const TrafficTransformPolicy(
            requestJavaScript: 'request.headers["x-request"] = "edited";',
            responseJavaScript: '',
          ),
          publishedAt: DateTime.utc(2026, 8, 27, 1, 2, 3),
        ),
        CodeLibraryTransformRevision(
          id: 'mark-time',
          revision: 4,
          collectionId: 'annotations',
          displayName: 'Mark time',
          policy: const TrafficTransformPolicy(
            requestJavaScript: '',
            responseJavaScript: 'response.body = response.body.trim();',
          ),
          publishedAt: DateTime.utc(2026, 8, 27, 2, 3, 4),
        ),
      ];

      final updated = assignEnvironmentProtocolTransforms(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        transforms: transforms,
      );
      final nextEndpoint = updated.first;
      final nextPlan = nextEndpoint.protocolPlans.first;
      expect(nextEndpoint.revision, endpoint.revision + 1);
      expect(nextPlan.revision, plan.revision + 1);
      expect(nextPlan.transforms, transforms);
      expect(nextPlan.egressProfile, plan.egressProfile);
      expect(nextPlan.destination.toJson(), plan.destination.toJson());
      expect(
        assignEnvironmentProtocolTransforms(
          endpoints: updated,
          clientEndpointId: endpoint.id,
          protocolPlanId: plan.id,
          transforms: transforms,
        ),
        same(updated),
      );
    },
  );

  test(
    'Route Account rebinding advances every changed child revision',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;
      final route = plan.routes.firstWhere(
        (value) => value.id == 'anthropic-direct',
      );
      final untouched = plan.routes.firstWhere(
        (value) => value.id == 'orbit-fallback',
      );
      final account = dashboard.accounts.firstWhere(
        (value) => value.id == 'anthropic-lab',
      );

      final updated = assignEnvironmentRouteAccount(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        account: account,
      );
      final nextEndpoint = updated.first;
      final nextPlan = nextEndpoint.protocolPlans.first;
      final nextRoute = nextPlan.routes.firstWhere(
        (value) => value.id == route.id,
      );

      expect(nextEndpoint.revision, endpoint.revision + 1);
      expect(nextPlan.revision, plan.revision + 1);
      expect(nextRoute.revision, route.revision + 1);
      expect(
        nextRoute.accountPolicy.revision,
        route.accountPolicy.revision + 1,
      );
      expect(nextRoute.accountPolicy.mode, 'fixed');
      expect(nextRoute.accountPolicy.fixedAccountId, account.id);
      expect(nextRoute.accountPolicy.accounts.single.id, account.id);
      expect(
        nextRoute.accountPolicy.accounts.single.revision,
        account.revision,
      );
      expect(
        nextPlan.routes.firstWhere((value) => value.id == untouched.id),
        same(untouched),
      );
    },
  );

  test('Route rejects an Account owned by another upstream Endpoint', () async {
    final api = PreviewControlApi();
    addTearDown(api.close);
    final dashboard = await api.loadDashboard();
    final work = dashboard.environments.firstWhere(
      (value) => value.id == 'work',
    );
    final endpoint = work.clientEndpoints.first;
    final plan = endpoint.protocolPlans.first;
    final route = plan.routes.firstWhere(
      (value) => value.id == 'anthropic-direct',
    );
    final foreign = dashboard.accounts.firstWhere(
      (value) => value.id == 'openai-work',
    );

    expect(
      () => assignEnvironmentRouteAccount(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        account: foreign,
      ),
      throwsArgumentError,
    );
  });

  test(
    'choosing the original destination removes synthetic upstream authority',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;

      final updated = setEnvironmentProtocolOriginalDestination(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
      );
      final nextPlan = updated.first.protocolPlans.first;
      expect(nextPlan.destination.kind, 'original');
      expect(nextPlan.destination.upstream, isNull);
      expect(nextPlan.routes, isEmpty);
    },
  );

  test('Route rejects an Account owned by another Endpoint', () async {
    final api = PreviewControlApi();
    addTearDown(api.close);
    final dashboard = await api.loadDashboard();
    final work = dashboard.environments.firstWhere(
      (value) => value.id == 'work',
    );
    final endpoint = work.clientEndpoints.first;
    final plan = endpoint.protocolPlans.first;
    final foreignAccount = dashboard.accounts.firstWhere(
      (account) => account.id == 'openai-work',
    );

    expect(
      () => assignEnvironmentRouteAccount(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: 'orbit-fallback',
        account: foreignAccount,
      ),
      throwsArgumentError,
    );
  });

  test(
    'Route model mapping advances only its owning authority revisions',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;
      final route = plan.routes.firstWhere(
        (value) => value.id == 'anthropic-direct',
      );
      final untouched = plan.routes.firstWhere(
        (value) => value.id == 'orbit-fallback',
      );

      final updated = assignEnvironmentRouteModelMappings(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        mappings: const [
          EnvironmentModelMapping(
            requestedModel: 'claude-sonnet-4-5',
            upstreamModel: 'dashscope_deepseek-v4-flash-0731',
          ),
          EnvironmentModelMapping(
            requestedModel: 'claude-opus-4-1',
            upstreamModel: 'relay/model:opaque',
          ),
        ],
      );
      final nextEndpoint = updated.first;
      final nextPlan = nextEndpoint.protocolPlans.first;
      final nextRoute = nextPlan.routes.firstWhere(
        (value) => value.id == route.id,
      );

      expect(nextEndpoint.revision, endpoint.revision + 1);
      expect(nextPlan.revision, plan.revision + 1);
      expect(nextRoute.revision, route.revision + 1);
      expect(nextRoute.modelPolicy.revision, route.modelPolicy.revision + 1);
      expect(nextRoute.modelPolicy.mode, 'map');
      expect(
        nextRoute.modelPolicy.mappings.map(
          (mapping) => '${mapping.requestedModel}->${mapping.upstreamModel}',
        ),
        [
          'claude-opus-4-1->relay/model:opaque',
          'claude-sonnet-4-5->dashscope_deepseek-v4-flash-0731',
        ],
      );
      expect(nextRoute.accountPolicy, same(route.accountPolicy));
      expect(
        nextPlan.routes.firstWhere((value) => value.id == untouched.id),
        same(untouched),
      );

      final cleared = assignEnvironmentRouteModelMappings(
        endpoints: updated,
        clientEndpointId: nextEndpoint.id,
        protocolPlanId: nextPlan.id,
        routeId: nextRoute.id,
        mappings: const [],
      );
      final clearedRoute = cleared.first.protocolPlans.first.routes.firstWhere(
        (value) => value.id == route.id,
      );
      expect(clearedRoute.modelPolicy.mode, 'passthrough');
      expect(clearedRoute.modelPolicy.mappings, isEmpty);
      expect(clearedRoute.modelPolicy.revision, route.modelPolicy.revision + 2);
    },
  );

  test(
    'draft revision normalization collapses sequential route edits to one transition',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;
      final route = plan.routes.firstWhere(
        (value) => value.id == 'anthropic-direct',
      );
      final account = dashboard.accounts.firstWhere(
        (value) => value.id == 'anthropic-lab',
      );

      final accountEdited = assignEnvironmentRouteAccount(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        account: account,
      );
      final modelEdited = assignEnvironmentRouteModelMappings(
        endpoints: accountEdited,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        mappings: const [
          EnvironmentModelMapping(
            requestedModel: 'claude-opus-4-1',
            upstreamModel: 'dashscope:deepseek-v4-flash-0731',
          ),
        ],
      );

      expect(
        modelEdited.firstWhere((value) => value.id == endpoint.id).revision,
        endpoint.revision + 2,
      );

      final normalized = normalizeEnvironmentDraftRevisions(
        base: work.clientEndpoints,
        edited: modelEdited,
      );
      final normalizedEndpoint = normalized.firstWhere(
        (value) => value.id == endpoint.id,
      );
      final normalizedPlan = normalizedEndpoint.protocolPlans.first;
      final normalizedRoute = normalizedPlan.routes.firstWhere(
        (value) => value.id == route.id,
      );

      expect(normalizedEndpoint.revision, endpoint.revision + 1);
      expect(normalizedPlan.revision, plan.revision + 1);
      expect(normalizedRoute.revision, route.revision + 1);
      expect(
        normalizedRoute.modelPolicy.mappings.single.upstreamModel,
        'dashscope:deepseek-v4-flash-0731',
      );
    },
  );

  test(
    'draft revision normalization starts every new child at revision one',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;
      final route = plan.routes.first;
      final locallyEdited = assignEnvironmentRouteModelMappings(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        mappings: const [
          EnvironmentModelMapping(
            requestedModel: 'claude-client-alias',
            upstreamModel: 'relay/custom:model_1',
          ),
        ],
      );

      final normalized = normalizeEnvironmentDraftRevisions(
        base: const [],
        edited: [locallyEdited.first],
      );
      final normalizedEndpoint = normalized.single;
      final normalizedPlan = normalizedEndpoint.protocolPlans.first;
      final normalizedRoute = normalizedPlan.routes.first;

      expect(normalizedEndpoint.revision, 1);
      expect(normalizedPlan.revision, 1);
      expect(normalizedPlan.clientAdapterPolicy.revision, 1);
      expect(normalizedPlan.destination.upstream!.routeSet.revision, 1);
      expect(normalizedRoute.revision, 1);
      expect(normalizedRoute.accountPolicy.revision, 1);
      expect(normalizedRoute.modelPolicy.revision, 1);
      expect(
        normalizedRoute.modelPolicy.mappings.single.upstreamModel,
        'relay/custom:model_1',
      );
    },
  );

  test('Route model mapping rejects unsafe model IDs', () async {
    final api = PreviewControlApi();
    addTearDown(api.close);
    final dashboard = await api.loadDashboard();
    final work = dashboard.environments.firstWhere(
      (value) => value.id == 'work',
    );
    final endpoint = work.clientEndpoints.first;
    final plan = endpoint.protocolPlans.first;
    final route = plan.routes.first;

    for (final invalid in ['bad\nmodel', 'bad\u007fmodel', '', 'm' * 257]) {
      expect(
        () => assignEnvironmentRouteModelMappings(
          endpoints: work.clientEndpoints,
          clientEndpointId: endpoint.id,
          protocolPlanId: plan.id,
          routeId: route.id,
          mappings: [
            EnvironmentModelMapping(
              requestedModel: 'claude-sonnet-4-5',
              upstreamModel: invalid,
            ),
          ],
        ),
        throwsArgumentError,
      );
    }

    expect(
      () => assignEnvironmentRouteModelMappings(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        mappings: const [
          EnvironmentModelMapping(
            requestedModel: 'claude-sonnet-4-5',
            upstreamModel: 'model-a',
          ),
          EnvironmentModelMapping(
            requestedModel: 'claude-sonnet-4-5',
            upstreamModel: 'model-b',
          ),
        ],
      ),
      throwsArgumentError,
    );
  });

  test(
    'Route glob mappings keep their match, sort like the runtime and bound patterns',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (value) => value.id == 'work',
      );
      final endpoint = work.clientEndpoints.first;
      final plan = endpoint.protocolPlans.first;
      final route = plan.routes.firstWhere(
        (value) => value.id == 'anthropic-direct',
      );
      List<EnvironmentClientEndpoint> assign(
        List<EnvironmentClientEndpoint> endpoints,
        List<EnvironmentModelMapping> mappings,
      ) => assignEnvironmentRouteModelMappings(
        endpoints: endpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        mappings: mappings,
      );
      EnvironmentRoute routeOf(List<EnvironmentClientEndpoint> endpoints) =>
          endpoints.first.protocolPlans.first.routes.firstWhere(
            (value) => value.id == route.id,
          );

      const preset = [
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
        // An exact entry may share a name with a pattern, and stays exact.
        EnvironmentModelMapping(
          requestedModel: 'claude-*',
          upstreamModel: 'gpt-6.2-sol',
        ),
      ];
      final mapped = assign(work.clientEndpoints, preset);
      final mappedRoute = routeOf(mapped);
      expect(mappedRoute.modelPolicy.mode, 'map');
      expect(
        mappedRoute.modelPolicy.mappings.map(
          (mapping) =>
              '${mapping.requestedModel}->${mapping.upstreamModel}:${mapping.match.name}',
        ),
        [
          'claude-*->gpt-6.2-sol:exact',
          'claude-*->gpt-6.2-sol:glob',
          'claude-*opus*->gpt-6.2-astra:glob',
        ],
      );
      // An exact mapping is sent without match, so an older runtime still
      // accepts it; a glob carries it, and both survive the contract.
      final json = mappedRoute.modelPolicy.toJson();
      expect(json['mappings'], [
        {'requestedModel': 'claude-*', 'upstreamModel': 'gpt-6.2-sol'},
        {
          'requestedModel': 'claude-*',
          'upstreamModel': 'gpt-6.2-sol',
          'match': 'glob',
        },
        {
          'requestedModel': 'claude-*opus*',
          'upstreamModel': 'gpt-6.2-astra',
          'match': 'glob',
        },
      ]);
      expect(
        EnvironmentModelPolicy.fromJson(
          json,
          'modelPolicy',
        ).mappings.map((mapping) => mapping.match),
        [
          EnvironmentModelMatch.exact,
          EnvironmentModelMatch.glob,
          EnvironmentModelMatch.glob,
        ],
      );

      // The same set in another order is no change; flipping only the match
      // of one entry is.
      expect(assign(mapped, preset.reversed.toList()), same(mapped));
      final flipped = assign(mapped, const [
        EnvironmentModelMapping(
          requestedModel: 'claude-*opus*',
          upstreamModel: 'gpt-6.2-astra',
        ),
        EnvironmentModelMapping(
          requestedModel: 'claude-*',
          upstreamModel: 'gpt-6.2-sol',
          match: EnvironmentModelMatch.glob,
        ),
        EnvironmentModelMapping(
          requestedModel: 'claude-*',
          upstreamModel: 'gpt-6.2-sol',
        ),
      ]);
      expect(flipped, isNot(same(mapped)));
      expect(
        routeOf(flipped).modelPolicy.revision,
        mappedRoute.modelPolicy.revision + 1,
      );

      for (final invalid in [
        // No star, five stars, too few literal bytes.
        [
          const EnvironmentModelMapping(
            requestedModel: 'claude-opus',
            upstreamModel: 'm',
            match: EnvironmentModelMatch.glob,
          ),
        ],
        [
          const EnvironmentModelMapping(
            requestedModel: '*a*b*c*d*',
            upstreamModel: 'm',
            match: EnvironmentModelMatch.glob,
          ),
        ],
        [
          const EnvironmentModelMapping(
            requestedModel: 'a*b',
            upstreamModel: 'm',
            match: EnvironmentModelMatch.glob,
          ),
        ],
        // The same pattern twice.
        [
          const EnvironmentModelMapping(
            requestedModel: 'claude-*',
            upstreamModel: 'a',
            match: EnvironmentModelMatch.glob,
          ),
          const EnvironmentModelMapping(
            requestedModel: 'claude-*',
            upstreamModel: 'b',
            match: EnvironmentModelMatch.glob,
          ),
        ],
        // Two exact entries the sort does not keep adjacent.
        [
          const EnvironmentModelMapping(
            requestedModel: 'x*yz',
            upstreamModel: 'a',
          ),
          const EnvironmentModelMapping(
            requestedModel: 'x*yz',
            upstreamModel: 'b',
            match: EnvironmentModelMatch.glob,
          ),
          const EnvironmentModelMapping(
            requestedModel: 'x*yz',
            upstreamModel: 'c',
          ),
        ],
        // One pattern more than a route may hold.
        [
          for (var index = 0; index <= maxEnvironmentRouteModelGlobs; index++)
            EnvironmentModelMapping(
              requestedModel: 'model-$index-*',
              upstreamModel: 'm',
              match: EnvironmentModelMatch.glob,
            ),
        ],
      ]) {
        expect(
          () => assign(work.clientEndpoints, invalid),
          throwsArgumentError,
        );
      }
      // Three bytes of one non-ASCII character are enough.
      expect(
        routeOf(
          assign(work.clientEndpoints, const [
            EnvironmentModelMapping(
              requestedModel: '\u6a21*',
              upstreamModel: 'm',
              match: EnvironmentModelMatch.glob,
            ),
          ]),
        ).modelPolicy.mappings.single.isGlob,
        isTrue,
      );
      expect(
        routeOf(
          assign(work.clientEndpoints, [
            for (var index = 0; index < maxEnvironmentRouteModelGlobs; index++)
              EnvironmentModelMapping(
                requestedModel: 'model-$index-*',
                upstreamModel: 'm',
                match: EnvironmentModelMatch.glob,
              ),
          ]),
        ).modelPolicy.mappings.length,
        maxEnvironmentRouteModelGlobs,
      );
    },
  );

  test('adding a retargeted Endpoint requires an Account it owns', () async {
    final api = PreviewControlApi();
    addTearDown(api.close);
    final dashboard = await api.loadDashboard();
    final orbit = dashboard.endpoints.firstWhere(
      (value) => value.id == 'target.orbit.relay',
    );
    final orbitAccount = dashboard.accounts.firstWhere(
      (value) => value.id == 'orbit-team',
    );
    final foreignAccount = dashboard.accounts.firstWhere(
      (value) => value.id == 'anthropic-work',
    );

    expect(
      () => appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: orbit,
        accountPolicy: fixedRouteAccountPolicy(foreignAccount),
        availableAccounts: dashboard.accounts,
        identityNonce: 'missing-account',
      ),
      throwsArgumentError,
    );

    final endpoints = appendEnvironmentUpstreamEndpoint(
      endpoints: const [],
      upstreamEndpoint: orbit,
      accountPolicy: fixedRouteAccountPolicy(orbitAccount),
      availableAccounts: dashboard.accounts,
      identityNonce: 'owned-account',
    );
    final plan = endpoints.single.protocolPlans.single;
    final route = plan.routes.single;
    expect(plan.destination.kind, 'upstream');
    expect(route.endpointId, orbit.id);
    expect(route.accountPolicy.fixedAccountId, orbitAccount.id);
    expect(route.accountPolicy.accounts.single.id, orbitAccount.id);
    expect(route.accountPolicy.accounts.single.revision, orbitAccount.revision);
  });

  test('original destination has no synthetic Route or Account', () {
    final endpoints = appendEnvironmentOriginalDestination(
      endpoints: const [],
      clientOrigin: Uri.parse('https://api.anthropic.com'),
      clientProtocol: 'anthropic_messages',
      identityNonce: 'official-original',
    );
    final plan = endpoints.single.protocolPlans.single;
    expect(plan.destination.kind, 'original');
    expect(plan.destination.upstream, isNull);
    expect(plan.routes, isEmpty);
  });

  test(
    're-adding a removed client graph uses fresh child identities',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final relay = dashboard.endpoints.firstWhere(
        (value) => value.id == 'target.orbit.relay',
      );
      final account = dashboard.accounts.firstWhere(
        (value) => value.id == 'orbit-team',
      );

      final published = appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: relay,
        accountPolicy: fixedRouteAccountPolicy(account),
        availableAccounts: dashboard.accounts,
        identityNonce: 'published-r1',
      ).single;
      final readded = appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: relay,
        accountPolicy: fixedRouteAccountPolicy(account),
        availableAccounts: dashboard.accounts,
        identityNonce: 'draft-r3',
      ).single;

      expect(readded.clientOrigin, published.clientOrigin);
      expect(readded.id, isNot(published.id));
      expect(
        readded.protocolPlans.single.id,
        isNot(published.protocolPlans.single.id),
      );
      expect(
        readded.protocolPlans.single.routes.single.id,
        isNot(published.protocolPlans.single.routes.single.id),
      );
    },
  );

  test(
    'one multi-protocol Endpoint serves independent client protocol plans',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final relay = dashboard.endpoints.firstWhere(
        (value) => value.id == 'target.orbit.relay',
      );
      final account = dashboard.accounts.firstWhere(
        (value) => value.id == 'orbit-team',
      );

      final anthropic = appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: relay,
        accountPolicy: fixedRouteAccountPolicy(account),
        availableAccounts: dashboard.accounts,
        clientProtocol: 'anthropic_messages',
        identityNonce: 'anthropic-flow',
      );
      final combined = appendEnvironmentUpstreamEndpoint(
        endpoints: anthropic,
        upstreamEndpoint: relay,
        accountPolicy: fixedRouteAccountPolicy(account),
        availableAccounts: dashboard.accounts,
        clientProtocol: 'openai_responses',
        identityNonce: 'responses-flow',
      );

      expect(combined, hasLength(2));
      expect(combined.map((endpoint) => endpoint.clientOrigin.toString()), [
        'https://api.anthropic.com',
        'https://api.openai.com',
      ]);
      expect(
        combined.map(
          (endpoint) => endpoint.protocolPlans.single.clientProtocol,
        ),
        ['anthropic_messages', 'openai_responses'],
      );
      expect(
        combined.map(
          (endpoint) => endpoint.protocolPlans.single.routes.single.endpointId,
        ),
        everyElement(relay.id),
      );
      expect(
        combined.map(
          (endpoint) =>
              endpoint.protocolPlans.single.routes.single.backendProtocol,
        ),
        ['anthropic_messages', 'openai_responses'],
      );
    },
  );

  test('adding a candidate Route never silently changes the default', () async {
    final api = PreviewControlApi();
    addTearDown(api.close);
    final dashboard = await api.loadDashboard();
    final research = dashboard.environments.firstWhere(
      (value) => value.id == 'research',
    );
    final official = dashboard.endpoints.firstWhere(
      (value) => value.id == 'target.anthropic.official',
    );
    final account = dashboard.accounts.firstWhere(
      (value) => value.id == 'anthropic-work',
    );
    final originalPlan = research.clientEndpoints.single.protocolPlans.single;

    final endpoints = appendEnvironmentUpstreamEndpoint(
      endpoints: research.clientEndpoints,
      upstreamEndpoint: official,
      accountPolicy: fixedRouteAccountPolicy(account),
      availableAccounts: dashboard.accounts,
      identityNonce: 'candidate-route',
    );
    final plan = endpoints.single.protocolPlans.single;
    final upstream = plan.destination.upstream!;
    final originalUpstream = originalPlan.destination.upstream!;

    expect(upstream.defaultRouteId, originalUpstream.defaultRouteId);
    expect(plan.routes, hasLength(2));
    expect(upstream.routeSet.candidateRouteIds, hasLength(2));
    expect(
      plan.routes
          .firstWhere((route) => route.endpointId == official.id)
          .accountPolicy
          .fixedAccountId,
      account.id,
    );
  });

  test(
    'Claude client traffic can target an OpenAI-compatible upstream Route',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final research = dashboard.environments.firstWhere(
        (value) => value.id == 'research',
      );
      final clientEndpoint = research.clientEndpoints.single;
      final originalPlan = clientEndpoint.protocolPlans.single;
      final openAI = dashboard.endpoints.firstWhere(
        (value) => value.id == 'target.openai.official',
      );
      final account = dashboard.accounts.firstWhere(
        (value) => value.id == 'openai-work',
      );

      final endpoints = appendEnvironmentUpstreamEndpoint(
        endpoints: research.clientEndpoints,
        clientEndpointId: clientEndpoint.id,
        protocolPlanId: originalPlan.id,
        upstreamEndpoint: openAI,
        accountPolicy: fixedRouteAccountPolicy(account),
        availableAccounts: dashboard.accounts,
        identityNonce: 'openai-route',
      );

      expect(endpoints, hasLength(1));
      final plan = endpoints.single.protocolPlans.single;
      final upstream = plan.destination.upstream!;
      final originalUpstream = originalPlan.destination.upstream!;
      expect(plan.clientProtocol, 'anthropic_messages');
      expect(upstream.defaultRouteId, originalUpstream.defaultRouteId);
      expect(plan.routes, hasLength(2));
      final route = plan.routes.firstWhere(
        (value) => value.endpointId == openAI.id,
      );
      expect(route.backendProtocol, 'openai_chat');
      expect(route.accountPolicy.fixedAccountId, account.id);
      expect(route.modelPolicy.mode, 'passthrough');
      expect(route.wireProfileRef, 'follow-client');
    },
  );

  test(
    'a new Claude flow to an OpenAI-compatible upstream gets a translated Route',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final openAI = dashboard.endpoints.firstWhere(
        (value) => value.id == 'target.openai.official',
      );
      final account = dashboard.accounts.firstWhere(
        (value) => value.id == 'openai-work',
      );

      final endpoints = appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: openAI,
        accountPolicy: fixedRouteAccountPolicy(account),
        availableAccounts: dashboard.accounts,
        clientProtocol: 'anthropic_messages',
        identityNonce: 'fresh-claude-flow',
      );

      final clientEndpoint = endpoints.single;
      expect(
        clientEndpoint.clientOrigin,
        Uri.parse('https://api.anthropic.com'),
      );
      final plan = clientEndpoint.protocolPlans.single;
      expect(plan.clientProtocol, 'anthropic_messages');
      // The Route must name the upstream's protocol, not the client's: an
      // OpenAI service cannot be asked to speak Anthropic Messages.
      expect(plan.routes.single.backendProtocol, 'openai_chat');
    },
  );

  test(
    'Account Selector freezes only Accounts owned by the Route Endpoint',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final work = dashboard.environments.firstWhere(
        (environment) => environment.id == 'work',
      );
      final endpoint = work.clientEndpoints.firstWhere(
        (client) => client.id == 'claude-client',
      );
      final plan = endpoint.protocolPlans.single;
      final route = plan.routes.firstWhere(
        (candidate) => candidate.id == 'anthropic-direct',
      );
      final owned = dashboard.accounts
          .where(
            (account) => account.isLinkedTo(route.endpointId) && account.usable,
          )
          .toList(growable: false);
      final selector = CodeLibraryAccountSelectorRevision(
        id: 'selector.workspace',
        revision: 3,
        collectionId: 'collection.routing',
        displayName: 'Workspace account',
        policy: const AccountSelectorPolicy(
          javaScript: 'selection.accountId = accounts[0].id;',
        ),
        publishedAt: DateTime.utc(2026, 8, 28, 1),
      );
      final policy = RouteAccountPolicy(
        revision: route.accountPolicy.revision,
        mode: 'javascript',
        fixedAccountId: '',
        selector: selector,
        accounts: [
          for (final account in owned)
            RouteAccountReference(
              id: account.id,
              revision: account.revision,
              displayName: account.displayName,
            ),
        ],
      );

      final updated = assignEnvironmentRouteAccountPolicy(
        endpoints: work.clientEndpoints,
        clientEndpointId: endpoint.id,
        protocolPlanId: plan.id,
        routeId: route.id,
        policy: policy,
        availableAccounts: dashboard.accounts,
      );
      final saved = updated
          .firstWhere((client) => client.id == endpoint.id)
          .protocolPlans
          .single
          .routes
          .firstWhere((candidate) => candidate.id == route.id)
          .accountPolicy;
      expect(saved.mode, 'javascript');
      expect(saved.selector, selector);
      expect(
        saved.accounts.map((account) => account.id),
        owned.map((account) => account.id),
      );
      expect(saved.revision, route.accountPolicy.revision + 1);

      final foreign = dashboard.accounts.firstWhere(
        (account) => !account.isLinkedTo(route.endpointId),
      );
      expect(
        () => assignEnvironmentRouteAccountPolicy(
          endpoints: work.clientEndpoints,
          clientEndpointId: endpoint.id,
          protocolPlanId: plan.id,
          routeId: route.id,
          policy: RouteAccountPolicy(
            revision: route.accountPolicy.revision,
            mode: 'javascript',
            fixedAccountId: '',
            selector: selector,
            accounts: [
              RouteAccountReference(
                id: foreign.id,
                revision: foreign.revision,
                displayName: foreign.displayName,
              ),
            ],
          ),
          availableAccounts: dashboard.accounts,
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'first Route can freeze a published Account Selector revision',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final endpoint = dashboard.endpoints.firstWhere(
        (candidate) => candidate.id == 'target.anthropic.official',
      );
      final owned = dashboard.accounts
          .where((account) => account.isLinkedTo(endpoint.id) && account.usable)
          .toList(growable: false);
      final selector = CodeLibraryAccountSelectorRevision(
        id: 'selector.workspace',
        revision: 3,
        collectionId: 'collection.routing',
        displayName: 'Workspace account',
        policy: const AccountSelectorPolicy(
          javaScript: 'selection.accountId = accounts[0].id;',
        ),
        publishedAt: DateTime.utc(2026, 8, 28, 1),
      );
      final policy = RouteAccountPolicy(
        revision: 1,
        mode: 'javascript',
        fixedAccountId: '',
        selector: selector,
        accounts: [
          for (final account in owned)
            RouteAccountReference(
              id: account.id,
              revision: account.revision,
              displayName: account.displayName,
            ),
        ],
      );

      final added = appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: endpoint,
        accountPolicy: policy,
        availableAccounts: dashboard.accounts,
        identityNonce: 'selector-first-route',
      );

      final saved =
          added.single.protocolPlans.single.routes.single.accountPolicy;
      expect(saved.mode, 'javascript');
      expect(saved.selector, selector);
      expect(
        saved.accounts.map((account) => account.id),
        owned.map((account) => account.id),
      );
    },
  );

  test(
    'protocolPaths drives Responses support, 404 falls back to legacy pairs, and ChatGPT stays refused unless opted in',
    () async {
      final api = PreviewControlApi();
      addTearDown(api.close);
      final dashboard = await api.loadDashboard();
      final paths = (await api.protocolPaths())!;
      final openAI = dashboard.endpoints.firstWhere(
        (value) => value.id == 'target.openai.official',
      );
      final openAIAccount = dashboard.accounts.firstWhere(
        (value) => value.id == 'openai-work',
      );
      final codex = dashboard.endpoints.firstWhere(
        (value) => value.id == 'target.codex.official',
      );
      final codexAccount = dashboard.accounts.firstWhere(
        (value) => value.id == 'codex-pro',
      );

      // 404 fallback (protocolPaths == null) offers openai_chat only.
      expect(
        supportedBackendProtocolsForClient('anthropic_messages', openAI),
        const ['openai_chat'],
      );
      // Runtime capability list adds openai_responses AFTER openai_chat in Stage 1.
      expect(
        supportedBackendProtocolsForClient(
          'anthropic_messages',
          openAI,
          protocolPaths: paths,
          accounts: dashboard.accounts,
        ),
        const ['openai_chat', 'openai_responses'],
      );

      // ChatGPT plan is refused for Anthropic Messages until an account opts in.
      expect(isChatGPTPlanEndpoint(codex), isTrue);
      expect(
        translationBlockReason(
          codex,
          'anthropic_messages',
          'openai_responses',
          protocolPaths: paths,
          accounts: dashboard.accounts,
        ),
        'chatgpt_plan_native_only',
      );
      expect(
        upstreamEndpointSupportsClientProtocol(
          codex,
          'anthropic_messages',
          protocolPaths: paths,
          accounts: dashboard.accounts,
        ),
        isFalse,
      );
      expect(
        () => appendEnvironmentUpstreamEndpoint(
          endpoints: const [],
          upstreamEndpoint: codex,
          accountPolicy: fixedRouteAccountPolicy(codexAccount),
          availableAccounts: dashboard.accounts,
          clientProtocol: 'anthropic_messages',
          backendProtocol: 'openai_responses',
          protocolPaths: paths,
          identityNonce: 'refused-chatgpt',
        ),
        throwsArgumentError,
      );

      // Client origin for Anthropic Messages stays api.anthropic.com even for a
      // ChatGPT realm endpoint.
      expect(
        clientOriginForUpstreamEndpoint(codex, 'anthropic_messages'),
        Uri.parse('https://api.anthropic.com'),
      );

      // Explicit backendProtocol wins and uses vibermate wire profile for
      // OpenAI API Responses.
      final apiRoute = appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: openAI,
        accountPolicy: fixedRouteAccountPolicy(openAIAccount),
        availableAccounts: dashboard.accounts,
        clientProtocol: 'anthropic_messages',
        backendProtocol: 'openai_responses',
        protocolPaths: paths,
        identityNonce: 'explicit-responses',
      ).single.protocolPlans.single.routes.single;
      expect(apiRoute.backendProtocol, 'openai_responses');
      expect(apiRoute.wireProfileRef, 'vibermate');

      // Opting in the ChatGPT account unlocks a single fixed translated route
      // with follow-client wire profile (preserving honest client fingerprint).
      final optedIn = await api.setProviderAccountSettings(
        codexAccount,
        egressProfile: codexAccount.egressProfile,
        automaticRefresh: codexAccount.automaticRefresh,
        allowTranslatedClients: true,
      );
      final updatedAccounts = [
        for (final account in dashboard.accounts)
          if (account.id == optedIn.id) optedIn else account,
      ];
      expect(
        translationBlockReason(
          codex,
          'anthropic_messages',
          'openai_responses',
          protocolPaths: paths,
          accounts: updatedAccounts,
        ),
        isNull,
      );
      final chatgptRoute = appendEnvironmentUpstreamEndpoint(
        endpoints: const [],
        upstreamEndpoint: codex,
        accountPolicy: fixedRouteAccountPolicy(optedIn),
        availableAccounts: updatedAccounts,
        clientProtocol: 'anthropic_messages',
        backendProtocol: 'openai_responses',
        protocolPaths: paths,
        identityNonce: 'opted-in-chatgpt',
      ).single.protocolPlans.single.routes.single;
      expect(chatgptRoute.backendProtocol, 'openai_responses');
      expect(chatgptRoute.wireProfileRef, 'follow-client');
    },
  );
}
