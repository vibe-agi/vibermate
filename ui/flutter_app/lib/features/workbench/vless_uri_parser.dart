import 'dart:convert';

import '../../core/i18n/app_copy.dart';

/// Local parser for VLESS node links matching `internal/vlessprofile/profile.go`
/// (`parseURI`), plus SOCKS5 and direct-domain validators matching
/// `internal/egressnetwork/{policy.go,domains.go}`.
///
/// Never includes secret components (UUID, key, shortId, password) in any
/// returned summary or error message.
enum VlessUriErrorKind {
  notVless,
  unsupportedTransport,
  unsupportedField,
  missingEncryption,
  invalid,
}

sealed class VlessUriParseResult {
  const VlessUriParseResult();
}

final class VlessUriValid extends VlessUriParseResult {
  const VlessUriValid({
    required this.host,
    required this.port,
    required this.security,
    required this.sni,
    required this.flow,
  });

  final String host;
  final int port;
  final String security;
  final String sni;
  final String flow;

  /// Non-secret read-back shown under the link field after paste.
  String summary(AppCopy copy) {
    final hostPort = host.contains(':') ? '[$host]:$port' : '$host:$port';
    final securityLabel = security == 'reality'
        ? 'REALITY + Vision'
        : sni.isNotEmpty
        ? 'TLS · SNI $sni'
        : 'TLS';
    return copy.format('environment.egress.vless.summary', {
      'host': hostPort,
      'security': securityLabel,
    });
  }
}

final class VlessUriInvalid extends VlessUriParseResult {
  const VlessUriInvalid(this.kind, {this.detail});

  final VlessUriErrorKind kind;
  final String? detail;

  String message(AppCopy copy) {
    final primary = switch (kind) {
      VlessUriErrorKind.notVless => copy(
        'environment.egress.vless.error.not_vless',
      ),
      VlessUriErrorKind.unsupportedTransport => copy.format(
        'environment.egress.vless.error.transport',
        {'transport': detail ?? ''},
      ),
      VlessUriErrorKind.unsupportedField => copy.format(
        'environment.egress.vless.error.field',
        {'field': detail ?? ''},
      ),
      VlessUriErrorKind.missingEncryption => copy(
        'environment.egress.vless.error.encryption',
      ),
      VlessUriErrorKind.invalid => copy('environment.egress.validation.vless'),
    };
    if (kind == VlessUriErrorKind.invalid) return primary;
    return '$primary ${copy('environment.egress.vless.workaround')}';
  }
}

const _allowedVlessQueryKeys = <String>{
  'type',
  'security',
  'encryption',
  'flow',
  'sni',
  'serverName',
  'pbk',
  'publicKey',
  'password',
  'sid',
  'shortId',
  'fp',
  'fingerprint',
  'spx',
};

const _tlsDisallowedVlessKeys = <String>{
  'pbk',
  'publicKey',
  'password',
  'sid',
  'shortId',
  'spx',
};

const _allowedFingerprints = <String>{
  'chrome',
  'firefox',
  'safari',
  'ios',
  'android',
  'edge',
  '360',
  'qq',
  'random',
  'randomized',
};

const _transportDisplayNames = <String, String>{
  'ws': 'WebSocket',
  'grpc': 'gRPC',
  'h2': 'HTTP/2',
  'http': 'HTTP',
  'httpupgrade': 'HTTPUpgrade',
  'xhttp': 'XHTTP',
  'splithttp': 'SplitHTTP',
  'kcp': 'mKCP',
  'quic': 'QUIC',
};

