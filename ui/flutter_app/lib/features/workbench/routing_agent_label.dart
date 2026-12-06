import '../../core/api/control_models.dart';
import '../../core/design/agent_identity.dart';
import '../../core/i18n/app_copy.dart';

/// Resolves the known agent identity for a client origin + protocol pair.
AgentIdentity? agentIdentityForClientPlan(
  Uri clientOrigin,
  String clientProtocol,
) {
  final host = clientOrigin.host.toLowerCase();
  if (clientProtocol == 'anthropic_messages' && host == 'api.anthropic.com') {
    return AgentIdentity.claudeCode;
  }
  if (clientProtocol == 'openai_responses' &&
      (host == 'api.openai.com' || host == 'chatgpt.com')) {
    return AgentIdentity.codex;
  }
  return null;
}

/// Plain agent label used in Routing lists, path cards, composer, Review, and
/// Test a request.
String agentLabelForClientPlan(
  Uri clientOrigin,
  String clientProtocol,
  AppCopy copy,
) {
  final host = clientOrigin.host.toLowerCase();
  if (clientProtocol == 'anthropic_messages' && host == 'api.anthropic.com') {
    return AgentIdentity.claudeCode.label;
  }
  if (clientProtocol == 'openai_responses' && host == 'chatgpt.com') {
    return copy('environment.agent.codex_chatgpt');
  }
  if (clientProtocol == 'openai_responses' && host == 'api.openai.com') {
    return copy('environment.agent.codex_api_key');
  }
  return '${copy.localized('routes.protocol', clientProtocol)} · ${clientOrigin.host}';
}

/// Compact agent name without the login-method suffix, used in list subtitles
/// such as `Claude Code → Anthropic API · Codex → OpenAI API`.
String shortAgentLabelForClientPlan(
  Uri clientOrigin,
  String clientProtocol,
  AppCopy copy,
) {
  final identity = agentIdentityForClientPlan(clientOrigin, clientProtocol);
  if (identity != null) return identity.label;
  return clientOrigin.host;
}

/// Muted protocol + host secondary line paired with [agentLabelForClientPlan].
String protocolHostSubtitle(
  Uri clientOrigin,
  String clientProtocol,
  AppCopy copy,
) =>
    '${copy.localized('routes.protocol', clientProtocol)} · ${clientOrigin.host}';

/// One-line summary of where an environment sends each agent, shown under its
/// name in the Routing directory.
String summarizeEnvironmentRoutes(
  EnvironmentRecord environment,
  List<UpstreamEndpoint> endpoints,
  AppCopy copy,
) {
  final pairs = <String>[];
  for (final client in environment.clientEndpoints) {
    for (final plan in client.protocolPlans) {
      final agent = shortAgentLabelForClientPlan(
        client.clientOrigin,
        plan.clientProtocol,
        copy,
      );
      final upstream = plan.destination.upstream;
      if (upstream == null) {
        pairs.add('$agent → ${copy('environment.destination.original')}');
        continue;
      }
      final route =
          upstream.routes
              .where((candidate) => candidate.id == upstream.defaultRouteId)
              .firstOrNull ??
          upstream.routes.firstOrNull;
      if (route == null) continue;
      final serviceName =
          endpoints
              .where((candidate) => candidate.id == route.endpointId)
              .firstOrNull
              ?.displayName ??
          route.endpointOrigin.host;
      pairs.add('$agent → $serviceName');
    }
  }
  if (pairs.isEmpty) {
    return copy('environment.list.record_only');
  }
  return pairs.join(' · ');
}

/// Structured diff between a published base environment and an edited draft.
final class EnvironmentDraftDiff {
  const EnvironmentDraftDiff({
    required this.entries,
    required this.accountChanged,
  });

  final List<EnvironmentChangeEntry> entries;
  final bool accountChanged;

  bool get isEmpty => entries.isEmpty;
  bool get isNotEmpty => entries.isNotEmpty;
}

final class EnvironmentChangeEntry {
  const EnvironmentChangeEntry({required this.scope, required this.summary});

  final String scope;
  final String summary;
}

