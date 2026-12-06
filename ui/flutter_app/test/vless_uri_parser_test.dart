import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';
import 'package:vibermate_app/features/workbench/vless_uri_parser.dart';

void main() {
  final copy = AppCopy.forLanguage(AppLanguage.english);
  const validUuid = '11111111-2222-4333-8444-555555555555';
  const validKey = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

  // Shared table kept in step with internal/vlessprofile/shared_uri_cases_test.go.
  final sharedCases = <({String name, String uri, bool ok, VlessUriErrorKind? kind})>[
    (
      name: 'valid_tls_tcp',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=tcp&sni=tokyo.example.com&fp=chrome',
      ok: true,
      kind: null,
    ),
    (
      name: 'valid_tls_default_sni_and_raw',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=raw',
      ok: true,
      kind: null,
    ),
    (
      name: 'valid_reality_vision',
      uri:
          'vless://$validUuid@203.0.113.10:443?security=reality&encryption=none&type=tcp&sni=www.example.com&pbk=$validKey&sid=01ab&fp=firefox&flow=xtls-rprx-vision',
      ok: true,
      kind: null,
    ),
    (
      name: 'valid_reality_default_flow_and_ipv6',
      uri:
          'vless://$validUuid@[2001:db8::1]:8443?security=reality&encryption=none&sni=cdn.example.com&publicKey=$validKey',
      ok: true,
      kind: null,
    ),
    (
      name: 'reject_subscription_https',
      uri: 'https://sub.example.com/vless-nodes',
      ok: false,
      kind: VlessUriErrorKind.notVless,
    ),
    (
      name: 'reject_vmess_scheme',
      uri: 'vmess://eyJhZGQiOiJleGFtcGxlLmNvbSJ9',
      ok: false,
      kind: VlessUriErrorKind.notVless,
    ),
    (
      name: 'reject_trojan_scheme',
      uri: 'trojan://secret@example.com:443?security=tls',
      ok: false,
      kind: VlessUriErrorKind.notVless,
    ),
    (
      name: 'reject_websocket_transport',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=ws&path=/ws',
      ok: false,
      kind: VlessUriErrorKind.unsupportedTransport,
    ),
    (
      name: 'reject_grpc_transport',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=grpc',
      ok: false,
      kind: VlessUriErrorKind.unsupportedTransport,
    ),
    (
      name: 'reject_unknown_field_allowInsecure',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=tcp&allowInsecure=1',
      ok: false,
      kind: VlessUriErrorKind.unsupportedField,
    ),
    (
      name: 'reject_tls_with_reality_key',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=tcp&pbk=$validKey',
      ok: false,
      kind: VlessUriErrorKind.unsupportedField,
    ),
    (
      name: 'reject_missing_encryption_none',
      uri: 'vless://$validUuid@tokyo.example.com:443?security=tls&type=tcp',
      ok: false,
      kind: VlessUriErrorKind.missingEncryption,
    ),
    (
      name: 'reject_bad_uuid',
      uri:
          'vless://not-a-uuid@tokyo.example.com:443?security=tls&encryption=none&type=tcp',
      ok: false,
      kind: VlessUriErrorKind.invalid,
    ),
    (
      name: 'reject_missing_port',
      uri:
          'vless://$validUuid@tokyo.example.com?security=tls&encryption=none&type=tcp',
      ok: false,
      kind: VlessUriErrorKind.invalid,
    ),
    (
      name: 'reject_nonempty_path',
      uri:
          'vless://$validUuid@tokyo.example.com:443/extra?security=tls&encryption=none&type=tcp',
      ok: false,
      kind: VlessUriErrorKind.invalid,
    ),
    (
      name: 'reject_bad_flow',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=tcp&flow=xtls-rprx-direct',
      ok: false,
      kind: VlessUriErrorKind.invalid,
    ),
    (
      name: 'reject_reality_short_key',
      uri:
          'vless://$validUuid@203.0.113.10:443?security=reality&encryption=none&sni=www.example.com&pbk=short',
      ok: false,
      kind: VlessUriErrorKind.invalid,
    ),
    (
      name: 'reject_bad_fingerprint',
      uri:
          'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&fp=curl',
      ok: false,
      kind: VlessUriErrorKind.invalid,
    ),
  ];

  group('VLESS URI shared parser table', () {
    for (final tc in sharedCases) {
      test(tc.name, () {
        final result = parseVlessUri(tc.uri);
        if (tc.ok) {
          expect(result, isA<VlessUriValid>());
          final summary = (result as VlessUriValid).summary(copy);
          expect(summary, isNot(contains(validUuid)));
          expect(summary, isNot(contains(validKey)));
        } else {
          expect(result, isA<VlessUriInvalid>());
          final invalid = result as VlessUriInvalid;
          expect(invalid.kind, tc.kind);
          final message = invalid.message(copy);
          expect(message, isNot(contains(validUuid)));
          expect(message, isNot(contains(validKey)));
        }
      });
    }

    test('read-back formats TLS SNI and REALITY + Vision honestly', () {
      final tls =
          parseVlessUri(
                'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=tcp&sni=tokyo.example.com',
              )
              as VlessUriValid;
      expect(
        tls.summary(copy),
        'tokyo.example.com:443 · TLS · SNI tokyo.example.com',
      );

      final reality =
          parseVlessUri(
                'vless://$validUuid@203.0.113.10:443?security=reality&encryption=none&type=tcp&sni=www.example.com&pbk=$validKey',
              )
              as VlessUriValid;
      expect(reality.summary(copy), '203.0.113.10:443 · REALITY + Vision');
    });

    test('WebSocket error names WebSocket and includes SOCKS5 workaround', () {
      final invalid =
          parseVlessUri(
                'vless://$validUuid@tokyo.example.com:443?security=tls&encryption=none&type=ws',
              )
              as VlessUriInvalid;
      final msg = invalid.message(copy);
      expect(msg, contains('WebSocket'));
      expect(msg, contains('SOCKS5'));
    });
  });

  group('SOCKS5 proxy input parser', () {
    test('strips socks5:// and socks5h:// and flags http://', () {
      final s5 = parseSocks5ProxyInput('socks5://127.0.0.1:7890');
      expect(s5.status, Socks5ProxyInputStatus.valid);
      expect(s5.endpoint, '127.0.0.1:7890');
      expect(s5.wasSocks5h, isFalse);

      final s5h = parseSocks5ProxyInput('socks5h://[::1]:1080');
      expect(s5h.status, Socks5ProxyInputStatus.valid);
      expect(s5h.endpoint, '[::1]:1080');
      expect(s5h.wasSocks5h, isTrue);

      final http = parseSocks5ProxyInput('http://127.0.0.1:7890');
      expect(http.status, Socks5ProxyInputStatus.httpScheme);

      final https = parseSocks5ProxyInput('https://127.0.0.1:7890');
      expect(https.status, Socks5ProxyInputStatus.httpScheme);

      expect(
        parseSocks5ProxyInput('127.0.0.1:7890/path').status,
        Socks5ProxyInputStatus.invalid,
      );
      expect(
        parseSocks5ProxyInput('::1:7890').status,
        Socks5ProxyInputStatus.invalid,
      );
      expect(
        parseSocks5ProxyInput('127.0.0.1:0').status,
        Socks5ProxyInputStatus.invalid,
      );
      expect(
        parseSocks5ProxyInput('127.0.0.1:70000').status,
        Socks5ProxyInputStatus.invalid,
      );
    });
  });

  group('Direct domains validator', () {
    test(
      'accepts bare and wildcard domains and rejects IPs, schemes, ports, paths',
      () {
        expect(isValidDirectDomainsInput(''), isTrue);
        expect(
          isValidDirectDomainsInput('example.com\n*.corp.example.com'),
          isTrue,
        );
        expect(isValidDirectDomainsInput('127.0.0.1'), isFalse);
        expect(isValidDirectDomainsInput('https://example.com'), isFalse);
        expect(isValidDirectDomainsInput('example.com:443'), isFalse);
        expect(isValidDirectDomainsInput('example.com/api'), isFalse);
      },
    );
  });
}
