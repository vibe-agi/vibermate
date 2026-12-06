import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'deletion_dialog.dart';
import 'egress_profile_editor.dart';
import 'environment_editing.dart';
import 'network_exit_usage.dart';
import 'workbench_controller.dart';

/// Shared helper used by Routing and Accounts exit choosers (`network-exits-11`)
/// so owners can create a new exit in place without leaving their current view.
Future<EgressProfileRevision?> createEgressProfileFromDialog(
  BuildContext context, {
  required WorkbenchController controller,
  required AppCopy copy,
}) => showEgressProfileEditorAndSave(
  context: context,
  copy: copy,
  mintId: controller.newEgressProfileId,
  vlessEngineInstalled: controller.runtimeStatus?.networkAccess?.vlessAvailable,
  onTest: ({policy, vless}) =>
      controller.testEgressProfile(policy: policy, vless: vless),
  onSave: (id, intent) async {
    if (intent is VlessEgressProfileDraft) {
      return controller.createVlessEgressProfile(
        id: id,
        displayName: intent.displayName,
        uri: intent.import.uri,
        resolver: intent.import.resolver,
        directDomains: intent.import.directDomains,
        tls: intent.import.tls,
      );
    }
    return controller.createEgressProfile(
      id: id,
      displayName: intent.displayName,
      policy: (intent as EgressProfileDraft).policy,
    );
  },
);

