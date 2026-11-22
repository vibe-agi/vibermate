import 'package:flutter/material.dart';

import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';

final class ControlFailureNotice extends StatelessWidget {
  const ControlFailureNotice({
    required this.message,
    required this.copy,
    this.diagnostic,
    super.key,
  });

  final String message;
  final String? diagnostic;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      InlineNotice(message: copy.maybe(message) ?? message, error: true),
      if (diagnostic case final value?)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: ViberSpacing.sm),
          child: CompactDisclosure(
            label: copy('common.technical_details'),
            child: Padding(
              padding: const EdgeInsets.only(
                left: ViberSpacing.lg,
                bottom: ViberSpacing.md,
              ),
              child: SelectableText(
                value,
                style: monoStyle.copyWith(color: context.viberColors.textMuted),
              ),
            ),
          ),
        ),
    ],
  );
}