VlessUriParseResult parseVlessUri(String input) {
  final raw = input.trim();
  if (raw.isEmpty ||
      utf8.encode(raw).length > 16384 ||
      raw.contains('\r') ||
      raw.contains('\n') ||
      raw.contains('\x00')) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final schemeEnd = raw.indexOf('://');
  if (schemeEnd <= 0) {
    return const VlessUriInvalid(VlessUriErrorKind.notVless);
  }
  final scheme = raw.substring(0, schemeEnd).toLowerCase();
  if (scheme != 'vless') {
    return const VlessUriInvalid(VlessUriErrorKind.notVless);
  }
  // Check raw structure directly so Dart's Uri doesn't normalize away invalid
  // paths or duplicate query parameters differently from Go's net/url.
  final withoutFragment = raw.contains('#')
      ? raw.substring(0, raw.indexOf('#'))
      : raw;
  final afterScheme = withoutFragment.substring(schemeEnd + 3);
  final queryStart = afterScheme.indexOf('?');
  final authorityAndPath = queryStart >= 0
      ? afterScheme.substring(0, queryStart)
      : afterScheme;
  final rawQuery = queryStart >= 0 ? afterScheme.substring(queryStart + 1) : '';
  if (authorityAndPath.contains('/')) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final atIndex = authorityAndPath.lastIndexOf('@');
  if (atIndex <= 0) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final userInfo = authorityAndPath.substring(0, atIndex);
  if (userInfo.contains(':')) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final hostPortRaw = authorityAndPath.substring(atIndex + 1);
  if (hostPortRaw.isEmpty) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }

  // Parse query manually to mirror Go's url.ParseQuery (rejecting `;` or
  // malformed percent-escapes and preserving duplicates).
  final query = <String, List<String>>{};
  if (rawQuery.isNotEmpty) {
    for (final part in rawQuery.split('&')) {
      if (part.isEmpty) continue;
      if (part.contains(';')) {
        return const VlessUriInvalid(VlessUriErrorKind.invalid);
      }
      final eq = part.indexOf('=');
      final rawKey = eq >= 0 ? part.substring(0, eq) : part;
      final rawValue = eq >= 0 ? part.substring(eq + 1) : '';
      String key;
      String value;
      try {
        key = Uri.decodeQueryComponent(rawKey);
        value = Uri.decodeQueryComponent(rawValue);
      } on Object {
        return const VlessUriInvalid(VlessUriErrorKind.invalid);
      }
      query.putIfAbsent(key, () => <String>[]).add(value);
    }
  }

  for (final entry in query.entries) {
    if (entry.value.length != 1) {
      return const VlessUriInvalid(VlessUriErrorKind.invalid);
    }
  }

  // Check transport first so type=ws/grpc gives the named transport message
  // even when the link also includes transport-specific parameters like path.
  final transport = query['type']?.single ?? '';
  if (transport.isNotEmpty && transport != 'tcp' && transport != 'raw') {
    final label = _transportDisplayNames[transport.toLowerCase()] ?? transport;
    return VlessUriInvalid(
      VlessUriErrorKind.unsupportedTransport,
      detail: label,
    );
  }

  for (final key in query.keys) {
    if (!_allowedVlessQueryKeys.contains(key)) {
      return VlessUriInvalid(VlessUriErrorKind.unsupportedField, detail: key);
    }
  }

  final security = query['security']?.single ?? '';
  if (security != 'reality' && security != 'tls') {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final encryption = query['encryption']?.single ?? '';
  if (encryption != 'none') {
    return const VlessUriInvalid(VlessUriErrorKind.missingEncryption);
  }
  if (security == 'tls') {
    for (final key in _tlsDisallowedVlessKeys) {
      if (query.containsKey(key)) {
        return VlessUriInvalid(VlessUriErrorKind.unsupportedField, detail: key);
      }
    }
  }

  String? alias(List<String> names) {
    var value = '';
    for (final name in names) {
      final next = query[name]?.single ?? '';
      if (next.isNotEmpty) {
        if (value.isNotEmpty && next != value) return null;
        value = next;
      }
    }
    return value;
  }

  final key = alias(const ['pbk', 'publicKey', 'password']);
  final sniRaw = alias(const ['sni', 'serverName']);
  final sid = alias(const ['sid', 'shortId']);
  final fpRaw = alias(const ['fp', 'fingerprint']);
  if (key == null || sniRaw == null || sid == null || fpRaw == null) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }

  final split = _splitHostPortStrict(hostPortRaw);
  if (split == null) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final host = _canonicalHost(split.host);
  if (host == null) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final sniCandidate = (security == 'tls' && sniRaw.isEmpty) ? host : sniRaw;
  final sni = _canonicalHost(sniCandidate);
  if (sni == null) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }

  String decodedUser;
  try {
    decodedUser = Uri.decodeComponent(userInfo);
  } on Object {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }
  final uuid = decodedUser.toLowerCase();
  if (!_isValidUuid(uuid)) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }

  if (security == 'reality') {
    if (!_isValidRawBase64Url32(key)) {
      return const VlessUriInvalid(VlessUriErrorKind.invalid);
    }
  }
  if (!_isValidHexMaxBytes(sid, 8)) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }

  final fp = fpRaw.isEmpty ? 'chrome' : fpRaw;
  if (!_allowedFingerprints.contains(fp)) {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }

  var flow = query['flow']?.single ?? '';
  if (flow.isEmpty && security == 'reality') {
    flow = 'xtls-rprx-vision';
  }
  if (flow.isNotEmpty &&
      flow != 'xtls-rprx-vision' &&
      flow != 'xtls-rprx-vision-udp443') {
    return const VlessUriInvalid(VlessUriErrorKind.invalid);
  }

  return VlessUriValid(
    host: host,
    port: split.port,
    security: security,
    sni: sni,
    flow: flow,
  );
}

