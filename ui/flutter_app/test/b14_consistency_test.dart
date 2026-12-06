import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/design/workbench_widgets.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';
import 'package:vibermate_app/features/workbench/workbench_shell.dart';
import 'package:vibermate_app/preview/preview_control_api.dart';
import 'package:vibermate_app/preview/preview_terminal_command.dart';

Future<WorkbenchController> _mountSection(
  WidgetTester tester,
  WorkbenchSection section, {
  AppLanguage language = AppLanguage.english,
}) async {
  final api = PreviewControlApi();
  final controller = WorkbenchController(
    api: api,
    terminalCommands: PreviewTerminalCommandService(),
    previewMode: true,
    serverManagement: true,
    terminalManagement: true,
    closeRuntime: api.close,
    initialPreferences: WorkbenchPreferences(
      section: section,
      language: language,
    ),
  );
  await controller.initialize();
  await tester.pumpWidget(
    MaterialApp(
      theme: ViberTheme.light(),
      home: WorkbenchShell(controller: controller),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('B14 shell-12: Sessions PageHeading, Accounts labelled Add account at '
      '1024 and 390, AI services leading back arrow, Approvals <600 picker, '
      'and Scripts UnderlineTabBar', (tester) async {
    // 1. Sessions at 1280 px: PageHeading with (i), counts, and labelled actions.
    await tester.binding.setSurfaceSize(const Size(1280, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final sessionsController = await _mountSection(
      tester,
      WorkbenchSection.captures,
    );
    expect(find.byType(PageHeading), findsOneWidget);
    expect(find.textContaining('running ·'), findsOneWidget);
    expect(
      find.widgetWithText(OutlinedButton, 'Search requests'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(OutlinedButton, 'Connect another app'),
      findsOneWidget,
    );
    sessionsController.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    // 2. Accounts at 1024 px and 390 px: Add account stays labelled.
    for (final size in const [Size(1024, 768), Size(390, 844)]) {
      await tester.binding.setSurfaceSize(size);
      final accountsController = await _mountSection(
        tester,
        WorkbenchSection.providerAccounts,
      );
      expect(find.widgetWithText(FilledButton, 'Add account'), findsOneWidget);
      expect(find.byKey(const Key('provider-accounts-add')), findsOneWidget);
      accountsController.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    // 3. AI services: back arrow is leading inside PageHeading, not trailing.
    await tester.binding.setSurfaceSize(const Size(1200, 840));
    final routesController = await _mountSection(
      tester,
      WorkbenchSection.routes,
    );
    final backFinder = find.byKey(const Key('endpoints-back-to-accounts'));
    final addFinder = find.byKey(const Key('endpoints-add'));
    expect(backFinder, findsOneWidget);
    expect(tester.widget(backFinder), isA<IconButton>());
    expect(
      tester.getTopLeft(backFinder).dx,
      lessThan(tester.getTopLeft(addFinder).dx),
    );
    routesController.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    // 4. Approvals at 390 px uses full-width dropdown picker; at 900 px uses UnderlineTabBar.
    await tester.binding.setSurfaceSize(const Size(390, 844));
    final narrowApprovals = await _mountSection(
      tester,
      WorkbenchSection.network,
    );
    expect(find.byKey(const Key('network-section-picker')), findsOneWidget);
    await tester.tap(find.byKey(const Key('network-section-picker')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('network-tab-egress')), findsWidgets);
    await tester.tap(find.byKey(const Key('network-tab-egress')).last);
    await tester.pumpAndSettle();
    narrowApprovals.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    await tester.binding.setSurfaceSize(const Size(900, 800));
    final wideApprovals = await _mountSection(tester, WorkbenchSection.network);
    expect(find.byKey(const Key('network-section-picker')), findsNothing);
    expect(find.byType(UnderlineTabBar<NetworkViewPanel>), findsOneWidget);
    wideApprovals.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    // 5. Scripts uses UnderlineTabBar with counts and labelled New script button.
    await tester.binding.setSurfaceSize(const Size(1280, 840));
    final scriptsController = await _mountSection(
      tester,
      WorkbenchSection.codeLibrary,
    );
    expect(
      find.byKey(const Key('code-library-kind-transforms')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('code-library-kind-selectors')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('code-library-add')), findsOneWidget);
    scriptsController.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'B14 routing-design-2: titleLarge is 18/600 and dialogs use shared '
    'ViberDialogInsets + close × header',
    (tester) async {
      final light = ViberTheme.light();
      expect(light.textTheme.titleLarge?.fontSize, ViberType.dialog);
      expect(light.textTheme.titleLarge?.fontWeight, FontWeight.w600);
      expect(light.dialogTheme.insetPadding, ViberDialogInsets.inset);
      expect(light.dialogTheme.actionsPadding, ViberDialogInsets.actions);

      final copy = AppCopy.forLanguage(AppLanguage.english);
      await tester.pumpWidget(
        MaterialApp(
          theme: light,
          home: Scaffold(
            body: Center(
              child: ContextHelpButton(
                title: 'Sample help',
                message: 'Explanation text.',
                copy: copy,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.info_outline));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dialog-close-button')), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.tap(find.byKey(const Key('dialog-close-button')));
      await tester.pumpAndSettle();
      expect(find.text('Explanation text.'), findsNothing);
    },
  );

  testWidgets(
    'B14 shell-and-states-design-1: focus ring hides after mouse click and '
    'reappears after Tab key',
    (tester) async {
      addTearDown(() {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic;
      });
      await tester.binding.setSurfaceSize(const Size(1100, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      // Simulate mouse click -> focus highlight mode switches to touch,
      // hiding the teal focus ring on buttons.
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(200, 200));
      await gesture.down(const Offset(200, 200));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.highlightMode, FocusHighlightMode.touch);
      final afterMouseTheme = Theme.of(
        tester.element(find.byType(Scaffold).first),
      );
      final afterMouseSide = afterMouseTheme.outlinedButtonTheme.style?.side
          ?.resolve({WidgetState.focused});
      expect(afterMouseSide?.color, isNot(ViberColors.light.focus));

      // Simulate Tab key -> focus highlight mode switches back to traditional,
      // showing the teal focus ring again.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.highlightMode,
        FocusHighlightMode.traditional,
      );
      final afterKeyTheme = Theme.of(
        tester.element(find.byType(Scaffold).first),
      );
      final afterKeySide = afterKeyTheme.outlinedButtonTheme.style?.side
          ?.resolve({WidgetState.focused});
      expect(afterKeySide?.color, ViberColors.light.focus);
      expect(afterKeySide?.width, 1.5);

      await gesture.removePointer();
    },
  );
}