/// Network exits as their own full-width Control destination (`network-exits-13`).
final class NetworkExitsView extends StatelessWidget {
  const NetworkExitsView({
    required this.controller,
    required this.copy,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) =>
      NetworkExitsPane(controller: controller, copy: copy);
}

final class NetworkExitsPane extends StatefulWidget {
  const NetworkExitsPane({
    required this.controller,
    required this.copy,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<NetworkExitsPane> createState() => _NetworkExitsPaneState();
}

final class _NetworkExitsPaneState extends State<NetworkExitsPane> {
  List<EgressProfileRevision> _profiles = const [];
  EgressDefaultSetting? _default;
  final Map<String, EgressAttemptRecord?> _perExitLatestAttempt = {};
  final Map<String, EgressTestOutcome> _rowTestOutcomes = {};
  final Map<String, String> _rowTestErrors = {};
  final Set<String> _testingExitIds = {};
  bool _loading = true;
  bool _saving = false;
  bool _dialogSaving = false;
  bool _failed = false;
  bool _unconfirmed = false;
  int _generation = 0;
  int _runtimeGeneration = 0;
  int _lastManualRefreshGeneration = 0;
  final ValueNotifier<int> _dismissStaleDialog = ValueNotifier<int>(0);

  AppCopy get copy => widget.copy;
  bool get _owner => widget.controller.webPrincipal?.owner ?? true;

  @override
  void initState() {
    super.initState();
    _lastManualRefreshGeneration = widget.controller.manualRefreshGeneration;
    widget.controller.addListener(_onControllerChanged);
    unawaited(_load());
    scheduleMicrotask(() {
      if (mounted) unawaited(widget.controller.refreshNetwork());
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _dismissStaleDialog.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final generation = widget.controller.manualRefreshGeneration;
    if (generation == _lastManualRefreshGeneration) return;
    _lastManualRefreshGeneration = generation;
    // Reload only the exit list and status; never touch an open editor dialog
    // or any unsaved draft (`shell-9`).
    unawaited(_load(preserveCurrent: true));
    unawaited(widget.controller.refreshNetwork());
  }

  @override
  void didUpdateWidget(covariant NetworkExitsPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastManualRefreshGeneration = widget.controller.manualRefreshGeneration;
      final dismissStaleSavingDialog = _dialogSaving;
      _runtimeGeneration++;
      _saving = false;
      _dialogSaving = false;
      _unconfirmed = false;
      _perExitLatestAttempt.clear();
      _rowTestOutcomes.clear();
      _rowTestErrors.clear();
      _testingExitIds.clear();
      if (dismissStaleSavingDialog) {
        _dismissStaleDialog.value++;
      }
      unawaited(_load());
      scheduleMicrotask(() {
        if (mounted) unawaited(widget.controller.refreshNetwork());
      });
    } else {
      _onControllerChanged();
    }
  }

  List<EgressProfileRevision> _sortedProfiles(
    List<EgressProfileRevision> items,
    EgressDefaultSetting? currentDefault,
  ) {
    final defaultId = currentDefault?.effectiveProfile.id;
    final sorted = [...items];
    sorted.sort((left, right) {
      final leftDefault = left.id == defaultId;
      final rightDefault = right.id == defaultId;
      if (leftDefault != rightDefault) return leftDefault ? -1 : 1;
      final leftDirect = left.id == EgressProfileRevision.direct.id;
      final rightDirect = right.id == EgressProfileRevision.direct.id;
      if (leftDirect != rightDirect) return leftDirect ? -1 : 1;
      return left.displayName.toLowerCase().compareTo(
        right.displayName.toLowerCase(),
      );
    });
    return sorted;
  }

  Future<void> _load({bool preserveCurrent = false}) async {
    final generation = ++_generation;
    final controller = widget.controller;
    setState(() {
      if (!preserveCurrent || _profiles.isEmpty) {
        _loading = true;
        _default = null;
      }
      _failed = false;
    });
    try {
      final catalog = await controller.egressProfiles();
      EgressDefaultSetting? current;
      try {
        current = await controller.egressDefault();
      } on Object {
        current = null;
      }
      if (!mounted ||
          generation != _generation ||
          !identical(controller, widget.controller)) {
        return;
      }
      final profiles = _sortedProfiles(catalog.items, current);
      setState(() {
        _profiles = profiles;
        _default = current;
        _loading = false;
      });
      unawaited(_loadPerExitAttempts(profiles, generation, controller));
    } on Object {
      if (!mounted ||
          generation != _generation ||
          !identical(controller, widget.controller)) {
        return;
      }
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  /// Supplements the shared 50-attempt buffer with per-exit `proxyId` queries
  /// so health status never depends solely on the newest 50 attempts
  /// (`network-exits-2` Step 2).
  Future<void> _loadPerExitAttempts(
    List<EgressProfileRevision> profiles,
    int generation,
    WorkbenchController controller,
  ) async {
    for (final profile in profiles) {
      if (profile.id == EgressProfileRevision.direct.id) continue;
      try {
        final page = await controller.egressAttemptsForExit(
          profile.id,
          limit: 10,
        );
        if (!mounted ||
            generation != _generation ||
            !identical(controller, widget.controller)) {
          return;
        }
        final latest = _pickLatestAttempt(page.items, profile.id);
        if (latest != null) {
          setState(() => _perExitLatestAttempt[profile.id] = latest);
        }
      } on Object {
        // Best-effort supplement; networkData attempts still work.
      }
    }
  }

  /// Finds the newest completed or failed attempt for [exitId], ignoring the
  /// built-in `'direct'` ProxyID and canceled attempts (`network-exits-2`).
  EgressAttemptRecord? _latestAttemptForExit(String exitId) {
    if (exitId == EgressProfileRevision.direct.id || exitId == 'direct') {
      return null;
    }
    final fromShared = _pickLatestAttempt(
      widget.controller.networkData?.egressAttempts.items ?? const [],
      exitId,
    );
    final fromPerExit = _perExitLatestAttempt[exitId];
    if (fromShared == null) return fromPerExit;
    if (fromPerExit == null) return fromShared;
    final sharedTime = fromShared.completedAt ?? fromShared.startedAt;
    final perExitTime = fromPerExit.completedAt ?? fromPerExit.startedAt;
    return sharedTime.isAfter(perExitTime) ? fromShared : fromPerExit;
  }

  EgressAttemptRecord? _pickLatestAttempt(
    List<EgressAttemptRecord> items,
    String exitId,
  ) {
    EgressAttemptRecord? best;
    for (final item in items) {
      if (item.proxyId != exitId || item.proxyId == 'direct') continue;
      final outcome = item.outcome?.toLowerCase();
      if (outcome == null || outcome.isEmpty || outcome == 'canceled') {
        continue;
      }
      if (best == null) {
        best = item;
      } else {
        final t = item.completedAt ?? item.startedAt;
        final bestT = best.completedAt ?? best.startedAt;
        if (t.isAfter(bestT)) best = item;
      }
    }
    return best;
  }

  bool get _onlyBuiltInDirect =>
      _profiles.length == 1 &&
      _profiles.first.id == EgressProfileRevision.direct.id;

  @override
  Widget build(BuildContext context) {
    final sorted = _sortedProfiles(_profiles, _default);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          title: copy('nav.network_exits'),
          help: copy('network_exits.subtitle'),
          summary: copy('network_exits.summary'),
          copy: copy,
          trailing: _owner
              ? FilledButton.icon(
                  key: const Key('egress-profile-add'),
                  onPressed: _saving ? null : () => unawaited(_edit()),
                  icon: const Icon(Icons.add, size: 15),
                  label: Text(copy('settings.egress.add')),
                )
              : null,
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            key: const Key('egress-profiles-settings-scroll'),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_loading)
                  Padding(
                    padding: const EdgeInsets.all(28),
                    child: CompactLoadingMessage(label: copy('common.loading')),
                  )
                else if (_failed)
                  InlineNotice(
                    key: const Key('egress-profiles-load-error'),
                    message: copy('settings.egress.load_failed'),
                    error: true,
                    actionLabel: copy('common.retry'),
                    onAction: _load,
                  )
                else ...[
                  _defaultBand(context),
                  if (_onlyBuiltInDirect && _owner) ...[
                    const SizedBox(height: 16),
                    _onboardingPanel(context),
                  ],
                  const SizedBox(height: 18),
                  LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth >= 760
                        ? _profileTable(context, sorted)
                        : _profileList(context, sorted),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Onboarding panel shown while only the built-in Direct exists
  /// (`network-exits-4`).
  Widget _onboardingPanel(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final muted = theme.bodySmall?.copyWith(color: colors.textMuted);
    return Container(
      key: const Key('egress-onboarding-panel'),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            copy('network_exits.empty.title'),
            style: theme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 4),
          Text(copy('network_exits.empty.detail'), style: muted),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('egress-preset-socks5'),
                onPressed: _saving
                    ? null
                    : () => unawaited(_edit(initialProxyKind: 'socks5')),
                icon: const Icon(Icons.lan_outlined, size: 15),
                label: Text(copy('network_exits.empty.proxy')),
              ),
              OutlinedButton.icon(
                key: const Key('egress-preset-vless'),
                onPressed: _saving
                    ? null
                    : () => unawaited(_edit(initialProxyKind: 'vless')),
                icon: const Icon(Icons.vpn_key_outlined, size: 15),
                label: Text(copy('network_exits.empty.vless')),
              ),
              OutlinedButton.icon(
                key: const Key('egress-preset-doh'),
                onPressed: _saving
                    ? null
                    : () => unawaited(
                        _edit(
                          initialProxyKind: 'direct',
                          initialResolverKind: 'doh',
                          initialDohUrl: 'https://1.1.1.1/dns-query',
                        ),
                      ),
                icon: const Icon(Icons.lock_outline_rounded, size: 15),
                label: Text(copy('network_exits.empty.doh')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(copy('network_exits.empty.vpn'), style: muted),
        ],
      ),
    );
  }

  /// Default exit band (`network-exits-6`, `network-exits-7`,
  /// `network-exits-design-3`, `network-exits-beginner-2`).
  Widget _defaultBand(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final muted = theme.bodySmall?.copyWith(color: colors.textMuted);
    final current = _default;
    final effective = current?.effectiveProfile;
    final nonDirectDefault =
        effective != null && effective.id != EgressProfileRevision.direct.id;
    final latestMatching = effective == null
        ? null
        : _profiles.where((p) => p.id == effective.id).firstOrNull;
    final defaultLags =
        effective != null &&
        latestMatching != null &&
        effective.revision < latestMatching.revision;
    final isRemoteRuntime = widget.controller.connectionGuide.isRemote;
    final attempt = effective == null
        ? null
        : _latestAttemptForExit(effective.id);

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      decoration: BoxDecoration(
        color: colors.panelRaised,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  copy('network_exits.default'),
                  style: theme.labelMedium?.copyWith(color: colors.textMuted),
                ),
              ),
              if (current == null)
                OutlinedButton.icon(
                  key: const Key('egress-default-retry'),
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh, size: 14),
                  label: Text(copy('common.retry')),
                )
              else if (_owner && nonDirectDefault)
                OutlinedButton(
                  key: const Key('egress-default-clear'),
                  onPressed: _saving
                      ? null
                      : () => unawaited(_setDefaultWithUndo(null)),
                  child: Text(copy('settings.egress.clear_default')),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            key: const Key('egress-default-summary'),
            effective == null
                ? copy('settings.egress.default_unavailable')
                : effective.id == EgressProfileRevision.direct.id
                ? copy('environment.egress.proxy.direct')
                : effective.displayName,
            style: theme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          if (effective != null) ...[
            const SizedBox(height: 2),
            Text(
              key: const Key('egress-default-policy'),
              egressPolicySummary(copy, effective.policy),
              style: muted,
            ),
            if (effective.policy.resolver.dohUrl case final endpoint?)
              Text(
                key: const Key('egress-default-doh-endpoint'),
                endpoint,
                style: muted,
              ),
            if (nonDirectDefault) ...[
              const SizedBox(height: 6),
              _statusLine(
                context,
                profile: effective,
                attempt: attempt,
                inBand: true,
              ),
            ],
          ],
          if (defaultLags) ...[
            const SizedBox(height: 8),
            InlineNotice(
              key: const Key('egress-default-lag-notice'),
              message: copy.format('settings.egress.latest_unapplied', {
                'users': copy('settings.egress.apply_to.default'),
                'old': egressShortTargetSummary(copy, effective.policy),
              }),
              actionLabel: _owner
                  ? copy('settings.egress.use_new_settings')
                  : null,
              onAction: _owner
                  ? () => unawaited(_setDefaultWithUndo(latestMatching))
                  : null,
              actionEnabled: !_saving,
            ),
          ],
          const SizedBox(height: 8),
          Text(copy('settings.egress.default_detail'), style: muted),
          if (isRemoteRuntime)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(copy('settings.egress.remote_detail'), style: muted),
            ),
          if (_unconfirmed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: InlineNotice(
                key: const Key('egress-default-unconfirmed'),
                message: copy('settings.egress.unconfirmed'),
                error: true,
              ),
            ),
          if (current != null) ...[
            const SizedBox(height: 6),
            Theme(
              data: Theme.of(
                context,
              ).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: const Key('egress-default-details'),
                tilePadding: EdgeInsets.zero,
                dense: true,
                visualDensity: const VisualDensity(vertical: -3),
                expandedAlignment: Alignment.centerLeft,
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                title: Text(copy('common.technical_details'), style: muted),
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: SelectableText(
                          current.effectiveProfile.id,
                          style: muted?.copyWith(
                            fontFamily: monoStyle.fontFamily,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        key: const Key('egress-default-copy-id'),
                        tooltip: copy('network_exits.copy_id'),
                        icon: const Icon(Icons.copy_rounded, size: 14),
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            _copyExitId(current.effectiveProfile.id),
                      ),
                    ],
                  ),
                  Text(
                    copy.format('settings.egress.revision', {
                      'revision': current.effectiveProfile.revision,
                    }),
                    style: muted,
                  ),
                  Text(
                    copy.format('settings.egress.default_revision', {
                      'revision': current.revision,
                    }),
                    style: muted,
                  ),
                  Text(
                    key: Key(
                      current.profile == null
                          ? 'egress-default-unset'
                          : 'egress-default-pinned-state',
                    ),
                    current.profile == null
                        ? copy('settings.egress.unset')
                        : current.profile!.id == EgressProfileRevision.direct.id
                        ? copy('settings.egress.direct_chosen')
                        : current.profile!.displayName,
                    style: muted,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Health status line for custom exits (`network-exits-2`).
  /// Uses a 6 px status dot like Accounts, clickable to open
  /// Approvals › Outgoing attempts pre-filtered to [profile.id].
  Widget _statusLine(
    BuildContext context, {
    required EgressProfileRevision profile,
    required EgressAttemptRecord? attempt,
    bool inBand = false,
  }) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final testing = _testingExitIds.contains(profile.id);
    final testOutcome = _rowTestOutcomes[profile.id];
    final testErr = _rowTestErrors[profile.id];

    final Color dotColor;
    final Color textColor;
    final String label;
    final bool isFailed;
    final bool offerInlineTest;

    if (testing) {
      dotColor = colors.textMuted;
      textColor = colors.textMuted;
      label = copy('network_exits.testing');
      isFailed = false;
      offerInlineTest = false;
    } else if (testOutcome != null) {
      dotColor = testOutcome.ok ? colors.verified : colors.danger;
      textColor = testOutcome.ok ? colors.verified : colors.danger;
      label = formatEgressTestOutcome(copy, testOutcome);
      isFailed = !testOutcome.ok;
      offerInlineTest = !testOutcome.ok;
    } else if (testErr != null) {
      dotColor = colors.danger;
      textColor = colors.danger;
      label = testErr;
      isFailed = true;
      offerInlineTest = true;
    } else if (attempt == null) {
      dotColor = colors.textFaint;
      textColor = colors.textFaint;
      label = copy('network_exits.status.none');
      isFailed = false;
      offerInlineTest = true;
    } else {
      final when = attempt.completedAt ?? attempt.startedAt;
      final fmt = TimeFormat(copy);
      final timeText = fmt.ago(when) ?? fmt.dateTime(when);
      final ok = attempt.outcome == 'completed';
      if (ok) {
        dotColor = colors.verified;
        textColor = colors.verified;
        label = copy.format('network_exits.status.ok', {'time': timeText});
        isFailed = false;
        offerInlineTest = false;
      } else {
        dotColor = colors.danger;
        textColor = colors.danger;
        label = copy.format('network_exits.status.failed', {
          'reason': egressErrorReason(copy, attempt.errorClass),
          'time': timeText,
        });
        isFailed = true;
        offerInlineTest = true;
      }
    }

    final showFailClosed =
        isFailed &&
        (profile.policy.proxy.kind == 'socks5' ||
            profile.policy.proxy.kind == 'vless');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            InkWell(
              key: Key(
                inBand
                    ? 'egress-default-status-link'
                    : 'egress-status-${profile.id}',
              ),
              borderRadius: BorderRadius.circular(4),
              onTap: () =>
                  widget.controller.openOutgoingAttemptsForExit(profile.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        style: theme.bodySmall?.copyWith(color: textColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_owner && offerInlineTest && !inBand)
              TextButton(
                key: Key('egress-test-inline-${profile.id}'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 22),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: testing
                    ? null
                    : () => unawaited(_testSavedExit(profile)),
                child: Text(
                  copy('network_exits.test'),
                  style: theme.labelSmall?.copyWith(color: colors.route),
                ),
              ),
          ],
        ),
        if (showFailClosed)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              copy('network_exits.status.fail_closed'),
              style: theme.bodySmall?.copyWith(color: colors.textMuted),
            ),
          ),
      ],
    );
  }

