import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/app/vibermate_app.dart';
import 'package:vibermate_app/core/bootstrap/platform_runtime.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';

void main() {
  test(
    'missing desktop sidecar maps to a stable repair-required error',
    () async {
      await expectLater(
        connectPlatformRuntime(daemonPath: '/missing/vibermated'),
        throwsA(
          isA<RuntimeConnectionException>().having(
            (error) => error.message,
            'message',
            'desktop_sidecar_unavailable',
          ),
        ),
      );
    },
    skip: kIsWeb,
  );

  testWidgets('Preview workbench starts with real capture hierarchy', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ViberMateApp(previewMode: true, preferChinese: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('RUNNING NOW'), findsOneWidget);
    final listScrollable = find.descendant(
      of: find.descendant(
        of: find.byKey(const Key('capture-master')),
        matching: find.byType(ListView),
      ),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('HISTORY'),
      200,
      scrollable: listScrollable,
    );
    expect(find.text('HISTORY'), findsOneWidget);
    await tester.drag(listScrollable, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('Claude Code'), findsWidgets);

    await tester.tap(find.text('Claude Code').first);
    await tester.pumpAndSettle();
    // A session opens on its request ledger; the conversation is one tap away.
    expect(find.byKey(const Key('session-ledger-list')), findsOneWidget);
    await tester.tap(find.text('Conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Session conversation'), findsOneWidget);
    expect(find.byKey(const Key('capture-showing-picker')), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune).first);
    await tester.pumpAndSettle();
    expect(find.text('Routing'), findsWidgets);
    expect(find.text('Work'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'missing packaged sidecar gives repair guidance instead of retry',
    (tester) async {
      const rawPath = '/Applications/ViberMate.app/Contents/MacOS/vibermated';
      for (final scenario in const [
        (
          chinese: false,
          message: 'ViberMate is incomplete. Reinstall or rebuild the App.',
          retry: 'Retry',
        ),
        (
          chinese: true,
          message: 'ViberMate 安装不完整。请重新安装或重新构建 App。',
          retry: '重试',
        ),
      ]) {
        await tester.pumpWidget(
          ViberMateApp(
            previewMode: false,
            preferChinese: scenario.chinese,
            preferencesStore: MemoryWorkbenchPreferencesStore(),
            runtimeConnector: ({RuntimeLoginAttempt? login}) async {
              throw const RuntimeConnectionException(
                'desktop_sidecar_unavailable',
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(scenario.message), findsOneWidget);
        expect(find.textContaining(rawPath), findsNothing);
        expect(find.text(scenario.retry), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );

  testWidgets('Root reset startup failure has bilingual recovery guidance', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final scenario in const [
      (chinese: false, text: 'Root replacement could not recover safely.'),
      (chinese: true, text: '根证书更换无法安全恢复。'),
    ]) {
      await tester.pumpWidget(
        ViberMateApp(
          previewMode: false,
          preferChinese: scenario.chinese,
          preferencesStore: MemoryWorkbenchPreferencesStore(),
          runtimeConnector: ({RuntimeLoginAttempt? login}) async {
            throw const RuntimeConnectionException('root_reset_failed');
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining(scenario.text), findsOneWidget);
      expect(find.textContaining('root_reset_failed'), findsNothing);
      expect(find.byIcon(Icons.refresh), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets(
    'Keychain startup failure keeps credentials safe in both languages',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final scenario in const [
        (
          chinese: false,
          action: 'Keychain Access',
          scope: 'signed installed build',
          retained: 'Do not delete Keychain items or local data',
        ),
        (
          chinese: true,
          action: '钥匙串访问',
          scope: '已签名的安装版',
          retained: '不要删除钥匙串项目或本地数据',
        ),
      ]) {
        await tester.pumpWidget(
          ViberMateApp(
            previewMode: false,
            preferChinese: scenario.chinese,
            preferencesStore: MemoryWorkbenchPreferencesStore(),
            runtimeConnector: ({RuntimeLoginAttempt? login}) async {
              throw const RuntimeConnectionException(
                'secret_store_unavailable',
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining(scenario.action), findsOneWidget);
        expect(find.textContaining(scenario.scope), findsOneWidget);
        expect(find.textContaining(scenario.retained), findsOneWidget);
        expect(find.textContaining('secret_store_unavailable'), findsNothing);
        expect(find.byIcon(Icons.refresh), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );
}
