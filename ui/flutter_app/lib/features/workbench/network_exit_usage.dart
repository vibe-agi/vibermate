import '../../core/api/control_models.dart';
import '../../core/i18n/app_copy.dart';

/// One routing set's paths that either explicitly choose an exit or follow the
/// default exit (`network-exits-5`).
final class NetworkExitPolicyUsage {
  const NetworkExitPolicyUsage({
    required this.environmentId,
    required this.name,
    required this.flows,
    required this.pathLabels,
    required this.revisions,
    required this.pinnedRevisions,
  });

  final String environmentId;
  final String name;
  final int flows;
  final List<String> pathLabels;
  final Set<int> revisions;
  final List<EgressProfileRevision> pinnedRevisions;

  bool lagsBehind(int latestRevision) =>
      revisions.any((revision) => revision < latestRevision);
}

/// One provider account explicitly pinned to an exit.
final class NetworkExitAccountUsage {
  const NetworkExitAccountUsage({
    required this.accountId,
    required this.name,
    required this.revision,
    required this.profile,
  });

  final String accountId;
  final String name;
  final int revision;
  final EgressProfileRevision profile;

  bool lagsBehind(int latestRevision) => revision < latestRevision;
}

/// One account that inherits the default exit for its own checks (sign-in
/// renewal, quota and history checks) while its model calls follow its routing
/// set.
final class NetworkExitAccountCheckUsage {
  const NetworkExitAccountCheckUsage({
    required this.accountId,
    required this.name,
  });

  final String accountId;
  final String name;
}

/// Who uses one network exit, truthfully counting explicit choices and (when
/// this exit is the default) routing sets and accounts that follow the default.
final class NetworkExitUsage {
  const NetworkExitUsage({
    required this.isDefault,
    required this.policies,
    required this.accounts,
    required this.followedPolicies,
    required this.followedAccountChecks,
  });

  final bool isDefault;
  final List<NetworkExitPolicyUsage> policies;
  final List<NetworkExitAccountUsage> accounts;
  final List<NetworkExitPolicyUsage> followedPolicies;
  final List<NetworkExitAccountCheckUsage> followedAccountChecks;

  bool get isEmpty =>
      !isDefault &&
      policies.isEmpty &&
      accounts.isEmpty &&
      followedPolicies.isEmpty &&
      followedAccountChecks.isEmpty;

  bool get hasExplicitUsers => policies.isNotEmpty || accounts.isNotEmpty;

  int get followedFlowCount =>
      followedPolicies.fold<int>(0, (sum, item) => sum + item.flows);

  int get chosenFlowCount =>
      policies.fold<int>(0, (sum, item) => sum + item.flows);

  bool hasAnyLag(int latestRevision, {int? defaultEffectiveRevision}) {
    if (defaultEffectiveRevision != null &&
        defaultEffectiveRevision < latestRevision) {
      return true;
    }
    if (policies.any((p) => p.lagsBehind(latestRevision))) return true;
    if (accounts.any((a) => a.lagsBehind(latestRevision))) return true;
    return false;
  }
}

