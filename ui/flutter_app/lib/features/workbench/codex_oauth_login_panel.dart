import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/control_api.dart';
import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'egress_profile_editor.dart';
import 'workbench_controller.dart';

final class CodexOAuthLoginPanel extends StatefulWidget {
  const CodexOAuthLoginPanel({
    super.key,
    required this.controller,
    required UpstreamEndpoint this.endpoint,
    required String Function() this.displayName,
    required this.copy,
    required this.onActiveChanged,
    required this.onCompleted,
    this.linkToService,
    this.onCreatedAccount,
    this.onOpenNetworkExits,
  }) : account = null;
  const CodexOAuthLoginPanel.reauthorize({
    super.key,
    required this.controller,
    required ProviderAccount this.account,
    required this.copy,
    required this.onActiveChanged,
    required this.onCompleted,
    this.onOpenNetworkExits,
  }) : endpoint = null,
       displayName = null,
       linkToService = null,
       onCreatedAccount = null;
  final WorkbenchController controller;
  final UpstreamEndpoint? endpoint;
  final String Function()? displayName;
  final bool Function()? linkToService;
  final ProviderAccount? account;
  final AppCopy copy;
  final ValueChanged<bool> onActiveChanged;
  final VoidCallback onCompleted;
  final ValueChanged<ProviderAccount?>? onCreatedAccount;
  final VoidCallback? onOpenNetworkExits;
  @override
  State<CodexOAuthLoginPanel> createState() => _CodexOAuthLoginPanelState();
}

final class _CodexOAuthLoginPanelState extends State<CodexOAuthLoginPanel> {
  final _callback = TextEditingController();
  CodexLogin? _login;
  Timer? _poller;
  bool _busy = false;
  bool _polling = false;
  String? _error;
  ProviderAccount? _currentAccount;
  bool _reloadRequired = false;
  bool _reloadingAccount = false;

  @override
  void initState() {
    super.initState();
    _currentAccount = widget.account;
  }

  String _effectiveExitLabel(AppCopy copy) {
    final accountExit = widget.account?.egressProfile;
    if (accountExit != null) {
      return egressProfileSummary(copy, accountExit);
    }
    final defaultExit = widget.controller.cachedDefaultEgress?.profile;
    if (defaultExit != null) {
      return egressProfileSummary(copy, defaultExit);
    }
    return copy('environment.egress.proxy.direct');
  }