  _ExitFacts _facts(EgressProfileRevision profile) {
    final builtIn = profile.id == EgressProfileRevision.direct.id;
    final current = _default?.effectiveProfile;
    final policy = profile.policy;
    final (connection, connectionDetail) = switch (policy.proxy.kind) {
      'direct' => (copy('environment.egress.proxy.direct'), null),
      'socks5' => (
        copy('environment.egress.proxy.socks5'),
        policy.proxy.endpoint,
      ),
      'vless' => ('VLESS', null),
      final other => (other, null),
    };
    final (dns, dnsDetail) = switch (policy.resolver.kind) {
      'system' => (copy('environment.egress.resolver.system'), null),
      'doh' => (
        copy('environment.egress.resolver.doh'),
        copy(
          policy.resolver.transport == 'proxy'
              ? policy.proxy.isVless
                    ? 'environment.egress.doh.transport.vless'
                    : 'environment.egress.doh.transport.proxy'
              : 'environment.egress.doh.transport.direct',
        ),
      ),
      final other => (other, null),
    };
    final isDefaultById = current != null && current.id == profile.id;
    final newerThanDefault =
        isDefaultById && current.revision < profile.revision;
    final fmt = TimeFormat(copy);
    final savedTooltip = builtIn
        ? copy('settings.egress.builtin')
        : copy.format('settings.egress.latest_revision', {
            'time':
                fmt.ago(profile.publishedAt) ??
                fmt.dateTime(profile.publishedAt),
            'revision': profile.revision,
          });
    final usage = networkExitUsage(
      profile.id,
      widget.controller.data?.environments ?? const [],
      widget.controller.data?.accounts ?? const [],
      isDefault: isDefaultById,
    );
    return _ExitFacts(
      builtIn: builtIn,
      name: builtIn ? connection : profile.displayName,
      savedTooltip: savedTooltip,
      connection: connection,
      connectionDetail: connectionDetail,
      dns: dns,
      dnsDetail: dnsDetail,
      isDefault: isDefaultById,
      newerThanDefault: newerThanDefault,
      defaultEffective: isDefaultById ? current : null,
      usage: usage,
    );
  }

