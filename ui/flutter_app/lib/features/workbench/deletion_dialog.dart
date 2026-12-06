import 'package:flutter/material.dart';

import '../../core/api/control_failure.dart';
import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'control_failure_notice.dart';

/// The one confirmation every destructive action in the workbench goes through.
///
/// Four resources can be deleted and they differ only in what holds them, so
/// they differ in nothing the user has to learn twice. The dialog does two
/// things a per-feature dialog kept getting wrong: it says what will be lost
/// before the fact, and when the runtime refuses it shows the exact holders
/// rather than "in use", which leaves a user with no move.
///
/// The confirm button is red and names what it deletes ('Delete session'),
/// so the last step never looks like an ordinary 'go ahead'.
final class DeletionConfirmation extends StatefulWidget {
  const DeletionConfirmation({
    required this.title,
    required this.subject,
    required this.consequence,
    required this.onConfirm,
    required this.copy,
    this.subjectParts,
    this.confirmLabel,
    this.destructive = true,
    this.blocker,
    this.blockerItems,
    this.technicalDetails,
    this.refusedTitle,
    this.refusedTechnicalDetails,
    this.holderLabelBuilder,
    this.holderActionLabel,
    this.onHolderAction,
    super.key,
  });

  /// What is being deleted, in the user's words.
  final String title;

  /// Title shown once the runtime refuses deletion (for example,
  /// '{name} is still in use'). Defaults to [title].
  final String? refusedTitle;

  /// The exact thing: a name, so the user can tell two of them apart.
  final String subject;

  /// [subject] in its parts ('Codex', 'agent-lab-4', '24 requests', ...),
  /// when it has several: a line then breaks only between two parts, never
  /// inside one such as 'ended 24m ago' or '24 分钟前结束'.
  final List<String>? subjectParts;

  /// What deleting it costs. Stated before the fact, not after.
  final String consequence;

  final Future<DeletionOutcome> Function() onConfirm;
  final AppCopy copy;

  /// A verb and its object: 'Delete routing set', not 'Delete'.
  final String? confirmLabel;

  /// Paints the confirm button in danger red by default. Pass false for
  /// routine cleanup dialogs such as deleting expired records.
  final bool destructive;

  /// Why it can't be deleted yet, when the page already knows. It is stated
  /// before the attempt and the confirm stays disabled, instead of letting
  /// the runtime refuse.
  final String? blocker;

  /// Names of the known blocking items listed under [blocker].
  final List<String>? blockerItems;

  /// Storage particulars most people never need, behind 'Technical details'.
  final String? technicalDetails;

  /// Optional extra technical details computed from the refused outcome (such
  /// as route IDs and versions).
  final String? Function(DeletionOutcome)? refusedTechnicalDetails;

  /// Optional custom display text per holder row.
  final String Function(DeletionHolder)? holderLabelBuilder;

  /// Optional inline action label per holder row (for example, 'Open routing set').
  final String? Function(DeletionHolder)? holderActionLabel;

  /// Callback run when the user taps a holder's inline action.
  final void Function(BuildContext, DeletionHolder)? onHolderAction;

  @override
  State<DeletionConfirmation> createState() => _DeletionConfirmationState();
}

class _DeletionConfirmationState extends State<DeletionConfirmation> {
  bool _running = false;
  DeletionOutcome? _refused;
  ControlFailure? _error;

