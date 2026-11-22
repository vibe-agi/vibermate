import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/design/workbench_widgets.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;
  final english = AppCopy.forLanguage(AppLanguage.english);

  testWidgets(
    'Background help is on demand; errors and field guidance stay visible',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.dark(),
          home: Scaffold(
            body: Column(
              children: [
                PageHeading(
                  title: 'Accounts',
                  help: 'Credentials can be reused across routing sets.',
                  copy: english,
                ),
                const InlineNotice(
                  message: 'Connection failed. Retry.',
                  error: true,
                ),
                CompactLabeledControl(
                  label: 'Account',
                  help: 'This account supplies upstream credentials.',
                  copy: english,
                  detail: 'Select an account before saving.',
                  child: const TextField(),
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        find.text('Credentials can be reused across routing sets.'),
        findsNothing,
      );
      expect(
        find.text('This account supplies upstream credentials.'),
        findsNothing,
      );
      expect(find.text('Connection failed. Retry.'), findsOneWidget);
      expect(find.text('Select an account before saving.'), findsOneWidget);

      // Named for what it opens, so a screen reader doesn't hear the
      // heading's title twice.
      expect(find.byTooltip('Accounts'), findsNothing);
      await tester.tap(find.byTooltip('About Accounts'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text('Credentials can be reused across routing sets.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      await tester.tap(find.byTooltip('About Account'));
      await tester.pumpAndSettle();
      expect(
        find.text('This account supplies upstream credentials.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Help works with keyboard and returns focus after Escape', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: ContextHelpButton(
            title: 'Network egress',
            message: 'Choose how this route reaches its upstream service.',
            copy: english,
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final helpFocus = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(helpFocus));
    expect(tester.takeException(), isNull);
  });

  for (final chinese in [false, true]) {
    for (final dark in [false, true]) {
      testWidgets('Help fits narrow windows and 200% text ($chinese, $dark)', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(390, 760));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final title = chinese ? '账号' : 'Accounts';
        final dismiss = chinese ? '关闭' : 'Close';
        final about = chinese ? '关于账号' : 'About Accounts';
        final copy = AppCopy.forLanguage(
          chinese ? AppLanguage.simplifiedChinese : AppLanguage.english,
        );
        final message = List.filled(
          24,
          chinese
              ? '关联账号会复用同一份凭据，不会复制账号。'
              : 'Linked accounts reuse the same credentials without copying them.',
        ).join('\n');
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? ViberTheme.dark() : ViberTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: PageHeading(
                title: title,
                help: message,
                copy: copy,
                trailing: TextButton(
                  onPressed: () {},
                  child: Text(chinese ? '添加账号' : 'Add account'),
                ),
              ),
            ),
          ),
        );
        expect(find.byTooltip(about), findsOneWidget);
        expect(find.text(message), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip(about));
        await tester.pumpAndSettle();
        expect(find.byType(SelectionArea), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text(dismiss));
        await tester.tap(find.text(dismiss));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final chinese in [false, true]) {
    testWidgets('a page heading ⓘ is named after its page (zh: $chinese)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        ViberMateApp(previewMode: true, preferChinese: chinese),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workbench-tab-environments')));
      await tester.pumpAndSettle();
      final about = chinese ? '关于流量策略' : 'About Routing';
      final help = find.byTooltip(about);
      expect(help, findsOneWidget);
      // The tooltip is the button's spoken name; the title isn't repeated.
      expect(tester.getSemantics(help).tooltip, about);
      expect(find.byTooltip(chinese ? '流量策略' : 'Routing'), findsNothing);
      await tester.tap(find.byTooltip(about));
      await tester.pumpAndSettle();
      // A read-only dialog closes; it has nothing to cancel.
      final close = chinese ? '关闭' : 'Close';
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(close),
        ),
        findsOneWidget,
      );
      expect(find.text('Dismiss'), findsNothing);
      await tester.tap(find.text(close));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      semantics.dispose();
    });
  }
}