/// Computes truthful usage for every exit (Direct included).
///
/// When [isDefault] is true, inheriting routing paths are collected into
/// [NetworkExitUsage.followedPolicies] and inheriting accounts into
/// [NetworkExitUsage.followedAccountChecks] (never counted as paths).
NetworkExitUsage networkExitUsage(
  String exitId,
  List<EnvironmentRecord> environments,
  List<ProviderAccount> accounts, {
  bool isDefault = false,
}) {
  final explicitPolicies = <NetworkExitPolicyUsage>[];
  final followedPolicies = <NetworkExitPolicyUsage>[];

  for (final environment in environments) {
    final explicitPaths = <String>[];
    final explicitRevisions = <int>{};
    final explicitProfiles = <EgressProfileRevision>[];
    final followedPaths = <String>[];

    for (final endpoint in environment.clientEndpoints) {
      final host = _clientHostLabel(endpoint);
      final multiPlan = endpoint.protocolPlans.length > 1;
      for (final plan in endpoint.protocolPlans) {
        final label = _pathLabel(
          host: host,
          protocol: plan.clientProtocol,
          includeProtocol: multiPlan,
        );
        final choice = plan.egressProfile;
        if (choice is EgressProfileRevision && choice.id == exitId) {
          explicitPaths.add(label);
          explicitRevisions.add(choice.revision);
          explicitProfiles.add(choice);
        } else if (isDefault && choice is EgressInheritance) {
          followedPaths.add(label);
        }
      }
    }
    if (environment.clientToolAccess?.route case final route?) {
      final label = route.targetOrigin.host.isNotEmpty
          ? route.targetOrigin.host
          : route.id;
      final choice = route.egressProfile;
      if (choice is EgressProfileRevision && choice.id == exitId) {
        explicitPaths.add(label);
        explicitRevisions.add(choice.revision);
        explicitProfiles.add(choice);
      } else if (isDefault && choice is EgressInheritance) {
        followedPaths.add(label);
      }
    }

    if (explicitPaths.isNotEmpty) {
      explicitPolicies.add(
        NetworkExitPolicyUsage(
          environmentId: environment.id,
          name: environment.name,
          flows: explicitPaths.length,
          pathLabels: explicitPaths,
          revisions: explicitRevisions,
          pinnedRevisions: explicitProfiles,
        ),
      );
    }
    if (followedPaths.isNotEmpty) {
      followedPolicies.add(
        NetworkExitPolicyUsage(
          environmentId: environment.id,
          name: environment.name,
          flows: followedPaths.length,
          pathLabels: followedPaths,
          revisions: const {},
          pinnedRevisions: const [],
        ),
      );
    }
  }
  explicitPolicies.sort((left, right) => left.name.compareTo(right.name));
  followedPolicies.sort((left, right) => left.name.compareTo(right.name));

  final pinnedAccounts = <NetworkExitAccountUsage>[
    for (final account in accounts)
      if (account.egressProfile case final profile? when profile.id == exitId)
        NetworkExitAccountUsage(
          accountId: account.id,
          name: account.displayName,
          revision: profile.revision,
          profile: profile,
        ),
  ]..sort((left, right) => left.name.compareTo(right.name));

  final followedAccountChecks = isDefault
      ? (<NetworkExitAccountCheckUsage>[
          for (final account in accounts)
            if (account.egressProfile == null)
              NetworkExitAccountCheckUsage(
                accountId: account.id,
                name: account.displayName,
              ),
        ]..sort((left, right) => left.name.compareTo(right.name)))
      : const <NetworkExitAccountCheckUsage>[];

  return NetworkExitUsage(
    isDefault: isDefault,
    policies: explicitPolicies,
    accounts: pinnedAccounts,
    followedPolicies: followedPolicies,
    followedAccountChecks: followedAccountChecks,
  );
}

/// Routing sets that explicitly pin paths to an exit OTHER than [newDefaultId].
/// Used to warn in the default-change snackbar (`network-exits-5`).
List<
  ({
    String environmentId,
    String name,
    int count,
    String exitName,
    List<String> hosts,
  })
>
pinnedExceptionsToDefault(
  String newDefaultId,
  List<EnvironmentRecord> environments,
) {
  final results =
      <
        ({
          String environmentId,
          String name,
          int count,
          String exitName,
          List<String> hosts,
        })
      >[];
  for (final env in environments) {
    final hosts = <String>[];
    String? exitName;
    for (final endpoint in env.clientEndpoints) {
      final host = _clientHostLabel(endpoint);
      for (final plan in endpoint.protocolPlans) {
        final choice = plan.egressProfile;
        if (choice is EgressProfileRevision && choice.id != newDefaultId) {
          hosts.add(host);
          exitName ??= choice.id == EgressProfileRevision.direct.id
              ? 'Direct'
              : choice.displayName;
        }
      }
    }
    if (hosts.isNotEmpty) {
      results.add((
        environmentId: env.id,
        name: env.name,
        count: hosts.length,
        exitName: exitName!,
        hosts: hosts,
      ));
    }
  }
  results.sort((a, b) => a.name.compareTo(b.name));
  return results;
}

