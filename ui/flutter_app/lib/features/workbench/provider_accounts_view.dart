import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/account_facts_models.dart';
import '../../core/api/control_models.dart';
import '../../core/api/provider_origin.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'claude_openai_preset.dart';
import 'control_failure_notice.dart';
import 'egress_profile_editor.dart';
import 'network_exits_view.dart';
import 'provider_account_cyber_access.dart';
import 'provider_account_editor.dart';
import 'provider_account_facts.dart';
import 'provider_account_links.dart';
import 'provider_account_note_editor.dart';
import 'provider_account_token_details.dart';
import 'workbench_controller.dart';

enum _ProviderAccountSort {
  defaultOrder,
  attention,
  weeklyUsage,
  weeklyReset,
  name,
}

/// Which routing sets use a saved provider account (`accounts-beginner-4`).
final class AccountRoutingUsage {
  const AccountRoutingUsage({
    required this.fixedSets,
    required this.mayUseSets,
    required this.draftSets,
  });

  final List<({String id, String name})> fixedSets;
  final List<({String id, String name})> mayUseSets;
  final List<({String id, String name})> draftSets;

  bool get isEmpty =>
      fixedSets.isEmpty && mayUseSets.isEmpty && draftSets.isEmpty;
}

/// Inspects published routing sets (and an optional open draft) to determine
/// which routing sets select [accountId] as fixed or in a scripted account pool.
AccountRoutingUsage accountRoutingUsage(
  List<EnvironmentRecord> environments,
  String accountId, {
  EnvironmentDraft? reviewedDraft,
}) {
  final fixed = <({String id, String name})>[];
  final mayUse = <({String id, String name})>[];
  final drafts = <({String id, String name})>[];

  ({bool fixed, bool mayUse}) inspectEndpoints(
    List<EnvironmentClientEndpoint> clientEndpoints,
  ) {
    var hasFixed = false;
    var hasPool = false;
    for (final client in clientEndpoints) {
      for (final plan in client.protocolPlans) {
        for (final route in plan.routes) {
          final policy = route.accountPolicy;
          if (policy.mode == 'fixed' && policy.fixedAccountId == accountId) {
            hasFixed = true;
          } else if (policy.accounts.any((ref) => ref.id == accountId)) {
            hasPool = true;
          }
        }
      }
    }
    return (fixed: hasFixed, mayUse: hasPool);
  }

  for (final environment in environments) {
    final result = inspectEndpoints(environment.clientEndpoints);
    if (result.fixed) {
      fixed.add((id: environment.id, name: environment.name));
    } else if (result.mayUse) {
      mayUse.add((id: environment.id, name: environment.name));
    }
  }
  if (reviewedDraft != null) {
    final draftResult = inspectEndpoints(
      reviewedDraft.candidate.clientEndpoints,
    );
    if (draftResult.fixed || draftResult.mayUse) {
      final envId = reviewedDraft.environmentId;
      final alreadyPublished =
          fixed.any((e) => e.id == envId) || mayUse.any((e) => e.id == envId);
      if (!alreadyPublished) {
        drafts.add((id: envId, name: reviewedDraft.candidate.name));
      }
    }
  }
  return AccountRoutingUsage(
    fixedSets: List.unmodifiable(fixed),
    mayUseSets: List.unmodifiable(mayUse),
    draftSets: List.unmodifiable(drafts),
  );
}

/// Active services whose origin and accepted credential kinds match [account].
List<UpstreamEndpoint> matchingServicesForAccount(
  ProviderAccount account,
  List<UpstreamEndpoint> endpoints,
) => endpoints
    .where(
      (endpoint) =>
          endpoint.state == 'active' &&
          endpoint.origin.toString() == account.credentialOrigin &&
          endpoint.accountKinds.contains(account.kind),
    )
    .toList(growable: false);

