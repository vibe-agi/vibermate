import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'provider_origin.dart';
import 'content_cursor.dart';

typedef JsonObject = Map<String, Object?>;

/// Safe description of one immutable VLESS revision. No private material.
final class VlessProfileDescription {
  const VlessProfileDescription._(this.security, this.trustMode);
  final String security;
  final String? trustMode;

  factory VlessProfileDescription.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'security'},
      optional: const {'trustMode'},
    );
    final security = requireString(value, 'security', path);
    final mode = value['trustMode'];
    if ((security == 'reality' && !value.containsKey('trustMode')) ||
        (security == 'tls' && (mode == 'system' || mode == 'custom_ca'))) {
      return VlessProfileDescription._(security, mode as String?);
    }
    throw const ControlContractException('VLESS settings are invalid');
  }
}

/// Private dialog input; only HttpControlApi serializes it.
final class VlessTLSImportOptions {
  const VlessTLSImportOptions.system() : mode = 'system', caPem = null;
  const VlessTLSImportOptions.customCA(String pem)
    : mode = 'custom_ca',
      caPem = pem;
  final String mode;
  final String? caPem;
  @override
  String toString() => 'VlessTLSImportOptions(redacted)';
}

/// Sanitized outcome of a TCP+TLS handshake test through an exit.
final class EgressTestOutcome {
  const EgressTestOutcome({
    required this.ok,
    this.latencyMs,
    this.errorClass,
    this.proxyEndpoint,
  });

  final bool ok;
  final int? latencyMs;
  final String? errorClass;
  final String? proxyEndpoint;

  factory EgressTestOutcome.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'ok'},
      optional: const {'latencyMs', 'errorClass', 'proxyEndpoint'},
    );
    return EgressTestOutcome(
      ok: requireBoolean(value, 'ok', path),
      latencyMs: optionalInteger(value, 'latencyMs', path),
      errorClass: optionalString(value, 'errorClass', path),
      proxyEndpoint: optionalString(value, 'proxyEndpoint', path),
    );
  }
}

/// Private input for testing an unsaved or edited VLESS node before Save.
final class VlessTestInput {
  const VlessTestInput({
    this.egressId,
    this.expectedRevision,
    this.uri = '',
    this.tls,
    required this.resolver,
    this.directDomains = '',
  });

  final String? egressId;
  final int? expectedRevision;
  final String uri;
  final VlessTLSImportOptions? tls;
  final TrafficResolverPolicy resolver;
  final String directDomains;

  @override
  String toString() => 'VlessTestInput(redacted)';
}

final class ProductUpdateMetadata {
  const ProductUpdateMetadata({
    required this.checkedAt,
    required this.tag,
    required this.name,
    required this.url,
    required this.publishedAt,
  });
  final DateTime checkedAt;
  final String tag;
  final String name;
  final Uri url;
  final DateTime publishedAt;
  factory ProductUpdateMetadata.fromJson(Object? json) {
    const path = 'productUpdate';
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'checkedAt', 'release'});
    final release = requireObject(value['release'], '$path.release');
    requireFields(
      release,
      '$path.release',
      required: const {'tag', 'name', 'url', 'publishedAt'},
    );
    final tag = requireString(release, 'tag', '$path.release');
    final match = RegExp(r'^v?([0-9]+)\.([0-9]+)\.([0-9]+)$').firstMatch(tag);
    if (match == null ||
        [
          for (var i = 1; i <= 3; i++) int.tryParse(match.group(i)!),
        ].any((v) => v == null || v > 2147483647)) {
      throw const ControlContractException('Product release version invalid');
    }
    final rawUrl = requireString(release, 'url', '$path.release');
    if (rawUrl != 'https://github.com/vibe-agi/vibermate/releases/tag/$tag') {
      throw const ControlContractException(
        'Product release destination invalid',
      );
    }
    final name = release['name'];
    if (name is! String ||
        name.runes.length > 256 ||
        name.contains(RegExp(r'[\x00-\x1f\x7f-\x9f]'))) {
      throw const ControlContractException('Product release name invalid');
    }
    DateTime timestamp(JsonObject object, String key) {
      final raw = requireString(object, key, path);
      final pattern = RegExp(
        r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?Z$',
      );
      final m = pattern.firstMatch(raw);
      final parsed = DateTime.tryParse(raw);
      if (m == null ||
          parsed == null ||
          !parsed.isUtc ||
          parsed.year != int.parse(m[1]!) ||
          parsed.month != int.parse(m[2]!) ||
          parsed.day != int.parse(m[3]!) ||
          parsed.hour != int.parse(m[4]!) ||
          parsed.minute != int.parse(m[5]!) ||
          parsed.second != int.parse(m[6]!)) {
        throw const ControlContractException(
          'Product update timestamp invalid',
        );
      }
      return parsed;
    }

    return ProductUpdateMetadata(
      checkedAt: timestamp(value, 'checkedAt'),
      tag: tag,
      name: name,
      url: Uri.parse(rawUrl),
      publishedAt: timestamp(release, 'publishedAt'),
    );
  }
}

final class RuntimeRootCertificate {
  const RuntimeRootCertificate({
    required this.certificatePem,
    required this.fingerprint,
    required this.notBefore,
    required this.notAfter,
  });

  factory RuntimeRootCertificate.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'schema',
        'certificatePem',
        'fingerprint',
        'notBefore',
        'notAfter',
      },
    );
    if (value['schema'] != 'vibermate-runtime-root-ca-v1') {
      throw ControlContractException('$path Runtime Root CA schema is invalid');
    }
    final pem = requireString(value, 'certificatePem', path);
    final fingerprint = requireString(value, 'fingerprint', path);
    final pattern = RegExp(
      r'-----BEGIN CERTIFICATE-----\r?\n([A-Za-z0-9+/=\r\n]+)-----END CERTIFICATE-----',
    );
    final blocks = pattern.allMatches(pem).toList();
    if (pem.length > 64 * 1024 ||
        blocks.length != 1 ||
        pem.replaceAll(pattern, '').trim().isNotEmpty ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint)) {
      throw ControlContractException('$path public Root CA is invalid');
    }
    try {
      final der = base64Decode(blocks.single[1]!.replaceAll(RegExp(r'\s'), ''));
      if (der.isEmpty || crypto.sha256.convert(der).toString() != fingerprint) {
        throw const FormatException('certificate fingerprint mismatch');
      }
    } on FormatException {
      throw ControlContractException(
        '$path Root CA fingerprint is inconsistent',
      );
    }
    final before = DateTime.tryParse(requireString(value, 'notBefore', path));
    final after = DateTime.tryParse(requireString(value, 'notAfter', path));
    if (before == null || after == null || !after.isAfter(before)) {
      throw ControlContractException('$path Root CA validity is invalid');
    }
    return RuntimeRootCertificate(
      certificatePem: pem,
      fingerprint: fingerprint,
      notBefore: before,
      notAfter: after,
    );
  }

  final String certificatePem;
  final String fingerprint;
  final DateTime notBefore;
  final DateTime notAfter;
  String get fileName => 'vibermate-proxy-ca.crt';
}

const upstreamBackendProtocols = <String>[
  'anthropic_messages',
  'openai_responses',
  'openai_chat',
];

bool validUpstreamBackendProtocols(List<String> values) =>
    values.isNotEmpty &&
    values.length <= upstreamBackendProtocols.length &&
    values.toSet().length == values.length &&
    values.every(upstreamBackendProtocols.contains);

final class ControlContractException implements Exception {
  const ControlContractException(this.message);

  final String message;

  @override
  String toString() => 'Control contract error: $message';
}

/// The fixed remote-access contract of one Runtime Server.
///
/// There is no per-run approval mode: a Runtime User logs in once and reuses
/// the revocable Login Session until logout, disablement, or expiry.
final class RuntimeServerAccess {
  const RuntimeServerAccess({
    required this.transport,
    required this.authentication,
    required this.sessionPolicy,
    required this.targets,
    this.tls = const RuntimeServerTLS(mode: 'unknown', state: 'unavailable'),
  });

  factory RuntimeServerAccess.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final schema = requireString(value, 'schema', path);
    requireFields(
      value,
      path,
      required: const {
        'schema',
        'transport',
        'authentication',
        'sessionPolicy',
        'targets',
        'tls',
      },
    );
    if (schema != 'vibermate-server-access-v1') {
      throw ControlContractException('$path schema is unsupported');
    }
    final transport = requireString(value, 'transport', path);
    final authentication = requireString(value, 'authentication', path);
    final sessionPolicy = requireString(value, 'sessionPolicy', path);
    final rawTargets = requireList(value['targets'], '$path.targets');
    final tls = RuntimeServerTLS.fromJson(value['tls'], '$path.tls');
    final targets = <String>[];
    for (final (index, item) in rawTargets.indexed) {
      if (item is! String || item.isEmpty) {
        throw ControlContractException('$path.targets[$index] is invalid');
      }
      targets.add(item);
    }
    if (!const {'http', 'https'}.contains(transport) ||
        authentication != 'runtime_user_password' ||
        sessionPolicy != 'reusable_until_logout_disable_or_expiry' ||
        targets.isEmpty ||
        targets.length > 32 ||
        targets.toSet().length != targets.length ||
        !targets.every(_validRuntimeServerTarget) ||
        !tls.validForTransport(transport)) {
      throw ControlContractException('$path access contract is unsupported');
    }
    return RuntimeServerAccess(
      transport: transport,
      authentication: authentication,
      sessionPolicy: sessionPolicy,
      targets: List.unmodifiable(targets),
      tls: tls,
    );
  }

  final String transport;
  final String authentication;
  final String sessionPolicy;
  final List<String> targets;
  final RuntimeServerTLS tls;

  String get preferredTarget => targets.first;

  bool get encrypted => transport == 'https';

  bool get requiresRuntimeUserLogin =>
      authentication == 'runtime_user_password';
}

/// The networks allowed to connect to a Runtime Server. An empty list allows
/// every address; loopback is always allowed.
final class ServerIpAllowlist {
  const ServerIpAllowlist({
    required this.revision,
    required this.ranges,
    required this.maxRanges,
    this.updatedAt,
    this.clientAddress,
    this.refusedCount = 0,
    this.lastRefusedAddress,
    this.lastRefusedAt,
    this.trustedProxies = const [],
    this.proxyHeaderProblems = 0,
  });

  factory ServerIpAllowlist.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'schema',
        'revision',
        'ranges',
        'maxRanges',
        'refused',
        'trustedProxies',
        'proxyHeaderProblems',
      },
      optional: const {'updatedAt', 'clientAddress'},
    );
    if (requireString(value, 'schema', path) !=
        'vibermate-server-ip-allowlist-v1') {
      throw ControlContractException('$path schema is unsupported');
    }
    final maxRanges = requireInteger(value, 'maxRanges', path, minimum: 1);
    final rawRanges = requireList(value['ranges'], '$path.ranges');
    final ranges = <String>[];
    for (final (index, item) in rawRanges.indexed) {
      if (item is! String || item.isEmpty || item.length > 64) {
        throw ControlContractException('$path.ranges[$index] is invalid');
      }
      ranges.add(item);
    }
    if (ranges.length > maxRanges || ranges.toSet().length != ranges.length) {
      throw ControlContractException('$path.ranges is invalid');
    }
    final refused = requireObject(value['refused'], '$path.refused');
    requireFields(
      refused,
      '$path.refused',
      required: const {'count'},
      optional: const {'lastAddress', 'lastAt'},
    );
    final trustedProxies = <String>[];
    for (final (index, item) in requireList(
      value['trustedProxies'],
      '$path.trustedProxies',
    ).indexed) {
      if (item is! String || item.isEmpty || item.length > 64) {
        throw ControlContractException(
          '$path.trustedProxies[$index] is invalid',
        );
      }
      trustedProxies.add(item);
    }
    final clientAddress = value.containsKey('clientAddress')
        ? requireString(value, 'clientAddress', path)
        : null;
    final lastAddress = refused.containsKey('lastAddress')
        ? requireString(refused, 'lastAddress', '$path.refused')
        : null;
    return ServerIpAllowlist(
      revision: requireInteger(value, 'revision', path),
      ranges: List.unmodifiable(ranges),
      maxRanges: maxRanges,
      updatedAt: optionalTimestamp(value, 'updatedAt', path),
      clientAddress: clientAddress == null || clientAddress.isEmpty
          ? null
          : clientAddress,
      refusedCount: requireInteger(refused, 'count', '$path.refused'),
      lastRefusedAddress: lastAddress == null || lastAddress.isEmpty
          ? null
          : lastAddress,
      lastRefusedAt: optionalTimestamp(refused, 'lastAt', '$path.refused'),
      trustedProxies: List.unmodifiable(trustedProxies),
      proxyHeaderProblems: requireInteger(value, 'proxyHeaderProblems', path),
    );
  }

  final int revision;
  final List<String> ranges;
  final int maxRanges;
  final DateTime? updatedAt;

  /// The address this browser connects from; absent in the App, which is
  /// always allowed.
  final String? clientAddress;
  final int refusedCount;
  final String? lastRefusedAddress;
  final DateTime? lastRefusedAt;

  /// Load balancers whose PROXY protocol header names the client. They are
  /// set when the Server starts and cannot be changed here.
  final List<String> trustedProxies;

  /// Connections from a trusted load balancer without a valid PROXY header.
  final int proxyHeaderProblems;

  bool get restricted => ranges.isNotEmpty;
}

final class RuntimeServerTLS {
  const RuntimeServerTLS({
    required this.mode,
    required this.state,
    this.serverName,
    this.challenge,
    this.fingerprint,
    this.issuer,
    this.notBefore,
    this.notAfter,
    this.lastError,
  });

  factory RuntimeServerTLS.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'mode', 'state'},
      optional: const {
        'serverName',
        'challenge',
        'fingerprint',
        'issuer',
        'notBefore',
        'notAfter',
        'lastError',
      },
    );
    final mode = requireString(value, 'mode', path);
    final state = requireString(value, 'state', path);
    final serverName = optionalString(value, 'serverName', path);
    final challenge = optionalString(value, 'challenge', path);
    final fingerprint = optionalString(value, 'fingerprint', path);
    final issuer = optionalString(value, 'issuer', path);
    final notBefore = optionalString(value, 'notBefore', path);
    final notAfter = optionalString(value, 'notAfter', path);
    final lastError = optionalString(value, 'lastError', path);
    if (!const {
          'http',
          'private_ca_tls',
          'self_signed_tls',
          'tls_files',
          'automatic_tls',
          'unknown',
        }.contains(mode) ||
        !const {
          'disabled',
          'unavailable',
          'pending',
          'ready',
          'renewing',
          'renewal_failed',
        }.contains(state) ||
        (challenge != null &&
            !const {'http_01', 'tls_alpn_01'}.contains(challenge)) ||
        (fingerprint != null &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint)) ||
        !_validTLSRange(notBefore, notAfter)) {
      throw ControlContractException('$path TLS status is unsupported');
    }
    return RuntimeServerTLS(
      mode: mode,
      state: state,
      serverName: serverName,
      challenge: challenge,
      fingerprint: fingerprint,
      issuer: issuer,
      notBefore: notBefore,
      notAfter: notAfter,
      lastError: lastError,
    );
  }

  final String mode;
  final String state;
  final String? serverName;
  final String? challenge;
  final String? fingerprint;
  final String? issuer;
  final String? notBefore;
  final String? notAfter;
  final String? lastError;

  bool validForTransport(String transport) {
    if (transport == 'http') {
      return mode == 'http' &&
          state == 'disabled' &&
          serverName == null &&
          challenge == null &&
          fingerprint == null &&
          issuer == null &&
          notBefore == null &&
          notAfter == null &&
          lastError == null;
    }
    return switch (mode) {
      'private_ca_tls' || 'self_signed_tls' || 'tls_files' =>
        state == 'ready' &&
            serverName == null &&
            challenge == null &&
            fingerprint != null &&
            lastError == null,
      'automatic_tls' =>
        serverName != null &&
            challenge != null &&
            switch (state) {
              'pending' => fingerprint == null && lastError == null,
              'ready' || 'renewing' => fingerprint != null && lastError == null,
              'renewal_failed' => lastError != null,
              _ => false,
            },
      'unknown' =>
        state == 'unavailable' &&
            serverName == null &&
            challenge == null &&
            fingerprint == null &&
            issuer == null &&
            notBefore == null &&
            notAfter == null &&
            lastError == null,
      _ => false,
    };
  }
}

bool _validTLSRange(String? notBefore, String? notAfter) {
  if (notBefore == null && notAfter == null) return true;
  if (notBefore == null || notAfter == null) return false;
  final before = DateTime.tryParse(notBefore);
  final after = DateTime.tryParse(notAfter);
  return before != null && after != null && after.isAfter(before);
}

bool _validRuntimeServerTarget(String value) {
  if (value.isEmpty || value.length > 512 || value.trim() != value) {
    return false;
  }
  final uri = Uri.tryParse('http://$value');
  if (uri == null ||
      !uri.hasPort ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.userInfo.isNotEmpty ||
      uri.path.isNotEmpty ||
      uri.query.isNotEmpty ||
      uri.fragment.isNotEmpty) {
    return false;
  }
  final host = uri.host;
  if (host == '0.0.0.0' || host == '::') return false;
  final parts = host.split('.');
  if (parts.length == 4 &&
      parts.every((part) {
        final parsed = int.tryParse(part);
        return parsed != null &&
            parsed >= 0 &&
            parsed <= 255 &&
            part == '$parsed';
      })) {
    return value == '$host:${uri.port}';
  }
  if (host.contains(':')) {
    return RegExp(r'^[0-9A-Fa-f:.]+$').hasMatch(host) &&
        value == '[${host.toLowerCase()}]:${uri.port}';
  }
  if (host.length > 253 ||
      host.startsWith('.') ||
      host.endsWith('.') ||
      host.contains('..') ||
      value != '$host:${uri.port}') {
    return false;
  }
  return host
      .split('.')
      .every(
        (label) =>
            label.isNotEmpty &&
            label.length <= 63 &&
            !label.startsWith('-') &&
            !label.endsWith('-') &&
            RegExp(r'^[a-z0-9-]+$').hasMatch(label),
      );
}

final class RuntimeUser {
  const RuntimeUser({
    required this.id,
    required this.username,
    required this.state,
    required this.createdAt,
    required this.updatedAt,
    this.role = 'member',
    this.allEnvironments = false,
    this.allowedEnvironmentIds = const [],
    this.dailyAgentApiCallWarning = 0,
    this.dailyTokenWarning = 0,
  });

  factory RuntimeUser.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'id', 'username', 'state', 'createdAt', 'updatedAt'},
      optional: const {
        'role',
        'allEnvironments',
        'allowedEnvironmentIds',
        'dailyAgentApiCallWarning',
        'dailyTokenWarning',
      },
    );
    final state = requireString(value, 'state', path);
    if (!const {'active', 'disabled'}.contains(state)) {
      throw ControlContractException('$path.state is unsupported');
    }
    final createdAt = requireTimestamp(value, 'createdAt', path);
    final updatedAt = requireTimestamp(value, 'updatedAt', path);
    final role = optionalString(value, 'role', path) ?? 'member';
    if (!const {'owner', 'member'}.contains(role)) {
      throw ControlContractException('$path.role is unsupported');
    }
    if (updatedAt.isBefore(createdAt)) {
      throw ControlContractException('$path timestamps are inconsistent');
    }
    final allEnvironments = value['allEnvironments'] == null
        ? false
        : requireBoolean(value, 'allEnvironments', path);
    final allowedEnvironmentIds = value['allowedEnvironmentIds'] == null
        ? <String>[]
        : requireStringList(value, 'allowedEnvironmentIds', path);
    final dailyAgentApiCallWarning = value['dailyAgentApiCallWarning'] == null
        ? 0
        : requireInteger(value, 'dailyAgentApiCallWarning', path);
    final dailyTokenWarning = value['dailyTokenWarning'] == null
        ? 0
        : requireInteger(value, 'dailyTokenWarning', path);
    if (allEnvironments && allowedEnvironmentIds.isNotEmpty ||
        allowedEnvironmentIds.length > 128 ||
        allowedEnvironmentIds.toSet().length != allowedEnvironmentIds.length ||
        allowedEnvironmentIds.any(
          (id) => !_environmentIdPattern.hasMatch(id),
        ) ||
        dailyAgentApiCallWarning > 1000000000000000 ||
        dailyTokenWarning > 1000000000000000) {
      throw ControlContractException('$path policy is invalid');
    }
    return RuntimeUser(
      id: requireString(value, 'id', path),
      username: requireString(value, 'username', path),
      state: state,
      createdAt: createdAt,
      updatedAt: updatedAt,
      role: role,
      allEnvironments: allEnvironments,
      allowedEnvironmentIds: List.unmodifiable(allowedEnvironmentIds),
      dailyAgentApiCallWarning: dailyAgentApiCallWarning,
      dailyTokenWarning: dailyTokenWarning,
    );
  }

  final String id;
  final String username;
  final String state;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String role;

  /// The Owner's explicit grant of every published Environment. Without it,
  /// only [allowedEnvironmentIds] may be launched; a new user has none.
  final bool allEnvironments;
  final List<String> allowedEnvironmentIds;
  final int dailyAgentApiCallWarning;
  final int dailyTokenWarning;

  bool get active => state == 'active';
  bool get owner => role == 'owner';
}

final _environmentIdPattern = RegExp(r'^[a-z0-9][a-z0-9._-]{0,127}$');

/// Mirrors the Runtime Server's public username grammar for immediate form
/// feedback. The Server remains authoritative and canonicalizes ASCII letters
/// to lowercase when it creates or verifies an account.
bool validRuntimeUsernameInput(String value) =>
    RegExp(r'^[A-Za-z0-9._-]{3,64}$').hasMatch(value.trim());

final class RuntimeUsageQuery {
  const RuntimeUsageQuery({
    required this.from,
    required this.until,
    required this.timeZone,
    this.groupBy = '',
    this.sortBy = '',
    this.filters = const {},
    this.limit = 50,
    this.cursor = '',
    this.snapshot = '',
  });

  final String from, until, timeZone, groupBy, sortBy, cursor, snapshot;
  final Map<String, String> filters;
  final int limit;

  Map<String, String> toQueryParameters() {
    _validateUsageWindow(from, until, timeZone, 'runtimeUsageQuery');
    const dimensions = {
      'source',
      'profile',
      'account',
      'model',
      'caller',
      'project',
      'branch',
      'client',
    };
    const sortOrders = {'calls', 'cost'};
    if ((groupBy.isNotEmpty && !dimensions.contains(groupBy)) ||
        (sortBy.isNotEmpty &&
            (groupBy.isEmpty || !sortOrders.contains(sortBy))) ||
        limit < 1 ||
        limit > 50 ||
        cursor.length > 4096 ||
        (groupBy.isEmpty && cursor.isNotEmpty) ||
        (snapshot.isNotEmpty &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(snapshot)) ||
        filters.length > 12) {
      throw const ControlContractException('runtimeUsageQuery is invalid');
    }
    for (final entry in filters.entries) {
      if ((!dimensions.contains(entry.key) &&
              !const {
                'capture',
                'manualCapture',
                'session',
                'exchange',
              }.contains(entry.key)) ||
          (entry.key == 'exchange' && entry.value.isEmpty) ||
          entry.value.length > 1024 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(entry.value)) {
        throw const ControlContractException(
          'runtimeUsageQuery filter is invalid',
        );
      }
    }
    if (filters.containsKey('session') && (filters['client'] ?? '').isEmpty) {
      throw const ControlContractException(
        'a session filter requires its client',
      );
    }
    return {
      'from': from,
      'until': until,
      'timeZone': timeZone,
      if (groupBy.isNotEmpty) 'groupBy': groupBy,
      if (groupBy.isNotEmpty && sortBy.isNotEmpty) 'sortBy': sortBy,
      if (groupBy.isNotEmpty) 'limit': '$limit',
      if (cursor.isNotEmpty) 'cursor': cursor,
      if (snapshot.isNotEmpty) 'snapshot': snapshot,
      for (final entry in filters.entries) 'filter.${entry.key}': entry.value,
    };
  }
}

final class RuntimeUsagePeriod {
  const RuntimeUsagePeriod({
    required this.from,
    required this.until,
    required this.timeZone,
  });

  factory RuntimeUsagePeriod.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'from', 'until', 'timeZone'});
    final from = requireString(value, 'from', path);
    final until = requireString(value, 'until', path);
    final timeZone = requireString(value, 'timeZone', path);
    _validateUsageWindow(from, until, timeZone, path);
    return RuntimeUsagePeriod(from: from, until: until, timeZone: timeZone);
  }

  final String from;
  final String until;
  final String timeZone;
}

final class RuntimeUsageReport {
  const RuntimeUsageReport({
    required this.generatedAt,
    required this.period,
    required this.snapshot,
    required this.collection,
    required this.pricing,
    required this.total,
    this.dimension = '',
    this.filters = const {},
    this.days = const [],
    this.groups = const [],
    this.nextCursor = '',
  });

  factory RuntimeUsageReport.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'schema',
        'generatedAt',
        'period',
        'snapshot',
        'collection',
        'pricing',
        'dimension',
        'filters',
        'total',
        'days',
        'groups',
        'nextCursor',
      },
    );
    if (value['schema'] != 'vibermate-runtime-usage-report-v1') {
      throw ControlContractException('$path schema is unsupported');
    }
    final period = RuntimeUsagePeriod.fromJson(value['period'], '$path.period');
    final dimension = requireStringValue(value, 'dimension', path);
    final snapshot = requireString(value, 'snapshot', path);
    final cursor = requireStringValue(value, 'nextCursor', path);
    final filters = <String, String>{};
    for (final (index, entry) in requireList(
      value['filters'],
      '$path.filters',
    ).indexed) {
      final filter = requireObject(entry, '$path.filters[$index]');
      requireFields(
        filter,
        '$path.filters[$index]',
        required: const {'dimension', 'id'},
      );
      final key = requireString(filter, 'dimension', path);
      if (filters.containsKey(key)) {
        throw ControlContractException('$path repeats a filter');
      }
      filters[key] = requireStringValue(filter, 'id', path);
    }
    RuntimeUsageQuery(
      from: period.from,
      until: period.until,
      timeZone: period.timeZone,
      groupBy: dimension,
      filters: filters,
      snapshot: snapshot,
      cursor: cursor,
    ).toQueryParameters();
    final days = _runtimeUsageDays(value['days'], '$path.days', period);
    final total = value['total'] == null
        ? null
        : RuntimeUsageGroup.fromJson(value['total'], '$path.total');
    final rawGroups = requireList(value['groups'], '$path.groups');
    if (rawGroups.length > 50) {
      throw ControlContractException('$path exceeds its page limit');
    }
    final groups = [
      for (final (index, entry) in rawGroups.indexed)
        RuntimeUsageGroup.fromJson(entry, '$path.groups[$index]'),
    ];
    if (dimension.isEmpty) {
      if (total == null ||
          groups.isNotEmpty ||
          cursor.isNotEmpty ||
          total.agentApiCalls !=
              days.fold<int>(0, (sum, day) => sum + day.agentApiCalls)) {
        throw ControlContractException('$path summary is inconsistent');
      }
    } else if (total != null ||
        days.isNotEmpty ||
        groups.any((g) => g.dimension != dimension) ||
        groups.map((g) => g.id).toSet().length != groups.length ||
        (groups.isEmpty && cursor.isNotEmpty)) {
      throw ControlContractException('$path group page is inconsistent');
    }
    return RuntimeUsageReport(
      generatedAt: requireTimestamp(value, 'generatedAt', path),
      period: period,
      snapshot: snapshot,
      dimension: dimension,
      filters: Map.unmodifiable(filters),
      days: days,
      total: total,
      groups: List.unmodifiable(groups),
      nextCursor: cursor,
      collection: RuntimeUsageCollection.fromJson(
        value['collection'],
        '$path.collection',
      ),
      pricing: RuntimePricingInfo.fromJson(value['pricing'], '$path.pricing'),
    );
  }

  final DateTime generatedAt;
  final RuntimeUsagePeriod period;
  final String snapshot, dimension, nextCursor;
  final Map<String, String> filters;
  final RuntimeUsageCollection collection;
  final RuntimePricingInfo pricing;
  final RuntimeUsageGroup? total;
  final List<RuntimeDayUsage> days;
  final List<RuntimeUsageGroup> groups;
  RuntimeCostEstimate? get cost => total?.cost;
}

final class RuntimeUsageCollection {
  const RuntimeUsageCollection({
    required this.enabled,
    required this.retentionDays,
    required this.revision,
    this.collectingSince,
  });
  factory RuntimeUsageCollection.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'enabled', 'retentionDays', 'revision'},
      optional: const {'collectingSince'},
    );
    final days = requireInteger(value, 'retentionDays', path);
    final revision = requireInteger(value, 'revision', path);
    final enabled = requireBoolean(value, 'enabled', path);
    final since = value['collectingSince'] == null
        ? null
        : requireTimestamp(value, 'collectingSince', path);
    if (days < 1 || days > 365 || revision < 1 || (enabled && since == null)) {
      throw ControlContractException('$path is invalid');
    }
    return RuntimeUsageCollection(
      enabled: enabled,
      retentionDays: days,
      revision: revision,
      collectingSince: since,
    );
  }
  final bool enabled;
  final int retentionDays;
  final int revision;
  final DateTime? collectingSince;
}

final class RuntimeCostEstimate {
  const RuntimeCostEstimate({
    this.nanoUsd = 0,
    this.pricedCalls = 0,
    this.partialCalls = 0,
    this.unpricedCalls = 0,
  });

  factory RuntimeCostEstimate.fromJson(Object? json, String path, int calls) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'nanoUsd',
        'pricedCalls',
        'partialCalls',
        'unpricedCalls',
      },
    );
    final amount = requireInteger(value, 'nanoUsd', path);
    final priced = requireInteger(value, 'pricedCalls', path);
    final partial = requireInteger(value, 'partialCalls', path);
    final unpriced = requireInteger(value, 'unpricedCalls', path);
    if (amount < 0 ||
        amount > 9007199254740991 ||
        priced < 0 ||
        partial < 0 ||
        unpriced < 0 ||
        partial > priced ||
        priced + unpriced != calls ||
        (priced == 0 && amount != 0)) {
      throw ControlContractException('$path cost evidence is inconsistent');
    }
    return RuntimeCostEstimate(
      nanoUsd: amount,
      pricedCalls: priced,
      partialCalls: partial,
      unpricedCalls: unpriced,
    );
  }

  final int nanoUsd;
  final int pricedCalls;
  final int partialCalls;
  final int unpricedCalls;
  bool get partial => partialCalls > 0 || unpricedCalls > 0;
  int get completeCalls => pricedCalls - partialCalls;

  RuntimeCostEstimate add(RuntimeCostEstimate value) {
    // Match the Runtime's exact integer/lower-bound overflow semantics on Web.
    if (value.nanoUsd > 9007199254740991 - nanoUsd) {
      return RuntimeCostEstimate(
        nanoUsd: nanoUsd,
        pricedCalls: pricedCalls,
        partialCalls: partialCalls,
        unpricedCalls: unpricedCalls + value.pricedCalls + value.unpricedCalls,
      );
    }
    return RuntimeCostEstimate(
      nanoUsd: nanoUsd + value.nanoUsd,
      pricedCalls: pricedCalls + value.pricedCalls,
      partialCalls: partialCalls + value.partialCalls,
      unpricedCalls: unpricedCalls + value.unpricedCalls,
    );
  }
}

final class RuntimePricingInfo {
  const RuntimePricingInfo({required this.state, this.updatedAt});
  factory RuntimePricingInfo.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'source', 'currency', 'basis', 'state'},
      optional: const {'updatedAt'},
    );
    final state = requireString(value, 'state', path);
    final time = optionalTimestamp(value, 'updatedAt', path);
    if (value['source'] != 'models.dev' ||
        value['currency'] != 'USD' ||
        value['basis'] != 'current_standard_api' ||
        !const {'ready', 'stale', 'unavailable'}.contains(state) ||
        ((state == 'unavailable') != (time == null))) {
      throw ControlContractException('$path pricing basis is invalid');
    }
    return RuntimePricingInfo(state: state, updatedAt: time);
  }
  final String state;
  final DateTime? updatedAt;
}

final class RuntimeUsageGroup {
  const RuntimeUsageGroup({
    required this.id,
    required this.label,
    required this.agentApiCalls,
    required this.succeeded,
    required this.failed,
    required this.canceled,
    required this.tokens,
    required this.cost,
    this.dimension = '',
    this.evidence = '',
  });
  factory RuntimeUsageGroup.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'label',
        'agentApiCalls',
        'succeeded',
        'failed',
        'canceled',
        'tokens',
        'cost',
        'dimension',
        'evidence',
      },
    );
    final calls = requireInteger(value, 'agentApiCalls', path);
    final succeeded = requireInteger(value, 'succeeded', path);
    final failed = requireInteger(value, 'failed', path);
    final canceled = requireInteger(value, 'canceled', path);
    if (calls < 0 ||
        succeeded < 0 ||
        failed < 0 ||
        canceled < 0 ||
        succeeded + failed + canceled != calls) {
      throw ControlContractException('$path counters are inconsistent');
    }
    final dimension = requireStringValue(value, 'dimension', path);
    final evidence = requireStringValue(value, 'evidence', path);
    if (!const {
          '',
          'source',
          'profile',
          'account',
          'model',
          'caller',
          'project',
          'branch',
          'client',
        }.contains(dimension) ||
        !const {
          '',
          'local',
          'remote',
          'member',
          'launch_snapshot',
          'detached',
        }.contains(evidence)) {
      throw ControlContractException('$path grouping evidence is invalid');
    }
    final tokens = RuntimeTokenUsage.fromJson(value['tokens'], '$path.tokens');
    for (final token in [
      tokens.inputUncached,
      tokens.cacheRead,
      tokens.cacheWrite,
      tokens.output,
      tokens.reasoning,
    ]) {
      if (token.knownCalls + token.unknownCalls != calls) {
        throw ControlContractException('$path token coverage disagrees');
      }
    }
    return RuntimeUsageGroup(
      id: requireStringValue(value, 'id', path),
      label: requireStringValue(value, 'label', path),
      dimension: dimension,
      evidence: evidence,
      agentApiCalls: calls,
      succeeded: succeeded,
      failed: failed,
      canceled: canceled,
      tokens: tokens,
      cost: RuntimeCostEstimate.fromJson(value['cost'], '$path.cost', calls),
    );
  }
  final String id, label, dimension, evidence;
  final int agentApiCalls, succeeded, failed, canceled;
  final RuntimeTokenUsage tokens;
  final RuntimeCostEstimate cost;
}

final class RuntimeDayUsage {
  const RuntimeDayUsage({
    required this.date,
    required this.agentApiCalls,
    required this.succeeded,
    required this.failed,
    required this.canceled,
    required this.modelUnavailableCalls,
    required this.tokens,
    required this.cost,
  });

  factory RuntimeDayUsage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'date',
        'agentApiCalls',
        'succeeded',
        'failed',
        'canceled',
        'modelUnavailableCalls',
        'tokens',
        'cost',
      },
    );
    final date = requireString(value, 'date', path);
    _parseUsageDate(date, '$path.date');
    final agentApiCalls = requireInteger(value, 'agentApiCalls', path);
    final succeeded = requireInteger(value, 'succeeded', path);
    final failed = requireInteger(value, 'failed', path);
    final canceled = requireInteger(value, 'canceled', path);
    final modelUnavailableCalls = requireInteger(
      value,
      'modelUnavailableCalls',
      path,
    );
    if (agentApiCalls <= 0 ||
        succeeded + failed + canceled > agentApiCalls ||
        modelUnavailableCalls > agentApiCalls) {
      throw ControlContractException('$path counters are inconsistent');
    }
    return RuntimeDayUsage(
      date: date,
      agentApiCalls: agentApiCalls,
      succeeded: succeeded,
      failed: failed,
      canceled: canceled,
      modelUnavailableCalls: modelUnavailableCalls,
      tokens: RuntimeTokenUsage.fromJson(value['tokens'], '$path.tokens'),
      cost: RuntimeCostEstimate.fromJson(
        value['cost'],
        '$path.cost',
        agentApiCalls,
      ),
    );
  }

  final String date;
  final int agentApiCalls;
  final int succeeded;
  final int failed;
  final int canceled;
  final int modelUnavailableCalls;
  final RuntimeTokenUsage tokens;
  final RuntimeCostEstimate cost;

  bool get partial => modelUnavailableCalls > 0;
}

final class RuntimeTokenUsage {
  const RuntimeTokenUsage({
    required this.inputUncached,
    required this.cacheWrite,
    required this.cacheRead,
    required this.output,
    required this.reasoning,
  });

  factory RuntimeTokenUsage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'inputUncached',
        'cacheWrite',
        'cacheRead',
        'output',
        'reasoning',
      },
    );
    RuntimeTokenAggregate field(String key) =>
        RuntimeTokenAggregate.fromJson(value[key], '$path.$key');
    return RuntimeTokenUsage(
      inputUncached: field('inputUncached'),
      cacheWrite: field('cacheWrite'),
      cacheRead: field('cacheRead'),
      output: field('output'),
      reasoning: field('reasoning'),
    );
  }

  final RuntimeTokenAggregate inputUncached;
  final RuntimeTokenAggregate cacheWrite;
  final RuntimeTokenAggregate cacheRead;
  final RuntimeTokenAggregate output;
  final RuntimeTokenAggregate reasoning;
}

final class RuntimeTokenAggregate {
  const RuntimeTokenAggregate({
    required this.tokens,
    required this.knownCalls,
    required this.unknownCalls,
  });

  factory RuntimeTokenAggregate.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'tokens', 'knownCalls', 'unknownCalls'},
    );
    return RuntimeTokenAggregate(
      tokens: requireInteger(value, 'tokens', path),
      knownCalls: requireInteger(value, 'knownCalls', path),
      unknownCalls: requireInteger(value, 'unknownCalls', path),
    );
  }

  final int tokens;
  final int knownCalls;
  final int unknownCalls;

  bool get complete => unknownCalls == 0;
  bool get observed => knownCalls > 0;
}

List<RuntimeDayUsage> _runtimeUsageDays(
  Object? json,
  String path,
  RuntimeUsagePeriod? period,
) {
  final items = requireList(json, path);
  if (items.length > 366) {
    throw ControlContractException('$path contains too many days');
  }
  final days = items.indexed
      .map((entry) => RuntimeDayUsage.fromJson(entry.$2, '$path[${entry.$1}]'))
      .toList(growable: false);
  var previous = '';
  for (final (index, day) in days.indexed) {
    if (day.date.compareTo(previous) <= 0) {
      throw ControlContractException('$path[$index] is not strictly ordered');
    }
    previous = day.date;
  }
  if (period != null) {
    _validateUsageDaysWithinPeriod(days, period, path);
  }
  return days;
}

void _validateUsageDaysWithinPeriod(
  List<RuntimeDayUsage> days,
  RuntimeUsagePeriod period,
  String path,
) {
  for (final (index, day) in days.indexed) {
    if (day.date.compareTo(period.from) < 0 ||
        day.date.compareTo(period.until) >= 0) {
      throw ControlContractException('$path[$index] is outside the period');
    }
  }
}

void _validateUsageWindow(
  String from,
  String until,
  String timeZone,
  String path,
) {
  final fromDate = _parseUsageDate(from, '$path.from');
  final untilDate = _parseUsageDate(until, '$path.until');
  final dayCount = untilDate.difference(fromDate).inDays;
  if (dayCount < 1 || dayCount > 366) {
    throw ControlContractException('$path period must contain 1 to 366 days');
  }
  final timeZoneBytes = utf8.encode(timeZone);
  if (timeZone.isEmpty ||
      timeZoneBytes.length > 128 ||
      timeZone.runes.any(
        (character) => character < 0x20 || character == 0x7f,
      )) {
    throw ControlContractException('$path.timeZone is invalid');
  }
}

DateTime _parseUsageDate(String value, String path) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) {
    throw ControlContractException('$path must be YYYY-MM-DD');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    throw ControlContractException('$path is not a civil date');
  }
  return parsed;
}

JsonObject requireObject(Object? value, String path) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  throw ControlContractException('$path must be an object');
}

void requireFields(
  JsonObject value,
  String path, {
  required Set<String> required,
  Set<String> optional = const {},
}) {
  final allowed = {...required, ...optional};
  if (!required.every(value.containsKey) ||
      value.keys.any((key) => !allowed.contains(key))) {
    throw ControlContractException('$path fields do not match the contract');
  }
}

List<Object?> requireList(Object? value, String path) {
  if (value is List<Object?>) return value;
  if (value is List) return value.cast<Object?>();
  throw ControlContractException('$path must be an array');
}

String requireString(JsonObject value, String key, String path) {
  final field = value[key];
  if (field is String && field.isNotEmpty) return field;
  throw ControlContractException('$path.$key must be a non-empty string');
}

String requireStringValue(JsonObject value, String key, String path) {
  final field = value[key];
  if (field is String) return field;
  throw ControlContractException('$path.$key must be a string');
}

String? optionalString(JsonObject value, String key, String path) {
  final field = value[key];
  if (field == null) return null;
  if (field is String && field.isNotEmpty) return field;
  throw ControlContractException('$path.$key must be a non-empty string');
}

int requireInteger(
  JsonObject value,
  String key,
  String path, {
  int minimum = 0,
}) {
  final field = value[key];
  if (field is int && field >= minimum) return field;
  throw ControlContractException('$path.$key must be an integer >= $minimum');
}

int? optionalInteger(
  JsonObject value,
  String key,
  String path, {
  int minimum = 0,
}) {
  final field = value[key];
  if (field == null) return null;
  if (field is int && field >= minimum) return field;
  throw ControlContractException('$path.$key must be an integer >= $minimum');
}

bool requireBoolean(JsonObject value, String key, String path) {
  final field = value[key];
  if (field is bool) return field;
  throw ControlContractException('$path.$key must be a boolean');
}

List<String> requireStringList(JsonObject value, String key, String path) {
  return requireList(value[key], '$path.$key').indexed
      .map((entry) {
        final (index, item) = entry;
        if (item is String && item.isNotEmpty) return item;
        throw ControlContractException(
          '$path.$key[$index] must be a non-empty string',
        );
      })
      .toList(growable: false);
}

DateTime requireTimestamp(JsonObject value, String key, String path) {
  final raw = requireString(value, key, path);
  final parsed = DateTime.tryParse(raw);
  if (parsed == null || !parsed.isUtc) {
    throw ControlContractException('$path.$key must be a UTC timestamp');
  }
  return parsed;
}

DateTime? optionalTimestamp(JsonObject value, String key, String path) {
  final raw = optionalString(value, key, path);
  if (raw == null) return null;
  final parsed = DateTime.tryParse(raw);
  if (parsed == null || !parsed.isUtc) {
    throw ControlContractException('$path.$key must be a UTC timestamp');
  }
  return parsed;
}

bool _isCanonicalHttpsOrigin(Uri value) =>
    value.scheme == 'https' &&
    value.host.isNotEmpty &&
    value.userInfo.isEmpty &&
    !value.hasQuery &&
    !value.hasFragment &&
    (value.path.isEmpty || value.path == '/') &&
    value.toString() == value.origin;

final _resourceIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$');
final _conversationProjectionPattern = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,511}$',
);
final _clientEvidenceNamePattern = RegExp(r'^[a-z0-9._-]{1,128}$');
final _digestPattern = RegExp(r'^[0-9a-f]{64}$');

bool _validRawIdentity(String value) =>
    value.isNotEmpty &&
    utf8.encode(value).length <= 512 &&
    !RegExp(r'[\u0000\r\n\t]').hasMatch(value);

bool _validRawMetadata(String value, {int maximumBytes = 4096}) =>
    utf8.encode(value).length <= maximumBytes &&
    !RegExp(r'[\u0000\r\n]').hasMatch(value);

bool _validClientIdentityText(String value, {bool allowEmpty = false}) =>
    (allowEmpty || value.isNotEmpty) &&
    value.trim() == value &&
    utf8.encode(value).length <= 512 &&
    !value.contains('\uFEFF') &&
    !_containsControlCharacter(value);

bool _validWorkspaceIdentity(String value) {
  if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value)) return false;
  try {
    final decoded = base64Url.decode('$value=');
    return decoded.length == 32 &&
        base64Url.encode(decoded).replaceAll('=', '') == value;
  } on FormatException {
    return false;
  }
}

bool _validDisplayLabel(String value, {int maximumBytes = 256}) =>
    value.isNotEmpty &&
    value.trim() == value &&
    utf8.encode(value).length <= maximumBytes &&
    !_containsControlCharacter(value);

bool _validCleanAbsolutePath(String value) {
  if (!value.startsWith('/') ||
      utf8.encode(value).length > 4096 ||
      !_validDisplayLabel(value, maximumBytes: 4096)) {
    return false;
  }
  if (value == '/') return true;
  if (value.endsWith('/')) return false;
  return value
      .substring(1)
      .split('/')
      .every(
        (segment) => segment.isNotEmpty && segment != '.' && segment != '..',
      );
}

bool _containsControlCharacter(String value) => value.runes.any(
  (character) => character < 0x20 || character >= 0x7f && character <= 0x9f,
);

String _requireResourceId(
  JsonObject value,
  String key,
  String path, {
  bool allowEmpty = false,
}) {
  final field = requireStringValue(value, key, path);
  if ((allowEmpty && field.isEmpty) || _resourceIdPattern.hasMatch(field)) {
    return field;
  }
  throw ControlContractException('$path.$key must be a resource ID');
}

String _requireDigest(JsonObject value, String key, String path) {
  final field = requireString(value, key, path);
  if (_digestPattern.hasMatch(field)) return field;
  throw ControlContractException('$path.$key must be a lowercase SHA-256');
}

final class DesktopSession {
  const DesktopSession({
    required this.baseUrl,
    required this.readToken,
    required this.writeToken,
    required this.instanceId,
    required this.expiresAt,
  });

  factory DesktopSession.fromJson(Object? json) {
    final value = requireObject(json, 'session');
    if (requireString(value, 'schema', 'session') !=
        'vibermate-app-session-v1') {
      throw const ControlContractException('session.schema is unsupported');
    }
    final baseUrl = Uri.tryParse(requireString(value, 'baseUrl', 'session'));
    if (baseUrl == null ||
        baseUrl.scheme != 'http' ||
        baseUrl.host != '127.0.0.1' ||
        !baseUrl.hasPort ||
        baseUrl.path.isNotEmpty ||
        baseUrl.hasQuery ||
        baseUrl.hasFragment) {
      throw const ControlContractException(
        'session.baseUrl must be literal loopback HTTP',
      );
    }
    final readToken = requireString(value, 'readToken', 'session');
    final writeToken = requireString(value, 'writeToken', 'session');
    if (!_validCapability(readToken) ||
        !_validCapability(writeToken) ||
        readToken == writeToken) {
      throw const ControlContractException('session capabilities are invalid');
    }
    final expiresAt = requireTimestamp(value, 'expiresAt', 'session');
    if (!expiresAt.isAfter(DateTime.now().toUtc())) {
      throw const ControlContractException('session has already expired');
    }
    return DesktopSession(
      baseUrl: baseUrl,
      readToken: readToken,
      writeToken: writeToken,
      instanceId: requireString(value, 'instanceId', 'session'),
      expiresAt: expiresAt,
    );
  }

  final Uri baseUrl;
  final String readToken;
  final String writeToken;
  final String instanceId;
  final DateTime expiresAt;

  static bool _validCapability(String value) =>
      RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value);
}

final class OfflineHoldSnapshot {
  const OfflineHoldSnapshot({
    required this.state,
    required this.revision,
    required this.since,
    required this.activeActions,
    required this.enteringActions,
    required this.activeEgress,
    required this.queuedRequests,
    required this.heldBytes,
    required this.safeToDisconnect,
    required this.activeByKind,
    required this.queuedByKind,
    required this.lastProbeReason,
  });

  factory OfflineHoldSnapshot.fromJson(
    Object? json, {
    String path = 'offlineHold',
    int? afterRevision,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'state',
        'revision',
        'since',
        'activeActions',
        'enteringActions',
        'activeEgress',
        'queuedRequests',
        'heldBytes',
        'safeToDisconnect',
        'activeByKind',
        'queuedByKind',
      },
      optional: const {'lastProbeReason'},
    );
    final state = requireString(value, 'state', path);
    if (!_states.contains(state)) {
      throw ControlContractException('$path.state is unsupported');
    }
    final revision = requireInteger(value, 'revision', path);
    if (afterRevision != null && revision <= afterRevision) {
      throw ControlContractException('$path.revision did not advance');
    }
    final activeActions = requireInteger(value, 'activeActions', path);
    final enteringActions = requireInteger(value, 'enteringActions', path);
    final activeEgress = requireInteger(value, 'activeEgress', path);
    final queuedRequests = requireInteger(value, 'queuedRequests', path);
    final heldBytes = requireInteger(value, 'heldBytes', path);
    // Keep the JSON number exact on both native Dart and JavaScript. Values
    // above JS's safe-integer boundary cannot be displayed as trustworthy
    // byte evidence even though the Go authority uses int64 internally.
    if (heldBytes > 9007199254740991 || enteringActions > activeActions) {
      throw ControlContractException('$path counters are inconsistent');
    }
    final activeByKind = _countMap(value['activeByKind'], '$path.activeByKind');
    final queuedByKind = _countMap(value['queuedByKind'], '$path.queuedByKind');
    if (_sum(activeByKind) != activeEgress ||
        _sum(queuedByKind) != queuedRequests) {
      throw ControlContractException('$path kind totals are inconsistent');
    }
    final safeToDisconnect = requireBoolean(value, 'safeToDisconnect', path);
    final expectedSafe =
        state == 'held' && activeEgress == 0 && enteringActions == 0;
    if (safeToDisconnect != expectedSafe ||
        (state == 'online' && (queuedRequests != 0 || heldBytes != 0))) {
      throw ControlContractException('$path safety boundary is inconsistent');
    }
    final lastProbeReason = optionalString(value, 'lastProbeReason', path);
    if (lastProbeReason != null && !_probeReasons.contains(lastProbeReason)) {
      throw ControlContractException('$path.lastProbeReason is unsupported');
    }
    return OfflineHoldSnapshot(
      state: state,
      revision: revision,
      since: requireTimestamp(value, 'since', path),
      activeActions: activeActions,
      enteringActions: enteringActions,
      activeEgress: activeEgress,
      queuedRequests: queuedRequests,
      heldBytes: heldBytes,
      safeToDisconnect: safeToDisconnect,
      activeByKind: activeByKind,
      queuedByKind: queuedByKind,
      lastProbeReason: lastProbeReason,
    );
  }

  final String state;
  final int revision;
  final DateTime since;
  final int activeActions;
  final int enteringActions;
  final int activeEgress;
  final int queuedRequests;
  final int heldBytes;
  final bool safeToDisconnect;
  final Map<String, int> activeByKind;
  final Map<String, int> queuedByKind;
  final String? lastProbeReason;

  bool get canEnter => state == 'online';
  bool get canResume => state == 'held';
  bool get transitioning =>
      const {'entering', 'probing', 'releasing'}.contains(state);

  static const _states = {
    'unbound',
    'online',
    'entering',
    'held',
    'probing',
    'releasing',
    'stopping',
  };
  static const _egressKinds = {
    'provider',
    'opaque',
    'auxiliary',
    'plugin',
    'update',
    'blind_tunnel',
  };
  static const _probeReasons = {
    'transport_unavailable',
    'tls_rejected',
    'canceled',
    'probe_failed',
  };

  static Map<String, int> _countMap(Object? json, String path) {
    final value = requireObject(json, path);
    final result = <String, int>{};
    for (final entry in value.entries) {
      if (!_egressKinds.contains(entry.key) ||
          entry.value is! int ||
          (entry.value! as int) < 1) {
        throw ControlContractException('$path contains an invalid count');
      }
      result[entry.key] = entry.value! as int;
    }
    return Map.unmodifiable(result);
  }

  static int _sum(Map<String, int> value) =>
      value.values.fold(0, (sum, count) => sum + count);
}

final class RuntimePersistenceFailure {
  const RuntimePersistenceFailure({
    required this.operation,
    required this.reason,
    required this.at,
  });

  factory RuntimePersistenceFailure.fromJson(Object? json) {
    const path = 'runtime.persistenceFailure';
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'operation', 'reason', 'at'});
    final operation = requireString(value, 'operation', path);
    final reason = requireString(value, 'reason', path);
    if (!const {
          'egress_complete',
          'egress_terminal',
          'egress_drain',
          'activity_start',
          'activity_terminal',
          'conversation_identity',
          'usage',
          'response_content',
          'raw_evidence',
        }.contains(operation) ||
        !const {'timeout', 'canceled', 'write_failed'}.contains(reason)) {
      throw const ControlContractException(
        'runtime persistence failure code is invalid',
      );
    }
    return RuntimePersistenceFailure(
      operation: operation,
      reason: reason,
      at: requireTimestamp(value, 'at', path),
    );
  }

  final String operation, reason;
  final DateTime at;
  bool get coreAudit => const {
    'egress_complete',
    'egress_terminal',
    'egress_drain',
  }.contains(operation);

  @override
  bool operator ==(Object other) =>
      other is RuntimePersistenceFailure &&
      operation == other.operation &&
      reason == other.reason &&
      at == other.at;
  @override
  int get hashCode => Object.hash(operation, reason, at);
}

final class RecordingMaintenanceFailure {
  const RecordingMaintenanceFailure({
    required this.phase,
    required this.reason,
    required this.recovery,
    required this.at,
  });

  factory RecordingMaintenanceFailure.fromJson(Object? json) {
    const path = 'runtime.recordingMaintenanceFailure';
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'phase', 'reason', 'recovery', 'at'},
    );
    final phase = requireString(value, 'phase', path);
    final reason = requireString(value, 'reason', path);
    final recovery = requireString(value, 'recovery', path);
    if (!const {
          'drain',
          'select',
          'delete',
          'verify',
          'compact',
          'certify',
          'complete',
          'mirror',
        }.contains(phase) ||
        !const {'busy', 'timeout', 'canceled', 'failed'}.contains(reason) ||
        recovery != 'restart_required') {
      throw const ControlContractException(
        'recording maintenance diagnostic is invalid',
      );
    }
    return RecordingMaintenanceFailure(
      phase: phase,
      reason: reason,
      recovery: recovery,
      at: requireTimestamp(value, 'at', path),
    );
  }

  final String phase, reason, recovery;
  final DateTime at;

  @override
  bool operator ==(Object other) =>
      other is RecordingMaintenanceFailure &&
      phase == other.phase &&
      reason == other.reason &&
      recovery == other.recovery &&
      at == other.at;

  @override
  int get hashCode => Object.hash(phase, reason, recovery, at);
}

final class HostNetworkAccess {
  const HostNetworkAccess({
    required this.socksAddress,
    required this.vlessAvailable,
  });

  factory HostNetworkAccess.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'vlessAvailable'},
      optional: const {'socksAddress'},
    );
    return HostNetworkAccess(
      socksAddress: _optionalSocksAddress(value, path),
      vlessAvailable: requireBoolean(value, 'vlessAvailable', path),
    );
  }

  final String? socksAddress;
  final bool vlessAvailable;
}

final class RuntimeStatus {
  const RuntimeStatus({
    required this.ready,
    required this.productBuild,
    required this.state,
    required this.host,
    required this.schemaRevision,
    required this.storage,
    required this.environmentProjection,
    required this.unavailableEnvironments,
    required this.offlineHold,
    required this.instanceId,
    required this.startedAt,
    required this.stoppedAt,
    required this.stopReasonCode,
    this.storageFailure,
    this.recordingFailure,
    this.recordingMaintenanceFailure,
    this.recording,
    this.networkAccess,
  });

  factory RuntimeStatus.fromJson(
    Object? json, {
    required String expectedInstanceId,
  }) {
    final value = requireObject(json, 'status');
    requireFields(
      value,
      'status',
      required: const {
        'generation',
        'ready',
        'apiVersion',
        'productBuild',
        'statusKey',
        'runtime',
      },
      optional: const {'networkAccess'},
    );
    if (requireString(value, 'apiVersion', 'status') != 'v1') {
      throw const ControlContractException('status.apiVersion is unsupported');
    }
    final productBuild = requireString(value, 'productBuild', 'status');
    if (!_validDisplayLabel(productBuild, maximumBytes: 128)) {
      throw const ControlContractException('status.productBuild is invalid');
    }
    final runtime = requireObject(value['runtime'], 'status.runtime');
    requireFields(
      runtime,
      'status.runtime',
      required: const {
        'state',
        'instanceId',
        'host',
        'schemaRevision',
        'storage',
        'environmentProjection',
        'offlineHold',
        'startedAt',
      },
      optional: const {
        'stoppedAt',
        'stopReasonCode',
        'storageFailure',
        'recordingFailure',
        'recordingMaintenanceFailure',
        'recording',
      },
    );
    final instanceId = requireString(runtime, 'instanceId', 'status.runtime');
    if (instanceId != expectedInstanceId ||
        requireString(value, 'generation', 'status') != expectedInstanceId) {
      throw const ControlContractException(
        'status instance does not match session',
      );
    }
    final state = requireString(runtime, 'state', 'status.runtime');
    if (!const {
      'starting',
      'initialized',
      'degraded',
      'stopping',
      'stopped',
      'stop_failed',
    }.contains(state)) {
      throw const ControlContractException('status.runtime.state is invalid');
    }
    if (requireString(value, 'statusKey', 'status') != 'runtime.state.$state') {
      throw const ControlContractException('status.statusKey is inconsistent');
    }
    final host = requireString(runtime, 'host', 'status.runtime');
    final storage = requireString(runtime, 'storage', 'status.runtime');
    if (!const {'desktop', 'server'}.contains(host) ||
        !const {'healthy', 'unavailable'}.contains(storage)) {
      throw const ControlContractException('status runtime host is invalid');
    }
    final storageFailure = runtime.containsKey('storageFailure')
        ? RuntimePersistenceFailure.fromJson(runtime['storageFailure'])
        : null;
    final recordingFailure = runtime.containsKey('recordingFailure')
        ? RuntimePersistenceFailure.fromJson(runtime['recordingFailure'])
        : null;
    final recordingMaintenanceFailure =
        runtime.containsKey('recordingMaintenanceFailure')
        ? RecordingMaintenanceFailure.fromJson(
            runtime['recordingMaintenanceFailure'],
          )
        : null;
    if ((storageFailure != null &&
            (!storageFailure.coreAudit || storage != 'unavailable')) ||
        recordingFailure?.coreAudit == true) {
      throw const ControlContractException(
        'status failure impact is inconsistent',
      );
    }
    final projection = requireObject(
      runtime['environmentProjection'],
      'status.runtime.environmentProjection',
    );
    requireFields(
      projection,
      'status.runtime.environmentProjection',
      required: const {'state', 'unavailableEnvironments'},
    );
    final projectionState = requireString(
      projection,
      'state',
      'status.runtime.environmentProjection',
    );
    if (!const {
      'unrestored',
      'healthy',
      'unavailable',
    }.contains(projectionState)) {
      throw const ControlContractException(
        'status environment projection is invalid',
      );
    }
    final unavailableRaw = projection['unavailableEnvironments'];
    final unavailableEnvironments = unavailableRaw == null
        ? null
        : requireStringList(
            projection,
            'unavailableEnvironments',
            'status.runtime.environmentProjection',
          );
    if ((projectionState == 'unavailable') !=
            (unavailableEnvironments != null &&
                unavailableEnvironments.isNotEmpty) ||
        (unavailableEnvironments != null &&
            (unavailableEnvironments.toSet().length !=
                    unavailableEnvironments.length ||
                unavailableEnvironments.any(
                  (id) => !_resourceIdPattern.hasMatch(id),
                )))) {
      throw const ControlContractException(
        'status unavailable Environments are inconsistent',
      );
    }
    final stoppedAt = optionalTimestamp(runtime, 'stoppedAt', 'status.runtime');
    final stopReasonCode = optionalString(
      runtime,
      'stopReasonCode',
      'status.runtime',
    );
    if ((state == 'stopped' && (stoppedAt == null || stopReasonCode != null)) ||
        (state == 'stop_failed' &&
            (stoppedAt != null || stopReasonCode != 'shutdown_failed')) ||
        (!const {'stopped', 'stop_failed'}.contains(state) &&
            (stoppedAt != null || stopReasonCode != null))) {
      throw const ControlContractException(
        'status runtime terminal evidence is inconsistent',
      );
    }
    return RuntimeStatus(
      ready: requireBoolean(value, 'ready', 'status'),
      productBuild: productBuild,
      state: state,
      host: host,
      schemaRevision: requireInteger(
        runtime,
        'schemaRevision',
        'status.runtime',
      ),
      storage: storage,
      storageFailure: storageFailure,
      recordingFailure: recordingFailure,
      recordingMaintenanceFailure: recordingMaintenanceFailure,
      recording: runtime.containsKey('recording')
          ? RuntimeRecordingStatus.fromJson(runtime['recording'])
          : null,
      networkAccess: value.containsKey('networkAccess')
          ? HostNetworkAccess.fromJson(
              value['networkAccess'],
              'status.networkAccess',
            )
          : null,
      environmentProjection: projectionState,
      unavailableEnvironments: unavailableEnvironments == null
          ? null
          : List.unmodifiable(unavailableEnvironments),
      offlineHold: OfflineHoldSnapshot.fromJson(
        runtime['offlineHold'],
        path: 'status.runtime.offlineHold',
      ),
      instanceId: instanceId,
      startedAt: requireTimestamp(runtime, 'startedAt', 'status.runtime'),
      stoppedAt: stoppedAt,
      stopReasonCode: stopReasonCode,
    );
  }

  final bool ready;
  final HostNetworkAccess? networkAccess;
  final String productBuild;
  final String state;
  final String host;
  final int schemaRevision;
  final String storage;
  final RuntimePersistenceFailure? storageFailure, recordingFailure;
  final RecordingMaintenanceFailure? recordingMaintenanceFailure;
  final RuntimeRecordingStatus? recording;
  final String environmentProjection;
  final List<String>? unavailableEnvironments;
  final OfflineHoldSnapshot offlineHold;
  final String instanceId;
  final DateTime startedAt;
  final DateTime? stoppedAt;
  final String? stopReasonCode;

  bool get healthy => ready && state == 'initialized' && storage == 'healthy';
}

/// Digest-bound public certificate material for the native macOS guide.
final class RootCAMaterial {
  RootCAMaterial._({
    required this.rootRevision,
    required this.fingerprint,
    required Uint8List certificateDer,
  }) : _certificateDer = Uint8List.fromList(certificateDer);

  factory RootCAMaterial.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'rootRevision', 'fingerprint', 'certificateDerBase64'},
    );
    final revision = requireInteger(value, 'rootRevision', path, minimum: 1);
    final fingerprint = requireString(value, 'fingerprint', path);
    final encoded = requireString(value, 'certificateDerBase64', path);
    Uint8List certificateDer;
    try {
      certificateDer = base64Decode(encoded);
    } on FormatException {
      throw ControlContractException('$path certificate is invalid');
    }
    if (!_digestPattern.hasMatch(fingerprint) ||
        certificateDer.isEmpty ||
        certificateDer.length > 64 * 1024 ||
        base64Encode(certificateDer) != encoded ||
        crypto.sha256.convert(certificateDer).toString() != fingerprint) {
      throw ControlContractException('$path certificate is invalid');
    }
    return RootCAMaterial._(
      rootRevision: revision,
      fingerprint: fingerprint,
      certificateDer: certificateDer,
    );
  }

  final int rootRevision;
  final String fingerprint;
  final Uint8List _certificateDer;

  Uint8List get certificateDer => Uint8List.fromList(_certificateDer);

  String get certificateDerBase64 => base64Encode(_certificateDer);
}

/// Public, non-secret Root CA state. Certificate presence and OS trust are
/// deliberately separate axes: an object can exist without being trusted.
final class RootCAStatus {
  const RootCAStatus({
    required this.rootRevision,
    required this.fingerprint,
    required this.algorithm,
    required this.notBefore,
    required this.notAfter,
    required this.rootValid,
    required this.certificatePresent,
    required this.trustDecision,
    required this.evidenceRevision,
    required this.observedAt,
    required this.available,
    required this.reason,
  });

  factory RootCAStatus.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: {
        'rootRevision',
        'fingerprint',
        'algorithm',
        'notBefore',
        'notAfter',
        'rootValid',
        'certificatePresence',
        'trustDecision',
        'observedAt',
        'available',
      },
      optional: const {'evidenceRevision', 'reason'},
    );
    final rootRevision = requireInteger(
      value,
      'rootRevision',
      path,
      minimum: 1,
    );
    final fingerprint = requireString(value, 'fingerprint', path);
    final notBefore = requireTimestamp(value, 'notBefore', path);
    final notAfter = requireTimestamp(value, 'notAfter', path);
    final certificatePresent = requireString(
      value,
      'certificatePresence',
      path,
    );
    final trustDecision = requireString(value, 'trustDecision', path);
    final evidenceRevision = optionalString(value, 'evidenceRevision', path);
    final reason = optionalString(value, 'reason', path);
    final rootValid = requireBoolean(value, 'rootValid', path);
    final available = requireBoolean(value, 'available', path);
    if (!_digestPattern.hasMatch(fingerprint) ||
        requireString(value, 'algorithm', path) != 'ecdsa-p256' ||
        !notAfter.isAfter(notBefore) ||
        !const {'present', 'absent', 'unknown'}.contains(certificatePresent) ||
        !const {'trusted', 'untrusted', 'unknown'}.contains(trustDecision) ||
        (certificatePresent == 'absent' && trustDecision == 'trusted') ||
        (available &&
            (!rootValid ||
                certificatePresent == 'unknown' ||
                trustDecision == 'unknown')) ||
        (evidenceRevision != null && evidenceRevision.isEmpty) ||
        (reason != null && reason.length > 128)) {
      throw ControlContractException('$path is invalid');
    }
    return RootCAStatus(
      rootRevision: rootRevision,
      fingerprint: fingerprint,
      algorithm: 'ecdsa-p256',
      notBefore: notBefore,
      notAfter: notAfter,
      rootValid: rootValid,
      certificatePresent: certificatePresent,
      trustDecision: trustDecision,
      evidenceRevision: evidenceRevision,
      observedAt: requireTimestamp(value, 'observedAt', path),
      available: available,
      reason: reason,
    );
  }

  final int rootRevision;
  final String fingerprint;
  final String algorithm;
  final DateTime notBefore;
  final DateTime notAfter;
  final bool rootValid;
  final String certificatePresent;
  final String trustDecision;
  final String? evidenceRevision;
  final DateTime observedAt;
  final bool available;
  final String? reason;

  bool get installed =>
      available &&
      certificatePresent == 'present' &&
      trustDecision == 'trusted';

  bool get needsTrust =>
      available &&
      certificatePresent == 'present' &&
      trustDecision != 'trusted';

  RootCAStatus copyWith({
    String? certificatePresent,
    String? trustDecision,
    bool? available,
    String? reason,
    bool clearReason = false,
  }) => RootCAStatus(
    rootRevision: rootRevision,
    fingerprint: fingerprint,
    algorithm: algorithm,
    notBefore: notBefore,
    notAfter: notAfter,
    rootValid: rootValid,
    certificatePresent: certificatePresent ?? this.certificatePresent,
    trustDecision: trustDecision ?? this.trustDecision,
    evidenceRevision: evidenceRevision,
    observedAt: observedAt,
    available: available ?? this.available,
    reason: clearReason ? null : reason ?? this.reason,
  );
}

final class RootCAActionResult {
  const RootCAActionResult({
    required this.status,
    required this.resultStatus,
    required this.reason,
    required this.completed,
    required this.restartRequired,
  });

  factory RootCAActionResult.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'status',
        'resultStatus',
        'reason',
        'completed',
        'restartRequired',
      },
    );
    final resultStatus = requireString(value, 'resultStatus', path);
    final reason = requireString(value, 'reason', path);
    final completed = requireBoolean(value, 'completed', path);
    final restartRequired = requireBoolean(value, 'restartRequired', path);
    final status = RootCAStatus.fromJson(value['status'], '$path.status');
    if (resultStatus != 'applied' ||
        reason != 'applied' ||
        completed ||
        !restartRequired ||
        status.certificatePresent != 'absent' ||
        status.trustDecision != 'untrusted') {
      throw ControlContractException('$path restart state is invalid');
    }
    return RootCAActionResult(
      status: status,
      resultStatus: resultStatus,
      reason: reason,
      completed: completed,
      restartRequired: restartRequired,
    );
  }

  final RootCAStatus status;
  final String resultStatus;
  final String reason;
  final bool completed;
  final bool restartRequired;
}

final class UpstreamEndpoint {
  const UpstreamEndpoint({
    required this.id,
    required this.displayName,
    required this.origin,
    required this.realmId,
    required this.backendProtocols,
    required this.capabilities,
    required this.accountKinds,
    required this.state,
    required this.revision,
  });

  factory UpstreamEndpoint.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'displayName',
        'origin',
        'realmId',
        'backendProtocols',
        'capabilities',
        'accountKinds',
        'state',
        'revision',
      },
    );
    final originText = requireString(value, 'origin', path);
    final origin = Uri.tryParse(originText);
    if (origin == null || !isCanonicalProviderOrigin(originText)) {
      throw ControlContractException(
        '$path.origin must be a canonical provider origin',
      );
    }
    final backendProtocols = requireStringList(value, 'backendProtocols', path);
    if (!validUpstreamBackendProtocols(backendProtocols)) {
      throw ControlContractException(
        '$path.backendProtocols must be a non-empty explicit protocol set',
      );
    }
    return UpstreamEndpoint(
      id: requireString(value, 'id', path),
      displayName: requireString(value, 'displayName', path),
      origin: origin,
      realmId: requireString(value, 'realmId', path),
      backendProtocols: List.unmodifiable(backendProtocols),
      capabilities: requireStringList(value, 'capabilities', path),
      accountKinds: requireStringList(value, 'accountKinds', path),
      state: requireString(value, 'state', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
    );
  }

  final String id;
  final String displayName;
  final Uri origin;
  final String realmId;
  final List<String> backendProtocols;
  final List<String> capabilities;
  final List<String> accountKinds;
  final String state;
  final int revision;
}

/// One opaque model ID advertised by a particular upstream Endpoint.
///
/// This is availability evidence, not a provider taxonomy. The ID is retained
/// exactly as returned by the Endpoint's own model catalog.
final class UpstreamModel {
  const UpstreamModel({
    required this.id,
    required this.displayName,
    required this.ownedBy,
    required this.verifiedAvailable,
    required this.contextLimit,
    required this.outputLimit,
    this.availableCyberPrograms,
  });

  factory UpstreamModel.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'displayName',
        'ownedBy',
        'verifiedAvailable',
        'contextLimit',
        'outputLimit',
      },
      optional: const {'availableCyberPrograms'},
    );
    final id = requireString(value, 'id', path);
    final displayName = requireStringValue(value, 'displayName', path);
    final ownedBy = requireStringValue(value, 'ownedBy', path);
    if (!_validOpaqueModelId(id) ||
        !_validOptionalCatalogText(displayName, maximumBytes: 512) ||
        !_validOptionalCatalogText(ownedBy, maximumBytes: 512)) {
      throw ControlContractException('$path Endpoint model is invalid');
    }
    return UpstreamModel(
      id: id,
      displayName: displayName,
      ownedBy: ownedBy,
      verifiedAvailable: requireBoolean(value, 'verifiedAvailable', path),
      contextLimit: requireInteger(value, 'contextLimit', path, minimum: 0),
      outputLimit: requireInteger(value, 'outputLimit', path, minimum: 0),
      availableCyberPrograms: value['availableCyberPrograms'] == null
          ? null
          : List.unmodifiable(
              requireStringList(value, 'availableCyberPrograms', path),
            ),
    );
  }

  final String id;
  final String displayName;
  final String ownedBy;
  final bool verifiedAvailable;
  final int contextLimit;
  final int outputLimit;

  /// Null means the endpoint did not provide capability evidence.
  final List<String>? availableCyberPrograms;
}

/// A point-in-time model catalog for exactly one upstream Endpoint.
///
/// Availability is proved live through one explicit Account belonging to the
/// Endpoint. No metadata directory participates in this authority.
final class UpstreamModelCatalog {
  const UpstreamModelCatalog({
    required this.endpointId,
    required this.endpointRevision,
    required this.accountId,
    required this.accountRevision,
    required this.credentialEpoch,
    required this.observedAt,
    required this.availabilitySource,
    required this.models,
  });

  factory UpstreamModelCatalog.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'endpointId',
        'endpointRevision',
        'accountId',
        'accountRevision',
        'credentialEpoch',
        'observedAt',
        'availabilitySource',
        'models',
      },
    );
    final endpointId = _requireResourceId(value, 'endpointId', path);
    final accountId = _requireResourceId(value, 'accountId', path);
    final availabilitySource = requireString(value, 'availabilitySource', path);
    final rawModels = requireList(value['models'], '$path.models');
    if (availabilitySource != 'endpoint' || rawModels.length > 16384) {
      throw ControlContractException('$path catalog authority is invalid');
    }
    final models = rawModels.indexed
        .map(
          (entry) =>
              UpstreamModel.fromJson(entry.$2, '$path.models[${entry.$1}]'),
        )
        .toList(growable: false);
    final verified = availabilitySource == 'endpoint';
    if (models.map((model) => model.id).toSet().length != models.length ||
        models.any((model) => model.verifiedAvailable != verified)) {
      throw ControlContractException('$path model availability is invalid');
    }
    return UpstreamModelCatalog(
      endpointId: endpointId,
      endpointRevision: requireInteger(
        value,
        'endpointRevision',
        path,
        minimum: 1,
      ),
      accountId: accountId,
      accountRevision: requireInteger(
        value,
        'accountRevision',
        path,
        minimum: 1,
      ),
      credentialEpoch: requireInteger(
        value,
        'credentialEpoch',
        path,
        minimum: 1,
      ),
      observedAt: requireTimestamp(value, 'observedAt', path),
      availabilitySource: availabilitySource,
      models: List.unmodifiable(models),
    );
  }

  final String endpointId;
  final int endpointRevision;
  final String accountId;
  final int accountRevision;
  final int credentialEpoch;
  final DateTime observedAt;
  final String availabilitySource;
  final List<UpstreamModel> models;

  bool get verifiedFromEndpoint => availabilitySource == 'endpoint';
}

/// Descriptive metadata for a request-side model ID that an Agent may send.
/// This never proves that an upstream Endpoint accepts the same identifier.
final class ClientModel {
  const ClientModel({
    required this.id,
    required this.canonicalId,
    required this.displayName,
    required this.description,
    required this.family,
    required this.reasoning,
    required this.toolCalls,
    required this.structuredOutput,
    required this.attachments,
    required this.openWeights,
    required this.contextLimit,
    required this.outputLimit,
    required this.inputModalities,
    required this.outputModalities,
    required this.knowledgeCutoff,
    required this.releaseDate,
  });

  factory ClientModel.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'canonicalId',
        'displayName',
        'description',
        'family',
        'reasoning',
        'toolCalls',
        'structuredOutput',
        'attachments',
        'openWeights',
        'contextLimit',
        'outputLimit',
        'inputModalities',
        'outputModalities',
        'knowledgeCutoff',
        'releaseDate',
      },
    );
    final id = requireString(value, 'id', path);
    final canonicalId = requireString(value, 'canonicalId', path);
    final displayName = requireStringValue(value, 'displayName', path);
    final description = requireStringValue(value, 'description', path);
    final family = requireStringValue(value, 'family', path);
    final knowledgeCutoff = requireStringValue(value, 'knowledgeCutoff', path);
    final releaseDate = requireStringValue(value, 'releaseDate', path);
    final inputs = requireStringList(value, 'inputModalities', path);
    final outputs = requireStringList(value, 'outputModalities', path);
    if (!_validCatalogText(id, maximumBytes: 256) ||
        !_validCatalogText(canonicalId, maximumBytes: 512) ||
        !_validOptionalCatalogText(displayName, maximumBytes: 512) ||
        !_validOptionalCatalogText(description, maximumBytes: 8192) ||
        !_validOptionalCatalogText(family, maximumBytes: 512) ||
        !_validOptionalCatalogText(knowledgeCutoff, maximumBytes: 512) ||
        !_validOptionalCatalogText(releaseDate, maximumBytes: 512) ||
        inputs.toSet().length != inputs.length ||
        outputs.toSet().length != outputs.length) {
      throw ControlContractException('$path client model metadata is invalid');
    }
    return ClientModel(
      id: id,
      canonicalId: canonicalId,
      displayName: displayName,
      description: description,
      family: family,
      reasoning: requireBoolean(value, 'reasoning', path),
      toolCalls: requireBoolean(value, 'toolCalls', path),
      structuredOutput: requireBoolean(value, 'structuredOutput', path),
      attachments: requireBoolean(value, 'attachments', path),
      openWeights: requireBoolean(value, 'openWeights', path),
      contextLimit: requireInteger(value, 'contextLimit', path, minimum: 0),
      outputLimit: requireInteger(value, 'outputLimit', path, minimum: 0),
      inputModalities: List.unmodifiable(inputs),
      outputModalities: List.unmodifiable(outputs),
      knowledgeCutoff: knowledgeCutoff,
      releaseDate: releaseDate,
    );
  }

  final String id;
  final String canonicalId;
  final String displayName;
  final String description;
  final String family;
  final bool reasoning;
  final bool toolCalls;
  final bool structuredOutput;
  final bool attachments;
  final bool openWeights;
  final int contextLimit;
  final int outputLimit;
  final List<String> inputModalities;
  final List<String> outputModalities;
  final String knowledgeCutoff;
  final String releaseDate;
}

/// Request-side catalog supplied by models.dev for one client protocol.
final class ClientModelCatalog {
  const ClientModelCatalog({
    required this.protocol,
    required this.providerId,
    required this.metadataSource,
    required this.models,
  });

  factory ClientModelCatalog.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'protocol', 'providerId', 'metadataSource', 'models'},
    );
    final protocol = requireString(value, 'protocol', path);
    final providerId = requireString(value, 'providerId', path);
    final metadataSource = requireString(value, 'metadataSource', path);
    final expectedProvider = protocol == 'anthropic_messages'
        ? 'anthropic'
        : const {'openai_responses', 'openai_chat'}.contains(protocol)
        ? 'openai'
        : '';
    final rawModels = requireList(value['models'], '$path.models');
    if (expectedProvider.isEmpty ||
        providerId != expectedProvider ||
        metadataSource != 'models.dev' ||
        rawModels.length > 16384) {
      throw ControlContractException('$path client model catalog is invalid');
    }
    final models = rawModels.indexed
        .map(
          (entry) =>
              ClientModel.fromJson(entry.$2, '$path.models[${entry.$1}]'),
        )
        .toList(growable: false);
    if (models.map((model) => model.id).toSet().length != models.length ||
        models.any((model) => model.canonicalId != '$providerId/${model.id}')) {
      throw ControlContractException(
        '$path client model identities are invalid',
      );
    }
    return ClientModelCatalog(
      protocol: protocol,
      providerId: providerId,
      metadataSource: metadataSource,
      models: List.unmodifiable(models),
    );
  }

  final String protocol;
  final String providerId;
  final String metadataSource;
  final List<ClientModel> models;
}

bool _validCatalogText(String value, {required int maximumBytes}) =>
    value.isNotEmpty &&
    value.trim() == value &&
    utf8.encode(value).length <= maximumBytes &&
    !value.contains('\uFEFF') &&
    !_containsControlCharacter(value);

bool _validOpaqueModelId(String value) =>
    value.isNotEmpty &&
    utf8.encode(value).length <= 256 &&
    !value.contains('\uFEFF') &&
    !_containsControlCharacter(value);

bool _validOptionalCatalogText(String value, {required int maximumBytes}) =>
    value.isEmpty || _validCatalogText(value, maximumBytes: maximumBytes);

/// Allowlisted, unverified JWT metadata. This is never authentication authority.
final class ProviderTokenInfo {
  const ProviderTokenInfo({
    this.chatgptAccountId,
    this.email,
    this.userId,
    this.planType,
    this.issuedAt,
    this.authenticatedAt,
    this.expiresAt,
  });

  factory ProviderTokenInfo.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {},
      optional: const {
        'chatgptAccountId',
        'email',
        'userId',
        'planType',
        'issuedAt',
        'authenticatedAt',
        'expiresAt',
      },
    );
    String? claim(String key) {
      final text = optionalString(value, key, path);
      if (text != null && !_validCatalogText(text, maximumBytes: 512)) {
        throw ControlContractException('$path.$key is invalid');
      }
      return text;
    }

    return ProviderTokenInfo(
      chatgptAccountId: claim('chatgptAccountId'),
      email: claim('email'),
      userId: claim('userId'),
      planType: claim('planType'),
      issuedAt: optionalTimestamp(value, 'issuedAt', path),
      authenticatedAt: optionalTimestamp(value, 'authenticatedAt', path),
      expiresAt: optionalTimestamp(value, 'expiresAt', path),
    );
  }

  final String? chatgptAccountId;
  final String? email;
  final String? userId;
  final String? planType;
  final DateTime? issuedAt;
  final DateTime? authenticatedAt;
  final DateTime? expiresAt;
}

final class CodexOAuthAccount {
  const CodexOAuthAccount({
    required this.chatgptAccountId,
    required this.email,
    required this.userId,
    required this.planType,
    required this.fedRamp,
    required this.expiresAt,
    required this.lastRefresh,
    required this.state,
  });

  factory CodexOAuthAccount.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'chatgptAccountId', 'fedRamp', 'lastRefresh', 'state'},
      optional: const {'email', 'userId', 'planType', 'expiresAt'},
    );
    final state = requireString(value, 'state', path);
    if (!const {'ready', 'refresh_due', 'reconnect_required'}.contains(state)) {
      throw ControlContractException('$path.state is invalid');
    }
    return CodexOAuthAccount(
      chatgptAccountId: requireString(value, 'chatgptAccountId', path),
      email: optionalString(value, 'email', path),
      userId: optionalString(value, 'userId', path),
      planType: optionalString(value, 'planType', path),
      fedRamp: requireBoolean(value, 'fedRamp', path),
      expiresAt: optionalTimestamp(value, 'expiresAt', path),
      lastRefresh: requireTimestamp(value, 'lastRefresh', path),
      state: state,
    );
  }

  final String chatgptAccountId;
  final String? email;
  final String? userId;
  final String? planType;
  final bool fedRamp;
  final DateTime? expiresAt;
  final DateTime lastRefresh;
  final String state;
}

final class CodexLogin {
  const CodexLogin({
    required this.id,
    required this.state,
    required this.callbackMode,
    required this.authorizationUrl,
    required this.expiresAt,
    this.accountId,
    this.reason,
  });

  factory CodexLogin.fromJson(Object? json) {
    const path = 'codexLogin';
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'state',
        'callbackMode',
        'authorizationUrl',
        'expiresAt',
      },
      optional: const {'accountId', 'reason'},
    );
    final id = requireString(value, 'id', path);
    final state = requireString(value, 'state', path);
    final mode = requireString(value, 'callbackMode', path);
    final rawUrl = value['authorizationUrl'];
    final accountId = value['accountId'];
    final reason = value['reason'];
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(id) ||
        !const {
          'pending',
          'exchanging',
          'completed',
          'failed',
          'expired',
          'cancelled',
        }.contains(state) ||
        !const {'loopback', 'manual'}.contains(mode) ||
        rawUrl is! String ||
        (reason != null &&
            !const {
              'login_denied',
              'login_exchange_failed',
              'login_account_save_failed',
              'login_identity_mismatch',
              'login_account_changed',
              'login_expired',
            }.contains(reason)) ||
        (state == 'completed'
            ? accountId is! String ||
                  !RegExp(r'^[a-z0-9][a-z0-9._-]{0,127}$').hasMatch(accountId)
            : accountId != null)) {
      throw const ControlContractException('Codex login response is invalid');
    }
    if (state == 'pending') {
      final url = Uri.tryParse(rawUrl);
      if (url == null ||
          url.scheme != 'https' ||
          url.host != 'auth.openai.com' ||
          url.hasPort ||
          url.userInfo.isNotEmpty ||
          url.path != '/oauth/authorize' ||
          url.hasFragment ||
          url.queryParameters['code_challenge_method'] != 'S256') {
        throw const ControlContractException(
          'Codex authorization URL is invalid',
        );
      }
    } else if (rawUrl.isNotEmpty) {
      throw const ControlContractException(
        'Finished Codex login retained an authorization URL',
      );
    }
    return CodexLogin(
      id: id,
      state: state,
      callbackMode: mode,
      authorizationUrl: rawUrl,
      expiresAt: requireTimestamp(value, 'expiresAt', path),
      accountId: accountId as String?,
      reason: reason as String?,
    );
  }

  final String id;
  final String state;
  final String callbackMode;
  final String authorizationUrl;
  final DateTime expiresAt;
  final String? accountId;
  final String? reason;
  bool get active => state == 'pending' || state == 'exchanging';
}

const providerAccountCyberAccessPrograms = <String>[
  'standard',
  'daybreak_blue',
  'daybreak_red',
];

final class ProtocolPathCapability {
  const ProtocolPathCapability({
    required this.clientProtocol,
    required this.backendProtocol,
    required this.translated,
    required this.chatgptTarget,
  });

  factory ProtocolPathCapability.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'clientProtocol',
        'backendProtocol',
        'translated',
        'chatgptTarget',
      },
    );
    final clientProtocol = requireString(value, 'clientProtocol', path);
    final backendProtocol = requireString(value, 'backendProtocol', path);
    final translated = requireBoolean(value, 'translated', path);
    final chatgptTarget = requireString(value, 'chatgptTarget', path);
    if (!upstreamBackendProtocols.contains(clientProtocol) ||
        !upstreamBackendProtocols.contains(backendProtocol) ||
        translated != (clientProtocol != backendProtocol) ||
        !const {'native', 'refused', 'opt_in'}.contains(chatgptTarget)) {
      throw ControlContractException('$path protocol path is invalid');
    }
    return ProtocolPathCapability(
      clientProtocol: clientProtocol,
      backendProtocol: backendProtocol,
      translated: translated,
      chatgptTarget: chatgptTarget,
    );
  }

  static List<ProtocolPathCapability> listFromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'items'});
    final items = requireList(value['items'], '$path.items');
    if (items.isEmpty || items.length > 64) {
      throw ControlContractException('$path.items length is invalid');
    }
    return List.unmodifiable([
      for (final (index, item) in items.indexed)
        ProtocolPathCapability.fromJson(item, '$path.items[$index]'),
    ]);
  }

  final String clientProtocol;
  final String backendProtocol;
  final bool translated;
  final String chatgptTarget;

  @override
  bool operator ==(Object other) =>
      other is ProtocolPathCapability &&
      other.clientProtocol == clientProtocol &&
      other.backendProtocol == backendProtocol &&
      other.translated == translated &&
      other.chatgptTarget == chatgptTarget;

  @override
  int get hashCode =>
      Object.hash(clientProtocol, backendProtocol, translated, chatgptTarget);
}

/// Fallback pairs used when an older Runtime answers 404 to
/// `/api/v1/protocol-paths`: it predates Claude Code on OpenAI Responses.
const builtInLegacyProtocolPaths = <ProtocolPathCapability>[
  ProtocolPathCapability(
    clientProtocol: 'anthropic_messages',
    backendProtocol: 'anthropic_messages',
    translated: false,
    chatgptTarget: 'native',
  ),
  ProtocolPathCapability(
    clientProtocol: 'anthropic_messages',
    backendProtocol: 'openai_chat',
    translated: true,
    chatgptTarget: 'refused',
  ),
  ProtocolPathCapability(
    clientProtocol: 'openai_responses',
    backendProtocol: 'openai_responses',
    translated: false,
    chatgptTarget: 'native',
  ),
  ProtocolPathCapability(
    clientProtocol: 'openai_responses',
    backendProtocol: 'openai_chat',
    translated: true,
    chatgptTarget: 'refused',
  ),
];

final class ProviderAccount {
  const ProviderAccount({
    required this.id,
    required this.displayName,
    this.note = '',
    this.noteRevision = 0,
    required this.credentialOrigin,
    required this.linkedEndpointIds,
    this.associationRevision = 1,
    required this.kind,
    required this.realmId,
    required this.state,
    required this.revision,
    required this.credentialState,
    required this.credentialEpoch,
    required this.setHeaderNames,
    required this.deleteHeaderNames,
    this.codexOAuth,
    this.tokenInfo,
    this.settingsRevision = 1,
    this.automaticRefresh = false,
    this.cyberAccessProgram = 'standard',
    this.supportsAutomaticRefresh = false,
    this.allowTranslatedClients = false,
    this.supportsTranslatedClients = false,
    this.egressProfile,
  });

  factory ProviderAccount.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'displayName',
        'credentialOrigin',
        'linkedEndpointIds',
        'associationRevision',
        'kind',
        'realmId',
        'state',
        'revision',
        'credentialState',
        'credentialEpoch',
        'setHeaderNames',
        'deleteHeaderNames',
        'note',
        'noteRevision',
        'settingsRevision',
        'automaticRefresh',
        'supportsAutomaticRefresh',
        'egressProfile',
      },
      optional: const {
        'codexOAuth',
        'tokenInfo',
        'cyberAccessProgram',
        'allowTranslatedClients',
        'supportsTranslatedClients',
      },
    );
    final note = requireStringValue(value, 'note', path);
    final noteRevision = requireInteger(value, 'noteRevision', path);
    if (!validProviderAccountNote(note) ||
        (note.isNotEmpty && noteRevision == 0)) {
      throw ControlContractException('$path account note is invalid');
    }
    final credentialState = requireString(value, 'credentialState', path);
    final credentialEpoch = requireInteger(value, 'credentialEpoch', path);
    if (!const {
          'ready',
          'disabled',
          'credential_missing',
          'credential_unavailable',
        }.contains(credentialState) ||
        (credentialState == 'ready' && credentialEpoch == 0) ||
        ((credentialState == 'disabled' ||
                credentialState == 'credential_missing') &&
            credentialEpoch != 0)) {
      throw ControlContractException(
        '$path credential state and epoch are inconsistent',
      );
    }
    final setHeaderNames = _requireProviderHeaderNames(
      value['setHeaderNames'],
      '$path.setHeaderNames',
    );
    final deleteHeaderNames = _requireProviderHeaderNames(
      value['deleteHeaderNames'],
      '$path.deleteHeaderNames',
    );
    final allHeaderNames = [
      ...setHeaderNames,
      ...deleteHeaderNames,
    ].map((name) => name.toLowerCase()).toList(growable: false);
    if (allHeaderNames.length > 64 ||
        allHeaderNames.toSet().length != allHeaderNames.length) {
      throw ControlContractException('$path Header policy is inconsistent');
    }
    final kind = requireString(value, 'kind', path);
    final supportsAutomaticRefresh = requireBoolean(
      value,
      'supportsAutomaticRefresh',
      path,
    );
    final automaticRefresh = requireBoolean(value, 'automaticRefresh', path);
    final supportsTranslatedClients =
        value.containsKey('supportsTranslatedClients')
        ? requireBoolean(value, 'supportsTranslatedClients', path)
        : false;
    final allowTranslatedClients = value.containsKey('allowTranslatedClients')
        ? requireBoolean(value, 'allowTranslatedClients', path)
        : false;
    if (allowTranslatedClients && !supportsTranslatedClients) {
      throw ControlContractException('$path unsupported translated clients');
    }
    final cyberAccessProgram = value.containsKey('cyberAccessProgram')
        ? requireString(value, 'cyberAccessProgram', path)
        : 'standard';
    if (!providerAccountCyberAccessPrograms.contains(cyberAccessProgram)) {
      throw ControlContractException('$path cyber access program is invalid');
    }
    if (automaticRefresh && !supportsAutomaticRefresh) {
      throw ControlContractException('$path unsupported automatic refresh');
    }
    final codexOAuth = value['codexOAuth'] == null
        ? null
        : CodexOAuthAccount.fromJson(value['codexOAuth'], '$path.codexOAuth');
    if ((kind == 'codex_oauth' &&
            credentialState == 'ready' &&
            codexOAuth == null) ||
        (kind != 'codex_oauth' && codexOAuth != null)) {
      throw ControlContractException(
        '$path Codex OAuth identity is inconsistent with the Account kind',
      );
    }
    final credentialOrigin = requireString(value, 'credentialOrigin', path);
    final links = requireStringList(value, 'linkedEndpointIds', path);
    if (!isCanonicalProviderOrigin(credentialOrigin) ||
        links.length > 128 ||
        links.toSet().length != links.length ||
        links.any(
          (id) => !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$').hasMatch(id),
        )) {
      throw ControlContractException(
        '$path credential origin or account links are invalid',
      );
    }
    return ProviderAccount(
      id: requireString(value, 'id', path),
      displayName: requireString(value, 'displayName', path),
      note: note,
      noteRevision: noteRevision,
      credentialOrigin: credentialOrigin,
      linkedEndpointIds: List.unmodifiable(links),
      associationRevision: requireInteger(
        value,
        'associationRevision',
        path,
        minimum: 1,
      ),
      kind: kind,
      realmId: requireString(value, 'realmId', path),
      state: requireString(value, 'state', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      credentialState: credentialState,
      credentialEpoch: credentialEpoch,
      setHeaderNames: List.unmodifiable(setHeaderNames),
      deleteHeaderNames: List.unmodifiable(deleteHeaderNames),
      codexOAuth: codexOAuth,
      tokenInfo: value['tokenInfo'] == null
          ? null
          : ProviderTokenInfo.fromJson(value['tokenInfo'], '$path.tokenInfo'),
      settingsRevision: requireInteger(
        value,
        'settingsRevision',
        path,
        minimum: 1,
      ),
      automaticRefresh: automaticRefresh,
      cyberAccessProgram: cyberAccessProgram,
      supportsAutomaticRefresh: supportsAutomaticRefresh,
      allowTranslatedClients: allowTranslatedClients,
      supportsTranslatedClients: supportsTranslatedClients,
      egressProfile: value['egressProfile'] == null
          ? null
          : EgressProfileRevision.fromJson(
              value['egressProfile'],
              '$path.egressProfile',
            ),
    );
  }

  final String id;
  final String displayName;
  final String note;
  final int noteRevision;
  final String credentialOrigin;
  final List<String> linkedEndpointIds;
  final int associationRevision;
  final String kind;
  final String realmId;
  final String state;
  final int revision;
  final String credentialState;
  final int credentialEpoch;
  final List<String> setHeaderNames;
  final List<String> deleteHeaderNames;
  final CodexOAuthAccount? codexOAuth;
  final ProviderTokenInfo? tokenInfo;
  final int settingsRevision;
  final bool automaticRefresh;
  final String cyberAccessProgram;
  final bool supportsAutomaticRefresh;
  final bool allowTranslatedClients;
  final bool supportsTranslatedClients;
  final EgressProfileRevision? egressProfile;

  bool isLinkedTo(String endpointId) => linkedEndpointIds.contains(endpointId);

  bool canLinkTo(UpstreamEndpoint endpoint) =>
      credentialOrigin == endpoint.origin.toString() &&
      endpoint.accountKinds.contains(kind) &&
      endpoint.state == 'active';

  ProviderAccount withAssociations(List<String> ids, int revision) =>
      ProviderAccount(
        id: id,
        displayName: displayName,
        note: note,
        noteRevision: noteRevision,
        credentialOrigin: credentialOrigin,
        linkedEndpointIds: List.unmodifiable(ids),
        associationRevision: revision,
        kind: kind,
        realmId: realmId,
        state: state,
        revision: this.revision,
        credentialState: credentialState,
        credentialEpoch: credentialEpoch,
        setHeaderNames: setHeaderNames,
        deleteHeaderNames: deleteHeaderNames,
        codexOAuth: codexOAuth,
        tokenInfo: tokenInfo,
        settingsRevision: settingsRevision,
        automaticRefresh: automaticRefresh,
        cyberAccessProgram: cyberAccessProgram,
        supportsAutomaticRefresh: supportsAutomaticRefresh,
        allowTranslatedClients: allowTranslatedClients,
        supportsTranslatedClients: supportsTranslatedClients,
        egressProfile: egressProfile,
      );

  ProviderAccount withNote(String note, int noteRevision) => ProviderAccount(
    id: id,
    displayName: displayName,
    note: note,
    noteRevision: noteRevision,
    credentialOrigin: credentialOrigin,
    linkedEndpointIds: linkedEndpointIds,
    associationRevision: associationRevision,
    kind: kind,
    realmId: realmId,
    state: state,
    revision: revision,
    credentialState: credentialState,
    credentialEpoch: credentialEpoch,
    setHeaderNames: setHeaderNames,
    deleteHeaderNames: deleteHeaderNames,
    codexOAuth: codexOAuth,
    tokenInfo: tokenInfo,
    settingsRevision: settingsRevision,
    automaticRefresh: automaticRefresh,
    cyberAccessProgram: cyberAccessProgram,
    supportsAutomaticRefresh: supportsAutomaticRefresh,
    allowTranslatedClients: allowTranslatedClients,
    supportsTranslatedClients: supportsTranslatedClients,
    egressProfile: egressProfile,
  );

  ProviderAccount withSettings({
    required int settingsRevision,
    required EgressProfileRevision? egressProfile,
    required bool automaticRefresh,
    String? cyberAccessProgram,
    bool? allowTranslatedClients,
  }) => ProviderAccount(
    id: id,
    displayName: displayName,
    note: note,
    noteRevision: noteRevision,
    credentialOrigin: credentialOrigin,
    linkedEndpointIds: linkedEndpointIds,
    associationRevision: associationRevision,
    kind: kind,
    realmId: realmId,
    state: state,
    revision: revision,
    credentialState: credentialState,
    credentialEpoch: credentialEpoch,
    setHeaderNames: setHeaderNames,
    deleteHeaderNames: deleteHeaderNames,
    codexOAuth: codexOAuth,
    tokenInfo: tokenInfo,
    settingsRevision: settingsRevision,
    automaticRefresh: automaticRefresh,
    cyberAccessProgram: cyberAccessProgram ?? this.cyberAccessProgram,
    supportsAutomaticRefresh: supportsAutomaticRefresh,
    allowTranslatedClients:
        allowTranslatedClients ?? this.allowTranslatedClients,
    supportsTranslatedClients: supportsTranslatedClients,
    egressProfile: egressProfile,
  );

  bool get usable =>
      state == 'active' &&
      credentialState == 'ready' &&
      codexOAuth?.state != 'reconnect_required';
}

const maxProviderAccountNoteCharacters = 256;

bool validProviderAccountNote(String note) =>
    note.trim() == note &&
    note.runes.length <= maxProviderAccountNoteCharacters &&
    !note.runes.any(
      (value) =>
          value < 32 ||
          (value >= 127 && value <= 159) ||
          (value >= 0xd800 && value <= 0xdfff),
    );

final _providerHeaderNamePattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

const _transportOwnedProviderHeaders = <String>{
  'connection',
  'content-length',
  'host',
  'keep-alive',
  'proxy-connection',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
};

List<String> _requireProviderHeaderNames(Object? json, String path) {
  final items = requireList(json, path);
  if (items.length > 64) {
    throw ControlContractException('$path has too many Header names');
  }
  final result = <String>[];
  var previous = '';
  for (final (index, item) in items.indexed) {
    if (item is! String ||
        item.isEmpty ||
        item.trim() != item ||
        utf8.encode(item).length > 256 ||
        !_providerHeaderNamePattern.hasMatch(item) ||
        _transportOwnedProviderHeaders.contains(item.toLowerCase()) ||
        item.compareTo(previous) <= 0) {
      throw ControlContractException('$path[$index] Header name is invalid');
    }
    result.add(item);
    previous = item;
  }
  return result;
}

/// Ephemeral secret input. Values cross the control boundary once and are
/// intentionally absent from [ProviderAccount] read projections.
final class ProviderAccountHeaderPolicy {
  const ProviderAccountHeaderPolicy({
    this.setHeaders = const {},
    this.deleteHeaders = const [],
  });

  final Map<String, String> setHeaders;
  final List<String> deleteHeaders;

  void validate({required String accountKind}) {
    if (setHeaders.length + deleteHeaders.length > 64) {
      throw const ControlContractException(
        'Provider Account Header policy has too many rules',
      );
    }
    final seen = <String>{};
    for (final entry in setHeaders.entries) {
      _validateInputName(entry.key, seen);
      if (!_validBoundedHttpHeaderValue(entry.value)) {
        throw const ControlContractException(
          'Provider Account Header value is invalid',
        );
      }
    }
    for (final name in deleteHeaders) {
      _validateInputName(name, seen);
    }
    final protected = switch (accountKind) {
      'anthropic_api_key' => const {'x-api-key'},
      'bearer_token' => const {'authorization'},
      'codex_oauth' => const {
        'authorization',
        'chatgpt-account-id',
        'x-openai-fedramp',
      },
      _ => throw const ControlContractException(
        'Provider Account kind is invalid',
      ),
    };
    if (seen.any(protected.contains)) {
      throw const ControlContractException(
        'Provider Account authentication Header is driver-owned',
      );
    }
  }

  static void _validateInputName(String name, Set<String> seen) {
    final normalized = name.toLowerCase();
    if (name.isEmpty ||
        name.trim() != name ||
        utf8.encode(name).length > 256 ||
        !_providerHeaderNamePattern.hasMatch(name) ||
        _transportOwnedProviderHeaders.contains(normalized) ||
        !seen.add(normalized)) {
      throw const ControlContractException(
        'Provider Account Header name is invalid',
      );
    }
  }

  JsonObject toJson() => {
    'setHeaders': Map<String, String>.fromEntries(
      setHeaders.entries.toList(growable: false)
        ..sort((left, right) => left.key.compareTo(right.key)),
    ),
    'deleteHeaders': [...deleteHeaders]..sort(),
  };
}

final class ProviderAccountReference {
  const ProviderAccountReference({
    required this.environmentId,
    required this.environmentName,
    required this.environmentRevision,
    required this.routeId,
    required this.routeRevision,
  });

  factory ProviderAccountReference.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'environmentId',
        'environmentName',
        'environmentRevision',
        'routeId',
        'routeRevision',
      },
    );
    return ProviderAccountReference(
      environmentId: requireString(value, 'environmentId', path),
      environmentName: requireString(value, 'environmentName', path),
      environmentRevision: requireInteger(
        value,
        'environmentRevision',
        path,
        minimum: 1,
      ),
      routeId: requireString(value, 'routeId', path),
      routeRevision: requireInteger(value, 'routeRevision', path, minimum: 1),
    );
  }

  final String environmentId;
  final String environmentName;
  final int environmentRevision;
  final String routeId;
  final int routeRevision;
}

final class ProviderAccountDeleteResult {
  const ProviderAccountDeleteResult({
    required this.deleted,
    required this.referenceCount,
    required this.references,
  });

  factory ProviderAccountDeleteResult.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'deleted', 'referenceCount', 'references'},
    );
    final deleted = requireBoolean(value, 'deleted', path);
    final referenceCount = requireInteger(value, 'referenceCount', path);
    final rawReferences = requireList(value['references'], '$path.references');
    final references = rawReferences.indexed
        .map(
          (entry) => ProviderAccountReference.fromJson(
            entry.$2,
            '$path.references[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    if (referenceCount < references.length ||
        deleted != (referenceCount == 0)) {
      throw ControlContractException('$path deletion evidence is inconsistent');
    }
    return ProviderAccountDeleteResult(
      deleted: deleted,
      referenceCount: referenceCount,
      references: references,
    );
  }

  final bool deleted;
  final int referenceCount;
  final List<ProviderAccountReference> references;
}

final class EnvironmentPluginBinding {
  const EnvironmentPluginBinding({
    required this.id,
    required this.revision,
    required this.pluginId,
  });

  factory EnvironmentPluginBinding.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'id', 'revision', 'pluginId'});
    return EnvironmentPluginBinding(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      pluginId: _requireResourceId(value, 'pluginId', path),
    );
  }

  final String id;
  final int revision;
  final String pluginId;

  JsonObject toJson() => {'id': id, 'revision': revision, 'pluginId': pluginId};
}

final class EnvironmentBudgetPolicy {
  const EnvironmentBudgetPolicy({required this.id, required this.revision});

  factory EnvironmentBudgetPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'id', 'revision'});
    final id = _requireResourceId(value, 'id', path, allowEmpty: true);
    final revision = requireInteger(value, 'revision', path);
    if ((id.isEmpty) != (revision == 0)) {
      throw ControlContractException('$path budget authority is incomplete');
    }
    return EnvironmentBudgetPolicy(id: id, revision: revision);
  }

  final String id;
  final int revision;

  JsonObject toJson() => {'id': id, 'revision': revision};
}

final class TrafficProxyPolicy {
  const TrafficProxyPolicy({
    required this.kind,
    this.endpoint,
    this.credentialRef,
    this.credentialRevision,
  });

  const TrafficProxyPolicy.direct()
    : kind = 'direct',
      endpoint = null,
      credentialRef = null,
      credentialRevision = null;

  factory TrafficProxyPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'kind'},
      optional: const {'endpoint', 'credentialRef', 'credentialRevision'},
    );
    final kind = requireString(value, 'kind', path);
    final endpoint = optionalString(value, 'endpoint', path);
    final credentialRef = optionalString(value, 'credentialRef', path);
    final credentialRevision = optionalInteger(
      value,
      'credentialRevision',
      path,
      minimum: 1,
    );
    if (!const {'direct', 'socks5', 'vless'}.contains(kind) ||
        (kind == 'direct' && endpoint != null) ||
        (kind == 'socks5' && !_validEgressEndpoint(endpoint)) ||
        (kind != 'vless' &&
            (value.containsKey('credentialRef') ||
                value.containsKey('credentialRevision'))) ||
        (kind == 'vless' &&
            (endpoint != null ||
                credentialRevision == null ||
                BigInt.from(credentialRevision) >
                    BigInt.parse('9223372036854775807') ||
                !_validVlessReference(credentialRef)))) {
      throw ControlContractException('$path proxy policy is invalid');
    }
    return TrafficProxyPolicy(
      kind: kind,
      endpoint: endpoint,
      credentialRef: credentialRef,
      credentialRevision: credentialRevision,
    );
  }

  final String kind;
  final String? endpoint;
  final String? credentialRef;
  final int? credentialRevision;

  bool get isDirect => kind == 'direct';
  bool get isSocks5 => kind == 'socks5';
  bool get isVless => kind == 'vless';

  JsonObject toJson() => {
    'kind': kind,
    'endpoint': ?endpoint,
    'credentialRef': ?credentialRef,
    'credentialRevision': ?credentialRevision,
  };

  @override
  bool operator ==(Object other) =>
      other is TrafficProxyPolicy &&
      other.kind == kind &&
      other.endpoint == endpoint &&
      other.credentialRef == credentialRef &&
      other.credentialRevision == credentialRevision;

  @override
  int get hashCode =>
      Object.hash(kind, endpoint, credentialRef, credentialRevision);
}

bool _validVlessReference(String? value) {
  const prefix = 'secret://egress-vless/';
  if (value == null || value.length > 1024 || !value.startsWith(prefix)) {
    return false;
  }
  return value
      .substring(prefix.length)
      .split('/')
      .every(
        (segment) =>
            segment != '.' &&
            segment != '..' &&
            RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(segment),
      );
}

final class TrafficResolverPolicy {
  const TrafficResolverPolicy({
    required this.kind,
    required this.transport,
    this.dohUrl,
  });

  const TrafficResolverPolicy.system()
    : kind = 'system',
      transport = 'direct',
      dohUrl = null;

  factory TrafficResolverPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'kind', 'transport'},
      optional: const {'dohUrl'},
    );
    final kind = requireString(value, 'kind', path);
    final transport = requireString(value, 'transport', path);
    final dohUrl = optionalString(value, 'dohUrl', path);
    final valid = switch (kind) {
      'system' => transport == 'direct' && dohUrl == null,
      'doh' =>
        const {'direct', 'proxy'}.contains(transport) &&
            _validDoHEndpoint(dohUrl),
      _ => false,
    };
    if (!valid) {
      throw ControlContractException('$path resolver policy is invalid');
    }
    return TrafficResolverPolicy(
      kind: kind,
      transport: transport,
      dohUrl: dohUrl,
    );
  }

  final String kind;
  final String transport;
  final String? dohUrl;

  bool get isSystem => kind == 'system';
  bool get isDoH => kind == 'doh';

  JsonObject toJson() => {
    'kind': kind,
    'dohUrl': ?dohUrl,
    'transport': transport,
  };

  @override
  bool operator ==(Object other) =>
      other is TrafficResolverPolicy &&
      other.kind == kind &&
      other.transport == transport &&
      other.dohUrl == dohUrl;

  @override
  int get hashCode => Object.hash(kind, transport, dohUrl);
}

final class TrafficEgressPolicy {
  const TrafficEgressPolicy({
    required this.proxy,
    required this.resolver,
    this.directDomains = '',
  });

  const TrafficEgressPolicy.direct()
    : proxy = const TrafficProxyPolicy.direct(),
      resolver = const TrafficResolverPolicy.system(),
      directDomains = '';

  factory TrafficEgressPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'proxy', 'resolver'},
      optional: const {'directDomains'},
    );
    final directDomains = value['directDomains'] ?? '';
    if (directDomains is! String) {
      throw ControlContractException('$path.directDomains must be a string');
    }
    final proxy = TrafficProxyPolicy.fromJson(value['proxy'], '$path.proxy');
    final resolver = TrafficResolverPolicy.fromJson(
      value['resolver'],
      '$path.resolver',
    );
    final valid = switch (proxy.kind) {
      'direct' => resolver.transport != 'proxy',
      'socks5' || 'vless' => true,
      _ => false,
    };
    if (!valid) {
      throw ControlContractException('$path egress policy is inconsistent');
    }
    return TrafficEgressPolicy(
      proxy: proxy,
      resolver: resolver,
      directDomains: directDomains,
    );
  }

  final TrafficProxyPolicy proxy;
  final TrafficResolverPolicy resolver;
  final String directDomains;

  JsonObject toJson() => {
    'proxy': proxy.toJson(),
    'resolver': resolver.toJson(),
    if (directDomains.isNotEmpty) 'directDomains': directDomains,
  };

  @override
  bool operator ==(Object other) =>
      other is TrafficEgressPolicy &&
      other.proxy == proxy &&
      other.resolver == resolver &&
      other.directDomains == directDomains;

  @override
  int get hashCode => Object.hash(proxy, resolver, directDomains);
}

sealed class EgressChoice {
  const EgressChoice();
  static const inherit = EgressInheritance();

  factory EgressChoice.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    if (value.containsKey('mode')) {
      requireFields(value, path, required: const {'mode'});
      if (value['mode'] != 'inherit') {
        throw ControlContractException('$path inheritance mode is invalid');
      }
      return inherit;
    }
    final profile = EgressProfileRevision.fromJson(value, path);
    if (profile.id == EgressProfileRevision.direct.id &&
        profile != EgressProfileRevision.direct) {
      throw ControlContractException('$path builtin Direct was substituted');
    }
    return profile;
  }

  JsonObject toJson();
}

final class EgressInheritance extends EgressChoice {
  const EgressInheritance();
  @override
  JsonObject toJson() => {'mode': 'inherit'};
  @override
  bool operator ==(Object other) => other is EgressInheritance;
  @override
  int get hashCode => 'egress:inherit'.hashCode;
}

final class EgressProfileRevision extends EgressChoice {
  const EgressProfileRevision({
    required this.id,
    required this.revision,
    required this.displayName,
    required this.policy,
    required this.publishedAt,
  });

  static final direct = EgressProfileRevision(
    id: 'profile.direct',
    revision: 1,
    displayName: 'Direct · System DNS',
    policy: const TrafficEgressPolicy.direct(),
    publishedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );

  factory EgressProfileRevision.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'displayName',
        'policy',
        'publishedAt',
      },
    );
    final displayName = requireString(value, 'displayName', path);
    if (!_validDisplayLabel(displayName)) {
      throw ControlContractException('$path display name is invalid');
    }
    return EgressProfileRevision(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      displayName: displayName,
      policy: TrafficEgressPolicy.fromJson(value['policy'], '$path.policy'),
      publishedAt: requireTimestamp(value, 'publishedAt', path),
    );
  }

  final String id;
  final int revision;
  final String displayName;
  final TrafficEgressPolicy policy;
  final DateTime publishedAt;

  @override
  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'displayName': displayName,
    'policy': policy.toJson(),
    'publishedAt': publishedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is EgressProfileRevision &&
      other.id == id &&
      other.revision == revision &&
      other.displayName == displayName &&
      other.policy == policy &&
      other.publishedAt == publishedAt;

  @override
  int get hashCode =>
      Object.hash(id, revision, displayName, policy, publishedAt);
}

final class EgressDefaultSetting {
  const EgressDefaultSetting._({
    required this.revision,
    required this.profile,
    required this.effectiveProfile,
    required this.source,
  });

  factory EgressDefaultSetting.fromJson(
    Object? json, [
    String path = 'egressDefault',
  ]) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'revision', 'profile', 'effective'},
    );
    final revision = requireInteger(value, 'revision', path, minimum: 1);
    final profile = value['profile'] == null
        ? null
        : EgressProfileRevision.fromJson(value['profile'], '$path.profile');
    final effective = requireObject(value['effective'], '$path.effective');
    requireFields(
      effective,
      '$path.effective',
      required: const {'profile', 'source', 'defaultRevision'},
    );
    final resolved = EgressProfileRevision.fromJson(
      effective['profile'],
      '$path.effective.profile',
    );
    final source = requireString(effective, 'source', '$path.effective');
    if (requireInteger(
              effective,
              'defaultRevision',
              '$path.effective',
              minimum: 1,
            ) !=
            revision ||
        (profile == null
            ? source != 'builtin' || resolved != EgressProfileRevision.direct
            : source != 'global' || resolved != profile) ||
        (resolved.id == EgressProfileRevision.direct.id &&
            resolved != EgressProfileRevision.direct)) {
      throw ControlContractException('$path default selection is inconsistent');
    }
    return EgressDefaultSetting._(
      revision: revision,
      profile: profile,
      effectiveProfile: resolved,
      source: source,
    );
  }

  final int revision;
  final EgressProfileRevision? profile;
  final EgressProfileRevision effectiveProfile;
  final String source;
}

final class EgressProfileCatalog {
  const EgressProfileCatalog({required this.items});

  factory EgressProfileCatalog.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'items'});
    final items = requireList(value['items'], '$path.items').indexed
        .map(
          (entry) => EgressProfileRevision.fromJson(
            entry.$2,
            '$path.items[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    if (items.map((item) => item.id).toSet().length != items.length) {
      throw ControlContractException('$path contains duplicate profiles');
    }
    return EgressProfileCatalog(items: List.unmodifiable(items));
  }

  final List<EgressProfileRevision> items;
}

final class TrafficTransformPolicy {
  const TrafficTransformPolicy({
    required this.requestJavaScript,
    required this.responseJavaScript,
  });

  const TrafficTransformPolicy.disabled()
    : requestJavaScript = '',
      responseJavaScript = '';

  factory TrafficTransformPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'requestJavaScript', 'responseJavaScript'},
    );
    final requestJavaScript = requireStringValue(
      value,
      'requestJavaScript',
      path,
    );
    final responseJavaScript = requireStringValue(
      value,
      'responseJavaScript',
      path,
    );
    if (!_validTransformSource(requestJavaScript) ||
        !_validTransformSource(responseJavaScript)) {
      throw ControlContractException('$path JavaScript source is invalid');
    }
    return TrafficTransformPolicy(
      requestJavaScript: requestJavaScript,
      responseJavaScript: responseJavaScript,
    );
  }

  final String requestJavaScript;
  final String responseJavaScript;

  bool get enabled =>
      requestJavaScript.isNotEmpty || responseJavaScript.isNotEmpty;

  JsonObject toJson() => {
    'requestJavaScript': requestJavaScript,
    'responseJavaScript': responseJavaScript,
  };

  @override
  bool operator ==(Object other) =>
      other is TrafficTransformPolicy &&
      other.requestJavaScript == requestJavaScript &&
      other.responseJavaScript == responseJavaScript;

  @override
  int get hashCode => Object.hash(requestJavaScript, responseJavaScript);
}

final class CodeLibraryCollection {
  const CodeLibraryCollection({required this.id, required this.displayName});

  factory CodeLibraryCollection.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'id', 'displayName'});
    final displayName = requireString(value, 'displayName', path);
    if (!_validDisplayLabel(displayName)) {
      throw ControlContractException('$path display name is invalid');
    }
    return CodeLibraryCollection(
      id: _requireResourceId(value, 'id', path),
      displayName: displayName,
    );
  }

  final String id;
  final String displayName;

  JsonObject toJson() => {'id': id, 'displayName': displayName};
}

final class CodeLibraryTransformRevision {
  const CodeLibraryTransformRevision({
    required this.id,
    required this.revision,
    required this.collectionId,
    required this.displayName,
    required this.policy,
    required this.publishedAt,
  });

  factory CodeLibraryTransformRevision.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'collectionId',
        'displayName',
        'policy',
        'publishedAt',
      },
    );
    final displayName = requireString(value, 'displayName', path);
    if (!_validDisplayLabel(displayName)) {
      throw ControlContractException('$path display name is invalid');
    }
    return CodeLibraryTransformRevision(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      collectionId: _requireResourceId(value, 'collectionId', path),
      displayName: displayName,
      policy: TrafficTransformPolicy.fromJson(value['policy'], '$path.policy'),
      publishedAt: requireTimestamp(value, 'publishedAt', path),
    );
  }

  final String id;
  final int revision;
  final String collectionId;
  final String displayName;
  final TrafficTransformPolicy policy;
  final DateTime publishedAt;

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'collectionId': collectionId,
    'displayName': displayName,
    'policy': policy.toJson(),
    'publishedAt': publishedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is CodeLibraryTransformRevision &&
      other.id == id &&
      other.revision == revision &&
      other.collectionId == collectionId &&
      other.displayName == displayName &&
      other.policy == policy &&
      other.publishedAt == publishedAt;

  @override
  int get hashCode =>
      Object.hash(id, revision, collectionId, displayName, policy, publishedAt);
}

final class AccountSelectorPolicy {
  const AccountSelectorPolicy({required this.javaScript});

  factory AccountSelectorPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'javaScript'});
    final javaScript = requireStringValue(value, 'javaScript', path);
    if (javaScript.isEmpty || !_validTransformSource(javaScript)) {
      throw ControlContractException('$path JavaScript source is invalid');
    }
    return AccountSelectorPolicy(javaScript: javaScript);
  }

  final String javaScript;

  JsonObject toJson() => {'javaScript': javaScript};

  @override
  bool operator ==(Object other) =>
      other is AccountSelectorPolicy && other.javaScript == javaScript;

  @override
  int get hashCode => javaScript.hashCode;
}

final class CodeLibraryAccountSelectorRevision {
  const CodeLibraryAccountSelectorRevision({
    required this.id,
    required this.revision,
    required this.collectionId,
    required this.displayName,
    required this.policy,
    required this.publishedAt,
  });

  factory CodeLibraryAccountSelectorRevision.fromJson(
    Object? json,
    String path,
  ) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'collectionId',
        'displayName',
        'policy',
        'publishedAt',
      },
    );
    final displayName = requireString(value, 'displayName', path);
    if (!_validDisplayLabel(displayName)) {
      throw ControlContractException('$path display name is invalid');
    }
    return CodeLibraryAccountSelectorRevision(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      collectionId: _requireResourceId(value, 'collectionId', path),
      displayName: displayName,
      policy: AccountSelectorPolicy.fromJson(value['policy'], '$path.policy'),
      publishedAt: requireTimestamp(value, 'publishedAt', path),
    );
  }

  final String id;
  final int revision;
  final String collectionId;
  final String displayName;
  final AccountSelectorPolicy policy;
  final DateTime publishedAt;

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'collectionId': collectionId,
    'displayName': displayName,
    'policy': policy.toJson(),
    'publishedAt': publishedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is CodeLibraryAccountSelectorRevision &&
      other.id == id &&
      other.revision == revision &&
      other.collectionId == collectionId &&
      other.displayName == displayName &&
      other.policy == policy &&
      other.publishedAt == publishedAt;

  @override
  int get hashCode =>
      Object.hash(id, revision, collectionId, displayName, policy, publishedAt);
}

final class CodeLibraryCatalog {
  const CodeLibraryCatalog({
    required this.collections,
    required this.transforms,
    required this.accountSelectors,
  });

  factory CodeLibraryCatalog.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'collections', 'transforms', 'accountSelectors'},
    );
    final collections = requireList(value['collections'], '$path.collections')
        .indexed
        .map(
          (entry) => CodeLibraryCollection.fromJson(
            entry.$2,
            '$path.collections[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    final transforms = requireList(value['transforms'], '$path.transforms')
        .indexed
        .map(
          (entry) => CodeLibraryTransformRevision.fromJson(
            entry.$2,
            '$path.transforms[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    final accountSelectors =
        requireList(value['accountSelectors'], '$path.accountSelectors').indexed
            .map(
              (entry) => CodeLibraryAccountSelectorRevision.fromJson(
                entry.$2,
                '$path.accountSelectors[${entry.$1}]',
              ),
            )
            .toList(growable: false);
    final collectionIds = collections.map((item) => item.id).toSet();
    if (collectionIds.length != collections.length ||
        transforms.map((item) => item.id).toSet().length != transforms.length ||
        accountSelectors.map((item) => item.id).toSet().length !=
            accountSelectors.length ||
        transforms.any((item) => !collectionIds.contains(item.collectionId)) ||
        accountSelectors.any(
          (item) => !collectionIds.contains(item.collectionId),
        )) {
      throw ControlContractException('$path catalog is inconsistent');
    }
    return CodeLibraryCatalog(
      collections: List.unmodifiable(collections),
      transforms: List.unmodifiable(transforms),
      accountSelectors: List.unmodifiable(accountSelectors),
    );
  }

  final List<CodeLibraryCollection> collections;
  final List<CodeLibraryTransformRevision> transforms;
  final List<CodeLibraryAccountSelectorRevision> accountSelectors;
}

final class AccountSelectorTestAccount {
  const AccountSelectorTestAccount({
    required this.id,
    required this.displayName,
  });

  final String id;
  final String displayName;

  JsonObject toJson() => {'id': id, 'displayName': displayName};
}

final class AccountSelectorTestRequest {
  const AccountSelectorTestRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
    required this.clientProtocol,
    required this.requestedModel,
  });

  final String method;
  final String path;
  final Map<String, List<String>> headers;
  final String body;
  final String clientProtocol;
  final String requestedModel;

  JsonObject toJson() => {
    'method': method,
    'path': path,
    'headers': headers,
    'body': body,
    'clientProtocol': clientProtocol,
    'requestedModel': requestedModel,
  };
}

final class AccountSelectorTestRuntime {
  const AccountSelectorTestRuntime({
    required this.userName,
    required this.loginUsername,
    required this.homeDirectory,
    required this.operatingSystem,
    required this.operatingSystemVersion,
    required this.architecture,
    required this.timeZone,
    required this.workspaceRoot,
    required this.workspaceLabel,
    required this.turnStartedAt,
  });

  final String userName;
  final String loginUsername;
  final String homeDirectory;
  final String operatingSystem;
  final String operatingSystemVersion;
  final String architecture;
  final String timeZone;
  final String workspaceRoot;
  final String workspaceLabel;
  final DateTime turnStartedAt;

  JsonObject toJson() => {
    'userName': userName,
    'loginUsername': loginUsername,
    'homeDirectory': homeDirectory,
    'operatingSystem': operatingSystem,
    'operatingSystemVersion': operatingSystemVersion,
    'architecture': architecture,
    'timeZone': timeZone,
    'workspaceRoot': workspaceRoot,
    'workspaceLabel': workspaceLabel,
    'turnStartedAt': turnStartedAt.toUtc().toIso8601String(),
  };
}

final class AccountSelectorTestSample {
  const AccountSelectorTestSample({
    required this.accounts,
    required this.request,
    required this.runtime,
  });

  final List<AccountSelectorTestAccount> accounts;
  final AccountSelectorTestRequest request;
  final AccountSelectorTestRuntime runtime;

  JsonObject toJson() => {
    'accounts': accounts.map((account) => account.toJson()).toList(),
    'request': request.toJson(),
    'runtime': runtime.toJson(),
  };
}

final class AccountSelectorTestResult {
  const AccountSelectorTestResult({
    required this.accountId,
    this.skippedAccountIds = const [],
    this.automaticSwitchReason = 'turn_account_frozen',
  });

  factory AccountSelectorTestResult.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'accountId',
        'skippedAccountIds',
        'automaticSwitchReason',
      },
    );
    final accountId = _requireResourceId(value, 'accountId', path);
    final skipped = requireStringList(value, 'skippedAccountIds', path);
    if (skipped.length > 1023 ||
        skipped.toSet().length != skipped.length ||
        skipped.contains(accountId) ||
        skipped.any((id) => !_resourceIdPattern.hasMatch(id)) ||
        requireString(value, 'automaticSwitchReason', path) !=
            'turn_account_frozen') {
      throw ControlContractException('$path selection trace is invalid');
    }
    return AccountSelectorTestResult(
      accountId: accountId,
      skippedAccountIds: List.unmodifiable(skipped),
    );
  }

  final String accountId;
  final List<String> skippedAccountIds;
  final String automaticSwitchReason;
}

final class MessageTransformTestRequest {
  const MessageTransformTestRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
  });

  factory MessageTransformTestRequest.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'method', 'path', 'headers', 'body'},
    );
    final method = requireString(value, 'method', path);
    final requestPath = requireString(value, 'path', path);
    if (method != 'POST' || !requestPath.startsWith('/v1/')) {
      throw ControlContractException('$path request authority is invalid');
    }
    return MessageTransformTestRequest(
      method: method,
      path: requestPath,
      headers: _requireTransformHeaders(value['headers'], '$path.headers'),
      body: _requireTransformBody(value, 'body', path),
    );
  }

  final String method;
  final String path;
  final Map<String, List<String>> headers;
  final String body;

  JsonObject toJson() => {
    'method': method,
    'path': path,
    'headers': headers,
    'body': body,
  };
}

final class MessageTransformTestResponse {
  const MessageTransformTestResponse({
    required this.statusCode,
    required this.streaming,
    required this.headers,
    required this.body,
  });

  factory MessageTransformTestResponse.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'statusCode', 'streaming', 'headers', 'body'},
    );
    return MessageTransformTestResponse(
      statusCode: requireInteger(value, 'statusCode', path, minimum: 100),
      streaming: requireBoolean(value, 'streaming', path),
      headers: _requireTransformHeaders(value['headers'], '$path.headers'),
      body: _requireTransformBody(value, 'body', path),
    );
  }

  final int statusCode;
  final bool streaming;
  final Map<String, List<String>> headers;
  final String body;

  JsonObject toJson() => {
    'statusCode': statusCode,
    'streaming': streaming,
    'headers': headers,
    'body': body,
  };
}

final class MessageTransformTestRuntime {
  const MessageTransformTestRuntime({
    required this.userName,
    required this.homeDirectory,
    required this.operatingSystem,
    required this.operatingSystemVersion,
    required this.architecture,
    required this.timeZone,
    required this.workspaceRoot,
    required this.workspaceLabel,
    required this.turnStartedAt,
  });

  final String userName;
  final String homeDirectory;
  final String operatingSystem;
  final String operatingSystemVersion;
  final String architecture;
  final String timeZone;
  final String workspaceRoot;
  final String workspaceLabel;
  final DateTime turnStartedAt;

  factory MessageTransformTestRuntime.example() => MessageTransformTestRuntime(
    userName: 'example-user',
    homeDirectory: '/Users/example-user',
    operatingSystem: 'darwin',
    operatingSystemVersion: '15.0',
    architecture: 'arm64',
    timeZone: 'Etc/UTC',
    workspaceRoot: '/Users/example-user/Code/example',
    workspaceLabel: 'example',
    turnStartedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
  );

  JsonObject toJson() => {
    'userName': userName,
    'homeDirectory': homeDirectory,
    'operatingSystem': operatingSystem,
    'operatingSystemVersion': operatingSystemVersion,
    'architecture': architecture,
    'timeZone': timeZone,
    'workspaceRoot': workspaceRoot,
    'workspaceLabel': workspaceLabel,
    'turnStartedAt': turnStartedAt.toUtc().toIso8601String(),
  };
}

final class MessageTransformTestSample {
  const MessageTransformTestSample({
    required this.request,
    required this.response,
    this.runtime,
  });

  final MessageTransformTestRequest request;
  final MessageTransformTestResponse response;
  final MessageTransformTestRuntime? runtime;

  factory MessageTransformTestSample.example(
    String wireProtocol, {
    String userMessage = 'Hello from ViberMate',
    String assistantMessage = 'Sample response',
  }) {
    final path = switch (wireProtocol) {
      'anthropic_messages' => '/v1/messages',
      'openai_responses' => '/v1/responses',
      'openai_chat' => '/v1/chat/completions',
      _ => throw ArgumentError.value(wireProtocol, 'wireProtocol'),
    };
    final requestBody = switch (wireProtocol) {
      'anthropic_messages' =>
        '{"model":"claude-sample","max_tokens":64,"messages":[{"role":"user","content":"Hello from ViberMate"}]}',
      'openai_responses' =>
        '{"model":"gpt-sample","input":"Hello from ViberMate","stream":false}',
      _ =>
        '{"model":"gpt-sample","messages":[{"role":"user","content":"Hello from ViberMate"}],"stream":false}',
    };
    final responseBody = switch (wireProtocol) {
      'anthropic_messages' =>
        '{"id":"msg_sample","type":"message","role":"assistant","model":"claude-sample","content":[{"type":"text","text":"Sample response"}],"stop_reason":"end_turn","stop_sequence":null,"usage":{"input_tokens":8,"output_tokens":3}}',
      'openai_responses' =>
        '{"id":"resp_sample","object":"response","status":"completed","model":"gpt-sample","output":[{"id":"msg_sample","type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"Sample response","annotations":[]}]}],"usage":{"input_tokens":8,"output_tokens":3,"total_tokens":11}}',
      _ =>
        '{"id":"chatcmpl_sample","object":"chat.completion","model":"gpt-sample","choices":[{"index":0,"message":{"role":"assistant","content":"Sample response"},"finish_reason":"stop"}],"usage":{"prompt_tokens":8,"completion_tokens":3,"total_tokens":11}}',
    };
    return MessageTransformTestSample(
      request: MessageTransformTestRequest(
        method: 'POST',
        path: path,
        headers: {
          'content-type': ['application/json'],
          if (wireProtocol == 'anthropic_messages')
            'anthropic-version': ['2023-06-01'],
        },
        body: requestBody.replaceFirst(
          jsonEncode('Hello from ViberMate'),
          jsonEncode(userMessage),
        ),
      ),
      response: MessageTransformTestResponse(
        statusCode: 200,
        streaming: false,
        headers: const {
          'content-type': ['application/json'],
        },
        body: responseBody.replaceFirst(
          jsonEncode('Sample response'),
          jsonEncode(assistantMessage),
        ),
      ),
      runtime: MessageTransformTestRuntime.example(),
    );
  }

  JsonObject toJson() => {
    'request': request.toJson(),
    'response': response.toJson(),
    if (runtime != null) 'runtime': runtime!.toJson(),
  };
}

final class CapturedMessageTransformSample {
  const CapturedMessageTransformSample({
    required this.exchangeId,
    required this.wireProtocol,
    required this.sample,
  });

  factory CapturedMessageTransformSample.fromRawEvidence({
    required RevealedRawEvidence request,
    required RevealedRawEvidence response,
    MessageTransformTestRuntime? runtime,
  }) {
    final requestEnvelope = request.envelope;
    final responseEnvelope = response.envelope;
    final wireProtocol = switch (requestEnvelope.path) {
      '/v1/messages' => 'anthropic_messages',
      '/v1/responses' => 'openai_responses',
      '/v1/chat/completions' => 'openai_chat',
      _ => null,
    };
    final responseStreaming =
        responseEnvelope.representation == 'message_transform_stream_input';
    if (requestEnvelope.layer != 'transform_request_input' ||
        responseEnvelope.layer != 'transform_response_input' ||
        requestEnvelope.payloadState != 'captured' ||
        responseEnvelope.payloadState != 'captured' ||
        requestEnvelope.exchangeId != responseEnvelope.exchangeId ||
        requestEnvelope.attemptId == null ||
        requestEnvelope.attemptId != responseEnvelope.attemptId ||
        requestEnvelope.scopeKind != responseEnvelope.scopeKind ||
        requestEnvelope.scopeId != responseEnvelope.scopeId ||
        requestEnvelope.method != 'POST' ||
        wireProtocol == null ||
        responseEnvelope.statusCode == null ||
        requestEnvelope.representation != 'message_transform_input' ||
        !const {
          'message_transform_input',
          'message_transform_stream_input',
        }.contains(responseEnvelope.representation) ||
        request.trailers.isNotEmpty ||
        response.trailers.isNotEmpty ||
        request.headers.any((field) => field.redacted.isNotEmpty) ||
        response.headers.any((field) => field.redacted.isNotEmpty)) {
      throw const ControlContractException(
        'Captured Transform sample evidence is incomplete',
      );
    }
    late final String requestBody;
    late final String responseBody;
    try {
      requestBody = utf8.decode(request.body, allowMalformed: false);
      responseBody = utf8.decode(response.body, allowMalformed: false);
    } on FormatException {
      throw const ControlContractException(
        'Captured Transform sample Body is not UTF-8',
      );
    }
    final sample = MessageTransformTestSample(
      request: MessageTransformTestRequest.fromJson({
        'method': requestEnvelope.method,
        'path': requestEnvelope.path,
        'headers': _transformSampleHeaders(request.headers),
        'body': requestBody,
      }, r'$.sample.request'),
      response: MessageTransformTestResponse.fromJson({
        'statusCode': responseEnvelope.statusCode,
        'streaming': responseStreaming,
        'headers': _transformSampleHeaders(response.headers),
        'body': responseBody,
      }, r'$.sample.response'),
      runtime: MessageTransformTestRuntime(
        userName: runtime?.userName ?? '',
        homeDirectory: runtime?.homeDirectory ?? '',
        operatingSystem: runtime?.operatingSystem ?? '',
        operatingSystemVersion: runtime?.operatingSystemVersion ?? '',
        architecture: runtime?.architecture ?? '',
        timeZone: runtime?.timeZone ?? '',
        workspaceRoot: runtime?.workspaceRoot ?? '',
        workspaceLabel: runtime?.workspaceLabel ?? '',
        turnStartedAt: requestEnvelope.observedAt,
      ),
    );
    return CapturedMessageTransformSample(
      exchangeId: requestEnvelope.exchangeId,
      wireProtocol: wireProtocol,
      sample: sample,
    );
  }

  final String exchangeId;
  final String wireProtocol;
  final MessageTransformTestSample sample;
}

JsonObject _transformSampleHeaders(List<RawHeaderField> fields) => {
  for (final field in fields) field.name: field.values,
};

final class MessageTransformTestResult {
  const MessageTransformTestResult({
    required this.wireProtocol,
    required this.requestBefore,
    required this.requestAfter,
    required this.responseBefore,
    required this.responseAfter,
    this.outcome,
    this.reason,
    this.stage,
  });

  factory MessageTransformTestResult.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'wireProtocol',
        'requestBefore',
        'requestAfter',
        'responseBefore',
        'responseAfter',
      },
      optional: const {'outcome', 'reason', 'stage'},
    );
    final wireProtocol = requireString(value, 'wireProtocol', path);
    final outcome = optionalString(value, 'outcome', path);
    final reason = optionalString(value, 'reason', path);
    final stage = optionalString(value, 'stage', path);
    final requestBefore = MessageTransformTestRequest.fromJson(
      value['requestBefore'],
      '$path.requestBefore',
    );
    final requestAfter = MessageTransformTestRequest.fromJson(
      value['requestAfter'],
      '$path.requestAfter',
    );
    final responseBefore = MessageTransformTestResponse.fromJson(
      value['responseBefore'],
      '$path.responseBefore',
    );
    final responseAfter = MessageTransformTestResponse.fromJson(
      value['responseAfter'],
      '$path.responseAfter',
    );
    final expectedPath = switch (wireProtocol) {
      'anthropic_messages' => '/v1/messages',
      'openai_responses' => '/v1/responses',
      'openai_chat' => '/v1/chat/completions',
      _ => null,
    };
    if (expectedPath == null ||
        requestBefore.path != expectedPath ||
        requestAfter.path != expectedPath ||
        requestBefore.method != requestAfter.method ||
        responseBefore.statusCode != responseAfter.statusCode ||
        responseBefore.streaming != responseAfter.streaming) {
      throw ControlContractException('$path wire protocol is inconsistent');
    }
    return MessageTransformTestResult(
      wireProtocol: wireProtocol,
      outcome: outcome,
      reason: reason,
      stage: stage,
      requestBefore: requestBefore,
      requestAfter: requestAfter,
      responseBefore: responseBefore,
      responseAfter: responseAfter,
    );
  }

  final String wireProtocol;
  final String? outcome;
  final String? reason;
  final String? stage;
  final MessageTransformTestRequest requestBefore;
  final MessageTransformTestRequest requestAfter;
  final MessageTransformTestResponse responseBefore;
  final MessageTransformTestResponse responseAfter;

  bool get isBlocked => outcome == 'blocked';
}

final _httpHeaderNamePattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

Map<String, List<String>> _requireTransformHeaders(Object? json, String path) {
  final value = requireObject(json, path);
  if (value.length > 128) {
    throw ControlContractException('$path has too many Header fields');
  }
  final result = <String, List<String>>{};
  var encodedBytes = 0;
  for (final entry in value.entries) {
    final lower = entry.key.toLowerCase();
    final values = requireList(entry.value, '$path.${entry.key}');
    if (!_httpHeaderNamePattern.hasMatch(entry.key) ||
        result.containsKey(lower) ||
        values.isEmpty ||
        values.length > 128) {
      throw ControlContractException('$path Header field is invalid');
    }
    final strings = <String>[];
    encodedBytes += utf8.encode(entry.key).length;
    for (final item in values) {
      if (item is! String || !_validBoundedHttpHeaderValue(item)) {
        throw ControlContractException('$path Header value is invalid');
      }
      encodedBytes += utf8.encode(item).length;
      strings.add(item);
    }
    result[lower] = List.unmodifiable(strings);
  }
  if (encodedBytes > 64 << 10) {
    throw ControlContractException('$path Headers exceed their byte limit');
  }
  return Map.unmodifiable(result);
}

String _requireTransformBody(JsonObject value, String key, String path) {
  final body = requireStringValue(value, key, path);
  if (_hasUnpairedSurrogate(body) || utf8.encode(body).length > 16 << 20) {
    throw ControlContractException('$path.$key exceeds its limit');
  }
  return body;
}

// Literal U+FFFD is valid content. Inspect UTF-16 code units instead of rejecting
// that scalar or relying on an encoder that replaces malformed surrogates.
bool _hasUnpairedSurrogate(String value) {
  for (var index = 0; index < value.length; index++) {
    final unit = value.codeUnitAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      index++;
      if (index == value.length) return true;
      final low = value.codeUnitAt(index);
      if (low < 0xdc00 || low > 0xdfff) return true;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return true;
    }
  }
  return false;
}

bool _validBoundedHttpHeaderValue(String value) {
  try {
    if (utf8.encode(value).length > 16 << 10) return false;
  } on FormatException {
    return false;
  }
  for (final character in value.runes) {
    if (character == 0 ||
        character == 0x7f ||
        character == 0x0a ||
        character == 0x0d ||
        (character < 0x20 && character != 0x09)) {
      return false;
    }
  }
  return true;
}

bool _validTransformSource(String value) {
  late final int encodedBytes;
  try {
    encodedBytes = utf8.encode(value).length;
  } on FormatException {
    return false;
  }
  if (encodedBytes > 64 << 10) return false;
  for (final character in value.runes) {
    if (character == 0xfffd ||
        (character < 0x20 &&
            character != 0x09 &&
            character != 0x0a &&
            character != 0x0d) ||
        (character >= 0x7f && character <= 0x9f)) {
      return false;
    }
  }
  return true;
}

bool _validEgressEndpoint(String? value) {
  if (value == null ||
      value.isEmpty ||
      utf8.encode(value).length > 2048 ||
      _containsControlCharacter(value)) {
    return false;
  }
  final separator = value.startsWith('[')
      ? value.indexOf(']:') + 1
      : value.lastIndexOf(':');
  if (separator <= 0 || separator >= value.length - 1) return false;
  final host = value.substring(0, separator);
  final rawPort = value.substring(separator + 1);
  final port = int.tryParse(rawPort);
  return host.isNotEmpty &&
      port != null &&
      port > 0 &&
      port <= 65535 &&
      port.toString() == rawPort;
}

bool _validDoHEndpoint(String? value) {
  if (value == null ||
      value.isEmpty ||
      utf8.encode(value).length > 2048 ||
      _containsControlCharacter(value)) {
    return false;
  }
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.path.startsWith('/') &&
      uri.path.isNotEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment;
}

final class EnvironmentContentRecordingPolicy {
  const EnvironmentContentRecordingPolicy({
    required this.mode,
    required this.retentionDays,
  });

  factory EnvironmentContentRecordingPolicy.fromJson(
    Object? json,
    String path,
  ) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'mode', 'retentionDays'});
    final mode = requireString(value, 'mode', path);
    final retentionDays = requireInteger(value, 'retentionDays', path);
    if (!const {'full', 'metadata_only', 'off'}.contains(mode) ||
        (mode == 'off' && retentionDays != 0) ||
        (mode != 'off' && (retentionDays < 1 || retentionDays > 3650))) {
      throw ControlContractException('$path recording policy is invalid');
    }
    return EnvironmentContentRecordingPolicy(
      mode: mode,
      retentionDays: retentionDays,
    );
  }

  final String mode;
  final int retentionDays;

  JsonObject toJson() => {'mode': mode, 'retentionDays': retentionDays};
}

/// One destination an Environment's runs keep off ViberMate (ADR 0025). The
/// Runtime enforces the bounds; the client checks only the shape.
final class EnvironmentCaptureScopeRule {
  const EnvironmentCaptureScopeRule({
    required this.id,
    required this.kind,
    required this.value,
    this.port = 0,
  });

  factory EnvironmentCaptureScopeRule.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'id', 'kind', 'value'},
      optional: const {'port'},
    );
    final kind = requireString(value, 'kind', path);
    final port = value.containsKey('port')
        ? requireInteger(value, 'port', path, minimum: 1)
        : 0;
    if (!const {'host', 'suffix', 'prefix'}.contains(kind) || port > 65535) {
      throw ControlContractException('$path capture scope rule is invalid');
    }
    return EnvironmentCaptureScopeRule(
      id: requireString(value, 'id', path),
      kind: kind,
      value: requireString(value, 'value', path),
      port: port,
    );
  }

  final String id;
  final String kind;
  final String value;
  final int port;

  JsonObject toJson() => {
    'id': id,
    'kind': kind,
    'value': value,
    if (port != 0) 'port': port,
  };
}

/// Which destinations an Environment's runs keep off ViberMate (ADR 0025).
final class EnvironmentCaptureScope {
  const EnvironmentCaptureScope({
    this.rules = const [],
    this.allowUserAdditions = false,
  });

  factory EnvironmentCaptureScope.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {},
      optional: const {'rules', 'allowUserAdditions'},
    );
    final rules = value.containsKey('rules')
        ? requireList(value['rules'], '$path.rules').indexed
              .map(
                (entry) => EnvironmentCaptureScopeRule.fromJson(
                  entry.$2,
                  '$path.rules[${entry.$1}]',
                ),
              )
              .toList(growable: false)
        : const <EnvironmentCaptureScopeRule>[];
    if (rules.map((rule) => rule.id).toSet().length != rules.length) {
      throw ControlContractException('$path capture scope rule IDs repeat');
    }
    return EnvironmentCaptureScope(
      rules: List.unmodifiable(rules),
      allowUserAdditions: value.containsKey('allowUserAdditions')
          ? requireBoolean(value, 'allowUserAdditions', path)
          : false,
    );
  }

  final List<EnvironmentCaptureScopeRule> rules;
  final bool allowUserAdditions;

  JsonObject toJson() => {
    if (rules.isNotEmpty)
      'rules': rules.map((rule) => rule.toJson()).toList(growable: false),
    if (allowUserAdditions) 'allowUserAdditions': true,
  };
}

final class EnvironmentPolicySet {
  const EnvironmentPolicySet({required this.toolMode});

  factory EnvironmentPolicySet.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'toolMode'});
    final toolMode = requireString(value, 'toolMode', path);
    if (!const {'observe', 'review', 'strict'}.contains(toolMode)) {
      throw ControlContractException('$path tool policy is invalid');
    }
    return EnvironmentPolicySet(toolMode: toolMode);
  }

  final String toolMode;

  JsonObject toJson() => {'toolMode': toolMode};
}

final class EnvironmentClientAdapterPolicy {
  const EnvironmentClientAdapterPolicy({
    required this.id,
    required this.revision,
  });

  factory EnvironmentClientAdapterPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'id', 'revision'});
    return EnvironmentClientAdapterPolicy(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
    );
  }

  final String id;
  final int revision;

  JsonObject toJson() => {'id': id, 'revision': revision};
}

final class EnvironmentRouteSet {
  const EnvironmentRouteSet({
    required this.id,
    required this.revision,
    required this.candidateRouteIds,
  });

  factory EnvironmentRouteSet.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'id', 'revision', 'candidateRouteIds'},
    );
    final candidates = requireStringList(value, 'candidateRouteIds', path);
    if (candidates.isEmpty ||
        candidates.toSet().length != candidates.length ||
        candidates.any((id) => !_resourceIdPattern.hasMatch(id))) {
      throw ControlContractException('$path route set is invalid');
    }
    return EnvironmentRouteSet(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      candidateRouteIds: List.unmodifiable(candidates),
    );
  }

  final String id;
  final int revision;
  final List<String> candidateRouteIds;

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'candidateRouteIds': candidateRouteIds,
  };
}

final class EnvironmentProviderTarget {
  const EnvironmentProviderTarget({
    required this.id,
    required this.revision,
    required this.origin,
    required this.realmId,
    required this.capabilities,
  });

  factory EnvironmentProviderTarget.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'id', 'revision', 'origin', 'realmId', 'capabilities'},
    );
    final originText = requireString(value, 'origin', path);
    final origin = Uri.tryParse(originText);
    final capabilities = requireStringList(value, 'capabilities', path);
    if (origin == null ||
        !isCanonicalProviderOrigin(originText) ||
        capabilities.isEmpty ||
        capabilities.toSet().length != capabilities.length) {
      throw ControlContractException('$path provider target is invalid');
    }
    return EnvironmentProviderTarget(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      origin: origin,
      realmId: _requireResourceId(value, 'realmId', path),
      capabilities: List.unmodifiable(capabilities),
    );
  }

  final String id;
  final int revision;
  final Uri origin;
  final String realmId;
  final List<String> capabilities;

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'origin': origin.toString(),
    'realmId': realmId,
    'capabilities': capabilities,
  };
}

/// How a model mapping compares its requested model with the client's.
///
/// [exact] is byte-for-byte and is the default. [glob] treats `*` as any run
/// of characters; nothing else is special. Only `glob` has a wire value: an
/// exact mapping is sent without `match`, so a runtime that predates patterns
/// still accepts every draft without one.
enum EnvironmentModelMatch { exact, glob }

/// The most glob mappings one route may hold.
const maxEnvironmentRouteModelGlobs = 32;

/// Whether [pattern] is a model glob the runtime accepts: one to four `*` and
/// at least three UTF-8 bytes besides them. It must also be a valid model ID.
bool isValidEnvironmentModelGlob(String pattern) {
  final wildcards = '*'.allMatches(pattern).length;
  return wildcards >= 1 &&
      wildcards <= 4 &&
      utf8.encode(pattern).length - wildcards >= 3 &&
      _validOpaqueModelId(pattern);
}

final class EnvironmentModelMapping {
  const EnvironmentModelMapping({
    required this.requestedModel,
    required this.upstreamModel,
    this.match = EnvironmentModelMatch.exact,
  });

  factory EnvironmentModelMapping.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'requestedModel', 'upstreamModel'},
      optional: const {'match'},
    );
    final requestedModel = requireString(value, 'requestedModel', path);
    final upstreamModel = requireString(value, 'upstreamModel', path);
    var match = EnvironmentModelMatch.exact;
    if (value.containsKey('match')) {
      if (requireString(value, 'match', path) != 'glob') {
        throw ControlContractException('$path model match is invalid');
      }
      match = EnvironmentModelMatch.glob;
    }
    if (!_validOpaqueModelId(requestedModel) ||
        !_validOpaqueModelId(upstreamModel) ||
        (match == EnvironmentModelMatch.glob &&
            !isValidEnvironmentModelGlob(requestedModel))) {
      throw ControlContractException('$path model mapping is invalid');
    }
    return EnvironmentModelMapping(
      requestedModel: requestedModel,
      upstreamModel: upstreamModel,
      match: match,
    );
  }

  final String requestedModel;
  final String upstreamModel;
  final EnvironmentModelMatch match;

  bool get isGlob => match == EnvironmentModelMatch.glob;

  JsonObject toJson() => {
    'requestedModel': requestedModel,
    'upstreamModel': upstreamModel,
    if (isGlob) 'match': 'glob',
  };
}

/// The runtime's canonical mapping order: requested model, then upstream
/// model, then exact before glob.
int compareEnvironmentModelMappings(
  EnvironmentModelMapping left,
  EnvironmentModelMapping right,
) {
  final requested = left.requestedModel.compareTo(right.requestedModel);
  if (requested != 0) return requested;
  final upstream = left.upstreamModel.compareTo(right.upstreamModel);
  if (upstream != 0) return upstream;
  return left.match.index.compareTo(right.match.index);
}

final class EnvironmentModelPolicy {
  const EnvironmentModelPolicy({
    required this.revision,
    required this.mode,
    required this.mappings,
  });

  factory EnvironmentModelPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'revision', 'mode', 'mappings'},
    );
    final mode = requireString(value, 'mode', path);
    final rawMappings = requireList(value['mappings'], '$path.mappings');
    final mappings = rawMappings.indexed
        .map(
          (entry) => EnvironmentModelMapping.fromJson(
            entry.$2,
            '$path.mappings[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    // An exact and a glob mapping may share a requested model; two of the
    // same kind may not.
    final requestedModels = mappings
        .map((item) => (item.requestedModel, item.match))
        .toList();
    if (!const {'passthrough', 'map'}.contains(mode) ||
        (mode == 'map') != mappings.isNotEmpty ||
        requestedModels.toSet().length != requestedModels.length ||
        mappings.where((item) => item.isGlob).length >
            maxEnvironmentRouteModelGlobs) {
      throw ControlContractException('$path model policy is invalid');
    }
    return EnvironmentModelPolicy(
      revision: requireInteger(value, 'revision', path, minimum: 1),
      mode: mode,
      mappings: List.unmodifiable(mappings),
    );
  }

  final int revision;
  final String mode;
  final List<EnvironmentModelMapping> mappings;

  JsonObject toJson() => {
    'revision': revision,
    'mode': mode,
    'mappings': mappings
        .map((mapping) => mapping.toJson())
        .toList(growable: false),
  };
}

final class RouteAccountReference {
  const RouteAccountReference({
    required this.id,
    required this.revision,
    required this.displayName,
  });

  factory RouteAccountReference.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'id', 'revision', 'displayName'},
    );
    final displayName = requireString(value, 'displayName', path);
    if (!_validDisplayLabel(displayName)) {
      throw ControlContractException('$path display name is invalid');
    }
    return RouteAccountReference(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      displayName: displayName,
    );
  }

  final String id;
  final int revision;
  final String displayName;

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'displayName': displayName,
  };

  @override
  bool operator ==(Object other) =>
      other is RouteAccountReference &&
      other.id == id &&
      other.revision == revision &&
      other.displayName == displayName;

  @override
  int get hashCode => Object.hash(id, revision, displayName);
}

final class RouteAccountPolicy {
  const RouteAccountPolicy({
    required this.revision,
    required this.mode,
    required this.fixedAccountId,
    required this.selector,
    required this.accounts,
  });

  factory RouteAccountPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'revision', 'mode', 'accounts'},
      optional: const {'fixedAccountId', 'selector'},
    );
    final mode = requireString(value, 'mode', path);
    final fixedAccountId = value.containsKey('fixedAccountId')
        ? _requireResourceId(value, 'fixedAccountId', path)
        : '';
    final selector = value.containsKey('selector')
        ? CodeLibraryAccountSelectorRevision.fromJson(
            value['selector'],
            '$path.selector',
          )
        : null;
    final accounts = requireList(value['accounts'], '$path.accounts').indexed
        .map(
          (entry) => RouteAccountReference.fromJson(
            entry.$2,
            '$path.accounts[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    final accountIds = accounts.map((account) => account.id).toSet();
    final fixed =
        mode == 'fixed' &&
        fixedAccountId.isNotEmpty &&
        selector == null &&
        accountIds.contains(fixedAccountId);
    final scripted =
        mode == 'javascript' &&
        fixedAccountId.isEmpty &&
        selector != null &&
        accounts.isNotEmpty;
    final original =
        mode == 'original' && fixedAccountId.isEmpty && selector == null;
    if ((!fixed && !scripted && !original) ||
        accountIds.length != accounts.length) {
      throw ControlContractException('$path Account authority is invalid');
    }
    return RouteAccountPolicy(
      revision: requireInteger(value, 'revision', path, minimum: 1),
      mode: mode,
      fixedAccountId: fixedAccountId,
      selector: selector,
      accounts: List.unmodifiable(accounts),
    );
  }

  final int revision;
  final String mode;
  final String fixedAccountId;
  final CodeLibraryAccountSelectorRevision? selector;
  final List<RouteAccountReference> accounts;

  RouteAccountPolicy copyWith({
    int? revision,
    List<RouteAccountReference>? accounts,
  }) => RouteAccountPolicy(
    revision: revision ?? this.revision,
    mode: mode,
    fixedAccountId: fixedAccountId,
    selector: selector,
    accounts: accounts ?? this.accounts,
  );

  JsonObject toJson() => {
    'revision': revision,
    'mode': mode,
    if (fixedAccountId.isNotEmpty) 'fixedAccountId': fixedAccountId,
    if (selector != null) 'selector': selector!.toJson(),
    'accounts': accounts
        .map((account) => account.toJson())
        .toList(growable: false),
  };

  @override
  bool operator ==(Object other) =>
      other is RouteAccountPolicy &&
      other.revision == revision &&
      other.mode == mode &&
      other.fixedAccountId == fixedAccountId &&
      other.selector == selector &&
      other.accounts.length == accounts.length &&
      other.accounts.indexed.every((entry) => entry.$2 == accounts[entry.$1]);

  @override
  int get hashCode => Object.hash(
    revision,
    mode,
    fixedAccountId,
    selector,
    Object.hashAll(accounts),
  );
}

final class EnvironmentRoute {
  const EnvironmentRoute({
    required this.id,
    required this.revision,
    required this.providerTarget,
    required this.backendProtocol,
    required this.accountPolicy,
    required this.modelPolicy,
    required this.wireProfileRef,
    required this.pluginBindings,
    this.allowAccountHistory = false,
  });

  factory EnvironmentRoute.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'providerTarget',
        'backendProtocol',
        'accountPolicy',
        'modelPolicy',
        'wireProfileRef',
        'pluginBindings',
      },
      optional: const {'allowAccountHistory'},
    );
    final bindings =
        requireList(value['pluginBindings'], '$path.pluginBindings').indexed
            .map(
              (entry) => EnvironmentPluginBinding.fromJson(
                entry.$2,
                '$path.pluginBindings[${entry.$1}]',
              ),
            )
            .toList(growable: false);
    if (bindings.map((item) => item.id).toSet().length != bindings.length) {
      throw ControlContractException('$path has duplicate plugin bindings');
    }
    return EnvironmentRoute(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      providerTarget: EnvironmentProviderTarget.fromJson(
        value['providerTarget'],
        '$path.providerTarget',
      ),
      backendProtocol: _requireResourceId(value, 'backendProtocol', path),
      accountPolicy: RouteAccountPolicy.fromJson(
        value['accountPolicy'],
        '$path.accountPolicy',
      ),
      modelPolicy: EnvironmentModelPolicy.fromJson(
        value['modelPolicy'],
        '$path.modelPolicy',
      ),
      wireProfileRef: _requireResourceId(value, 'wireProfileRef', path),
      pluginBindings: List.unmodifiable(bindings),
      allowAccountHistory: value.containsKey('allowAccountHistory')
          ? requireBoolean(value, 'allowAccountHistory', path)
          : false,
    );
  }

  final String id;
  final int revision;
  final EnvironmentProviderTarget providerTarget;
  final String backendProtocol;
  final RouteAccountPolicy accountPolicy;
  final EnvironmentModelPolicy modelPolicy;
  final String wireProfileRef;
  final List<EnvironmentPluginBinding> pluginBindings;
  final bool allowAccountHistory;

  String get endpointId => providerTarget.id;
  Uri get endpointOrigin => providerTarget.origin;

  EnvironmentRoute copyWith({
    RouteAccountPolicy? accountPolicy,
    bool? allowAccountHistory,
  }) => EnvironmentRoute(
    id: id,
    revision: revision,
    providerTarget: providerTarget,
    backendProtocol: backendProtocol,
    accountPolicy: accountPolicy ?? this.accountPolicy,
    modelPolicy: modelPolicy,
    wireProfileRef: wireProfileRef,
    pluginBindings: pluginBindings,
    allowAccountHistory: allowAccountHistory ?? this.allowAccountHistory,
  );

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'providerTarget': providerTarget.toJson(),
    'backendProtocol': backendProtocol,
    'accountPolicy': accountPolicy.toJson(),
    if (allowAccountHistory) 'allowAccountHistory': true,
    'modelPolicy': modelPolicy.toJson(),
    'wireProfileRef': wireProfileRef,
    'pluginBindings': pluginBindings
        .map((binding) => binding.toJson())
        .toList(growable: false),
  };
}

final class EnvironmentUpstreamPlan {
  const EnvironmentUpstreamPlan({
    required this.defaultRouteId,
    required this.routeSet,
    required this.routes,
  });

  factory EnvironmentUpstreamPlan.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'routes', 'defaultRouteId', 'routeSet'},
    );
    final routes = requireList(value['routes'], '$path.routes').indexed
        .map(
          (entry) =>
              EnvironmentRoute.fromJson(entry.$2, '$path.routes[${entry.$1}]'),
        )
        .toList(growable: false);
    final routeIds = routes.map((route) => route.id).toSet();
    final defaultRouteId = _requireResourceId(value, 'defaultRouteId', path);
    final routeSet = EnvironmentRouteSet.fromJson(
      value['routeSet'],
      '$path.routeSet',
    );
    if (routes.isEmpty ||
        routeIds.length != routes.length ||
        !routeIds.contains(defaultRouteId) ||
        routeIds.difference(routeSet.candidateRouteIds.toSet()).isNotEmpty ||
        routeSet.candidateRouteIds.toSet().difference(routeIds).isNotEmpty) {
      throw ControlContractException('$path upstream plan is invalid');
    }
    return EnvironmentUpstreamPlan(
      defaultRouteId: defaultRouteId,
      routeSet: routeSet,
      routes: List.unmodifiable(routes),
    );
  }

  final String defaultRouteId;
  final EnvironmentRouteSet routeSet;
  final List<EnvironmentRoute> routes;

  JsonObject toJson() => {
    'routes': routes.map((route) => route.toJson()).toList(growable: false),
    'defaultRouteId': defaultRouteId,
    'routeSet': routeSet.toJson(),
  };
}

final class EnvironmentDestination {
  const EnvironmentDestination.original() : kind = 'original', upstream = null;

  const EnvironmentDestination.upstream(EnvironmentUpstreamPlan value)
    : kind = 'upstream',
      upstream = value;

  factory EnvironmentDestination.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final kind = requireString(value, 'kind', path);
    switch (kind) {
      case 'original':
        requireFields(value, path, required: const {'kind'});
        return const EnvironmentDestination.original();
      case 'upstream':
        requireFields(value, path, required: const {'kind', 'upstream'});
        return EnvironmentDestination.upstream(
          EnvironmentUpstreamPlan.fromJson(value['upstream'], '$path.upstream'),
        );
      default:
        throw ControlContractException('$path destination kind is invalid');
    }
  }

  final String kind;
  final EnvironmentUpstreamPlan? upstream;

  bool get isOriginal => kind == 'original';
  bool get isUpstream => kind == 'upstream';

  JsonObject toJson() => {
    'kind': kind,
    if (upstream case final value?) 'upstream': value.toJson(),
  };
}

final class EnvironmentProtocolPlan {
  const EnvironmentProtocolPlan({
    required this.id,
    required this.revision,
    required this.clientProtocol,
    required this.clientAdapterPolicy,
    required this.destination,
    required this.egressProfile,
    required this.transforms,
    required this.pluginBindings,
  });

  factory EnvironmentProtocolPlan.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'clientProtocol',
        'clientAdapterPolicy',
        'destination',
        'egressProfile',
        'transforms',
        'pluginBindings',
      },
    );
    final bindings =
        requireList(value['pluginBindings'], '$path.pluginBindings').indexed
            .map(
              (entry) => EnvironmentPluginBinding.fromJson(
                entry.$2,
                '$path.pluginBindings[${entry.$1}]',
              ),
            )
            .toList(growable: false);
    final transforms = requireList(value['transforms'], '$path.transforms')
        .indexed
        .map(
          (entry) => CodeLibraryTransformRevision.fromJson(
            entry.$2,
            '$path.transforms[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    final clientProtocol = _requireResourceId(value, 'clientProtocol', path);
    if (bindings.map((item) => item.id).toSet().length != bindings.length ||
        !const {
          'anthropic_messages',
          'openai_responses',
          'openai_chat',
        }.contains(clientProtocol)) {
      throw ControlContractException('$path protocol plan is invalid');
    }
    return EnvironmentProtocolPlan(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      clientProtocol: clientProtocol,
      clientAdapterPolicy: EnvironmentClientAdapterPolicy.fromJson(
        value['clientAdapterPolicy'],
        '$path.clientAdapterPolicy',
      ),
      destination: EnvironmentDestination.fromJson(
        value['destination'],
        '$path.destination',
      ),
      egressProfile: EgressChoice.fromJson(
        value['egressProfile'],
        '$path.egressProfile',
      ),
      transforms: List.unmodifiable(transforms),
      pluginBindings: List.unmodifiable(bindings),
    );
  }

  final String id;
  final int revision;
  final String clientProtocol;
  final EnvironmentClientAdapterPolicy clientAdapterPolicy;
  final EnvironmentDestination destination;
  final EgressChoice egressProfile;
  final List<CodeLibraryTransformRevision> transforms;
  final List<EnvironmentPluginBinding> pluginBindings;

  List<EnvironmentRoute> get routes =>
      destination.upstream?.routes ?? const <EnvironmentRoute>[];

  EnvironmentProtocolPlan copyWith({
    EnvironmentDestination? destination,
    EgressChoice? egressProfile,
    List<CodeLibraryTransformRevision>? transforms,
  }) => EnvironmentProtocolPlan(
    id: id,
    revision: revision,
    clientProtocol: clientProtocol,
    clientAdapterPolicy: clientAdapterPolicy,
    destination: destination ?? this.destination,
    egressProfile: egressProfile ?? this.egressProfile,
    transforms: transforms ?? this.transforms,
    pluginBindings: pluginBindings,
  );

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'clientProtocol': clientProtocol,
    'clientAdapterPolicy': clientAdapterPolicy.toJson(),
    'destination': destination.toJson(),
    'egressProfile': egressProfile.toJson(),
    'transforms': transforms
        .map((transform) => transform.toJson())
        .toList(growable: false),
    'pluginBindings': pluginBindings
        .map((binding) => binding.toJson())
        .toList(growable: false),
  };
}

final class EnvironmentClientEndpoint {
  const EnvironmentClientEndpoint({
    required this.id,
    required this.revision,
    required this.clientOrigin,
    required this.protocolPlans,
  });

  factory EnvironmentClientEndpoint.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'id', 'revision', 'clientOrigin', 'protocolPlans'},
    );
    final origin = Uri.tryParse(requireString(value, 'clientOrigin', path));
    final plans = requireList(value['protocolPlans'], '$path.protocolPlans')
        .indexed
        .map(
          (entry) => EnvironmentProtocolPlan.fromJson(
            entry.$2,
            '$path.protocolPlans[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    if (origin == null ||
        !_isCanonicalHttpsOrigin(origin) ||
        plans.isEmpty ||
        plans.map((plan) => plan.id).toSet().length != plans.length) {
      throw ControlContractException('$path client Endpoint is invalid');
    }
    return EnvironmentClientEndpoint(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      clientOrigin: origin,
      protocolPlans: List.unmodifiable(plans),
    );
  }

  final String id;
  final int revision;
  final Uri clientOrigin;
  final List<EnvironmentProtocolPlan> protocolPlans;

  EnvironmentClientEndpoint copyWith({
    List<EnvironmentProtocolPlan>? protocolPlans,
  }) => EnvironmentClientEndpoint(
    id: id,
    revision: revision,
    clientOrigin: clientOrigin,
    protocolPlans: protocolPlans ?? this.protocolPlans,
  );

  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'clientOrigin': clientOrigin.toString(),
    'protocolPlans': protocolPlans
        .map((plan) => plan.toJson())
        .toList(growable: false),
  };
}

/// Exact child-process environment overlay frozen with one Environment
/// revision. Runtime routing, trust, proxy, and credential variables remain
/// launcher-owned and cannot be overridden here.
final class EnvironmentLaunchPolicy {
  static bool validName(String name) => _validLaunchEnvironmentName(name);
  static bool managedName(String name) => _reservedLaunchEnvironmentName(name);
  const EnvironmentLaunchPolicy({
    required this.setEnv,
    required this.deleteEnv,
  });

  const EnvironmentLaunchPolicy.empty()
    : setEnv = const {},
      deleteEnv = const [];

  factory EnvironmentLaunchPolicy.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {},
      optional: const {'setEnv', 'deleteEnv'},
    );
    final rawSet = value['setEnv'] == null
        ? const <String, Object?>{}
        : requireObject(value['setEnv'], '$path.setEnv');
    final setEntries = rawSet.entries.toList(growable: false)
      ..sort((left, right) => left.key.compareTo(right.key));
    final setEnv = <String, String>{};
    var totalBytes = 0;
    for (final entry in setEntries) {
      if (entry.value is! String ||
          !_validLaunchEnvironmentName(entry.key) ||
          _reservedLaunchEnvironmentName(entry.key) ||
          utf8.encode(entry.value! as String).length > 16 << 10 ||
          (entry.value! as String).contains('\u0000')) {
        throw ControlContractException('$path.setEnv is invalid');
      }
      final stringValue = entry.value! as String;
      setEnv[entry.key] = stringValue;
      totalBytes +=
          utf8.encode(entry.key).length + utf8.encode(stringValue).length;
    }
    final rawDelete = value['deleteEnv'] == null
        ? const <Object?>[]
        : requireList(value['deleteEnv'], '$path.deleteEnv');
    final deleteEnv = <String>[];
    for (final (index, item) in rawDelete.indexed) {
      if (item is! String ||
          !_validLaunchEnvironmentName(item) ||
          _reservedLaunchEnvironmentName(item) ||
          setEnv.containsKey(item)) {
        throw ControlContractException('$path.deleteEnv[$index] is invalid');
      }
      deleteEnv.add(item);
      totalBytes += utf8.encode(item).length;
    }
    if (setEnv.length + deleteEnv.length > 128 ||
        deleteEnv.toSet().length != deleteEnv.length ||
        !_strictlySorted(deleteEnv) ||
        totalBytes > 64 << 10) {
      throw ControlContractException('$path launch environment is invalid');
    }
    return EnvironmentLaunchPolicy(
      setEnv: Map.unmodifiable(setEnv),
      deleteEnv: List.unmodifiable(deleteEnv),
    );
  }

  final Map<String, String> setEnv;
  final List<String> deleteEnv;

  JsonObject toJson() => {
    if (setEnv.isNotEmpty) 'setEnv': Map<String, String>.from(setEnv),
    if (deleteEnv.isNotEmpty) 'deleteEnv': [...deleteEnv],
  };

  @override
  bool operator ==(Object other) =>
      other is EnvironmentLaunchPolicy &&
      _stringMapsEqual(other.setEnv, setEnv) &&
      _stringListsEqual(other.deleteEnv, deleteEnv);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(
      setEnv.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
    Object.hashAll(deleteEnv),
  );
}

bool _validLaunchEnvironmentName(String name) =>
    name.length <= 128 && RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name);

const _reservedLaunchEnvironmentNames = <String>{
  'ALL_PROXY',
  'ANTHROPIC_API_KEY',
  'ANTHROPIC_AUTH_TOKEN',
  'ANTHROPIC_BASE_URL',
  'ANTHROPIC_BEDROCK_BASE_URL',
  'ANTHROPIC_CUSTOM_HEADERS',
  'ANTHROPIC_FOUNDRY_BASE_URL',
  'ANTHROPIC_VERTEX_BASE_URL',
  'CLAUDE_CODE_DISABLE_NONSTREAMING_FALLBACK',
  'CLAUDE_CODE_OAUTH_TOKEN',
  'CLAUDE_CODE_USE_BEDROCK',
  'CLAUDE_CODE_USE_FOUNDRY',
  'CLAUDE_CODE_USE_VERTEX',
  'CODEX_API_KEY',
  'CODEX_BASE_URL',
  'CURL_CA_BUNDLE',
  'HTTP_PROXY',
  'HTTPS_PROXY',
  'NODE_EXTRA_CA_CERTS',
  'NODE_USE_ENV_PROXY',
  'NO_PROXY',
  'OPENAI_API_KEY',
  'OPENAI_BASE_URL',
  'OPENAI_ORGANIZATION',
  'OPENAI_ORG_ID',
  'OPENAI_PROJECT',
  'OPENAI_PROJECT_ID',
  'REQUESTS_CA_BUNDLE',
  'SSL_CERT_FILE',
};

bool _reservedLaunchEnvironmentName(String name) =>
    name.toUpperCase().startsWith('VIBERMATE_') ||
    _reservedLaunchEnvironmentNames.contains(name.toUpperCase());

bool _strictlySorted(List<String> values) {
  for (var index = 1; index < values.length; index++) {
    if (values[index - 1].compareTo(values[index]) >= 0) return false;
  }
  return true;
}

bool _stringMapsEqual(Map<String, String> left, Map<String, String> right) {
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (right[entry.key] != entry.value) return false;
  }
  return true;
}

bool _stringListsEqual(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

final class EnvironmentClientToolRoute {
  const EnvironmentClientToolRoute({
    required this.id,
    required this.revision,
    required this.targetOrigin,
    required this.path,
    required this.credentialOwner,
    required this.egressProfile,
    required this.contract,
  });
  final String id;
  final int revision;
  final Uri targetOrigin;
  final String path;
  final String credentialOwner;
  final EgressChoice egressProfile;
  final String contract;
  factory EnvironmentClientToolRoute.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'targetOrigin',
        'path',
        'credentialOwner',
        'egressProfile',
        'contract',
      },
    );
    final originText = requireString(value, 'targetOrigin', path);
    final origin = Uri.tryParse(originText);
    final servicePath = requireString(value, 'path', path);
    final owner = requireString(value, 'credentialOwner', path);
    final contract = requireString(value, 'contract', path);
    if (origin == null ||
        !isCanonicalProviderOrigin(originText) ||
        originText.length > 1024 ||
        origin.scheme != 'https' ||
        origin.path.isNotEmpty ||
        servicePath != '/backend-api/ps/mcp' ||
        owner != 'original_client' ||
        contract != 'codex_legacy_2025_06_18') {
      throw ControlContractException('$path client tool route is invalid');
    }
    return EnvironmentClientToolRoute(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      targetOrigin: origin,
      path: servicePath,
      credentialOwner: owner,
      egressProfile: EgressChoice.fromJson(
        value['egressProfile'],
        '$path.egressProfile',
      ),
      contract: contract,
    );
  }
  JsonObject toJson() => {
    'id': id,
    'revision': revision,
    'targetOrigin': targetOrigin.toString(),
    'path': path,
    'credentialOwner': credentialOwner,
    'egressProfile': egressProfile.toJson(),
    'contract': contract,
  };
}

final class EnvironmentClientToolAccess {
  const EnvironmentClientToolAccess({required this.enabled, this.route});
  final bool enabled;
  final EnvironmentClientToolRoute? route;
  factory EnvironmentClientToolAccess.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'enabled'},
      optional: const {'route'},
    );
    final enabled = requireBoolean(value, 'enabled', path);
    if (enabled != value.containsKey('route')) {
      throw ControlContractException('$path client tool permission is invalid');
    }
    return EnvironmentClientToolAccess(
      enabled: enabled,
      route: enabled
          ? EnvironmentClientToolRoute.fromJson(value['route'], '$path.route')
          : null,
    );
  }
  JsonObject toJson() => {
    'enabled': enabled,
    if (route != null) 'route': route!.toJson(),
  };
}

final class EnvironmentRecord {
  const EnvironmentRecord({
    required this.id,
    required this.name,
    required this.state,
    required this.revision,
    required this.digest,
    required this.systemOwned,
    required this.clientEndpoints,
    required this.pluginBindings,
    required this.budgetPolicy,
    required this.contentRecording,
    required this.launchEnvironment,
    required this.policySet,
    this.clientToolAccess,
    this.captureScope,
  });

  factory EnvironmentRecord.fromJson(
    Object? json,
    String path, {
    bool draftCandidate = false,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'name',
        'state',
        'revision',
        'digest',
        'systemOwned',
        'clientEndpoints',
        'pluginBindings',
        'budgetPolicy',
        'contentRecording',
        'launchEnvironment',
        'policySet',
      },
      optional: const {'clientToolAccess', 'captureScope'},
    );
    final captureScope = value.containsKey('captureScope')
        ? EnvironmentCaptureScope.fromJson(
            value['captureScope'],
            '$path.captureScope',
          )
        : null;
    final endpoints =
        requireList(value['clientEndpoints'], '$path.clientEndpoints').indexed
            .map(
              (entry) => EnvironmentClientEndpoint.fromJson(
                entry.$2,
                '$path.clientEndpoints[${entry.$1}]',
              ),
            )
            .toList(growable: false);
    final bindings =
        requireList(value['pluginBindings'], '$path.pluginBindings').indexed
            .map(
              (entry) => EnvironmentPluginBinding.fromJson(
                entry.$2,
                '$path.pluginBindings[${entry.$1}]',
              ),
            )
            .toList(growable: false);
    final name = requireString(value, 'name', path);
    final state = requireString(value, 'state', path);
    final revision = requireInteger(
      value,
      'revision',
      path,
      minimum: draftCandidate ? 0 : 1,
    );
    final id = _requireResourceId(value, 'id', path);
    final systemOwned = requireBoolean(value, 'systemOwned', path);
    final clientToolAccess = value.containsKey('clientToolAccess')
        ? EnvironmentClientToolAccess.fromJson(
            value['clientToolAccess'],
            '$path.clientToolAccess',
          )
        : null;
    final origins = <String>{};
    final planIds = <String>{};
    final routeIds = <String>{};
    var nestedIdentityInvalid = false;
    for (final endpoint in endpoints) {
      if (!origins.add(endpoint.clientOrigin.toString())) {
        nestedIdentityInvalid = true;
      }
      final protocols = <String>{};
      for (final plan in endpoint.protocolPlans) {
        if (!planIds.add(plan.id) || !protocols.add(plan.clientProtocol)) {
          nestedIdentityInvalid = true;
        }
        for (final route in plan.routes) {
          if (!routeIds.add(route.id)) nestedIdentityInvalid = true;
        }
      }
    }
    if (name.trim() != name ||
        utf8.encode(name).length > 256 ||
        _containsControlCharacter(name) ||
        !const {'active', 'disabled'}.contains(state) ||
        systemOwned != (id == 'system_transparent') ||
        (systemOwned && clientToolAccess?.enabled == true) ||
        nestedIdentityInvalid ||
        endpoints.map((endpoint) => endpoint.id).toSet().length !=
            endpoints.length ||
        bindings.map((binding) => binding.id).toSet().length !=
            bindings.length) {
      throw ControlContractException('$path Environment is invalid');
    }
    return EnvironmentRecord(
      id: id,
      name: name,
      state: state,
      revision: revision,
      digest: _requireDigest(value, 'digest', path),
      systemOwned: systemOwned,
      clientToolAccess: clientToolAccess?.enabled == true
          ? clientToolAccess
          : null,
      clientEndpoints: List.unmodifiable(endpoints),
      pluginBindings: List.unmodifiable(bindings),
      budgetPolicy: EnvironmentBudgetPolicy.fromJson(
        value['budgetPolicy'],
        '$path.budgetPolicy',
      ),
      contentRecording: EnvironmentContentRecordingPolicy.fromJson(
        value['contentRecording'],
        '$path.contentRecording',
      ),
      launchEnvironment: EnvironmentLaunchPolicy.fromJson(
        value['launchEnvironment'],
        '$path.launchEnvironment',
      ),
      policySet: EnvironmentPolicySet.fromJson(
        value['policySet'],
        '$path.policySet',
      ),
      captureScope: captureScope,
    );
  }

  final String id;
  final String name;
  final String state;
  final int revision;
  final String digest;
  final bool systemOwned;
  final List<EnvironmentClientEndpoint> clientEndpoints;
  final List<EnvironmentPluginBinding> pluginBindings;
  final EnvironmentBudgetPolicy budgetPolicy;
  final EnvironmentContentRecordingPolicy contentRecording;
  final EnvironmentLaunchPolicy launchEnvironment;
  final EnvironmentPolicySet policySet;
  final EnvironmentClientToolAccess? clientToolAccess;
  final EnvironmentCaptureScope? captureScope;
  bool get clientToolAccessEnabled => clientToolAccess?.enabled == true;

  Iterable<EnvironmentRoute> get routes sync* {
    for (final endpoint in clientEndpoints) {
      for (final plan in endpoint.protocolPlans) {
        yield* plan.routes;
      }
    }
  }

  EnvironmentRecord copyWith({
    String? name,
    String? state,
    int? revision,
    String? digest,
    List<EnvironmentClientEndpoint>? clientEndpoints,
    EnvironmentContentRecordingPolicy? contentRecording,
    EnvironmentLaunchPolicy? launchEnvironment,
    EnvironmentPolicySet? policySet,
    EnvironmentClientToolAccess? clientToolAccess,
    EnvironmentCaptureScope? captureScope,
  }) => EnvironmentRecord(
    id: id,
    name: name ?? this.name,
    state: state ?? this.state,
    revision: revision ?? this.revision,
    digest: digest ?? this.digest,
    systemOwned: systemOwned,
    clientEndpoints: clientEndpoints ?? this.clientEndpoints,
    pluginBindings: pluginBindings,
    budgetPolicy: budgetPolicy,
    contentRecording: contentRecording ?? this.contentRecording,
    launchEnvironment: launchEnvironment ?? this.launchEnvironment,
    policySet: policySet ?? this.policySet,
    clientToolAccess: clientToolAccess ?? this.clientToolAccess,
    captureScope: captureScope ?? this.captureScope,
  );

  JsonObject toJson() => {
    'id': id,
    'name': name,
    'state': state,
    'revision': revision,
    'digest': digest,
    'systemOwned': systemOwned,
    'clientEndpoints': clientEndpoints
        .map((endpoint) => endpoint.toJson())
        .toList(growable: false),
    'pluginBindings': pluginBindings
        .map((binding) => binding.toJson())
        .toList(growable: false),
    'budgetPolicy': budgetPolicy.toJson(),
    'contentRecording': contentRecording.toJson(),
    'launchEnvironment': launchEnvironment.toJson(),
    'policySet': policySet.toJson(),
    if (clientToolAccessEnabled) 'clientToolAccess': clientToolAccess!.toJson(),
    if (captureScope != null) 'captureScope': captureScope!.toJson(),
  };
}

final class EnvironmentDraftInput {
  const EnvironmentDraftInput({
    required this.expectedDraftRevision,
    required this.name,
    required this.state,
    required this.clientEndpoints,
    required this.pluginBindings,
    required this.budgetPolicy,
    required this.contentRecording,
    required this.launchEnvironment,
    required this.policySet,
    this.clientToolAccessEnabled = false,
    this.captureScope,
  });

  factory EnvironmentDraftInput.fromEnvironment(
    EnvironmentRecord environment, {
    required int expectedDraftRevision,
    String? name,
    String? state,
    List<EnvironmentClientEndpoint>? clientEndpoints,
    EnvironmentContentRecordingPolicy? contentRecording,
    EnvironmentLaunchPolicy? launchEnvironment,
    EnvironmentPolicySet? policySet,
    bool? clientToolAccessEnabled,
  }) => EnvironmentDraftInput(
    expectedDraftRevision: expectedDraftRevision,
    name: name ?? environment.name,
    state: state ?? environment.state,
    clientEndpoints: clientEndpoints ?? environment.clientEndpoints,
    pluginBindings: environment.pluginBindings,
    budgetPolicy: environment.budgetPolicy,
    contentRecording: contentRecording ?? environment.contentRecording,
    launchEnvironment: launchEnvironment ?? environment.launchEnvironment,
    policySet: policySet ?? environment.policySet,
    clientToolAccessEnabled:
        clientToolAccessEnabled ?? environment.clientToolAccessEnabled,
    // Carried through unchanged, so editing other settings keeps it.
    captureScope: environment.captureScope,
  );

  final int expectedDraftRevision;
  final String name;
  final String state;
  final List<EnvironmentClientEndpoint> clientEndpoints;
  final List<EnvironmentPluginBinding> pluginBindings;
  final EnvironmentBudgetPolicy budgetPolicy;
  final EnvironmentContentRecordingPolicy contentRecording;
  final EnvironmentLaunchPolicy launchEnvironment;
  final EnvironmentPolicySet policySet;
  final bool clientToolAccessEnabled;
  final EnvironmentCaptureScope? captureScope;

  /// The same draft with exactly [scope] as its capture scope; null clears it.
  EnvironmentDraftInput withCaptureScope(EnvironmentCaptureScope? scope) =>
      EnvironmentDraftInput(
        expectedDraftRevision: expectedDraftRevision,
        name: name,
        state: state,
        clientEndpoints: clientEndpoints,
        pluginBindings: pluginBindings,
        budgetPolicy: budgetPolicy,
        contentRecording: contentRecording,
        launchEnvironment: launchEnvironment,
        policySet: policySet,
        clientToolAccessEnabled: clientToolAccessEnabled,
        captureScope: scope,
      );

  EnvironmentDraftInput copyWith({
    int? expectedDraftRevision,
    List<EnvironmentClientEndpoint>? clientEndpoints,
  }) => EnvironmentDraftInput(
    expectedDraftRevision: expectedDraftRevision ?? this.expectedDraftRevision,
    name: name,
    state: state,
    clientEndpoints: clientEndpoints ?? this.clientEndpoints,
    pluginBindings: pluginBindings,
    budgetPolicy: budgetPolicy,
    contentRecording: contentRecording,
    launchEnvironment: launchEnvironment,
    policySet: policySet,
    clientToolAccessEnabled: clientToolAccessEnabled,
    captureScope: captureScope,
  );

  void validateFor(String environmentId, int expectedBaseRevision) {
    if (!_resourceIdPattern.hasMatch(environmentId) ||
        expectedBaseRevision < 0 ||
        expectedDraftRevision < 0) {
      throw const ControlContractException(
        'Environment draft authority is invalid',
      );
    }
    EnvironmentRecord.fromJson(
      {
        'id': environmentId,
        'name': name,
        'state': state,
        'revision': expectedBaseRevision + 1,
        'digest': List.filled(64, '0').join(),
        'systemOwned': false,
        'clientEndpoints': clientEndpoints
            .map((endpoint) => endpoint.toJson())
            .toList(growable: false),
        'pluginBindings': pluginBindings
            .map((binding) => binding.toJson())
            .toList(growable: false),
        'budgetPolicy': budgetPolicy.toJson(),
        'contentRecording': contentRecording.toJson(),
        'launchEnvironment': launchEnvironment.toJson(),
        'policySet': policySet.toJson(),
        if (captureScope != null) 'captureScope': captureScope!.toJson(),
      },
      'environmentDraftInput',
      draftCandidate: true,
    );
  }

  JsonObject toJson() => {
    'expectedDraftRevision': expectedDraftRevision,
    if (clientToolAccessEnabled) 'clientToolAccess': {'enabled': true},
    'name': name,
    'state': state,
    'clientEndpoints': clientEndpoints
        .map((endpoint) => endpoint.toJson())
        .toList(growable: false),
    'pluginBindings': pluginBindings
        .map((binding) => binding.toJson())
        .toList(growable: false),
    'budgetPolicy': budgetPolicy.toJson(),
    'contentRecording': contentRecording.toJson(),
    'launchEnvironment': launchEnvironment.toJson(),
    'policySet': policySet.toJson(),
    if (captureScope != null) 'captureScope': captureScope!.toJson(),
  };
}

final class EnvironmentDraft {
  const EnvironmentDraft({
    required this.environmentId,
    required this.baseRevision,
    required this.draftRevision,
    required this.candidateDigest,
    required this.candidate,
  });

  factory EnvironmentDraft.fromJson(
    Object? json,
    String path, {
    required String expectedEnvironmentId,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'environmentId',
        'baseRevision',
        'draftRevision',
        'candidateDigest',
        'candidate',
      },
    );
    final environmentId = _requireResourceId(value, 'environmentId', path);
    final baseRevision = requireInteger(value, 'baseRevision', path);
    final draftRevision = requireInteger(
      value,
      'draftRevision',
      path,
      minimum: 1,
    );
    final digest = _requireDigest(value, 'candidateDigest', path);
    final candidate = EnvironmentRecord.fromJson(
      value['candidate'],
      '$path.candidate',
      draftCandidate: true,
    );
    if (environmentId != expectedEnvironmentId ||
        candidate.id != environmentId ||
        candidate.systemOwned ||
        candidate.revision != baseRevision + 1 ||
        candidate.digest != digest) {
      throw ControlContractException('$path draft identity is inconsistent');
    }
    return EnvironmentDraft(
      environmentId: environmentId,
      baseRevision: baseRevision,
      draftRevision: draftRevision,
      candidateDigest: digest,
      candidate: candidate,
    );
  }

  final String environmentId;
  final int baseRevision;
  final int draftRevision;
  final String candidateDigest;
  final EnvironmentRecord candidate;
}

final class EnvironmentDryRunInput {
  const EnvironmentDryRunInput({
    required this.environmentId,
    required this.source,
    required this.revision,
    required this.clientOrigin,
    required this.method,
    required this.path,
    this.rawQuery = '',
    required this.clientProtocol,
    required this.body,
  });

  final String environmentId;
  final String source;
  final int revision;
  final String clientOrigin;
  final String method;
  final String path;
  final String rawQuery;
  final String clientProtocol;
  final String body;

  JsonObject toJson() => {
    'source': source,
    'revision': revision,
    'clientOrigin': clientOrigin,
    'method': method,
    'path': path,
    if (rawQuery.isNotEmpty) 'rawQuery': rawQuery,
    'clientProtocol': clientProtocol,
    'body': body,
  };
}

final class EnvironmentDryRun {
  const EnvironmentDryRun({
    required this.source,
    required this.publishedRevision,
    required this.draftRevision,
    required this.decision,
  });

  factory EnvironmentDryRun.fromJson(
    Object? json,
    EnvironmentDryRunInput input,
  ) {
    const path = 'environmentDryRun';
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'schema', 'source', 'publishedRevision', 'result'},
      optional: const {'draftRevision'},
    );
    if (value['schema'] != 'vibermate-environment-dry-run-v1' ||
        value['source'] != input.source) {
      throw const ControlContractException(
        'Environment dry run source changed',
      );
    }
    final publishedRevision = requireInteger(value, 'publishedRevision', path);
    final draftRevision = optionalInteger(
      value,
      'draftRevision',
      path,
      minimum: 1,
    );
    final decision = EnvironmentDryRunDecision.fromJson(value['result']);
    if (decision.environmentId != input.environmentId ||
        (input.source == 'published' &&
            (publishedRevision != input.revision ||
                draftRevision != null ||
                decision.environmentRevision != input.revision)) ||
        (input.source == 'draft' &&
            (draftRevision != input.revision ||
                decision.environmentRevision != publishedRevision + 1))) {
      throw const ControlContractException(
        'Environment dry run revision changed',
      );
    }
    return EnvironmentDryRun(
      source: input.source,
      publishedRevision: publishedRevision,
      draftRevision: draftRevision,
      decision: decision,
    );
  }

  final String source;
  final int publishedRevision;
  final int? draftRevision;
  final EnvironmentDryRunDecision decision;
}

final class EnvironmentDryRunDecision {
  const EnvironmentDryRunDecision({
    required this.environmentId,
    required this.environmentRevision,
    required this.destinationKind,
    required this.providerOrigin,
    required this.routeId,
    required this.accountId,
    required this.requestedModel,
    required this.effectiveModel,
    required this.modelMapped,
    required this.networkExitId,
    required this.bodyChanged,
    required this.protocolChangedTopLevelFields,
    this.translationNotices = const [],
    required this.changedHeaderNames,
    required this.changedTopLevelFields,
    required this.unverified,
  });

  factory EnvironmentDryRunDecision.fromJson(Object? json) {
    const path = 'environmentDryRun.result';
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'evaluatedAt',
        'environmentId',
        'environmentRevision',
        'environmentDigest',
        'destinationKind',
        'providerOrigin',
        'routeId',
        'routeRevision',
        'accountId',
        'accountRevision',
        'requestedModel',
        'effectiveModel',
        'modelMapped',
        'networkExitId',
        'networkExitRevision',
        'providerMethod',
        'providerPath',
        'bodyChanged',
        'protocolChangedTopLevelFields',
        'changedHeaderNames',
        'changedTopLevelFields',
        'unverified',
      },
      optional: const {'translationNotices'},
    );
    requireTimestamp(value, 'evaluatedAt', path);
    _requireDigest(value, 'environmentDigest', path);
    requireInteger(value, 'routeRevision', path);
    requireInteger(value, 'accountRevision', path);
    final networkExitRevision = requireInteger(
      value,
      'networkExitRevision',
      path,
    );
    final networkExitId = requireStringValue(value, 'networkExitId', path);
    final unverified = requireStringList(value, 'unverified', path);
    final unresolvedExit = unverified.contains('network_exit');
    if (unresolvedExit
        ? networkExitId.isNotEmpty || networkExitRevision != 0
        : networkExitId.isEmpty || networkExitRevision < 1) {
      throw const ControlContractException(
        'Dry run network exit is inconsistent',
      );
    }
    requireString(value, 'providerMethod', path);
    requireString(value, 'providerPath', path);
    final kind = requireString(value, 'destinationKind', path);
    if (!const {'upstream', 'original'}.contains(kind)) {
      throw const ControlContractException(
        'Environment dry run destination is invalid',
      );
    }
    return EnvironmentDryRunDecision(
      environmentId: requireString(value, 'environmentId', path),
      environmentRevision: requireInteger(
        value,
        'environmentRevision',
        path,
        minimum: 1,
      ),
      destinationKind: kind,
      providerOrigin: requireString(value, 'providerOrigin', path),
      routeId: requireStringValue(value, 'routeId', path),
      accountId: requireStringValue(value, 'accountId', path),
      requestedModel: requireStringValue(value, 'requestedModel', path),
      effectiveModel: requireStringValue(value, 'effectiveModel', path),
      modelMapped: requireBoolean(value, 'modelMapped', path),
      networkExitId: networkExitId,
      bodyChanged: requireBoolean(value, 'bodyChanged', path),
      protocolChangedTopLevelFields:
          value['protocolChangedTopLevelFields'] == null
          ? null
          : List.unmodifiable(
              requireStringList(value, 'protocolChangedTopLevelFields', path),
            ),
      translationNotices: value['translationNotices'] == null
          ? const []
          : List.unmodifiable(
              requireStringList(value, 'translationNotices', path),
            ),
      changedHeaderNames: List.unmodifiable(
        requireStringList(value, 'changedHeaderNames', path),
      ),
      changedTopLevelFields: value['changedTopLevelFields'] == null
          ? null
          : List.unmodifiable(
              requireStringList(value, 'changedTopLevelFields', path),
            ),
      unverified: List.unmodifiable(
        requireStringList(value, 'unverified', path),
      ),
    );
  }

  final String environmentId;
  final int environmentRevision;
  final String destinationKind;
  final String providerOrigin;
  final String routeId;
  final String accountId;
  final String requestedModel;
  final String effectiveModel;
  final bool modelMapped;
  final String networkExitId;
  final bool bodyChanged;
  final List<String>? protocolChangedTopLevelFields;
  final List<String> translationNotices;
  final List<String> changedHeaderNames;
  final List<String>? changedTopLevelFields;
  final List<String> unverified;
}

final class EnvironmentImpactCapture {
  const EnvironmentImpactCapture({
    required this.captureKind,
    required this.captureId,
  });

  factory EnvironmentImpactCapture.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'captureKind', 'captureId'});
    final kind = requireString(value, 'captureKind', path);
    if (!const {'managed_run', 'manual_capture'}.contains(kind)) {
      throw ControlContractException('$path impact Capture is invalid');
    }
    return EnvironmentImpactCapture(
      captureKind: kind,
      captureId: _requireResourceId(value, 'captureId', path),
    );
  }

  final String captureKind;
  final String captureId;
}

final class EnvironmentImpact {
  const EnvironmentImpact({
    required this.environmentId,
    required this.baseRevision,
    required this.draftRevision,
    required this.candidateDigest,
    required this.continuingCaptures,
  });

  factory EnvironmentImpact.fromJson(
    Object? json,
    String path, {
    required String expectedEnvironmentId,
    required int expectedDraftRevision,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'environmentId',
        'baseRevision',
        'draftRevision',
        'candidateDigest',
        'continuingCaptures',
      },
    );
    final continuing =
        requireList(value['continuingCaptures'], '$path.continuingCaptures')
            .indexed
            .map(
              (entry) => EnvironmentImpactCapture.fromJson(
                entry.$2,
                '$path.continuingCaptures[${entry.$1}]',
              ),
            )
            .toList(growable: false);
    final environmentId = _requireResourceId(value, 'environmentId', path);
    final draftRevision = requireInteger(
      value,
      'draftRevision',
      path,
      minimum: 1,
    );
    if (environmentId != expectedEnvironmentId ||
        draftRevision != expectedDraftRevision) {
      throw ControlContractException('$path impact evidence is inconsistent');
    }
    return EnvironmentImpact(
      environmentId: environmentId,
      baseRevision: requireInteger(value, 'baseRevision', path),
      draftRevision: draftRevision,
      candidateDigest: _requireDigest(value, 'candidateDigest', path),
      continuingCaptures: List.unmodifiable(continuing),
    );
  }

  final String environmentId;
  final int baseRevision;
  final int draftRevision;
  final String candidateDigest;
  final List<EnvironmentImpactCapture> continuingCaptures;
}

final class EnvironmentPublishResult {
  const EnvironmentPublishResult({
    required this.environment,
    required this.impact,
  });

  factory EnvironmentPublishResult.fromJson(
    Object? json,
    String path, {
    required String expectedEnvironmentId,
    required int expectedDraftRevision,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'outcome', 'environment', 'impact'},
    );
    final environment = EnvironmentRecord.fromJson(
      value['environment'],
      '$path.environment',
    );
    final impact = EnvironmentImpact.fromJson(
      value['impact'],
      '$path.impact',
      expectedEnvironmentId: expectedEnvironmentId,
      expectedDraftRevision: expectedDraftRevision,
    );
    if (requireString(value, 'outcome', path) != 'committed' ||
        environment.id != expectedEnvironmentId ||
        environment.digest != impact.candidateDigest ||
        environment.revision != impact.baseRevision + 1) {
      throw ControlContractException('$path publish result is inconsistent');
    }
    return EnvironmentPublishResult(environment: environment, impact: impact);
  }

  final EnvironmentRecord environment;
  final EnvironmentImpact impact;
}

final class EnvironmentAccountActivation {
  const EnvironmentAccountActivation({
    required this.environment,
    required this.routeId,
    required this.accountId,
    required this.runningCaptureCount,
  });

  factory EnvironmentAccountActivation.fromJson(
    Object? json, {
    required String environmentId,
    required String routeId,
    required String accountId,
  }) {
    const path = 'environmentAccountActivation';
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'environment',
        'routeId',
        'accountId',
        'runningCaptureCount',
      },
    );
    final environment = EnvironmentRecord.fromJson(
      value['environment'],
      '$path.environment',
    );
    final actualRouteId = _requireResourceId(value, 'routeId', path);
    final actualAccountId = requireStringValue(value, 'accountId', path);
    if (actualAccountId.isNotEmpty) {
      _requireResourceId(value, 'accountId', path);
    }
    final selected = environment.routes
        .where((route) => route.id == actualRouteId)
        .firstOrNull;
    if (environment.id != environmentId ||
        actualRouteId != routeId ||
        actualAccountId != accountId ||
        selected?.accountPolicy.mode !=
            (actualAccountId.isEmpty ? 'original' : 'fixed') ||
        selected?.accountPolicy.fixedAccountId != actualAccountId) {
      throw const ControlContractException(
        'Environment Account activation is inconsistent',
      );
    }
    return EnvironmentAccountActivation(
      environment: environment,
      routeId: actualRouteId,
      accountId: actualAccountId,
      runningCaptureCount: requireInteger(value, 'runningCaptureCount', path),
    );
  }

  final EnvironmentRecord environment;
  final String routeId;
  final String accountId;
  final int runningCaptureCount;
}

final class CaptureClientAdapter {
  const CaptureClientAdapter({
    required this.id,
    required this.revision,
    required this.version,
    required this.catalogRevision,
    required this.source,
    required this.installShape,
    required this.launchRecipe,
  });

  factory CaptureClientAdapter.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'version',
        'catalogRevision',
        'source',
        'installShape',
        'launchRecipe',
      },
    );
    final version = requireString(value, 'version', path);
    final source = requireString(value, 'source', path);
    final installShape = requireString(value, 'installShape', path);
    final launchRecipe = requireString(value, 'launchRecipe', path);
    if (!_validDisplayLabel(version, maximumBytes: 128) ||
        source != 'prelaunch_digest_catalog' ||
        !const {
          'native_single_binary',
          'npm_wrapper_native_child',
        }.contains(installShape) ||
        !const {
          'generic_http_proxy',
          'node_env_proxy',
          'codex_responses_http',
        }.contains(launchRecipe)) {
      throw ControlContractException('$path client adapter is invalid');
    }
    return CaptureClientAdapter(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      version: version,
      catalogRevision: requireInteger(
        value,
        'catalogRevision',
        path,
        minimum: 1,
      ),
      source: source,
      installShape: installShape,
      launchRecipe: launchRecipe,
    );
  }

  final String id;
  final int revision;
  final String version;
  final int catalogRevision;
  final String source;
  final String installShape;
  final String launchRecipe;
}

final class ManagedRunSummary {
  const ManagedRunSummary({
    required this.executableLabel,
    required this.cwd,
    required this.canonicalExecutablePath,
    required this.recognition,
    required this.expiresAt,
    this.localUserLabel,
    this.homeDirectory,
    this.operatingSystem,
    this.operatingSystemVersion,
    this.architecture,
    this.timeZone,
    this.runtimeUserId,
    this.runtimeUsername,
    this.loginSessionId,
    this.deviceName,
    this.machineId,
    this.machineRegistrationRevision,
    this.workspaceId,
    this.workspaceLabel,
    this.workspaceEvidence,
    this.workspaceDerivationRevision,
    this.clientAdapter,
    this.processId,
    this.firstObservedAt,
  });

  factory ManagedRunSummary.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'executableLabel',
        'cwd',
        'canonicalExecutablePath',
        'recognition',
        'expiresAt',
      },
      optional: const {
        'localUserLabel',
        'homeDirectory',
        'operatingSystem',
        'operatingSystemVersion',
        'architecture',
        'timeZone',
        'runtimeUserId',
        'runtimeUsername',
        'loginSessionId',
        'deviceName',
        'machineId',
        'machineRegistrationRevision',
        'workspaceId',
        'workspaceLabel',
        'workspaceEvidence',
        'workspaceDerivationRevision',
        'clientAdapter',
        'processId',
        'firstObservedAt',
      },
    );
    final executableLabel = requireString(value, 'executableLabel', path);
    final cwd = requireString(value, 'cwd', path);
    final canonicalExecutablePath = requireString(
      value,
      'canonicalExecutablePath',
      path,
    );
    final recognition = requireString(value, 'recognition', path);
    final localUserLabel = optionalString(value, 'localUserLabel', path);
    final homeDirectory = optionalString(value, 'homeDirectory', path);
    final operatingSystem = optionalString(value, 'operatingSystem', path);
    final operatingSystemVersion = optionalString(
      value,
      'operatingSystemVersion',
      path,
    );
    final architecture = optionalString(value, 'architecture', path);
    final timeZone = optionalString(value, 'timeZone', path);
    final runtimeUserId = optionalString(value, 'runtimeUserId', path);
    final runtimeUsername = optionalString(value, 'runtimeUsername', path);
    final loginSessionId = optionalString(value, 'loginSessionId', path);
    final deviceName = optionalString(value, 'deviceName', path);
    final machineId = optionalString(value, 'machineId', path);
    final machineRegistrationRevision = optionalInteger(
      value,
      'machineRegistrationRevision',
      path,
      minimum: 1,
    );
    final workspaceId = optionalString(value, 'workspaceId', path);
    final workspaceLabel = optionalString(value, 'workspaceLabel', path);
    final workspaceEvidence = optionalString(value, 'workspaceEvidence', path);
    final clientAdapter = value['clientAdapter'] == null
        ? null
        : CaptureClientAdapter.fromJson(
            value['clientAdapter'],
            '$path.clientAdapter',
          );
    final workspaceDerivationRevision = optionalInteger(
      value,
      'workspaceDerivationRevision',
      path,
      minimum: 1,
    );
    final workspaceEvidenceValues = <Object?>[
      machineId,
      machineRegistrationRevision,
      workspaceId,
      workspaceLabel,
      workspaceEvidence,
      workspaceDerivationRevision,
    ];
    final hasWorkspace = workspaceEvidenceValues.every((item) => item != null);
    final runtimeAttribution = <Object?>[
      runtimeUserId,
      runtimeUsername,
      loginSessionId,
      deviceName,
    ];
    final hasRuntimeAttribution = runtimeAttribution.every(
      (item) => item != null,
    );
    if (!_validDisplayLabel(executableLabel) ||
        !_validCleanAbsolutePath(cwd) ||
        !_validCleanAbsolutePath(canonicalExecutablePath) ||
        !const {
          'unknown',
          'unverified',
          'recognized',
          'verified',
        }.contains(recognition) ||
        ((recognition == 'verified') != (clientAdapter != null)) ||
        (localUserLabel != null &&
            !_validDisplayLabel(localUserLabel, maximumBytes: 128)) ||
        (homeDirectory != null && !_validCleanAbsolutePath(homeDirectory)) ||
        (operatingSystem != null &&
            !_validDisplayLabel(operatingSystem, maximumBytes: 64)) ||
        (operatingSystemVersion != null &&
            !_validDisplayLabel(operatingSystemVersion)) ||
        (architecture != null &&
            !_validDisplayLabel(architecture, maximumBytes: 64)) ||
        (timeZone != null &&
            !_validDisplayLabel(timeZone, maximumBytes: 128)) ||
        (runtimeAttribution.any((item) => item != null) !=
            hasRuntimeAttribution) ||
        (deviceName != null &&
            !_validDisplayLabel(deviceName, maximumBytes: 128)) ||
        (workspaceEvidenceValues.any((item) => item != null) != hasWorkspace) ||
        (hasWorkspace &&
            (!_validWorkspaceIdentity(machineId!) ||
                !_validWorkspaceIdentity(workspaceId!) ||
                !_validDisplayLabel(workspaceLabel!, maximumBytes: 120) ||
                !const {
                  'local_launcher',
                  'registered_companion',
                }.contains(workspaceEvidence)))) {
      throw ControlContractException('$path managed run evidence is invalid');
    }
    return ManagedRunSummary(
      executableLabel: executableLabel,
      cwd: cwd,
      canonicalExecutablePath: canonicalExecutablePath,
      recognition: recognition,
      expiresAt: requireTimestamp(value, 'expiresAt', path),
      localUserLabel: localUserLabel,
      homeDirectory: homeDirectory,
      operatingSystem: operatingSystem,
      operatingSystemVersion: operatingSystemVersion,
      architecture: architecture,
      timeZone: timeZone,
      runtimeUserId: runtimeUserId,
      runtimeUsername: runtimeUsername,
      loginSessionId: loginSessionId,
      deviceName: deviceName,
      machineId: machineId,
      machineRegistrationRevision: machineRegistrationRevision,
      workspaceId: workspaceId,
      workspaceLabel: workspaceLabel,
      workspaceEvidence: workspaceEvidence,
      workspaceDerivationRevision: workspaceDerivationRevision,
      clientAdapter: clientAdapter,
      processId: optionalInteger(value, 'processId', path, minimum: 1),
      firstObservedAt: optionalTimestamp(value, 'firstObservedAt', path),
    );
  }

  final String executableLabel;
  final String cwd;
  final String canonicalExecutablePath;
  final String recognition;
  final DateTime expiresAt;
  final String? localUserLabel;
  final String? homeDirectory;
  final String? operatingSystem;
  final String? operatingSystemVersion;
  final String? architecture;
  final String? timeZone;
  final String? runtimeUserId;
  final String? runtimeUsername;
  final String? loginSessionId;
  final String? deviceName;
  final String? machineId;
  final int? machineRegistrationRevision;
  final String? workspaceId;
  final String? workspaceLabel;
  final String? workspaceEvidence;
  final int? workspaceDerivationRevision;
  final CaptureClientAdapter? clientAdapter;
  final int? processId;
  final DateTime? firstObservedAt;

  bool get hasWorkspaceIdentity => machineId != null && workspaceId != null;
}

final class ManualCaptureSummary {
  const ManualCaptureSummary({
    required this.clientClass,
    required this.lifetime,
    required this.credentialRevision,
    this.expiresAt,
    this.lastObservedAt,
  });

  factory ManualCaptureSummary.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'clientClass', 'lifetime', 'credentialRevision'},
      optional: const {'expiresAt', 'lastObservedAt'},
    );
    final clientClass = requireString(value, 'clientClass', path);
    final lifetime = requireString(value, 'lifetime', path);
    final expiresAt = optionalTimestamp(value, 'expiresAt', path);
    if (!const {'cli', 'desktop_app', 'other'}.contains(clientClass) ||
        !const {'temporary', 'until_revoked'}.contains(lifetime) ||
        (lifetime == 'temporary') != (expiresAt != null)) {
      throw ControlContractException(
        '$path manual Capture evidence is invalid',
      );
    }
    return ManualCaptureSummary(
      clientClass: clientClass,
      lifetime: lifetime,
      credentialRevision: requireInteger(
        value,
        'credentialRevision',
        path,
        minimum: 1,
      ),
      expiresAt: expiresAt,
      lastObservedAt: optionalTimestamp(value, 'lastObservedAt', path),
    );
  }

  final String clientClass;
  final String lifetime;
  final int credentialRevision;
  final DateTime? expiresAt;
  final DateTime? lastObservedAt;
}

final class CaptureActivitySummary {
  const CaptureActivitySummary({
    required this.requests,
    required this.changed,
    required this.blocked,
    required this.failed,
    this.approvalsWaiting = 0,
    this.latestPreview,
  });

  factory CaptureActivitySummary.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'requests', 'changed', 'blocked', 'failed'},
      optional: const {'approvalsWaiting', 'latestPreview'},
    );
    return CaptureActivitySummary(
      requests: requireInteger(value, 'requests', path),
      changed: requireInteger(value, 'changed', path),
      blocked: requireInteger(value, 'blocked', path),
      failed: requireInteger(value, 'failed', path),
      approvalsWaiting: value.containsKey('approvalsWaiting')
          ? requireInteger(value, 'approvalsWaiting', path)
          : 0,
      latestPreview: optionalString(value, 'latestPreview', path),
    );
  }

  final int requests;
  final int changed;
  final int blocked;
  final int failed;
  final int approvalsWaiting;
  final String? latestPreview;
}

final class CaptureRecord {
  const CaptureRecord({
    required this.key,
    required this.id,
    required this.kind,
    required this.displayName,
    required this.state,
    required this.observation,
    required this.createdAt,
    required this.updatedAt,
    DateTime? activityAt,
    this.managedRun,
    this.manualCapture,
    this.transport,
    this.environment,
    this.summary,
  }) : _activityAt = activityAt;

  factory CaptureRecord.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'key',
        'id',
        'kind',
        'displayName',
        'state',
        'observation',
        'createdAt',
        'updatedAt',
      },
      optional: const {
        'managedRun',
        'manualCapture',
        'transport',
        'activityAt',
        'environment',
        'summary',
      },
    );
    final kind = requireString(value, 'kind', path);
    final id = _requireResourceId(value, 'id', path);
    final key = requireString(value, 'key', path);
    final state = requireString(value, 'state', path);
    final observation = requireString(value, 'observation', path);
    final managed = value['managedRun'];
    final manual = value['manualCapture'];
    final transport = optionalString(value, 'transport', path);
    if ((kind == 'managed_run') != (managed != null) ||
        (transport != null &&
            (transport != 'acp_stdio' || kind != 'managed_run')) ||
        (kind == 'manual_capture') != (manual != null) ||
        key != '$kind:$id' ||
        !_validDisplayLabel(requireString(value, 'displayName', path)) ||
        !const {'waiting_for_traffic', 'observed'}.contains(observation) ||
        (kind == 'managed_run' &&
            !const {
              'created',
              'attached',
              'finished',
              'revoked',
              'expired',
            }.contains(state)) ||
        (kind == 'manual_capture' &&
            !const {'active', 'revoked', 'expired'}.contains(state))) {
      throw ControlContractException(
        '$path capture kind evidence is inconsistent',
      );
    }
    final managedSummary = managed == null
        ? null
        : ManagedRunSummary.fromJson(managed, '$path.managedRun');
    final manualSummary = manual == null
        ? null
        : ManualCaptureSummary.fromJson(manual, '$path.manualCapture');
    CaptureEnvironmentRef? environment;
    if (value['environment'] != null) {
      try {
        environment = CaptureEnvironmentRef.fromJson(
          value['environment'],
          '$path.environment',
        );
      } on ControlContractException {
        // The routing set is an annotation the Runtime adds on a best-effort
        // basis; one this build cannot read never hides the Capture itself.
      }
    }
    CaptureActivitySummary? summary;
    if (value['summary'] != null) {
      try {
        summary = CaptureActivitySummary.fromJson(
          value['summary'],
          '$path.summary',
        );
      } on ControlContractException {
        // Best-effort list counts never hide the Capture itself.
      }
    }
    final createdAt = requireTimestamp(value, 'createdAt', path);
    final updatedAt = requireTimestamp(value, 'updatedAt', path);
    final activityAt = optionalTimestamp(value, 'activityAt', path);
    if (updatedAt.isBefore(createdAt) ||
        (activityAt?.isBefore(createdAt) ?? false) ||
        (kind == 'managed_run' &&
            ((state == 'created' && managedSummary?.processId != null) ||
                (state == 'attached' && managedSummary?.processId == null))) ||
        (observation == 'observed') !=
            (kind == 'managed_run'
                ? managedSummary?.firstObservedAt != null
                : manualSummary?.lastObservedAt != null)) {
      throw ControlContractException('$path capture evidence is inconsistent');
    }
    return CaptureRecord(
      key: key,
      id: id,
      kind: kind,
      displayName: requireString(value, 'displayName', path),
      state: state,
      observation: observation,
      createdAt: createdAt,
      updatedAt: updatedAt,
      activityAt: activityAt,
      managedRun: managedSummary,
      manualCapture: manualSummary,
      transport: transport,
      environment: environment,
      summary: summary,
    );
  }

  final String key;
  final String id;
  final String kind;
  final String displayName;
  final String state;
  final String observation;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? _activityAt;
  final ManagedRunSummary? managedRun;
  final ManualCaptureSummary? manualCapture;
  final String? transport;

  /// The routing set this Capture currently uses. Only the Capture list
  /// carries it; null when there is no assignment or the Runtime could not
  /// read it for this page.
  final CaptureEnvironmentRef? environment;

  /// Compact request outcome counts annotated on list items so session rows
  /// can show attention cues without per-row reads.
  final CaptureActivitySummary? summary;

  bool get running => kind == 'managed_run'
      ? state == 'created' || state == 'attached'
      : state == 'active';
  bool get isManual => kind == 'manual_capture';
  bool get isACP => transport == 'acp_stdio';
  String? get captureRunId => kind == 'managed_run' ? id : null;

  /// A `vibermate run` launch that finished before its agent started. The
  /// launcher records the process ID only once the agent is running, and a
  /// launch it stops on a failed check finishes without one. ACP records are
  /// never counted: their own view explains them.
  bool get stoppedBeforeStart =>
      kind == 'managed_run' &&
      !isACP &&
      !running &&
      observation == 'waiting_for_traffic' &&
      managedRun?.processId == null;

  // Older Runtime/preview records have no projection. Never borrow a selected
  // native session's timeline: that session can span multiple Capture runs.
  DateTime get activityAt =>
      _activityAt ??
      manualCapture?.lastObservedAt ??
      managedRun?.firstObservedAt ??
      (running ? createdAt : updatedAt);
}

/// The Environment revision a Capture's current assignment points at, which
/// can be newer than the one it launched with.
final class CaptureEnvironmentRef {
  const CaptureEnvironmentRef({required this.id, required this.revision});

  factory CaptureEnvironmentRef.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'id', 'revision'});
    return CaptureEnvironmentRef(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
    );
  }

  final String id;
  final int revision;
}

final class CapturePage {
  const CapturePage({required this.items, required this.nextCursor});

  factory CapturePage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'items'},
      optional: const {'nextCursor'},
    );
    final items = requireList(value['items'], '$path.items').indexed
        .map(
          (entry) =>
              CaptureRecord.fromJson(entry.$2, '$path.items[${entry.$1}]'),
        )
        .toList(growable: false);
    if (items.map((item) => item.key).toSet().length != items.length) {
      throw ControlContractException('$path contains duplicate Capture keys');
    }
    final nextCursor = optionalString(value, 'nextCursor', path);
    if (nextCursor != null &&
        (nextCursor.length > 512 || RegExp(r'\s').hasMatch(nextCursor))) {
      throw ControlContractException('$path.nextCursor is invalid');
    }
    return CapturePage(items: List.unmodifiable(items), nextCursor: nextCursor);
  }

  final List<CaptureRecord> items;
  final String? nextCursor;
}

final class CaptureAssignment {
  const CaptureAssignment({
    required this.captureKey,
    required this.captureId,
    required this.captureKind,
    required this.environmentId,
    required this.environmentRevision,
    required this.environmentDigest,
    required this.launchEnvironmentRevision,
    required this.launchEnvironmentDigest,
    required this.revision,
    required this.source,
    required this.updatedAt,
  });

  factory CaptureAssignment.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'captureKey',
        'captureId',
        'captureKind',
        'environmentId',
        'environmentRevision',
        'environmentDigest',
        'launchEnvironmentRevision',
        'launchEnvironmentDigest',
        'revision',
        'source',
        'updatedAt',
      },
    );
    final captureId = _requireResourceId(value, 'captureId', path);
    final captureKind = requireString(value, 'captureKind', path);
    final captureKey = requireString(value, 'captureKey', path);
    final source = requireString(value, 'source', path);
    final environmentRevision = requireInteger(
      value,
      'environmentRevision',
      path,
      minimum: 1,
    );
    final environmentDigest = _requireDigest(value, 'environmentDigest', path);
    final launchEnvironmentRevision = requireInteger(
      value,
      'launchEnvironmentRevision',
      path,
      minimum: 1,
    );
    final launchEnvironmentDigest = _requireDigest(
      value,
      'launchEnvironmentDigest',
      path,
    );
    final revision = requireInteger(value, 'revision', path, minimum: 1);
    if (!const {'managed_run', 'manual_capture'}.contains(captureKind) ||
        captureKey != '$captureKind:$captureId' ||
        !const {
          'launch',
          'manual_create',
          'system_transparent',
        }.contains(source) ||
        environmentRevision < launchEnvironmentRevision ||
        (environmentRevision == launchEnvironmentRevision &&
            environmentDigest != launchEnvironmentDigest)) {
      throw ControlContractException('$path assignment authority is invalid');
    }
    return CaptureAssignment(
      captureKey: captureKey,
      captureId: captureId,
      captureKind: captureKind,
      environmentId: _requireResourceId(value, 'environmentId', path),
      environmentRevision: environmentRevision,
      environmentDigest: environmentDigest,
      launchEnvironmentRevision: launchEnvironmentRevision,
      launchEnvironmentDigest: launchEnvironmentDigest,
      revision: revision,
      source: source,
      updatedAt: requireTimestamp(value, 'updatedAt', path),
    );
  }

  final String captureKey;
  final String captureId;
  final String captureKind;
  final String environmentId;
  final int environmentRevision;
  final String environmentDigest;
  final int launchEnvironmentRevision;
  final String launchEnvironmentDigest;
  final int revision;
  final String source;
  final DateTime updatedAt;
}

final class FrozenEnvironmentRef {
  const FrozenEnvironmentRef({
    required this.id,
    required this.revision,
    required this.digest,
    required this.clientEndpointId,
    required this.clientEndpointRevision,
    required this.protocolPlanId,
    required this.protocolPlanRevision,
    required this.routeId,
    required this.routeRevision,
    required this.accountId,
    required this.accountRevision,
    required this.credentialEpoch,
  });

  factory FrozenEnvironmentRef.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'digest',
        'clientEndpointId',
        'clientEndpointRevision',
        'protocolPlanId',
        'protocolPlanRevision',
      },
      optional: const {
        'routeId',
        'routeRevision',
        'accountId',
        'accountRevision',
        'credentialEpoch',
      },
    );
    final routeId = optionalString(value, 'routeId', path);
    final routeRevision = optionalInteger(
      value,
      'routeRevision',
      path,
      minimum: 1,
    );
    final accountId = optionalString(value, 'accountId', path);
    final accountRevision = optionalInteger(
      value,
      'accountRevision',
      path,
      minimum: 1,
    );
    final credentialEpoch = optionalInteger(
      value,
      'credentialEpoch',
      path,
      minimum: 1,
    );
    if ((routeId == null) != (routeRevision == null)) {
      throw ControlContractException('$path Route evidence is incomplete');
    }
    if ((accountId == null) != (accountRevision == null) ||
        (accountId == null) != (credentialEpoch == null) ||
        accountId != null && routeId == null) {
      throw ControlContractException('$path account evidence is incomplete');
    }
    return FrozenEnvironmentRef(
      id: requireString(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      digest: requireString(value, 'digest', path),
      clientEndpointId: requireString(value, 'clientEndpointId', path),
      clientEndpointRevision: requireInteger(
        value,
        'clientEndpointRevision',
        path,
        minimum: 1,
      ),
      protocolPlanId: requireString(value, 'protocolPlanId', path),
      protocolPlanRevision: requireInteger(
        value,
        'protocolPlanRevision',
        path,
        minimum: 1,
      ),
      routeId: routeId,
      routeRevision: routeRevision,
      accountId: accountId,
      accountRevision: accountRevision,
      credentialEpoch: credentialEpoch,
    );
  }

  final String id;
  final int revision;
  final String digest;
  final String clientEndpointId;
  final int clientEndpointRevision;
  final String protocolPlanId;
  final int protocolPlanRevision;
  final String? routeId;
  final int? routeRevision;
  final String? accountId;
  final int? accountRevision;
  final int? credentialEpoch;
}

final class ActivitySourceRef {
  const ActivitySourceRef({
    required this.kind,
    required this.displayName,
    required this.recognition,
  });

  factory ActivitySourceRef.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'kind', 'displayName', 'recognition'},
    );
    final kind = requireString(value, 'kind', path);
    final recognition = requireString(value, 'recognition', path);
    if (!const {'capture_run', 'manual_proxy', 'system_proxy'}.contains(kind) ||
        !const {'verified', 'configured', 'unknown'}.contains(recognition)) {
      throw ControlContractException('$path source evidence is unsupported');
    }
    return ActivitySourceRef(
      kind: kind,
      displayName: requireString(value, 'displayName', path),
      recognition: recognition,
    );
  }

  final String kind;
  final String displayName;
  final String recognition;
}

final class ActivityParentRefs {
  const ActivityParentRefs({
    required this.exchangeId,
    required this.captureRunId,
    required this.manualCaptureId,
    required this.connectionId,
  });

  factory ActivityParentRefs.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'exchangeId'},
      optional: const {'captureRunId', 'manualCaptureId', 'connectionId'},
    );
    final captureRunId = optionalString(value, 'captureRunId', path);
    final manualCaptureId = optionalString(value, 'manualCaptureId', path);
    if (captureRunId != null && manualCaptureId != null) {
      throw ControlContractException('$path capture parent is ambiguous');
    }
    return ActivityParentRefs(
      exchangeId: requireString(value, 'exchangeId', path),
      captureRunId: captureRunId,
      manualCaptureId: manualCaptureId,
      connectionId: optionalString(value, 'connectionId', path),
    );
  }

  final String exchangeId;
  final String? captureRunId;
  final String? manualCaptureId;
  final String? connectionId;
}

final class ActivityRequestPreview {
  const ActivityRequestPreview({
    required this.kind,
    required this.text,
    required this.truncated,
  });

  factory ActivityRequestPreview.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'kind', 'text', 'truncated'});
    final kind = requireString(value, 'kind', path);
    final text = requireString(value, 'text', path);
    if (!const {'text', 'refusal', 'tool_call', 'tool_result'}.contains(kind) ||
        text.trim() != text ||
        text.runes.length > 180 ||
        _containsControlCharacter(text)) {
      throw ControlContractException('$path request preview is invalid');
    }
    return ActivityRequestPreview(
      kind: kind,
      text: text,
      truncated: requireBoolean(value, 'truncated', path),
    );
  }

  final String kind;
  final String text;
  final bool truncated;
}

final class EvidenceSearchRequest {
  const EvidenceSearchRequest({
    this.query = '',
    this.environmentId = '',
    this.accountId = '',
    this.model = '',
    this.tool = '',
    this.status = '',
    this.reason = '',
    this.from,
    this.until,
    this.cursor,
    this.limit = 50,
  });

  final String query;
  final String environmentId;
  final String accountId;
  final String model;
  final String tool;
  final String status;
  final String reason;
  final DateTime? from;
  final DateTime? until;
  final String? cursor;
  final int limit;

  bool get valid {
    bool text(String value) =>
        value.isEmpty ||
        (value.trim() == value &&
            utf8.encode(value).length <= 256 &&
            !_containsControlCharacter(value));
    final hasFilter =
        query.isNotEmpty ||
        environmentId.isNotEmpty ||
        accountId.isNotEmpty ||
        model.isNotEmpty ||
        tool.isNotEmpty ||
        status.isNotEmpty ||
        reason.isNotEmpty ||
        from != null;
    return hasFilter &&
        limit > 0 &&
        limit <= 200 &&
        text(query) &&
        (environmentId.isEmpty || _resourceIdPattern.hasMatch(environmentId)) &&
        (accountId.isEmpty || _resourceIdPattern.hasMatch(accountId)) &&
        text(model) &&
        text(tool) &&
        text(reason) &&
        const {
          '',
          'succeeded',
          'pending',
          'failed',
          'canceled',
        }.contains(status) &&
        ((from == null && until == null) ||
            (from != null &&
                until != null &&
                until!.toUtc().isAfter(from!.toUtc())));
  }

  EvidenceSearchRequest next(String nextCursor) => EvidenceSearchRequest(
    query: query,
    environmentId: environmentId,
    accountId: accountId,
    model: model,
    tool: tool,
    status: status,
    reason: reason,
    from: from,
    until: until,
    cursor: nextCursor,
    limit: limit,
  );
}

final class EvidenceSearchContext {
  const EvidenceSearchContext({
    required this.workspaceId,
    required this.workspaceLabel,
    required this.captureLabel,
    required this.requestedModel,
    required this.effectiveModel,
    required this.reportedModel,
    required this.toolNames,
    required this.contentAvailable,
  });

  factory EvidenceSearchContext.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'captureLabel', 'toolNames', 'contentAvailable'},
      optional: const {
        'workspaceId',
        'workspaceLabel',
        'requestedModel',
        'effectiveModel',
        'reportedModel',
      },
    );
    final workspaceId = optionalString(value, 'workspaceId', path) ?? '';
    final workspaceLabel = optionalString(value, 'workspaceLabel', path) ?? '';
    final captureLabel = requireString(value, 'captureLabel', path);
    final requestedModel = optionalString(value, 'requestedModel', path) ?? '';
    final effectiveModel = optionalString(value, 'effectiveModel', path) ?? '';
    final reportedModel = optionalString(value, 'reportedModel', path) ?? '';
    final toolNames = requireStringList(value, 'toolNames', path);
    final contentAvailable = requireBoolean(value, 'contentAvailable', path);
    if (!_validEvidenceSearchValue(workspaceId, 128) ||
        (workspaceLabel.isNotEmpty &&
            !_validDisplayLabel(workspaceLabel, maximumBytes: 120)) ||
        !_validDisplayLabel(captureLabel) ||
        !_validEvidenceSearchValue(requestedModel, 512) ||
        !_validEvidenceSearchValue(effectiveModel, 512) ||
        !_validEvidenceSearchValue(reportedModel, 512) ||
        toolNames.length > 256 ||
        toolNames.toSet().length != toolNames.length ||
        toolNames.any((name) => !_validCatalogText(name, maximumBytes: 256)) ||
        (!contentAvailable &&
            (requestedModel.isNotEmpty ||
                effectiveModel.isNotEmpty ||
                reportedModel.isNotEmpty ||
                toolNames.isNotEmpty))) {
      throw ControlContractException('$path search context is invalid');
    }
    return EvidenceSearchContext(
      workspaceId: workspaceId,
      workspaceLabel: workspaceLabel,
      captureLabel: captureLabel,
      requestedModel: requestedModel,
      effectiveModel: effectiveModel,
      reportedModel: reportedModel,
      toolNames: List.unmodifiable(toolNames),
      contentAvailable: contentAvailable,
    );
  }

  final String workspaceId;
  final String workspaceLabel;
  final String captureLabel;
  final String requestedModel;
  final String effectiveModel;
  final String reportedModel;
  final List<String> toolNames;
  final bool contentAvailable;
}

bool _validEvidenceSearchValue(String value, int maximumBytes) =>
    utf8.encode(value).length <= maximumBytes &&
    !value.contains('\uFEFF') &&
    !_containsControlCharacter(value);

final class EvidenceSearchHit {
  const EvidenceSearchHit({
    required this.activity,
    required this.context,
    required this.matches,
  });

  factory EvidenceSearchHit.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'activity', 'context', 'matches'},
    );
    final matches = requireStringList(value, 'matches', path);
    const supported = {
      'workspace',
      'capture',
      'conversation',
      'environment',
      'account',
      'model',
      'tool',
      'status',
      'error',
      'source',
      'exchange',
      'time',
    };
    if (matches.isEmpty ||
        matches.length > supported.length ||
        matches.toSet().length != matches.length ||
        !matches.every(supported.contains)) {
      throw ControlContractException('$path search matches are invalid');
    }
    return EvidenceSearchHit(
      activity: ActivityRecord.fromJson(value['activity'], '$path.activity'),
      context: EvidenceSearchContext.fromJson(
        value['context'],
        '$path.context',
      ),
      matches: List.unmodifiable(matches),
    );
  }

  final ActivityRecord activity;
  final EvidenceSearchContext context;
  final List<String> matches;
}

final class EvidenceSearchPage {
  const EvidenceSearchPage({required this.items, required this.nextCursor});

  factory EvidenceSearchPage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'items'},
      optional: const {'nextCursor'},
    );
    final items = requireList(value['items'], '$path.items');
    if (items.length > 200) {
      throw ControlContractException('$path has too many search results');
    }
    final nextCursor = optionalString(value, 'nextCursor', path);
    if (nextCursor != null &&
        (nextCursor.isEmpty ||
            nextCursor.length > 512 ||
            RegExp(r'\s').hasMatch(nextCursor))) {
      throw ControlContractException('$path next cursor is invalid');
    }
    return EvidenceSearchPage(
      items: items.indexed
          .map(
            (entry) => EvidenceSearchHit.fromJson(
              entry.$2,
              '$path.items[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      nextCursor: nextCursor,
    );
  }

  final List<EvidenceSearchHit> items;
  final String? nextCursor;
}

final class ActivityRecord {
  const ActivityRecord({
    required this.id,
    required this.occurredAt,
    required this.title,
    required this.status,
    required this.reasonCode,
    this.providerStatus = 0,
    required this.source,
    required this.conversation,
    required this.environment,
    required this.parentRefs,
    this.requestPreview,
    this.contentAvailable,
    this.scripts = const [],
  });

  factory ActivityRecord.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'occurredAt',
        'kind',
        'title',
        'status',
        'source',
        'conversation',
        'environment',
        'parentRefs',
      },
      optional: const {
        'reasonCode',
        'providerStatus',
        'requestPreview',
        'contentAvailable',
        'scripts',
      },
    );
    final id = requireString(value, 'id', path);
    final status = requireString(value, 'status', path);
    final parents = ActivityParentRefs.fromJson(
      value['parentRefs'],
      '$path.parentRefs',
    );
    if (requireString(value, 'kind', path) != 'exchange' ||
        !const {
          'pending',
          'succeeded',
          'failed',
          'canceled',
        }.contains(status) ||
        parents.exchangeId != id) {
      throw ControlContractException('$path Activity evidence is inconsistent');
    }
    ActivityRequestPreview? preview;
    if (value['requestPreview'] != null) {
      try {
        preview = ActivityRequestPreview.fromJson(
          value['requestPreview'],
          '$path.requestPreview',
        );
      } on ControlContractException {
        // Optional list text cannot invalidate the authoritative Activity.
        // Older runtimes can truncate a preview immediately after a space.
      }
    }
    return ActivityRecord(
      id: id,
      occurredAt: requireTimestamp(value, 'occurredAt', path),
      contentAvailable: value['contentAvailable'] == null
          ? null
          : requireBoolean(value, 'contentAvailable', path),
      title: requireString(value, 'title', path),
      status: status,
      reasonCode: optionalString(value, 'reasonCode', path),
      providerStatus: value['providerStatus'] == null
          ? 0
          : requireInteger(value, 'providerStatus', path),
      source: ActivitySourceRef.fromJson(value['source'], '$path.source'),
      conversation: ActivityConversationRef.fromJson(
        value['conversation'],
        '$path.conversation',
      ),
      environment: FrozenEnvironmentRef.fromJson(
        value['environment'],
        '$path.environment',
      ),
      parentRefs: parents,
      requestPreview: preview,
      scripts: ScriptOutcome.listFromJson(value['scripts'], '$path.scripts'),
    );
  }

  final List<ScriptOutcome> scripts;

  final String id;
  final DateTime occurredAt;
  final String title;
  final String status;
  final String? reasonCode;
  final int providerStatus;
  final ActivitySourceRef source;
  final ActivityConversationRef conversation;
  final FrozenEnvironmentRef environment;
  final ActivityParentRefs parentRefs;
  final ActivityRequestPreview? requestPreview;
  final bool? contentAvailable;

  String get sourceName => source.displayName;
  String get environmentId => environment.id;
  String? get routeId => environment.routeId;
  String? get accountId => environment.accountId;
  String? get captureRunId => parentRefs.captureRunId;
  String? get manualCaptureId => parentRefs.manualCaptureId;
}

final class ActivityConversationRef {
  const ActivityConversationRef({
    required this.id,
    required this.displayName,
    required this.kind,
    required this.evidence,
    required this.actor,
    this.clientIdentity,
  });

  factory ActivityConversationRef.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'id', 'kind', 'evidence'},
      optional: const {'displayName', 'actor', 'clientIdentity'},
    );
    final id = requireString(value, 'id', path);
    final kind = requireString(value, 'kind', path);
    final evidence = requireString(value, 'evidence', path);
    final displayName = optionalString(value, 'displayName', path);
    final actor = optionalString(value, 'actor', path);
    final clientIdentity = value['clientIdentity'] == null
        ? null
        : AgentClientIdentity.fromJson(
            value['clientIdentity'],
            '$path.clientIdentity',
          );
    if (!_conversationProjectionPattern.hasMatch(id) ||
        !const {
          'pending_exchange',
          'main',
          'agent',
          'isolated_subagent',
          'isolated_exchange',
        }.contains(kind) ||
        !const {
          'pending',
          'capture_run',
          'explicit_session',
          'explicit_actor',
          'client_asserted_subagent',
          'ambiguous_actor',
          'undecoded_exchange',
          'exchange_boundary',
        }.contains(evidence) ||
        (kind == 'agent' && (actor == null || actor.isEmpty)) ||
        (kind != 'agent' && actor != null) ||
        (clientIdentity != null &&
            (actor ?? '') != (clientIdentity.actorId ?? ''))) {
      throw ControlContractException('$path Conversation evidence is invalid');
    }
    return ActivityConversationRef(
      id: id,
      displayName: displayName,
      kind: kind,
      evidence: evidence,
      actor: actor,
      clientIdentity: clientIdentity,
    );
  }

  final String id;
  final String? displayName;
  final String kind;
  final String evidence;
  final String? actor;
  final AgentClientIdentity? clientIdentity;
}

/// One opaque, client-owned identity value. The name remains namespaced so
/// Claude and Codex can retain their native identifiers without pretending
/// their protocols share a wire schema.
final class AgentClientEvidenceValue {
  const AgentClientEvidenceValue({required this.name, required this.value});

  factory AgentClientEvidenceValue.fromJson(Object? json, String path) {
    final object = requireObject(json, path);
    requireFields(object, path, required: const {'name', 'value'});
    final name = requireString(object, 'name', path);
    final value = requireString(object, 'value', path);
    if (!_clientEvidenceNamePattern.hasMatch(name) ||
        !_validClientIdentityText(value)) {
      throw ControlContractException('$path client evidence is invalid');
    }
    return AgentClientEvidenceValue(name: name, value: value);
  }

  final String name;
  final String value;
}

final class AgentClientIdentity {
  const AgentClientIdentity({
    required this.client,
    required this.sessionId,
    required this.sessionResumable,
    required this.actorId,
    required this.actorLabel,
    required this.actorType,
    required this.actorIsSubagent,
    required this.providerResponseId,
    required this.providerMessageId,
    required this.source,
    required this.confidence,
    required this.observedAt,
    required this.protocolIds,
    required this.attributes,
  });

  factory AgentClientIdentity.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'client',
        'sessionId',
        'sessionResumable',
        'actorIsSubagent',
        'source',
        'confidence',
        'observedAt',
      },
      optional: const {
        'actorId',
        'actorLabel',
        'actorType',
        'providerResponseId',
        'providerMessageId',
        'protocolIds',
        'attributes',
      },
    );
    final client = requireString(value, 'client', path);
    final sessionId = requireString(value, 'sessionId', path);
    final actorId = optionalString(value, 'actorId', path);
    final actorLabel = optionalString(value, 'actorLabel', path);
    final actorType = optionalString(value, 'actorType', path);
    final actorIsSubagent = requireBoolean(value, 'actorIsSubagent', path);
    final providerResponseId = optionalString(
      value,
      'providerResponseId',
      path,
    );
    final providerMessageId = optionalString(value, 'providerMessageId', path);
    final source = requireString(value, 'source', path);
    final confidence = requireString(value, 'confidence', path);
    final protocolIds = _agentClientEvidenceValues(
      value['protocolIds'],
      '$path.protocolIds',
      singleValueNames: false,
    );
    final attributes = _agentClientEvidenceValues(
      value['attributes'],
      '$path.attributes',
      singleValueNames: true,
    );
    final identityValues = <String?>[
      sessionId,
      actorId,
      actorLabel,
      actorType,
      providerResponseId,
      providerMessageId,
    ];
    if (!const {'claude', 'codex'}.contains(client) ||
        !identityValues.whereType<String>().every(_validClientIdentityText) ||
        !const {
          'client_local_state',
          'client_protocol_evidence',
        }.contains(source) ||
        (source == 'client_local_state' && providerResponseId == null) ||
        confidence != 'exact' ||
        (actorId == null &&
            (actorLabel != null || actorType != null || actorIsSubagent))) {
      throw ControlContractException('$path Agent client identity is invalid');
    }
    return AgentClientIdentity(
      client: client,
      sessionId: sessionId,
      sessionResumable: requireBoolean(value, 'sessionResumable', path),
      actorId: actorId,
      actorLabel: actorLabel,
      actorType: actorType,
      actorIsSubagent: actorIsSubagent,
      providerResponseId: providerResponseId,
      providerMessageId: providerMessageId,
      source: source,
      confidence: confidence,
      observedAt: requireTimestamp(value, 'observedAt', path),
      protocolIds: protocolIds,
      attributes: attributes,
    );
  }

  final String client;
  final String sessionId;
  final bool sessionResumable;
  final String? actorId;
  final String? actorLabel;
  final String? actorType;
  final bool actorIsSubagent;
  final String? providerResponseId;
  final String? providerMessageId;
  final String source;
  final String confidence;
  final DateTime observedAt;
  final List<AgentClientEvidenceValue> protocolIds;
  final List<AgentClientEvidenceValue> attributes;

  Iterable<String> get searchableValues sync* {
    yield client;
    yield sessionId;
    if (actorId case final value?) yield value;
    if (actorLabel case final value?) yield value;
    if (actorType case final value?) yield value;
    if (providerResponseId case final value?) yield value;
    if (providerMessageId case final value?) yield value;
    for (final evidence in protocolIds) {
      yield evidence.name;
      yield evidence.value;
    }
    for (final evidence in attributes) {
      yield evidence.name;
      yield evidence.value;
    }
  }
}

List<AgentClientEvidenceValue> _agentClientEvidenceValues(
  Object? json,
  String path, {
  required bool singleValueNames,
  int maximumValues = 8192,
  bool requiredValue = false,
}) {
  if (json == null) {
    if (requiredValue) {
      throw ControlContractException('$path must be an array');
    }
    return const [];
  }
  final raw = requireList(json, path);
  if (raw.length > maximumValues) {
    throw ControlContractException('$path contains too many values');
  }
  final values = raw.indexed
      .map(
        (entry) =>
            AgentClientEvidenceValue.fromJson(entry.$2, '$path[${entry.$1}]'),
      )
      .toList(growable: false);
  final pairs = <String>{};
  final names = <String>{};
  AgentClientEvidenceValue? previous;
  for (final value in values) {
    final pair = '${value.name}\u0000${value.value}';
    final ordered =
        previous == null ||
        value.name.compareTo(previous.name) > 0 ||
        value.name == previous.name &&
            value.value.compareTo(previous.value) >= 0;
    if (!ordered ||
        !pairs.add(pair) ||
        (singleValueNames && !names.add(value.name))) {
      throw ControlContractException('$path is not canonical');
    }
    previous = value;
  }
  return List.unmodifiable(values);
}

final class ActivitySummaryScope {
  const ActivitySummaryScope({
    this.captureRunId = '',
    this.manualCaptureId = '',
    this.conversationId = '',
    this.client = '',
    this.sessionId = '',
  });

  factory ActivitySummaryScope.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {},
      optional: const {
        'captureRunId',
        'manualCaptureId',
        'conversationId',
        'client',
        'sessionId',
      },
    );
    String field(String key) =>
        value.containsKey(key) ? requireString(value, key, path) : '';
    final result = ActivitySummaryScope(
      captureRunId: field('captureRunId'),
      manualCaptureId: field('manualCaptureId'),
      conversationId: field('conversationId'),
      client: field('client'),
      sessionId: field('sessionId'),
    );
    result.toQueryParameters();
    return result;
  }

  final String captureRunId, manualCaptureId, conversationId, client, sessionId;

  Map<String, String> toQueryParameters() {
    final launch = captureRunId.isNotEmpty || manualCaptureId.isNotEmpty;
    final session = client.isNotEmpty || sessionId.isNotEmpty;
    if (launch == session ||
        (captureRunId.isNotEmpty && manualCaptureId.isNotEmpty) ||
        (session && conversationId.isNotEmpty) ||
        (client.isEmpty != sessionId.isEmpty)) {
      throw const ControlContractException('summary scope is ambiguous');
    }
    for (final id in [captureRunId, manualCaptureId]) {
      if (id.isNotEmpty && !RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(id)) {
        throw const ControlContractException('summary capture is invalid');
      }
    }
    for (final id in [client, sessionId, conversationId]) {
      if (utf8.encode(id).length > 512 ||
          id.trim() != id ||
          _containsControlCharacter(id)) {
        throw const ControlContractException('summary session is invalid');
      }
    }
    return {
      if (captureRunId.isNotEmpty) 'captureRunId': captureRunId,
      if (manualCaptureId.isNotEmpty) 'manualCaptureId': manualCaptureId,
      if (conversationId.isNotEmpty) 'conversationId': conversationId,
      if (client.isNotEmpty) 'client': client,
      if (sessionId.isNotEmpty) 'sessionId': sessionId,
    };
  }

  Map<String, String> get usageFilters => {
    if (captureRunId.isNotEmpty) 'capture': captureRunId,
    if (manualCaptureId.isNotEmpty) 'manualCapture': manualCaptureId,
    if (client.isNotEmpty) 'client': client,
    if (sessionId.isNotEmpty) 'session': sessionId,
  };

  @override
  bool operator ==(Object other) =>
      other is ActivitySummaryScope &&
      captureRunId == other.captureRunId &&
      manualCaptureId == other.manualCaptureId &&
      conversationId == other.conversationId &&
      client == other.client &&
      sessionId == other.sessionId;
  @override
  int get hashCode => Object.hash(
    captureRunId,
    manualCaptureId,
    conversationId,
    client,
    sessionId,
  );
}

/// Retained authentication observations, separate from retained request counts.
/// Either timestamp may be unknown in a released archive.
final class CaptureObservationSummary {
  const CaptureObservationSummary({
    required this.captureKind,
    required this.captureId,
    required this.archiveEpoch,
    required this.captureGeneration,
    required this.credentialRevision,
    required this.firstObservedAt,
    required this.lastObservedAt,
  });
  factory CaptureObservationSummary.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'captureKind',
        'captureId',
        'archiveEpoch',
        'captureGeneration',
        'credentialRevision',
        'firstObservedAt',
        'lastObservedAt',
      },
    );
    final result = CaptureObservationSummary(
      captureKind: requireString(value, 'captureKind', path),
      captureId: requireString(value, 'captureId', path),
      archiveEpoch: requireInteger(value, 'archiveEpoch', path, minimum: 1),
      captureGeneration: requireInteger(
        value,
        'captureGeneration',
        path,
        minimum: 1,
      ),
      credentialRevision: requireInteger(value, 'credentialRevision', path),
      firstObservedAt: optionalTimestamp(value, 'firstObservedAt', path),
      lastObservedAt: optionalTimestamp(value, 'lastObservedAt', path),
    );
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(result.captureId) ||
        !const {'managed_run', 'manual_capture'}.contains(result.captureKind) ||
        (result.captureKind == 'managed_run'
            ? result.credentialRevision != 0
            : result.credentialRevision < 1) ||
        (result.firstObservedAt != null &&
            result.lastObservedAt != null &&
            result.firstObservedAt!.isAfter(result.lastObservedAt!))) {
      throw ControlContractException(
        '$path Capture observation is inconsistent',
      );
    }
    return result;
  }
  final String captureKind, captureId;
  final int archiveEpoch, captureGeneration, credentialRevision;
  final DateTime? firstObservedAt, lastObservedAt;
  bool matches(ActivitySummaryScope scope) =>
      scope.client.isEmpty &&
      scope.sessionId.isEmpty &&
      (captureKind == 'managed_run'
          ? scope.captureRunId == captureId && scope.manualCaptureId.isEmpty
          : scope.manualCaptureId == captureId && scope.captureRunId.isEmpty);
}

final class ExchangeSummary {
  const ExchangeSummary({
    required this.scope,
    required this.generatedAt,
    required this.requests,
    required this.succeeded,
    required this.failed,
    this.blocked,
    this.changed,
    required this.canceled,
    required this.pending,
    required this.firstObservedAt,
    required this.lastObservedAt,
    required this.failures,
    required this.otherFailures,
    this.contentBodiesAvailable,
    this.captureObservation,
  });

  factory ExchangeSummary.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'scope',
        'generatedAt',
        'requests',
        'succeeded',
        'failed',
        'canceled',
        'pending',
        'firstObservedAt',
        'lastObservedAt',
        'failures',
        'otherFailures',
      },
      optional: const {
        'blocked',
        'changed',
        'contentBodiesAvailable',
        'captureObservation',
      },
    );
    final failures = <String, int>{};
    final raw = requireList(value['failures'], '$path.failures');
    if (raw.length > 10) {
      throw ControlContractException('$path failures exceed bound');
    }
    for (final item in raw) {
      final failure = requireObject(item, '$path.failures');
      requireFields(failure, path, required: const {'reasonCode', 'count'});
      final reason = requireStringValue(failure, 'reasonCode', path);
      if (utf8.encode(reason).length > 512 ||
          _containsControlCharacter(reason) ||
          failures.containsKey(reason)) {
        throw ControlContractException('$path failure reason is invalid');
      }
      failures[reason] = requireInteger(failure, 'count', path, minimum: 1);
    }
    final bodies = value['contentBodiesAvailable'];
    if (bodies != null && bodies is! bool) {
      throw ControlContractException(
        '$path.contentBodiesAvailable must be a boolean',
      );
    }
    final result = ExchangeSummary(
      scope: ActivitySummaryScope.fromJson(value['scope'], '$path.scope'),
      generatedAt: requireTimestamp(value, 'generatedAt', path),
      requests: requireInteger(value, 'requests', path),
      succeeded: requireInteger(value, 'succeeded', path),
      failed: requireInteger(value, 'failed', path),
      blocked: value.containsKey('blocked')
          ? requireInteger(value, 'blocked', path)
          : null,
      changed: value.containsKey('changed')
          ? requireInteger(value, 'changed', path)
          : null,
      canceled: requireInteger(value, 'canceled', path),
      pending: requireInteger(value, 'pending', path),
      firstObservedAt: optionalTimestamp(value, 'firstObservedAt', path),
      lastObservedAt: optionalTimestamp(value, 'lastObservedAt', path),
      failures: Map.unmodifiable(failures),
      otherFailures: requireInteger(value, 'otherFailures', path),
      contentBodiesAvailable: bodies as bool?,
      captureObservation: value.containsKey('captureObservation')
          ? CaptureObservationSummary.fromJson(
              value['captureObservation'],
              '$path.captureObservation',
            )
          : null,
    );
    if (result.captureObservation != null &&
            !result.captureObservation!.matches(result.scope) ||
        result.requests !=
            result.succeeded +
                result.failed +
                result.canceled +
                result.pending ||
        result.failed !=
            failures.values.fold<int>(result.otherFailures, (a, b) => a + b) ||
        (result.firstObservedAt == null) != (result.requests == 0) ||
        (result.lastObservedAt == null) != (result.requests == 0) ||
        (result.firstObservedAt != null &&
            result.firstObservedAt!.isAfter(result.lastObservedAt!))) {
      throw ControlContractException('$path summary is inconsistent');
    }
    return result;
  }

  final ActivitySummaryScope scope;
  final DateTime generatedAt;
  final int requests, succeeded, failed, canceled, pending, otherFailures;
  final int? blocked, changed;
  final DateTime? firstObservedAt, lastObservedAt;
  final Map<String, int> failures;

  int get blockedCount => blocked ?? failures['message_transform_blocked'] ?? 0;
  int get failedExcludingBlocked => (failed - blockedCount).clamp(0, failed);
  int get changedCount => changed ?? 0;
  bool get hasScriptCounts => blocked != null || changed != null;

  /// Launch scopes may report whether any non-expired full body remains.
  final bool? contentBodiesAvailable;
  final CaptureObservationSummary? captureObservation;
}

final class ActivityPage {
  const ActivityPage({required this.items, required this.nextCursor});

  factory ActivityPage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'items'},
      optional: const {'nextCursor'},
    );
    final rawItems = requireList(value['items'], '$path.items');
    final nextCursor = optionalString(value, 'nextCursor', path);
    if (rawItems.length > 200 ||
        (nextCursor != null &&
            (nextCursor.length > 512 || RegExp(r'\s').hasMatch(nextCursor)))) {
      throw ControlContractException('$path page boundary is invalid');
    }
    return ActivityPage(
      items: rawItems.indexed
          .map(
            (entry) =>
                ActivityRecord.fromJson(entry.$2, '$path.items[${entry.$1}]'),
          )
          .toList(growable: false),
      nextCursor: nextCursor,
    );
  }

  final List<ActivityRecord> items;
  final String? nextCursor;
}

final class ConversationRecord {
  const ConversationRecord({
    required this.conversation,
    required this.firstObservedAt,
    required this.turnCount,
    required this.latest,
  });

  factory ConversationRecord.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'conversation',
        'firstObservedAt',
        'turnCount',
        'latest',
      },
      optional: const {},
    );
    final conversation = ActivityConversationRef.fromJson(
      value['conversation'],
      '$path.conversation',
    );
    final firstObservedAt = requireTimestamp(value, 'firstObservedAt', path);
    final latest = ActivityRecord.fromJson(value['latest'], '$path.latest');
    final turnCount = requireInteger(value, 'turnCount', path, minimum: 1);
    if (latest.conversation.id != conversation.id ||
        latest.occurredAt.isBefore(firstObservedAt)) {
      throw ControlContractException(
        '$path Conversation projection is inconsistent',
      );
    }
    return ConversationRecord(
      conversation: conversation,
      firstObservedAt: firstObservedAt,
      turnCount: turnCount,
      latest: latest,
    );
  }

  final ActivityConversationRef conversation;
  final DateTime firstObservedAt;
  final int turnCount;
  final ActivityRecord latest;
}

final class ConversationPage {
  const ConversationPage({required this.items, required this.nextCursor});

  factory ConversationPage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'items'},
      optional: const {'nextCursor'},
    );
    final rawItems = requireList(value['items'], '$path.items');
    final nextCursor = optionalString(value, 'nextCursor', path);
    if (rawItems.length > 200 ||
        (nextCursor != null &&
            (nextCursor.length > 512 || RegExp(r'\s').hasMatch(nextCursor)))) {
      throw ControlContractException('$path page boundary is invalid');
    }
    return ConversationPage(
      items: rawItems.indexed
          .map(
            (entry) => ConversationRecord.fromJson(
              entry.$2,
              '$path.items[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      nextCursor: nextCursor,
    );
  }

  final List<ConversationRecord> items;
  final String? nextCursor;
}

final class RawEvidenceRecovery {
  const RawEvidenceRecovery({
    required this.recoveredUncleanWriters,
    required this.purgedExpiredEnvelopes,
    required this.maximumPossibleLossMs,
  });

  factory RawEvidenceRecovery.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'recoveredUncleanWriters',
        'purgedExpiredEnvelopes',
        'maximumPossibleLossMs',
      },
    );
    final recovered = requireInteger(value, 'recoveredUncleanWriters', path);
    final maximumLoss = requireInteger(value, 'maximumPossibleLossMs', path);
    if (recovered == 0 && maximumLoss != 0) {
      throw ControlContractException('$path recovery boundary is invalid');
    }
    return RawEvidenceRecovery(
      recoveredUncleanWriters: recovered,
      purgedExpiredEnvelopes: requireInteger(
        value,
        'purgedExpiredEnvelopes',
        path,
      ),
      maximumPossibleLossMs: maximumLoss,
    );
  }

  final int recoveredUncleanWriters;
  final int purgedExpiredEnvelopes;
  final int maximumPossibleLossMs;
}

final class RawEvidenceWriter {
  const RawEvidenceWriter({
    required this.state,
    required this.admittedRecords,
    required this.durableWatermark,
    required this.queueRecords,
    required this.queueBytes,
    required this.lastFailure,
    required this.maximumUnflushedTimeMs,
  });

  factory RawEvidenceWriter.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'state',
        'admittedRecords',
        'durableWatermark',
        'queueRecords',
        'queueBytes',
        'maximumUnflushedTimeMs',
      },
      optional: const {'lastFailure'},
    );
    final state = requireString(value, 'state', path);
    final admitted = requireInteger(value, 'admittedRecords', path);
    final durable = requireInteger(value, 'durableWatermark', path);
    final queued = requireInteger(value, 'queueRecords', path);
    final queueBytes = requireInteger(value, 'queueBytes', path);
    final maximumUnflushed = requireInteger(
      value,
      'maximumUnflushedTimeMs',
      path,
    );
    final failure = optionalString(value, 'lastFailure', path);
    if (!const {'active', 'degraded', 'unavailable'}.contains(state) ||
        durable > admitted ||
        queued < 0 ||
        queueBytes < 0 ||
        maximumUnflushed < 0 ||
        (state == 'degraded') != (failure != null)) {
      throw ControlContractException('$path writer boundary is invalid');
    }
    return RawEvidenceWriter(
      state: state,
      admittedRecords: admitted,
      durableWatermark: durable,
      queueRecords: queued,
      queueBytes: queueBytes,
      lastFailure: failure,
      maximumUnflushedTimeMs: maximumUnflushed,
    );
  }

  final String state;
  final int admittedRecords;
  final int durableWatermark;
  final int queueRecords;
  final int queueBytes;
  final String? lastFailure;
  final int maximumUnflushedTimeMs;

  bool get degraded => state == 'degraded';
}

final class RawEvidenceEnvelope {
  const RawEvidenceEnvelope({
    required this.envelopeId,
    required this.layer,
    required this.scopeKind,
    required this.exchangeId,
    required this.observedAt,
    required this.expiresAt,
    required this.headerCount,
    required this.trailerCount,
    required this.bodyBytes,
    required this.digestScope,
    required this.payloadState,
    required this.redactedCredentialFields,
    required this.revealAvailable,
    this.scopeId,
    this.connectionId,
    this.attemptId,
    this.environmentId,
    this.environmentRevision,
    this.environmentDigest,
    this.clientEndpointId,
    this.clientEndpointRevision,
    this.upstreamEndpointId,
    this.upstreamEndpointRevision,
    this.protocolPlanId,
    this.protocolPlanRevision,
    this.routeId,
    this.routeRevision,
    this.accountId,
    this.accountRevision,
    this.credentialEpoch,
    this.method,
    this.statusCode,
    this.scheme,
    this.authority,
    this.path,
    this.rawQuery,
    this.contentType,
    this.contentEncoding,
    this.representation,
    this.canonicalization,
    this.bodySha256,
    this.payloadReason,
  });

  factory RawEvidenceEnvelope.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'envelopeId',
        'layer',
        'scopeKind',
        'exchangeId',
        'observedAt',
        'expiresAt',
        'headerCount',
        'trailerCount',
        'bodyBytes',
        'digestScope',
        'payloadState',
        'redactedCredentialFields',
        'revealAvailable',
      },
      optional: const {
        'scopeId',
        'connectionId',
        'attemptId',
        'environmentId',
        'environmentRevision',
        'environmentDigest',
        'clientEndpointId',
        'clientEndpointRevision',
        'upstreamEndpointId',
        'upstreamEndpointRevision',
        'protocolPlanId',
        'protocolPlanRevision',
        'routeId',
        'routeRevision',
        'accountId',
        'accountRevision',
        'credentialEpoch',
        'method',
        'statusCode',
        'scheme',
        'authority',
        'path',
        'rawQuery',
        'contentType',
        'contentEncoding',
        'representation',
        'canonicalization',
        'bodySha256',
        'payloadReason',
      },
    );
    final envelopeId = requireString(value, 'envelopeId', path);
    final layer = requireString(value, 'layer', path);
    final scopeKind = requireString(value, 'scopeKind', path);
    final exchangeId = requireString(value, 'exchangeId', path);
    final scopeId = optionalString(value, 'scopeId', path);
    final observedAt = requireTimestamp(value, 'observedAt', path);
    final expiresAt = requireTimestamp(value, 'expiresAt', path);
    final statusCode = optionalInteger(value, 'statusCode', path, minimum: 100);
    final digestScope = requireString(value, 'digestScope', path);
    final payloadState = requireString(value, 'payloadState', path);
    final bodySha256 = optionalString(value, 'bodySha256', path);
    final payloadReason = optionalString(value, 'payloadReason', path);
    final revealAvailable = requireBoolean(value, 'revealAvailable', path);
    final method = optionalString(value, 'method', path);
    final canonicalization = optionalString(value, 'canonicalization', path);
    final identities = <String?>[
      envelopeId,
      exchangeId,
      scopeId,
      optionalString(value, 'connectionId', path),
      optionalString(value, 'attemptId', path),
      optionalString(value, 'environmentId', path),
      optionalString(value, 'clientEndpointId', path),
      optionalString(value, 'upstreamEndpointId', path),
      optionalString(value, 'protocolPlanId', path),
      optionalString(value, 'routeId', path),
      optionalString(value, 'accountId', path),
    ];
    final metadata = <String?>[
      optionalString(value, 'environmentDigest', path),
      optionalString(value, 'scheme', path),
      optionalString(value, 'authority', path),
      optionalString(value, 'path', path),
      optionalString(value, 'rawQuery', path),
      optionalString(value, 'contentType', path),
      optionalString(value, 'contentEncoding', path),
      optionalString(value, 'representation', path),
      canonicalization,
    ];
    if (!identities.whereType<String>().every(_validRawIdentity) ||
        !metadata.whereType<String>().every(_validRawMetadata) ||
        !const {
          'client_ingress',
          'transform_request_input',
          'provider_egress',
          'provider_response',
          'transform_response_input',
          'client_downstream',
        }.contains(layer) ||
        !const {
          'runtime',
          'managed_run',
          'manual_capture',
        }.contains(scopeKind) ||
        (scopeKind == 'runtime' ? scopeId != null : scopeId == null) ||
        !expiresAt.isAfter(observedAt) ||
        (statusCode != null && statusCode > 599) ||
        (method != null && !RegExp(r'^[A-Z][A-Z-]*$').hasMatch(method)) ||
        !const {
          'full_body',
          'observed_prefix',
          'unavailable',
        }.contains(digestScope) ||
        !const {
          'captured',
          'metadata_only',
          'truncated',
          'unavailable',
        }.contains(payloadState) ||
        (digestScope == 'unavailable'
            ? bodySha256 != null
            : bodySha256 == null || !_digestPattern.hasMatch(bodySha256)) ||
        (payloadState == 'captured'
            ? payloadReason != null
            : payloadReason == null ||
                  !RegExp(
                    r'^[a-z][a-z0-9_]{0,127}$',
                  ).hasMatch(payloadReason)) ||
        revealAvailable !=
            const {'captured', 'truncated'}.contains(payloadState) ||
        (canonicalization != null && canonicalization != 'go_net_http_v1')) {
      throw ControlContractException('$path raw envelope is invalid');
    }
    return RawEvidenceEnvelope(
      envelopeId: envelopeId,
      layer: layer,
      scopeKind: scopeKind,
      scopeId: scopeId,
      exchangeId: exchangeId,
      connectionId: identities[3],
      attemptId: identities[4],
      environmentId: identities[5],
      environmentRevision: optionalInteger(
        value,
        'environmentRevision',
        path,
        minimum: 1,
      ),
      environmentDigest: metadata[0],
      clientEndpointId: identities[6],
      clientEndpointRevision: optionalInteger(
        value,
        'clientEndpointRevision',
        path,
        minimum: 1,
      ),
      upstreamEndpointId: identities[7],
      upstreamEndpointRevision: optionalInteger(
        value,
        'upstreamEndpointRevision',
        path,
        minimum: 1,
      ),
      protocolPlanId: identities[8],
      protocolPlanRevision: optionalInteger(
        value,
        'protocolPlanRevision',
        path,
        minimum: 1,
      ),
      routeId: identities[9],
      routeRevision: optionalInteger(value, 'routeRevision', path, minimum: 1),
      accountId: identities[10],
      accountRevision: optionalInteger(
        value,
        'accountRevision',
        path,
        minimum: 1,
      ),
      credentialEpoch: optionalInteger(
        value,
        'credentialEpoch',
        path,
        minimum: 1,
      ),
      observedAt: observedAt,
      expiresAt: expiresAt,
      method: method,
      statusCode: statusCode,
      scheme: metadata[1],
      authority: metadata[2],
      path: metadata[3],
      rawQuery: metadata[4],
      contentType: metadata[5],
      contentEncoding: metadata[6],
      representation: metadata[7],
      canonicalization: canonicalization,
      headerCount: requireInteger(value, 'headerCount', path),
      trailerCount: requireInteger(value, 'trailerCount', path),
      bodyBytes: requireInteger(value, 'bodyBytes', path),
      bodySha256: bodySha256,
      digestScope: digestScope,
      payloadState: payloadState,
      payloadReason: payloadReason,
      redactedCredentialFields: requireList(
        value['redactedCredentialFields'],
        '$path.redactedCredentialFields',
      ).map((entry) => entry! as String).toList(growable: false),
      revealAvailable: revealAvailable,
    );
  }

  final String envelopeId;
  final String layer;
  final String scopeKind;
  final String? scopeId;
  final String exchangeId;
  final String? connectionId;
  final String? attemptId;
  final String? environmentId;
  final int? environmentRevision;
  final String? environmentDigest;
  final String? clientEndpointId;
  final int? clientEndpointRevision;
  final String? upstreamEndpointId;
  final int? upstreamEndpointRevision;
  final String? protocolPlanId;
  final int? protocolPlanRevision;
  final String? routeId;
  final int? routeRevision;
  final String? accountId;
  final int? accountRevision;
  final int? credentialEpoch;
  final DateTime observedAt;
  final DateTime expiresAt;
  final String? method;
  final int? statusCode;
  final String? scheme;
  final String? authority;
  final String? path;
  final String? rawQuery;
  final String? contentType;
  final String? contentEncoding;
  final String? representation;
  final String? canonicalization;
  final int headerCount;
  final int trailerCount;
  final int bodyBytes;
  final String? bodySha256;
  final String digestScope;
  final String payloadState;
  final String? payloadReason;
  final List<String> redactedCredentialFields;
  final bool revealAvailable;
}

final class ToolResultMatch {
  const ToolResultMatch({required this.exchangeId, required this.block});
  final String exchangeId;
  final ExchangeContentBlock block;
}

final class ToolResultPage {
  const ToolResultPage({required this.items, this.nextCursor});
  factory ToolResultPage.fromJson(Object? json, String origin, String callId) {
    final value = requireObject(json, 'toolResults');
    requireFields(
      value,
      'toolResults',
      required: const {'schema', 'originExchangeId', 'callId', 'items'},
      optional: const {'nextCursor'},
    );
    if (value['schema'] != 'vibermate-tool-results/v1' ||
        value['originExchangeId'] != origin ||
        value['callId'] != callId) {
      throw const ControlContractException(
        'Tool result lookup scope is inconsistent',
      );
    }
    final items = <ToolResultMatch>[];
    for (final raw in requireList(value['items'], 'toolResults.items')) {
      final entry = requireObject(raw, 'toolResult');
      requireFields(
        entry,
        'toolResult',
        required: const {'exchangeId', 'block'},
      );
      final block = ExchangeContentBlock.fromJson(
        entry['block'],
        'toolResult.block',
      );
      final exchangeId = requireString(entry, 'exchangeId', 'toolResult');
      final deferredResult =
          block.kind == 'deferred' && block.deferred?.exchangeId == exchangeId;
      if ((!deferredResult &&
              (block.kind != 'tool_result' || block.callId != callId)) ||
          items.length >= 24) {
        throw const ControlContractException(
          'Tool result lookup contains unrelated content',
        );
      }
      items.add(ToolResultMatch(exchangeId: exchangeId, block: block));
    }
    final cursor = optionalString(value, 'nextCursor', 'toolResults');
    if (cursor != null &&
        (cursor.length > 128 * 1024 ||
            !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cursor))) {
      throw const ControlContractException('Invalid tool result cursor');
    }
    return ToolResultPage(items: List.unmodifiable(items), nextCursor: cursor);
  }
  final List<ToolResultMatch> items;
  final String? nextCursor;
}

final class RetainedImagePreview {
  const RetainedImagePreview({
    required this.fingerprint,
    required this.mimeType,
    required this.width,
    required this.height,
    required this.bytes,
  });
  factory RetainedImagePreview.fromJson(Object? json, String fingerprint) {
    final value = requireObject(json, 'imagePreview');
    requireFields(
      value,
      'imagePreview',
      required: const {
        'schema',
        'fingerprint',
        'mimeType',
        'width',
        'height',
        'dataBase64',
      },
    );
    final mime = requireString(value, 'mimeType', 'imagePreview');
    final width = requireInteger(value, 'width', 'imagePreview', minimum: 1);
    final height = requireInteger(value, 'height', 'imagePreview', minimum: 1);
    final encoded = requireString(value, 'dataBase64', 'imagePreview');
    if (value['schema'] != 'vibermate-image-preview/v1' ||
        value['fingerprint'] != fingerprint ||
        !const {'image/png', 'image/jpeg'}.contains(mime) ||
        width > (16 << 20) ~/ height ||
        encoded.length > 6 << 20) {
      throw const ControlContractException('Image preview is invalid');
    }
    final data = base64Decode(encoded);
    if (data.isEmpty || data.length > 4 << 20) {
      throw const ControlContractException('Image preview exceeds its bound');
    }
    return RetainedImagePreview(
      fingerprint: fingerprint,
      mimeType: mime,
      width: width,
      height: height,
      bytes: data,
    );
  }
  final String fingerprint, mimeType;
  final int width, height;
  final Uint8List bytes;
}

final class RawEvidencePage {
  const RawEvidencePage({
    required this.items,
    required this.recovery,
    required this.writer,
  });

  factory RawEvidencePage.fromJson(
    Object? json,
    String path, {
    required String expectedExchangeId,
  }) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'items', 'recovery', 'writer'});
    final rawItems = requireList(value['items'], '$path.items');
    if (rawItems.length > 4096) {
      throw ControlContractException('$path contains too many envelopes');
    }
    final items = rawItems.indexed
        .map(
          (entry) => RawEvidenceEnvelope.fromJson(
            entry.$2,
            '$path.items[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    final identities = <String>{};
    DateTime? previous;
    for (final item in items) {
      if (item.exchangeId != expectedExchangeId ||
          !identities.add(item.envelopeId) ||
          (previous != null && item.observedAt.isBefore(previous))) {
        throw ControlContractException('$path envelope order is invalid');
      }
      previous = item.observedAt;
    }
    return RawEvidencePage(
      items: items,
      recovery: RawEvidenceRecovery.fromJson(
        value['recovery'],
        '$path.recovery',
      ),
      writer: RawEvidenceWriter.fromJson(value['writer'], '$path.writer'),
    );
  }

  final List<RawEvidenceEnvelope> items;
  final RawEvidenceRecovery recovery;
  final RawEvidenceWriter writer;
}

/// RawRedactedValue is what remains of a credential header value: proof the
/// field carried one, how long it was, and a database-local digest that answers
/// whether it changed. The value itself was removed before storage.
final class RawRedactedValue {
  const RawRedactedValue({required this.digest, required this.bytes});

  factory RawRedactedValue.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'digest', 'bytes'});
    final digest = requireString(value, 'digest', path);
    final bytes = requireInteger(value, 'bytes', path);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) || bytes < 0) {
      throw ControlContractException('$path redacted value is invalid');
    }
    return RawRedactedValue(digest: digest, bytes: bytes);
  }

  final String digest;
  final int bytes;
}

/// RawHeaderField keeps a header's name, order and multiplicity as wire
/// evidence. A credential field carries [redacted] instead of [values]; a field
/// carrying both would mean a credential reached storage, so the contract
/// rejects it.
final class RawHeaderField {
  const RawHeaderField({
    required this.name,
    required this.values,
    required this.redacted,
  });

  factory RawHeaderField.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'name'},
      optional: const {'values', 'redacted'},
    );
    final name = requireString(value, 'name', path);
    final rawValues = value['values'] == null
        ? const <Object?>[]
        : requireList(value['values'], '$path.values');
    final rawRedacted = value['redacted'] == null
        ? const <Object?>[]
        : requireList(value['redacted'], '$path.redacted');
    if (!RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$").hasMatch(name) ||
        rawValues.length > 1024 ||
        rawRedacted.length > 1024 ||
        (rawValues.isNotEmpty && rawRedacted.isNotEmpty)) {
      throw ControlContractException('$path header field is invalid');
    }
    final values = rawValues.indexed
        .map((entry) {
          final item = entry.$2;
          if (item is! String ||
              utf8.encode(item).length > 64 * 1024 ||
              RegExp(r'[\u0000\r\n]').hasMatch(item)) {
            throw ControlContractException(
              '$path.values[${entry.$1}] is invalid',
            );
          }
          return item;
        })
        .toList(growable: false);
    final redacted = rawRedacted.indexed
        .map(
          (entry) => RawRedactedValue.fromJson(
            entry.$2,
            '$path.redacted[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    return RawHeaderField(name: name, values: values, redacted: redacted);
  }

  final String name;
  final List<String> values;
  final List<RawRedactedValue> redacted;
}

final class RawFrame {
  const RawFrame({
    required this.kind,
    required this.offset,
    required this.length,
  });

  factory RawFrame.fromJson(
    Object? json,
    String path, {
    required int bodyBytes,
  }) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'kind', 'offset', 'length'});
    final kind = requireString(value, 'kind', path);
    final offset = requireInteger(value, 'offset', path);
    final length = requireInteger(value, 'length', path, minimum: 1);
    if (!const {'data', 'keepalive', 'abort'}.contains(kind) ||
        offset + length > bodyBytes) {
      throw ControlContractException('$path frame range is invalid');
    }
    return RawFrame(kind: kind, offset: offset, length: length);
  }

  final String kind;
  final int offset;
  final int length;
}

/// Transient decoded bytes for reading only; never substitute these for the
/// evidence body, its digest, original headers, or stream frame offsets.
final class RawDecodedBody {
  const RawDecodedBody({required this.state, required this.body});

  factory RawDecodedBody.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'state', 'bodyBase64'});
    final state = requireString(value, 'state', path);
    final encoded = requireStringValue(value, 'bodyBase64', path);
    if (!const {
          'decoded',
          'incomplete',
          'unsupported_encoding',
          'invalid_compression',
          'size_limit',
        }.contains(state) ||
        encoded.length > (((4 * 1024 * 1024 + 2) ~/ 3) * 4)) {
      throw ControlContractException('$path decoded body view is invalid');
    }
    late final Uint8List body;
    try {
      body = Uint8List.fromList(base64.decode(encoded));
    } on FormatException {
      throw ControlContractException('$path.bodyBase64 is invalid');
    }
    if (body.length > 4 * 1024 * 1024 ||
        base64.encode(body) != encoded ||
        (state != 'decoded' && body.isNotEmpty)) {
      throw ControlContractException('$path decoded body is inconsistent');
    }
    return RawDecodedBody(state: state, body: body);
  }

  final String state;
  final Uint8List body;
}

final class RevealedRawEvidence {
  const RevealedRawEvidence({
    required this.envelope,
    required this.headers,
    required this.trailers,
    required this.body,
    required this.frames,
    this.decodedBody,
  });

  factory RevealedRawEvidence.fromJson(
    Object? json,
    String path, {
    required String expectedEnvelopeId,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'envelope',
        'headers',
        'trailers',
        'bodyBase64',
        'frames',
      },
      optional: const {'decodedBody'},
    );
    final envelope = RawEvidenceEnvelope.fromJson(
      value['envelope'],
      '$path.envelope',
    );
    final encodedBody = requireStringValue(value, 'bodyBase64', path);
    late final Uint8List body;
    try {
      body = Uint8List.fromList(base64.decode(encodedBody));
    } on FormatException {
      throw ControlContractException('$path.bodyBase64 is invalid');
    }
    if (base64.encode(body) != encodedBody ||
        envelope.envelopeId != expectedEnvelopeId ||
        !envelope.revealAvailable ||
        (envelope.payloadState == 'captured' &&
            envelope.bodyBytes != body.length) ||
        body.length > envelope.bodyBytes) {
      throw ControlContractException('$path revealed payload is inconsistent');
    }
    final digestCanBeRecomputed =
        envelope.payloadState == 'captured' ||
        envelope.digestScope == 'observed_prefix';
    if (digestCanBeRecomputed &&
        crypto.sha256.convert(body).toString() != envelope.bodySha256) {
      throw ControlContractException('$path body digest does not match');
    }
    final headers = _rawHeaderFields(value['headers'], '$path.headers');
    final trailers = _rawHeaderFields(value['trailers'], '$path.trailers');
    // headerCount is the number of values observed on the wire, counted before
    // redaction. A redacted credential field therefore still contributes its
    // values; counting only the surviving ones would make the reveal of every
    // credential-bearing envelope fail its own reconciliation.
    int observedValues(List<RawHeaderField> fields) => fields.fold<int>(
      0,
      (sum, field) => sum + field.values.length + field.redacted.length,
    );
    if (observedValues(headers) != envelope.headerCount ||
        observedValues(trailers) != envelope.trailerCount) {
      throw ControlContractException('$path header counts are inconsistent');
    }
    final rawFrames = _rawEvidenceList(value['frames'], '$path.frames');
    if (rawFrames.length > 65536) {
      throw ControlContractException('$path contains too many frames');
    }
    final frames = rawFrames.indexed
        .map(
          (entry) => RawFrame.fromJson(
            entry.$2,
            '$path.frames[${entry.$1}]',
            bodyBytes: body.length,
          ),
        )
        .toList(growable: false);
    final decodedBody = value['decodedBody'] == null
        ? null
        : RawDecodedBody.fromJson(value['decodedBody'], '$path.decodedBody');
    if (decodedBody != null &&
        ((envelope.contentEncoding?.trim().isEmpty ?? true) ||
            envelope.contentEncoding!.trim().toLowerCase() == 'identity' ||
            (decodedBody.state == 'decoded' &&
                envelope.payloadState != 'captured'))) {
      throw ControlContractException('$path decoded view contradicts evidence');
    }
    return RevealedRawEvidence(
      envelope: envelope,
      headers: headers,
      trailers: trailers,
      body: body,
      frames: frames,
      decodedBody: decodedBody,
    );
  }

  final RawEvidenceEnvelope envelope;
  final List<RawHeaderField> headers;
  final List<RawHeaderField> trailers;
  final Uint8List body;
  final List<RawFrame> frames;
  final RawDecodedBody? decodedBody;

  void clearBody() {
    body.fillRange(0, body.length, 0);
    final decoded = decodedBody?.body;
    decoded?.fillRange(0, decoded.length, 0);
  }
}

List<RawHeaderField> _rawHeaderFields(Object? json, String path) {
  final values = _rawEvidenceList(json, path);
  if (values.length > 4096) {
    throw ControlContractException('$path contains too many fields');
  }
  return values.indexed
      .map((entry) => RawHeaderField.fromJson(entry.$2, '$path[${entry.$1}]'))
      .toList(growable: false);
}

List<Object?> _rawEvidenceList(Object? json, String path) {
  // The service contract emits arrays. Treat a present null as the empty
  // collection it represents so one malformed optional HTTP collection cannot
  // hide the rest of an otherwise valid captured envelope.
  if (json == null) return const <Object?>[];
  return requireList(json, path);
}

final class ExchangeDiagnosis {
  const ExchangeDiagnosis({
    this.providerErrorCode,
    required this.providerStatus,
    required this.providerField,
    required this.clientField,
    required this.clientPath,
  });

  factory ExchangeDiagnosis.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {},
      optional: const {
        'providerErrorCode',
        'providerStatus',
        'providerField',
        'clientField',
        'clientPath',
      },
    );
    final result = ExchangeDiagnosis(
      providerErrorCode: optionalString(value, 'providerErrorCode', path),
      providerStatus: optionalInteger(
        value,
        'providerStatus',
        path,
        minimum: 100,
      ),
      providerField: optionalString(value, 'providerField', path),
      clientField: optionalString(value, 'clientField', path),
      clientPath: optionalString(value, 'clientPath', path),
    );
    if (result.providerErrorCode == null &&
        result.providerStatus == null &&
        result.providerField == null &&
        result.clientField == null &&
        result.clientPath == null) {
      throw ControlContractException('$path diagnosis is empty');
    }
    return result;
  }

  final int? providerStatus;
  final String? providerErrorCode;
  final String? providerField;
  final String? clientField;
  final String? clientPath;
}

final class ExchangeContentBlock {
  const ExchangeContentBlock({
    required this.kind,
    required this.availability,
    required this.text,
    required this.originalSize,
    required this.callId,
    required this.toolName,
    required this.toolNamespace,
    required this.arguments,
    required this.toolError,
    required this.providerSource,
    required this.providerKind,
    required this.fingerprint,
    required this.agent,
    this.deferred,
  });

  factory ExchangeContentBlock.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'kind', 'availability', 'originalSize'},
      optional: const {
        'text',
        'callId',
        'toolName',
        'toolNamespace',
        'arguments',
        'toolError',
        'providerSource',
        'providerKind',
        'fingerprint',
        'agent',
        'deferred',
      },
    );
    final kind = requireString(value, 'kind', path);
    final availability = requireString(value, 'availability', path);
    final toolErrorValue = value['toolError'];
    if (!const {
          'text',
          'refusal',
          'tool_call',
          'tool_result',
          'reasoning',
          'provider_extension',
          'deferred',
        }.contains(kind) ||
        !const {'recorded', 'omitted'}.contains(availability) ||
        (toolErrorValue != null && toolErrorValue is! bool)) {
      throw ControlContractException('$path content block is unsupported');
    }
    final text = optionalString(value, 'text', path);
    final deferred = value['deferred'] == null
        ? null
        : DeferredExchangeContent.fromJson(value['deferred'], '$path.deferred');
    if ((kind == 'deferred') != (deferred != null) ||
        (deferred != null &&
            (availability != 'recorded' ||
                requireInteger(value, 'originalSize', path) != 0 ||
                value.keys.any(
                  (key) => !const {
                    'kind',
                    'availability',
                    'originalSize',
                    'deferred',
                  }.contains(key),
                )))) {
      throw ControlContractException('$path deferred content is invalid');
    }
    final arguments = value['arguments'] == null
        ? null
        : requireObject(value['arguments'], '$path.arguments');
    if (availability == 'omitted' && (text != null || arguments != null)) {
      throw ControlContractException('$path omitted block retained content');
    }
    return ExchangeContentBlock(
      kind: kind,
      availability: availability,
      text: text,
      originalSize: requireInteger(value, 'originalSize', path),
      callId: optionalString(value, 'callId', path),
      toolName: optionalString(value, 'toolName', path),
      toolNamespace: optionalString(value, 'toolNamespace', path),
      arguments: arguments,
      toolError: toolErrorValue == true,
      providerSource: optionalString(value, 'providerSource', path),
      providerKind: optionalString(value, 'providerKind', path),
      fingerprint: optionalString(value, 'fingerprint', path),
      agent: value['agent'] == null
          ? null
          : ExchangeAgentContext.fromJson(value['agent'], '$path.agent'),
      deferred: deferred,
    );
  }

  final String kind;
  final String availability;
  final String? text;
  final int originalSize;
  final String? callId;
  final String? toolName;
  final String? toolNamespace;
  final JsonObject? arguments;
  final bool toolError;
  final String? providerSource;
  final String? providerKind;
  final String? fingerprint;
  final ExchangeAgentContext? agent;
  final DeferredExchangeContent? deferred;
}

String? _contentPageCursor(JsonObject value, String field, String path) {
  final cursor = optionalString(value, field, path);
  if (cursor != null && !isValidContentCursor(cursor)) {
    throw ControlContractException('$path.$field content cursor is invalid');
  }
  return cursor;
}

final class DeferredExchangeContent {
  const DeferredExchangeContent({
    required this.exchangeId,
    required this.cursor,
    required this.estimatedBytes,
  });
  factory DeferredExchangeContent.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'exchangeId', 'cursor', 'estimatedBytes'},
    );
    final cursor = _contentPageCursor(value, 'cursor', path);
    final size = requireInteger(value, 'estimatedBytes', path);
    if (cursor == null || size > maxCanonicalBlockBytes) {
      throw ControlContractException('$path deferred content is invalid');
    }
    return DeferredExchangeContent(
      exchangeId: requireString(value, 'exchangeId', path),
      cursor: cursor,
      estimatedBytes: size,
    );
  }
  final String exchangeId;
  final String cursor;
  final int estimatedBytes;
}

final class ExchangeContentPaging {
  const ExchangeContentPaging({
    required this.requestOffset,
    this.requestNextCursor,
    this.requestEvidenceNextCursor,
    this.responseEvidenceNextCursor,
    this.inputAnchor,
  });
  factory ExchangeContentPaging.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'requestOffset'},
      optional: const {
        'requestNextCursor',
        'requestEvidenceNextCursor',
        'responseEvidenceNextCursor',
        'inputAnchor',
      },
    );
    return ExchangeContentPaging(
      inputAnchor: _readingInputAnchor(value, path),
      requestOffset: requireInteger(value, 'requestOffset', path),
      requestNextCursor: _contentPageCursor(value, 'requestNextCursor', path),
      requestEvidenceNextCursor: _contentPageCursor(
        value,
        'requestEvidenceNextCursor',
        path,
      ),
      responseEvidenceNextCursor: _contentPageCursor(
        value,
        'responseEvidenceNextCursor',
        path,
      ),
    );
  }
  final int requestOffset;
  final String? requestNextCursor;
  final String? requestEvidenceNextCursor, responseEvidenceNextCursor;
  final String? inputAnchor;
}

String? _readingInputAnchor(JsonObject value, String path) {
  final anchor = optionalString(value, 'inputAnchor', path);
  if (anchor != null && !RegExp(r'^[0-9a-f]{64}$').hasMatch(anchor)) {
    throw ControlContractException('$path input identity is invalid');
  }
  return anchor;
}

const maxCanonicalBlockBytes = 549754896384;

// Go strings.TrimSpace uses Unicode White_Space, not Dart's extra U+FEFF.
// Check boundaries only; retained identifiers must never be normalized.
bool _retainedIdentityBoundarySpace(int codeUnit) =>
    codeUnit >= 0x09 && codeUnit <= 0x0d ||
    codeUnit == 0x20 ||
    codeUnit == 0x85 ||
    codeUnit == 0xa0 ||
    codeUnit == 0x1680 ||
    codeUnit >= 0x2000 && codeUnit <= 0x200a ||
    codeUnit == 0x2028 ||
    codeUnit == 0x2029 ||
    codeUnit == 0x202f ||
    codeUnit == 0x205f ||
    codeUnit == 0x3000;

final class ExchangeBlockPageMetadata {
  const ExchangeBlockPageMetadata._(
    this.values,
    this.kind,
    this.availability,
    this.originalSize,
    this.textBytes,
    this.argumentBytes,
  );
  factory ExchangeBlockPageMetadata.fromJson(Object? json, String path) {
    final v = requireObject(json, path);
    requireFields(
      v,
      path,
      required: const {
        'kind',
        'availability',
        'originalSize',
        'textBytes',
        'argumentBytes',
      },
      optional: const {
        'callId',
        'toolName',
        'toolNamespace',
        'toolError',
        'providerSource',
        'providerKind',
        'fingerprint',
        'agent',
      },
    );
    final kind = requireString(v, 'kind', path),
        availability = requireString(v, 'availability', path);
    final original = requireInteger(v, 'originalSize', path),
        text = requireInteger(v, 'textBytes', path),
        arguments = requireInteger(v, 'argumentBytes', path);
    if (!const {
          'text',
          'refusal',
          'reasoning',
          'tool_call',
          'tool_result',
          'provider_extension',
        }.contains(kind) ||
        !const {'recorded', 'omitted'}.contains(availability) ||
        text > maxCanonicalBlockBytes ||
        arguments > maxCanonicalBlockBytes ||
        availability == 'omitted' && (text != 0 || arguments != 0)) {
      throw ControlContractException('$path block metadata is inconsistent');
    }
    final owned = <String, Object?>{...v};
    for (final key in const [
      'callId',
      'toolName',
      'toolNamespace',
      'providerSource',
      'providerKind',
      'fingerprint',
    ]) {
      if (v.containsKey(key)) optionalString(v, key, path);
    }
    if (v['toolError'] != null && v['toolError'] is! bool) {
      throw ControlContractException('$path.toolError is invalid');
    }
    if (v['agent'] != null) {
      ExchangeAgentContext.fromJson(v['agent'], '$path.agent');
      owned['agent'] = Map<String, Object?>.unmodifiable(
        requireObject(v['agent'], '$path.agent'),
      );
    }
    if ((kind == 'reasoning' || kind == 'provider_extension') &&
        (v['providerSource'] == null || v['providerKind'] == null)) {
      throw ControlContractException('$path provider metadata is missing');
    }
    if ((kind == 'tool_call' || kind == 'tool_result') && v['callId'] == null ||
        kind == 'tool_call' && v['toolName'] == null) {
      throw ControlContractException('$path tool metadata is missing');
    }
    if (v['fingerprint'] case final String fingerprint
        when !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(fingerprint)) {
      throw ControlContractException('$path fingerprint is invalid');
    }
    final call = optionalString(v, 'callId', path) ?? '';
    final name = optionalString(v, 'toolName', path) ?? '';
    final namespace = optionalString(v, 'toolNamespace', path) ?? '';
    final provider = optionalString(v, 'providerSource', path) ?? '';
    final providerKind = optionalString(v, 'providerKind', path) ?? '';
    final fingerprint = optionalString(v, 'fingerprint', path) ?? '';
    final toolError = v['toolError'] == true;
    bool identity(String value, int maximum) =>
        value.isNotEmpty &&
        !_retainedIdentityBoundarySpace(value.codeUnitAt(0)) &&
        !_retainedIdentityBoundarySpace(value.codeUnitAt(value.length - 1)) &&
        utf8.encode(value).length <= maximum &&
        !RegExp(r'[\r\n\u0000]').hasMatch(value);
    final noTool =
        call.isEmpty &&
        name.isEmpty &&
        namespace.isEmpty &&
        arguments == 0 &&
        !toolError;
    final validShape = switch (kind) {
      'text' || 'refusal' => noTool,
      'reasoning' =>
        noTool &&
            provider.isNotEmpty &&
            providerKind.isNotEmpty &&
            fingerprint.isEmpty,
      'provider_extension' =>
        noTool &&
            availability == 'omitted' &&
            provider.isNotEmpty &&
            providerKind.isNotEmpty &&
            fingerprint.isNotEmpty,
      'tool_call' =>
        identity(call, 512) &&
            identity(name, 256) &&
            !toolError &&
            (namespace.isEmpty || identity(namespace, 256)),
      'tool_result' =>
        identity(call, 512) &&
            arguments == 0 &&
            (namespace.isEmpty == name.isEmpty) &&
            (namespace.isEmpty ||
                identity(namespace, 256) && identity(name, 256)),
      _ => false,
    };
    if (!validShape) {
      throw ControlContractException('$path retained shape is invalid');
    }
    if (utf8.encode(jsonEncode(v)).length > 128 * 1024) {
      throw ControlContractException('$path metadata exceeds its bound');
    }
    return ExchangeBlockPageMetadata._(
      Map<String, Object?>.unmodifiable(owned),
      kind,
      availability,
      original,
      text,
      arguments,
    );
  }
  final Map<String, Object?> values;
  final String kind, availability;
  final int originalSize, textBytes, argumentBytes;
}

final class ExchangeContentPage {
  const ExchangeContentPage({
    required this.exchangeId,
    required this.kind,
    required this.messages,
    required this.blocks,
    required this.text,
    required this.offset,
    required this.total,
    this.nextCursor,
    this.protocolEvidence = const [],
    this.blockKind,
    this.callId,
    this.toolName,
    this.blockMetadata,
    this.canonicalCursor,
    this.data = const [],
  });
  factory ExchangeContentPage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'exchangeId',
        'kind',
        'messages',
        'blocks',
        'offset',
        'total',
      },
      optional: const {
        'text',
        'nextCursor',
        'protocolEvidence',
        'blockKind',
        'callId',
        'toolName',
        'blockMetadata',
        'canonicalCursor',
        'data',
      },
    );
    final rawMessages = requireList(value['messages'], '$path.messages');
    final rawBlocks = requireList(value['blocks'], '$path.blocks');
    if (rawMessages.length > 24 || rawBlocks.length > 24) {
      throw ControlContractException('$path page window exceeds its bound');
    }
    final messages = rawMessages.indexed
        .map(
          (e) =>
              ExchangeContentMessage.fromJson(e.$2, '$path.messages[${e.$1}]'),
        )
        .toList(growable: false);
    final blocks = rawBlocks.indexed
        .map(
          (e) => ExchangeContentBlock.fromJson(e.$2, '$path.blocks[${e.$1}]'),
        )
        .toList(growable: false);
    final kind = requireString(value, 'kind', path);
    final protocolEvidence = _agentClientEvidenceValues(
      value['protocolEvidence'],
      '$path.protocolEvidence',
      singleValueNames: true,
    );
    final offset = requireInteger(value, 'offset', path);
    final total = requireInteger(value, 'total', path);
    final text = optionalString(value, 'text', path) ?? '';
    final canonicalCursor = _contentPageCursor(value, 'canonicalCursor', path);
    final nextCursor = _contentPageCursor(value, 'nextCursor', path);
    final metadata = value['blockMetadata'] == null
        ? null
        : ExchangeBlockPageMetadata.fromJson(
            value['blockMetadata'],
            '$path.blockMetadata',
          );
    final encoded = optionalString(value, 'data', path);
    List<int> data = const [];
    if (encoded != null) {
      if (encoded.isEmpty ||
          encoded.length > 4 * ((32 * 1024 + 2) ~/ 3) ||
          encoded.length % 4 != 0) {
        throw ControlContractException('$path.data exceeds its encoded bound');
      }
      try {
        data = base64.decode(encoded);
      } on FormatException {
        throw ControlContractException('$path.data is invalid');
      }
      if (data.length > 32 * 1024 || base64.encode(data) != encoded) {
        throw ControlContractException('$path.data is noncanonical');
      }
    }
    final valid = switch (kind) {
      'block_bytes' =>
        messages.isEmpty &&
            blocks.isEmpty &&
            text.isEmpty &&
            protocolEvidence.isEmpty &&
            metadata == null &&
            canonicalCursor == null &&
            data.isNotEmpty &&
            total <= maxCanonicalBlockBytes &&
            offset + data.length <= total &&
            (offset + data.length < total) == (nextCursor != null),
      'protocol' =>
        messages.isEmpty &&
            blocks.isEmpty &&
            text.isEmpty &&
            protocolEvidence.length <= 24 &&
            offset + protocolEvidence.length <= total &&
            total <= 8192,
      'request' =>
        blocks.isEmpty &&
            text.isEmpty &&
            messages.length <= 24 &&
            offset + messages.length <= total &&
            total <= 100001,
      'message' =>
        messages.isEmpty &&
            text.isEmpty &&
            blocks.length <= 24 &&
            offset + blocks.length <= total &&
            total <= 16384,
      'text' || 'arguments' =>
        messages.isEmpty &&
            blocks.isEmpty &&
            utf8.encode(text).length <= 32 * 1024 &&
            offset + utf8.encode(text).length <= total &&
            total <= maxCanonicalBlockBytes,
      _ => false,
    };
    if (!valid ||
        offset > total ||
        (kind != 'protocol' && protocolEvidence.isNotEmpty) ||
        (kind != 'block_bytes' && data.isNotEmpty) ||
        (!const {'text', 'arguments'}.contains(kind) &&
            (metadata != null || canonicalCursor != null)) ||
        (metadata != null &&
            (kind == 'text' ? metadata.textBytes : metadata.argumentBytes) !=
                total) ||
        utf8.encode(jsonEncode(value)).length > 1024 * 1024) {
      throw ControlContractException('$path content page is inconsistent');
    }
    final exchangeId = requireString(value, 'exchangeId', path);
    _requireDeferredOwners(
      [...blocks, for (final message in messages) ...message.blocks],
      exchangeId,
      path,
    );
    return ExchangeContentPage(
      exchangeId: exchangeId,
      protocolEvidence: protocolEvidence,
      blockKind: optionalString(value, 'blockKind', path),
      callId: optionalString(value, 'callId', path),
      toolName: optionalString(value, 'toolName', path),
      kind: kind,
      messages: messages,
      blocks: blocks,
      text: text,
      offset: offset,
      total: total,
      nextCursor: nextCursor,
      blockMetadata: metadata,
      canonicalCursor: canonicalCursor,
      data: List<int>.unmodifiable(data),
    );
  }
  final String exchangeId, kind, text;
  final List<ExchangeContentMessage> messages;
  final List<ExchangeContentBlock> blocks;
  final int offset, total;
  final String? nextCursor;
  final List<AgentClientEvidenceValue> protocolEvidence;
  final String? blockKind, callId, toolName;
  final ExchangeBlockPageMetadata? blockMetadata;
  final String? canonicalCursor;
  final List<int> data;
}

void _requireDeferredOwners(
  Iterable<ExchangeContentBlock> blocks,
  String exchangeId,
  String path,
) {
  for (final block in blocks) {
    if (block.deferred != null && block.deferred!.exchangeId != exchangeId) {
      throw ControlContractException(
        '$path unloaded content belongs to another Exchange',
      );
    }
  }
}

final class ExchangeContentMessage {
  const ExchangeContentMessage({
    required this.role,
    required this.blocks,
    required this.agent,
  });

  factory ExchangeContentMessage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'role', 'blocks'},
      optional: const {'agent'},
    );
    final role = requireString(value, 'role', path);
    final rawBlocks = requireList(value['blocks'], '$path.blocks');
    if (!const {
          'system',
          'developer',
          'user',
          'assistant',
          'tool',
          'unknown',
        }.contains(role) ||
        rawBlocks.isEmpty) {
      throw ControlContractException('$path message is invalid');
    }
    if (role == 'unknown' &&
        (value['agent'] != null ||
            rawBlocks.length != 1 ||
            requireObject(rawBlocks.single, path)['kind'] != 'deferred')) {
      throw ControlContractException('$path unloaded message asserts a role');
    }
    return ExchangeContentMessage(
      role: role,
      blocks: rawBlocks.indexed
          .map(
            (entry) => ExchangeContentBlock.fromJson(
              entry.$2,
              '$path.blocks[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      agent: value['agent'] == null
          ? null
          : ExchangeAgentContext.fromJson(value['agent'], '$path.agent'),
    );
  }

  final String role;
  final List<ExchangeContentBlock> blocks;
  final ExchangeAgentContext? agent;
}

final class ExchangeAgentContext {
  const ExchangeAgentContext({
    required this.agentName,
    required this.author,
    required this.recipient,
  });

  factory ExchangeAgentContext.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {},
      optional: const {'agentName', 'author', 'recipient'},
    );
    final context = ExchangeAgentContext(
      agentName: optionalString(value, 'agentName', path),
      author: optionalString(value, 'author', path),
      recipient: optionalString(value, 'recipient', path),
    );
    if (context.agentName == null &&
        context.author == null &&
        context.recipient == null) {
      throw ControlContractException('$path agent context is empty');
    }
    if ((context.author == null) != (context.recipient == null)) {
      throw ControlContractException('$path agent direction is incomplete');
    }
    return context;
  }

  final String? agentName;
  final String? author;
  final String? recipient;
}

final class ExchangeToolDefinition {
  const ExchangeToolDefinition({required this.name, required this.namespace});

  factory ExchangeToolDefinition.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'name'},
      optional: const {'namespace'},
    );
    return ExchangeToolDefinition(
      name: requireString(value, 'name', path),
      namespace: optionalString(value, 'namespace', path),
    );
  }

  final String name;
  final String? namespace;
}

final class ExchangeRequest {
  const ExchangeRequest({
    required this.requestedModel,
    required this.effectiveModel,
    required this.maxOutputTokens,
    required this.stream,
    required this.system,
    required this.messages,
    required this.tools,
    required this.protocolEvidence,
  });

  factory ExchangeRequest.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'requestedModel',
        'effectiveModel',
        'maxOutputTokens',
        'stream',
        'system',
        'messages',
        'tools',
        'protocolEvidence',
      },
    );
    final rawSystem = requireList(value['system'], '$path.system');
    final rawMessages = requireList(value['messages'], '$path.messages');
    final rawTools = requireList(value['tools'], '$path.tools');
    return ExchangeRequest(
      requestedModel: requireString(value, 'requestedModel', path),
      effectiveModel: requireString(value, 'effectiveModel', path),
      maxOutputTokens: requireInteger(value, 'maxOutputTokens', path),
      stream: requireBoolean(value, 'stream', path),
      system: rawSystem.indexed
          .map(
            (entry) => ExchangeContentBlock.fromJson(
              entry.$2,
              '$path.system[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      messages: rawMessages.indexed
          .map(
            (entry) => ExchangeContentMessage.fromJson(
              entry.$2,
              '$path.messages[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      tools: rawTools.indexed
          .map(
            (entry) => ExchangeToolDefinition.fromJson(
              entry.$2,
              '$path.tools[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      protocolEvidence: _agentClientEvidenceValues(
        value['protocolEvidence'],
        '$path.protocolEvidence',
        singleValueNames: true,
        requiredValue: true,
      ),
    );
  }

  final String requestedModel;
  final String effectiveModel;
  final int maxOutputTokens;
  final bool stream;

  /// The dialect's top-level instruction parameter — Anthropic `system`, OpenAI
  /// Responses `instructions` — presented as per-request configuration rather
  /// than a turn. A dialect without one, such as OpenAI Chat Completions,
  /// leaves this empty and keeps its instruction inside [messages].
  final List<ExchangeContentBlock> system;
  final List<ExchangeContentMessage> messages;
  final List<ExchangeToolDefinition> tools;
  final List<AgentClientEvidenceValue> protocolEvidence;
}

final class ExchangeUsageValue {
  const ExchangeUsageValue({
    required this.known,
    required this.tokens,
    required this.source,
  });

  factory ExchangeUsageValue.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final known = requireBoolean(value, 'known', path);
    requireFields(
      value,
      path,
      required: const {'known'},
      optional: known ? const {'tokens', 'source'} : const {},
    );
    final tokens = optionalInteger(value, 'tokens', path);
    final source = optionalString(value, 'source', path);
    if (known != (tokens != null && source != null)) {
      throw ControlContractException('$path usage evidence is inconsistent');
    }
    return ExchangeUsageValue(known: known, tokens: tokens, source: source);
  }

  final bool known;
  final int? tokens;
  final String? source;
}

final class ExchangeUsage {
  const ExchangeUsage({
    required this.inputUncached,
    required this.cacheWrite,
    required this.cacheRead,
    required this.output,
    required this.reasoning,
  });

  factory ExchangeUsage.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'inputUncached',
        'cacheWrite',
        'cacheRead',
        'output',
        'reasoning',
      },
    );
    return ExchangeUsage(
      inputUncached: ExchangeUsageValue.fromJson(
        value['inputUncached'],
        '$path.inputUncached',
      ),
      cacheWrite: ExchangeUsageValue.fromJson(
        value['cacheWrite'],
        '$path.cacheWrite',
      ),
      cacheRead: ExchangeUsageValue.fromJson(
        value['cacheRead'],
        '$path.cacheRead',
      ),
      output: ExchangeUsageValue.fromJson(value['output'], '$path.output'),
      reasoning: ExchangeUsageValue.fromJson(
        value['reasoning'],
        '$path.reasoning',
      ),
    );
  }

  final ExchangeUsageValue inputUncached;
  final ExchangeUsageValue cacheWrite;
  final ExchangeUsageValue cacheRead;
  final ExchangeUsageValue output;
  final ExchangeUsageValue reasoning;
}

final class ExchangeResponse {
  const ExchangeResponse({
    required this.id,
    required this.requestedModel,
    required this.effectiveModel,
    required this.reportedModel,
    required this.stopReason,
    required this.blocks,
    required this.usage,
    required this.protocolEvidence,
  });

  factory ExchangeResponse.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'requestedModel',
        'effectiveModel',
        'reportedModel',
        'stopReason',
        'blocks',
        'usage',
        'protocolEvidence',
      },
    );
    final stopReason = requireString(value, 'stopReason', path);
    final rawBlocks = requireList(value['blocks'], '$path.blocks');
    if (!const {
          'end_turn',
          'max_tokens',
          'tool_use',
          'stop_sequence',
          'refusal',
          'pause_turn',
          'model_context_window_exceeded',
          'incomplete',
        }.contains(stopReason) ||
        rawBlocks.length > 4096 ||
        (stopReason == 'tool_use' && rawBlocks.isEmpty)) {
      throw ControlContractException('$path response is invalid');
    }
    return ExchangeResponse(
      id: requireString(value, 'id', path),
      requestedModel: requireString(value, 'requestedModel', path),
      effectiveModel: requireString(value, 'effectiveModel', path),
      reportedModel: requireString(value, 'reportedModel', path),
      stopReason: stopReason,
      blocks: rawBlocks.indexed
          .map(
            (entry) => ExchangeContentBlock.fromJson(
              entry.$2,
              '$path.blocks[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      usage: ExchangeUsage.fromJson(value['usage'], '$path.usage'),
      protocolEvidence: _agentClientEvidenceValues(
        value['protocolEvidence'],
        '$path.protocolEvidence',
        singleValueNames: true,
        requiredValue: true,
      ),
    );
  }

  final String id;
  final String requestedModel;
  final String effectiveModel;
  final String reportedModel;
  final String stopReason;
  final List<ExchangeContentBlock> blocks;
  final ExchangeUsage usage;
  final List<AgentClientEvidenceValue> protocolEvidence;
}

final class ExchangeRequestProjection {
  const ExchangeRequestProjection({
    required this.view,
    required this.relationship,
    required this.inheritedMessageCount,
    required this.totalMessageCount,
    required this.fullSnapshotAvailable,
  });

  factory ExchangeRequestProjection.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'view',
        'relationship',
        'inheritedMessageCount',
        'totalMessageCount',
        'fullSnapshotAvailable',
      },
    );
    final view = requireString(value, 'view', path);
    final relationship = requireString(value, 'relationship', path);
    final inherited = requireInteger(value, 'inheritedMessageCount', path);
    final total = requireInteger(value, 'totalMessageCount', path, minimum: 1);
    final full = requireBoolean(value, 'fullSnapshotAvailable', path);
    final relationshipValid = switch (relationship) {
      'checkpoint' => inherited == 0,
      'incremental' => inherited > 0 && inherited < total,
      'same_transcript' => inherited == total,
      _ => false,
    };
    if (!const {'incremental', 'full', 'reading'}.contains(view) ||
        !relationshipValid ||
        full != (inherited > 0)) {
      throw ControlContractException('$path request projection is invalid');
    }
    return ExchangeRequestProjection(
      view: view,
      relationship: relationship,
      inheritedMessageCount: inherited,
      totalMessageCount: total,
      fullSnapshotAvailable: full,
    );
  }

  final String view;
  final String relationship;
  final int inheritedMessageCount;
  final int totalMessageCount;
  final bool fullSnapshotAvailable;
}

final class AgentConversationProjection {
  const AgentConversationProjection({
    required this.scope,
    required this.agents,
    required this.relationships,
    required this.actions,
  });

  factory AgentConversationProjection.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'scope', 'agents', 'relationships', 'actions'},
    );
    final scope = requireString(value, 'scope', path);
    if (!const {'capture_run', 'exchange'}.contains(scope)) {
      throw ControlContractException('$path scope is unsupported');
    }
    final agents = requireList(value['agents'], '$path.agents').indexed
        .map(
          (entry) => AgentConversationAgent.fromJson(
            entry.$2,
            '$path.agents[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    final names = agents.map((agent) => agent.name).toSet();
    if (names.length != agents.length) {
      throw ControlContractException('$path agents are duplicated');
    }
    final relationships =
        requireList(value['relationships'], '$path.relationships').indexed
            .map((entry) {
              final relationship = AgentConversationRelationship.fromJson(
                entry.$2,
                '$path.relationships[${entry.$1}]',
              );
              if (!names.contains(relationship.source) ||
                  !names.contains(relationship.target)) {
                throw ControlContractException(
                  '$path relationship references an unknown agent',
                );
              }
              return relationship;
            })
            .toList(growable: false);
    final actions = requireList(value['actions'], '$path.actions').indexed
        .map(
          (entry) => AgentConversationAction.fromJson(
            entry.$2,
            '$path.actions[${entry.$1}]',
          ),
        )
        .toList(growable: false);
    if (agents.isEmpty && actions.isEmpty) {
      throw ControlContractException('$path projection is empty');
    }
    return AgentConversationProjection(
      scope: scope,
      agents: agents,
      relationships: relationships,
      actions: actions,
    );
  }

  final String scope;
  final List<AgentConversationAgent> agents;
  final List<AgentConversationRelationship> relationships;
  final List<AgentConversationAction> actions;
}

final class AgentConversationAgent {
  const AgentConversationAgent({required this.name});

  factory AgentConversationAgent.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'name'});
    return AgentConversationAgent(name: requireString(value, 'name', path));
  }

  final String name;
}

final class AgentConversationRelationship {
  const AgentConversationRelationship({
    required this.source,
    required this.target,
    required this.kind,
  });

  factory AgentConversationRelationship.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'source', 'target', 'kind'});
    final kind = requireString(value, 'kind', path);
    if (kind != 'message') {
      throw ControlContractException('$path relationship kind is unsupported');
    }
    return AgentConversationRelationship(
      source: requireString(value, 'source', path),
      target: requireString(value, 'target', path),
      kind: kind,
    );
  }

  final String source;
  final String target;
  final String kind;
}

final class AgentConversationAction {
  const AgentConversationAction({
    required this.callId,
    required this.name,
    required this.status,
    required this.sourceAgent,
    required this.resultAgent,
    required this.attributed,
  });

  factory AgentConversationAction.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'callId', 'name', 'status', 'attributed'},
      optional: const {'sourceAgent', 'resultAgent'},
    );
    final status = requireString(value, 'status', path);
    if (!const {'requested', 'completed', 'failed'}.contains(status)) {
      throw ControlContractException('$path action status is unsupported');
    }
    return AgentConversationAction(
      callId: requireString(value, 'callId', path),
      name: requireString(value, 'name', path),
      status: status,
      sourceAgent: optionalString(value, 'sourceAgent', path),
      resultAgent: optionalString(value, 'resultAgent', path),
      attributed: requireBoolean(value, 'attributed', path),
    );
  }

  final String callId;
  final String name;
  final String status;
  final String? sourceAgent;
  final String? resultAgent;
  final bool attributed;
}

final class ExchangeContentDetail {
  const ExchangeContentDetail({
    required this.state,
    required this.mode,
    required this.recordedAt,
    required this.expiresAt,
    required this.requestProjection,
    required this.agentConversation,
    required this.request,
    required this.response,
    this.page,
  });

  factory ExchangeContentDetail.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final state = requireString(value, 'state', path);
    if (state == 'not_recorded') {
      requireFields(value, path, required: const {'state'});
      return const ExchangeContentDetail(
        state: 'not_recorded',
        mode: null,
        recordedAt: null,
        expiresAt: null,
        requestProjection: null,
        agentConversation: null,
        request: null,
        response: null,
      );
    }
    if (state != 'recorded') {
      throw ControlContractException('$path content state is unsupported');
    }
    requireFields(
      value,
      path,
      required: const {
        'state',
        'mode',
        'recordedAt',
        'expiresAt',
        'requestProjection',
        'request',
      },
      optional: const {'agentConversation', 'response', 'page'},
    );
    final mode = requireString(value, 'mode', path);
    final recordedAt = requireTimestamp(value, 'recordedAt', path);
    final expiresAt = requireTimestamp(value, 'expiresAt', path);
    final projection = ExchangeRequestProjection.fromJson(
      value['requestProjection'],
      '$path.requestProjection',
    );
    final request = ExchangeRequest.fromJson(value['request'], '$path.request');
    final page = value['page'] == null
        ? null
        : ExchangeContentPaging.fromJson(value['page'], '$path.page');
    final expectedMessages = projection.view != 'incremental'
        ? projection.totalMessageCount
        : projection.totalMessageCount - projection.inheritedMessageCount;
    if (!const {'full', 'metadata_only'}.contains(mode) ||
        !expiresAt.isAfter(recordedAt) ||
        (page == null
            ? request.messages.length != expectedMessages
            : request.messages.length > 24 ||
                  page.requestOffset <
                      projection.totalMessageCount - expectedMessages ||
                  page.requestOffset + request.messages.length >
                      projection.totalMessageCount)) {
      throw ControlContractException('$path recorded content is inconsistent');
    }
    return ExchangeContentDetail(
      state: state,
      mode: mode,
      recordedAt: recordedAt,
      expiresAt: expiresAt,
      requestProjection: projection,
      page: page,
      agentConversation: value['agentConversation'] == null
          ? null
          : AgentConversationProjection.fromJson(
              value['agentConversation'],
              '$path.agentConversation',
            ),
      request: request,
      response: value['response'] == null
          ? null
          : ExchangeResponse.fromJson(value['response'], '$path.response'),
    );
  }

  final String state;
  final String? mode;
  final DateTime? recordedAt;
  final DateTime? expiresAt;
  final ExchangeRequestProjection? requestProjection;
  final AgentConversationProjection? agentConversation;
  final ExchangeRequest? request;
  final ExchangeResponse? response;
  final ExchangeContentPaging? page;
}

/// What one message script did to a request or to its response. It carries
/// counts and names only, never message content.
final class ScriptOutcome {
  const ScriptOutcome({
    required this.scriptId,
    required this.revision,
    required this.name,
    required this.stage,
    required this.outcome,
    required this.blockReason,
    required this.applications,
    required this.changed,
    required this.headersChanged,
    required this.bodyChanged,
    required this.bytesBefore,
    required this.bytesAfter,
  });

  factory ScriptOutcome.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'stage',
        'outcome',
        'applications',
        'changed',
        'headersChanged',
        'bodyChanged',
        'bytesBefore',
        'bytesAfter',
      },
      optional: const {'scriptId', 'revision', 'name', 'blockReason'},
    );
    final stage = requireString(value, 'stage', path);
    final outcome = requireString(value, 'outcome', path);
    if (!const {'request', 'response'}.contains(stage) ||
        !const {
          'unchanged',
          'changed',
          'blocked',
          'failed',
        }.contains(outcome)) {
      throw ControlContractException('$path script outcome is not recognised');
    }
    return ScriptOutcome(
      scriptId: optionalString(value, 'scriptId', path),
      revision: optionalInteger(value, 'revision', path),
      name: optionalString(value, 'name', path),
      stage: stage,
      outcome: outcome,
      blockReason: optionalString(value, 'blockReason', path),
      applications: requireInteger(value, 'applications', path),
      changed: requireInteger(value, 'changed', path),
      headersChanged: requireBoolean(value, 'headersChanged', path),
      bodyChanged: requireBoolean(value, 'bodyChanged', path),
      bytesBefore: requireInteger(value, 'bytesBefore', path),
      bytesAfter: requireInteger(value, 'bytesAfter', path),
    );
  }

  /// Script outcomes describe a request; they never decide whether the
  /// request itself can be shown. A list this build cannot read is dropped.
  static List<ScriptOutcome> listFromJson(Object? json, String path) {
    if (json == null) return const [];
    try {
      return requireList(json, path).indexed
          .map(
            (entry) => ScriptOutcome.fromJson(entry.$2, '$path[${entry.$1}]'),
          )
          .toList(growable: false);
    } on ControlContractException {
      return const [];
    }
  }

  final String? scriptId;
  final int? revision;
  final String? name;
  final String stage;
  final String outcome;
  final String? blockReason;
  final int applications;
  final int changed;
  final bool headersChanged;
  final bool bodyChanged;
  final int bytesBefore;
  final int bytesAfter;

  bool get isRequestStage => stage == 'request';
  bool get blocked => outcome == 'blocked';
  bool get failed => outcome == 'failed';
  bool get changedMessage => outcome == 'changed';
}

/// What message scripts did to recent requests, from the Runtime's request
/// records. Counts requests: a script that ran on both the request and the
/// response of one request counts once, with its most severe outcome.
final class ScriptActivity {
  const ScriptActivity({
    required this.since,
    required this.coveredFrom,
    required this.generatedAt,
    required this.requests,
    required this.truncated,
    required this.scripts,
  });

  factory ScriptActivity.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'since',
        'coveredFrom',
        'generatedAt',
        'requests',
        'truncated',
        'scripts',
      },
    );
    final since = requireTimestamp(value, 'since', path);
    final coveredFrom = requireTimestamp(value, 'coveredFrom', path);
    if (coveredFrom.isBefore(since)) {
      throw ControlContractException('$path covers more than it was asked');
    }
    return ScriptActivity(
      since: since,
      coveredFrom: coveredFrom,
      generatedAt: requireTimestamp(value, 'generatedAt', path),
      requests: requireInteger(value, 'requests', path),
      truncated: requireBoolean(value, 'truncated', path),
      scripts: requireList(value['scripts'], '$path.scripts').indexed
          .map(
            (entry) =>
                ScriptTally.fromJson(entry.$2, '$path.scripts[${entry.$1}]'),
          )
          .toList(growable: false),
    );
  }

  final DateTime since;

  /// Later than [since] when the read bound was reached first.
  final DateTime coveredFrom;
  final DateTime generatedAt;
  final int requests;
  final bool truncated;
  final List<ScriptTally> scripts;

  ScriptTally? forScript(String scriptId) =>
      scripts.where((tally) => tally.scriptId == scriptId).firstOrNull;
}

final class ScriptTally {
  const ScriptTally({
    required this.scriptId,
    required this.name,
    required this.revision,
    required this.requests,
    required this.changed,
    required this.blocked,
    required this.failed,
    required this.blockReasons,
  });

  factory ScriptTally.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'scriptId',
        'requests',
        'changed',
        'blocked',
        'failed',
        'blockReasons',
      },
      optional: const {'name', 'revision'},
    );
    final requests = requireInteger(value, 'requests', path, minimum: 1);
    final changed = requireInteger(value, 'changed', path);
    final blocked = requireInteger(value, 'blocked', path);
    final failed = requireInteger(value, 'failed', path);
    if (changed + blocked + failed > requests) {
      throw ControlContractException('$path counts exceed its requests');
    }
    return ScriptTally(
      scriptId: requireString(value, 'scriptId', path),
      name: optionalString(value, 'name', path),
      revision: optionalInteger(value, 'revision', path),
      requests: requests,
      changed: changed,
      blocked: blocked,
      failed: failed,
      blockReasons: requireList(value['blockReasons'], '$path.blockReasons')
          .indexed
          .map((entry) {
            final reason = requireObject(
              entry.$2,
              '$path.blockReasons[${entry.$1}]',
            );
            final at = '$path.blockReasons[${entry.$1}]';
            requireFields(reason, at, required: const {'reason', 'count'});
            return (
              reason: requireString(reason, 'reason', at),
              count: requireInteger(reason, 'count', at, minimum: 1),
            );
          })
          .toList(growable: false),
    );
  }

  final String scriptId;
  final String? name;
  final int? revision;
  final int requests;
  final int changed;
  final int blocked;
  final int failed;
  final List<({String reason, int count})> blockReasons;
}

final class ExchangeProcessingTrace {
  const ExchangeProcessingTrace({
    required this.egressProxyId,
    required this.pluginRunIds,
    required this.attempts,
    required this.result,
    this.scripts = const [],
  });

  factory ExchangeProcessingTrace.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'pluginRunIds', 'attempts', 'result'},
      optional: const {'egressProxyId', 'scripts'},
    );
    final rawAttempts = requireList(value['attempts'], '$path.attempts');
    return ExchangeProcessingTrace(
      egressProxyId: optionalString(value, 'egressProxyId', path),
      pluginRunIds: requireStringList(value, 'pluginRunIds', path),
      attempts: rawAttempts.indexed
          .map(
            (entry) => EgressAttemptRecord.fromJson(
              entry.$2,
              '$path.attempts[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      result: requireString(value, 'result', path),
      scripts: ScriptOutcome.listFromJson(value['scripts'], '$path.scripts'),
    );
  }

  final List<ScriptOutcome> scripts;
  final String? egressProxyId;
  final List<String> pluginRunIds;
  final List<EgressAttemptRecord> attempts;
  final String result;
}

final class ExchangeDetail {
  const ExchangeDetail({
    required this.id,
    required this.status,
    required this.environment,
    required this.parentRefs,
    required this.diagnosis,
    required this.processingTrace,
    required this.content,
    this.clientIdentity,
  });

  factory ExchangeDetail.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'status',
        'environment',
        'parentRefs',
        'processingTrace',
        'content',
      },
      optional: const {'diagnosis', 'clientIdentity'},
    );
    final id = requireString(value, 'id', path);
    final status = requireString(value, 'status', path);
    final parents = ActivityParentRefs.fromJson(
      value['parentRefs'],
      '$path.parentRefs',
    );
    final trace = ExchangeProcessingTrace.fromJson(
      value['processingTrace'],
      '$path.processingTrace',
    );
    if (!const {
          'pending',
          'succeeded',
          'failed',
          'canceled',
        }.contains(status) ||
        parents.exchangeId != id ||
        trace.attempts.any((attempt) => attempt.exchangeId != id)) {
      throw ControlContractException('$path Exchange evidence is inconsistent');
    }
    final content = ExchangeContentDetail.fromJson(
      value['content'],
      '$path.content',
    );
    _requireDeferredOwners(
      [
        ...?content.request?.system,
        for (final message
            in content.request?.messages ?? const <ExchangeContentMessage>[])
          ...message.blocks,
        ...?content.response?.blocks,
      ],
      id,
      path,
    );
    return ExchangeDetail(
      id: id,
      status: status,
      environment: FrozenEnvironmentRef.fromJson(
        value['environment'],
        '$path.environment',
      ),
      parentRefs: parents,
      diagnosis: value['diagnosis'] == null
          ? null
          : ExchangeDiagnosis.fromJson(value['diagnosis'], '$path.diagnosis'),
      processingTrace: trace,
      content: content,
      clientIdentity: value['clientIdentity'] == null
          ? null
          : AgentClientIdentity.fromJson(
              value['clientIdentity'],
              '$path.clientIdentity',
            ),
    );
  }

  final String id;
  final String status;
  final FrozenEnvironmentRef environment;
  final ActivityParentRefs parentRefs;
  final ExchangeDiagnosis? diagnosis;
  final ExchangeProcessingTrace processingTrace;
  final ExchangeContentDetail content;
  final AgentClientIdentity? clientIdentity;
}

final class ApprovalChoice {
  const ApprovalChoice({
    required this.decision,
    required this.scope,
    required this.labelKey,
  });

  factory ApprovalChoice.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'decision', 'scope', 'labelKey'},
    );
    final decision = requireString(value, 'decision', path);
    final scope = requireString(value, 'scope', path);
    if (!const {'allow-once', 'deny'}.contains(decision) ||
        !const {'request', 'host_port'}.contains(scope)) {
      throw ControlContractException('$path choice is unsupported');
    }
    return ApprovalChoice(
      decision: decision,
      scope: scope,
      labelKey: _requireApprovalIdentity(value, 'labelKey', path),
    );
  }

  final String decision;
  final String scope;
  final String labelKey;
}

final class ApprovalTarget {
  const ApprovalTarget({required this.host, required this.port});

  factory ApprovalTarget.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(value, path, required: const {'host', 'port'});
    final port = requireInteger(value, 'port', path, minimum: 1);
    final host = requireString(value, 'host', path);
    if (port > 65535 ||
        host.trim() != host ||
        utf8.encode(host).length > 1024 ||
        RegExp(r'[\s/?#@]').hasMatch(host)) {
      throw ControlContractException('$path.port exceeds 65535');
    }
    return ApprovalTarget(host: host, port: port);
  }

  final String host;
  final int port;
}

final class ApprovalRecord {
  const ApprovalRecord({
    required this.id,
    required this.revision,
    required this.kind,
    required this.state,
    required this.risk,
    required this.titleKey,
    required this.summaryKey,
    required this.aggregateKey,
    required this.exchangeId,
    required this.environmentId,
    required this.environmentRevision,
    required this.environmentDigest,
    required this.routeId,
    required this.routeRevision,
    required this.target,
    required this.subjectRefs,
    required this.subjectLabels,
    this.sourceLabels = const [],
    this.sessionKeys = const [],
    required this.requestCount,
    required this.waiterCount,
    required this.choices,
    required this.createdAt,
    required this.expiresAt,
    required this.resolvedAt,
    required this.decision,
    required this.decisionScope,
    required this.terminalReason,
  });

  factory ApprovalRecord.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'revision',
        'kind',
        'state',
        'risk',
        'titleKey',
        'summaryKey',
        'aggregateKey',
        'subjectRefs',
        'subjectLabels',
        'requestCount',
        'waiterCount',
        'choices',
        'createdAt',
        'expiresAt',
      },
      optional: const {
        'exchangeId',
        'environmentId',
        'environmentRevision',
        'environmentDigest',
        'routeId',
        'routeRevision',
        'target',
        'sourceLabels',
        'sessionKeys',
        'resolvedAt',
        'decision',
        'decisionScope',
        'terminalReason',
      },
    );
    final kind = requireString(value, 'kind', path);
    final presentation = _approvalPresentation(kind, path);
    final state = requireString(value, 'state', path);
    if (!const {
      'pending',
      'allowed',
      'denied',
      'canceled',
      'expired',
    }.contains(state)) {
      throw ControlContractException('$path.state is unsupported');
    }
    final risk = _requireApprovalIdentity(value, 'risk', path);
    final titleKey = _requireApprovalIdentity(value, 'titleKey', path);
    final summaryKey = _requireApprovalIdentity(value, 'summaryKey', path);
    if (risk != presentation.risk ||
        titleKey != presentation.titleKey ||
        summaryKey != presentation.summaryKey) {
      throw ControlContractException('$path presentation is inconsistent');
    }

    final exchangeId = _optionalApprovalIdentity(value, 'exchangeId', path);
    final environmentId = _optionalApprovalResourceId(
      value,
      'environmentId',
      path,
    );
    final environmentRevision = optionalInteger(
      value,
      'environmentRevision',
      path,
      minimum: 1,
    );
    final environmentDigest = optionalString(value, 'environmentDigest', path);
    final routeId = _optionalApprovalResourceId(value, 'routeId', path);
    final routeRevision = optionalInteger(
      value,
      'routeRevision',
      path,
      minimum: 1,
    );
    final binding = <Object?>[
      exchangeId,
      environmentId,
      environmentRevision,
      environmentDigest,
      routeId,
      routeRevision,
    ];
    final hasBinding = binding.any((field) => field != null);
    if ((hasBinding && binding.any((field) => field == null)) ||
        (environmentDigest != null &&
            !_digestPattern.hasMatch(environmentDigest)) ||
        (kind == 'tool_intent' && !hasBinding)) {
      throw ControlContractException(
        '$path frozen Environment route binding is incomplete',
      );
    }

    final target = value['target'] == null
        ? null
        : ApprovalTarget.fromJson(value['target'], '$path.target');
    if ((kind == 'network_ask') != (target != null)) {
      throw ControlContractException('$path target does not match its kind');
    }

    final subjectRefs = _requireApprovalIdentityList(
      value,
      'subjectRefs',
      path,
      maximumItems: 128,
    );
    final subjectLabels = _requireApprovalIdentityList(
      value,
      'subjectLabels',
      path,
      maximumItems: 128,
    );
    if (subjectRefs.isEmpty || subjectRefs.length != subjectLabels.length) {
      throw ControlContractException('$path subject evidence is inconsistent');
    }
    final sourceLabels = _optionalApprovalIdentityList(
      value,
      'sourceLabels',
      path,
      maximumItems: 128,
    );
    final sessionKeys = _optionalApprovalIdentityList(
      value,
      'sessionKeys',
      path,
      maximumItems: 128,
    );

    final choices = requireList(value['choices'], '$path.choices');
    if (choices.isEmpty || choices.length > 8) {
      throw ControlContractException('$path choices are invalid');
    }
    final parsedChoices = choices.indexed
        .map(
          (entry) =>
              ApprovalChoice.fromJson(entry.$2, '$path.choices[${entry.$1}]'),
        )
        .toList(growable: false);
    final offered = <String, String>{
      for (final choice in parsedChoices)
        '${choice.decision}\u0000${choice.scope}': choice.labelKey,
    };
    if (offered.length != parsedChoices.length ||
        offered.length != presentation.choices.length ||
        presentation.choices.entries.any(
          (entry) => offered[entry.key] != entry.value,
        )) {
      throw ControlContractException('$path choices are inconsistent');
    }

    final requestCount = requireInteger(
      value,
      'requestCount',
      path,
      minimum: 1,
    );
    final waiterCount = requireInteger(value, 'waiterCount', path, minimum: 1);
    final createdAt = requireTimestamp(value, 'createdAt', path);
    final expiresAt = requireTimestamp(value, 'expiresAt', path);
    final resolvedAt = optionalTimestamp(value, 'resolvedAt', path);
    final decision = optionalString(value, 'decision', path);
    final decisionScope = optionalString(value, 'decisionScope', path);
    final terminalReason = _optionalApprovalIdentity(
      value,
      'terminalReason',
      path,
    );
    final scopeSupported =
        decisionScope == null ||
        decisionScope == 'request' ||
        kind == 'network_ask' && decisionScope == 'host_port';
    final stateConsistent = switch (state) {
      'pending' =>
        resolvedAt == null &&
            decision == null &&
            decisionScope == null &&
            terminalReason == null,
      'allowed' =>
        resolvedAt != null &&
            decision == 'allow-once' &&
            decisionScope != null &&
            terminalReason == null,
      'denied' =>
        resolvedAt != null &&
            decision == 'deny' &&
            decisionScope != null &&
            terminalReason != null,
      'canceled' || 'expired' =>
        resolvedAt != null &&
            decision == null &&
            decisionScope == null &&
            terminalReason != null,
      _ => false,
    };
    if (waiterCount > requestCount ||
        !expiresAt.isAfter(createdAt) ||
        resolvedAt != null && resolvedAt.isBefore(createdAt) ||
        !scopeSupported ||
        !stateConsistent) {
      throw ControlContractException(
        '$path lifecycle evidence is inconsistent',
      );
    }

    return ApprovalRecord(
      id: _requireResourceId(value, 'id', path),
      revision: requireInteger(value, 'revision', path, minimum: 1),
      kind: kind,
      state: state,
      risk: risk,
      titleKey: titleKey,
      summaryKey: summaryKey,
      aggregateKey: _requireApprovalIdentity(value, 'aggregateKey', path),
      exchangeId: exchangeId,
      environmentId: environmentId,
      environmentRevision: environmentRevision,
      environmentDigest: environmentDigest,
      routeId: routeId,
      routeRevision: routeRevision,
      target: target,
      subjectRefs: List.unmodifiable(subjectRefs),
      subjectLabels: List.unmodifiable(subjectLabels),
      sourceLabels: List.unmodifiable(sourceLabels),
      sessionKeys: List.unmodifiable(sessionKeys),
      requestCount: requestCount,
      waiterCount: waiterCount,
      choices: List.unmodifiable(parsedChoices),
      createdAt: createdAt,
      expiresAt: expiresAt,
      resolvedAt: resolvedAt,
      decision: decision,
      decisionScope: decisionScope,
      terminalReason: terminalReason,
    );
  }

  final String id;
  final int revision;
  final String kind;
  final String state;
  final String risk;
  final String titleKey;
  final String summaryKey;
  final String aggregateKey;
  final String? exchangeId;
  final String? environmentId;
  final int? environmentRevision;
  final String? environmentDigest;
  final String? routeId;
  final int? routeRevision;
  final ApprovalTarget? target;
  final List<String> subjectRefs;
  final List<String> subjectLabels;
  final List<String> sourceLabels;
  final List<String> sessionKeys;
  final int requestCount;
  final int waiterCount;
  final List<ApprovalChoice> choices;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? resolvedAt;
  final String? decision;
  final String? decisionScope;
  final String? terminalReason;
}

typedef _ApprovalPresentation = ({
  String risk,
  String titleKey,
  String summaryKey,
  Map<String, String> choices,
});

_ApprovalPresentation _approvalPresentation(String kind, String path) =>
    switch (kind) {
      'tool_intent' => (
        risk: 'high',
        titleKey: 'approval.toolIntent.title',
        summaryKey: 'approval.toolIntent.summary',
        choices: const {
          'allow-once\u0000request': 'approval.toolIntent.choice.allowOnce',
          'deny\u0000request': 'approval.toolIntent.choice.deny',
        },
      ),
      'network_ask' => (
        risk: 'medium',
        titleKey: 'approval.networkAsk.title',
        summaryKey: 'approval.networkAsk.summary',
        choices: const {
          'allow-once\u0000request': 'approval.networkAsk.choice.allowOnce',
          'allow-once\u0000host_port':
              'approval.networkAsk.choice.allowHostPort',
          'deny\u0000request': 'approval.networkAsk.choice.denyOnce',
          'deny\u0000host_port': 'approval.networkAsk.choice.denyHostPort',
        },
      ),
      'client_root_ask' => (
        risk: 'high',
        titleKey: 'approval.clientRootAsk.title',
        summaryKey: 'approval.clientRootAsk.summary',
        choices: const {
          'allow-once\u0000request': 'approval.clientRootAsk.choice.allowOnce',
          'deny\u0000request': 'approval.clientRootAsk.choice.denyOnce',
        },
      ),
      _ => throw ControlContractException('$path.kind is unsupported'),
    };

String _requireApprovalIdentity(JsonObject value, String key, String path) {
  final field = requireString(value, key, path);
  if (field.trim() != field ||
      utf8.encode(field).length > 512 ||
      _containsControlCharacter(field)) {
    throw ControlContractException('$path.$key must be a bounded identity');
  }
  return field;
}

String? _optionalApprovalIdentity(JsonObject value, String key, String path) {
  if (value[key] == null) return null;
  return _requireApprovalIdentity(value, key, path);
}

String? _optionalApprovalResourceId(JsonObject value, String key, String path) {
  if (value[key] == null) return null;
  return _requireResourceId(value, key, path);
}

List<String> _optionalApprovalIdentityList(
  JsonObject value,
  String key,
  String path, {
  required int maximumItems,
}) {
  if (value[key] == null) return const [];
  return _requireApprovalIdentityList(
    value,
    key,
    path,
    maximumItems: maximumItems,
  );
}

List<String> _requireApprovalIdentityList(
  JsonObject value,
  String key,
  String path, {
  required int maximumItems,
}) {
  final items = requireList(value[key], '$path.$key');
  if (items.length > maximumItems) {
    throw ControlContractException('$path.$key has too many items');
  }
  return items.indexed
      .map((entry) {
        final item = entry.$2;
        if (item is! String) {
          throw ControlContractException('$path.$key[${entry.$1}] is invalid');
        }
        return _requireApprovalIdentity(
          <String, Object?>{'value': item},
          'value',
          '$path.$key[${entry.$1}]',
        );
      })
      .toList(growable: false);
}

final class ConnectionRecord {
  const ConnectionRecord({
    this.inspectionPurpose,
    required this.sequence,
    required this.connectionId,
    required this.sourceLabel,
    required this.sourceConfidence,
    required this.environmentId,
    required this.environmentName,
    required this.requestedHost,
    required this.observedSni,
    required this.routeHost,
    required this.ip,
    required this.port,
    required this.decision,
    required this.ruleId,
    required this.egressScope,
    required this.egressSource,
    required this.decryption,
    required this.phase,
    required this.bytesUp,
    required this.bytesDown,
    required this.startedAt,
    required this.endedAt,
    required this.outcome,
    required this.errorClass,
  });

  factory ConnectionRecord.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final inspectionPurpose = optionalString(value, 'inspectionPurpose', path);
    if (inspectionPurpose != null &&
        (inspectionPurpose != 'client_tools' ||
            value['decryption'] != 'mitm' ||
            value['decision'] != 'allow' ||
            value.containsKey('clientEndpointId') ||
            value.containsKey('clientEndpointRevision'))) {
      throw ControlContractException('$path.inspectionPurpose is invalid');
    }
    if (inspectionPurpose != null) {
      requireString(value, 'environmentId', path);
      requireString(value, 'environmentName', path);
      requireInteger(value, 'environmentRevision', path, minimum: 1);
    }
    final port = requireInteger(value, 'port', path, minimum: 1);
    if (port > 65535) {
      throw ControlContractException('$path.port exceeds 65535');
    }
    return ConnectionRecord(
      inspectionPurpose: inspectionPurpose,
      sequence: requireInteger(value, 'sequence', path, minimum: 1),
      connectionId: requireString(value, 'connectionId', path),
      sourceLabel: optionalString(value, 'sourceLabel', path),
      sourceConfidence: requireString(value, 'sourceConfidence', path),
      environmentId: optionalString(value, 'environmentId', path),
      environmentName: optionalString(value, 'environmentName', path),
      requestedHost: requireString(value, 'requestedHost', path),
      observedSni: optionalString(value, 'observedSni', path),
      routeHost: optionalString(value, 'routeHost', path),
      ip: optionalString(value, 'ip', path),
      port: port,
      decision: optionalString(value, 'decision', path),
      ruleId: optionalString(value, 'ruleId', path),
      egressScope: optionalString(value, 'egressScope', path),
      egressSource: optionalString(value, 'egressSource', path),
      decryption: requireString(value, 'decryption', path),
      phase: requireString(value, 'phase', path),
      bytesUp: requireInteger(value, 'bytesUp', path),
      bytesDown: requireInteger(value, 'bytesDown', path),
      startedAt: requireTimestamp(value, 'startedAt', path),
      endedAt: optionalTimestamp(value, 'endedAt', path),
      outcome: optionalString(value, 'outcome', path),
      errorClass: optionalString(value, 'errorClass', path),
    );
  }

  final int sequence;
  final String connectionId;
  final String? inspectionPurpose;
  final String? sourceLabel;
  final String sourceConfidence;
  final String? environmentId;
  final String? environmentName;
  final String requestedHost;
  final String? observedSni;
  final String? routeHost;
  final String? ip;
  final int port;
  final String? decision;
  final String? ruleId;
  final String? egressScope;
  final String? egressSource;
  final String decryption;
  final String phase;
  final int bytesUp;
  final int bytesDown;
  final DateTime startedAt;
  final DateTime? endedAt;
  final String? outcome;
  final String? errorClass;
}

final class ConnectionPage {
  const ConnectionPage({required this.items, required this.nextCursor});

  final List<ConnectionRecord> items;
  final String? nextCursor;
}

final class EgressAttemptRecord {
  const EgressAttemptRecord({
    required this.sequence,
    required this.id,
    required this.connectionId,
    required this.purpose,
    required this.payloadClass,
    required this.parentKind,
    required this.parentId,
    required this.exchangeId,
    required this.caller,
    required this.callerId,
    required this.targetOrigin,
    required this.authority,
    required this.policyId,
    required this.policyRevision,
    required this.ruleId,
    required this.proxyId,
    this.proxyRevision,
    this.accountId,
    this.accountSettingsRevision,
    required this.reusedTransport,
    required this.startedAt,
    required this.terminal,
    required this.outcome,
    required this.errorClass,
    required this.bytesOut,
    required this.bytesIn,
    required this.completedAt,
  });

  factory EgressAttemptRecord.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final parent = requireObject(value['parent'], '$path.parent');
    final decision = requireObject(value['decision'], '$path.decision');
    final accountId = optionalString(decision, 'accountId', '$path.decision');
    final accountSettingsRevision = optionalInteger(
      decision,
      'accountSettingsRevision',
      '$path.decision',
      minimum: 1,
    );
    final proxyRevision = optionalInteger(
      decision,
      'proxyRevision',
      '$path.decision',
      minimum: 1,
    );
    if ((accountId == null) != (accountSettingsRevision == null) ||
        (accountId != null && proxyRevision == null)) {
      throw ControlContractException(
        '$path account egress evidence is incomplete',
      );
    }
    final reusedTransport = requireBoolean(value, 'reusedTransport', path);
    final terminal = requireBoolean(value, 'terminal', path);
    final completedAt = optionalTimestamp(value, 'completedAt', path);
    if (terminal != (completedAt != null)) {
      throw ControlContractException('$path terminal evidence is inconsistent');
    }
    return EgressAttemptRecord(
      sequence: requireInteger(value, 'sequence', path, minimum: 1),
      id: requireString(value, 'id', path),
      connectionId: optionalString(value, 'connectionId', path),
      purpose: requireString(value, 'purpose', path),
      payloadClass: requireString(value, 'payloadClass', path),
      parentKind: requireString(parent, 'kind', '$path.parent'),
      parentId: optionalString(parent, 'id', '$path.parent'),
      exchangeId: optionalString(parent, 'exchangeId', '$path.parent'),
      caller: requireString(value, 'caller', path),
      callerId: optionalString(value, 'callerId', path),
      targetOrigin: requireString(value, 'targetOrigin', path),
      authority: requireString(decision, 'authority', '$path.decision'),
      policyId: optionalString(decision, 'policyId', '$path.decision'),
      policyRevision: requireInteger(
        decision,
        'policyRevision',
        '$path.decision',
        minimum: 1,
      ),
      ruleId: optionalString(decision, 'ruleId', '$path.decision'),
      proxyId: optionalString(decision, 'proxyId', '$path.decision'),
      proxyRevision: proxyRevision,
      accountId: accountId,
      accountSettingsRevision: accountSettingsRevision,
      reusedTransport: reusedTransport,
      startedAt: requireTimestamp(value, 'startedAt', path),
      terminal: terminal,
      outcome: optionalString(value, 'outcome', path),
      errorClass: optionalString(value, 'errorClass', path),
      bytesOut: requireInteger(value, 'bytesOut', path),
      bytesIn: requireInteger(value, 'bytesIn', path),
      completedAt: completedAt,
    );
  }

  final int sequence;
  final String id;
  final String? connectionId;
  final String purpose;
  final String payloadClass;
  final String parentKind;
  final String? parentId;
  final String? exchangeId;
  final String caller;
  final String? callerId;
  final String targetOrigin;
  final String authority;
  final String? policyId;
  final int policyRevision;
  final String? ruleId;
  final String? proxyId;
  final int? proxyRevision;
  final String? accountId;
  final int? accountSettingsRevision;
  final bool reusedTransport;
  final DateTime startedAt;
  final bool terminal;
  final String? outcome;
  final String? errorClass;
  final int bytesOut;
  final int bytesIn;
  final DateTime? completedAt;
}

final class EgressAttemptPage {
  const EgressAttemptPage({required this.items, required this.nextCursor});

  final List<EgressAttemptRecord> items;
  final String? nextCursor;
}

final class ConnectionRule {
  const ConnectionRule({
    required this.id,
    required this.priority,
    required this.decision,
    required this.match,
    required this.host,
    required this.port,
  });

  factory ConnectionRule.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final match = requireString(value, 'match', path);
    final host = optionalString(value, 'host', path);
    final port = optionalInteger(value, 'port', path, minimum: 1);
    if (!const {'exact_host', 'exact_host_port'}.contains(match) ||
        host == null ||
        (match == 'exact_host' && port != null) ||
        (match == 'exact_host_port' && (port == null || port > 65535))) {
      throw ControlContractException('$path match authority is invalid');
    }
    return ConnectionRule(
      id: requireString(value, 'id', path),
      priority: requireInteger(value, 'priority', path),
      decision: requireString(value, 'decision', path),
      match: match,
      host: host,
      port: port,
    );
  }

  final String id;
  final int priority;
  final String decision;
  final String match;
  final String host;
  final int? port;

  JsonObject toJson() => {
    'id': id,
    'priority': priority,
    'decision': decision,
    'match': match,
    'host': host,
    if (port != null) 'port': port,
  };
}

final class ConnectionRuleSet {
  const ConnectionRuleSet({
    required this.revision,
    required this.rules,
    required this.mode,
  });

  factory ConnectionRuleSet.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    final mode = requireString(value, 'mode', path);
    if (!const {'monitor', 'ask_unknown', 'deny_unknown'}.contains(mode)) {
      throw ControlContractException('$path.mode is unsupported');
    }
    final rules = requireList(value['rules'], '$path.rules');
    return ConnectionRuleSet(
      revision: requireInteger(value, 'revision', path, minimum: 1),
      rules: rules.indexed
          .map(
            (entry) =>
                ConnectionRule.fromJson(entry.$2, '$path.rules[${entry.$1}]'),
          )
          .toList(growable: false),
      mode: mode,
    );
  }

  final int revision;
  final List<ConnectionRule> rules;
  final String mode;
}

final class NetworkData {
  const NetworkData({
    required this.approvals,
    required this.connections,
    required this.egressAttempts,
    required this.rules,
  });

  final List<ApprovalRecord> approvals;
  final ConnectionPage connections;
  final EgressAttemptPage egressAttempts;
  final ConnectionRuleSet rules;
}

final class ManualCaptureRoot {
  const ManualCaptureRoot({
    required this.kind,
    required this.derSha256,
    required this.fingerprint,
    required this.pemPath,
  });

  factory ManualCaptureRoot.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'kind', 'derSha256', 'fingerprint'},
      optional: const {'pemPath'},
    );
    final kind = requireString(value, 'kind', path);
    final digest = requireString(value, 'derSha256', path);
    final pemPath = optionalString(value, 'pemPath', path);
    if (!const {'local_path', 'server_download'}.contains(kind) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
        (kind == 'local_path'
            ? pemPath == null ||
                  !pemPath.startsWith('/') ||
                  pemPath.contains('\u0000')
            : pemPath != null)) {
      throw ControlContractException('$path Root evidence is invalid');
    }
    return ManualCaptureRoot(
      kind: kind,
      derSha256: digest,
      fingerprint: requireString(value, 'fingerprint', path),
      pemPath: pemPath,
    );
  }

  final String kind;
  final String derSha256;
  final String fingerprint;
  final String? pemPath;
}

final class ManualCaptureContext {
  const ManualCaptureContext({
    required this.confirmationToken,
    required this.proxyAddress,
    required this.environmentId,
    required this.environmentRevision,
    required this.environmentDigest,
    required this.launchAuthorityDigest,
    required this.protectedAuthorities,
    required this.managedCredentialAuthorities,
    required this.defaultTemporarySeconds,
    required this.maxTemporarySeconds,
    required this.root,
    this.socksAddress,
  });

  factory ManualCaptureContext.fromJson(
    Object? json,
    String path, {
    required String expectedEnvironmentId,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'confirmationToken',
        'proxyAddress',
        'environmentId',
        'environmentRevision',
        'environmentDigest',
        'launchAuthorityDigest',
        'protectedAuthorities',
        'managedCredentialAuthorities',
        'defaultTemporarySeconds',
        'maxTemporarySeconds',
      },
      optional: const {'root', 'socksAddress'},
    );
    final confirmationToken = requireString(value, 'confirmationToken', path);
    final proxyAddress = requireString(value, 'proxyAddress', path);
    final environmentDigest = requireString(value, 'environmentDigest', path);
    final launchAuthorityDigest = requireString(
      value,
      'launchAuthorityDigest',
      path,
    );
    final defaultTemporarySeconds = requireInteger(
      value,
      'defaultTemporarySeconds',
      path,
      minimum: 1,
    );
    final maxTemporarySeconds = requireInteger(
      value,
      'maxTemporarySeconds',
      path,
      minimum: 1,
    );
    if (!RegExp(r'^ctx_[A-Za-z0-9_-]{43}$').hasMatch(confirmationToken) ||
        !_validManualProxyAddress(proxyAddress) ||
        requireString(value, 'environmentId', path) != expectedEnvironmentId ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(environmentDigest) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(launchAuthorityDigest) ||
        defaultTemporarySeconds > maxTemporarySeconds) {
      throw ControlContractException('$path capture context is inconsistent');
    }
    return ManualCaptureContext(
      confirmationToken: confirmationToken,
      proxyAddress: proxyAddress,
      socksAddress: _optionalSocksAddress(value, path),
      environmentId: expectedEnvironmentId,
      environmentRevision: requireInteger(
        value,
        'environmentRevision',
        path,
        minimum: 1,
      ),
      environmentDigest: environmentDigest,
      launchAuthorityDigest: launchAuthorityDigest,
      protectedAuthorities: requireStringList(
        value,
        'protectedAuthorities',
        path,
      ),
      managedCredentialAuthorities: requireStringList(
        value,
        'managedCredentialAuthorities',
        path,
      ),
      defaultTemporarySeconds: defaultTemporarySeconds,
      maxTemporarySeconds: maxTemporarySeconds,
      root: value['root'] == null
          ? null
          : ManualCaptureRoot.fromJson(value['root'], '$path.root'),
    );
  }

  final String confirmationToken;
  final String? socksAddress;
  final String proxyAddress;
  final String environmentId;
  final int environmentRevision;
  final String environmentDigest;
  final String launchAuthorityDigest;
  final List<String> protectedAuthorities;
  final List<String> managedCredentialAuthorities;
  final int defaultTemporarySeconds;
  final int maxTemporarySeconds;
  final ManualCaptureRoot? root;
}

final class ManualCaptureRecord {
  const ManualCaptureRecord({
    required this.id,
    required this.displayName,
    required this.clientClass,
    required this.lifetime,
    required this.state,
    required this.observation,
    required this.createdAt,
    required this.updatedAt,
    required this.expiresAt,
    required this.lastObservedAt,
  });

  factory ManualCaptureRecord.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'id',
        'displayName',
        'clientClass',
        'lifetime',
        'state',
        'observation',
        'createdAt',
        'updatedAt',
      },
      optional: const {'expiresAt', 'lastObservedAt'},
    );
    final clientClass = requireString(value, 'clientClass', path);
    final lifetime = requireString(value, 'lifetime', path);
    final state = requireString(value, 'state', path);
    final observation = requireString(value, 'observation', path);
    final expiresAt = optionalTimestamp(value, 'expiresAt', path);
    if (!const {'cli', 'desktop_app', 'other'}.contains(clientClass) ||
        !const {'temporary', 'until_revoked'}.contains(lifetime) ||
        !const {'active', 'revoked', 'expired'}.contains(state) ||
        !const {'waiting_for_traffic', 'observed'}.contains(observation) ||
        (lifetime == 'temporary') != (expiresAt != null)) {
      throw ControlContractException('$path capture state is invalid');
    }
    return ManualCaptureRecord(
      id: requireString(value, 'id', path),
      displayName: requireString(value, 'displayName', path),
      clientClass: clientClass,
      lifetime: lifetime,
      state: state,
      observation: observation,
      createdAt: requireTimestamp(value, 'createdAt', path),
      updatedAt: requireTimestamp(value, 'updatedAt', path),
      expiresAt: expiresAt,
      lastObservedAt: optionalTimestamp(value, 'lastObservedAt', path),
    );
  }

  final String id;
  final String displayName;
  final String clientClass;
  final String lifetime;
  final String state;
  final String observation;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? expiresAt;
  final DateTime? lastObservedAt;
}

final class ManualCaptureGrant {
  const ManualCaptureGrant({
    required this.capture,
    required this.proxyAddress,
    required this.proxyUsername,
    required this.proxyPassword,
    required this.environmentId,
    required this.assignmentRevision,
    required this.launchAuthorityDigest,
    required this.protectedAuthorities,
    required this.managedCredentialAuthorities,
    required this.root,
    this.socksAddress,
  });

  factory ManualCaptureGrant.fromJson(
    Object? json,
    String path, {
    String? expectedCaptureId,
  }) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'capture',
        'proxyAddress',
        'proxyUsername',
        'proxyPassword',
        'environmentId',
        'assignmentRevision',
        'launchAuthorityDigest',
        'protectedAuthorities',
        'managedCredentialAuthorities',
      },
      optional: const {'root', 'socksAddress'},
    );
    final capture = ManualCaptureRecord.fromJson(
      value['capture'],
      '$path.capture',
    );
    final password = requireString(value, 'proxyPassword', path);
    final launchDigest = requireString(value, 'launchAuthorityDigest', path);
    if ((expectedCaptureId != null && capture.id != expectedCaptureId) ||
        !_validManualProxyAddress(requireString(value, 'proxyAddress', path)) ||
        utf8.encode(password).length > 2048 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(launchDigest)) {
      throw ControlContractException('$path capture grant is inconsistent');
    }
    return ManualCaptureGrant(
      capture: capture,
      proxyAddress: requireString(value, 'proxyAddress', path),
      socksAddress: _optionalSocksAddress(value, path),
      proxyUsername: requireString(value, 'proxyUsername', path),
      proxyPassword: password,
      environmentId: requireString(value, 'environmentId', path),
      assignmentRevision: requireInteger(
        value,
        'assignmentRevision',
        path,
        minimum: 1,
      ),
      launchAuthorityDigest: launchDigest,
      protectedAuthorities: requireStringList(
        value,
        'protectedAuthorities',
        path,
      ),
      managedCredentialAuthorities: requireStringList(
        value,
        'managedCredentialAuthorities',
        path,
      ),
      root: value['root'] == null
          ? null
          : ManualCaptureRoot.fromJson(value['root'], '$path.root'),
    );
  }

  final ManualCaptureRecord capture;
  final String? socksAddress;
  final String proxyAddress;
  final String proxyUsername;
  final String proxyPassword;
  final String environmentId;
  final int assignmentRevision;
  final String launchAuthorityDigest;
  final List<String> protectedAuthorities;
  final List<String> managedCredentialAuthorities;
  final ManualCaptureRoot? root;
}

final class ManualCaptureStateTag {
  const ManualCaptureStateTag({required this.capture, required this.stateTag});

  factory ManualCaptureStateTag.fromJson(Object? json, String stateTag) =>
      ManualCaptureStateTag(
        capture: ManualCaptureRecord.fromJson(json, 'manualCapture'),
        stateTag: stateTag,
      );

  final ManualCaptureRecord capture;
  final String stateTag;

  String get state => capture.state;
}

final class ManualCaptureGrantStateTag {
  const ManualCaptureGrantStateTag({
    required this.grant,
    required this.stateTag,
  });

  final ManualCaptureGrant grant;
  final String stateTag;
}

String? _optionalSocksAddress(JsonObject value, String path) {
  if (!value.containsKey('socksAddress')) return null;
  final address = requireString(value, 'socksAddress', path);
  SocksProxyAddress.parse(address, path: '$path.socksAddress');
  return address;
}

/// A raw host:port destination, not a URL. IPv6 zones belong to the copied host.
final class SocksProxyAddress {
  const SocksProxyAddress._(this.host, this.port);
  final String host;
  final int port;

  factory SocksProxyAddress.parse(
    String value, {
    String path = 'socksAddress',
  }) {
    final bracketed = value.startsWith('[');
    final separator = bracketed ? value.indexOf(']:') : value.indexOf(':');
    if (separator < 1 ||
        utf8.encode(value).length > 512 ||
        value.trim() != value ||
        value.contains('://')) {
      throw ControlContractException('$path is invalid');
    }
    final host = value.substring(bracketed ? 1 : 0, separator);
    final portText = value.substring(separator + (bracketed ? 2 : 1));
    final port = int.tryParse(portText);
    final zoneStart = host.indexOf('%');
    final ip = zoneStart < 0 ? host : host.substring(0, zoneStart);
    final validHost = bracketed
        ? !host.contains('[') &&
              !host.contains(']') &&
              _validIPv6Host(ip) &&
              (zoneStart < 0 || zoneStart < host.length - 1)
        : host != '0.0.0.0' && _validSocksDNSHost(host);
    if (host.trim() != host ||
        !validHost ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        value != '${bracketed ? '[$host]' : host}:$port') {
      throw ControlContractException('$path is invalid');
    }
    return SocksProxyAddress._(host, port);
  }
}

bool _validIPv6Host(String host) {
  try {
    final bytes = Uri.parseIPv6Address(host);
    final words = [
      for (var i = 0; i < 16; i += 2) (bytes[i] << 8) | bytes[i + 1],
    ];
    if (words.every((word) => word == 0)) return false;
    if (words.take(5).every((word) => word == 0) && words[5] == 0xffff) {
      return host == '::ffff:${bytes.skip(12).join('.')}';
    }
    var start = -1, length = 1;
    for (var i = 0; i < words.length; i++) {
      if (words[i] != 0) continue;
      var end = i;
      while (end < words.length && words[end] == 0) {
        end++;
      }
      if (end - i > length) {
        start = i;
        length = end - i;
      }
      i = end - 1;
    }
    final hex = words.map((word) => word.toRadixString(16)).toList();
    final canonical = start < 0
        ? hex.join(':')
        : '${hex.take(start).join(':')}::${hex.skip(start + length).join(':')}';
    return host == canonical;
  } on FormatException {
    return false;
  }
}

bool _validSocksDNSHost(String host) =>
    host.length <= 253 &&
    host
        .split('.')
        .every(
          (label) =>
              label.isNotEmpty &&
              label.length <= 63 &&
              RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$').hasMatch(label),
        );

bool _validManualProxyAddress(String value) {
  final parsed = Uri.tryParse(value);
  return parsed != null &&
      const {'http', 'https'}.contains(parsed.scheme) &&
      parsed.host.isNotEmpty &&
      parsed.host != '0.0.0.0' &&
      parsed.host != '::' &&
      parsed.hasPort &&
      parsed.port > 0 &&
      parsed.userInfo.isEmpty &&
      parsed.path.isEmpty &&
      !parsed.hasQuery &&
      !parsed.hasFragment &&
      value == '${parsed.scheme}://${parsed.authority}';
}

final class DashboardData {
  const DashboardData({
    required this.status,
    required this.captures,
    required this.captureNextCursor,
    required this.environments,
    required this.endpoints,
    required this.accounts,
  });

  final RuntimeStatus status;
  final List<CaptureRecord> captures;
  final String? captureNextCursor;
  final List<EnvironmentRecord> environments;
  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
}

/// One reason a delete did not happen.
///
/// Every destructive operation answers with the same shape, so the workbench
/// explains a refusal the same way wherever it happens. Both fields are
/// required by the runtime: an id with no label is unreadable, and a label with
/// no id is unactionable.
final class DeletionHolder {
  const DeletionHolder({
    required this.kind,
    required this.id,
    required this.label,
    required this.detail,
  });

  factory DeletionHolder.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'kind', 'id', 'label'},
      optional: const {'detail'},
    );
    return DeletionHolder(
      kind: requireString(value, 'kind', path),
      id: requireString(value, 'id', path),
      label: requireString(value, 'label', path),
      detail: optionalString(value, 'detail', path) ?? '',
    );
  }

  final String kind;
  final String id;
  final String label;
  final String detail;
}

/// Verified removals and the remaining cleanup/ownership limits.
final class DeletionReleased {
  const DeletionReleased({
    this.cleanupPending = false,
    this.countsIncomplete = false,
    this.approvalOwnershipUnknown = false,
    this.privacyMetadataRetained = false,
    required this.exchanges,
    required this.envelopes,
    required this.activities,
    required this.connections,
    required this.attempts,
    required this.approvals,
    required this.assignments,
    required this.captures,
  });

  factory DeletionReleased.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'exchanges',
        'envelopes',
        'activities',
        'connections',
        'attempts',
        'approvals',
        'assignments',
        'captures',
      },
      optional: const {
        'cleanupPending',
        'countsIncomplete',
        'approvalOwnershipUnknown',
        'privacyMetadataRetained',
      },
    );
    final result = DeletionReleased(
      cleanupPending: value.containsKey('cleanupPending')
          ? requireBoolean(value, 'cleanupPending', path)
          : false,
      countsIncomplete: value.containsKey('countsIncomplete')
          ? requireBoolean(value, 'countsIncomplete', path)
          : false,
      approvalOwnershipUnknown: value.containsKey('approvalOwnershipUnknown')
          ? requireBoolean(value, 'approvalOwnershipUnknown', path)
          : false,
      privacyMetadataRetained: value.containsKey('privacyMetadataRetained')
          ? requireBoolean(value, 'privacyMetadataRetained', path)
          : false,
      exchanges: requireInteger(value, 'exchanges', path),
      envelopes: requireInteger(value, 'envelopes', path),
      activities: requireInteger(value, 'activities', path),
      connections: requireInteger(value, 'connections', path),
      attempts: requireInteger(value, 'attempts', path),
      approvals: requireInteger(value, 'approvals', path),
      assignments: requireInteger(value, 'assignments', path),
      captures: requireInteger(value, 'captures', path),
    );
    if ((result.cleanupPending || result.approvalOwnershipUnknown) &&
        !result.countsIncomplete) {
      throw ControlContractException(
        '$path cannot report complete counts while cleanup or ownership is unresolved',
      );
    }
    return result;
  }

  final bool cleanupPending;
  final bool countsIncomplete;
  final bool approvalOwnershipUnknown;
  final bool privacyMetadataRetained;
  final int exchanges;
  final int envelopes;
  final int activities;
  final int connections;
  final int attempts;
  final int approvals;
  final int assignments;
  final int captures;
}

/// The single answer every destructive operation gives.
final class DeletionOutcome {
  const DeletionOutcome({
    required this.deleted,
    required this.holderCount,
    required this.holders,
    required this.released,
  });

  factory DeletionOutcome.fromJson(Object? json, String path) {
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {'deleted', 'holderCount', 'holders'},
      optional: const {'released'},
    );
    final deleted = requireBoolean(value, 'deleted', path);
    final holderCount = requireInteger(value, 'holderCount', path);
    final holders = requireList(value['holders'], '$path.holders')
        .map((item) => DeletionHolder.fromJson(item, '$path.holders'))
        .toList(growable: false);
    // The two answers are mutually exclusive at the source, and a client that
    // does not enforce that would render "deleted" over a list of reasons it
    // was not.
    if (deleted && holderCount != 0) {
      throw ControlContractException(
        '$path reported a completed delete with $holderCount holders',
      );
    }
    if (!deleted && holderCount == 0) {
      throw ControlContractException(
        '$path refused a delete without naming a holder',
      );
    }
    if (holders.length > holderCount) {
      throw ControlContractException(
        '$path listed more holders than it counted',
      );
    }
    return DeletionOutcome(
      deleted: deleted,
      holderCount: holderCount,
      holders: holders,
      released: value['released'] == null
          ? null
          : DeletionReleased.fromJson(value['released'], '$path.released'),
    );
  }

  final bool deleted;

  /// The total, which can exceed [holders] when the runtime truncated the list.
  final int holderCount;
  final List<DeletionHolder> holders;
  final DeletionReleased? released;

  bool get truncated => holderCount > holders.length;
}

final class RuntimeRecordingStatus {
  const RuntimeRecordingStatus({
    required this.state,
    required this.reservedRecords,
    required this.reservedBytes,
    required this.dropped,
    required this.unconfirmed,
    required this.cleanupPending,
    this.lowSpacePause = false,
  });
  factory RuntimeRecordingStatus.fromJson(Object? json) {
    const path = 'status.runtime.recording';
    final value = requireObject(json, path);
    requireFields(
      value,
      path,
      required: const {
        'state',
        'reservedRecords',
        'reservedBytes',
        'dropped',
        'unconfirmed',
        'cleanupPending',
      },
      optional: const {'lowSpacePause'},
    );
    final state = requireString(value, 'state', path);
    if (!const {
      'starting',
      'available',
      'degraded',
      'disabled',
    }.contains(state)) {
      throw const ControlContractException('unsupported recording state');
    }
    return RuntimeRecordingStatus(
      state: state,
      reservedRecords: requireInteger(value, 'reservedRecords', path),
      reservedBytes: requireInteger(value, 'reservedBytes', path),
      dropped: requireInteger(value, 'dropped', path),
      unconfirmed: requireInteger(value, 'unconfirmed', path),
      cleanupPending: requireBoolean(value, 'cleanupPending', path),
      lowSpacePause:
          value.containsKey('lowSpacePause') &&
          requireBoolean(value, 'lowSpacePause', path),
    );
  }
  final String state;
  final int reservedRecords, reservedBytes, dropped, unconfirmed;
  final bool cleanupPending;

  /// The Runtime stopped taking new records because its volume is nearly full.
  final bool lowSpacePause;
  bool get incomplete =>
      lowSpacePause ||
      state != 'available' ||
      dropped != 0 ||
      unconfirmed != 0 ||
      cleanupPending;
  @override
  bool operator ==(Object other) =>
      other is RuntimeRecordingStatus &&
      state == other.state &&
      reservedRecords == other.reservedRecords &&
      reservedBytes == other.reservedBytes &&
      dropped == other.dropped &&
      unconfirmed == other.unconfirmed &&
      cleanupPending == other.cleanupPending &&
      lowSpacePause == other.lowSpacePause;
  @override
  int get hashCode => Object.hash(
    state,
    reservedRecords,
    reservedBytes,
    dropped,
    unconfirmed,
    cleanupPending,
    lowSpacePause,
  );
}