  Widget _usedByCell(
    BuildContext context,
    EgressProfileRevision profile,
    _ExitFacts facts,
  ) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final summary = networkExitUsageText(copy, facts.usage, profile.revision);
    final hasLinks =
        facts.usage.followedPolicies.isNotEmpty ||
        facts.usage.policies.isNotEmpty ||
        facts.usage.accounts.isNotEmpty ||
        facts.usage.followedAccountChecks.isNotEmpty;
    final textWidget = Text(
      summary,
      key: Key('egress-profile-used-by-${profile.id}'),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.bodyMedium?.copyWith(color: colors.textMuted),
    );
    if (!hasLinks) return textWidget;
    return InkWell(
      key: Key('egress-profile-used-by-popover-${profile.id}'),
      borderRadius: BorderRadius.circular(4),
      onTap: () => _showUsagePopover(context, profile, facts),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: textWidget,
      ),
    );
  }

  Future<void> _showUsagePopover(
    BuildContext context,
    EgressProfileRevision profile,
    _ExitFacts facts,
  ) async {
    final usage = facts.usage;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.viberColors;
        final theme = Theme.of(dialogContext).textTheme;
        return AlertDialog(
          key: Key('egress-usage-dialog-${profile.id}'),
          title: Text('${facts.name} · ${copy('network_exits.used_by')}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (usage.followedPolicies.isNotEmpty) ...[
                    Text(
                      copy.format('network_exits.used_by.followed', {
                        'users': formatPathCount(copy, usage.followedFlowCount),
                      }),
                      style: theme.labelMedium?.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final policy in usage.followedPolicies)
                      _usageLinkRow(
                        dialogContext,
                        title: formatPolicyPathsSummary(copy, policy),
                        actionLabel: copy('deletion.exit.open_routing'),
                        onTap: () {
                          Navigator.of(dialogContext).pop();
                          widget.controller.selectEnvironment(
                            policy.environmentId,
                          );
                          widget.controller.selectSection(
                            WorkbenchSection.environments,
                          );
                        },
                      ),
                    const SizedBox(height: 8),
                  ],
                  if (usage.followedAccountChecks.isNotEmpty) ...[
                    Text(
                      formatAccountChecksCount(
                        copy,
                        usage.followedAccountChecks.length,
                      ),
                      style: theme.labelMedium?.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final check in usage.followedAccountChecks)
                      _usageLinkRow(
                        dialogContext,
                        title: copy.format('network_exits.used_by.own_checks', {
                          'name': check.name,
                        }),
                        actionLabel: copy('deletion.exit.open_account'),
                        onTap: () {
                          Navigator.of(dialogContext).pop();
                          widget.controller.selectSection(
                            WorkbenchSection.providerAccounts,
                          );
                        },
                      ),
                    const SizedBox(height: 8),
                  ],
                  if (usage.policies.isNotEmpty ||
                      usage.accounts.isNotEmpty) ...[
                    Text(
                      copy.format('network_exits.used_by.chosen', {
                        'users': [
                          if (usage.policies.isNotEmpty)
                            formatPathCount(copy, usage.chosenFlowCount),
                          if (usage.accounts.isNotEmpty)
                            formatAccountCount(copy, usage.accounts.length),
                        ].join(' · '),
                      }),
                      style: theme.labelMedium?.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final policy in usage.policies)
                      _usageLinkRow(
                        dialogContext,
                        title:
                            '${formatPolicyPathsSummary(copy, policy)}${policy.lagsBehind(profile.revision) ? ' (${copy('network_exits.used_by.pinned')})' : ''}',
                        actionLabel: copy('deletion.exit.open_routing'),
                        onTap: () {
                          Navigator.of(dialogContext).pop();
                          widget.controller.selectEnvironment(
                            policy.environmentId,
                          );
                          widget.controller.selectSection(
                            WorkbenchSection.environments,
                          );
                        },
                      ),
                    for (final account in usage.accounts)
                      _usageLinkRow(
                        dialogContext,
                        title:
                            '${account.name}${account.lagsBehind(profile.revision) ? ' (${copy('network_exits.used_by.pinned')})' : ''}',
                        actionLabel: copy('deletion.exit.open_account'),
                        onTap: () {
                          Navigator.of(dialogContext).pop();
                          widget.controller.selectSection(
                            WorkbenchSection.providerAccounts,
                          );
                        },
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(copy('common.close')),
            ),
          ],
        );
      },
    );
  }

  Widget _usageLinkRow(
    BuildContext context, {
    required String title,
    required String actionLabel,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.bodySmall),
        ),
        TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(0, 26),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: onTap,
          child: Text(actionLabel),
        ),
      ],
    ),
  );

  /// Row actions aligned with the first text line (`network-exits-6`,
  /// `network-exits-12`, `network-exits-13`, `network-exits-design-4`).
  List<Widget> _actions(
    BuildContext context,
    EgressProfileRevision profile,
    _ExitFacts facts, {
    bool narrow = false,
  }) {
    final colors = context.viberColors;
    final buttonStyle = TextButton.styleFrom(
      padding: narrow
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: const Size(0, 24),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    final setDefaultDisabled = _saving || _default == null;
    final Widget setDefaultButton = TextButton(
      key: Key('egress-default-set-${profile.id}'),
      style: buttonStyle,
      onPressed: setDefaultDisabled
          ? null
          : () =>
                unawaited(_setDefaultWithUndo(facts.builtIn ? null : profile)),
      child: Text(copy('settings.egress.set_default')),
    );

    return [
      if (facts.isDefault)
        StatusPill(
          key: Key('egress-default-pill-${profile.id}'),
          label: copy('settings.egress.current'),
          color: colors.route,
        ),
      if (_owner && !facts.isDefault)
        _default == null
            ? Tooltip(
                message: copy('settings.egress.set_default_disabled'),
                child: setDefaultButton,
              )
            : setDefaultButton,
      if (_owner && !facts.builtIn)
        TextButton(
          key: Key('egress-profile-edit-${profile.id}'),
          style: buttonStyle,
          onPressed: _saving ? null : () => unawaited(_edit(profile: profile)),
          child: Text(copy('common.edit')),
        ),
      if (_owner) _rowMenu(context, profile, facts),
    ];
  }

  Widget _rowMenu(
    BuildContext context,
    EgressProfileRevision profile,
    _ExitFacts facts,
  ) {
    final colors = context.viberColors;
    final currentExplicit = _default?.profile;
    final directIsPinned =
        currentExplicit != null &&
        currentExplicit.id == EgressProfileRevision.direct.id;
    return PopupMenuButton<String>(
      key: Key('egress-profile-menu-${profile.id}'),
      tooltip: copy('common.more'),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 24),
      iconSize: 16,
      icon: Icon(Icons.more_horiz, size: 16, color: colors.textMuted),
      onSelected: (action) {
        switch (action) {
          case 'test':
            unawaited(_testSavedExit(profile));
          case 'copy_id':
            _copyExitId(profile.id);
          case 'pin_direct':
            unawaited(_setDefaultWithUndo(EgressProfileRevision.direct));
          case 'unpin_direct':
            unawaited(_setDefaultWithUndo(null));
          case 'delete':
            unawaited(_deleteExit(profile, facts));
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          key: Key('egress-menu-test-${profile.id}'),
          value: 'test',
          enabled: !_testingExitIds.contains(profile.id),
          child: Text(copy('network_exits.test')),
        ),
        PopupMenuItem(
          key: Key('egress-menu-copy-id-${profile.id}'),
          value: 'copy_id',
          child: Text(copy('network_exits.copy_id')),
        ),
        if (facts.builtIn && _default != null)
          PopupMenuItem(
            key: Key(
              directIsPinned
                  ? 'egress-menu-unpin-direct'
                  : 'egress-menu-pin-direct',
            ),
            value: directIsPinned ? 'unpin_direct' : 'pin_direct',
            enabled: !_saving,
            child: Text(
              copy(
                directIsPinned
                    ? 'settings.egress.unpin_direct'
                    : 'settings.egress.pin_direct',
              ),
            ),
          ),
        if (!facts.builtIn)
          PopupMenuItem(
            key: Key('egress-menu-delete-${profile.id}'),
            value: 'delete',
            enabled: !_saving,
            child: Text(
              copy('network_exits.delete'),
              style: TextStyle(color: colors.danger),
            ),
          ),
      ],
    );
  }

  /// Single inline lag notice per row (`network-exits-1`) with built-in
  /// `Update` action opening the post-save apply sheet.
  Widget? _lagNotice(EgressProfileRevision profile, _ExitFacts facts) {
    final defaultEff = facts.defaultEffective;
    final hasLag = facts.usage.hasAnyLag(
      profile.revision,
      defaultEffectiveRevision: defaultEff?.revision,
    );
    if (!hasLag) return null;

    final laggingUsers = <String>[];
    EgressProfileRevision? sampleOlder;
    if (facts.newerThanDefault && defaultEff != null) {
      laggingUsers.add(copy('settings.egress.apply_to.default'));
      sampleOlder ??= defaultEff;
    }
    for (final policy in facts.usage.policies) {
      if (policy.lagsBehind(profile.revision)) {
        laggingUsers.add(policy.name);
        sampleOlder ??= policy.pinnedRevisions
            .where((r) => r.revision < profile.revision)
            .firstOrNull;
      }
    }
    for (final account in facts.usage.accounts) {
      if (account.lagsBehind(profile.revision)) {
        laggingUsers.add(account.name);
        sampleOlder ??= account.profile;
      }
    }
    final oldSummary = sampleOlder != null
        ? egressShortTargetSummary(copy, sampleOlder.policy)
        : copy('network_exits.older_version');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: InlineNotice(
        key: Key('egress-lag-notice-${profile.id}'),
        message: copy.format('settings.egress.latest_unapplied', {
          'users': laggingUsers.join(', '),
          'old': oldSummary,
        }),
        actionLabel: _owner ? copy('settings.egress.apply_revision') : null,
        onAction: _owner
            ? () => unawaited(_showApplyUpdatedExitSheet(profile))
            : null,
        actionEnabled: !_saving,
      ),
    );
  }

  Widget _profileTable(
    BuildContext context,
    List<EgressProfileRevision> profiles,
  ) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final headerStyle = theme.labelSmall?.copyWith(
      color: colors.textMuted,
      fontWeight: FontWeight.w600,
    );
    final muted = theme.bodySmall?.copyWith(color: colors.textMuted);

    Widget cell(String title, String? detail) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.bodyMedium),
        if (detail != null) Text(detail, style: muted),
      ],
    );

    const flex = [3, 2, 2, 3, 3];
    return Container(
      key: const Key('egress-profile-table'),
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: colors.panelRaised,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                for (final (index, label) in [
                  copy('network_exits.column.exit'),
                  copy('network_exits.column.connection'),
                  copy('environment.egress.resolver.label'),
                  copy('network_exits.used_by'),
                  '',
                ].indexed)
                  Expanded(
                    flex: flex[index],
                    child: Text(label, style: headerStyle),
                  ),
              ],
            ),
          ),
          for (final profile in profiles)
            Builder(
              builder: (context) {
                final facts = _facts(profile);
                final notice = _lagNotice(profile, facts);
                final attempt = _latestAttemptForExit(profile.id);
                return DecoratedBox(
                  key: Key('egress-profile-row-${profile.id}'),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: colors.dividerSoft)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: flex[0],
                              child: Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Tooltip(
                                      message: facts.savedTooltip,
                                      child: Text(
                                        facts.name,
                                        style: theme.bodyMedium?.copyWith(
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    if (facts.builtIn)
                                      Text(
                                        copy('settings.egress.builtin'),
                                        style: muted,
                                      )
                                    else
                                      _statusLine(
                                        context,
                                        profile: profile,
                                        attempt: attempt,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            Expanded(
                              flex: flex[1],
                              child: Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: cell(
                                  facts.connection,
                                  facts.connectionDetail,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: flex[2],
                              child: Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: cell(facts.dns, facts.dnsDetail),
                              ),
                            ),
                            Expanded(
                              flex: flex[3],
                              child: Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: _usedByCell(context, profile, facts),
                              ),
                            ),
                            Expanded(
                              flex: flex[4],
                              child: Align(
                                alignment: Alignment.topRight,
                                child: Wrap(
                                  alignment: WrapAlignment.end,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: _actions(context, profile, facts),
                                ),
                              ),
                            ),
                          ],
                        ),
                        ?notice,
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _profileList(
    BuildContext context,
    List<EgressProfileRevision> profiles,
  ) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final muted = theme.bodySmall?.copyWith(color: colors.textMuted);
    return Container(
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, profile) in profiles.indexed)
            Builder(
              builder: (context) {
                final facts = _facts(profile);
                final notice = _lagNotice(profile, facts);
                final attempt = _latestAttemptForExit(profile.id);
                return DecoratedBox(
                  key: Key('egress-profile-row-${profile.id}'),
                  decoration: BoxDecoration(
                    border: index == 0
                        ? null
                        : Border(top: BorderSide(color: colors.dividerSoft)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Tooltip(
                          message: facts.savedTooltip,
                          child: Text(
                            facts.name,
                            style: theme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        if (facts.builtIn)
                          Text(copy('settings.egress.builtin'), style: muted)
                        else
                          _statusLine(
                            context,
                            profile: profile,
                            attempt: attempt,
                          ),
                        const SizedBox(height: 2),
                        Text(
                          egressPolicySummary(copy, profile.policy),
                          style: muted,
                        ),
                        const SizedBox(height: 2),
                        _usedByCell(context, profile, facts),
                        ?notice,
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: _actions(
                            context,
                            profile,
                            facts,
                            narrow: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  void _copyExitId(String id) {
    unawaited(Clipboard.setData(ClipboardData(text: id)));
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(copy('network_exits.copied_id'))));
  }

  Future<void> _testSavedExit(EgressProfileRevision profile) async {
    if (_testingExitIds.contains(profile.id)) return;
    final controller = widget.controller;
    final generation = _runtimeGeneration;
    setState(() {
      _testingExitIds.add(profile.id);
      _rowTestOutcomes.remove(profile.id);
      _rowTestErrors.remove(profile.id);
    });
    try {
      final outcome = await controller.testEgressProfile(
        egressId: profile.id,
        revision: profile.revision,
      );
      if (!mounted ||
          generation != _runtimeGeneration ||
          !identical(controller, widget.controller)) {
        return;
      }
      setState(() {
        _testingExitIds.remove(profile.id);
        _rowTestOutcomes[profile.id] = outcome;
      });
    } on Object {
      if (!mounted ||
          generation != _runtimeGeneration ||
          !identical(controller, widget.controller)) {
        return;
      }
      setState(() {
        _testingExitIds.remove(profile.id);
        _rowTestErrors[profile.id] = copy('settings.egress.save_unavailable');
      });
    }
  }

  /// Sets the default exit and shows an Undo snackbar (`network-exits-6`),
  /// naming any routing sets pinned to another exit (`network-exits-5`).
  Future<bool> _setDefaultWithUndo(
    EgressProfileRevision? profile, {
    bool showUndo = true,
  }) async {
    final current = _default;
    if (current == null || _saving || !_owner) return false;
    final previousProfile = current.profile;
    final generation = _generation;
    final controller = widget.controller;
    setState(() {
      _saving = true;
      _unconfirmed = false;
    });
    try {
      final acknowledged = await controller.setEgressDefault(current, profile);
      if (!mounted ||
          generation != _generation ||
          !identical(controller, widget.controller)) {
        return false;
      }
      setState(() {
        _default = acknowledged;
        _profiles = _sortedProfiles(_profiles, acknowledged);
        _saving = false;
      });
      if (showUndo) {
        _showDefaultChangedSnackbar(
          newEffective: acknowledged.effectiveProfile,
          previousProfile: previousProfile,
        );
      }
      return true;
    } on Object {
      if (!mounted ||
          generation != _generation ||
          !identical(controller, widget.controller)) {
        return false;
      }
      setState(() {
        _saving = false;
        _unconfirmed = true;
      });
      await _load();
      return false;
    }
  }

  void _showDefaultChangedSnackbar({
    required EgressProfileRevision newEffective,
    required EgressProfileRevision? previousProfile,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final newName = newEffective.id == EgressProfileRevision.direct.id
        ? copy('environment.egress.proxy.direct')
        : newEffective.displayName;
    final exceptions = pinnedExceptionsToDefault(
      newEffective.id,
      widget.controller.data?.environments ?? const [],
    );
    final message = exceptions.isEmpty
        ? copy.format('settings.egress.default_changed', {'name': newName})
        : exceptions.first.count == 1
        ? copy.format('settings.egress.default_changed_except_one', {
            'name': newName,
            'set': exceptions.first.name,
            'exit': exceptions.first.exitName,
          })
        : copy.format('settings.egress.default_changed_except', {
            'name': newName,
            'count': exceptions.first.count,
            'set': exceptions.first.name,
            'exit': exceptions.first.exitName,
          });
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, key: const Key('egress-default-snackbar')),
          action: SnackBarAction(
            label: copy('common.undo'),
            onPressed: () {
              if (!mounted) return;
              unawaited(_setDefaultWithUndo(previousProfile, showUndo: false));
            },
          ),
        ),
      );
  }

  Future<void> _edit({
    EgressProfileRevision? profile,
    String? initialProxyKind,
    String? initialResolverKind,
    String? initialDohUrl,
  }) async {
    if (_saving || !_owner) return;
    final controller = widget.controller;
    final generation = _runtimeGeneration;
    final wasOnlyDirect = _onlyBuiltInDirect;
    bool current() =>
        mounted &&
        generation == _runtimeGeneration &&
        identical(controller, widget.controller) &&
        _owner;

    final saved = await showEgressProfileEditorAndSave(
      context: context,
      copy: copy,
      initial: profile,
      isCurrent: current,
      dismissSignal: _dismissStaleDialog,
      onSavingChanged: (saving) {
        if (!current()) return;
        setState(() {
          _dialogSaving = saving;
          _saving = saving;
        });
      },
      mintId: controller.newEgressProfileId,
      initialProxyKind: initialProxyKind,
      initialResolverKind: initialResolverKind,
      initialDohUrl: initialDohUrl,
      vlessEngineInstalled:
          controller.runtimeStatus?.networkAccess?.vlessAvailable,
      onTest: ({policy, vless}) =>
          controller.testEgressProfile(policy: policy, vless: vless),
      onReload: profile == null
          ? null
          : () async {
              final catalog = await controller.egressProfiles();
              return catalog.items
                  .where((item) => item.id == profile.id)
                  .firstOrNull;
            },
      loadVlessDescription: profile?.policy.proxy.isVless == true
          ? () async {
              if (!current()) {
                throw StateError('Profile editor is no longer current');
              }
              final settings = await controller.vlessProfileDescription(
                profile!.id,
                profile.revision,
              );
              if (!current()) {
                throw StateError('Profile editor is no longer current');
              }
              return settings;
            }
          : null,
      onSave: (id, draft) async {
        if (draft is VlessEgressProfileDraft) {
          final intent = draft.import;
          if (profile == null) {
            return controller.createVlessEgressProfile(
              id: id,
              displayName: draft.displayName,
              uri: intent.uri,
              resolver: intent.resolver,
              directDomains: intent.directDomains,
              tls: intent.tls,
            );
          }
          return controller.importVlessEgressProfile(
            id: profile.id,
            expectedRevision: profile.revision,
            displayName: draft.displayName,
            uri: intent.uri,
            resolver: intent.resolver,
            directDomains: intent.directDomains,
            tls: intent.tls,
          );
        }
        if (profile == null) {
          return controller.createEgressProfile(
            id: id,
            displayName: draft.displayName,
            policy: (draft as EgressProfileDraft).policy,
          );
        }
        return controller.publishEgressProfile(
          id: profile.id,
          expectedRevision: profile.revision,
          displayName: draft.displayName,
          policy: (draft as EgressProfileDraft).policy,
        );
      },
    );

    if (saved == null || !current()) return;
    _rowTestOutcomes.remove(saved.id);
    _rowTestErrors.remove(saved.id);
    await _load();
    if (!current() || !mounted) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (profile == null) {
      // Newly created exit (`network-exits-4`).
      if (wasOnlyDirect) {
        await _askMakeFirstExitDefault(saved);
      } else {
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(copy('settings.egress.created.hint')),
              action: SnackBarAction(
                label: copy('settings.egress.set_default'),
                onPressed: () {
                  if (!mounted) return;
                  unawaited(_setDefaultWithUndo(saved));
                },
              ),
            ),
          );
      }
      return;
    }

    // Edited an existing exit (`network-exits-1`): if anything uses an older
    // version, show the post-save apply sheet.
    final facts = _facts(saved);
    if (facts.usage.hasAnyLag(
      saved.revision,
      defaultEffectiveRevision: facts.defaultEffective?.revision,
    )) {
      await _showApplyUpdatedExitSheet(saved);
    }
  }

  /// First-create prompt (`network-exits-4` + `network-exits-2` Step 2):
  /// offers [Not now], [Test first], and [Set as default].
  Future<void> _askMakeFirstExitDefault(EgressProfileRevision created) async {
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _MakeFirstExitDefaultDialog(
        created: created,
        copy: copy,
        onTest: () => widget.controller.testEgressProfile(
          egressId: created.id,
          revision: created.revision,
        ),
      ),
    );
    if (!mounted || choice != 'set_default') return;
    await _setDefaultWithUndo(created);
  }

  /// Post-save apply sheet (`network-exits-1`): lists the Default exit,
  /// accounts (ticked by default), and routing sets still on an older version
  /// of [updated], with plain `old → new` change summaries and partial-failure
  /// reporting.
  Future<void> _showApplyUpdatedExitSheet(EgressProfileRevision updated) async {
    if (!mounted) return;
    final currentDefault = _default;
    final defaultLags =
        currentDefault != null &&
        currentDefault.effectiveProfile.id == updated.id &&
        currentDefault.effectiveProfile.revision < updated.revision;
    final environments = widget.controller.data?.environments ?? const [];
    final accounts = widget.controller.data?.accounts ?? const [];
    final usage = networkExitUsage(
      updated.id,
      environments,
      accounts,
      isDefault:
          currentDefault != null &&
          currentDefault.effectiveProfile.id == updated.id,
    );
    final laggingAccounts = usage.accounts
        .where((a) => a.lagsBehind(updated.revision))
        .toList(growable: false);
    final laggingPolicies = usage.policies
        .where((p) => p.lagsBehind(updated.revision))
        .toList(growable: false);
    if (!defaultLags && laggingAccounts.isEmpty && laggingPolicies.isEmpty) {
      return;
    }

    final newShort = egressShortTargetSummary(copy, updated.policy);
    final items = <_ApplyTargetItem>[];
    if (defaultLags) {
      items.add(
        _ApplyTargetItem(
          id: 'default',
          kind: _ApplyTargetKind.defaultExit,
          label: copy('settings.egress.apply_to.default'),
          oldSummary: egressShortTargetSummary(
            copy,
            currentDefault.effectiveProfile.policy,
          ),
          newSummary: newShort,
          initialSelected: true,
        ),
      );
    }
    for (final accountUsage in laggingAccounts) {
      items.add(
        _ApplyTargetItem(
          id: 'account:${accountUsage.accountId}',
          kind: _ApplyTargetKind.account,
          label: copy.format('network_exits.used_by.account', {
            'name': accountUsage.name,
          }),
          oldSummary: egressShortTargetSummary(
            copy,
            accountUsage.profile.policy,
          ),
          newSummary: newShort,
          accountId: accountUsage.accountId,
          initialSelected: true,
        ),
      );
    }
    for (final policyUsage in laggingPolicies) {
      final sampleOld = policyUsage.pinnedRevisions
          .where((r) => r.revision < updated.revision)
          .firstOrNull;
      final label =
          '${policyUsage.name} · ${policyUsage.pathLabels.join(', ')}';
      items.add(
        _ApplyTargetItem(
          id: 'env:${policyUsage.environmentId}',
          kind: _ApplyTargetKind.routingSet,
          label: label,
          oldSummary: sampleOld != null
              ? egressShortTargetSummary(copy, sampleOld.policy)
              : copy('network_exits.older_version'),
          newSummary: newShort,
          environmentId: policyUsage.environmentId,
          initialSelected: true,
        ),
      );
    }

    final routingUpdates = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => _ApplyUpdatedExitDialog(
        updated: updated,
        items: items,
        copy: copy,
        onApplyDefault: () async {
          final freshDefault =
              _default ?? await widget.controller.egressDefault();
          final ack = await widget.controller.setEgressDefault(
            freshDefault,
            updated,
          );
          if (mounted) {
            setState(() {
              _default = ack;
              _profiles = _sortedProfiles(_profiles, ack);
            });
          }
        },
        onApplyAccount: (accountId) async {
          final account = (widget.controller.data?.accounts ?? const [])
              .where((a) => a.id == accountId)
              .firstOrNull;
          if (account == null) throw StateError('Account not found');
          final updatedAccount = await widget.controller
              .setProviderAccountSettings(
                account,
                egressProfile: updated,
                automaticRefresh: account.automaticRefresh,
              );
          if (updatedAccount == null) {
            throw StateError('Account update failed');
          }
        },
      ),
    );
    if (!mounted) return;
    await _load();
    if (!mounted || routingUpdates == null || routingUpdates.isEmpty) return;

    // Queue the shared Routing update flow (draft bumped to latest exit ->
    // Review impact -> publish) one routing set after another.
    final pendingEdits = <PendingRoutingEdit>[];
    for (final envId in routingUpdates) {
      final env = (widget.controller.data?.environments ?? const [])
          .where((e) => e.id == envId)
          .firstOrNull;
      if (env == null || env.systemOwned) continue;
      var endpoints = env.clientEndpoints;
      for (final endpoint in env.clientEndpoints) {
        for (final plan in endpoint.protocolPlans) {
          if (plan.egressProfile is EgressProfileRevision &&
              (plan.egressProfile as EgressProfileRevision).id == updated.id &&
              (plan.egressProfile as EgressProfileRevision).revision <
                  updated.revision) {
            endpoints = assignEnvironmentProtocolEgressProfile(
              endpoints: endpoints,
              clientEndpointId: endpoint.id,
              protocolPlanId: plan.id,
              profile: updated,
            );
          }
        }
      }
      EnvironmentClientToolAccess? toolAccess = env.clientToolAccess;
      if (toolAccess?.route case final route?
          when route.egressProfile is EgressProfileRevision &&
              (route.egressProfile as EgressProfileRevision).id == updated.id &&
              (route.egressProfile as EgressProfileRevision).revision <
                  updated.revision) {
        toolAccess = EnvironmentClientToolAccess(
          enabled: toolAccess!.enabled,
          route: EnvironmentClientToolRoute(
            id: route.id,
            revision: route.revision,
            targetOrigin: route.targetOrigin,
            path: route.path,
            credentialOwner: route.credentialOwner,
            egressProfile: updated,
            contract: route.contract,
          ),
        );
      }
      pendingEdits.add(
        PendingRoutingEdit(
          environmentId: env.id,
          clientEndpoints: endpoints,
          clientToolAccess: toolAccess,
          openReviewImmediately: true,
        ),
      );
    }
    if (pendingEdits.isNotEmpty) {
      widget.controller.openRoutingWithPendingEdits(pendingEdits);
    }
  }

  /// Deletes (archives) an unused exit via `DeletionConfirmation`
  /// (`network-exits-12`). When the exit is in use, pre-computes holders with
  /// direct resolution actions (`Open routing set`, `Open account`,
  /// `Use Direct`) and keeps Delete disabled until none remain.
  Future<void> _deleteExit(
    EgressProfileRevision profile,
    _ExitFacts facts,
  ) async {
    if (!mounted || facts.builtIn || !_owner) return;
    final currentDefault = _default;
    final heldByDefault = currentDefault?.profile?.id == profile.id;
    final holders = <DeletionHolder>[
      if (heldByDefault)
        DeletionHolder(
          kind: 'default_exit',
          id: 'egress-default',
          label: copy('deletion.holder.default_exit'),
          detail: '',
        ),
      for (final policy in facts.usage.policies)
        DeletionHolder(
          kind: 'environment_route',
          id: policy.environmentId,
          label: policy.name,
          detail: policy.pathLabels.join(', '),
        ),
      for (final account in facts.usage.accounts)
        DeletionHolder(
          kind: 'provider_account',
          id: account.accountId,
          label: account.name,
          detail: '',
        ),
    ];

    if (holders.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => _ExitDeleteBlockedDialog(
          profile: profile,
          holders: holders,
          copy: copy,
          onUseDirect: () async {
            Navigator.of(dialogContext).pop();
            await _setDefaultWithUndo(null);
          },
          onOpenRouting: (envId) {
            Navigator.of(dialogContext).pop();
            widget.controller.selectEnvironment(envId);
            widget.controller.selectSection(WorkbenchSection.environments);
          },
          onOpenAccount: () {
            Navigator.of(dialogContext).pop();
            widget.controller.selectSection(WorkbenchSection.providerAccounts);
          },
        ),
      );
      return;
    }

    final outcome = await showDialog<DeletionOutcome>(
      context: context,
      builder: (_) => DeletionConfirmation(
        title: copy('deletion.exit.title'),
        subject: profile.displayName,
        consequence: copy('deletion.exit.consequence'),
        confirmLabel: copy('deletion.exit.confirm'),
        copy: copy,
        technicalDetails:
            '${profile.id} · ${copy.format('settings.egress.revision', {'revision': profile.revision})}',
        holderActionLabel: (holder) => switch (holder.kind) {
          'default_exit' => copy('deletion.exit.use_direct'),
          'environment_route' => copy('deletion.exit.open_routing'),
          'provider_account' => copy('deletion.exit.open_account'),
          _ => null,
        },
        onHolderAction: (dialogContext, holder) {
          Navigator.of(dialogContext).pop();
          switch (holder.kind) {
            case 'default_exit':
              unawaited(_setDefaultWithUndo(null));
            case 'environment_route':
              final envId = holder.id.split('/').first;
              widget.controller.selectEnvironment(envId);
              widget.controller.selectSection(WorkbenchSection.environments);
            case 'provider_account':
              widget.controller.selectSection(
                WorkbenchSection.providerAccounts,
              );
          }
        },
        onConfirm: () => widget.controller.deleteEgressProfile(
          id: profile.id,
          expectedRevision: profile.revision,
        ),
      ),
    );
    if (!mounted || outcome == null || !outcome.deleted) return;
    await _load();
  }
}

