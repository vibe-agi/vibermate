import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/account_facts_models.dart';
import '../../core/api/control_models.dart';
import '../../core/api/provider_origin.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'provider_account_editor.dart';
import 'claude_openai_preset.dart';
import 'provider_account_note_editor.dart';
import 'provider_account_token_details.dart';
import 'provider_account_cyber_access.dart';
import 'provider_account_facts.dart';
import 'workbench_controller.dart';
import 'control_failure_notice.dart';
import 'egress_profile_editor.dart';

enum _ProviderAccountSort {
  defaultOrder,
  attention,
  weeklyUsage,
  weeklyReset,
  name,
}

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
  final _expandedAccounts = <String>{};
  var _sort = _ProviderAccountSort.defaultOrder;
  String _quotaSignature = '';
  bool _refreshingAccounts = false;
  final _manualQuotaWaits = <(String, int, int, String), Object>{};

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
    _manualQuotaWaits.clear();
    _search.dispose();
    super.dispose();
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

    return Column(
      children: [
        PageHeading(
          title: copy('provider_accounts.title'),
          help: copy('provider_accounts.subtitle'),
          summary: copy('provider_accounts.summary'),
          copy: copy,
          trailing: LayoutBuilder(
            builder: (context, constraints) {
              // The heading gives its actions unbounded width, so three
              // labelled buttons only fit beside the title on a wide window.
              final compactActions =
                  constraints.maxWidth < 360 ||
                  (!constraints.hasBoundedWidth &&
                      (MediaQuery.textScalerOf(context).scale(12) > 18 ||
                          MediaQuery.sizeOf(context).width < 1200));
              final onRefresh =
                  _refreshingAccounts || controller.inventoryMutating
                  ? null
                  : () => unawaited(_refreshAccounts());
              final icon = _refreshingAccounts
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    )
                  : const Icon(Icons.refresh, size: 16);
              final refresh = compactActions
                  ? IconButton.outlined(
                      key: const Key('provider-accounts-refresh-all'),
                      onPressed: onRefresh,
                      icon: icon,
                    )
                  : OutlinedButton.icon(
                      key: const Key('provider-accounts-refresh-all'),
                      onPressed: onRefresh,
                      icon: icon,
                      label: Text(copy('provider_accounts.refresh_all')),
                    );
              final onAdd = controller.inventoryMutating || endpoints.isEmpty
                  ? null
                  : () => unawaited(
                      showProviderAccountEditor(
                        context,
                        controller: controller,
                        copy: copy,
                      ),
                    );
              final add = compactActions
                  ? IconButton.filled(
                      key: const Key('provider-accounts-add'),
                      onPressed: onAdd,
                      icon: const Icon(Icons.add, size: 16),
                    )
                  : FilledButton.icon(
                      key: const Key('provider-accounts-add'),
                      onPressed: onAdd,
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(copy('routes.add_account')),
                    );
              void openServices() =>
                  controller.selectSection(WorkbenchSection.routes);
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    message: copy('provider_accounts.manage_services'),
                    child: compactActions
                        ? IconButton.outlined(
                            key: const Key('provider-accounts-manage-services'),
                            onPressed: openServices,
                            icon: const Icon(Icons.hub_outlined, size: 16),
                          )
                        : OutlinedButton.icon(
                            key: const Key('provider-accounts-manage-services'),
                            onPressed: openServices,
                            icon: const Icon(Icons.hub_outlined, size: 16),
                            label: Text(
                              copy('provider_accounts.manage_services'),
                            ),
                          ),
                  ),
                  Tooltip(
                    message: copy('provider_accounts.refresh_all.hint'),
                    child: refresh,
                  ),
                  Tooltip(message: copy('routes.add_account'), child: add),
                ],
              );
            },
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
              builder: (context, constraints) => InlineNotice(
                message: text,
                // Each account already has a service-link action. In narrow
                // layouts it is more useful there than squeezing this notice.
                actionLabel:
                    notice == 'account_created' && constraints.maxWidth >= 600
                    ? copy('notice.inventory.account_created.action')
                    : null,
                onAction:
                    notice == 'account_created' && constraints.maxWidth >= 600
                    ? () => controller.selectSection(WorkbenchSection.routes)
                    : null,
                onDismiss: controller.clearInventoryNotice,
                dismissLabel: copy('common.dismiss'),
              ),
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
                width: constraints.maxWidth < 560 ? constraints.maxWidth : 220,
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
                              : () => unawaited(
                                  showProviderAccountEditor(
                                    context,
                                    controller: controller,
                                    copy: copy,
                                  ),
                                ),
                          icon: const Icon(Icons.add, size: 16),
                          label: Text(copy('routes.add_account')),
                        )
                      : null,
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final table = constraints.maxWidth >= 1100;
                    final entries = <Object>[
                      if (table) const _AccountTableHeaderEntry(),
                      // Grouped by service in the default order. Any other
                      // order is a ranking across all accounts, so it stays
                      // one list.
                      if (_sort == _ProviderAccountSort.defaultOrder)
                        ..._groupedEntries(filtered, endpoints)
                      else
                        ...filtered,
                    ];
                    final count = entries.length;
                    final list = ListView.separated(
                      key: const Key('provider-accounts-list'),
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
                          return _accountTableHeader(context);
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
                        return _accountEntry(
                          context,
                          account: account,
                          linkedEndpoints: linkedEndpoints,
                          table: table,
                        );
                      },
                    );
                    if (!table) return list;
                    return Container(
                      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: context.viberColors.panel,
                        border: Border.all(
                          color: context.viberColors.dividerSoft,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: list,
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// Accounts under the service they belong to, in the order the services
  /// are listed, then the accounts no service uses yet. An account linked to
  /// several services is listed once, under the first; its service cell
  /// names all of them.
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

  Widget _accountTableHeader(BuildContext context) {
    final copy = widget.copy;
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: context.viberColors.textMuted,
      fontWeight: FontWeight.w600,
    );
    Widget label(String key, {TextAlign align = TextAlign.left}) =>
        Text(copy(key), textAlign: align, style: style);
    return Container(
      color: context.viberColors.panelRaised,
      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      child: Row(
        children: [
          Expanded(flex: 30, child: label('provider_accounts.table.account')),
          const SizedBox(width: 16),
          SizedBox(
            key: const Key('provider-accounts-automatic-refresh-column'),
            width: 128,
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
          const SizedBox(width: 16),
          Expanded(flex: 42, child: label('provider_accounts.table.quota')),
          const SizedBox(width: 16),
          SizedBox(width: 150, child: label('provider_accounts.table.service')),
          const SizedBox(width: 8),
          SizedBox(
            width: 128,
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
    required bool table,
  }) {
    final controller = widget.controller;
    final copy = widget.copy;
    final expanded = _expandedAccounts.contains(account.id);
    final quota = _ProviderAccountQuotaSummary(
      account: account,
      controller: controller,
      copy: copy,
    );
    final service = _accountService(
      context,
      account: account,
      linkedEndpoints: linkedEndpoints,
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProviderAccountRow(
          account: account,
          compact: !table,
          copy: copy,
          busy: controller.inventoryMutating,
          quota: table ? quota : null,
          service: table ? service : null,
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
          refreshingQuota: _manualQuotaWaits.containsKey(_quotaScope(account)),
          onRefreshQuota: _supportsQuota(account)
              ? () => unawaited(_refreshQuota(account))
              : null,
          onReplace: () => unawaited(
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
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                quota,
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
                  ProviderAccountTokenDetails(account: account, copy: copy),
                  if (account.tokenInfo != null) const SizedBox(height: 12),
                  _accountRuntimeSettings(context, account, linkedEndpoints),
                  if (_supportsQuota(account) || account.kind == 'codex_oauth')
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
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  Widget _accountRuntimeSettings(
    BuildContext context,
    ProviderAccount account,
    List<UpstreamEndpoint> linkedEndpoints,
  ) {
    final copy = widget.copy;
    final controller = widget.controller;
    final egress = CompactLabeledControl(
      label: copy('provider_accounts.egress.label'),
      help: copy('provider_accounts.egress.detail'),
      copy: copy,
      child: OutlinedButton(
        key: Key('account-egress-${account.id}'),
        onPressed: controller.inventoryMutating
            ? null
            : () => unawaited(_selectAccountEgress(account)),
        child: Row(
          children: [
            const Icon(Icons.alt_route_rounded, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                account.egressProfile != null
                    ? egressProfileSummary(copy, account.egressProfile!)
                    : copy('provider_accounts.egress.inherit'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.expand_more, size: 16),
          ],
        ),
      ),
    );
    final cyber =
        supportsCodexCapabilities(
          Uri.parse(account.credentialOrigin),
          account.kind,
        )
        ? ProviderAccountCyberAccess(
            account: account,
            linkedEndpoints: linkedEndpoints,
            controller: controller,
            copy: copy,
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
    return Container(
      key: Key('account-runtime-settings-${account.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.viberColors.panel.withValues(alpha: .45),
        border: Border.all(color: context.viberColors.dividerSoft),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              copy('provider_accounts.details.runtime_settings'),
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              if (cyber != null && constraints.maxWidth >= 900) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 300, child: egress),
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
  }) {
    final linked = linkedEndpoints.isNotEmpty;
    final label = linked
        ? linkedEndpoints.map((endpoint) => endpoint.displayName).join(' · ')
        : widget.copy('provider_accounts.table.unlinked');
    return Tooltip(
      message: linked ? label : widget.copy('provider_accounts.unlinked'),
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
          minimumSize: const Size(0, 30),
          foregroundColor: context.viberColors.textMuted,
          textStyle: Theme.of(context).textTheme.bodySmall,
        ),
        icon: Icon(linked ? Icons.hub_outlined : Icons.add_link, size: 14),
        label: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Future<void> _selectAccountEgress(ProviderAccount account) async {
    final controller = widget.controller;
    final selection = await showEgressProfileSelection(
      context: context,
      selectionId: account.id,
      initial: account.egressProfile,
      copy: widget.copy,
      loadProfiles: controller.egressProfiles,
      loadDefault: controller.egressDefault,
      allowInheritance: true,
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

final class _ProviderAccountQuotaSummary extends StatelessWidget {
  const _ProviderAccountQuotaSummary({
    required this.account,
    required this.controller,
    required this.copy,
  });

  final ProviderAccount account;
  final WorkbenchController controller;
  final AppCopy copy;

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
      return SizedBox(
        height: 44,
        child: Row(
          children: [
            if (loading) ...[
              const SizedBox.square(
                dimension: 13,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              ),
              const SizedBox(width: 7),
            ],
            Flexible(
              child: Text(
                copy(
                  failed
                      ? 'account_facts.failed'
                      : loading
                      ? 'account_facts.loading'
                      : 'account_facts.unavailable',
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: failed
                      ? context.viberColors.warning
                      : context.viberColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (facts.state == 'unsupported' || facts.state == 'unavailable') {
      return Text(
        copy('account_facts.unavailable'),
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted),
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
                  final width = constraints.maxWidth >= 300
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
                          spacing: 12,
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
    final duration = _quotaDuration(copy, window.windowSeconds);
    final windowLabel = window.windowSeconds == 0
        ? copy('account_facts.window_unknown')
        : copy.format('account_facts.window_title', {'duration': duration});
    final name = item.limit.name ?? item.limit.model ?? item.limit.id;
    final label = multipleLimits || item.limit.id != 'codex'
        ? '$windowLabel · $name'
        : windowLabel;
    return Semantics(
      label: '$label ${window.usedPercent}%',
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
              Text(
                '${window.usedPercent}%',
                style: monoStyle.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: color,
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

String _quotaDuration(AppCopy copy, int seconds) {
  for (final unit in [(86400, 'days'), (3600, 'hours'), (60, 'minutes')]) {
    if (seconds > 0 && seconds % unit.$1 == 0) {
      return copy.format('account_facts.${unit.$2}', {
        'count': seconds ~/ unit.$1,
      });
    }
  }
  return copy.format('account_facts.seconds', {'count': seconds});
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
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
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
            '$count',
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
              child: Text(copy('provider_accounts.group.service_settings')),
            ),
        ],
      ),
    );
  }
}
