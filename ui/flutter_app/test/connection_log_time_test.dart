import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/i18n/time_format.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';

void main() {
  // The preview dataset is anchored at 09:42 UTC; screenshots run at 09:44.
  final anchor = DateTime.utc(2026, 8, 10, 9, 42);
  final now = anchor.add(const Duration(minutes: 2));
  setUp(() => TimeFormat.systemClock = () => now);
  tearDown(() => TimeFormat.systemClock = DateTime.now);

  testWidgets('the Connection log dates rows from an earlier day', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1180, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final copy = AppCopy.forLanguage(AppLanguage.english);
    final times = TimeFormat(copy);
    await tester.pumpWidget(
      const ViberMateApp(previewMode: true, preferChinese: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workbench-tab-network')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('network-tab-connections')));
    await tester.pumpAndSettle();

    // Today's rows give the time alone.
    final today = anchor.subtract(const Duration(minutes: 1));
    expect(times.compact(today), times.time(today));
    expect(find.text(times.time(today)), findsWidgets);

    // The evening before keeps its date, so it can't pass for today, on the
    // first page and on the next.
    final firstPage = anchor.subtract(const Duration(hours: 20, minutes: 1));
    expect(find.text(times.compact(firstPage)), findsOneWidget);
    expect(times.compact(firstPage), times.dateTime(firstPage));
    final yesterday = anchor.subtract(const Duration(hours: 20, minutes: 43));
    final label = times.compact(yesterday);
    expect(label, times.dateTime(yesterday));
    final list = find
        .ancestor(
          of: find.text('api.anthropic.com:443').first,
          matching: find.byType(Scrollable),
        )
        .first;
    // Older connections arrive with the next page.
    final more = find.byKey(const Key('connections-load-more'));
    await tester.scrollUntilVisible(more, 120, scrollable: list);
    await tester.tap(
      find.descendant(of: more, matching: find.byType(OutlinedButton)).first,
    );
    await tester.pumpAndSettle();
    final cell = find.text(label);
    await tester.scrollUntilVisible(cell, 120, scrollable: list);
    await tester.pumpAndSettle();
    expect(cell, findsOneWidget);

    // Its details give the full local date and time.
    await tester.tap(cell);
    await tester.pumpAndSettle();
    final details = find.byKey(
      const Key('connection-evidence-table-connection-16'),
    );
    expect(details, findsOneWidget);
    expect(
      find.descendant(of: details, matching: find.text('Started')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: details, matching: find.text(times.full(yesterday))),
      findsOneWidget,
    );
    expect(find.textContaining('UTC'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