/// The one place for managing upstream credentials. Service configuration
/// screens navigate here instead of hosting another credential editor.
final class ProviderAccountsView extends StatefulWidget {
  const ProviderAccountsView({
    required this.controller,
    required this.copy,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<ProviderAccountsView> createState() => _ProviderAccountsViewState();
}

final class _ProviderAccountsViewState extends State<ProviderAccountsView> {
  final _search = TextEditingController();
  final _scrollController = ScrollController();
  final _expandedAccounts = <String>{};
  final _rowKeys = <String, GlobalKey>{};
  var _sort = _ProviderAccountSort.defaultOrder;
  String _quotaSignature = '';
  bool _refreshingAccounts = false;
  final _manualQuotaWaits = <(String, int, int, String), Object>{};
  String? _highlightedAccountId;
  String? _lastCreatedAccountId;
  Timer? _highlightTimer;
  List<Object> _lastEntries = const [];

  (String, int, int, String) _quotaScope(ProviderAccount account) => (
    account.id,
    account.credentialEpoch,
    account.settingsRevision,
    account.credentialOrigin,
  );

  @override
  void didUpdateWidget(covariant ProviderAccountsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _manualQuotaWaits.clear();
      _quotaSignature = '';
    }
  }

  Future<void> _refreshQuota(ProviderAccount account) async {
    final scope = _quotaScope(account);
    if (_manualQuotaWaits.containsKey(scope) || !account.usable) return;
    final wait = Object();
    setState(() => _manualQuotaWaits[scope] = wait);
    try {
      // A background read may already own this scope. The controller returns
      // its pending future so this action waits without another upstream read.
      await widget.controller.refreshProviderAccountQuota(account);
    } finally {
      if (mounted && identical(_manualQuotaWaits[scope], wait)) {
        setState(() => _manualQuotaWaits.remove(scope));
      }
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _manualQuotaWaits.clear();
    _scrollController.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _openAddAccount(
    BuildContext context, {
    UpstreamEndpoint? endpoint,
  }) async {
    final created = await showProviderAccountEditor(
      context,
      controller: widget.controller,
      copy: widget.copy,
      endpoint: endpoint,
    );
    if (!mounted || created == null) return;
    _revealAndHighlightAccount(created.id);
  }

  void _revealAndHighlightAccount(String accountId) {
    _highlightTimer?.cancel();
    setState(() {
      if (_search.text.isNotEmpty) _search.clear();
      _highlightedAccountId = accountId;
      _lastCreatedAccountId = accountId;
    });
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && _highlightedAccountId == accountId) {
        setState(() => _highlightedAccountId = null);
      }
    });
    // Jump to an estimated offset first so lazy ListView.separated builds the
    // new row, then align precisely with Scrollable.ensureVisible.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final index = _lastEntries.indexWhere(
        (entry) => entry is ProviderAccount && entry.id == accountId,
      );
      if (index >= 0 && _scrollController.hasClients) {
        final estimatedOffset = (index * 64.0).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
        _scrollController.jumpTo(estimatedOffset);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final rowContext = _rowKeys[accountId]?.currentContext;
        if (rowContext != null) {
          unawaited(
            Scrollable.ensureVisible(
              rowContext,
              duration: const Duration(milliseconds: 220),
              alignment: 0.25,
            ),
          );
        }
      });
    });
  }

  Future<void> _openInPlaceLinker(
    BuildContext context,
    ProviderAccount account,
    List<UpstreamEndpoint> matchingEndpoints,
  ) async {
    final controller = widget.controller;
    final copy = widget.copy;
    if (matchingEndpoints.isEmpty) {
      controller.selectSection(WorkbenchSection.routes);
      return;
    }
    UpstreamEndpoint? target;
    if (matchingEndpoints.length == 1) {
      target = matchingEndpoints.single;
    } else {
      target = await showDialog<UpstreamEndpoint>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const Key('account-link-service-chooser'),
          title: Text(copy('provider_accounts.link_choose_service')),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final endpoint in matchingEndpoints)
                  ListTile(
                    key: Key('account-link-choose-${endpoint.id}'),
                    dense: true,
                    leading: const Icon(Icons.hub_outlined, size: 18),
                    title: Text(endpoint.displayName),
                    subtitle: Text(endpoint.origin.host, style: monoStyle),
                    onTap: () => Navigator.of(dialogContext).pop(endpoint),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(copy('common.cancel')),
            ),
          ],
        ),
      );
    }
    if (!context.mounted || target == null) return;
    await showEndpointAccountLinker(
      context,
      controller: controller,
      endpoint: target,
      copy: copy,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final copy = widget.copy;
    final accounts = controller.data?.accounts ?? const <ProviderAccount>[];
    final currentScopes = accounts
        .where((account) => account.usable)
        .map(_quotaScope)
        .toSet();
    _manualQuotaWaits.removeWhere((scope, _) => !currentScopes.contains(scope));
    final endpoints = controller.data?.endpoints ?? const <UpstreamEndpoint>[];
    final environments =
        controller.data?.environments ?? const <EnvironmentRecord>[];
    _scheduleQuotaLoads(accounts);
    final query = _search.text.trim().toLowerCase();
    final filtered = _sortedAccounts(
      accounts
          .where((account) {
            return [
              account.displayName,
              account.note,
              copy('routes.account.kind.${account.kind}'),
              account.codexOAuth?.email ?? '',
              account.codexOAuth?.chatgptAccountId ?? '',
              account.tokenInfo?.email ?? '',
              account.tokenInfo?.chatgptAccountId ?? '',
              account.credentialOrigin,
              ...endpoints
                  .where((value) => account.isLinkedTo(value.id))
                  .map((value) => value.displayName),
            ].any((value) => value.toLowerCase().contains(query));
          })
          .toList(growable: false),
      accounts,
    );

    return LayoutBuilder(
      builder: (context, paneConstraints) {
        final compactSecondary =
            paneConstraints.maxWidth < 760 ||
            MediaQuery.textScalerOf(context).scale(12) > 18;
        final onRefresh = _refreshingAccounts || controller.inventoryMutating
            ? null
            : () => unawaited(_refreshAccounts());
        final icon = _refreshingAccounts
            ? const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              )
            : const Icon(Icons.refresh, size: 16);
        final refresh = compactSecondary
            ? IconButton.outlined(
                key: const Key('provider-accounts-refresh-all'),
                tooltip: copy('provider_accounts.refresh_all.hint'),
                onPressed: onRefresh,
                constraints: const BoxConstraints.tightFor(
                  width: ViberMetrics.controlHeight,
                  height: ViberMetrics.controlHeight,
                ),
                padding: EdgeInsets.zero,
                icon: icon,
              )
            : Tooltip(
                message: copy('provider_accounts.refresh_all.hint'),
                child: OutlinedButton.icon(
                  key: const Key('provider-accounts-refresh-all'),
                  onPressed: onRefresh,
                  icon: icon,
                  label: Text(copy('provider_accounts.refresh_all')),
                ),
              );
        final onAdd = controller.inventoryMutating || endpoints.isEmpty
            ? null
            : () => unawaited(_openAddAccount(context));
        // Primary action stays labelled at every width (`accounts-4`).
        final add = FilledButton.icon(
          key: const Key('provider-accounts-add'),
          onPressed: onAdd,
          icon: const Icon(Icons.add, size: 16),
          label: Text(copy('routes.add_account')),
        );
        void openServices() =>
            controller.selectSection(WorkbenchSection.routes);
        final servicesButton = compactSecondary
            ? IconButton.outlined(
                key: const Key('provider-accounts-manage-services'),
                tooltip: copy('provider_accounts.manage_services'),
                onPressed: openServices,
                constraints: const BoxConstraints.tightFor(
                  width: ViberMetrics.controlHeight,
                  height: ViberMetrics.controlHeight,
                ),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.hub_outlined, size: 16),
              )
            : OutlinedButton.icon(
                key: const Key('provider-accounts-manage-services'),
                onPressed: openServices,
                icon: const Icon(Icons.hub_outlined, size: 16),
                label: Text(copy('provider_accounts.manage_services')),
              );
        return Column(
          children: [
            PageHeading(
              title: copy('provider_accounts.title'),
              help: copy('provider_accounts.subtitle'),
              summary: copy('provider_accounts.summary'),
              copy: copy,
              trailing: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [servicesButton, refresh, add],
              ),
            ),
            const Divider(height: 1),
            if (controller.inventoryError case final error?)
              ControlFailureNotice(
                message: error,
                copy: copy,
                diagnostic: controller.inventoryErrorDiagnostic,
              ),
            if (controller.inventoryNotice case final notice?)
              if (copy.maybe('notice.inventory.$notice') case final text?)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final formatted = controller.inventoryNoticeParams.isEmpty
                        ? text
                        : copy.format(
                            'notice.inventory.$notice',
                            controller.inventoryNoticeParams,
                          );
                    String? actionLabel;
                    VoidCallback? onAction;
                    if (notice == 'account_created_linked') {
                      actionLabel = copy(
                        'notice.inventory.account_created_linked.action',
                      );
                      onAction = () => controller.selectSection(
                        WorkbenchSection.environments,
                      );
                    } else if (notice == 'account_linked') {
                      actionLabel = copy(
                        'notice.inventory.account_linked.action',
                      );
                      onAction = () => controller.selectSection(
                        WorkbenchSection.environments,
                      );
                    } else if (notice == 'account_created' &&
                        constraints.maxWidth >= 600) {
                      actionLabel = copy(
                        'notice.inventory.account_created.action',
                      );
                      onAction = () {
                        final target = _lastCreatedAccountId != null
                            ? accounts
                                  .where((a) => a.id == _lastCreatedAccountId)
                                  .firstOrNull
                            : null;
                        if (target != null) {
                          final matches = matchingServicesForAccount(
                            target,
                            endpoints,
                          );
                          unawaited(
                            _openInPlaceLinker(context, target, matches),
                          );
                        } else {
                          controller.selectSection(WorkbenchSection.routes);
                        }
                      };
                    }
                    return InlineNotice(
                      message: formatted,
                      actionLabel: actionLabel,
                      onAction: onAction,
                      onDismiss: controller.clearInventoryNotice,
                      dismissLabel: copy('common.dismiss'),
                    );
                  },
                ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final search = TextField(
                    key: const Key('provider-accounts-search'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: copy('provider_accounts.search'),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: copy('provider_accounts.clear_search'),
                              onPressed: () => setState(_search.clear),
                              icon: const Icon(Icons.close, size: 16),
                            ),
                    ),
                  );
                  final sort = SizedBox(
                    width: constraints.maxWidth < 560
                        ? constraints.maxWidth
                        : 220,
                    child: Tooltip(
                      message: copy('provider_accounts.sort.label'),
                      child: CompactSelectField<_ProviderAccountSort>(
                        key: const Key('provider-accounts-sort'),
                        initialValue: _sort,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.sort, size: 18),
                        ),
                        items: [
                          for (final value in _ProviderAccountSort.values)
                            DropdownMenuItem(
                              value: value,
                              child: Text(
                                copy('provider_accounts.sort.${value.name}'),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _sort = value);
                        },
                      ),
                    ),
                  );
                  if (constraints.maxWidth < 560) {
                    return Column(
                      children: [search, const SizedBox(height: 8), sort],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: search),
                      const SizedBox(width: 10),
                      sort,
                    ],
                  );
                },
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? CenteredMessage(
                      icon: Icons.key_outlined,
                      title: copy(
                        query.isEmpty
                            ? 'provider_accounts.empty'
                            : 'provider_accounts.no_results',
                      ),
                      // Accounts are optional; say so before anyone pastes a
                      // key they did not need to share.
                      detail: query.isEmpty
                          ? '${copy('provider_accounts.empty.detail')}\n\n'
                                '${copy('provider_accounts.empty.when')}'
                          : null,
                      action: query.isEmpty && endpoints.isNotEmpty
                          ? OutlinedButton.icon(
                              onPressed: controller.inventoryMutating
                                  ? null
                                  : () => unawaited(_openAddAccount(context)),
                              icon: const Icon(Icons.add, size: 16),
                              label: Text(copy('routes.add_account')),
                            )
                          : null,
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        // Lowered table breakpoint so a 1280px window stays tabular
                        // and switching sort never flips between table and cards.
                        final table = constraints.maxWidth >= 960;
                        final grouped =
                            _sort == _ProviderAccountSort.defaultOrder;
                        final showServiceColumn =
                            table && !grouped && constraints.maxWidth >= 1100;
                        final entries = <Object>[
                          if (table) const _AccountTableHeaderEntry(),
                          if (grouped)
                            ..._groupedEntries(filtered, endpoints)
                          else
                            ...filtered,
                        ];
                        _lastEntries = entries;
                        final count = entries.length;
                        final list = ListView.separated(
                          key: const Key('provider-accounts-list'),
                          controller: _scrollController,
                          padding: table
                              ? EdgeInsets.zero
                              : const EdgeInsets.only(bottom: 24),
                          itemCount: count,
                          separatorBuilder: (_, _) => table
                              ? Divider(
                                  height: 1,
                                  color: context.viberColors.dividerSoft,
                                )
                              : const SizedBox.shrink(),
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            if (entry is _AccountTableHeaderEntry) {
                              return _accountTableHeader(
                                context,
                                showServiceColumn: showServiceColumn,
                              );
                            }
                            if (entry is _ServiceGroupEntry) {
                              return _ServiceGroupHeader(
                                key: Key(
                                  'provider-accounts-group-${entry.endpoint?.id ?? 'unlinked'}',
                                ),
                                endpoint: entry.endpoint,
                                count: entry.count,
                                copy: copy,
                                onSettings: entry.endpoint == null
                                    ? null
                                    : () {
                                        controller.selectEndpoint(
                                          entry.endpoint!.id,
                                        );
                                        controller.selectSection(
                                          WorkbenchSection.routes,
                                        );
                                      },
                              );
                            }
                            final account = entry as ProviderAccount;
                            final linkedEndpoints = endpoints
                                .where((value) => account.isLinkedTo(value.id))
                                .toList(growable: false);
                            final matchingEndpoints = linkedEndpoints.isEmpty
                                ? matchingServicesForAccount(account, endpoints)
                                : const <UpstreamEndpoint>[];
                            return _accountEntry(
                              context,
                              account: account,
                              linkedEndpoints: linkedEndpoints,
                              matchingEndpoints: matchingEndpoints,
                              environments: environments,
                              table: table,
                              grouped: grouped,
                              showServiceColumn: showServiceColumn,
                            );
                          },
                        );
                        if (!table) return list;
                        return Container(
                          margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          decoration: BoxDecoration(
                            color: context.viberColors.panel,
                            border: Border.all(
                              color: context.viberColors.dividerSoft,
                            ),
                          ),
                          child: list,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  /// Accounts under the service they belong to, in the order the services
  /// are listed, then the accounts no service uses yet. An account linked to
  /// several services is listed once, under the first; a muted line names the
  /// other linked services.
  List<Object> _groupedEntries(
    List<ProviderAccount> accounts,
    List<UpstreamEndpoint> endpoints,
  ) {
    final placed = <String>{};
    final entries = <Object>[];
    for (final endpoint in endpoints) {
      final members = accounts
          .where(
            (account) =>
                !placed.contains(account.id) && account.isLinkedTo(endpoint.id),
          )
          .toList(growable: false);
      if (members.isEmpty) continue;
      placed.addAll(members.map((account) => account.id));
      entries
        ..add(_ServiceGroupEntry(endpoint, members.length))
        ..addAll(members);
    }
    final unlinked = accounts
        .where((account) => !placed.contains(account.id))
        .toList(growable: false);
    if (unlinked.isNotEmpty) {
      entries
        ..add(_ServiceGroupEntry(null, unlinked.length))
        ..addAll(unlinked);
    }
    return entries;
  }

  Widget _accountTableHeader(
    BuildContext context, {
    required bool showServiceColumn,
  }) {
    final copy = widget.copy;
    final style = ViberTableHeader.labelStyle(context);
    Widget label(String key, {TextAlign align = TextAlign.left}) =>
        Text(copy(key), textAlign: align, style: style);
    return Container(
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border(bottom: BorderSide(color: context.viberColors.divider)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Row(
        children: [
          Expanded(flex: 32, child: label('provider_accounts.table.account')),
          const SizedBox(width: 14),
          SizedBox(
            key: const Key('provider-accounts-automatic-refresh-column'),
            width: 120,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(child: label('provider_accounts.automatic_refresh')),
                ContextHelpButton(
                  title: copy('provider_accounts.automatic_refresh'),
                  message: copy('provider_accounts.automatic_refresh.detail'),
                  copy: copy,
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(flex: 42, child: label('provider_accounts.table.quota')),
          if (showServiceColumn) ...[
            const SizedBox(width: 14),
            SizedBox(
              width: 150,
              child: label('provider_accounts.table.service'),
            ),
          ],
          const SizedBox(width: 8),
          SizedBox(
            width: 100,
            child: label(
              'provider_accounts.table.actions',
              align: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  Widget _accountEntry(
    BuildContext context, {
    required ProviderAccount account,
    required List<UpstreamEndpoint> linkedEndpoints,
    required List<UpstreamEndpoint> matchingEndpoints,
    required List<EnvironmentRecord> environments,
    required bool table,
    required bool grouped,
    required bool showServiceColumn,
  }) {
    final controller = widget.controller;
    final copy = widget.copy;
    final expanded = _expandedAccounts.contains(account.id);
    final highlighted = _highlightedAccountId == account.id;
    final rowKey = _rowKeys.putIfAbsent(account.id, GlobalKey.new);
    final usage = accountRoutingUsage(
      environments,
      account.id,
      reviewedDraft: controller.reviewedEnvironmentDraft,
    );
    final quota = _ProviderAccountQuotaSummary(
      account: account,
      controller: controller,
      copy: copy,
      refreshing: _manualQuotaWaits.containsKey(_quotaScope(account)),
      onRefresh: _supportsQuota(account)
          ? () => unawaited(_refreshQuota(account))
          : null,
    );
    final service = _accountService(
      context,
      account: account,
      linkedEndpoints: linkedEndpoints,
      matchingEndpoints: matchingEndpoints,
    );
    Widget? secondaryLine;
    if (grouped) {
      if (linkedEndpoints.length > 1) {
        final extras = linkedEndpoints
            .skip(1)
            .map((e) => e.displayName)
            .join(' · ');
        secondaryLine = Text(
          copy.format('provider_accounts.also_linked', {'services': extras}),
          key: Key('provider-account-also-linked-${account.id}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted),
        );
      } else if (linkedEndpoints.isEmpty && table) {
        // Keep the per-row in-place link action even when the Service column
        // is hidden in grouped mode (`accounts-1` + `accounts-11`).
        secondaryLine = Align(alignment: Alignment.centerLeft, child: service);
      }
    } else if (table && !showServiceColumn) {
      // Flat sort at 960–1099px shows the service inline under the name so
      // changing sort never flips between table and cards (`accounts-11`).
      secondaryLine = linkedEndpoints.isNotEmpty
          ? Text(
              linkedEndpoints.map((e) => e.displayName).join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.viberColors.textMuted,
              ),
            )
          : Align(alignment: Alignment.centerLeft, child: service);
    }
    final showRowUsage = linkedEndpoints.isNotEmpty || !usage.isEmpty;
    final usageLine = showRowUsage
        ? _AccountUsageLine(
            accountId: account.id,
            usage: usage,
            copy: copy,
            onOpenRoutingSet: (environmentId) {
              controller.selectEnvironment(environmentId);
              controller.selectSection(WorkbenchSection.environments);
            },
            onOpenRouting: () =>
                controller.selectSection(WorkbenchSection.environments),
          )
        : null;
    final showCardServiceFooter =
        !table && (!grouped || linkedEndpoints.isEmpty);
    final content = KeyedSubtree(
      key: rowKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProviderAccountRow(
            account: account,
            compact: !table,
            copy: copy,
            busy: controller.inventoryMutating,
            quota: table ? quota : null,
            service: showServiceColumn ? service : null,
            showServiceColumn: showServiceColumn,
            secondaryLine: secondaryLine,
            usageLine: usageLine,
            highlighted: highlighted,
            detailsExpanded: expanded,
            onToggleDetails: () => setState(() {
              if (!_expandedAccounts.remove(account.id)) {
                _expandedAccounts.add(account.id);
              }
            }),
            onAutomaticRefreshChanged: (enabled) => unawaited(
              controller.setProviderAccountSettings(
                account,
                egressProfile: account.egressProfile,
                automaticRefresh: enabled,
              ),
            ),
            onEditNote: () => unawaited(
              showProviderAccountNoteEditor(
                context,
                controller: controller,
                account: account,
                copy: copy,
              ),
            ),
            onReplace: account.kind == 'codex_oauth'
                ? () => unawaited(
                    showProviderAccountReauthorization(
                      context,
                      controller: controller,
                      copy: copy,
                      account: account,
                    ),
                  )
                : () => unawaited(
                    showProviderAccountEditor(
                      context,
                      controller: controller,
                      copy: copy,
                      account: account,
                    ),
                  ),
            onSignInAgain: account.kind == 'codex_oauth'
                ? () => unawaited(
                    showProviderAccountReauthorization(
                      context,
                      controller: controller,
                      copy: copy,
                      account: account,
                    ),
                  )
                : null,
            onRenewNow: account.kind == 'codex_oauth'
                ? () => unawaited(
                    controller.refreshProviderAccountCredential(account),
                  )
                : null,
            onRetryUnavailable: () => unawaited(_refreshAccounts()),
            onDelete: () => unawaited(
              showProviderAccountDeletion(
                context,
                controller: controller,
                copy: copy,
                account: account,
              ),
            ),
          ),
          if (!table)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  quota,
                  if (showCardServiceFooter)
                    Align(alignment: Alignment.centerLeft, child: service),
                ],
              ),
            ),
          if (expanded)
            Container(
              key: Key('provider-account-details-${account.id}'),
              decoration: BoxDecoration(
                color: context.viberColors.panelRaised.withValues(alpha: .45),
                border: Border(
                  top: BorderSide(color: context.viberColors.dividerSoft),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _accountDetailsSummary(context, account, usage),
                    const SizedBox(height: 12),
                    ProviderAccountTokenDetails(account: account, copy: copy),
                    if (account.tokenInfo != null) const SizedBox(height: 12),
                    _accountRuntimeSettings(context, account, linkedEndpoints),
                    if (_supportsQuota(account) ||
                        account.kind == 'codex_oauth')
                      ProviderAccountFactsPanel(
                        account: account,
                        controller: controller,
                        copy: copy,
                        showQuotaWindows: false,
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (table) {
      return KeyedSubtree(
        key: Key('provider-account-${account.id}'),
        child: content,
      );
    }
    return Container(
      key: Key('provider-account-${account.id}'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border.all(color: context.viberColors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  Widget _accountDetailsSummary(
    BuildContext context,
    ProviderAccount account,
    AccountRoutingUsage usage,
  ) {
    final copy = widget.copy;
    final controller = widget.controller;
    final colors = context.viberColors;
    final headerParts = <String>[
      if (account.setHeaderNames.isNotEmpty)
        copy.format('provider_accounts.details.headers.set_list', {
          'names': account.setHeaderNames.join(', '),
        }),
      if (account.deleteHeaderNames.isNotEmpty)
        copy.format('provider_accounts.details.headers.delete_list', {
          'names': account.deleteHeaderNames.join(', '),
        }),
    ];
    final headerSummary = headerParts.isEmpty
        ? copy('provider_accounts.details.headers.none')
        : headerParts.join(' · ');
    final canEditHeaders = account.kind != 'codex_oauth';
    return Container(
      key: Key('provider-account-summary-${account.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.panel.withValues(alpha: .45),
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AccountUsageLine(
            accountId: '${account.id}-detail',
            usage: usage,
            copy: copy,
            onOpenRoutingSet: (environmentId) {
              controller.selectEnvironment(environmentId);
              controller.selectSection(WorkbenchSection.environments);
            },
            onOpenRouting: () =>
                controller.selectSection(WorkbenchSection.environments),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${copy('provider_accounts.details.headers')}: $headerSummary',
                key: Key('provider-account-headers-summary-${account.id}'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
              ),
              if (canEditHeaders)
                TextButton(
                  key: Key('provider-account-headers-edit-${account.id}'),
                  onPressed: controller.inventoryMutating
                      ? null
                      : () => unawaited(
                          showProviderAccountEditor(
                            context,
                            controller: controller,
                            copy: copy,
                            account: account,
                            initialExpandHeaders: true,
                          ),
                        ),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.route,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    minimumSize: const Size(0, 24),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(copy('common.edit')),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _accountRuntimeSettings(
    BuildContext context,
    ProviderAccount account,
    List<UpstreamEndpoint> linkedEndpoints,
  ) {
    final copy = widget.copy;
    final controller = widget.controller;
    // Matches Routing's EgressProfileButton styling: route icon, left-aligned
    // text, no trailing chevron (`accounts-design-2`).
    final egress = CompactLabeledControl(
      label: copy('provider_accounts.egress.label'),
      help: copy('provider_accounts.egress.detail'),
      copy: copy,
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: Key('account-egress-${account.id}'),
          onPressed: controller.inventoryMutating
              ? null
              : () => unawaited(_selectAccountEgress(account)),
          icon: const Icon(Icons.alt_route_rounded, size: 15),
          label: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              account.egressProfile != null
                  ? egressProfileSummary(copy, account.egressProfile!)
                  : copy('provider_accounts.egress.inherit'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          style: OutlinedButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
      ),
    );
    final hasCyber = supportsCodexCapabilities(
      Uri.parse(account.credentialOrigin),
      account.kind,
    );
    final cyberNonStandard = account.cyberAccessProgram != 'standard';
    final cyber = hasCyber
        ? CompactDisclosure(
            key: ValueKey('account-cyber-disclosure-${account.id}'),
            toggleKey: Key('account-cyber-toggle-${account.id}'),
            label: copy('provider_accounts.cyber_access.advanced'),
            initiallyExpanded: cyberNonStandard,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ProviderAccountCyberAccess(
                account: account,
                linkedEndpoints: linkedEndpoints,
                controller: controller,
                copy: copy,
              ),
            ),
          )
        : null;
    final canUseWithClaudeCode = accountSupportsClaudeCodePreset(
      account,
      endpoints: controller.data?.endpoints ?? const [],
      controller: controller,
    );
    final translatedClients = account.supportsTranslatedClients
        ? Container(
            key: Key('account-translated-clients-${account.id}'),
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        copy('provider_accounts.allow_translated.label'),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    CompactSwitch(
                      switchKey: Key('account-allow-translated-${account.id}'),
                      value: account.allowTranslatedClients,
                      onChanged: controller.inventoryMutating
                          ? null
                          : (enabled) => unawaited(
                              controller.setProviderAccountSettings(
                                account,
                                egressProfile: account.egressProfile,
                                automaticRefresh: account.automaticRefresh,
                                allowTranslatedClients: enabled,
                              ),
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  copy('provider_accounts.allow_translated.detail'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.textMuted,
                  ),
                ),
              ],
            ),
          )
        : null;
    final useWithClaudeButton = canUseWithClaudeCode
        ? Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: Key('account-use-claude-code-${account.id}'),
                onPressed: controller.inventoryMutating
                    ? null
                    : () => unawaited(
                        showClaudeOpenAIPresetSheet(
                          context,
                          controller: controller,
                          copy: copy,
                          initialAccountId: account.id,
                        ),
                      ),
                icon: const Icon(Icons.auto_fix_high_outlined, size: 15),
                label: Text(copy('provider_accounts.use_with_claude_code')),
              ),
            ),
          )
        : null;
    final onlyEgress =
        cyber == null &&
        translatedClients == null &&
        useWithClaudeButton == null;
    return Container(
      key: Key('account-runtime-settings-${account.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.viberColors.panel.withValues(alpha: .45),
        border: Border.all(color: context.viberColors.dividerSoft),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!onlyEgress) ...[
            Semantics(
              header: true,
              child: Text(
                copy('provider_accounts.details.runtime_settings'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            const SizedBox(height: 10),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              if (cyber != null && constraints.maxWidth >= 900) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: egress),
                    const SizedBox(width: 24),
                    Expanded(child: cyber),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: egress,
                  ),
                  if (cyber != null) ...[const SizedBox(height: 12), cyber],
                ],
              );
            },
          ),
          ?translatedClients,
          ?useWithClaudeButton,
        ],
      ),
    );
  }

  Widget _accountService(
    BuildContext context, {
    required ProviderAccount account,
    required List<UpstreamEndpoint> linkedEndpoints,
    required List<UpstreamEndpoint> matchingEndpoints,
  }) {
    final copy = widget.copy;
    final linked = linkedEndpoints.isNotEmpty;
    if (linked) {
      final label = linkedEndpoints
          .map((endpoint) => endpoint.displayName)
          .join(' · ');
      return Tooltip(
        message: label,
        child: TextButton.icon(
          key: linkedEndpoints.length == 1
              ? Key(
                  'provider-account-service-${account.id}-${linkedEndpoints.single.id}',
                )
              : Key('provider-account-service-${account.id}'),
          onPressed: () {
            if (linkedEndpoints.length == 1) {
              widget.controller.selectEndpoint(linkedEndpoints.single.id);
            }
            widget.controller.selectSection(WorkbenchSection.routes);
          },
          style: TextButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            minimumSize: const Size(0, 26),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: context.viberColors.textMuted,
            textStyle: Theme.of(context).textTheme.bodySmall,
          ),
          icon: const Icon(Icons.hub_outlined, size: 14),
          label: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      );
    }
    final String label;
    final String tooltip;
    if (matchingEndpoints.length == 1) {
      final serviceName = matchingEndpoints.single.displayName;
      label = copy.format('provider_accounts.link_to_service', {
        'service': serviceName,
      });
      tooltip = copy.format('provider_accounts.unlinked_service', {
        'service': serviceName,
      });
    } else if (matchingEndpoints.length > 1) {
      label = copy('provider_accounts.link');
      tooltip = copy('provider_accounts.unlinked');
    } else {
      label = copy('provider_accounts.link_no_match');
      tooltip = label;
    }
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        key: Key('provider-account-service-${account.id}'),
        onPressed: widget.controller.inventoryMutating
            ? null
            : () => unawaited(
                _openInPlaceLinker(context, account, matchingEndpoints),
              ),
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          minimumSize: const Size(0, 22),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: matchingEndpoints.isNotEmpty
              ? context.viberColors.route
              : context.viberColors.textMuted,
          textStyle: Theme.of(context).textTheme.bodySmall,
        ),
        icon: Icon(
          matchingEndpoints.isNotEmpty ? Icons.add_link : Icons.hub_outlined,
          size: 14,
        ),
        label: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Future<void> _selectAccountEgress(ProviderAccount account) async {
    final controller = widget.controller;
    final owner = controller.webPrincipal?.owner ?? true;
    final selection = await showEgressProfileSelection(
      context: context,
      selectionId: account.id,
      initial: account.egressProfile,
      copy: widget.copy,
      loadProfiles: controller.egressProfiles,
      loadDefault: controller.egressDefault,
      allowInheritance: true,
      confirmLabel: widget.copy('provider_accounts.egress.save'),
      onCreateExit: owner
          ? () => createEgressProfileFromDialog(
              context,
              controller: controller,
              copy: widget.copy,
            )
          : null,
    );
    if (!mounted ||
        selection == null ||
        !identical(controller, widget.controller)) {
      return;
    }
    await controller.setProviderAccountSettings(
      account,
      egressProfile: selection.profile,
      automaticRefresh: account.automaticRefresh,
    );
  }

  void _scheduleQuotaLoads(List<ProviderAccount> accounts) {
    final eligible = accounts.where(_supportsQuota).toList(growable: false);
    final signature = eligible
        .map(
          (account) =>
              '${account.id}:${account.credentialEpoch}:${account.settingsRevision}:${account.credentialOrigin}',
        )
        .join('|');
    if (signature == _quotaSignature) return;
    _quotaSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.controller.ensureProviderAccountQuotas(eligible));
      }
    });
  }

  Future<void> _refreshAccounts() async {
    if (_refreshingAccounts) return;
    setState(() => _refreshingAccounts = true);
    try {
      await widget.controller.refresh();
      if (!mounted) return;
      final accounts =
          widget.controller.data?.accounts ?? const <ProviderAccount>[];
      await widget.controller.ensureProviderAccountQuotas(
        accounts.where(_supportsQuota),
        refresh: true,
      );
    } finally {
      if (mounted) setState(() => _refreshingAccounts = false);
    }
  }

  List<ProviderAccount> _sortedAccounts(
    List<ProviderAccount> filtered,
    List<ProviderAccount> all,
  ) {
    if (_sort == _ProviderAccountSort.defaultOrder) return filtered;
    final originalIndex = {
      for (final (index, account) in all.indexed) account.id: index,
    };
    if ((_sort == _ProviderAccountSort.weeklyUsage ||
            _sort == _ProviderAccountSort.weeklyReset) &&
        all
            .where(_supportsQuota)
            .any(
              (account) =>
                  !widget.controller.providerAccountQuotaSettled(account),
            )) {
      return filtered;
    }
    final sorted = [...filtered];
    sorted.sort((left, right) {
      final compared = switch (_sort) {
        _ProviderAccountSort.attention => _attentionRank(
          left,
        ).compareTo(_attentionRank(right)),
        _ProviderAccountSort.weeklyUsage => _compareNullableIntDescending(
          _weeklyWindow(left)?.usedPercent,
          _weeklyWindow(right)?.usedPercent,
        ),
        _ProviderAccountSort.weeklyReset => _compareNullableDate(
          _weeklyWindow(left)?.resetAt,
          _weeklyWindow(right)?.resetAt,
        ),
        _ProviderAccountSort.name => _accountIdentity(
          left,
        ).toLowerCase().compareTo(_accountIdentity(right).toLowerCase()),
        _ProviderAccountSort.defaultOrder => 0,
      };
      return compared != 0
          ? compared
          : originalIndex[left.id]!.compareTo(originalIndex[right.id]!);
    });
    return sorted;
  }

  int _attentionRank(ProviderAccount account) {
    final oauth = account.codexOAuth;
    final used = _weeklyWindow(account)?.usedPercent ?? 0;
    if (!account.usable ||
        oauth?.state == 'reconnect_required' ||
        used >= 100) {
      return 0;
    }
    if (oauth?.state == 'refresh_due' || used >= 90) return 1;
    return 2;
  }

  AccountQuotaWindow? _weeklyWindow(ProviderAccount account) {
    final facts = widget.controller.providerAccountQuota(account);
    AccountQuotaWindow? longest;
    for (final limit in facts?.limits ?? const <AccountQuotaLimit>[]) {
      for (final window in [limit.primary, limit.secondary]) {
        if (window != null &&
            (longest == null || window.windowSeconds > longest.windowSeconds)) {
          longest = window;
        }
      }
    }
    return longest;
  }

  bool _supportsQuota(ProviderAccount account) {
    final origin = Uri.tryParse(account.credentialOrigin);
    return account.usable && origin != null && isChatGPTCodexOrigin(origin);
  }

  String _accountIdentity(ProviderAccount account) => account.displayName;
}

final class _AccountUsageLine extends StatelessWidget {
  const _AccountUsageLine({
    required this.accountId,
    required this.usage,
    required this.copy,
    required this.onOpenRoutingSet,
    required this.onOpenRouting,
  });

  final String accountId;
  final AccountRoutingUsage usage;
  final AppCopy copy;
  final ValueChanged<String> onOpenRoutingSet;
  final VoidCallback onOpenRouting;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final mutedStyle = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: colors.textMuted);
    final linkStyle = TextButton.styleFrom(
      foregroundColor: colors.route,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 0),
      minimumSize: const Size(0, 22),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: Theme.of(context).textTheme.bodySmall,
    );
    if (usage.isEmpty) {
      return Wrap(
        key: Key('provider-account-usage-$accountId'),
        spacing: 6,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(copy('provider_accounts.used_by.none'), style: mutedStyle),
          TextButton(
            key: Key('provider-account-choose-routing-$accountId'),
            onPressed: onOpenRouting,
            style: linkStyle,
            child: Text(copy('provider_accounts.used_by.action')),
          ),
        ],
      );
    }
    final primarySets = [...usage.fixedSets, ...usage.mayUseSets];
    final onlyMayUse = usage.fixedSets.isEmpty && usage.mayUseSets.isNotEmpty;
    final prefixKey = onlyMayUse
        ? 'provider_accounts.used_by_may'
        : 'provider_accounts.used_by';
    final prefix = copy.format(prefixKey, {'sets': ''}).trimRight();
    return Wrap(
      key: Key('provider-account-usage-$accountId'),
      spacing: 4,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (primarySets.isNotEmpty) ...[
          Text(prefix, style: mutedStyle),
          for (final (index, set) in primarySets.indexed) ...[
            if (index > 0) Text('·', style: mutedStyle),
            TextButton(
              key: Key('provider-account-used-by-$accountId-${set.id}'),
              onPressed: () => onOpenRoutingSet(set.id),
              style: linkStyle,
              child: Text(set.name),
            ),
          ],
        ],
        if (usage.draftSets.isNotEmpty) ...[
          if (primarySets.isNotEmpty) Text('·', style: mutedStyle),
          Text(
            copy.format('provider_accounts.used_by_draft', {
              'sets': usage.draftSets.map((e) => e.name).join(', '),
            }),
            style: mutedStyle,
          ),
        ],
      ],
    );
  }
}

final class _ProviderAccountQuotaSummary extends StatelessWidget {
  const _ProviderAccountQuotaSummary({
    required this.account,
    required this.controller,
    required this.copy,
    required this.refreshing,
    this.onRefresh,
  });

  final ProviderAccount account;
  final WorkbenchController controller;
  final AppCopy copy;
  final bool refreshing;
  final VoidCallback? onRefresh;

  Widget _refreshButton(BuildContext context) {
    if (onRefresh == null) return const SizedBox.shrink();
    return IconButton(
      key: Key('account-quota-refresh-${account.id}'),
      tooltip: copy('provider_accounts.quota.refresh'),
      onPressed: controller.inventoryMutating || !account.usable
          ? null
          : onRefresh,
      constraints: const BoxConstraints.tightFor(width: 24, height: 24),
      padding: EdgeInsets.zero,
      icon: refreshing
          ? const SizedBox.square(
              dimension: 13,
              child: CircularProgressIndicator(strokeWidth: 1.75),
            )
          : const Icon(Icons.speed_outlined, size: 15),
    );
  }

  @override
  Widget build(BuildContext context) {
    final origin = Uri.tryParse(account.credentialOrigin);
    if (origin == null || !isChatGPTCodexOrigin(origin)) {
      return const SizedBox.shrink();
    }
    final facts = controller.providerAccountQuota(account);
    final loading = controller.providerAccountQuotaLoading(account);
    final failed = controller.providerAccountQuotaFailed(account);
    if (facts == null) {
      final exitProfile =
          account.egressProfile ?? controller.cachedDefaultEgress?.profile;
      final exitName = exitProfile != null
          ? egressProfileSummary(copy, exitProfile)
          : copy('environment.egress.proxy.direct');
      return Row(
        children: [
          if (loading) ...[
            const SizedBox.square(
              dimension: 13,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
            const SizedBox(width: 7),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  failed
                      ? copy.format('account_facts.failed_exit', {
                          'exit': exitName,
                        })
                      : copy(
                          loading
                              ? 'account_facts.loading'
                              : 'account_facts.unavailable',
                        ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: failed
                        ? context.viberColors.warning
                        : context.viberColors.textMuted,
                  ),
                ),
                if (failed)
                  TextButton(
                    key: Key('account-quota-open-exits-${account.id}'),
                    onPressed: () =>
                        controller.selectSection(WorkbenchSection.networkExits),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 1,
                      ),
                      minimumSize: const Size(0, 22),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: Theme.of(context).textTheme.bodySmall,
                    ),
                    child: Text(
                      copy('provider_accounts.oauth.open_network_exits'),
                    ),
                  ),
              ],
            ),
          ),
          if (onRefresh != null) ...[
            const SizedBox(width: 4),
            _refreshButton(context),
          ],
        ],
      );
    }
    if (facts.state == 'unsupported' || facts.state == 'unavailable') {
      return Row(
        children: [
          Expanded(
            child: Text(
              copy('account_facts.unavailable'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.viberColors.textMuted,
              ),
            ),
          ),
          if (onRefresh != null) _refreshButton(context),
        ],
      );
    }
    final windows = <({AccountQuotaLimit limit, AccountQuotaWindow window})>[];
    for (final limit in facts.limits) {
      if (limit.primary case final window?) {
        windows.add((limit: limit, window: window));
      }
      if (limit.secondary case final window?) {
        windows.add((limit: limit, window: window));
      }
    }
    windows.sort(
      (left, right) =>
          left.window.windowSeconds.compareTo(right.window.windowSeconds),
    );
    final stale = failed || facts.state == 'stale';
    final credits = facts.credits;
    final resets = facts.rateLimitResets;
    final compactFacts = <Widget>[
      if (credits != null)
        _compactFact(
          context,
          key: Key('provider-account-credits-${account.id}'),
          icon: Icons.toll_outlined,
          value: credits.unlimited
              ? '∞'
              : !credits.hasCredits
              ? '0.00'
              : accountCreditsLabel(credits.balance, '?'),
          hint: copy.format('account_facts.credits', {
            'balance': credits.unlimited
                ? copy('account_facts.unlimited')
                : !credits.hasCredits
                ? copy('account_facts.no_credits')
                : accountCreditsLabel(
                    credits.balance,
                    copy('account_facts.unknown'),
                  ),
          }),
        ),
      if (resets != null)
        ProviderAccountResetCreditsButton(
          account: account,
          controller: controller,
          copy: copy,
        ),
    ];
    return Row(
      key: Key('provider-account-quota-summary-${account.id}'),
      children: [
        if (stale) ...[
          Tooltip(
            message: copy(
              failed ? 'account_facts.failed_stale' : 'account_facts.stale',
            ),
            child: Icon(
              Icons.warning_amber_rounded,
              size: 15,
              color: context.viberColors.warning,
            ),
          ),
          const SizedBox(width: 7),
        ],
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final textSize = MediaQuery.textScalerOf(context).scale(13);
                  final width = constraints.maxWidth >= 300 && textSize <= 18
                      ? (constraints.maxWidth - 14) / 2
                      : constraints.maxWidth;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (windows.isEmpty)
                        Text(
                          copy('account_facts.no_windows'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.viberColors.textMuted),
                        )
                      else
                        Wrap(
                          spacing: 14,
                          runSpacing: 7,
                          children: [
                            for (final item in windows)
                              SizedBox(
                                width: width,
                                child: _QuotaGauge(
                                  item: item,
                                  multipleLimits: facts.limits.length > 1,
                                  copy: copy,
                                ),
                              ),
                          ],
                        ),
                      if (compactFacts.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 10,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: compactFacts,
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        if (onRefresh != null) ...[
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: _refreshButton(context),
          ),
        ],
      ],
    );
  }

  Widget _compactFact(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String value,
    required String hint,
  }) => Tooltip(
    key: key,
    message: hint,
    child: Semantics(
      label: hint,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: context.viberColors.textFaint),
          const SizedBox(width: 4),
          Text(
            value,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textMuted,
              fontSize: 11,
            ),
          ),
        ],
      ),
    ),
  );
}

