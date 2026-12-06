import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/api/control_models.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/deletion_dialog.dart';

void main() {
  final english = AppCopy.forLanguage(AppLanguage.english);

  for (final dark in [false, true]) {
    final themeName = dark ? 'dark' : 'light';
    testWidgets('every filled button variant reads at 4.5:1 in $themeName', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ViberTheme.dark() : ViberTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Wrap(
                children: [
                  FilledButton(
                    key: const Key('accent'),
                    onPressed: () {},
                    child: const Text('Save'),
                  ),
                  FilledButton.icon(
                    key: const Key('accent-icon'),
                    onPressed: () {},
                    icon: const Icon(Icons.add),
                    label: const Text('Add'),
                  ),
                  FilledButton.tonal(
                    key: const Key('tonal'),
                    onPressed: () {},
                    child: const Text('Latest'),
                  ),
                  FilledButton(
                    key: const Key('danger'),
                    style: dangerFilledButtonStyle(context),
                    onPressed: () {},
                    child: const Text('Delete session'),
                  ),
                  FilledButton(
                    key: const Key('accent-disabled'),
                    onPressed: null,
                    child: const Text('Save'),
                  ),
                  FilledButton(
                    key: const Key('danger-disabled'),
                    style: dangerFilledButtonStyle(context),
                    onPressed: null,
                    child: const Text('Delete account'),
                  ),
                  // The account dialog shows a spinner in place of the label.
                  FilledButton(
                    key: const Key('danger-busy'),
                    style: dangerFilledButtonStyle(context),
                    onPressed: null,
                    child: const SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        value: 0.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      for (final key in ['accent', 'accent-icon', 'tonal', 'danger']) {
        final fill = _fill(tester, key);
        final label = _labelColor(tester, key);
        expect(
          _contrast(label, fill),
          greaterThanOrEqualTo(4.5),
          reason: '$key label on its fill in $themeName',
        );
      }
      // Disabled controls are exempt from the text rule, but must not vanish.
      for (final key in ['accent-disabled', 'danger-disabled']) {
        expect(
          _contrast(_labelColor(tester, key), _fill(tester, key)),
          greaterThanOrEqualTo(3),
          reason: '$key in $themeName',
        );
      }
      final spinner = tester
          .widget<CircularProgressIndicator>(
            find.descendant(
              of: find.byKey(const Key('danger-busy')),
              matching: find.byType(CircularProgressIndicator),
            ),
          )
          .color;
      final spinnerColor =
          spinner ??
          Theme.of(
            tester.element(find.byKey(const Key('danger-busy'))),
          ).progressIndicatorTheme.color!;
      expect(
        _contrast(spinnerColor, _fill(tester, 'danger-busy')),
        greaterThanOrEqualTo(3),
      );

      // Danger is its own colour, not the accent.
      expect(_fill(tester, 'danger'), isNot(_fill(tester, 'accent')));
      final context = tester.element(find.byKey(const Key('danger')));
      expect(_fill(tester, 'danger'), context.viberColors.danger);
    });
  }

  testWidgets(
    'a resting delete icon is muted and turns red under the pointer',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => IconButton(
                  key: const Key('trash'),
                  onPressed: () {},
                  style: quietDeleteIconButtonStyle(context),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
          ),
        ),
      );
      final colors = tester.element(find.byKey(const Key('trash'))).viberColors;
      expect(_iconColor(tester), colors.textMuted);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('trash'))));
      await tester.pumpAndSettle();
      expect(_iconColor(tester), colors.danger);
    },
  );

  group('the deletion dialog', () {
    Future<void> pump(
      WidgetTester tester, {
      required Future<DeletionOutcome> Function() onConfirm,
      String? blocker,
      String? technicalDetails,
      bool dark = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ViberTheme.dark() : ViberTheme.light(),
          home: DeletionConfirmation(
            copy: english,
            title: 'Delete this routing set?',
            subject: 'Work',
            consequence: 'It stops being available for new runs.',
            confirmLabel: english('deletion.environment.confirm'),
            blocker: blocker,
            technicalDetails: technicalDetails,
            onConfirm: onConfirm,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final dark in [false, true]) {
      testWidgets('confirms in danger red, named by its action (dark: $dark)', (
        tester,
      ) async {
        await pump(
          tester,
          dark: dark,
          onConfirm: () async => throw StateError('not confirmed'),
        );
        final confirm = find.byKey(const Key('deletion-confirm'));
        expect(
          find.descendant(
            of: confirm,
            matching: find.text('Delete routing set'),
          ),
          findsOneWidget,
        );
        final context = tester.element(confirm);
        expect(_fill(tester, 'deletion-confirm'), context.viberColors.danger);
        expect(
          _contrast(
            _labelColor(tester, 'deletion-confirm'),
            _fill(tester, 'deletion-confirm'),
          ),
          greaterThanOrEqualTo(4.5),
        );
      });
    }

    testWidgets('states a known blocker first and keeps the confirm off', (
      tester,
    ) async {
      var attempts = 0;
      await pump(
        tester,
        blocker: english.format('deletion.environment.running_many', {
          'count': 6,
        }),
        onConfirm: () async {
          attempts++;
          throw StateError('the runtime would refuse');
        },
      );
      expect(
        find.text(
          '6 sessions are running on this routing set. You can delete it '
          'after they end.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('deletion-confirm')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('deletion-confirm')));
      await tester.pumpAndSettle();
      expect(attempts, 0);
    });

    testWidgets('leaves only Close after the runtime refuses', (tester) async {
      await pump(
        tester,
        onConfirm: () async => DeletionOutcome.fromJson(const {
          'deleted': false,
          'holderCount': 1,
          'holders': [
            {
              'kind': 'running_capture',
              'id': 'managed_run:run-1',
              'label': 'claude',
            },
          ],
        }, 'deletion'),
      );
      await tester.tap(find.byKey(const Key('deletion-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deletion-confirm')), findsNothing);
      expect(find.byKey(const Key('deletion-cancel')), findsNothing);
      expect(find.text('Confirm'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('deletion-close')),
          matching: find.text('Close'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('keeps storage particulars under Technical details', (
      tester,
    ) async {
      await pump(
        tester,
        technicalDetails: english('deletion.capture.retention'),
        onConfirm: () async => throw StateError('not confirmed'),
      );
      expect(find.textContaining('Physical cleanup'), findsNothing);
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Physical cleanup'), findsOneWidget);
    });
  });

  testWidgets('Routing puts delete last, says what blocks it, and keeps it '
      'off built-in sets', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const ViberMateApp(previewMode: true, preferChinese: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Routing').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('environment-row-work')));
    await tester.pumpAndSettle();

    final more = find.byKey(const Key('environment-more-menu'));
    final edit = find.byKey(const Key('environment-edit'));
    expect(tester.getCenter(more).dx, greaterThan(tester.getCenter(edit).dx));
    await tester.tap(more);
    await tester.pumpAndSettle();
    final delete = find.byKey(const Key('environment-delete'));
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(
      find.text(
        '7 sessions are running on this routing set. You can delete it '
        'after they end.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('deletion-confirm')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('deletion-cancel')));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('environment-row-system_transparent')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('environment-more-menu')), findsNothing);
    expect(find.byKey(const Key('environment-delete')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a finished session is deleted with its name and its count', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const ViberMateApp(previewMode: true, preferChinese: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('capture-row-managed_run:run-8')));
    await tester.pumpAndSettle();

    final trigger = find.byKey(const Key('capture-delete'));
    expect(
      find.descendant(of: trigger, matching: find.text('Delete session')),
      findsOneWidget,
    );
    // Red is kept for the dialog's last step.
    final context = tester.element(trigger);
    expect(
      _labelColor(tester, 'capture-delete'),
      isNot(context.viberColors.danger),
    );
    await tester.tap(trigger);
    await tester.pumpAndSettle();

    final dialog = find.byKey(const Key('deletion-confirm-dialog'));
    final subjectPattern = RegExp(
      r'^Codex · agent-lab-4 · \d+\+? requests · ended ',
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              subjectPattern.hasMatch(widget.properties.label ?? ''),
        ),
      ),
      findsOneWidget,
    );
    final subject = find.byKey(const Key('deletion-subject'));
    expect(
      find.descendant(of: subject, matching: find.textContaining('Codex')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: subject,
        matching: find.textContaining('agent-lab-4'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: subject, matching: find.textContaining('ended ')),
      findsOneWidget,
    );
    expect(
      find.text(
        "Its requests, conversation and usage records are removed from "
        "ViberMate. This can't be undone.",
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('deletion-confirm')),
        matching: find.text('Delete session'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

Color _fill(WidgetTester tester, String key) {
  final material = tester.widget<Material>(
    find
        .descendant(of: find.byKey(Key(key)), matching: find.byType(Material))
        .first,
  );
  return material.color!;
}

Color _labelColor(WidgetTester tester, String key) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find
        .descendant(of: find.byKey(Key(key)), matching: find.byType(RichText))
        .last,
  );
  return paragraph.text.style!.color!;
}

Color _iconColor(WidgetTester tester) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find
        .descendant(
          of: find.byKey(const Key('trash')),
          matching: find.byType(RichText),
        )
        .first,
  );
  return paragraph.text.style!.color!;
}

double _contrast(Color foreground, Color background) {
  double luminance(Color color) {
    double channel(double value) => value <= 0.03928
        ? value / 12.92
        : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * channel(color.r) +
        0.7152 * channel(color.g) +
        0.0722 * channel(color.b);
  }

  // A translucent foreground is seen blended onto the fill it sits on.
  final over = Color.alphaBlend(foreground, background);
  final a = luminance(over);
  final b = luminance(background);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}
