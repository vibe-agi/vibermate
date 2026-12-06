import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/api/control_models.dart';
import '../../core/api/provider_origin.dart';
import '../../core/design/agent_identity.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'account_header_policy_editor.dart';
import 'codex_oauth_login_panel.dart';
import 'deletion_dialog.dart';
import 'workbench_controller.dart';
import 'control_failure_notice.dart';

Future<ProviderAccount?> showProviderAccountEditor(
  BuildContext context, {
  required WorkbenchController controller,
  required AppCopy copy,
  UpstreamEndpoint? endpoint,
  ProviderAccount? account,
  bool initialExpandHeaders = false,
}) => showDialog<ProviderAccount>(
  context: context,
  builder: (_) => _AccountEditorDialog(
    controller: controller,
    endpoint: endpoint,
    account: account,
    copy: copy,
    initialExpandHeaders: initialExpandHeaders,
  ),
);

Future<void> showProviderAccountDeletion(
  BuildContext context, {
  required WorkbenchController controller,
  required AppCopy copy,
  required ProviderAccount account,
}) {
  var lastReferences = const <ProviderAccountReference>[];
  return showDialog<DeletionOutcome>(
    context: context,
    builder: (_) => DeletionConfirmation(
      copy: copy,
      title: copy.format('routes.account.delete.title', {
        'name': account.displayName,
      }),
      refusedTitle: copy.format('deletion.in_use_title', {
        'name': account.displayName,
      }),
      subject: account.displayName,
      consequence: copy('routes.account.delete.detail'),
      confirmLabel: copy('routes.account.delete.action'),
      technicalDetails:
          '${account.id} · ${copy.format('routes.credentials.epoch', {'epoch': account.credentialEpoch})}',
      holderLabelBuilder: (holder) => holder.label,
      holderActionLabel: (holder) => holder.kind == 'environment_route'
          ? copy('deletion.open_environment')
          : null,
      onHolderAction: (dialogContext, holder) {
        Navigator.of(dialogContext).pop();
        controller.selectEnvironment(holder.id);
        controller.selectSection(WorkbenchSection.environments);
      },
      refusedTechnicalDetails: (_) {
        if (lastReferences.isEmpty) return null;
        return lastReferences
            .map(
              (ref) => copy.format('routes.account.delete.reference_detail', {
                'environment': ref.environmentName,
                'revision': ref.environmentRevision,
                'route': ref.routeId,
              }),
            )
            .join('\n');
      },
      onConfirm: () async {
        final result = await controller.deleteProviderAccount(account);
        if (result == null) {
          throw controller.inventoryFailure;
        }
        lastReferences = result.references;
        final seenEnvironments = <String>{};
        final holders = <DeletionHolder>[];
        for (final reference in result.references) {
          if (seenEnvironments.add(reference.environmentId)) {
            holders.add(
              DeletionHolder(
                kind: 'environment_route',
                id: reference.environmentId,
                label: copy.format('routes.account.delete.reference', {
                  'environment': reference.environmentName,
                }),
                detail: copy.format('routes.account.delete.reference_detail', {
                  'environment': reference.environmentName,
                  'revision': reference.environmentRevision,
                  'route': reference.routeId,
                }),
              ),
            );
          }
        }
        final extraHolders = result.referenceCount > result.references.length
            ? result.referenceCount - result.references.length
            : 0;
        return DeletionOutcome(
          deleted: result.deleted,
          holderCount: holders.length + extraHolders,
          holders: holders,
          released: null,
        );
      },
    ),
  );
}

Future<void> showProviderAccountReauthorization(
  BuildContext context, {
  required WorkbenchController controller,
  required AppCopy copy,
  required ProviderAccount account,
}) => showDialog<void>(
  context: context,
  builder: (_) => _AccountReauthorizationDialog(
    controller: controller,
    copy: copy,
    account: account,
  ),
);

final class _AccountReauthorizationDialog extends StatefulWidget {
  const _AccountReauthorizationDialog({
    required this.controller,
    required this.copy,
    required this.account,
  });
  final WorkbenchController controller;
  final AppCopy copy;
  final ProviderAccount account;
  @override
  State<_AccountReauthorizationDialog> createState() =>
      _AccountReauthorizationDialogState();
}