  Future<void> _confirm() async {
    setState(() {
      _running = true;
      _error = null;
      _refused = null;
    });
    try {
      final outcome = await widget.onConfirm();
      if (!mounted) return;
      if (outcome.deleted) {
        final released = outcome.released;
        final notices = <String>[
          if (released?.cleanupPending ?? false)
            widget.copy('deletion.cleanup_pending'),
          if (released?.countsIncomplete ?? false)
            widget.copy('deletion.counts_incomplete'),
          if (released?.approvalOwnershipUnknown ?? false)
            widget.copy('deletion.approval_ownership_unknown'),
          if (released?.privacyMetadataRetained ?? false)
            widget.copy('deletion.privacy_metadata_retained'),
        ];
        if (notices.isNotEmpty) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(
                notices.join(' '),
                key: const Key('deletion-cleanup-notice'),
              ),
            ),
          );
        }
        Navigator.of(context).pop(outcome);
        return;
      }
      setState(() {
        _running = false;
        _refused = outcome;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = ControlFailure.from(error);
      });
    }
  }

  Widget _subject(BuildContext context) {
    final style = Theme.of(context).textTheme.titleSmall;
    final parts = widget.subjectParts;
    if (parts == null || parts.length < 2) {
      return Text(widget.subject, style: style);
    }
    // Each part is laid out whole and moves to the next line when it no
    // longer fits; the separator stays at the end of the part before it.
    return Semantics(
      label: widget.subject,
      child: ExcludeSemantics(
        child: Wrap(
          key: const Key('deletion-subject'),
          spacing: 4,
          children: [
            for (final (index, part) in parts.indexed)
              Text(index < parts.length - 1 ? '$part ·' : part, style: style),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final refused = _refused;
    final extraDetails = refused != null
        ? widget.refusedTechnicalDetails?.call(refused)
        : null;
    final combinedTechnicalDetails = [
      if (widget.technicalDetails != null &&
          widget.technicalDetails!.isNotEmpty)
        widget.technicalDetails!,
      if (extraDetails != null && extraDetails.isNotEmpty) extraDetails,
    ].join('\n');
    return AlertDialog(
      key: const Key('deletion-confirm-dialog'),
      insetPadding: ViberDialogInsets.inset,
      titlePadding: ViberDialogInsets.title,
      contentPadding: ViberDialogInsets.content,
      actionsPadding: ViberDialogInsets.actions,
      constraints: const BoxConstraints(
        maxWidth: ViberMetrics.dialogCompactWidth + ViberSpacing.xl * 2,
      ),
      title: ViberDialogHeader(
        title: refused != null
            ? (widget.refusedTitle ?? widget.title)
            : widget.title,
        copy: copy,
        closeEnabled: !_running,
      ),
      content: SizedBox(
        width: ViberMetrics.dialogCompactWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _subject(context),
              const SizedBox(height: ViberSpacing.xs),
              Text(
                widget.consequence,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
              if (widget.blocker case final blocker? when refused == null) ...[
                const SizedBox(height: ViberSpacing.sm),
                Text(
                  blocker,
                  key: const Key('deletion-known-blocker'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.warning,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.blockerItems case final items?
                    when items.isNotEmpty) ...[
                  const SizedBox(height: ViberSpacing.xs),
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        '· $item',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ],
              if (refused != null) ...[
                const SizedBox(height: ViberSpacing.sm),
                Text(
                  copy('deletion.blocked'),
                  key: const Key('deletion-blocked'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: context.viberColors.warning,
                  ),
                ),
                const SizedBox(height: ViberSpacing.xs),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final holder in refused.holders)
                          Padding(
                            key: Key('deletion-holder-${holder.id}'),
                            padding: const EdgeInsets.only(
                              bottom: ViberSpacing.xs,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.holderLabelBuilder?.call(holder) ??
                                        '${copy('deletion.holder.${holder.kind}')} · '
                                            '${holder.label}',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ),
                                if (widget.holderActionLabel?.call(holder)
                                    case final actionLabel?
                                    when widget.onHolderAction != null)
                                  TextButton(
                                    key: Key(
                                      'deletion-holder-action-${holder.id}',
                                    ),
                                    onPressed: () =>
                                        widget.onHolderAction!(context, holder),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      minimumSize: const Size(0, 26),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text(actionLabel),
                                  ),
                              ],
                            ),
                          ),
                        // A truncated list that does not say so reads as the
                        // whole story, and the user stops looking.
                        if (refused.truncated)
                          Text(
                            copy.format('deletion.more_holders', {
                              'count':
                                  refused.holderCount - refused.holders.length,
                            }),
                            key: const Key('deletion-more-holders'),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: context.viberColors.textMuted,
                                ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: ViberSpacing.xs),
                Text(
                  copy('deletion.blocked.next'),
                  key: const Key('deletion-blocked-next'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.textMuted,
                  ),
                ),
              ],
              if (combinedTechnicalDetails.isNotEmpty) ...[
                const SizedBox(height: ViberSpacing.xs),
                CompactDisclosure(
                  key: ValueKey(
                    'deletion-technical-details-${refused != null}',
                  ),
                  toggleKey: const Key('deletion-technical-details'),
                  label: copy('common.technical_details'),
                  child: SelectableText(
                    combinedTechnicalDetails,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: ViberSpacing.sm),
                ControlFailureNotice(
                  key: const Key('deletion-error'),
                  message: _error!.messageKey,
                  diagnostic: _error!.diagnostic,
                  copy: copy,
                ),
              ],
            ],
          ),
        ),
      ),
      // Once the runtime has named a holder, confirming again would only ask
      // the same question and get the same answer, and a 'Confirm' there reads
      // as 'delete anyway'. Only Close is left.
      actions: refused != null
          ? [
              TextButton(
                key: const Key('deletion-close'),
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(copy('common.close')),
              ),
            ]
          : [
              TextButton(
                key: const Key('deletion-cancel'),
                onPressed: _running ? null : () => Navigator.of(context).pop(),
                child: Text(copy('common.cancel')),
              ),
              FilledButton(
                key: const Key('deletion-confirm'),
                style: widget.destructive
                    ? dangerFilledButtonStyle(context)
                    : null,
                onPressed: _running || widget.blocker != null ? null : _confirm,
                child: Text(widget.confirmLabel ?? copy('deletion.confirm')),
              ),
            ],
    );
  }
}