enum Socks5ProxyInputStatus { valid, httpScheme, invalid }

final class Socks5ProxyInput {
  const Socks5ProxyInput({
    required this.status,
    this.endpoint = '',
    this.wasSocks5h = false,
  });

  final Socks5ProxyInputStatus status;
  final String endpoint;
  final bool wasSocks5h;
}

/// Validates and normalizes a SOCKS5 proxy address: strips leading `socks5://`
/// or `socks5h://`, explicitly detects `http://`/`https://`, and mirrors Go's
/// `normalizeEndpoint` (`host:port`, bracketed IPv6, no `/`, port 1..65535).
Socks5ProxyInput parseSocks5ProxyInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      utf8.encode(trimmed).length > 2048 ||
      _hasControlChars(trimmed)) {
    return const Socks5ProxyInput(status: Socks5ProxyInputStatus.invalid);
  }
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return const Socks5ProxyInput(status: Socks5ProxyInputStatus.httpScheme);
  }
  var value = trimmed;
  var wasSocks5h = false;
  if (lower.startsWith('socks5h://')) {
    value = trimmed.substring('socks5h://'.length);
    wasSocks5h = true;
  } else if (lower.startsWith('socks5://')) {
    value = trimmed.substring('socks5://'.length);
  } else if (value.contains('://')) {
    return const Socks5ProxyInput(status: Socks5ProxyInputStatus.invalid);
  }
  if (value.contains('/') || value.contains('@') || value.contains('?')) {
    return const Socks5ProxyInput(status: Socks5ProxyInputStatus.invalid);
  }
  final split = _splitHostPortStrict(value);
  if (split == null) {
    return const Socks5ProxyInput(status: Socks5ProxyInputStatus.invalid);
  }
  final host = _canonicalHost(split.host);
  if (host == null) {
    return const Socks5ProxyInput(status: Socks5ProxyInputStatus.invalid);
  }
  final normalized = host.contains(':')
      ? '[$host]:${split.port}'
      : '$host:${split.port}';
  return Socks5ProxyInput(
    status: Socks5ProxyInputStatus.valid,
    endpoint: normalized,
    wasSocks5h: wasSocks5h,
  );
}

/// Validates the Direct domains textarea against `internal/egressnetwork/domains.go`:
/// one domain per line, optional `*.` prefix, valid DNS name, no IP addresses,
/// schemes, ports, or paths, total <= 16 KiB.
bool isValidDirectDomainsInput(String raw) {
  if (utf8.encode(raw).length > 16384) return false;
  for (final line in raw.split('\n')) {
    var trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('*.')) {
      trimmed = trimmed.substring(2);
    }
    if (trimmed.isEmpty ||
        trimmed.contains('://') ||
        trimmed.contains('/') ||
        trimmed.contains(':') ||
        trimmed.contains('*') ||
        trimmed.contains(' ')) {
      return false;
    }
    final host = _canonicalHost(trimmed);
    if (host == null || _isIpLiteral(host)) {
      return false;
    }
  }
  return true;
}