String _clientHostLabel(EnvironmentClientEndpoint endpoint) {
  final host = endpoint.clientOrigin.host.toLowerCase();
  if (host == 'api.anthropic.com') return 'Claude Code';
  if (host == 'api.openai.com' || host == 'chatgpt.com') return 'Codex';
  return host.isNotEmpty ? host : endpoint.clientOrigin.toString();
}

String _pathLabel({
  required String host,
  required String protocol,
  required bool includeProtocol,
}) {
  if (!includeProtocol) return host;
  final protoName = switch (protocol) {
    'anthropic_messages' => 'Messages',
    'openai_responses' => 'Responses',
    'openai_chat' => 'Chat',
    _ => protocol,
  };
  return '$host ($protoName)';
}

String formatPolicyPathsSummary(AppCopy copy, NetworkExitPolicyUsage policy) {
  final unique = <String>[];
  for (final label in policy.pathLabels) {
    if (!unique.contains(label)) unique.add(label);
  }
  final shown = unique.take(2).join(', ');
  final extra = unique.length - 2;
  final hosts = extra > 0
      ? '$shown ${copy.format('network_exits.used_by.more', {'count': extra})}'
      : shown;
  return copy.format('network_exits.used_by.set_hosts', {
    'set': policy.name,
    'hosts': hosts,
  });
}

String formatPathCount(AppCopy copy, int count) => count == 1
    ? copy('network_exits.used_by.flows_one')
    : copy.format('network_exits.used_by.flows', {'count': count});

String formatAccountCount(AppCopy copy, int count) => count == 1
    ? copy('network_exits.used_by.accounts_one')
    : copy.format('network_exits.used_by.accounts', {'count': count});

String formatAccountChecksCount(AppCopy copy, int count) => count == 1
    ? copy('network_exits.used_by.account_checks_one')
    : copy.format('network_exits.used_by.account_checks', {'count': count});

/// Concise single-line summary for table cells and narrow lists (`network-exits-5`).
/// Never contains `'client flows'` or `'r1'`.
String networkExitUsageText(
  AppCopy copy,
  NetworkExitUsage usage,
  int latestRevision,
) {
  if (usage.isEmpty) return copy('network_exits.used_by.none');

  String lagSuffix(bool lags) =>
      lags ? ' (${copy('network_exits.used_by.pinned')})' : '';

  final parts = <String>[];

  if (usage.isDefault) {
    if (usage.followedPolicies.isNotEmpty) {
      final followedUsers = usage.followedPolicies
          .map((p) => formatPolicyPathsSummary(copy, p))
          .join(' · ');
      parts.add(
        copy.format('network_exits.used_by.followed', {'users': followedUsers}),
      );
    } else {
      parts.add(copy('network_exits.used_by.default'));
    }
    if (usage.followedAccountChecks.isNotEmpty) {
      parts.add(
        formatAccountChecksCount(copy, usage.followedAccountChecks.length),
      );
    }
  }

  final explicitParts = <String>[
    for (final policy in usage.policies)
      '${formatPolicyPathsSummary(copy, policy)}${lagSuffix(policy.lagsBehind(latestRevision))}',
    for (final account in usage.accounts)
      '${copy.format('network_exits.used_by.account', {'name': account.name})}${lagSuffix(account.lagsBehind(latestRevision))}',
  ];
  if (explicitParts.isNotEmpty) {
    parts.add(
      copy.format('network_exits.used_by.chosen', {
        'users': explicitParts.join(' · '),
      }),
    );
  }

  return parts.join(' · ');
}