final class _MakeFirstExitDefaultDialog extends StatefulWidget {
  const _MakeFirstExitDefaultDialog({
    required this.created,
    required this.copy,
    required this.onTest,
  });

  final EgressProfileRevision created;
  final AppCopy copy;
  final Future<EgressTestOutcome> Function() onTest;

  @override
  State<_MakeFirstExitDefaultDialog> createState() =>
      _MakeFirstExitDefaultDialogState();
}

final class _MakeFirstExitDefaultDialogState
    extends State<_MakeFirstExitDefaultDialog> {
  bool _testing = false;
  EgressTestOutcome? _outcome;
  String? _error;

  AppCopy get copy => widget.copy;

  Future<void> _runTest() async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _outcome = null;
      _error = null;
    });
    try {
      final outcome = await widget.onTest();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _outcome = outcome;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _error = copy('settings.egress.save_unavailable');
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('egress-first-create-default-dialog'),
    title: Text(
      copy.format('settings.egress.created.ask', {
        'name': widget.created.displayName,
      }),
    ),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(copy('settings.egress.created.ask_detail')),
          if (_outcome case final outcome?) ...[
            const SizedBox(height: 10),
            InlineNotice(
              key: const Key('egress-first-create-test-result'),
              message: formatEgressTestOutcome(copy, outcome),
              error: !outcome.ok,
            ),
          ] else if (_error case final error?) ...[
            const SizedBox(height: 10),
            InlineNotice(
              key: const Key('egress-first-create-test-result'),
              message: error,
              error: true,
            ),
          ],
        ],
      ),
    ),
    actions: [
      OutlinedButton.icon(
        key: const Key('egress-first-create-test-first'),
        onPressed: _testing ? null : () => unawaited(_runTest()),
        icon: _testing
            ? const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              )
            : const Icon(Icons.network_check_rounded, size: 15),
        label: Text(
          copy(
            _testing
                ? 'network_exits.testing'
                : 'settings.egress.created.test_first',
          ),
        ),
      ),
      TextButton(
        key: const Key('egress-first-create-not-now'),
        onPressed: () => Navigator.of(context).pop('not_now'),
        child: Text(copy('settings.egress.created.not_now')),
      ),
      FilledButton(
        key: const Key('egress-first-create-set-default'),
        onPressed: () => Navigator.of(context).pop('set_default'),
        child: Text(copy('settings.egress.set_default')),
      ),
    ],
  );
}

