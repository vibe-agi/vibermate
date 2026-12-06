import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/control_api.dart';
import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'message_transform_editor.dart';

typedef AccountSelectorTestCallback =
    Future<AccountSelectorTestResult> Function({
      required AccountSelectorPolicy policy,
      required AccountSelectorTestSample sample,
    });

final class AccountSelectorEditorDialog extends StatefulWidget {
  const AccountSelectorEditorDialog({
    required this.selectorId,
    required this.initial,
    required this.copy,
    required this.testSelector,
    this.title,
    this.availableAccounts = const [],
    this.primaryActionLabel,
    this.headerDetail,
    super.key,
  });

  final String selectorId;
  final AccountSelectorPolicy initial;
  final AppCopy copy;
  final AccountSelectorTestCallback testSelector;
  final String? title;
  final List<ProviderAccount> availableAccounts;
  final String? primaryActionLabel;
  final String? headerDetail;

  @override
  State<AccountSelectorEditorDialog> createState() =>
      _AccountSelectorEditorDialogState();
}

final class _LoginMappingRow {
  _LoginMappingRow({required this.login, required this.accountId});

  String login;
  String accountId;
}

final _byUserBlockPattern = RegExp(
  r'const\s+(accountByLogin|byUser)\s*=\s*\{([\s\S]*?)\}\s*;',
  multiLine: true,
);
final _byUserEntryPattern = RegExp(
  r'''(?:"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)'|([A-Za-z0-9_.-]+))\s*:\s*(?:"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)')''',
);

List<_LoginMappingRow>? _parseByUserMappings(String source) {
  final match = _byUserBlockPattern.firstMatch(source);
  if (match == null) return null;
  final body = match.group(2)!;
  final rows = <_LoginMappingRow>[];
  for (final item in _byUserEntryPattern.allMatches(body)) {
    final login = item.group(1) ?? item.group(2) ?? item.group(3) ?? '';
    final accountId = item.group(4) ?? item.group(5) ?? '';
    if (login.isNotEmpty) {
      rows.add(_LoginMappingRow(login: login, accountId: accountId));
    }
  }
  return rows;
}

String _applyByUserMappings(String source, List<_LoginMappingRow> rows) {
  final match = _byUserBlockPattern.firstMatch(source);
  if (match == null) return source;
  final varName = match.group(1)!;
  final formatted = rows
      .where(
        (row) => row.login.trim().isNotEmpty && row.accountId.trim().isNotEmpty,
      )
      .map(
        (row) =>
            '  ${jsonEncode(row.login.trim())}: ${jsonEncode(row.accountId.trim())},',
      )
      .join('\n');
  final replacement = formatted.isEmpty
      ? 'const $varName = {};'
      : 'const $varName = {\n$formatted\n};';
  return source.replaceFirst(_byUserBlockPattern, replacement);
}