final class _QuotaGauge extends StatelessWidget {
  const _QuotaGauge({
    required this.item,
    required this.multipleLimits,
    required this.copy,
  });

  final ({AccountQuotaLimit limit, AccountQuotaWindow window}) item;
  final bool multipleLimits;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final window = item.window;
    final color = accountQuotaUsageColor(colors, window.usedPercent);
    final duration = quotaDurationAdjective(window.windowSeconds, copy);
    final windowLabel = window.windowSeconds == 0
        ? copy('account_facts.window_unknown')
        : copy.format('account_facts.window_title', {'duration': duration});
    final name = item.limit.name ?? item.limit.model ?? item.limit.id;
    final label = multipleLimits || item.limit.id != 'codex'
        ? '$windowLabel · $name'
        : windowLabel;
    final usedLabel = copy.format('account_facts.window_used_percent', {
      'percent': window.usedPercent,
    });
    return Semantics(
      label: '$label · $usedLabel',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: colors.textMuted),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: Text(
                  usedLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: (window.usedPercent / 100).clamp(0, 1),
              minHeight: 2,
              borderRadius: BorderRadius.circular(1),
              color: color,
              backgroundColor: colors.dividerSoft,
            ),
          ),
          const SizedBox(height: 3),
          Tooltip(
            message: copy.format('account_facts.resets', {
              'time': TimeFormat(copy).full(window.resetAt),
            }),
            child: Text(
              copy.format('account_facts.reset_short', {
                'time': TimeFormat(copy).soon(window.resetAt, weekdays: false),
              }),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.textFaint,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

int _compareNullableIntDescending(int? left, int? right) {
  if (left == null) return right == null ? 0 : 1;
  if (right == null) return -1;
  return right.compareTo(left);
}

int _compareNullableDate(DateTime? left, DateTime? right) {
  if (left == null) return right == null ? 0 : 1;
  if (right == null) return -1;
  return left.compareTo(right);
}

final class _AccountTableHeaderEntry {
  const _AccountTableHeaderEntry();
}

final class _ServiceGroupEntry {
  const _ServiceGroupEntry(this.endpoint, this.count);

  /// Null for the accounts no service uses yet.
  final UpstreamEndpoint? endpoint;
  final int count;
}

/// One service as a heading over its accounts.
final class _ServiceGroupHeader extends StatelessWidget {
  const _ServiceGroupHeader({
    required this.endpoint,
    required this.count,
    required this.copy,
    required this.onSettings,
    super.key,
  });

  final UpstreamEndpoint? endpoint;
  final int count;
  final AppCopy copy;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final text = Theme.of(context).textTheme;
    final endpoint = this.endpoint;
    final detail = endpoint == null
        ? copy('provider_accounts.group.unlinked.detail')
        : endpoint.origin.host;
    return Container(
      color: colors.panelRaised,
      constraints: const BoxConstraints(minHeight: 38),
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Text(
            endpoint?.displayName ?? copy('provider_accounts.group.unlinked'),
            style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(
            copy.plural('routes.accounts', count),
            style: text.bodySmall?.copyWith(color: colors.textMuted),
          ),
          Text(
            detail,
            style: text.bodySmall?.copyWith(color: colors.textMuted),
          ),
          if (onSettings != null)
            TextButton(
              key: Key('provider-accounts-service-settings-${endpoint!.id}'),
              onPressed: onSettings,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                minimumSize: const Size(0, 24),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(copy('provider_accounts.group.service_settings')),
            ),
        ],
      ),
    );
  }
}