final class _AccountReauthorizationDialogState
    extends State<_AccountReauthorizationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _secret = TextEditingController();
  late final AccountHeaderPolicyDraft _headers;
  bool _importInstead = false;
  bool _loginActive = false;
  bool _revealCodexAuthJSON = false;
  bool _fileLoading = false;
  bool _submitted = false;
  bool _headerInvalid = false;
  String? _fileError;

  bool get _busy => widget.controller.inventoryMutating || _fileLoading;

  @override
  void initState() {
    super.initState();
    _headers = AccountHeaderPolicyDraft(
      existingSetHeaderNames: widget.account.setHeaderNames,
      initialDeleteHeaderNames: widget.account.deleteHeaderNames,
    );
  }

  @override
  void dispose() {
    _secret.clear();
    _secret.dispose();
    _headers.clearSensitiveValues();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final hasExistingHeaders =
        widget.account.setHeaderNames.isNotEmpty ||
        widget.account.deleteHeaderNames.isNotEmpty;
    return AlertDialog(
      alignment: Alignment.topCenter,
      constraints: const BoxConstraints(
        maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
      ),
      insetPadding: const EdgeInsets.fromLTRB(
        ViberSpacing.lg,
        56,
        ViberSpacing.lg,
        ViberSpacing.lg,
      ),
      titlePadding: ViberDialogInsets.title,
      contentPadding: ViberDialogInsets.content,
      actionsPadding: ViberDialogInsets.actions,
      title: Text(copy('provider_accounts.oauth.replace')),
      content: SizedBox(
        width: ViberMetrics.dialogStandardWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.account.displayName,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              _CodexOAuthIdentityCard(
                account: widget.account.codexOAuth,
                copy: copy,
              ),
              const SizedBox(height: 12),
              if (!_importInstead) ...[
                if (widget.account.credentialEpoch <= 0)
                  InlineNotice(
                    message: copy('provider_accounts.oauth.enable_first'),
                  )
                else
                  CodexOAuthLoginPanel.reauthorize(
                    controller: widget.controller,
                    account: widget.account,
                    copy: copy,
                    onActiveChanged: (active) =>
                        setState(() => _loginActive = active),
                    onCompleted: () => Navigator.pop(context),
                    onOpenNetworkExits: () {
                      Navigator.pop(context);
                      widget.controller.selectSection(
                        WorkbenchSection.networkExits,
                      );
                    },
                  ),
                if (!_loginActive) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    key: const Key('account-reauth-import-instead'),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _importInstead = true;
                            _submitted = false;
                            _headerInvalid = false;
                          }),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      minimumSize: const Size(0, 26),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(copy('provider_accounts.oauth.import_instead')),
                  ),
                ],
              ] else ...[
                Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InlineNotice(
                        key: const Key('account-editor-codex-ownership'),
                        message: copy('routes.account.codex_ownership'),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('account-editor-load-auth-json'),
                            onPressed: _busy ? null : _loadCodexAuthJSON,
                            icon: const Icon(Icons.upload_file, size: 16),
                            label: Text(
                              copy('provider_accounts.import.choose_file'),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('account-editor-paste-auth-json'),
                            onPressed: _busy ? null : _pasteCodexAuthJSON,
                            icon: const Icon(Icons.content_paste, size: 16),
                            label: Text(copy('routes.account.paste')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_fileError case final error?)
                        InlineNotice(message: copy(error), error: true),
                      CompactLabeledControl(
                        label: copy('routes.account.codex_auth_json'),
                        detail: copy('routes.account.codex_auth_json_hint'),
                        child: TextFormField(
                          key: const Key('account-editor-codex-auth-json'),
                          controller: _secret,
                          autofocus: true,
                          obscureText: !_revealCodexAuthJSON,
                          obscuringCharacter: '•',
                          minLines: _revealCodexAuthJSON ? 5 : 1,
                          maxLines: _revealCodexAuthJSON ? 9 : 1,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: monoStyle,
                          decoration: InputDecoration(
                            alignLabelWithHint: true,
                            suffixIcon: IconButton(
                              tooltip: copy(
                                _revealCodexAuthJSON
                                    ? 'common.hide_secret'
                                    : 'common.show_secret',
                              ),
                              onPressed: () => setState(
                                () => _revealCodexAuthJSON =
                                    !_revealCodexAuthJSON,
                              ),
                              icon: Icon(
                                _revealCodexAuthJSON
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                          validator: (raw) =>
                              _validateCodexAuthJsonValue(raw, copy),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        copy('routes.account.secret_boundary'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      CompactDisclosure(
                        toggleKey: const Key('account-reauth-headers-toggle'),
                        label: copy('provider_accounts.headers.advanced'),
                        initiallyExpanded: hasExistingHeaders,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: AccountHeaderPolicyEditor(
                            accountKind: widget.account.kind,
                            draft: _headers,
                            copy: copy,
                            enabled: !widget.controller.inventoryMutating,
                          ),
                        ),
                      ),
                      if (_headerInvalid) ...[
                        const SizedBox(height: 9),
                        InlineNotice(
                          message: copy('routes.account.headers.validation'),
                          error: true,
                        ),
                      ],
                      if (_submitted &&
                          widget.controller.inventoryError != null) ...[
                        const SizedBox(height: 9),
                        ControlFailureNotice(
                          message: widget.controller.inventoryError!,
                          copy: copy,
                          diagnostic:
                              widget.controller.inventoryErrorDiagnostic,
                        ),
                      ],
                      const SizedBox(height: 8),
                      TextButton(
                        key: const Key('account-reauth-signin-instead'),
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _importInstead = false;
                                _secret.clear();
                                _fileError = null;
                              }),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          minimumSize: const Size(0, 26),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          copy('provider_accounts.oauth.sign_in_instead'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(copy(_loginActive ? 'common.close' : 'common.cancel')),
        ),
        if (_importInstead)
          FilledButton(
            key: const Key('account-editor-save'),
            onPressed: _busy ? null : _submitImport,
            child: widget.controller.inventoryMutating
                ? const SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  )
                : Text(copy('routes.account.replace.action')),
          ),
      ],
    );
  }

  Future<void> _loadCodexAuthJSON() async {
    setState(() {
      _fileLoading = true;
      _fileError = null;
    });
    try {
      final text = await _pickAndDecodeCodexAuthJson(widget.copy);
      if (text != null && mounted) {
        setState(() {
          _secret.text = text;
          _revealCodexAuthJSON = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _fileError = 'provider_accounts.import.failed');
      }
    } finally {
      if (mounted) setState(() => _fileLoading = false);
    }
  }

  Future<void> _pasteCodexAuthJSON() async {
    final value = await Clipboard.getData('text/plain');
    if (!mounted || value?.text == null) return;
    setState(() => _secret.text = value!.text!);
  }

  Future<void> _submitImport() async {
    if (!_formKey.currentState!.validate()) return;
    late final ProviderAccountHeaderPolicy headerPolicy;
    try {
      headerPolicy = _headers.build(accountKind: widget.account.kind);
    } on ControlContractException {
      setState(() => _headerInvalid = true);
      return;
    }
    setState(() => _submitted = true);
    final secret = _secret.text;
    final result = await widget.controller.replaceProviderAccountCredential(
      account: widget.account,
      secret: '',
      codexAuthJson: secret,
      headerPolicy: headerPolicy,
    );
    _secret.clear();
    _headers.clearSensitiveValues();
    if (!mounted) return;
    if (result != null) {
      Navigator.pop(context);
    } else {
      setState(() {});
    }
  }
}

final class ProviderAccountRow extends StatelessWidget {
  const ProviderAccountRow({
    super.key,
    required this.account,
    required this.compact,
    required this.copy,
    required this.busy,
    required this.onReplace,
    required this.onDelete,
    this.onSignInAgain,
    this.onRenewNow,
    this.onRetryUnavailable,
    this.onEditNote,
    this.onAutomaticRefreshChanged,
    this.quota,
    this.service,
    this.showServiceColumn = true,
    this.secondaryLine,
    this.usageLine,
    this.onToggleDetails,
    this.detailsExpanded = false,
    this.highlighted = false,
  });

  final ProviderAccount account;
  final bool compact;
  final AppCopy copy;
  final bool busy;
  final VoidCallback onReplace;
  final VoidCallback onDelete;
  final VoidCallback? onSignInAgain;
  final VoidCallback? onRenewNow;
  final VoidCallback? onRetryUnavailable;
  final VoidCallback? onEditNote;
  final ValueChanged<bool>? onAutomaticRefreshChanged;
  final Widget? quota;
  final Widget? service;
  final bool showServiceColumn;
  final Widget? secondaryLine;
  final Widget? usageLine;
  final VoidCallback? onToggleDetails;
  final bool detailsExpanded;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final oauth = account.codexOAuth;
    final isOAuth = account.kind == 'codex_oauth';
    final credentialLabel = isOAuth && oauth != null
        ? (!account.usable
              ? copy('routes.account.oauth_state.reconnect_required')
              : copy('routes.account.oauth_state.${oauth.state}'))
        : account.usable
        ? copy('routes.credentials.ready')
        : account.credentialState == 'credential_missing'
        ? copy('routes.credentials.missing')
        : copy('routes.credentials.unavailable');
    final credentialColor =
        (isOAuth && (oauth?.state == 'reconnect_required' || !account.usable))
        ? colors.danger
        : isOAuth && oauth?.state == 'refresh_due'
        ? colors.warning
        : account.usable
        ? colors.verified
        : colors.danger;
    final kindLabel = copy.localized('routes.account.kind', account.kind);
    final accountIdentity =
        oauth?.email ??
        account.tokenInfo?.email ??
        oauth?.chatgptAccountId ??
        account.tokenInfo?.chatgptAccountId;
    final plan = oauth?.planType ?? account.tokenInfo?.planType;
    final showIdentity =
        accountIdentity != null && accountIdentity != account.displayName;
    Widget? stateAction;
    if (isOAuth) {
      if (!account.usable || oauth?.state == 'reconnect_required') {
        if (onSignInAgain != null) {
          stateAction = TextButton(
            key: Key('account-sign-in-again-${account.id}'),
            onPressed: busy ? null : onSignInAgain,
            style: TextButton.styleFrom(
              foregroundColor: colors.danger,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              minimumSize: const Size(0, 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            child: Text(copy('provider_accounts.oauth.sign_in_again')),
          );
        }
      } else if (oauth?.state == 'refresh_due' &&
          !account.automaticRefresh &&
          onRenewNow != null) {
        stateAction = TextButton(
          key: Key('account-renew-now-${account.id}'),
          onPressed: busy ? null : onRenewNow,
          style: TextButton.styleFrom(
            foregroundColor: colors.warning,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            minimumSize: const Size(0, 24),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          child: Text(copy('provider_accounts.oauth.renew_now')),
        );
      }
    } else if (!account.usable) {
      if (account.credentialState == 'credential_missing') {
        stateAction = TextButton(
          key: Key('account-replace-missing-${account.id}'),
          onPressed: busy ? null : onReplace,
          style: TextButton.styleFrom(
            foregroundColor: colors.danger,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            minimumSize: const Size(0, 24),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          child: Text(copy('routes.credentials.missing_action')),
        );
      } else if (onRetryUnavailable != null) {
        stateAction = Tooltip(
          message: copy('routes.credentials.unavailable_hint'),
          child: TextButton(
            key: Key('account-retry-unavailable-${account.id}'),
            onPressed: busy ? null : onRetryUnavailable,
            style: TextButton.styleFrom(
              foregroundColor: colors.warning,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              minimumSize: const Size(0, 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            child: Text(copy('routes.credentials.unavailable_action')),
          ),
        );
      }
    }
    final healthStatus = Wrap(
      spacing: 6,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message: credentialLabel,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 6, color: credentialColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  credentialLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: credentialColor),
                ),
              ),
            ],
          ),
        ),
        ?stateAction,
      ],
    );
    final table = !compact && quota != null;
    final status = account.supportsAutomaticRefresh
        ? Row(
            mainAxisSize: table ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: table
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              if (!table)
                Flexible(
                  fit: FlexFit.loose,
                  child: Text(
                    copy('provider_accounts.automatic_refresh'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              SizedBox(
                key: Key('account-automatic-refresh-hit-${account.id}'),
                width: 56,
                height: compact ? 44 : 32,
                child: Tooltip(
                  message: copy('provider_accounts.automatic_refresh.detail'),
                  excludeFromSemantics: true,
                  child: Semantics(
                    container: true,
                    label:
                        '${copy('provider_accounts.automatic_refresh')}: ${account.displayName}',
                    child: CompactSwitch(
                      switchKey: Key('account-automatic-refresh-${account.id}'),
                      value: account.automaticRefresh,
                      onChanged: busy ? null : onAutomaticRefreshChanged,
                    ),
                  ),
                ),
              ),
            ],
          )
        : table
        ? Center(
            child: Tooltip(
              message: copy('provider_accounts.automatic_refresh.unsupported'),
              child: Text(
                '—',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.textFaint),
              ),
            ),
          )
        : const SizedBox.shrink();
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: Key('account-update-${account.id}'),
          onPressed: busy ? null : onReplace,
          tooltip: copy(
            isOAuth
                ? 'provider_accounts.oauth.replace'
                : 'routes.update_credential',
          ),
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          padding: const EdgeInsets.all(4),
          icon: const Icon(Icons.key_outlined, size: 16),
        ),
        IconButton(
          key: Key('account-delete-${account.id}'),
          onPressed: busy ? null : onDelete,
          tooltip: copy('routes.delete_account'),
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          padding: const EdgeInsets.all(4),
          icon: const Icon(Icons.delete_outline, size: 16),
          style: quietDeleteIconButtonStyle(context),
        ),
        if (onToggleDetails != null)
          IconButton(
            key: Key('provider-account-details-toggle-${account.id}'),
            onPressed: onToggleDetails,
            tooltip: copy(
              detailsExpanded
                  ? 'provider_accounts.details.hide'
                  : 'provider_accounts.details.show',
            ),
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: const EdgeInsets.all(4),
            icon: Icon(
              detailsExpanded ? Icons.expand_less : Icons.expand_more,
              size: 18,
            ),
          ),
      ],
    );
    final identityBlock = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              key: Key('account-kind-${account.id}'),
              message: kindLabel,
              child: Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: credentialColor.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: isOAuth
                    ? SvgPicture.asset(
                        AgentIdentity.codex.assetPath,
                        width: 20,
                        height: 20,
                        excludeFromSemantics: true,
                      )
                    : Icon(
                        account.kind == 'anthropic_api_key'
                            ? Icons.api_outlined
                            : Icons.key_outlined,
                        size: 16,
                        color: credentialColor,
                      ),
              ),
            ),
            if (plan != null && plan.isNotEmpty) ...[
              const SizedBox(height: 4),
              Tooltip(
                message:
                    '${copy('provider_accounts.token.plan')}: ${_planName(plan)}',
                child: Container(
                  key: Key('account-plan-${account.id}'),
                  constraints: const BoxConstraints(minWidth: 30, maxWidth: 54),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: colors.panelRaised,
                    borderRadius: ViberMetrics.controlRadius,
                  ),
                  child: Text(
                    _planName(plan),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colors.textMuted,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Tooltip(
            message: account.id,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        account.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (onEditNote != null) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        key: Key('account-note-${account.id}'),
                        onPressed: busy ? null : onEditNote,
                        tooltip: copy(
                          account.note.isEmpty
                              ? 'provider_accounts.note.add'
                              : 'provider_accounts.note.edit',
                        ),
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.edit_note_outlined, size: 16),
                      ),
                    ],
                  ],
                ),
                if (showIdentity) ...[
                  const SizedBox(height: 2),
                  Tooltip(
                    message: accountIdentity,
                    child: Text(
                      accountIdentity,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
                    ),
                  ),
                ],
                if (secondaryLine != null) ...[
                  const SizedBox(height: 2),
                  secondaryLine!,
                ],
                if (account.note.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    account.note,
                    key: Key('account-note-text-${account.id}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: colors.textFaint),
                  ),
                ],
                const SizedBox(height: 3),
                healthStatus,
                if (usageLine != null) ...[
                  const SizedBox(height: 2),
                  usageLine!,
                ],
              ],
            ),
          ),
        ),
      ],
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      color: highlighted ? colors.selection : Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (table) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(flex: 32, child: identityBlock),
                const SizedBox(width: 14),
                SizedBox(width: 120, child: status),
                const SizedBox(width: 14),
                Expanded(flex: 42, child: quota!),
                if (showServiceColumn) ...[
                  const SizedBox(width: 14),
                  SizedBox(width: 150, child: service),
                ],
                const SizedBox(width: 8),
                SizedBox(
                  width: 100,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: actions,
                  ),
                ),
              ],
            );
          }
          if (compact || constraints.maxWidth < 680) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                identityBlock,
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(left: 40),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [status, actions],
                  ),
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: identityBlock),
              const SizedBox(width: 12),
              status,
              const SizedBox(width: 4),
              actions,
            ],
          );
        },
      ),
    );
  }
}

