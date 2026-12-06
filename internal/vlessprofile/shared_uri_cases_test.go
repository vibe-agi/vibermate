package vlessprofile

import "testing"

// Shared table of VLESS node link test cases kept in step with
// ui/flutter_app/test/vless_uri_parser_test.dart (`network-exits-beginner-1`).
// The local Dart parser must never accept a link that Go parseURI rejects.
func TestParseURISharedTable(t *testing.T) {
	t.Parallel()
	const validUUID = "11111111-2222-4333-8444-555555555555"
	const validKey = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" // 32 zero bytes raw base64url
	cases := []struct {
		name string
		uri  string
		ok   bool
	}{
		{
			name: "valid_tls_tcp",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&type=tcp&sni=tokyo.example.com&fp=chrome",
			ok:   true,
		},
		{
			name: "valid_tls_default_sni_and_raw",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&type=raw",
			ok:   true,
		},
		{
			name: "valid_reality_vision",
			uri:  "vless://" + validUUID + "@203.0.113.10:443?security=reality&encryption=none&type=tcp&sni=www.example.com&pbk=" + validKey + "&sid=01ab&fp=firefox&flow=xtls-rprx-vision",
			ok:   true,
		},
		{
			name: "valid_reality_default_flow_and_ipv6",
			uri:  "vless://" + validUUID + "@[2001:db8::1]:8443?security=reality&encryption=none&sni=cdn.example.com&publicKey=" + validKey,
			ok:   true,
		},
		{
			name: "reject_subscription_https",
			uri:  "https://sub.example.com/vless-nodes",
			ok:   false,
		},
		{
			name: "reject_vmess_scheme",
			uri:  "vmess://eyJhZGQiOiJleGFtcGxlLmNvbSJ9",
			ok:   false,
		},
		{
			name: "reject_trojan_scheme",
			uri:  "trojan://secret@example.com:443?security=tls",
			ok:   false,
		},
		{
			name: "reject_websocket_transport",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&type=ws&path=/ws",
			ok:   false,
		},
		{
			name: "reject_grpc_transport",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&type=grpc",
			ok:   false,
		},
		{
			name: "reject_unknown_field_allowInsecure",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&type=tcp&allowInsecure=1",
			ok:   false,
		},
		{
			name: "reject_tls_with_reality_key",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&type=tcp&pbk=" + validKey,
			ok:   false,
		},
		{
			name: "reject_missing_encryption_none",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&type=tcp",
			ok:   false,
		},
		{
			name: "reject_bad_uuid",
			uri:  "vless://not-a-uuid@tokyo.example.com:443?security=tls&encryption=none&type=tcp",
			ok:   false,
		},
		{
			name: "reject_missing_port",
			uri:  "vless://" + validUUID + "@tokyo.example.com?security=tls&encryption=none&type=tcp",
			ok:   false,
		},
		{
			name: "reject_nonempty_path",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443/extra?security=tls&encryption=none&type=tcp",
			ok:   false,
		},
		{
			name: "reject_bad_flow",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&type=tcp&flow=xtls-rprx-direct",
			ok:   false,
		},
		{
			name: "reject_reality_short_key",
			uri:  "vless://" + validUUID + "@203.0.113.10:443?security=reality&encryption=none&sni=www.example.com&pbk=short",
			ok:   false,
		},
		{
			name: "reject_bad_fingerprint",
			uri:  "vless://" + validUUID + "@tokyo.example.com:443?security=tls&encryption=none&fp=curl",
			ok:   false,
		},
	}

	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			t.Parallel()
			_, err := parseURI(tc.uri)
			if tc.ok && err != nil {
				t.Fatalf("parseURI(%q) unexpectedly failed: %v", tc.name, err)
			}
			if !tc.ok && err == nil {
				t.Fatalf("parseURI(%q) unexpectedly succeeded", tc.name)
			}
		})
	}
}
