import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/control_api.dart';
import '../../core/api/control_failure.dart';
import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'control_failure_notice.dart';
import 'conversation_timeline.dart';
import 'workbench_controller.dart';
import 'routing_set_name.dart';

/// Opens Search. With [initialQuery] the text is filled in and searched at
/// once, as when a session filter found nothing.
Future<void> showEvidenceSearchDialog(
  BuildContext context, {
  required WorkbenchController controller,
  required AppCopy copy,
  String initialQuery = '',
}) => showDialog<void>(
  context: context,
  builder: (_) => _EvidenceSearchDialog(
    controller: controller,
    copy: copy,
    initialQuery: initialQuery,
  ),
);

final class _EvidenceSearchDialog extends StatefulWidget {
  const _EvidenceSearchDialog({
    required this.controller,
    required this.copy,
    this.initialQuery = '',
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final String initialQuery;

  @override
  State<_EvidenceSearchDialog> createState() => _EvidenceSearchDialogState();
}

final class _EvidenceSearchDialogState extends State<_EvidenceSearchDialog> {
  final _query = TextEditingController();
  final _model = TextEditingController();
  final _tool = TextEditingController();
  String _environmentId = '';
  String _accountId = '';
  String _reasonCode = '';
  String _status = '';
  int _days = 0;
  bool _advanced = false;
  bool _loading = false;
  bool _searched = false;
  int _generation = 0;
  EvidenceSearchRequest? _request;
  EvidenceSearchPage? _page;
  ControlFailure? _failure;
  EvidenceSearchHit? _selectedHit;

  static const _knownFailureReasons = <String>[
    'message_transform_blocked',
    'message_transform_failed',
    'provider_status_rejected',
    'provider_transport_failed',
    'provider_response_idle',
    'provider_response_invalid',
    'unsupported_client_input',
    'provider_credential_unavailable',
    'account_selector_failed',
    'provider_output_unsupported',
  ];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery.trim();
    if (initial.isNotEmpty) {
      _query.text = initial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_search());
      });
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _model.dispose();
    _tool.dispose();
    super.dispose();
  }

  bool get _hasFilter =>
      _query.text.trim().isNotEmpty ||
      _environmentId.isNotEmpty ||
      _accountId.isNotEmpty ||
      _model.text.trim().isNotEmpty ||
      _tool.text.trim().isNotEmpty ||
      _reasonCode.isNotEmpty ||
      _status.isNotEmpty ||
      _days != 0;

  EvidenceSearchRequest _buildRequest() {
    final until = _days == 0
        ? null
        : DateTime.now().toUtc().add(const Duration(seconds: 1));
    return EvidenceSearchRequest(
      query: _query.text.trim(),
      environmentId: _environmentId,
      accountId: _accountId,
      model: _model.text.trim(),
      tool: _tool.text.trim(),
      status: _status,
      reason: _reasonCode,
      from: until?.subtract(Duration(days: _days)),
      until: until,
    );
  }

  Future<void> _search({bool append = false}) async {
    final base = append ? _request : _buildRequest();
    final cursor = append ? _page?.nextCursor : null;
    if (base == null || (append && cursor == null)) return;
    final request = cursor == null ? base : base.next(cursor);
    if (!request.valid || _loading) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failure = null;
      if (!append) {
        _searched = true;
        _page = null;
        _selectedHit = null;
      }
    });
    try {
      final result = await widget.controller.searchEvidence(request);
      if (!mounted || generation != _generation) return;
      setState(() {
        _request = base;
        _page = append
            ? EvidenceSearchPage(
                items: [...?_page?.items, ...result.items],
                nextCursor: result.nextCursor,
              )
            : result;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        if (error is ControlProblem &&
            (error.status == 409 || error.status == 422)) {
          _page = null;
          _request = null;
        }
        _failure = ControlFailure.from(error);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final viewport = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: Text(copy('evidence_search.title')),
      content: SizedBox(
        width: ViberMetrics.dialogWideWidth,
        height: viewport.height * 0.72,
        child: _selectedHit != null
            ? _inlinePreview(_selectedHit!)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    copy('evidence_search.boundary'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: ViberSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('evidence-search-query'),
                          controller: _query,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => unawaited(_search()),
                          decoration: InputDecoration(
                            hintText: copy('evidence_search.query'),
                            prefixIcon: const Icon(Icons.search, size: 18),
                          ),
                        ),
                      ),
                      const SizedBox(width: ViberSpacing.sm),
                      FilledButton.icon(
                        key: const Key('evidence-search-submit'),
                        onPressed: !_hasFilter || _loading
                            ? null
                            : () => unawaited(_search()),
                        icon: const Icon(Icons.search, size: 15),
                        label: Text(copy('evidence_search.search')),
                      ),
                    ],
                  ),
                  const SizedBox(height: ViberSpacing.sm),
                  ResponsiveFormGrid(
                    children: [
                      CompactLabeledControl(
                        label: copy('evidence_search.status'),
                        child: CompactSelectField<String>(
                          key: const Key('evidence-search-status'),
                          initialValue: _status,
                          items: [
                            DropdownMenuItem(
                              value: '',
                              child: Text(copy('evidence_search.status.any')),
                            ),
                            for (final value in const [
                              'succeeded',
                              'pending',
                              'failed',
                              'canceled',
                            ])
                              DropdownMenuItem(
                                value: value,
                                child: Text(copy('activity.status.$value')),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => _status = value ?? ''),
                        ),
                      ),
                      CompactLabeledControl(
                        label: copy('evidence_search.period'),
                        child: CompactSelectField<int>(
                          key: const Key('evidence-search-period'),
                          initialValue: _days,
                          items: [
                            for (final value in const [0, 1, 7, 30])
                              DropdownMenuItem(
                                value: value,
                                child: Text(
                                  copy(switch (value) {
                                    1 => 'evidence_search.period.day',
                                    7 => 'evidence_search.period.week',
                                    30 => 'evidence_search.period.month',
                                    _ => 'evidence_search.period.all',
                                  }),
                                ),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => _days = value ?? 0),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('evidence-search-more-filters'),
                      onPressed: () => setState(() => _advanced = !_advanced),
                      icon: Icon(
                        _advanced ? Icons.expand_less : Icons.tune,
                        size: 15,
                      ),
                      label: Text(
                        copy(
                          _advanced
                              ? 'evidence_search.filters.hide'
                              : 'evidence_search.filters.show',
                        ),
                      ),
                    ),
                  ),
                  if (_advanced) ...[
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: (viewport.height * 0.24).clamp(110.0, 260.0),
                      ),
                      child: SingleChildScrollView(
                        child: _advancedFilters(copy),
                      ),
                    ),
                    const SizedBox(height: ViberSpacing.sm),
                  ],
                  const Divider(height: 1),
                  if (_failure case final failure?)
                    ControlFailureNotice(
                      message: failure.messageKey,
                      diagnostic: failure.diagnostic,
                      copy: copy,
                    ),
                  Expanded(child: _results()),
                ],
              ),
      ),
      actions: [
        if (_selectedHit case final hit?) ...[
          TextButton.icon(
            key: const Key('evidence-search-back'),
            onPressed: () => setState(() => _selectedHit = null),
            icon: const Icon(Icons.arrow_back, size: 15),
            label: Text(copy('evidence_search.back_to_results')),
          ),
          FilledButton(
            key: const Key('evidence-search-open-capture'),
            onPressed: () {
              final captureKey = hit.activity.captureRunId == null
                  ? 'manual_capture:${hit.activity.manualCaptureId}'
                  : 'managed_run:${hit.activity.captureRunId}';
              Navigator.of(context).pop();
              unawaited(
                widget.controller.openCaptureRequestFromSearch(
                  captureKey,
                  hit.activity.id,
                ),
              );
            },
            child: Text(copy('evidence_search.open_capture')),
          ),
        ],
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy('common.dismiss')),
        ),
      ],
    );
  }

  Widget _advancedFilters(AppCopy copy) {
    final environments = widget.controller.data?.environments ?? const [];
    final accounts = widget.controller.data?.accounts ?? const [];
    return ResponsiveFormGrid(
      children: [
        CompactLabeledControl(
          label: copy('evidence_search.environment'),
          child: CompactSelectField<String>(
            key: const Key('evidence-search-environment'),
            initialValue: _environmentId,
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(copy('evidence_search.any')),
              ),
              for (final env in environments)
                DropdownMenuItem(
                  value: env.id,
                  child: Text(
                    routingSetDisplayName(env.id, env.name, copy),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _environmentId = value ?? ''),
          ),
        ),
        CompactLabeledControl(
          label: copy('evidence_search.account'),
          child: CompactSelectField<String>(
            key: const Key('evidence-search-account'),
            initialValue: _accountId,
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(copy('evidence_search.any')),
              ),
              for (final account in accounts)
                DropdownMenuItem(
                  value: account.id,
                  child: Text(
                    account.displayName,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _accountId = value ?? ''),
          ),
        ),
        _filterField('model', _model),
        _filterField('tool', _tool),
        CompactLabeledControl(
          label: copy('evidence_search.reason'),
          child: CompactSelectField<String>(
            key: const Key('evidence-search-reason'),
            initialValue: _reasonCode,
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(copy('evidence_search.any')),
              ),
              for (final code in _knownFailureReasons)
                DropdownMenuItem(
                  value: code,
                  child: Text(
                    copy.maybe('exchange.failure.$code.title') ?? code,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _reasonCode = value ?? ''),
          ),
        ),
      ],
    );
  }

  Widget _filterField(String key, TextEditingController controller) =>
      CompactLabeledControl(
        label: widget.copy('evidence_search.$key'),
        child: TextField(
          key: Key('evidence-search-$key'),
          controller: controller,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => unawaited(_search()),
        ),
      );

  Widget _results() {
    final copy = widget.copy;
    final page = _page;
    if (_loading && page == null) {
      return CompactLoadingMessage(label: copy('common.loading'));
    }
    if (!_searched) {
      return SingleChildScrollView(
        child: CenteredMessage(
          icon: Icons.manage_search,
          title: copy('evidence_search.prompt'),
        ),
      );
    }
    if (page == null || page.items.isEmpty) {
      return SingleChildScrollView(
        child: CenteredMessage(
          icon: Icons.search_off,
          title: copy('evidence_search.empty'),
          detail: copy('evidence_search.empty.detail'),
        ),
      );
    }
    return ListView.separated(
      key: const Key('evidence-search-results'),
      padding: const EdgeInsets.symmetric(vertical: ViberSpacing.sm),
      itemCount: page.items.length + (page.nextCursor == null ? 0 : 1),
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        if (index == page.items.length) {
          return Center(
            child: TextButton.icon(
              key: const Key('evidence-search-load-more'),
              onPressed: _loading
                  ? null
                  : () => unawaited(_search(append: true)),
              icon: _loading
                  ? const CompactProgressIndicator()
                  : const Icon(Icons.expand_more, size: 15),
              label: Text(copy('evidence_search.load_more')),
            ),
          );
        }
        final hit = page.items[index];
        return _EvidenceSearchRow(
          key: Key('evidence-search-result-${hit.activity.id}'),
          hit: hit,
          environments: widget.controller.data?.environments ?? const [],
          accounts: widget.controller.data?.accounts ?? const [],
          copy: copy,
          onTap: () => setState(() => _selectedHit = hit),
        );
      },
    );
  }

  Widget _inlinePreview(EvidenceSearchHit hit) {
    final copy = widget.copy;
    return Padding(
      padding: const EdgeInsets.only(top: ViberSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectableText(
            '${hit.context.captureLabel}  ·  ${hit.activity.conversation.displayName ?? hit.activity.conversation.id}\n${hit.activity.id}',
            style: monoStyle,
          ),
          const SizedBox(height: ViberSpacing.sm),
          Expanded(
            child: ConversationReadingView(
              controller: widget.controller,
              activities: [hit.activity],
              copy: copy,
              exchangeScoped: true,
              showCount: false,
              title: copy('evidence_search.result'),
            ),
          ),
        ],
      ),
    );
  }
}