String _planName(String plan) =>
    '${plan[0].toUpperCase()}${plan.substring(1).toLowerCase()}';

final class _AccountEditorDialog extends StatefulWidget {
  const _AccountEditorDialog({
    required this.controller,
    required this.endpoint,
    required this.account,
    required this.copy,
    this.initialExpandHeaders = false,
  });

  final WorkbenchController controller;
  final UpstreamEndpoint? endpoint;
  final ProviderAccount? account;
  final AppCopy copy;
  final bool initialExpandHeaders;

  @override
  State<_AccountEditorDialog> createState() => _AccountEditorDialogState();
}

enum _AccountEntryMethod { oauth, manual, importFile }

final class _AccountEditorDialogState extends State<_AccountEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _scrollController = ScrollController();
  final _headersSectionKey = GlobalKey();
  late final TextEditingController _name;
  final _secret = TextEditingController();
  late String _kind;
  late UpstreamEndpoint _endpoint;
  late final AccountHeaderPolicyDraft _headers;
  bool _linkOnCreate = true;
  bool _headersDirty = false;
  bool _submitted = false;
  bool _headerInvalid = false;
  bool _revealCodexAuthJSON = false;
  late _AccountEntryMethod _method;
  bool _loginActive = false;
  bool _fileLoading = false;
  bool _allowClose = false;
  String? _fileError;

  bool get _replacing => widget.account != null;
  bool get _codexOAuth => _kind == 'codex_oauth';
  bool _supportsMethod(UpstreamEndpoint endpoint, _AccountEntryMethod method) =>
      endpoint.state == 'active' &&
      (method == _AccountEntryMethod.manual
          ? endpoint.accountKinds.any((kind) => kind != 'codex_oauth')
          : isChatGPTCodexOrigin(endpoint.origin) &&
                endpoint.accountKinds.contains('codex_oauth'));
  Iterable<UpstreamEndpoint> get _availableEndpoints => widget
      .controller
      .data!
      .endpoints
      .where((endpoint) => _supportsMethod(endpoint, _method));
  bool get _supportsOAuth =>
      _supportsMethod(_endpoint, _AccountEntryMethod.oauth);
  bool get _browserLogin => !_replacing && _method == _AccountEntryMethod.oauth;
  bool get _busy => widget.controller.inventoryMutating || _fileLoading;
  bool get _showChatGPTBearerHint =>
      !_codexOAuth &&
      _kind == 'bearer_token' &&
      isChatGPTCodexOrigin(_endpoint.origin);
  bool get _hasExistingHeaders =>
      (widget.account?.setHeaderNames.isNotEmpty ?? false) ||
      (widget.account?.deleteHeaderNames.isNotEmpty ?? false);
  bool get _headersAutoOpen =>
      widget.initialExpandHeaders ||
      _hasExistingHeaders ||
      _showChatGPTBearerHint;
  bool get _dirty {
    if (_loginActive) return true;
    if (_secret.text.isNotEmpty || _headersDirty) return true;
    if (!_replacing && _name.text.trim().isNotEmpty) return true;
    return false;
  }

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.account?.displayName ?? '');
    _name.addListener(_fieldChanged);
    _secret.addListener(_fieldChanged);
    final endpoints = widget.controller.data!.endpoints;
    if (widget.account != null) {
      _endpoint = endpoints.firstWhere(
        (endpoint) =>
            endpoint.origin.toString() == widget.account!.credentialOrigin,
        orElse: () => endpoints.first,
      );
    } else if (widget.endpoint != null) {
      _endpoint = widget.endpoint!;
    } else {
      // Do not read selectedEndpointId; prefer ChatGPT Codex when active and
      // eligible so opening Add account from the header lands on sign-in.
      _endpoint =
          endpoints
              .where(
                (endpoint) =>
                    endpoint.id == 'target.codex.official' &&
                    _supportsMethod(endpoint, _AccountEntryMethod.oauth),
              )
              .firstOrNull ??
          endpoints
              .where(
                (endpoint) =>
                    _supportsMethod(endpoint, _AccountEntryMethod.oauth),
              )
              .firstOrNull ??
          endpoints.where((e) => e.state == 'active').firstOrNull ??
          endpoints.first;
    }
    _kind = widget.account?.kind ?? _endpoint.accountKinds.first;
    _method = _replacing
        ? (_codexOAuth
              ? _AccountEntryMethod.importFile
              : _AccountEntryMethod.manual)
        : (_supportsOAuth
              ? _AccountEntryMethod.oauth
              : _AccountEntryMethod.manual);
    if (!_replacing) {
      if (!_supportsMethod(_endpoint, _method)) {
        _endpoint = _availableEndpoints.firstOrNull ?? _endpoint;
      }
      _kind = _method == _AccountEntryMethod.manual
          ? _endpoint.accountKinds.firstWhere(
              (kind) => kind != 'codex_oauth',
              orElse: () => _endpoint.accountKinds.first,
            )
          : 'codex_oauth';
    }
    _headers = AccountHeaderPolicyDraft(
      existingSetHeaderNames: widget.account?.setHeaderNames ?? const [],
      initialDeleteHeaderNames: widget.account?.deleteHeaderNames ?? const [],
    );
    if (widget.initialExpandHeaders) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _headersSectionKey.currentContext;
        if (ctx != null && mounted) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 220),
          );
        }
      });
    }
  }

  void _fieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _name.removeListener(_fieldChanged);
    _secret.removeListener(_fieldChanged);
    _scrollController.dispose();
    _secret.clear();
    _secret.dispose();
    _name.dispose();
    _headers.clearSensitiveValues();
    super.dispose();
  }

  Future<void> _requestClose() async {
    if (_busy) return;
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
      title: widget.copy('provider_accounts.discard.account'),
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
    final availableEndpoints = _availableEndpoints.toList();
    final serviceAvailable = availableEndpoints.any(
      (endpoint) => endpoint.id == _endpoint.id,
    );
    return PopScope<ProviderAccount?>(
      canPop: _allowClose || !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestClose());
      },
      child: AlertDialog(
        alignment: Alignment.topCenter,
        constraints: const BoxConstraints(
          maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
        ),
        insetPadding: const EdgeInsets.fromLTRB(
          ViberSpacing.lg,
          56,
          ViberSpacing.lg,
          ViberSpacing.lg,
        ),
        titlePadding: ViberDialogInsets.title,
        contentPadding: ViberDialogInsets.content,
        actionsPadding: ViberDialogInsets.actions,
        title: Text(
          _replacing
              ? copy.format('routes.account.replace.title', {
                  'name': widget.account!.displayName,
                })
              : copy('routes.account.create.title'),
        ),
        content: SizedBox(
          key: const Key('account-editor-frame'),
          width: ViberMetrics.dialogStandardWidth,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              controller: _scrollController,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!_replacing) ...[
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final compactTabs = constraints.maxWidth < 360;
                        return SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<_AccountEntryMethod>(
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(
                                value: _AccountEntryMethod.oauth,
                                label: Text(
                                  copy('provider_accounts.entry.oauth'),
                                  key: const Key('account-entry-oauth'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ButtonSegment(
                                value: _AccountEntryMethod.manual,
                                label: Text(
                                  copy(
                                    compactTabs
                                        ? 'provider_accounts.entry.manual_short'
                                        : 'provider_accounts.entry.manual',
                                  ),
                                  key: const Key('account-entry-manual'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ButtonSegment(
                                value: _AccountEntryMethod.importFile,
                                label: Text(
                                  copy(
                                    compactTabs
                                        ? 'provider_accounts.entry.import_short'
                                        : 'provider_accounts.entry.import',
                                  ),
                                  key: const Key('account-entry-import'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                            selected: {_method},
                            onSelectionChanged: _busy || _loginActive
                                ? null
                                : (value) => _changeMethod(value.single),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (!_replacing) ...[
                    CompactLabeledControl(
                      label: copy('provider_accounts.service'),
                      detail: copy('provider_accounts.service.detail'),
                      child: CompactSelectField<String>(
                        key: const Key('account-editor-service'),
                        initialValue: serviceAvailable ? _endpoint.id : null,
                        isExpanded: true,
                        items: [
                          for (final endpoint in availableEndpoints)
                            DropdownMenuItem(
                              value: endpoint.id,
                              child: Text(endpoint.displayName),
                            ),
                        ],
                        onChanged:
                            _busy || _loginActive || availableEndpoints.isEmpty
                            ? null
                            : (value) => setState(() {
                                _endpoint = widget.controller.data!.endpoints
                                    .firstWhere(
                                      (endpoint) => endpoint.id == value,
                                    );
                                _kind = _method == _AccountEntryMethod.manual
                                    ? _endpoint.accountKinds.firstWhere(
                                        (kind) => kind != 'codex_oauth',
                                      )
                                    : 'codex_oauth';
                                _secret.clear();
                                _headerInvalid = false;
                              }),
                      ),
                    ),
                    if (serviceAvailable) ...[
                      const SizedBox(height: 4),
                      CompactCheckboxField(
                        key: const Key('account-editor-link-on-create'),
                        value: _linkOnCreate,
                        label: copy('provider_accounts.link_on_create'),
                        description: copy.format(
                          'provider_accounts.link_on_create.detail',
                          {'service': _endpoint.displayName},
                        ),
                        onChanged: _busy || _loginActive
                            ? null
                            : (value) => setState(() => _linkOnCreate = value),
                      ),
                    ],
                  ] else
                    _AuthorityLine(
                      icon: Icons.hub_outlined,
                      label: copy(
                        'routes.account.kind.${widget.account!.kind}',
                      ),
                      detail: widget.account!.credentialOrigin,
                    ),
                  const SizedBox(height: 8),
                  if (!_replacing) ...[
                    if (_method == _AccountEntryMethod.manual) ...[
                      CompactLabeledControl(
                        label: copy('routes.account.kind'),
                        child: CompactSelectField<String>(
                          key: const Key('account-editor-kind'),
                          initialValue: _kind,
                          isExpanded: true,
                          items: [
                            for (final kind in _endpoint.accountKinds)
                              if (kind != 'codex_oauth')
                                DropdownMenuItem(
                                  value: kind,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          copy('routes.account.kind.$kind'),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        copy('routes.account.transport.$kind'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color:
                                                  context.viberColors.textFaint,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                          selectedItemBuilder: (context, selected) => Text(
                            copy(
                              'routes.account.kind.${selected.value ?? _kind}',
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: (value) => setState(() {
                            _kind = value!;
                            _secret.clear();
                            _headerInvalid = false;
                          }),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        copy('routes.account.kind_hint.$_kind'),
                        key: const Key('account-editor-kind-hint'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    CompactLabeledControl(
                      label: copy(
                        _browserLogin
                            ? 'provider_accounts.oauth.name'
                            : 'routes.account.name',
                      ),
                      child: TextFormField(
                        key: const Key('account-editor-name'),
                        controller: _name,
                        enabled: !_loginActive,
                        maxLength: 256,
                        textAlignVertical: TextAlignVertical.center,
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: copy('routes.account.name.placeholder'),
                        ),
                        validator: (value) =>
                            !_browserLogin &&
                                (value == null || value.trim().isEmpty)
                            ? copy('routes.validation.required')
                            : null,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (!_replacing &&
                      _method != _AccountEntryMethod.manual &&
                      !_supportsOAuth)
                    InlineNotice(
                      key: const Key('account-editor-oauth-unavailable'),
                      message: copy('provider_accounts.oauth.unsupported'),
                    ),
                  if (_browserLogin && _supportsOAuth)
                    CodexOAuthLoginPanel(
                      controller: widget.controller,
                      endpoint: _endpoint,
                      displayName: () => _name.text,
                      linkToService: () => _linkOnCreate,
                      copy: copy,
                      onActiveChanged: (active) =>
                          setState(() => _loginActive = active),
                      onCreatedAccount: (created) {
                        _allowClose = true;
                        Navigator.pop(context, created);
                      },
                      onCompleted: () {
                        _allowClose = true;
                        Navigator.pop(context);
                      },
                      onOpenNetworkExits: () {
                        _allowClose = true;
                        Navigator.pop(context);
                        widget.controller.selectSection(
                          WorkbenchSection.networkExits,
                        );
                      },
                    ),
                  if (!_browserLogin) ...[
                    if (_replacing && _codexOAuth) ...[
                      _CodexOAuthIdentityCard(
                        account: widget.account!.codexOAuth,
                        copy: copy,
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_codexOAuth) ...[
                      InlineNotice(
                        key: const Key('account-editor-codex-ownership'),
                        message: copy('routes.account.codex_ownership'),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('account-editor-load-auth-json'),
                            onPressed: _busy ? null : _loadCodexAuthJSON,
                            icon: const Icon(Icons.upload_file, size: 16),
                            label: Text(
                              copy('provider_accounts.import.choose_file'),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('account-editor-paste-auth-json'),
                            onPressed: _busy ? null : _pasteCodexAuthJSON,
                            icon: const Icon(Icons.content_paste, size: 16),
                            label: Text(copy('routes.account.paste')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_fileError case final error?)
                        InlineNotice(message: copy(error), error: true),
                      CompactLabeledControl(
                        label: copy('routes.account.codex_auth_json'),
                        detail: copy('routes.account.codex_auth_json_hint'),
                        child: TextFormField(
                          key: const Key('account-editor-codex-auth-json'),
                          controller: _secret,
                          autofocus: _replacing,
                          obscureText: !_revealCodexAuthJSON,
                          obscuringCharacter: '•',
                          minLines: _revealCodexAuthJSON ? 5 : 1,
                          maxLines: _revealCodexAuthJSON ? 9 : 1,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: monoStyle,
                          decoration: InputDecoration(
                            alignLabelWithHint: true,
                            suffixIcon: IconButton(
                              tooltip: copy(
                                _revealCodexAuthJSON
                                    ? 'common.hide_secret'
                                    : 'common.show_secret',
                              ),
                              onPressed: () => setState(
                                () => _revealCodexAuthJSON =
                                    !_revealCodexAuthJSON,
                              ),
                              icon: Icon(
                                _revealCodexAuthJSON
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                          validator: _validateCodexAuthJSON,
                        ),
                      ),
                    ] else
                      CompactLabeledControl(
                        label: copy(
                          _kind == 'bearer_token'
                              ? 'routes.account.bearer_token'
                              : 'routes.account.api_key',
                        ),
                        child: TextFormField(
                          key: const Key('account-editor-secret'),
                          controller: _secret,
                          autofocus: _replacing && !widget.initialExpandHeaders,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          textAlignVertical: TextAlignVertical.center,
                          decoration: const InputDecoration(),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return copy(
                                _kind == 'bearer_token'
                                    ? 'routes.validation.bearer_required'
                                    : 'routes.validation.api_key_required',
                              );
                            }
                            return value.contains(RegExp(r'[\u0000\r\n]'))
                                ? copy('routes.validation.secret')
                                : null;
                          },
                        ),
                      ),
                    const SizedBox(height: 10),
                    if (_showChatGPTBearerHint) ...[
                      Text(
                        copy('routes.account.chatgpt_hint'),
                        key: const Key('account-editor-chatgpt-hint'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      copy('routes.account.secret_boundary'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    const Divider(height: 1),
                    const SizedBox(height: 6),
                    KeyedSubtree(
                      key: _headersSectionKey,
                      child: CompactDisclosure(
                        key: ValueKey('headers-disclosure-$_headersAutoOpen'),
                        toggleKey: const Key('account-editor-headers-toggle'),
                        label: copy('provider_accounts.headers.advanced'),
                        initiallyExpanded: _headersAutoOpen,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: AccountHeaderPolicyEditor(
                            accountKind: _kind,
                            draft: _headers,
                            copy: copy,
                            enabled: !widget.controller.inventoryMutating,
                            onChanged: () {
                              if (!_headersDirty) {
                                setState(() => _headersDirty = true);
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_headerInvalid) ...[
                    const SizedBox(height: 9),
                    InlineNotice(
                      message: copy('routes.account.headers.validation'),
                      error: true,
                    ),
                  ],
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
            onPressed: _busy ? null : () => unawaited(_requestClose()),
            child: Text(copy(_loginActive ? 'common.close' : 'common.cancel')),
          ),
          if (!_browserLogin)
            FilledButton(
              key: const Key('account-editor-save'),
              onPressed: _busy || (_codexOAuth && !_supportsOAuth)
                  ? null
                  : _submit,
              child: widget.controller.inventoryMutating
                  ? const SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    )
                  : Text(
                      copy(
                        _replacing
                            ? 'routes.account.replace.action'
                            : 'routes.account.create.action',
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  void _changeMethod(_AccountEntryMethod method) {
    setState(() {
      _method = method;
      if (!_supportsMethod(_endpoint, method)) {
        _endpoint = _availableEndpoints.firstOrNull ?? _endpoint;
      }
      _kind = method == _AccountEntryMethod.manual
          ? _endpoint.accountKinds.firstWhere(
              (kind) => kind != 'codex_oauth',
              orElse: () => _endpoint.accountKinds.first,
            )
          : 'codex_oauth';
      _secret.clear();
      _headers.clearSensitiveValues();
      _fileError = null;
      _headerInvalid = false;
      _submitted = false;
    });
  }

  Future<void> _loadCodexAuthJSON() async {
    setState(() {
      _fileLoading = true;
      _fileError = null;
    });
    try {
      final text = await _pickAndDecodeCodexAuthJson(widget.copy);
      if (text != null && mounted) {
        setState(() {
          _secret.text = text;
          _revealCodexAuthJSON = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _fileError = 'provider_accounts.import.failed');
      }
    } finally {
      if (mounted) setState(() => _fileLoading = false);
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    late final ProviderAccountHeaderPolicy headerPolicy;
    try {
      headerPolicy = _headers.build(accountKind: _kind);
    } on ControlContractException {
      setState(() => _headerInvalid = true);
      return;
    }
    setState(() => _submitted = true);
    final secret = _secret.text;
    final result = _replacing
        ? await widget.controller.replaceProviderAccountCredential(
            account: widget.account!,
            secret: _codexOAuth ? '' : secret,
            codexAuthJson: _codexOAuth ? secret : '',
            headerPolicy: headerPolicy,
          )
        : await widget.controller.createProviderAccount(
            endpoint: _endpoint,
            displayName: _name.text,
            kind: _kind,
            secret: _codexOAuth ? '' : secret,
            codexAuthJson: _codexOAuth ? secret : '',
            headerPolicy: headerPolicy,
            unlinked: !_linkOnCreate,
          );
    _secret.clear();
    _headers.clearSensitiveValues();
    if (!mounted) return;
    if (result != null) {
      _allowClose = true;
      Navigator.pop(context, result);
    } else {
      setState(() {});
    }
  }

  String? _validateCodexAuthJSON(String? raw) =>
      _validateCodexAuthJsonValue(raw, widget.copy);

  Future<void> _pasteCodexAuthJSON() async {
    final value = await Clipboard.getData('text/plain');
    if (!mounted || value?.text == null) return;
    setState(() => _secret.text = value!.text!);
  }
}

Future<String?> _pickAndDecodeCodexAuthJson(AppCopy copy) async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'auth.json',
        extensions: ['json'],
        uniformTypeIdentifiers: ['public.json'],
      ),
    ],
  );
  if (file == null) return null;
  final bytes = BytesBuilder(copy: false);
  try {
    final length = await file.length();
    if (length <= 0 || length > 32 * 1024) {
      throw const FormatException();
    }
    await for (final chunk in file.openRead(0, length)) {
      if (bytes.length + chunk.length > 32 * 1024) {
        throw const FormatException();
      }
      bytes.add(chunk);
    }
    final data = bytes.takeBytes();
    try {
      final text = utf8.decode(data);
      if (_validateCodexAuthJsonValue(text, copy) != null) {
        throw const FormatException();
      }
      return text;
    } finally {
      data.fillRange(0, data.length, 0);
    }
  } finally {
    final remaining = bytes.takeBytes();
    remaining.fillRange(0, remaining.length, 0);
  }
}

String? _validateCodexAuthJsonValue(String? raw, AppCopy copy) {
  if (raw == null || raw.isEmpty || utf8.encode(raw).length > 32 * 1024) {
    return copy('routes.validation.codex_auth_json');
  }
  try {
    final value = jsonDecode(raw);
    if (value is! Map || value['auth_mode'] != 'chatgpt') {
      return copy('routes.validation.codex_auth_json');
    }
    final tokens = value['tokens'];
    final apiKey = value['OPENAI_API_KEY'];
    final lastRefreshValue = value['last_refresh'];
    final lastRefresh = lastRefreshValue is String
        ? DateTime.tryParse(lastRefreshValue)
        : null;
    if (tokens is! Map ||
        tokens['id_token'] is! String ||
        (tokens['id_token'] as String).isEmpty ||
        tokens['access_token'] is! String ||
        (tokens['access_token'] as String).isEmpty ||
        tokens['refresh_token'] is! String ||
        (tokens['refresh_token'] as String).isEmpty ||
        (tokens['account_id'] != null && tokens['account_id'] is! String) ||
        (apiKey != null && apiKey != '') ||
        lastRefresh == null ||
        !lastRefresh.isUtc) {
      return copy('routes.validation.codex_auth_json');
    }
    return null;
  } on FormatException {
    return copy('routes.validation.codex_auth_json');
  }
}

final class _CodexOAuthIdentityCard extends StatelessWidget {
  const _CodexOAuthIdentityCard({required this.account, required this.copy});

  final CodexOAuthAccount? account;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final value = account;
    if (value == null) return const SizedBox.shrink();
    final title = value.email ?? value.chatgptAccountId;
    final state = copy('routes.account.oauth_state.${value.state}');
    return Container(
      key: const Key('account-editor-codex-profile'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised,
        border: Border.all(color: context.viberColors.divider),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.account_circle_outlined,
                size: 18,
                color: context.viberColors.verified,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              InlineStatus(
                label: state,
                color: value.state == 'reconnect_required'
                    ? context.viberColors.danger
                    : context.viberColors.verified,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            copy.format('routes.account.codex_profile', {
              'account': value.chatgptAccountId,
              'plan': value.planType ?? '—',
            }),
            style: monoStyle,
          ),
        ],
      ),
    );
  }
}

final class _AuthorityLine extends StatelessWidget {
  const _AuthorityLine({
    required this.icon,
    required this.label,
    required this.detail,
  });

  final IconData icon;
  final String label;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(icon, size: 15, color: context.viberColors.route),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