final class _AccountSelectorEditorDialogState
    extends State<AccountSelectorEditorDialog> {
  late final JavaScriptEditingController _source;
  late final TextEditingController _accounts;
  late final TextEditingController _loginUsername;
  late final TextEditingController _workspace;
  late final TextEditingController _model;
  String _protocol = 'anthropic_messages';
  AccountSelectorTestResult? _result;
  String? _error;
  bool _testing = false;
  bool _allowClose = false;
  bool _syncingForm = false;
  int _editRevision = 0;
  List<_LoginMappingRow>? _loginRows;
  late (String, String, String, String, String, String) _lastInputs;

  (String, String, String, String, String, String) get _inputs => (
    _source.text,
    _accounts.text,
    _loginUsername.text,
    _workspace.text,
    _model.text,
    _protocol,
  );

  bool get _dirty => _source.text != widget.initial.javaScript;

  String get _titleLabel => widget.title?.trim().isNotEmpty == true
      ? widget.title!.trim()
      : copy('account_selector.editor.title');

  void _inputsChanged() {
    final inputs = _inputs;
    if (inputs == _lastInputs) return;
    setState(() {
      _lastInputs = inputs;
      _editRevision++;
      _result = null;
      _error = null;
      if (!_syncingForm) {
        _loginRows = _parseByUserMappings(_source.text);
      }
    });
  }

  void _writeLoginRowsToSource() {
    final rows = _loginRows;
    if (rows == null) return;
    final next = _applyByUserMappings(_source.text, rows);
    if (next == _source.text) return;
    _syncingForm = true;
    _source.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _syncingForm = false;
  }

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _source = JavaScriptEditingController(text: widget.initial.javaScript);
    _loginRows = _parseByUserMappings(widget.initial.javaScript);
    final realIds = widget.availableAccounts
        .where((account) => account.usable)
        .map((account) => account.id)
        .toList(growable: false);
    _accounts = TextEditingController(
      text: realIds.isNotEmpty
          ? realIds.join(', ')
          : 'account.work, account.personal, account.team-a, account.team-b, '
                'account.high-capacity, account.standard',
    );
    _loginUsername = TextEditingController(
      text: _loginRows?.firstOrNull?.login ?? 'alice',
    );
    _workspace = TextEditingController(text: 'work');
    _model = TextEditingController(text: 'claude-sonnet-4-5');
    _lastInputs = _inputs;
    for (final controller in [
      _source,
      _accounts,
      _loginUsername,
      _workspace,
      _model,
    ]) {
      controller.addListener(_inputsChanged);
    }
  }

  @override
  void dispose() {
    _source.dispose();
    _accounts.dispose();
    _loginUsername.dispose();
    _workspace.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _requestClose() async {
    if (_dirty) {
      await _handlePopInvoked(false);
    } else {
      await Navigator.of(context).maybePop();
    }
  }

  Future<void> _handlePopInvoked(bool didPop) async {
    if (didPop || !_dirty) return;
    final discard = await confirmDiscardChanges(
      context,
      copy: copy,
      name: _titleLabel,
    );
    if (discard && mounted) {
      setState(() => _allowClose = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _allowClose || !_dirty,
      onPopInvokedWithResult: (didPop, _) =>
          unawaited(_handlePopInvoked(didPop)),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              unawaited(_requestClose()),
        },
        child: Focus(
          autofocus: true,
          child: KeyedSubtree(
            key: const Key('account-selector-editor-page'),
            child: ScriptEditorFrame(
              key: Key('account-selector-dialog-${widget.selectorId}'),
              icon: Icons.account_tree_outlined,
              title: Text(
                _titleLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              subtitle:
                  widget.headerDetail ??
                  copy('account_selector.editor.subtitle'),
              closeTooltip: copy('common.dismiss'),
              onClose: () => unawaited(_requestClose()),
              scopeStrip: _scope(context),
              errorBanner: _error != null
                  ? InlineNotice(message: _error!, error: true)
                  : null,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final editorHeight = (constraints.maxHeight - 120)
                            .clamp(220.0, 400.0)
                            .toDouble();
                        return SingleChildScrollView(
                          key: const Key('account-selector-body-scroll'),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_loginRows != null)
                                _loginMappingForm(context),
                              SizedBox(
                                height: editorHeight,
                                child: _editor(context),
                              ),
                              _sample(context),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  if (_result case final result?)
                    Container(
                      key: const Key('account-selector-test-result'),
                      color: context.viberColors.verified.withValues(
                        alpha: 0.08,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            size: 15,
                            color: context.viberColors.verified,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  copy.format(
                                    'account_selector.test.selected',
                                    {'account': result.accountId},
                                  ),
                                ),
                                if (result.skippedAccountIds.isNotEmpty)
                                  Text(
                                    copy.format(
                                      'account_selector.test.skipped',
                                      {
                                        'accounts': result.skippedAccountIds
                                            .join(', '),
                                      },
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                Text(
                                  copy('account_selector.test.switch_blocked'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              cancelButton: TextButton(
                onPressed: () => unawaited(_requestClose()),
                child: Text(copy('common.cancel')),
              ),
              testControls: [
                OutlinedButton.icon(
                  key: Key('account-selector-test-${widget.selectorId}'),
                  onPressed: _testing ? null : () => unawaited(_run()),
                  icon: _testing
                      ? const SizedBox.square(
                          dimension: 13,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 16),
                  label: Text(copy('account_selector.test.run')),
                ),
              ],
              primaryButton: FilledButton(
                key: Key('account-selector-save-${widget.selectorId}'),
                onPressed: _save,
                child: Text(widget.primaryActionLabel ?? copy('common.save')),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _scope(BuildContext context) => Container(
    color: context.viberColors.selection.withValues(alpha: 0.3),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Row(
      children: [
        const Icon(Icons.lock_outline, size: 14),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            copy('account_selector.editor.scope'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    ),
  );

  Widget _loginMappingForm(BuildContext context) {
    final rows = _loginRows!;
    final colors = context.viberColors;
    final usableAccounts = widget.availableAccounts
        .where((account) => account.usable)
        .toList(growable: false);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Container(
        key: const Key('account-selector-login-form'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.panel,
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
                    copy('account_selector.login_form.title'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextButton.icon(
                  key: const Key('account-selector-login-add'),
                  onPressed: () {
                    setState(() {
                      rows.add(
                        _LoginMappingRow(
                          login: '',
                          accountId: usableAccounts.firstOrNull?.id ?? '',
                        ),
                      );
                    });
                  },
                  icon: const Icon(Icons.add, size: 14),
                  label: Text(copy('account_selector.login_form.add')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            for (final (index, row) in rows.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        key: Key('account-selector-login-user-$index'),
                        initialValue: row.login,
                        decoration: InputDecoration(
                          hintText: copy('account_selector.sample.user'),
                        ),
                        onChanged: (value) {
                          row.login = value;
                          _writeLoginRowsToSource();
                        },
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(Icons.arrow_forward, size: 14),
                    ),
                    Expanded(
                      flex: 3,
                      child: usableAccounts.isNotEmpty
                          ? CompactSelectField<String>(
                              key: Key('account-selector-login-account-$index'),
                              initialValue:
                                  usableAccounts.any(
                                    (a) => a.id == row.accountId,
                                  )
                                  ? row.accountId
                                  : null,
                              isExpanded: true,
                              decoration: InputDecoration(
                                hintText: row.accountId.isNotEmpty
                                    ? row.accountId
                                    : copy(
                                        'account_selector.login_form.choose',
                                      ),
                              ),
                              items: [
                                for (final account in usableAccounts)
                                  DropdownMenuItem(
                                    value: account.id,
                                    child: Text(
                                      account.displayName,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value == null) return;
                                setState(() => row.accountId = value);
                                _writeLoginRowsToSource();
                              },
                            )
                          : TextFormField(
                              key: Key('account-selector-login-account-$index'),
                              initialValue: row.accountId,
                              decoration: InputDecoration(
                                hintText: copy('environment.account'),
                              ),
                              onChanged: (value) {
                                row.accountId = value;
                                _writeLoginRowsToSource();
                              },
                            ),
                    ),
                    IconButton(
                      key: Key('account-selector-login-remove-$index'),
                      tooltip: copy('common.remove'),
                      style: quietDeleteIconButtonStyle(context),
                      constraints: const BoxConstraints.tightFor(
                        width: 30,
                        height: 30,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: rows.length <= 1
                          ? null
                          : () {
                              setState(() => rows.removeAt(index));
                              _writeLoginRowsToSource();
                            },
                      icon: const Icon(Icons.close, size: 14),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _editor(BuildContext context) {
    final byteLength = utf8.encode(_source.text).length;
    const limitBytes = 65536;
    final showSize = byteLength >= (limitBytes * 0.75);
    final sizeWarning = byteLength >= (limitBytes * 0.90);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            copy('account_selector.editor.detail'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 28,
            child: ListView.separated(
              key: const Key('account-selector-suggestions'),
              scrollDirection: Axis.horizontal,
              itemCount: _suggestions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 5),
              itemBuilder: (context, index) => ActionChip(
                key: Key('account-selector-suggestion-$index'),
                visualDensity: VisualDensity.compact,
                label: Text(
                  _suggestions[index],
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 10.5),
                ),
                onPressed: () => _source.insertSnippet(_suggestions[index]),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.viberColors.input,
                border: Border.all(color: context.viberColors.divider),
                borderRadius: ViberMetrics.controlRadius,
              ),
              child: TextField(
                key: Key('account-selector-source-${widget.selectorId}'),
                controller: _source,
                expands: true,
                minLines: null,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 12,
                  height: 1.45,
                ),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.all(10),
                  hintText: 'selection.accountId = accounts[0].id;',
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 12,
                color: context.viberColors.textFaint,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  copy('account_selector.editor.sandbox'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.textFaint,
                  ),
                ),
              ),
              if (showSize) ...[
                const SizedBox(width: 12),
                Text(
                  copy.format('code_library.script_size_kb', {
                    'used': (byteLength / 1024).ceil(),
                  }),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: sizeWarning
                        ? context.viberColors.warning
                        : context.viberColors.textFaint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _sample(BuildContext context) => ExpansionTile(
    key: const Key('account-selector-sample'),
    dense: true,
    initiallyExpanded: true,
    title: Text(copy('account_selector.sample.title')),
    subtitle: Text(copy('account_selector.sample.detail')),
    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
    children: [
      LayoutBuilder(
        builder: (context, constraints) {
          final fields = <Widget>[
            CompactLabeledControl(
              label: copy('account_selector.sample.accounts'),
              child: TextField(
                key: const Key('account-selector-sample-accounts'),
                controller: _accounts,
                decoration: const InputDecoration(),
              ),
            ),
            CompactLabeledControl(
              label: copy('account_selector.sample.user'),
              child: TextField(
                key: const Key('account-selector-sample-user'),
                controller: _loginUsername,
                decoration: const InputDecoration(),
              ),
            ),
            CompactLabeledControl(
              label: copy('account_selector.sample.workspace'),
              child: TextField(
                key: const Key('account-selector-sample-workspace'),
                controller: _workspace,
                decoration: const InputDecoration(),
              ),
            ),
            CompactLabeledControl(
              label: copy('account_selector.sample.model'),
              child: TextField(
                key: const Key('account-selector-sample-model'),
                controller: _model,
                decoration: const InputDecoration(),
              ),
            ),
          ];
          if (constraints.maxWidth < 620) {
            return Column(
              children: [
                for (final field in fields) ...[
                  field,
                  const SizedBox(height: 7),
                ],
                _protocolField(),
              ],
            );
          }
          return Column(
            children: [
              Row(
                children: [
                  Expanded(child: fields[0]),
                  const SizedBox(width: 8),
                  Expanded(child: fields[1]),
                  const SizedBox(width: 8),
                  Expanded(child: fields[2]),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: fields[3]),
                  const SizedBox(width: 8),
                  Expanded(child: _protocolField()),
                ],
              ),
            ],
          );
        },
      ),
    ],
  );

  Widget _protocolField() => CompactLabeledControl(
    label: copy('account_selector.sample.protocol'),
    child: CompactSelectField<String>(
      key: const Key('account-selector-sample-protocol'),
      initialValue: _protocol,
      isExpanded: true,
      items: const [
        DropdownMenuItem(
          value: 'anthropic_messages',
          child: Text('Anthropic Messages'),
        ),
        DropdownMenuItem(
          value: 'openai_responses',
          child: Text('OpenAI Responses'),
        ),
        DropdownMenuItem(value: 'openai_chat', child: Text('OpenAI Chat')),
      ],
      onChanged: (value) {
        if (value != null) {
          _protocol = value;
          _inputsChanged();
        }
      },
    ),
  );

  AccountSelectorPolicy _policy() => AccountSelectorPolicy.fromJson({
    'javaScript': _source.text,
  }, 'accountSelector.policy');

  AccountSelectorTestSample _sampleValue() {
    final accountIds = _accounts.text
        .split(',')
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (accountIds.isEmpty) throw const FormatException('accounts');
    final loginUsername = _loginUsername.text.trim();
    final workspace = _workspace.text.trim();
    final model = _model.text.trim();
    if (loginUsername.isEmpty || workspace.isEmpty || model.isEmpty) {
      throw const FormatException('sample');
    }
    final path = switch (_protocol) {
      'anthropic_messages' => '/v1/messages',
      'openai_responses' => '/v1/responses',
      _ => '/v1/chat/completions',
    };
    return AccountSelectorTestSample(
      accounts: [
        for (final id in accountIds)
          AccountSelectorTestAccount(id: id, displayName: id),
      ],
      request: AccountSelectorTestRequest(
        method: 'POST',
        path: path,
        headers: _protocol == 'anthropic_messages'
            ? const {
                'anthropic-beta': ['sample-beta'],
              }
            : const {},
        body: jsonEncode({'model': model}),
        clientProtocol: _protocol,
        requestedModel: model,
      ),
      runtime: AccountSelectorTestRuntime(
        userName: 'local-user',
        loginUsername: loginUsername,
        homeDirectory: '/Users/local-user',
        operatingSystem: 'macos',
        operatingSystemVersion: 'sample',
        architecture: 'arm64',
        timeZone: 'Asia/Singapore',
        workspaceRoot: '/workspace/$workspace',
        workspaceLabel: workspace,
        turnStartedAt: DateTime.utc(2026, 8, 28, 12),
      ),
    );
  }

  Future<void> _run() async {
    final revision = _editRevision;
    setState(() {
      _testing = true;
      _result = null;
      _error = null;
    });
    try {
      final result = await widget.testSelector(
        policy: _policy(),
        sample: _sampleValue(),
      );
      if (mounted && revision == _editRevision) {
        setState(() => _result = result);
      }
    } on Object catch (error) {
      if (mounted && revision == _editRevision) {
        setState(() => _error = _testError(error));
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  String _testError(Object error) {
    if (error is ControlProblem &&
        error.reasonCode == 'account_selector_test_failed') {
      final guidance = copy('account_selector.test.failed');
      return error.detail == null ? guidance : '$guidance\n${error.detail}';
    }
    return copy('account_selector.test.unavailable');
  }

  void _save() {
    try {
      final policy = _policy();
      setState(() => _allowClose = true);
      Navigator.of(context).pop(policy);
    } on Object catch (error) {
      setState(() => _error = error.toString());
    }
  }
}

const _suggestions = <String>[
  'selection.accountId',
  'accounts[0].id',
  'accounts[0].displayName',
  'request.body',
  'request.headers["anthropic-beta"]',
  'request.requestedModel',
  'request.protocol',
  'runtime.login.username',
  'runtime.user.name',
  'runtime.workspace.label',
  'runtime.workspace.root',
  'runtime.device.operatingSystem',
  'runtime.device.timeZone',
  'runtime.turn.startedAt',
];