enum _ApplyTargetKind { defaultExit, account, routingSet }

final class _ApplyTargetItem {
  const _ApplyTargetItem({
    required this.id,
    required this.kind,
    required this.label,
    required this.oldSummary,
    required this.newSummary,
    required this.initialSelected,
    this.accountId,
    this.environmentId,
  });

  final String id;
  final _ApplyTargetKind kind;
  final String label;
  final String oldSummary;
  final String newSummary;
  final bool initialSelected;
  final String? accountId;
  final String? environmentId;
}

final class _ApplyUpdatedExitDialog extends StatefulWidget {
  const _ApplyUpdatedExitDialog({
    required this.updated,
    required this.items,
    required this.copy,
    required this.onApplyDefault,
    required this.onApplyAccount,
  });

  final EgressProfileRevision updated;
  final List<_ApplyTargetItem> items;
  final AppCopy copy;
  final Future<void> Function() onApplyDefault;
  final Future<void> Function(String accountId) onApplyAccount;

  @override
  State<_ApplyUpdatedExitDialog> createState() =>
      _ApplyUpdatedExitDialogState();
}

final class _ApplyUpdatedExitDialogState
    extends State<_ApplyUpdatedExitDialog> {
  late final Set<String> _selected = {
    for (final item in widget.items)
      if (item.initialSelected) item.id,
  };
  final Map<String, String> _rowErrors = {};
  final Set<String> _applied = {};
  bool _applying = false;

  AppCopy get copy => widget.copy;

  Future<void> _apply() async {
    if (_applying || _selected.isEmpty) return;
    setState(() {
      _applying = true;
      _rowErrors.clear();
    });
    final routingEnvIds = <String>[];
    for (final item in widget.items) {
      if (!_selected.contains(item.id) || _applied.contains(item.id)) continue;
      switch (item.kind) {
        case _ApplyTargetKind.defaultExit:
          try {
            await widget.onApplyDefault();
            if (!mounted) return;
            setState(() => _applied.add(item.id));
          } on Object {
            if (!mounted) return;
            setState(() {
              _rowErrors[item.id] = copy.format(
                'settings.egress.apply_partial_error',
                {'user': item.label},
              );
            });
          }
        case _ApplyTargetKind.account:
          try {
            await widget.onApplyAccount(item.accountId!);
            if (!mounted) return;
            setState(() => _applied.add(item.id));
          } on Object {
            if (!mounted) return;
            setState(() {
              _rowErrors[item.id] = copy.format(
                'settings.egress.apply_partial_error',
                {'user': item.label},
              );
            });
          }
        case _ApplyTargetKind.routingSet:
          if (item.environmentId != null) {
            routingEnvIds.add(item.environmentId!);
          }
      }
    }
    if (!mounted) return;
    setState(() => _applying = false);
    if (_rowErrors.isEmpty) {
      Navigator.of(context).pop(routingEnvIds);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final users = widget.items.map((i) => i.label).join(', ');
    final sampleOld = widget.items.first.oldSummary;
    return AlertDialog(
      key: const Key('egress-post-save-apply-dialog'),
      title: Text(
        copy.format('settings.egress.saved.title', {
          'name': widget.updated.displayName,
        }),
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                copy.format('settings.egress.saved.lagging', {
                  'users': users,
                  'old': sampleOld,
                }),
              ),
              const SizedBox(height: 12),
              Text(
                copy('settings.egress.apply_to'),
                style: theme.labelMedium?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 6),
              for (final item in widget.items) ...[
                CheckboxListTile(
                  key: Key('egress-apply-target-${item.id}'),
                  value: _selected.contains(item.id),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  onChanged: _applying || _applied.contains(item.id)
                      ? null
                      : (checked) => setState(() {
                          if (checked == true) {
                            _selected.add(item.id);
                          } else {
                            _selected.remove(item.id);
                          }
                        }),
                  title: Text(
                    copy.format('settings.egress.apply_to.change', {
                      'user': item.label,
                      'old': item.oldSummary,
                      'new': item.newSummary,
                    }),
                    style: theme.bodySmall,
                  ),
                ),
                if (_rowErrors[item.id] case final err?)
                  Padding(
                    padding: const EdgeInsets.only(left: 32, bottom: 4),
                    child: Text(
                      err,
                      style: theme.bodySmall?.copyWith(color: colors.danger),
                    ),
                  ),
              ],
              if (_selected.isEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  copy('settings.egress.apply_none'),
                  key: const Key('egress-apply-none-hint'),
                  style: theme.bodySmall?.copyWith(color: colors.textMuted),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('egress-apply-keep-older'),
          onPressed: _applying ? null : () => Navigator.of(context).pop(),
          child: Text(copy('settings.egress.keep_older')),
        ),
        FilledButton(
          key: const Key('egress-apply-update-now'),
          onPressed: _applying || _selected.isEmpty
              ? null
              : () => unawaited(_apply()),
          child: _applying
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              : Text(copy('settings.egress.update_now')),
        ),
      ],
    );
  }
}