/// Computes a human-readable diff between [base] (null for a new routing set)
/// and [candidate], plus whether any route's account selection changed.
EnvironmentDraftDiff diffEnvironmentDraft({
  required EnvironmentRecord? base,
  required EnvironmentRecord candidate,
  required List<UpstreamEndpoint> endpoints,
  required List<ProviderAccount> accounts,
  required AppCopy copy,
}) {
  final entries = <EnvironmentChangeEntry>[];
  var accountChanged = false;
  final setScope = copy('environment.review.scope.set');

  String serviceName(EnvironmentRoute route) =>
      endpoints
          .where((item) => item.id == route.endpointId)
          .firstOrNull
          ?.displayName ??
      route.endpointOrigin.host;

  String accountLabel(RouteAccountPolicy policy) {
    if (policy.mode == 'original') {
      return copy('environment.account.original');
    }
    if (policy.mode == 'javascript') {
      return policy.selector?.displayName ??
          copy('environment.account.javascript');
    }
    final fixed = accounts
        .where((item) => item.id == policy.fixedAccountId)
        .firstOrNull;
    if (fixed != null) return fixed.displayName;
    final ref = policy.accounts
        .where((item) => item.id == policy.fixedAccountId)
        .firstOrNull;
    return ref?.displayName ?? policy.fixedAccountId;
  }

  String exitLabel(EgressChoice choice) => switch (choice) {
    EgressProfileRevision profile =>
      profile.id == EgressProfileRevision.direct.id
          ? copy('environment.egress.proxy.direct')
          : profile.displayName,
    _ => copy('environment.path.default_exit'),
  };

  if (base == null) {
    entries.add(
      EnvironmentChangeEntry(
        scope: setScope,
        summary: copy.format('environment.review.change.new_set', {
          'name': candidate.name,
        }),
      ),
    );
  } else {
    if (base.name != candidate.name) {
      entries.add(
        EnvironmentChangeEntry(
          scope: setScope,
          summary: copy.format('environment.review.change.name', {
            'before': base.name,
            'after': candidate.name,
          }),
        ),
      );
    }
    if (base.state != candidate.state) {
      entries.add(
        EnvironmentChangeEntry(
          scope: setScope,
          summary: copy.format('environment.review.change.state', {
            'before': copy('environment.state.${base.state}'),
            'after': copy('environment.state.${candidate.state}'),
          }),
        ),
      );
    }
    if (base.contentRecording.mode != candidate.contentRecording.mode ||
        base.contentRecording.retentionDays !=
            candidate.contentRecording.retentionDays) {
      entries.add(
        EnvironmentChangeEntry(
          scope: setScope,
          summary: copy.format('environment.review.change.recording', {
            'before': copy(
              'environment.recording.${base.contentRecording.mode}',
            ),
            'after': copy(
              'environment.recording.${candidate.contentRecording.mode}',
            ),
          }),
        ),
      );
    }
    if (base.policySet.toolMode != candidate.policySet.toolMode) {
      entries.add(
        EnvironmentChangeEntry(
          scope: setScope,
          summary: copy.format('environment.review.change.tool_mode', {
            'before': copy('environment.policy.${base.policySet.toolMode}'),
            'after': copy('environment.policy.${candidate.policySet.toolMode}'),
          }),
        ),
      );
    }
    if (base.clientToolAccessEnabled != candidate.clientToolAccessEnabled) {
      entries.add(
        EnvironmentChangeEntry(
          scope: setScope,
          summary: copy(
            candidate.clientToolAccessEnabled
                ? 'environment.client_tools.on'
                : 'environment.client_tools.off',
          ),
        ),
      );
    }
    if (base.launchEnvironment.setEnv.toString() !=
            candidate.launchEnvironment.setEnv.toString() ||
        base.launchEnvironment.deleteEnv.join(',') !=
            candidate.launchEnvironment.deleteEnv.join(',')) {
      entries.add(
        EnvironmentChangeEntry(
          scope: setScope,
          summary: copy('environment.review.change.launch_env'),
        ),
      );
    }
    if ((base.captureScope?.toJson().toString() ?? '') !=
        (candidate.captureScope?.toJson().toString() ?? '')) {
      entries.add(
        EnvironmentChangeEntry(
          scope: setScope,
          summary: copy('environment.review.change.capture_scope'),
        ),
      );
    }
  }

  Map<String, (Uri, EnvironmentProtocolPlan)> indexPlans(
    List<EnvironmentClientEndpoint> list,
  ) => {
    for (final client in list)
      for (final plan in client.protocolPlans)
        '${client.clientOrigin}\u0000${plan.clientProtocol}': (
          client.clientOrigin,
          plan,
        ),
  };

  final basePlans = indexPlans(base?.clientEndpoints ?? const []);
  final candPlans = indexPlans(candidate.clientEndpoints);

  for (final entry in basePlans.entries) {
    if (candPlans.containsKey(entry.key)) continue;
    final (origin, plan) = entry.value;
    entries.add(
      EnvironmentChangeEntry(
        scope: agentLabelForClientPlan(origin, plan.clientProtocol, copy),
        summary: copy('environment.review.change.path_removed'),
      ),
    );
  }

  for (final entry in candPlans.entries) {
    final (origin, nextPlan) = entry.value;
    final scope = agentLabelForClientPlan(
      origin,
      nextPlan.clientProtocol,
      copy,
    );
    final prevEntry = basePlans[entry.key];
    if (prevEntry == null) {
      final nextUpstream = nextPlan.destination.upstream;
      if (nextUpstream == null) {
        entries.add(
          EnvironmentChangeEntry(
            scope: scope,
            summary: copy.format('environment.review.change.send_to_added', {
              'service': copy('environment.destination.original'),
            }),
          ),
        );
      } else {
        final def =
            nextUpstream.routes
                .where((r) => r.id == nextUpstream.defaultRouteId)
                .firstOrNull ??
            nextUpstream.routes.first;
        entries.add(
          EnvironmentChangeEntry(
            scope: scope,
            summary: copy.format('environment.review.change.send_to_added', {
              'service': serviceName(def),
            }),
          ),
        );
        entries.add(
          EnvironmentChangeEntry(
            scope: scope,
            summary: copy.format('environment.review.change.account_added', {
              'account': accountLabel(def.accountPolicy),
            }),
          ),
        );
        if (def.modelPolicy.mappings.isNotEmpty) {
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy.plural(
                'environment.review.change.models_added',
                def.modelPolicy.mappings.length,
              ),
            ),
          );
        }
      }
      continue;
    }

    final prevPlan = prevEntry.$2;
    final prevUp = prevPlan.destination.upstream;
    final nextUp = nextPlan.destination.upstream;

    final prevDef = prevUp?.routes
        .where((r) => r.id == prevUp.defaultRouteId)
        .firstOrNull;
    final nextDef = nextUp?.routes
        .where((r) => r.id == nextUp.defaultRouteId)
        .firstOrNull;

    final prevTargetLabel = prevDef == null
        ? copy('environment.destination.original')
        : serviceName(prevDef);
    final nextTargetLabel = nextDef == null
        ? copy('environment.destination.original')
        : serviceName(nextDef);

    if ((prevDef?.endpointId ?? '') != (nextDef?.endpointId ?? '') ||
        (prevDef?.backendProtocol ?? '') != (nextDef?.backendProtocol ?? '')) {
      entries.add(
        EnvironmentChangeEntry(
          scope: scope,
          summary: copy.format('environment.review.change.send_to', {
            'before': prevTargetLabel,
            'after': nextTargetLabel,
          }),
        ),
      );
    }

    if (prevUp != null && nextUp != null) {
      final prevIds = {for (final r in prevUp.routes) r.endpointId: r};
      final nextIds = {for (final r in nextUp.routes) r.endpointId: r};
      for (final r in nextUp.routes) {
        if (r.id == nextUp.defaultRouteId) continue;
        if (!prevIds.containsKey(r.endpointId)) {
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy.format('environment.review.change.standby_added', {
                'service': serviceName(r),
              }),
            ),
          );
        }
      }
      for (final r in prevUp.routes) {
        if (r.id == prevUp.defaultRouteId) continue;
        if (!nextIds.containsKey(r.endpointId)) {
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy.format(
                'environment.review.change.standby_removed',
                {'service': serviceName(r)},
              ),
            ),
          );
        }
      }
    }

    // Account changes on matching routes (and switching default to a different
    // route/account).
    final prevRoutesById = {
      for (final r in prevUp?.routes ?? const <EnvironmentRoute>[]) r.id: r,
    };
    for (final nextRoute in nextUp?.routes ?? const <EnvironmentRoute>[]) {
      final prevRoute = prevRoutesById[nextRoute.id];
      if (prevRoute == null) continue;
      final prevPolicy = prevRoute.accountPolicy;
      final nextPolicy = nextRoute.accountPolicy;
      final policyChanged =
          prevPolicy.mode != nextPolicy.mode ||
          prevPolicy.fixedAccountId != nextPolicy.fixedAccountId ||
          prevPolicy.selector != nextPolicy.selector ||
          prevPolicy.accounts.length != nextPolicy.accounts.length ||
          prevPolicy.accounts.indexed.any(
            (item) => item.$2.id != nextPolicy.accounts[item.$1].id,
          );
      if (policyChanged) {
        if (prevPolicy.mode != nextPolicy.mode ||
            prevPolicy.fixedAccountId != nextPolicy.fixedAccountId ||
            prevPolicy.selector != nextPolicy.selector) {
          accountChanged = true;
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy.format('environment.review.change.account', {
                'before': accountLabel(prevPolicy),
                'after': accountLabel(nextPolicy),
              }),
            ),
          );
        } else {
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy('environment.review.change.account_scope'),
            ),
          );
        }
      }
      if (prevRoute.allowAccountHistory != nextRoute.allowAccountHistory) {
        entries.add(
          EnvironmentChangeEntry(
            scope: scope,
            summary: copy(
              nextRoute.allowAccountHistory
                  ? 'environment.review.change.history_on'
                  : 'environment.review.change.history_off',
            ),
          ),
        );
      }
      final prevMaps = prevRoute.modelPolicy.mappings;
      final nextMaps = nextRoute.modelPolicy.mappings;
      final mapsChanged =
          prevMaps.length != nextMaps.length ||
          prevMaps.indexed.any(
            (item) =>
                item.$2.requestedModel != nextMaps[item.$1].requestedModel ||
                item.$2.upstreamModel != nextMaps[item.$1].upstreamModel ||
                item.$2.match != nextMaps[item.$1].match,
          );
      if (mapsChanged) {
        final delta = nextMaps.length - prevMaps.length;
        if (delta > 0) {
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy.plural(
                'environment.review.change.models_added',
                delta,
              ),
            ),
          );
        } else if (delta < 0) {
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy.plural(
                'environment.review.change.models_removed',
                -delta,
              ),
            ),
          );
        } else {
          entries.add(
            EnvironmentChangeEntry(
              scope: scope,
              summary: copy('environment.review.change.models_updated'),
            ),
          );
        }
      }
    }

    if (prevPlan.egressProfile != nextPlan.egressProfile) {
      entries.add(
        EnvironmentChangeEntry(
          scope: scope,
          summary: copy.format('environment.review.change.exit', {
            'before': exitLabel(prevPlan.egressProfile),
            'after': exitLabel(nextPlan.egressProfile),
          }),
        ),
      );
    }

    final prevScripts = prevPlan.transforms;
    final nextScripts = nextPlan.transforms;
    final scriptsChanged =
        prevScripts.length != nextScripts.length ||
        prevScripts.indexed.any((item) => item.$2 != nextScripts[item.$1]);
    if (scriptsChanged) {
      entries.add(
        EnvironmentChangeEntry(
          scope: scope,
          summary: copy.format('environment.review.change.scripts', {
            'count': nextScripts.length,
          }),
        ),
      );
    }
  }

  return EnvironmentDraftDiff(
    entries: List.unmodifiable(entries),
    accountChanged: accountChanged,
  );
}
