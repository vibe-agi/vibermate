import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/design/workbench_widgets.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/features/workbench/workbench_shell.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

void main() {
  group('confirmDiscardChanges', () {
    Future<List<bool>> pumpPrompt(
      WidgetTester tester, {
      AppLanguage language = AppLanguage.english,
    }) async {
      final answers = <bool>[];
      final copy = AppCopy.forLanguage(language);
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answers.add(
                  await confirmDiscardChanges(
                    context,
                    copy: copy,
                    name: 'Work',
                  ),
                ),
                child: const Text('Close editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Close editor'));
      await tester.pumpAndSettle();
      return answers;
    }

    testWidgets('Keep editing has focus and Escape keeps the edit', (
      tester,
    ) async {
      final answers = await pumpPrompt(tester);
      expect(find.text('Discard changes to Work?'), findsOneWidget);
      expect(find.text("Your changes haven't been saved."), findsOneWidget);
      final keep = find.byKey(const Key('discard-changes-keep'));
      expect(
        Focus.of(
          tester.element(
            find.descendant(of: keep, matching: find.text('Keep editing')),
          ),
        ).hasPrimaryFocus,
        isTrue,
      );
      // Discard is the danger button, not the accent.
      final discard = find.byKey(const Key('discard-changes-discard'));
      final material = tester.widget<Material>(
        find.descendant(of: discard, matching: find.byType(Material)).first,
      );
      expect(material.color, tester.element(discard).viberColors.danger);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('discard-changes-dialog')), findsNothing);
      expect(answers, [false]);
    });

    testWidgets('Enter on the focused default keeps editing too', (
      tester,
    ) async {
      final answers = await pumpPrompt(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(answers, [false]);
    });

    testWidgets('only Discard discards, and Chinese uses the shared title', (
      tester,
    ) async {
      final answers = await pumpPrompt(
        tester,
        language: AppLanguage.simplifiedChinese,
      );
      expect(find.text('放弃对 Work 的修改？'), findsOneWidget);
      expect(find.text('你的修改尚未保存。'), findsOneWidget);
      expect(find.text('继续编辑'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-changes-discard')));
      await tester.pumpAndSettle();
      expect(answers, [true]);
    });
  });

  group('the IP allowlist draft', () {
    Future<(WorkbenchController, PreviewControlApi)> open(
      WidgetTester tester, {
      Size size = const Size(1280, 1400),
      bool terminalManagement = false,
    }) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = PreviewControlApi();
      final controller = WorkbenchController(
        api: api,
        terminalCommands: PreviewTerminalCommandService(),
        previewMode: false,
        serverManagement: true,
        terminalManagement: terminalManagement,
        runtimeTarget: 'server.local:9666',
        closeRuntime: api.close,
        initialPreferences: const WorkbenchPreferences(
          section: WorkbenchSection.settings,
        ),
      );
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: ViberTheme.light(),
          home: WorkbenchShell(controller: controller),
        ),
      );
      controller.openAccessSettings();
      await tester.pumpAndSettle();
      return (controller, api);
    }

    Future<void> close(
      WidgetTester tester,
      WorkbenchController controller,
    ) async {
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    final field = find.byKey(const Key('server-ip-allowlist-field'));
    final dot = find.descendant(
      of: find.byKey(const Key('workbench-settings-nav')),
      matching: find.byKey(const Key('nav-unsaved-dot')),
    );

    Future<void> type(WidgetTester tester, String text) async {
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, text);
      await tester.pump();
    }

    testWidgets('survives Sessions and back, and Settings says it holds one', (
      tester,
    ) async {
      final (controller, _) = await open(tester);
      expect(dot, findsNothing);
      await type(tester, '198.51.100.0/24');
      expect(controller.serverIpAllowlistDraft?.text, '198.51.100.0/24');
      expect(dot, findsOneWidget);
      // The row's tooltip and its spoken name say so.
      final shortcut =
          defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.iOS
          ? '⌘,'
          : 'Ctrl+,';
      const semanticName = 'Settings: unsaved changes';
      final tooltipName = '$semanticName  $shortcut';
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.label == semanticName,
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == tooltipName,
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('workbench-tab-captures')));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      // The mark stays while another page is open.
      expect(dot, findsOneWidget);

      await tester.tap(find.byKey(const Key('workbench-settings-nav')));
      await tester.pumpAndSettle();
      controller.openAccessSettings();
      await tester.pumpAndSettle();
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field).controller!.text,
        '198.51.100.0/24',
      );
      final save = find.byKey(const Key('server-ip-allowlist-save'));
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      // Reverting is the one way to drop it, and the mark goes with it.
      final revert = find.byKey(const Key('server-ip-allowlist-revert'));
      await tester.ensureVisible(revert);
      await tester.tap(revert);
      await tester.pumpAndSettle();
      expect(controller.serverIpAllowlistDraft, isNull);
      expect(dot, findsNothing);
      expect(tester.takeException(), isNull);
      await close(tester, controller);
    });

    testWidgets('on the Mac layout it is open and in view when you return', (
      tester,
    ) async {
      final (controller, _) = await open(tester, terminalManagement: true);
      // Here the panel sits under two disclosures that start closed.
      Future<void> tapText(String text) async {
        final target = find.text(text);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(field, findsNothing);
      await tapText('Other ways to connect');
      // Named for a browser on this Mac or for another device, by address.
      await tapText(
        find.text('Open in a browser on this Mac').evaluate().isEmpty
            ? 'Browser or another device'
            : 'Open in a browser on this Mac',
      );
      await type(tester, '198.51.100.0/24');

      await tester.tap(find.byKey(const Key('workbench-tab-captures')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workbench-settings-nav')));
      await tester.pumpAndSettle();
      // No disclosure to reopen, the section marks the draft, and the edit
      // scrolls into view.
      expect(
        find.byKey(const Key('settings-unsaved-dot-access')),
        findsOneWidget,
      );
      expect(field, findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        '198.51.100.0/24',
      );
      expect(tester.getRect(field).top, lessThan(1400));
      expect(tester.takeException(), isNull);
      await close(tester, controller);
    });

    testWidgets('the icon rail marks it too', (tester) async {
      final (controller, _) = await open(tester, size: const Size(1024, 1400));
      await type(tester, '198.51.100.0/24');
      expect(dot, findsOneWidget);
      await close(tester, controller);
    });

    testWidgets('typing it back to the saved list is no draft', (tester) async {
      final (controller, _) = await open(tester);
      await type(tester, '198.51.100.0/24');
      expect(dot, findsOneWidget);
      await type(tester, '');
      expect(controller.serverIpAllowlistDraft, isNull);
      expect(dot, findsNothing);
      await close(tester, controller);
    });

    testWidgets('saving it never overwrites a list saved meanwhile', (
      tester,
    ) async {
      final (controller, api) = await open(tester);
      await type(tester, '198.51.100.23\n2001:db8::/32');
      // Another session saves, and this one reloads while the draft waits.
      await api.replaceServerIpAllowlist(
        revision: 0,
        ranges: const ['198.51.100.0/24'],
      );
      await controller.refreshServerManagement();
      await tester.pumpAndSettle();
      expect(controller.serverIpAllowlist?.revision, 1);
      expect(
        tester.widget<TextField>(field).controller!.text,
        '198.51.100.23\n2001:db8::/32',
      );

      final save = find.byKey(const Key('server-ip-allowlist-save'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final copy = AppCopy.forLanguage(AppLanguage.english);
      expect(
        find.text(copy('server.ip_allowlist.error.conflict')),
        findsOneWidget,
      );
      expect(controller.serverIpAllowlist?.ranges, ['198.51.100.0/24']);
      expect(controller.serverIpAllowlistDraft, isNull);
      expect(tester.takeException(), isNull);
      await close(tester, controller);
    });
  });
}