  @override
  void dispose() {
    _poller?.cancel();
    _callback.clear();
    _callback.dispose();
    final login = _login;
    if (login?.active == true) {
      unawaited(
        widget.controller.cancelCodexLogin(login!.id).catchError((Object _) {}),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final login = _login;
    final exitLabel = _effectiveExitLabel(copy);
    final authHost = login != null && login.authorizationUrl.isNotEmpty
        ? (Uri.tryParse(login.authorizationUrl)?.host ?? 'auth.openai.com')
        : 'auth.openai.com';
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final currentExit = _effectiveExitLabel(copy);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy(
                widget.account == null
                    ? 'provider_accounts.oauth.hint'
                    : 'provider_accounts.oauth.reauthorize_hint',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (login?.active != true) ...[
              FilledButton.icon(
                key: const Key('codex-oauth-start'),
                onPressed:
                    _busy ||
                        _reloadingAccount ||
                        (widget.account != null &&
                            (_currentAccount?.credentialEpoch ?? 0) <= 0)
                    ? null
                    : _start,
                icon: const Icon(Icons.login, size: 16),
                label: Text(
                  copy(
                    widget.account == null
                        ? 'provider_accounts.oauth.start'
                        : 'provider_accounts.oauth.sign_in_again',
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                copy.format('provider_accounts.oauth.exit_line', {
                  'exit': currentExit,
                }),
                key: const Key('codex-oauth-exit-line'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
            if (login?.active == true) ...[
              Container(
                key: const Key('codex-oauth-waiting'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: context.viberColors.panelRaised,
                  border: Border.all(color: context.viberColors.dividerSoft),
                  borderRadius: ViberMetrics.controlRadius,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 1.75),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            copy(
                              login!.state == 'exchanging'
                                  ? 'provider_accounts.oauth.exchanging'
                                  : 'provider_accounts.oauth.waiting',
                            ),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      copy.format('provider_accounts.oauth.destination', {
                        'host': authHost,
                      }),
                      key: const Key('codex-oauth-destination'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.viberColors.textMuted,
                      ),
                    ),
                    if (login.authorizationUrl.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('codex-oauth-open'),
                            onPressed: _open,
                            icon: const Icon(Icons.open_in_new, size: 15),
                            label: Text(
                              copy('provider_accounts.oauth.open_again'),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('codex-oauth-copy'),
                            onPressed: () => Clipboard.setData(
                              ClipboardData(text: login.authorizationUrl),
                            ),
                            icon: const Icon(Icons.copy, size: 15),
                            label: Text(copy('provider_accounts.oauth.copy')),
                          ),
                          TextButton(
                            key: const Key('codex-oauth-cancel'),
                            onPressed: _busy || login.state != 'pending'
                                ? null
                                : _cancel,
                            child: Text(copy('provider_accounts.oauth.cancel')),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (login.callbackMode == 'manual')
                _callbackSection(context, login, copy)
              else
                CompactDisclosure(
                  key: const Key('codex-oauth-callback-disclosure'),
                  toggleKey: const Key('codex-oauth-callback-toggle'),
                  label: copy('provider_accounts.oauth.callback_fallback'),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _callbackSection(context, login, copy),
                  ),
                ),
            ],
            if (login?.reason case final reason?) ...[
              const SizedBox(height: 8),
              if (reason == 'login_exchange_failed')
                InlineNotice(
                  key: const Key('codex-oauth-exchange-failed'),
                  message: copy.format(
                    'provider_accounts.oauth.login_exchange_failed',
                    {'exit': currentExit},
                  ),
                  error: true,
                  actionLabel: copy(
                    'provider_accounts.oauth.open_network_exits',
                  ),
                  onAction: () {
                    if (widget.onOpenNetworkExits != null) {
                      widget.onOpenNetworkExits!();
                    } else {
                      Navigator.of(context).maybePop();
                      widget.controller.selectSection(
                        WorkbenchSection.networkExits,
                      );
                    }
                  },
                )
              else
                InlineNotice(
                  message: copy('provider_accounts.oauth.$reason'),
                  error: true,
                ),
            ],
            if (_error case final message?) ...[
              const SizedBox(height: 8),
              InlineNotice(
                message:
                    message == 'provider_accounts.oauth.login_exchange_failed'
                    ? copy.format(message, {'exit': exitLabel})
                    : copy(message),
                error: true,
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _callbackSection(
    BuildContext context,
    CodexLogin login,
    AppCopy copy,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        copy(
          login.callbackMode == 'manual'
              ? 'provider_accounts.oauth.manual_hint'
              : 'provider_accounts.oauth.loopback_hint',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      CompactLabeledControl(
        label: copy('provider_accounts.oauth.callback'),
        child: TextField(
          key: const Key('codex-oauth-callback'),
          controller: _callback,
          enabled: !_busy && login.state == 'pending',
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            hintText: 'http://localhost:1455/auth/callback?code=…&state=…',
          ),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('codex-oauth-submit'),
        onPressed: _busy || login.state != 'pending' ? null : _submitCallback,
        child: Text(copy('provider_accounts.oauth.submit')),
      ),
    ],
  );

  Future<void> _start() async {
    if (_busy ||
        _reloadingAccount ||
        (widget.account != null && _currentAccount == null)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.onActiveChanged(true);
    try {
      if (_reloadRequired && !await _reloadAccount()) {
        if (mounted) widget.onActiveChanged(false);
        return;
      }
      if (!mounted) return;
      if (widget.account != null &&
          (_currentAccount?.credentialEpoch ?? 0) <= 0) {
        widget.onActiveChanged(false);
        return;
      }
      final account = _currentAccount;
      final linkToService = widget.linkToService?.call() ?? false;
      final login = account == null
          ? await widget.controller.startCodexLogin(
              endpoint: widget.endpoint!,
              displayName: widget.displayName!(),
              callbackMode: kIsWeb ? 'manual' : 'loopback',
              unlinked: !linkToService,
            )
          : await widget.controller.startCodexReauthorization(
              account: account,
              callbackMode: kIsWeb ? 'manual' : 'loopback',
            );
      if (!mounted) {
        await widget.controller.cancelCodexLogin(login.id);
        return;
      }
      setState(() => _login = login);
      if (login.active && login.authorizationUrl.isNotEmpty) {
        unawaited(_open());
      }
      _poller?.cancel();
      _poller = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_poll()),
      );
    } on ControlProblem catch (problem) {
      if (mounted) {
        if (widget.account != null &&
            (problem.status == 409 || problem.status == 404)) {
          if (await _reloadAccount() && mounted) {
            setState(
              () => _error = 'provider_accounts.oauth.login_account_changed',
            );
          }
        } else {
          setState(() => _error = 'provider_accounts.oauth.start_failed');
        }
        if (!mounted) return;
        widget.onActiveChanged(false);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'provider_accounts.oauth.start_failed');
        widget.onActiveChanged(false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open() async {
    final loginId = _login?.id;
    final url = _login?.authorizationUrl;
    if (url == null || url.isEmpty) return;
    try {
      if (!await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        throw const FormatException();
      }
    } catch (_) {
      if (mounted && _login?.id == loginId && _login?.active == true) {
        setState(() => _error = 'provider_accounts.oauth.open_failed');
      }
    }
  }

  Future<void> _poll() async {
    final login = _login;
    if (!mounted || _busy || _polling || login?.active != true) return;
    _polling = true;
    try {
      await _accept(await widget.controller.codexLoginStatus(login!.id));
    } on ControlProblem catch (problem) {
      if (!mounted || _login?.id != login!.id || _login?.active != true) return;
      if (mounted && (problem.status == 404 || problem.status == 401)) {
        _poller?.cancel();
        setState(() {
          _login = null;
          _error = 'provider_accounts.oauth.login_expired';
        });
        widget.onActiveChanged(false);
      } else if (mounted) {
        setState(() => _error = 'provider_accounts.oauth.status_failed');
      }
    } catch (_) {
      if (mounted && _login?.id == login!.id && _login?.active == true) {
        setState(() => _error = 'provider_accounts.oauth.status_failed');
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _submitCallback() async {
    if (_callback.text.trim().isEmpty) {
      setState(() => _error = 'provider_accounts.oauth.callback_invalid');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _accept(
        await widget.controller.completeCodexLogin(
          _login!.id,
          _callback.text.trim(),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'provider_accounts.oauth.callback_invalid');
      }
    } finally {
      if (mounted) {
        _callback.clear();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _accept(CodexLogin login) async {
    if (!mounted || _login?.id != login.id) return;
    // Ignore stale polls and duplicate completion so navigation happens once.
    if (_login?.active != true) return;
    setState(() {
      _login = login;
      _error = null;
    });
    widget.onActiveChanged(login.active);
    if (!login.active) _poller?.cancel();
    if (login.state == 'completed') {
      if (widget.account case final account?) {
        if (login.accountId != account.id) {
          if (await _reloadAccount() && mounted) {
            setState(
              () => _error = 'provider_accounts.oauth.login_account_changed',
            );
          }
          return;
        }
        await widget.controller.finishCodexReauthorization(account);
        if (mounted) widget.onCompleted();
      } else {
        final created = await widget.controller.finishCodexCreate(
          endpoint: widget.endpoint!,
          linkToService: widget.linkToService?.call() ?? false,
          accountId: login.accountId,
        );
        if (!mounted) return;
        if (widget.onCreatedAccount != null) {
          widget.onCreatedAccount!(created);
        } else {
          widget.onCompleted();
        }
      }
    } else if (login.reason == 'login_exchange_failed') {
      unawaited(widget.controller.ensureDefaultEgressLoaded());
    } else if (login.reason == 'login_account_changed' &&
        widget.account != null) {
      await _reloadAccount();
    }
  }

  Future<bool> _reloadAccount() async {
    setState(() {
      _reloadRequired = true;
      _reloadingAccount = true;
    });
    final reloaded = await widget.controller
        .refreshCodexReauthorizationAccount();
    if (!mounted) return false;
    setState(() {
      _reloadingAccount = false;
      if (!reloaded) {
        _error = 'provider_accounts.oauth.reload_failed';
        return;
      }
      _reloadRequired = false;
      _currentAccount = widget.controller.data?.accounts
          .where((account) => account.id == widget.account!.id)
          .firstOrNull;
      _error = _currentAccount != null && _currentAccount!.credentialEpoch <= 0
          ? 'provider_accounts.oauth.enable_first'
          : null;
    });
    return reloaded;
  }

  Future<void> _cancel() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.cancelCodexLogin(_login!.id);
      if (!mounted) return;
      _poller?.cancel();
      setState(() {
        _login = null;
        _callback.clear();
      });
      widget.onActiveChanged(false);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'provider_accounts.oauth.status_failed');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
