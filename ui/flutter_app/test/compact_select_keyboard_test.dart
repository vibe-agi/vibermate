import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';
import 'package:vibermate_app/core/design/workbench_widgets.dart';

void main() {
  Future<List<String?>> pumpSelect(
    WidgetTester tester, {
    String? initialValue = 'direct',
  }) async {
    final chosen = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: 280,
              child: Column(
                children: [
                  CompactSelectField<String>(
                    key: const Key('connection'),
                    initialValue: initialValue,
                    placeholder: 'Choose',
                    onChanged: chosen.add,
                    items: const [
                      DropdownMenuItem(
                        key: Key('connection-direct'),
                        value: 'direct',
                        child: Text('Direct'),
                      ),
                      DropdownMenuItem(
                        key: Key('connection-socks'),
                        value: 'socks5',
                        child: Text('SOCKS5'),
                      ),
                      DropdownMenuItem(
                        key: Key('connection-vless'),
                        value: 'vless',
                        child: Text('VLESS'),
                      ),
                    ],
                  ),
                  // Below where the open menu reaches.
                  const SizedBox(height: 160),
                  const TextField(key: Key('next-field')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return chosen;
  }

  bool fieldFocused(WidgetTester tester) {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || focus.context == null) return false;
    var inField = false;
    focus.context!.visitAncestorElements((element) {
      if (element.widget.key == const Key('connection')) {
        inField = true;
        return false;
      }
      return true;
    });
    return inField;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('Tab, Enter, ArrowDown, Enter chooses and keeps focus', (
    tester,
  ) async {
    final chosen = await pumpSelect(tester);
    await press(tester, LogicalKeyboardKey.tab);
    expect(fieldFocused(tester), isTrue);

    await press(tester, LogicalKeyboardKey.enter);
    // The menu opens on the current choice.
    expect(find.byKey(const Key('connection-socks')), findsOneWidget);
    expect(
      Focus.of(tester.element(find.text('Direct').last)).hasPrimaryFocus,
      isTrue,
    );

    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);

    expect(chosen, ['socks5']);
    expect(find.byKey(const Key('connection-vless')), findsNothing);
    expect(find.text('SOCKS5'), findsOneWidget);
    expect(fieldFocused(tester), isTrue);

    // Focus stays put: Tab moves on to the next field, not back to the top.
    await press(tester, LogicalKeyboardKey.tab);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<TextField>(),
      isNotNull,
    );
  });

  testWidgets(
    'ArrowDown opens the menu and Escape closes it back to the field',
    (tester) async {
      final chosen = await pumpSelect(tester);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(find.byKey(const Key('connection-vless')), findsOneWidget);

      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const Key('connection-vless')), findsNothing);
      expect(chosen, isEmpty);
      expect(fieldFocused(tester), isTrue);
    },
  );

  testWidgets(
    'Space opens it too, and an empty field starts on the first item',
    (tester) async {
      final chosen = await pumpSelect(tester, initialValue: null);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.space);
      expect(
        Focus.of(tester.element(find.text('Direct'))).hasPrimaryFocus,
        isTrue,
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(chosen, ['vless']);
      expect(fieldFocused(tester), isTrue);
    },
  );

  testWidgets('a pointer choice still works and leaves focus on the field', (
    tester,
  ) async {
    final chosen = await pumpSelect(tester);
    await tester.tap(find.byKey(const Key('connection')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('connection-vless')));
    await tester.pumpAndSettle();
    expect(chosen, ['vless']);
    expect(find.text('VLESS'), findsOneWidget);
    expect(fieldFocused(tester), isTrue);

    // A click on another field closes the menu and that field keeps focus.
    await tester.tap(find.byKey(const Key('connection')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('next-field')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('connection-socks')), findsNothing);
    expect(fieldFocused(tester), isFalse);
  });

  testWidgets('opening a long menu scrolls the focused choice into view', (
    tester,
  ) async {
    String? chosen = 'item-23';
    await tester.pumpWidget(
      MaterialApp(
        theme: ViberTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: SizedBox(
              width: 240,
              child: StatefulBuilder(
                builder: (context, setState) => CompactSelectField<String>(
                  key: const Key('long-select'),
                  initialValue: chosen,
                  items: [
                    for (var i = 0; i < 24; i++)
                      DropdownMenuItem(
                        key: Key('long-item-$i'),
                        value: 'item-$i',
                        child: Text('Item $i'),
                      ),
                  ],
                  onChanged: (value) => setState(() => chosen = value),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.enter);

    final scrollable = find
        .ancestor(
          of: find.byKey(const Key('long-item-23')),
          matching: find.byType(Scrollable),
        )
        .first;
    final viewport = tester.getRect(scrollable);
    final selectedRect = tester.getRect(find.byKey(const Key('long-item-23')));
    expect(viewport.overlaps(selectedRect), isTrue);

    await press(tester, LogicalKeyboardKey.arrowUp);
    final prevRect = tester.getRect(find.byKey(const Key('long-item-22')));
    expect(viewport.overlaps(prevRect), isTrue);

    await press(tester, LogicalKeyboardKey.enter);
    expect(chosen, 'item-22');
  });
}
