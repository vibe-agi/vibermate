import '../../core/api/control_models.dart';

/// Read-only summary of one active request path for the Sessions header strip.
///
/// Kept separate from `environments_view.dart` so Sessions and Routing can
/// share the same path resolution logic without duplicating rule inspection.
final class RequestPathSummary {
  const RequestPathSummary({
    required this.routingSetId,
    required this.routingSetName,
    required this.routingSetRevision,
    required this.passthrough,
    required this.scriptNames,
    required this.scriptIds,
    this.serviceName,
    this.serviceId,
    this.accountName,
    this.accountId,
    this.selectorName,
    this.selectorScriptId,
    this.exitName,
    this.exitId,
    this.directExit = true,
    this.usesDefaultExit = false,
  });

  final String routingSetId;
  final String routingSetName;
  final int routingSetRevision;
  final bool passthrough;
  final List<String> scriptNames;
  final List<String> scriptIds;
  final String? serviceName;
  final String? serviceId;
  final String? accountName;
  final String? accountId;
  final String? selectorName;
  final String? selectorScriptId;
  final String? exitName;
  final String? exitId;
  final bool directExit;
  final bool usesDefaultExit;

  int get activeScriptCount => scriptNames.length;
}

/// Resolves the active request path for [capture] from [environment] and the
/// current catalog of [endpoints], [accounts], and optional [defaultExit].
RequestPathSummary? summarizeRequestPath({
  required CaptureRecord capture,
  required EnvironmentRecord? environment,
  required CaptureAssignment? assignment,
  required List<UpstreamEndpoint> endpoints,
  required List<ProviderAccount> accounts,
  EgressProfileRevision? defaultExit,
}) {
  if (environment == null) return null;
  final revision = assignment?.environmentRevision ?? environment.revision;
  final clientProtocol = _clientProtocolForCapture(capture);
  final plan = _matchingPlan(environment, clientProtocol);
  if (plan == null) {
    final (exitName, exitId, direct, usesDefault) = _resolveExit(
      null,
      const EgressInheritance(),
      defaultExit,
    );
    return RequestPathSummary(
      routingSetId: environment.id,
      routingSetName: environment.name,
      routingSetRevision: revision,
      passthrough: true,
      scriptNames: const [],
      scriptIds: const [],
      exitName: exitName,
      exitId: exitId,
      directExit: direct,
      usesDefaultExit: usesDefault,
    );
  }
  final scriptNames = [
    for (final transform in plan.transforms) transform.displayName,
  ];
  final scriptIds = [for (final transform in plan.transforms) transform.id];
  final upstream = plan.destination.upstream;
  if (upstream == null || upstream.routes.isEmpty) {
    final (exitName, exitId, direct, usesDefault) = _resolveExit(
      null,
      plan.egressProfile,
      defaultExit,
    );
    return RequestPathSummary(
      routingSetId: environment.id,
      routingSetName: environment.name,
      routingSetRevision: revision,
      passthrough: true,
      scriptNames: scriptNames,
      scriptIds: scriptIds,
      exitName: exitName,
      exitId: exitId,
      directExit: direct,
      usesDefaultExit: usesDefault,
    );
  }
  final route = upstream.routes.firstWhere(
    (candidate) => candidate.id == upstream.defaultRouteId,
    orElse: () => upstream.routes.first,
  );
  final service = endpoints
      .where((item) => item.id == route.endpointId)
      .firstOrNull;
  final serviceName = service?.displayName ?? route.endpointId;
  ProviderAccount? fixedAccount;
  String? accountName;
  String? accountId;
  String? selectorName;
  String? selectorScriptId;
  switch (route.accountPolicy.mode) {
    case 'fixed':
      final fixedId = route.accountPolicy.fixedAccountId;
      fixedAccount = accounts.where((item) => item.id == fixedId).firstOrNull;
      final frozen = route.accountPolicy.accounts
          .where((item) => item.id == fixedId)
          .firstOrNull;
      accountId = fixedAccount?.id ?? fixedId;
      accountName = fixedAccount?.displayName ?? frozen?.displayName ?? fixedId;
    case 'javascript':
      selectorScriptId = route.accountPolicy.selector?.id;
      selectorName =
          route.accountPolicy.selector?.displayName ?? selectorScriptId ?? 'JS';
    case 'original':
    default:
      break;
  }
  final (exitName, exitId, directExit, usesDefaultExit) = _resolveExit(
    fixedAccount?.egressProfile,
    plan.egressProfile,
    defaultExit,
  );
  return RequestPathSummary(
    routingSetId: environment.id,
    routingSetName: environment.name,
    routingSetRevision: revision,
    passthrough: false,
    scriptNames: scriptNames,
    scriptIds: scriptIds,
    serviceName: serviceName,
    serviceId: service?.id ?? route.endpointId,
    accountName: accountName,
    accountId: accountId,
    selectorName: selectorName,
    selectorScriptId: selectorScriptId,
    exitName: exitName,
    exitId: exitId,
    directExit: directExit,
    usesDefaultExit: usesDefaultExit,
  );
}

String? _clientProtocolForCapture(CaptureRecord capture) {
  final executable =
      capture.managedRun?.executableLabel.toLowerCase() ??
      capture.displayName.toLowerCase();
  if (executable.contains('claude')) return 'anthropic_messages';
  if (executable.contains('codex')) return 'openai_responses';
  return null;
}

EnvironmentProtocolPlan? _matchingPlan(
  EnvironmentRecord environment,
  String? clientProtocol,
) {
  final allPlans = environment.clientEndpoints
      .expand((endpoint) => endpoint.protocolPlans)
      .toList(growable: false);
  if (allPlans.isEmpty) return null;
  if (clientProtocol != null) {
    final matched = allPlans
        .where((plan) => plan.clientProtocol == clientProtocol)
        .firstOrNull;
    if (matched != null) return matched;
  }
  return allPlans.first;
}

(String?, String?, bool, bool) _resolveExit(
  EgressProfileRevision? accountExit,
  EgressChoice planExit,
  EgressProfileRevision? defaultExit,
) {
  if (accountExit != null) {
    final isDirect = accountExit.id == EgressProfileRevision.direct.id;
    return (
      isDirect ? null : accountExit.displayName,
      accountExit.id,
      isDirect,
      false,
    );
  }
  if (planExit is EgressProfileRevision) {
    final isDirect = planExit.id == EgressProfileRevision.direct.id;
    return (
      isDirect ? null : planExit.displayName,
      planExit.id,
      isDirect,
      false,
    );
  }
  if (defaultExit != null) {
    final isDirect = defaultExit.id == EgressProfileRevision.direct.id;
    return (
      isDirect ? null : defaultExit.displayName,
      defaultExit.id,
      isDirect,
      true,
    );
  }
  return (null, null, true, true);
}
