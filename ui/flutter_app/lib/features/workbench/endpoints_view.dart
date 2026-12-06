import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/control_models.dart';
import '../../core/api/provider_origin.dart';
import '../../core/design/viber_theme.dart';
import 'deletion_dialog.dart';
import 'control_failure_notice.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'provider_account_editor.dart';
import 'provider_account_links.dart';
import 'workbench_controller.dart';

final class EndpointsView extends StatefulWidget {
  const EndpointsView({
    required this.controller,
    required this.copy,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<EndpointsView> createState() => _EndpointsViewState();
}

final class _EndpointsViewState extends State<EndpointsView> {
  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final copy = widget.copy;
    final endpoints = controller.data?.endpoints ?? const <UpstreamEndpoint>[];
    final accounts = controller.data?.accounts ?? const <ProviderAccount>[];
    return Column(
      children: [
        PageHeading(
          title: copy('routes.title'),
          help: copy('routes.subtitle'),
          copy: copy,
          trailing: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('endpoints-back-to-accounts'),
                onPressed: controller.returnFromEndpoints,
                icon: const Icon(Icons.arrow_back, size: 14),
                label: Text(
                  copy(
                    controller.endpointsReturnSection ==
                            WorkbenchSection.environments
                        ? 'routes.back_to_routing'
                        : 'routes.back_to_accounts',
                  ),
                ),
              ),
              FilledButton.icon(
                key: const Key('endpoints-add'),
                onPressed: controller.inventoryMutating
                    ? null
                    : () => _openEndpointEditor(context),
                icon: const Icon(Icons.add, size: 14),
                label: Text(copy('routes.add_endpoint')),
              ),
            ],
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
            InlineNotice(
              message: controller.inventoryNoticeParams.isEmpty
                  ? text
                  : copy.format(
                      'notice.inventory.$notice',
                      controller.inventoryNoticeParams,
                    ),
              actionLabel:
                  notice == 'endpoint_created' &&
                      controller.selectedEndpoint != null
                  ? copy('notice.inventory.endpoint_created.action')
                  : notice == 'account_created_linked' ||
                        notice == 'account_linked'
                  ? copy('notice.inventory.account_linked.action')
                  : null,
              onAction:
                  notice == 'endpoint_created' &&
                      controller.selectedEndpoint != null
                  ? () => _openAddAccountForEndpoint(
                      context,
                      controller.selectedEndpoint!,
                    )
                  : notice == 'account_created_linked' ||
                        notice == 'account_linked'
                  ? () =>
                        controller.selectSection(WorkbenchSection.environments)
                  : null,
              onDismiss: controller.clearInventoryNotice,
              dismissLabel: copy('common.dismiss'),
            ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 700;
              final directory = _EndpointDirectory(
                endpoints: endpoints,
                accounts: accounts,
                selectedId: controller.selectedEndpointId,
                onSelected: controller.selectEndpoint,
                horizontal: compact,
                copy: copy,
              );
              final detail = _EndpointDetail(
                endpoint: controller.selectedEndpoint,
                accounts: accounts,
                compact: compact,
                copy: copy,
                busy: controller.inventoryMutating,
                onLinkAccount: (endpoint) =>
                    _openAccountLinker(context, endpoint),
                onAddAccount: (endpoint) =>
                    _openAddAccountForEndpoint(context, endpoint),
                onManageAccount: () =>
                    controller.selectSection(WorkbenchSection.providerAccounts),
                onDeleteEndpoint: () => _confirmDeleteEndpoint(context),
                onUnlinkAccount: (endpoint, account) => unawaited(
                  showAccountUnlinkConfirmation(
                    context,
                    controller: controller,
                    endpoint: endpoint,
                    account: account,
                    copy: copy,
                  ),
                ),
              );
              if (compact) {
                return Column(
                  children: [
                    SizedBox(height: 118, child: directory),
                    const Divider(height: 1),
                    Expanded(child: detail),
                  ],
                );
              }
              return Row(
                children: [
                  SizedBox(width: 278, child: directory),
                  const VerticalDivider(width: 1),
                  Expanded(child: detail),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  void _openEndpointEditor(BuildContext context) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => _EndpointEditorDialog(
          controller: widget.controller,
          copy: widget.copy,
        ),
      ),
    );
  }

  void _openAccountLinker(BuildContext context, UpstreamEndpoint endpoint) {
    widget.controller.clearInventoryNotice();
    unawaited(
      showEndpointAccountLinker(
        context,
        controller: widget.controller,
        endpoint: endpoint,
        copy: widget.copy,
      ),
    );
  }

  void _openAddAccountForEndpoint(
    BuildContext context,
    UpstreamEndpoint endpoint,
  ) {
    widget.controller.clearInventoryNotice();
    unawaited(
      showProviderAccountEditor(
        context,
        controller: widget.controller,
        copy: widget.copy,
        endpoint: endpoint,
      ),
    );
  }

  void _confirmDeleteEndpoint(BuildContext context) {
    final endpoint = widget.controller.data?.endpoints
        .where((value) => value.id == widget.controller.selectedEndpointId)
        .firstOrNull;
    if (endpoint == null) return;
    final linkedAccounts =
        widget.controller.data?.accounts
            .where((account) => account.isLinkedTo(endpoint.id))
            .toList(growable: false) ??
        const <ProviderAccount>[];
    final environments =
        widget.controller.data?.environments ?? const <EnvironmentRecord>[];
    unawaited(
      showDialog<DeletionOutcome>(
        context: context,
        builder: (_) => DeletionConfirmation(
          copy: widget.copy,
          title: widget.copy('deletion.endpoint.title'),
          refusedTitle: widget.copy.format('deletion.in_use_title', {
            'name': endpoint.displayName,
          }),
          subject: endpoint.displayName,
          consequence: widget.copy('deletion.endpoint.consequence'),
          confirmLabel: widget.copy('deletion.endpoint.confirm'),
          blocker: linkedAccounts.isEmpty
              ? null
              : widget.copy.format('deletion.endpoint.linked_blocker', {
                  'count': linkedAccounts.length,
                }),
          blockerItems: linkedAccounts.isEmpty
              ? null
              : linkedAccounts
                    .map((a) => a.displayName)
                    .toList(growable: false),
          holderLabelBuilder: (holder) => holder.kind == 'owned_account'
              ? holder.label
              : holder.kind == 'environment_route'
              ? holder.label
              : '${widget.copy('deletion.holder.${holder.kind}')} · ${holder.label}',
          holderActionLabel: (holder) {
            if (holder.kind != 'environment_route') return null;
            final matchingEnv = environments
                .where((e) => e.id == holder.id || e.name == holder.label)
                .firstOrNull;
            return matchingEnv != null
                ? widget.copy('deletion.open_environment')
                : null;
          },
          onHolderAction: (dialogContext, holder) {
            final matchingEnv = environments
                .where((e) => e.id == holder.id || e.name == holder.label)
                .firstOrNull;
            if (matchingEnv == null) return;
            Navigator.of(dialogContext).pop();
            widget.controller.selectEnvironment(matchingEnv.id);
            widget.controller.selectSection(WorkbenchSection.environments);
          },
          refusedTechnicalDetails: (outcome) {
            final lines = [
              for (final holder in outcome.holders)
                if (holder.detail.isNotEmpty)
                  '${holder.label} · ${holder.detail}',
            ];
            return lines.isEmpty ? null : lines.join('\n');
          },
          onConfirm: () async {
            final result = await widget.controller.deleteUpstreamEndpoint(
              endpoint.id,
            );
            if (result == null) {
              throw widget.controller.inventoryFailure;
            }
            return result;
          },
        ),
      ),
    );
  }
}

final class _EndpointDirectory extends StatelessWidget {
  const _EndpointDirectory({
    required this.endpoints,
    required this.accounts,
    required this.selectedId,
    required this.onSelected,
    required this.horizontal,
    required this.copy,
  });

  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final bool horizontal;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.viberColors.panel,
      child: ListView.builder(
        scrollDirection: horizontal ? Axis.horizontal : Axis.vertical,
        padding: EdgeInsets.symmetric(
          horizontal: horizontal ? 8 : 0,
          vertical: horizontal ? 9 : 5,
        ),
        itemCount: endpoints.length,
        itemBuilder: (context, index) {
          final endpoint = endpoints[index];
          final count = accounts
              .where((account) => account.isLinkedTo(endpoint.id))
              .length;
          final selected = endpoint.id == selectedId;
          return Semantics(
            selected: selected,
            button: true,
            label:
                '${endpoint.displayName}, '
                '${copy.plural('routes.accounts', count)}',
            child: Material(
              color: selected
                  ? context.viberColors.selection
                  : Colors.transparent,
              child: InkWell(
                onTap: () => onSelected(endpoint.id),
                child: Container(
                  width: horizontal ? 215 : null,
                  constraints: horizontal
                      ? null
                      : const BoxConstraints(minHeight: 68),
                  margin: horizontal
                      ? const EdgeInsets.only(right: 7)
                      : EdgeInsets.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: selected
                            ? context.viberColors.route
                            : Colors.transparent,
                        width: 2,
                      ),
                      bottom: BorderSide(
                        color: context.viberColors.dividerSoft,
                      ),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              endpoint.displayName,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          if (endpoint.state != 'active') ...[
                            const SizedBox(width: 6),
                            InlineStatus(
                              label: copy.localized(
                                'environment.state',
                                endpoint.state,
                              ),
                              color: context.viberColors.textFaint,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        copy.plural('routes.accounts', count),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        endpoint.origin.host,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

final class _EndpointDetail extends StatelessWidget {
  const _EndpointDetail({
    required this.endpoint,
    required this.accounts,
    required this.compact,
    required this.copy,
    required this.busy,
    required this.onLinkAccount,
    required this.onAddAccount,
    required this.onManageAccount,
    required this.onUnlinkAccount,
    required this.onDeleteEndpoint,
  });

  final UpstreamEndpoint? endpoint;
  final List<ProviderAccount> accounts;
  final bool compact;
  final AppCopy copy;
  final bool busy;
  final ValueChanged<UpstreamEndpoint> onLinkAccount;
  final ValueChanged<UpstreamEndpoint> onAddAccount;
  final VoidCallback onManageAccount;
  final void Function(UpstreamEndpoint, ProviderAccount) onUnlinkAccount;
  final VoidCallback onDeleteEndpoint;

  @override
  Widget build(BuildContext context) {
    final value = endpoint;
    if (value == null) {
      return CenteredMessage(
        icon: Icons.hub_outlined,
        title: copy('routes.select_endpoint'),
      );
    }
    final linkedAccounts = accounts
        .where((account) => account.isLinkedTo(value.id))
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          color: context.viberColors.panel,
          padding: const EdgeInsets.fromLTRB(16, 11, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                value.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineSmall,
                              ),
                            ),
                            if (value.state != 'active') ...[
                              const SizedBox(width: 8),
                              InlineStatus(
                                label: copy.localized(
                                  'environment.state',
                                  value.state,
                                ),
                                color: context.viberColors.textFaint,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          value.origin.toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: monoStyle.copyWith(
                            color: context.viberColors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Align(
                    alignment: Alignment.topRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('accounts-link'),
                          onPressed: value.state == 'active' && !busy
                              ? () => onLinkAccount(value)
                              : null,
                          icon: const Icon(Icons.add, size: 13),
                          label: Text(copy('provider_accounts.link')),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          key: const Key('endpoint-delete'),
                          onPressed: busy ? null : onDeleteEndpoint,
                          tooltip: copy('deletion.endpoint.confirm'),
                          icon: const Icon(Icons.delete_outline, size: 15),
                          style: quietDeleteIconButtonStyle(context),
                          constraints: const BoxConstraints.tightFor(
                            width: ViberMetrics.controlHeight,
                            height: ViberMetrics.controlHeight,
                          ),
                          padding: EdgeInsets.zero,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  for (final protocol in value.backendProtocols)
                    Tooltip(
                      message: copy.localized(
                        'routes.endpoint.protocol.agent',
                        protocol,
                      ),
                      child: Container(
                        key: Key('endpoint-protocol-chip-$protocol'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: context.viberColors.panelRaised,
                          border: Border.all(
                            color: context.viberColors.dividerSoft,
                          ),
                          borderRadius: ViberMetrics.controlRadius,
                        ),
                        child: Text(
                          copy.localized('routes.protocol', protocol),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: context.viberColors.textMuted),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        SectionLabel(
          label: copy('provider_accounts.linked'),
          count: linkedAccounts.length,
        ),
        const Divider(height: 1),
        Expanded(
          child: linkedAccounts.isEmpty
              ? CenteredMessage(
                  icon: Icons.key_off_outlined,
                  title: copy('provider_accounts.none_linked'),
                  action: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        key: const Key('accounts-empty-add'),
                        onPressed: value.state == 'active' && !busy
                            ? () => onAddAccount(value)
                            : null,
                        icon: const Icon(Icons.add, size: 14),
                        label: Text(
                          copy.format('provider_accounts.add_for_service', {
                            'service': value.displayName,
                          }),
                        ),
                      ),
                      OutlinedButton.icon(
                        key: const Key('accounts-empty-link'),
                        onPressed: value.state == 'active' && !busy
                            ? () => onLinkAccount(value)
                            : null,
                        icon: const Icon(Icons.link, size: 14),
                        label: Text(copy('provider_accounts.link')),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: linkedAccounts.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) => LinkedProviderAccountRow(
                    account: linkedAccounts[index],
                    copy: copy,
                    busy: busy,
                    onManage: onManageAccount,
                    onUnlink: () =>
                        onUnlinkAccount(value, linkedAccounts[index]),
                  ),
                ),
        ),
      ],
    );
  }
}

final class _EndpointEditorDialog extends StatefulWidget {
  const _EndpointEditorDialog({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_EndpointEditorDialog> createState() => _EndpointEditorDialogState();
}

final class _EndpointEditorDialogState extends State<_EndpointEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _origin = TextEditingController();
  final Set<String> _backendProtocols = {};
  bool _submitted = false;
  bool _allowClose = false;

  bool get _dirty =>
      _name.text.trim().isNotEmpty ||
      _origin.text.trim().isNotEmpty ||
      _backendProtocols.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _name.addListener(_fieldChanged);
    _origin.addListener(_fieldChanged);
  }

  void _fieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _name.removeListener(_fieldChanged);
    _origin.removeListener(_fieldChanged);
    _name.dispose();
    _origin.dispose();
    super.dispose();
  }

  Future<void> _requestClose() async {
    if (widget.controller.inventoryMutating) return;
    if (!_dirty) {
      setState(() => _allowClose = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
      return;
    }
    final discard = await confirmDiscardChanges(
      context,
      copy: widget.copy,
      name: _name.text.trim(),
      title: widget.copy('provider_accounts.discard.service'),
    );
    if (!mounted || !discard) return;
    setState(() => _allowClose = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final suggestedOrigin = suggestCanonicalProviderOrigin(_origin.text);
    return PopScope<void>(
      canPop: _allowClose || !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestClose());
      },
      child: AlertDialog(
        alignment: Alignment.topCenter,
        insetPadding: const EdgeInsets.fromLTRB(
          ViberSpacing.lg,
          56,
          ViberSpacing.lg,
          ViberSpacing.lg,
        ),
        titlePadding: ViberDialogInsets.title,
        contentPadding: ViberDialogInsets.content,
        actionsPadding: ViberDialogInsets.actions,
        title: Text(copy('routes.endpoint.create.title')),
        content: SizedBox(
          key: const Key('endpoint-editor-frame'),
          width: ViberMetrics.dialogCompactWidth,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CompactLabeledControl(
                    label: copy('routes.endpoint.name'),
                    child: TextFormField(
                      key: const Key('endpoint-editor-name'),
                      controller: _name,
                      autofocus: true,
                      maxLength: 256,
                      textAlignVertical: TextAlignVertical.center,
                      decoration: const InputDecoration(counterText: ''),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? copy('routes.validation.required')
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  CompactLabeledControl(
                    label: copy('routes.endpoint.origin'),
                    detail: copy('routes.endpoint.origin.hint'),
                    child: TextFormField(
                      key: const Key('endpoint-editor-origin'),
                      controller: _origin,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.url,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      textAlignVertical: TextAlignVertical.center,
                      decoration: const InputDecoration(
                        hintText: 'https://relay.example.com',
                      ),
                      validator: (value) =>
                          isCanonicalProviderOrigin(value ?? '')
                          ? null
                          : copy('routes.validation.origin'),
                    ),
                  ),
                  if (suggestedOrigin != null) ...[
                    const SizedBox(height: 4),
                    TextButton.icon(
                      key: const Key('endpoint-editor-origin-fix'),
                      onPressed: widget.controller.inventoryMutating
                          ? null
                          : () {
                              _origin.text = suggestedOrigin;
                              _origin.selection = TextSelection.collapsed(
                                offset: suggestedOrigin.length,
                              );
                              if (_submitted) _formKey.currentState?.validate();
                            },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        minimumSize: const Size(0, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.auto_fix_high_outlined, size: 14),
                      label: Text(
                        copy.format('routes.endpoint.origin.fix', {
                          'fixed': suggestedOrigin,
                        }),
                      ),
                    ),
                  ],
                  if (isCleartextProviderOrigin(_origin.text)) ...[
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 14,
                          color: context.viberColors.warning,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            copy('routes.endpoint.cleartext_warning'),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: context.viberColors.warning),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  CompactLabeledControl(
                    label: copy('routes.endpoint.protocol'),
                    child: FormField<Set<String>>(
                      initialValue: const {},
                      validator: (value) => value == null || value.isEmpty
                          ? copy('routes.validation.protocol')
                          : null,
                      builder: (field) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          DecoratedBox(
                            key: const Key('endpoint-editor-protocols'),
                            decoration: BoxDecoration(
                              color: context.viberColors.input,
                              border: Border.all(
                                color: field.hasError
                                    ? context.viberColors.danger
                                    : context.viberColors.divider,
                              ),
                              borderRadius: ViberMetrics.controlRadius,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final (index, protocol)
                                    in upstreamBackendProtocols.indexed) ...[
                                  if (index > 0)
                                    Divider(
                                      height: 1,
                                      color: context.viberColors.dividerSoft,
                                    ),
                                  CompactCheckboxOption(
                                    key: Key(
                                      'endpoint-editor-protocol-$protocol',
                                    ),
                                    value: _backendProtocols.contains(protocol),
                                    label: copy('routes.protocol.$protocol'),
                                    subtitle: copy(
                                      'routes.endpoint.protocol.agent.$protocol',
                                    ),
                                    detail: copy(
                                      'routes.endpoint.protocol.detail.$protocol',
                                    ),
                                    onChanged:
                                        widget.controller.inventoryMutating
                                        ? null
                                        : (selected) {
                                            setState(() {
                                              if (selected) {
                                                _backendProtocols.add(protocol);
                                              } else {
                                                _backendProtocols.remove(
                                                  protocol,
                                                );
                                              }
                                            });
                                            field.didChange(
                                              Set.unmodifiable(
                                                _backendProtocols,
                                              ),
                                            );
                                          },
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            copy('routes.endpoint.protocol.hint'),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: context.viberColors.textMuted,
                                ),
                          ),
                          if (field.errorText case final error?) ...[
                            const SizedBox(height: 5),
                            Text(
                              error,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: context.viberColors.danger),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    copy('routes.endpoint.boundary'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (_submitted &&
                      widget.controller.inventoryError != null) ...[
                    const SizedBox(height: 9),
                    ControlFailureNotice(
                      message: widget.controller.inventoryError!,
                      copy: copy,
                      diagnostic: widget.controller.inventoryErrorDiagnostic,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: widget.controller.inventoryMutating
                ? null
                : () => unawaited(_requestClose()),
            child: Text(copy('common.cancel')),
          ),
          FilledButton(
            key: const Key('endpoint-editor-save'),
            onPressed: widget.controller.inventoryMutating ? null : _submit,
            child: widget.controller.inventoryMutating
                ? const SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  )
                : Text(copy('routes.endpoint.create.action')),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitted = true);
    final created = await widget.controller.createUpstreamEndpoint(
      displayName: _name.text,
      origin: _origin.text,
      backendProtocols: upstreamBackendProtocols
          .where(_backendProtocols.contains)
          .toList(growable: false),
    );
    if (!mounted) return;
    if (created != null) {
      _allowClose = true;
      Navigator.pop(context);
    } else {
      setState(() {});
    }
  }
}