final class _ExitDeleteBlockedDialog extends StatelessWidget {
  const _ExitDeleteBlockedDialog({
    required this.profile,
    required this.holders,
    required this.copy,
    required this.onUseDirect,
    required this.onOpenRouting,
    required this.onOpenAccount,
  });

  final EgressProfileRevision profile;
  final List<DeletionHolder> holders;
  final AppCopy copy;
  final Future<void> Function() onUseDirect;
  final ValueChanged<String> onOpenRouting;
  final VoidCallback onOpenAccount;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    return AlertDialog(
      key: const Key('deletion-confirm-dialog'),
      title: Text(copy('deletion.exit.title')),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(profile.displayName, style: theme.titleSmall),
              const SizedBox(height: ViberSpacing.xs),
              Text(
                copy('deletion.exit.consequence'),
                style: theme.bodySmall?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: ViberSpacing.sm),
              Text(
                copy('deletion.exit.blocked'),
                key: const Key('deletion-known-blocker'),
                style: theme.bodySmall?.copyWith(
                  color: colors.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: ViberSpacing.xs),
              for (final holder in holders)
                Padding(
                  key: Key('deletion-holder-${holder.id}'),
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          holder.detail.isNotEmpty
                              ? '${copy('deletion.holder.${holder.kind}')} · ${holder.label} (${holder.detail})'
                              : '${copy('deletion.holder.${holder.kind}')} · ${holder.label}',
                          style: theme.bodySmall,
                        ),
                      ),
                      TextButton(
                        key: Key('deletion-holder-action-${holder.id}'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 26),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () {
                          switch (holder.kind) {
                            case 'default_exit':
                              unawaited(onUseDirect());
                            case 'environment_route':
                              onOpenRouting(holder.id);
                            case 'provider_account':
                              onOpenAccount();
                          }
                        },
                        child: Text(switch (holder.kind) {
                          'default_exit' => copy('deletion.exit.use_direct'),
                          'environment_route' => copy(
                            'deletion.exit.open_routing',
                          ),
                          'provider_account' => copy(
                            'deletion.exit.open_account',
                          ),
                          _ => copy('common.open'),
                        }),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('deletion-confirm'),
          onPressed: null,
          child: Text(copy('deletion.exit.confirm')),
        ),
      ],
    );
  }
}

final class _ExitFacts {
  const _ExitFacts({
    required this.builtIn,
    required this.name,
    required this.savedTooltip,
    required this.connection,
    required this.connectionDetail,
    required this.dns,
    required this.dnsDetail,
    required this.isDefault,
    required this.newerThanDefault,
    required this.defaultEffective,
    required this.usage,
  });

  final bool builtIn;
  final String name;
  final String savedTooltip;
  final String connection;
  final String? connectionDetail;
  final String dns;
  final String? dnsDetail;
  final bool isDefault;
  final bool newerThanDefault;
  final EgressProfileRevision? defaultEffective;
  final NetworkExitUsage usage;
}
