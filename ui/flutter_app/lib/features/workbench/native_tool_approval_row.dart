import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api/native_tool_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';

/// Shared chrome for every waiting question in Approvals (`approvals-7`,
/// `approvals-design-5`): canvas background, full-height warning bar spanning
/// wrapped titles and summaries, kind pill, meta wrap, optional body/footer,
/// and actions slot.
final class ApprovalQuestionCard extends StatelessWidget {
  const ApprovalQuestionCard({
    required this.title,
    required this.kindLabel,
    required this.actions,
    this.summary,
    this.meta = const [],
    this.body,
    this.footer,
    super.key,
  });

  final String title;
  final String? summary;
  final String kindLabel;
  final List<Widget> meta;
  final Widget? body;
  final Widget actions;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return ColoredBox(
      color: colors.canvas,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(width: 3, color: colors.warning),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 9),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (summary case final text?
                              when text.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              text,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(label: kindLabel, color: colors.warning),
              ],
            ),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: meta,
              ),
            ],
            if (body case final content?) ...[
              const SizedBox(height: 8),
              content,
            ],
            const SizedBox(height: 8),
            actions,
            if (footer case final extra?) ...[const SizedBox(height: 4), extra],
          ],
        ),
      ),
    );
  }
}

/// Compact metadata chip inside [ApprovalQuestionCard].
final class ApprovalMetaChip extends StatelessWidget {
  const ApprovalMetaChip({
    required this.icon,
    required this.text,
    this.mono = false,
    super.key,
  });

  final IconData icon;
  final String text;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: context.viberColors.textFaint),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: mono
                ? monoStyle
                : Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(fontSize: ViberType.utility),
          ),
        ),
      ],
    );
  }
}

class NativeToolApprovalRow extends StatefulWidget {
  const NativeToolApprovalRow({
    required this.approval,
    required this.profileName,
    required this.copy,
    required this.onDecision,
    this.clientName,
    super.key,
  });

  final NativeApproval approval;
  final String profileName;
  final String? clientName;
  final AppCopy copy;
  final ValueChanged<NativeDecision> onDecision;

  @override
  State<NativeToolApprovalRow> createState() => _NativeToolApprovalRowState();
}

class _NativeToolApprovalRowState extends State<NativeToolApprovalRow> {
  bool _confirmingAllow = false;
  final Set<int> _expandedIntents = <int>{};