final class _EvidenceSearchRow extends StatelessWidget {
  const _EvidenceSearchRow({
    required this.hit,
    required this.environments,
    required this.accounts,
    required this.copy,
    required this.onTap,
    super.key,
  });

  final EvidenceSearchHit hit;
  final List<EnvironmentRecord> environments;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activity = hit.activity;
    final metadata = hit.context;
    final title = activity.requestPreview?.text ?? activity.title;
    final model = metadata.reportedModel.isNotEmpty
        ? metadata.reportedModel
        : metadata.effectiveModel;
    final envDisplay = activity.environmentId.isEmpty
        ? ''
        : routingSetDisplayName(
            activity.environmentId,
            environments
                .where((item) => item.id == activity.environmentId)
                .firstOrNull
                ?.name,
            copy,
          );
    final accountDisplay = (activity.accountId ?? '').isEmpty
        ? ''
        : accounts
                  .where((item) => item.id == activity.accountId)
                  .firstOrNull
                  ?.displayName ??
              activity.accountId!;
    final scope = [
      metadata.workspaceLabel,
      metadata.captureLabel,
      envDisplay,
      accountDisplay,
    ].where((value) => value.isNotEmpty).join('  ·  ');
    final fields = hit.matches
        .map((value) => copy('evidence_search.match.$value'))
        .join(' · ');
    return Semantics(
      button: true,
      label: '$title, $scope, $fields',
      child: InkWell(
        onTap: onTap,
        canRequestFocus: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ViberSpacing.sm,
            vertical: ViberSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: ViberSpacing.sm),
                  Text(
                    TimeFormat(copy).relative(activity.occurredAt),
                    style: monoStyle.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: ViberSpacing.xs),
              Text(
                scope,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (model.isNotEmpty || metadata.toolNames.isNotEmpty) ...[
                const SizedBox(height: ViberSpacing.xs),
                Text(
                  [
                    model,
                    ...metadata.toolNames,
                  ].where((value) => value.isNotEmpty).join('  ·  '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle,
                ),
              ] else if (!metadata.contentAvailable) ...[
                const SizedBox(height: ViberSpacing.xs),
                Text(
                  copy('evidence_search.content_unavailable'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.textMuted,
                  ),
                ),
              ],
              const SizedBox(height: ViberSpacing.xs),
              Text(
                copy.format('evidence_search.matches', {'fields': fields}),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.viberColors.route,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
