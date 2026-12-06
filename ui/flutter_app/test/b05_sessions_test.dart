import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/design/viber_theme.dart';

void main() {
  testWidgets(
    'B05 P0: blocked request reads as Blocked by script in inspector, full request, and Overview',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('capture-row-managed_run:run-1')));
      await tester.pumpAndSettle();

      // Header stat row uses exact counts and says Requests, never turns.
      final stats = find.byKey(const Key('capture-aggregate-summary'));
      expect(stats, findsOneWidget);
      expect(find.textContaining('Requests 224'), findsWidgets);
      expect(find.textContaining('Blocked 1'), findsWidgets);
      expect(find.textContaining('Failed 5'), findsWidgets);
      expect(find.textContaining('turns'), findsNothing);

      // Ledger shows the Time / Request / Audit result header row.
      expect(find.text('Time'), findsOneWidget);
      expect(find.text('Audit result'), findsOneWidget);

      // Filter to Blocked and inspect the blocked request.
      await tester.tap(find.byKey(const Key('ledger-filter-blocked')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Blocked by script').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ledger-inspector-blocked')), findsOneWidget);
      expect(
        find.textContaining('Blocked by Block dangerous commands'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Reason given by the script: destructive-command'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('ledger-inspector-open-script')),
        findsOneWidget,
      );
      expect(
        find.textContaining('message transform script failed'),
        findsNothing,
      );

      // Open full request: red blocked card with no "fix ... then retry".
      await tester.ensureVisible(
        find.byKey(const Key('ledger-inspector-open')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ledger-inspector-open')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('exchange-blocked-card-run-1-exchange-206')),
        findsOneWidget,
      );
      expect(
        find.textContaining('A script stopped this request on purpose.'),
        findsOneWidget,
      );
      expect(find.textContaining('fix the published rule'), findsNothing);
      expect(find.textContaining('frozen'), findsNothing);

      await tester.tap(find.byKey(const Key('ledger-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ledger-inspector-close')));
      await tester.pumpAndSettle();

      // Overview separates Blocked by scripts from Failed and links back.
      await tester.tap(find.text('Overview'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('capture-request-overview')), findsOneWidget);
      expect(find.textContaining('Blocked by scripts'), findsWidgets);
      expect(find.textContaining('Failed'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B05: 401 auth rejection and 429 rate limit show distinct plain titles and What to do',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('capture-row-managed_run:run-1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('ledger-filter-failed')));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('The AI service rejected this account'),
        findsWidgets,
      );
      expect(
        find.textContaining('This account hit its rate limit or quota'),
        findsWidgets,
      );

      // Open the 401 request inspector: shows What to do and copyable Error code.
      await tester.tap(
        find.textContaining('The AI service rejected this account').first,
      );
      await tester.pumpAndSettle();
      expect(find.text('What to do'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('ledger-inspector-error-code')),
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('ledger-inspector')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('ledger-inspector-error-code')),
        findsOneWidget,
      );
      // Failed filter remains visible beside the open inspector at 1440px.
      expect(find.byKey(const Key('ledger-filter-failed')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B05: 1024px auto-collapses session list when inspector opens and restores on close',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('capture-row-managed_run:run-1')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('capture-row-managed_run:run-1')));
      await tester.pumpAndSettle();

      // Open a request -> session list collapses so list and inspector fit side by side.
      await tester.tap(find.byKey(const Key('ledger-filter-blocked')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Blocked by script').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ledger-inspector')), findsOneWidget);
      expect(find.byKey(const Key('session-ledger-list')), findsOneWidget);
      expect(
        find.byKey(const Key('capture-row-managed_run:run-1')),
        findsNothing,
      );

      // Closing the inspector restores the session list.
      await tester.tap(find.byKey(const Key('ledger-inspector-close')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('capture-row-managed_run:run-1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B05: manual session list localizes Desktop app and path strip shows 5 nodes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const ViberMateApp(previewMode: true, preferChinese: false),
      );
      await tester.pumpAndSettle();

      // Session list localizes manual client_class instead of raw desktop_app.
      expect(find.textContaining('desktop_app'), findsNothing);
      expect(find.textContaining('Desktop app'), findsWidgets);

      // Selected session shows 5-node request path strip & state chip beside title.
      expect(find.byKey(const Key('capture-state-chip')), findsOneWidget);
      expect(
        find.byKey(const Key('capture-path-scripts-link')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('capture-path-service-link')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('capture-path-account-link')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('capture-path-exit-link')), findsOneWidget);
      expect(find.byKey(const Key('capture-path-routing-set')), findsOneWidget);

      // Conversation tab uses full width with no empty 360px side panel at rest.
      await tester.tap(find.text('Conversation'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reader-close-details')), findsNothing);
      expect(ViberMetrics.sidePanelWidth, 360);
      expect(tester.takeException(), isNull);
    },
  );
}