  @override
  void didUpdateWidget(covariant NativeToolApprovalRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.approval.id != widget.approval.id ||
        !widget.approval.canAllow) {
      _confirmingAllow = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final approval = widget.approval;
    final copy = widget.copy;
    final client = (widget.clientName?.trim().isNotEmpty ?? false)
        ? widget.clientName!.trim()
        : copy('native.selectedCapture');
    final toolNames = [
      for (final intent in approval.intents)
        if (intent.toolName.isNotEmpty) intent.toolName,
    ];
    final title = toolNames.isNotEmpty
        ? copy.format('native.title.tool', {
            'client': client,
            'tool': toolNames.join(', '),
          })
        : copy.format('native.title.action', {'client': client});
    final targets = <String>[];
    for (final intent in approval.intents) {
      if (intent.target.isNotEmpty && !targets.contains(intent.target)) {
        targets.add(intent.target);
      }
    }
    final meta = <Widget>[
      for (final target in targets)
        ApprovalMetaChip(icon: Icons.language, text: target, mono: true),
      ApprovalMetaChip(icon: Icons.person_outline, text: copy('native.login')),
      ApprovalMetaChip(
        icon: Icons.schedule,
        text: copy.format('native.expires', {
          'time': TimeFormat(copy).compact(approval.expiresAt),
        }),
      ),
      if (widget.profileName.isNotEmpty)
        ApprovalMetaChip(icon: Icons.route_outlined, text: widget.profileName),
    ];

    final bodyWidgets = <Widget>[
      for (var index = 0; index < approval.intents.length; index += 1) ...[
        _intentBlock(context, approval.intents[index], index),
        if (index + 1 < approval.intents.length) const SizedBox(height: 6),
      ],
      if (!approval.canAllow)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            copy('native.unavailable'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ];

    final toolTarget = toolNames.isNotEmpty
        ? toolNames.join(', ')
        : copy('network.approval.kind.tool_intent');

    final actions = _confirmingAllow
        ? InlineConfirmation(
            containerKey: const Key('approval-confirmation'),
            tone: InlineConfirmationTone.warning,
            icon: Icons.build_outlined,
            title: copy.format('native.confirm.title', {'tool': toolTarget}),
            detail: copy.format('native.confirm.detail', {'client': client}),
            confirmLabel: copy('native.allowOnce'),
            cancelLabel: copy('common.cancel'),
            confirmKey: const Key('approval-confirm-action'),
            onCancel: () => setState(() => _confirmingAllow = false),
            onConfirm: approval.canAllow
                ? () {
                    setState(() => _confirmingAllow = false);
                    widget.onDecision(NativeDecision.allowOnce);
                  }
                : null,
          )
        : Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              OutlinedButton.icon(
                key: Key('native-approval-${approval.id}-allow-once'),
                onPressed: approval.canAllow
                    ? () => setState(() => _confirmingAllow = true)
                    : null,
                icon: const Icon(Icons.play_arrow, size: 14),
                label: Text(copy('native.allowOnce')),
              ),
              OutlinedButton.icon(
                key: Key('native-approval-${approval.id}-deny'),
                onPressed: approval.pending
                    ? () => widget.onDecision(NativeDecision.deny)
                    : null,
                icon: const Icon(Icons.block, size: 14),
                label: Text(copy('native.deny')),
              ),
            ],
          );

    return ApprovalQuestionCard(
      title: title,
      kindLabel: copy('network.approval.kind.tool_intent'),
      meta: meta,
      body: bodyWidgets.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: bodyWidgets,
            ),
      actions: actions,
    );
  }

  Widget _intentBlock(
    BuildContext context,
    NativeIntentPreview intent,
    int index,
  ) {
    final copy = widget.copy;
    final colors = context.viberColors;
    final formatted = intent.arguments == null
        ? null
        : _formatNativeArguments(intent.arguments!);
    final lines = formatted == null ? const <String>[] : formatted.split('\n');
    final needsCap = lines.length > 6;
    final expanded = _expandedIntents.contains(index);
    final displayed = needsCap && !expanded
        ? '${lines.take(6).join('\n')}\n…'
        : formatted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (intent.action != 'tool_call')
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              copy('native.action.${intent.action}'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (displayed case final args?) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
            decoration: BoxDecoration(
              color: colors.panel,
              border: Border.all(color: colors.dividerSoft),
              borderRadius: ViberMetrics.surfaceRadius,
            ),
            child: SelectableText(
              args,
              style: monoStyle.copyWith(color: colors.text),
            ),
          ),
          if (needsCap)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: Key(
                  'native-approval-${widget.approval.id}-show-all-$index',
                ),
                style: TextButton.styleFrom(
                  foregroundColor: colors.route,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 0,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => setState(() {
                  if (expanded) {
                    _expandedIntents.remove(index);
                  } else {
                    _expandedIntents.add(index);
                  }
                }),
                child: Text(
                  copy(
                    expanded
                        ? 'native.arguments.show_less'
                        : 'native.arguments.show_all',
                  ),
                ),
              ),
            ),
        ],
        if (intent.truncated)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              copy('native.truncated'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.warning),
            ),
          ),
      ],
    );
  }
}

String _formatNativeArguments(String raw) {
  try {
    final decoded = jsonDecode(raw);
    return const JsonEncoder.withIndent('  ').convert(decoded);
  } catch (_) {
    return raw;
  }
}