({String host, int port})? _splitHostPortStrict(String value) {
  String host;
  String rawPort;
  if (value.startsWith('[')) {
    final close = value.indexOf(']');
    if (close < 2 || close + 2 > value.length || value[close + 1] != ':') {
      return null;
    }
    host = value.substring(1, close);
    rawPort = value.substring(close + 2);
    if (!_isIpv6Literal(host)) return null;
  } else {
    final colon = value.indexOf(':');
    if (colon <= 0 || colon != value.lastIndexOf(':')) return null;
    host = value.substring(0, colon);
    rawPort = value.substring(colon + 1);
  }
  if (host.isEmpty || rawPort.isEmpty) return null;
  final port = int.tryParse(rawPort);
  if (port == null || port < 1 || port > 65535 || port.toString() != rawPort) {
    return null;
  }
  return (host: host, port: port);
}

String? _canonicalHost(String raw) {
  if (raw.isEmpty || raw.contains('%') || _hasControlChars(raw)) return null;
  if (_isIpv4Literal(raw)) {
    return raw;
  }
  if (_isIpv6Literal(raw)) {
    return raw.toLowerCase();
  }
  var value = raw;
  if (value.endsWith('.')) {
    value = value.substring(0, value.length - 1);
  }
  value = value.toLowerCase();
  if (!_isValidDnsName(value)) return null;
  return value;
}

bool _isIpLiteral(String value) =>
    _isIpv4Literal(value) || _isIpv6Literal(value);

bool _isIpv4Literal(String value) {
  final parts = value.split('.');
  if (parts.length != 4) return false;
  for (final part in parts) {
    if (part.isEmpty || part.length > 3) return false;
    if (part.length > 1 && part.startsWith('0')) return false;
    final n = int.tryParse(part);
    if (n == null || n < 0 || n > 255) return false;
  }
  return true;
}

bool _isIpv6Literal(String value) {
  if (!value.contains(':')) return false;
  try {
    Uri.parseIPv6Address(value);
    return true;
  } on FormatException {
    return false;
  }
}

bool _isValidDnsName(String value) {
  if (value.isEmpty || value.length > 253) return false;
  final labels = value.split('.');
  for (final label in labels) {
    if (label.isEmpty || label.length > 63) return false;
    if (label.startsWith('-') || label.endsWith('-')) return false;
    for (final unit in label.codeUnits) {
      final isDigit = unit >= 0x30 && unit <= 0x39;
      final isLower = unit >= 0x61 && unit <= 0x7A;
      final isDash = unit == 0x2D;
      if (!isDigit && !isLower && !isDash) return false;
    }
  }
  // Reject all-numeric last label only if it looks like an invalid IPv4.
  return true;
}

bool _isValidUuid(String value) {
  if (value.length != 36) return false;
  if (value[8] != '-' ||
      value[13] != '-' ||
      value[18] != '-' ||
      value[23] != '-') {
    return false;
  }
  final hex = value.replaceAll('-', '');
  if (hex.length != 32) return false;
  return _isHex(hex);
}

bool _isValidHexMaxBytes(String value, int maxBytes) {
  if (value.length.isOdd || value.length > maxBytes * 2) return false;
  return _isHex(value);
}

bool _isHex(String value) {
  for (final unit in value.codeUnits) {
    final isDigit = unit >= 0x30 && unit <= 0x39;
    final isLower = unit >= 0x61 && unit <= 0x66;
    final isUpper = unit >= 0x41 && unit <= 0x46;
    if (!isDigit && !isLower && !isUpper) return false;
  }
  return true;
}

bool _isValidRawBase64Url32(String value) {
  if (value.isEmpty || value.contains('=')) return false;
  for (final unit in value.codeUnits) {
    final ok =
        (unit >= 0x41 && unit <= 0x5A) ||
        (unit >= 0x61 && unit <= 0x7A) ||
        (unit >= 0x30 && unit <= 0x39) ||
        unit == 0x2D ||
        unit == 0x5F;
    if (!ok) return false;
  }
  final mod = value.length % 4;
  if (mod == 1) return false;
  final padded = mod == 0
      ? value
      : value.padRight(value.length + (4 - mod), '=');
  try {
    return base64Url.decode(padded).length == 32;
  } on FormatException {
    return false;
  }
}

bool _hasControlChars(String value) {
  for (final rune in value.runes) {
    if (rune < 0x20 || rune == 0x7F) return true;
  }
  return false;
}
