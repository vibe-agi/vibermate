import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/api/control_api.dart';
import 'package:vibermate_app/core/api/control_failure.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/features/workbench/workbench_controller.dart';

void main() {
  final english = AppCopy.forLanguage(AppLanguage.english);
  final chinese = AppCopy.forLanguage(AppLanguage.simplifiedChinese);

  test('upgrade failure retains plain localized data preservation copy', () {
    expect(
      english('bootstrap.failure.storage_upgrade_incomplete'),
      'Data upgrade incomplete; original data retained',
    );
    expect(
      chinese('bootstrap.failure.storage_upgrade_incomplete'),
      '数据升级未完成，原数据保留',
    );
  });

  test('sentences from separate keys join without a space in Chinese', () {
    expect(
      chinese.sentences(['或更新 ViberMate。', '这台 Mac 上可以连接的版本：2.1.220。']),
      '或更新 ViberMate。这台 Mac 上可以连接的版本：2.1.220。',
    );
    expect(
      english.sentences(['Update ViberMate.', 'Versions: 2.1.220.']),
      'Update ViberMate. Versions: 2.1.220.',
    );
  });

  test('a path in the guide never breaks at its slashes', () {
    for (final language in AppLanguage.values) {
      final detail = AppCopy.forLanguage(language)('setup.command.detail');
      // A word joiner after each slash keeps ~/.local/bin on one line.
      expect(detail, contains('~/\u2060.local/\u2060bin'));
      expect(detail.replaceAll('\u2060', ''), contains('~/.local/bin'));
    }
  });

  test('English and Chinese copy catalogs reject missing public keys', () {
    expect(english('app.name'), 'ViberMate');
    expect(chinese('app.name'), 'ViberMate');
    expect(() => english('missing.public.key'), throwsAssertionError);
    expect(() => chinese('missing.public.key'), throwsAssertionError);
  });

  test('Chinese user-facing vocabulary follows the B04 glossary', () {
    expect(chinese('nav.captures'), '运行记录');
    expect(chinese('capture.empty'), '还没有运行记录');
    expect(chinese('capture.session'), 'Agent 会话');
    expect(chinese('exchange.attempt_one'), '{count} 次尝试');
    expect(chinese.plural('exchange.attempt', 1), '1 次尝试');
    expect(chinese('network.value.decryption.blind'), '内容未检查');
    expect(chinese('network.value.payload.opaque_tunnel'), '请求内容未检查');
    expect(chinese('common.revision'), '版本 {revision}');
    expect(chinese('updates.mismatch_detail'), contains('版本'));
    expect(chinese('updates.mismatch_detail'), isNot(contains('HTTPS')));
  });

  test('blind egress describes inspection, not encryption', () {
    expect(
      english('network.value.purpose.blind_tunnel'),
      'Uninspected forwarding',
    );
    expect(
      english('network.value.payload.opaque_tunnel'),
      'Payload not inspected',
    );
  });

  test('transport diagnosis distinguishes known stages from unknown', () {
    for (final copy in [english, chinese]) {
      final unknown = copy('exchange.failure.provider_transport_failed.title');
      for (final stage in [
        'dns',
        'tls',
        'profile',
        'handshake',
        'connection',
        'timeout',
      ]) {
        final prefix = 'exchange.failure.provider_transport_$stage';
        expect(copy('$prefix.title'), isNot(unknown));
        expect(copy('$prefix.action'), isNotEmpty);
      }
    }
    expect(
      english('exchange.failure.provider_transport_failed.title'),
      contains('unknown'),
    );
  });

  test('AppCopy.plural formats singular and plural counts in both locales', () {
    expect(english.plural('environment.routes', 1), '1 route');
    expect(english.plural('environment.routes', 3), '3 routes');
    expect(
      english.plural('environment.account.scope_count', 1),
      '1 account selected',
    );
    expect(
      english.plural('environment.account.scope_count', 2),
      '2 accounts selected',
    );
    expect(english.plural('conversations.turn_count', 1), '1 request');
    expect(english.plural('conversations.turn_count', 4), '4 requests');
    expect(english.plural('exchange.attempt', 1), '1 attempt');
    expect(english.plural('exchange.attempt', 2), '2 attempts');

    expect(chinese.plural('environment.routes', 1), '1 条路由');
    expect(chinese.plural('conversations.turn_count', 1), '1 次请求');
  });

  test(
    'AppCopy.localized resolves every known enum family and humanizes unknowns',
    () {
      final families = <String, List<String>>{
        'capture.state': [
          'created',
          'attached',
          'active',
          'finished',
          'revoked',
          'expired',
        ],
        'routes.protocol': [
          'anthropic_messages',
          'openai_responses',
          'openai_chat',
        ],
        'routes.account.kind': [
          'anthropic_api_key',
          'bearer_token',
          'codex_oauth',
        ],
        'exchange.stop': [
          'end_turn',
          'tool_use',
          'max_tokens',
          'refusal',
          'stop_sequence',
          'pause_turn',
          'model_context_window_exceeded',
          'incomplete',
        ],
        'exchange.projection.relationship': [
          'checkpoint',
          'incremental',
          'same_transcript',
        ],
        'network.approval.kind': [
          'network_ask',
          'client_root_ask',
          'tool_intent',
        ],
        'network.value.decision': ['allow', 'deny', 'ask'],
        'network.value.outcome': ['completed', 'failed', 'canceled'],
        'network.value.caller': ['core'],
      };
      for (final entry in families.entries) {
        for (final value in entry.value) {
          final key = '${entry.key}.$value';
          expect(english.maybe(key), isNotNull, reason: 'missing EN $key');
          expect(chinese.maybe(key), isNotNull, reason: 'missing ZH $key');
          expect(english.localized(entry.key, value), english(key));
          expect(chinese.localized(entry.key, value), chinese(key));
        }
      }
      expect(
        english.localized('capture.state', 'future_state'),
        'Future state',
      );
    },
  );

  test(
    'retired words, ampersands, and stale destinations stay out of visible copy',
    () {
      // Keys explicitly owned by B05 (sessions-5).
      const deferredOwners = <String>{
        'exchange.environment.frozen',
        'exchange.content.full',
        'exchange.projection',
        'exchange.evidence',
      };
      for (final key in AppCopy.keys) {
        final en = english(key);
        final zh = chinese(key);
        expect(
          en,
          isNot(contains(' & ')),
          reason: 'use "and" instead of "&" in $key',
        );
        expect(
          en.toLowerCase(),
          isNot(contains('traffic profile')),
          reason: 'retired term in $key',
        );
        expect(
          en,
          isNot(contains('Settings → Network exits')),
          reason: 'stale destination in $key',
        );
        expect(
          en,
          isNot(contains('Upstream services')),
          reason: 'retired destination in $key',
        );
        expect(
          zh,
          isNot(contains('凭证')),
          reason: 'use 凭据 instead of 凭证 in $key',
        );
        expect(
          zh,
          isNot(contains('智能体')),
          reason: 'use Agent instead of 智能体 in $key',
        );
        expect(
          zh,
          isNot(contains('Environment')),
          reason: 'untranslated Environment in $key',
        );
        expect(
          zh,
          isNot(contains('Exchange')),
          reason: 'untranslated Exchange in $key',
        );
        expect(
          zh,
          isNot(contains('修订')),
          reason: 'use 版本 instead of 修订 in $key',
        );
        if (!deferredOwners.contains(key)) {
          expect(
            zh,
            isNot(contains('Capture')),
            reason: 'untranslated Capture in $key',
          );
          expect(zh, isNot(contains('冻结')), reason: 'retired 冻结 in $key');
          expect(
            en.toLowerCase(),
            isNot(contains('frozen')),
            reason: 'retired frozen in $key',
          );
        }
      }
    },
  );

  test(
    'ControlFailure.from maps every known runtime reason code to localized copy',
    () {
      const reasonCodes = <String>[
        'environment_upstream_stale',
        'environment_chatgpt_plan_native_only',
        'environment_translation_unavailable',
        'environment_system_owned',
        'environment_not_found',
        'environment_unavailable',
        'environment_projection_unavailable',
        'environment_client_tool_access_unsupported',
        'manual_capture_not_active',
        'code_library_conflict',
        'code_library_not_found',
        'code_library_unavailable',
        'egress_profile_conflict',
        'egress_profile_not_found',
        'egress_profile_unavailable',
        'provider_account_unavailable',
        'provider_account_scope_mismatch',
        'provider_account_in_use',
        'provider_account_busy',
        'provider_account_conflict',
        'provider_account_disabled',
        'provider_account_credential_unavailable',
        'provider_account_not_found',
        'upstream_endpoint_not_found',
        'upstream_endpoint_conflict',
        'revision_conflict',
        'environment_preview_stale',
        'environment_draft_not_found',
        'dry_run_flow_not_matched',
        'dry_run_input_invalid',
        'dry_run_environment_disabled',
        'dry_run_selector_failed',
        'dry_run_transform_failed',
        'invalid_control_request',
        'credential_reconnect_required',
        'credential_refresh_failed',
        'control_unauthorized',
        'server_admin_session_expired',
      ];
      for (final code in reasonCodes) {
        final failure = ControlFailure.from(
          ControlProblem(status: 422, reasonCode: code, messageKey: 'unused'),
        );
        expect(
          failure.messageKey,
          isNot('error.control_result_unknown'),
          reason: 'unmapped runtime reason code $code',
        );
        expect(
          english.maybe(failure.messageKey),
          isNotNull,
          reason: 'missing EN for $code',
        );
        expect(
          chinese.maybe(failure.messageKey),
          isNotNull,
          reason: 'missing ZH for $code',
        );
      }
    },
  );
}
