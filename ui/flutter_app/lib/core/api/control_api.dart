import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'acp_models.dart';
import 'client_protections.dart';
import 'content_cursor.dart';
import 'control_models.dart';
import 'native_tool_models.dart';
import 'account_facts_models.dart';
import 'provider_origin.dart';
import 'runtime_storage.dart';
import 'launch_environment_snapshot.dart';

abstract interface class ACPObservationApi {
  Future<ACPRecord?> acpObservation(String captureKey);
}

/// Cheap readiness / generation read for sections that do not need inventory.
abstract interface class RuntimeStatusReader {
  Future<RuntimeStatus> loadRuntimeStatus();
}

/// What each message script did to recent requests. Optional: a Runtime
/// that cannot answer leaves the counts out and nothing else changes.
abstract interface class ScriptActivityReader {
  Future<ScriptActivity> scriptActivity({int days = 7});
}

/// The client protections that act on one Capture (ADR 0026). Optional: a
/// Runtime from before this read answers 404, and an answer this build cannot
/// read gives null; either way the App shows no protections.
abstract interface class CaptureProtectionReader {
  Future<CaptureClientProtections?> captureClientProtections(String captureKey);
}

/// The protocol pairs the connected Runtime offers (`GET /api/v1/protocol-paths`).
/// Optional: an older Runtime answers 404, which returns null so callers fall
/// back to [builtInLegacyProtocolPaths] and disable newer translation presets.
abstract interface class ProtocolPathReader {
  Future<List<ProtocolPathCapability>?> protocolPaths();
}

/// The agent releases this build can connect through ViberMate on this
/// machine, by client adapter id ('claude-code', 'codex-cli'). Optional and
/// not part of the Runtime API yet: only the preview answers, and a Runtime
/// that cannot leaves the list out of what the App says.
abstract interface class SupportedClientVersionsSource {
  List<String>? supportedClientVersions(String clientAdapterId);
}

abstract interface class ControlApi {
  Future<ProductUpdateMetadata> checkProductUpdate();
  Future<NativeToolOperationPage> nativeToolOperations(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  });
  Future<NativeToolOperation> nativeToolOperation(
    String captureKey,
    String operationId,
  );
  Future<NativeToolContentPage> nativeToolContent(
    String captureKey,
    String operationId,
    String part, {
    String? cursor,
  });
  Future<NativeApprovalPage> nativeApprovals(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  });
  Future<NativeApproval> nativeApproval(String captureKey, String approvalId);

  /// The tool questions waiting in every session this caller manages, oldest
  /// first. Each is still read and decided through its own session. A Runtime
  /// from before this list answers 404 `control_route_not_found`.
  Future<NativeSessionApprovalPage> nativeApprovalsAcrossSessions({
    String cursor = '',
    int limit = 50,
  });
  Future<NativeApproval> decideNativeApproval(
    String captureKey,
    NativeApproval approval,
    NativeDecision decision,
  );
  Future<List<LaunchEnvironmentSnapshot>> launchEnvironmentSnapshots();
  Future<RuntimeStorageLocation> storageLocation();
  Future<DeletionOutcome> cleanupExpiredEvidence();
  Future<DeletionReleased> evidenceClearPreview();
  Future<AccountFacts> accountFacts(String accountId, {bool history = false});
  Future<DashboardData> loadDashboard();

  /// Reads the current local Root CA and the operating-system trust state.
  /// Remote/server implementations may reject this Desktop-only capability.
  Future<RootCAStatus> rootCA() =>
      Future<RootCAStatus>.error(UnsupportedError('root CA is unavailable'));

  Future<RootCAMaterial> rootCAMaterial(RootCAStatus current) =>
      Future<RootCAMaterial>.error(
        UnsupportedError('root CA material is unavailable'),
      );

  Future<RootCAActionResult> replaceRootCA(RootCAStatus current) =>
      Future<RootCAActionResult>.error(
        UnsupportedError('root CA replacement is unavailable'),
      );

  Future<CapturePage> captures({String? cursor, int limit = 50});

  Future<OfflineHoldSnapshot> enterOfflineHold(OfflineHoldSnapshot current);

  Future<OfflineHoldSnapshot> resumeOfflineHold(OfflineHoldSnapshot current);

  Future<EnvironmentRecord> environmentRevision(
    String environmentId,
    int revision,
  );

  Future<EnvironmentDraft> environmentDraft(String environmentId);

  Future<EnvironmentDryRun> dryRunEnvironment(EnvironmentDryRunInput input);

  Future<EnvironmentDraft> saveEnvironmentDraft({
    required String environmentId,
    required int expectedBaseRevision,
    required EnvironmentDraftInput input,
  });

  Future<EnvironmentImpact> previewEnvironmentDraft(
    String environmentId,
    int draftRevision,
  );

  Future<MessageTransformTestResult> testMessageTransform({
    required String wireProtocol,
    required TrafficTransformPolicy policy,
    MessageTransformTestSample? sample,
  });

  Future<AccountSelectorTestResult> testAccountSelector({
    required AccountSelectorPolicy policy,
    required AccountSelectorTestSample sample,
  });

  Future<CodeLibraryCatalog> codeLibrary();

  Future<CodeLibraryCollection> createCodeLibraryCollection({
    required String id,
    required String displayName,
  });

  Future<CodeLibraryTransformRevision> publishCodeLibraryTransform({
    required String id,
    required int expectedRevision,
    required String collectionId,
    required String displayName,
    required TrafficTransformPolicy policy,
  });

  Future<CodeLibraryTransformRevision> codeLibraryTransformRevision(
    String id,
    int revision,
  );

  Future<DeletionOutcome> deleteCodeLibraryTransform({
    required String id,
    required int expectedRevision,
  });

  Future<CodeLibraryAccountSelectorRevision> publishCodeLibraryAccountSelector({
    required String id,
    required int expectedRevision,
    required String collectionId,
    required String displayName,
    required AccountSelectorPolicy policy,
  });

  Future<CodeLibraryAccountSelectorRevision> codeLibraryAccountSelectorRevision(
    String id,
    int revision,
  );

  Future<DeletionOutcome> deleteCodeLibraryAccountSelector({
    required String id,
    required int expectedRevision,
  });

  Future<EgressProfileCatalog> egressProfiles();

  Future<EgressDefaultSetting> egressDefault();

  Future<EgressDefaultSetting> setEgressDefault(
    EgressDefaultSetting current,
    EgressProfileRevision? profile,
  );

  Future<EgressProfileRevision> publishEgressProfile({
    required String id,
    required int expectedRevision,
    required String displayName,
    required TrafficEgressPolicy policy,
  });

  Future<EgressProfileRevision> egressProfileRevision(String id, int revision);

  Future<DeletionOutcome> deleteEgressProfile({
    required String id,
    required int expectedRevision,
  });

  Future<EgressTestOutcome> testEgressProfile({
    String? egressId,
    int? revision,
    TrafficEgressPolicy? policy,
    VlessTestInput? vless,
  });

  Future<VlessProfileDescription> vlessProfileDescription(
    String id,
    int revision,
  );

  Future<EgressProfileRevision> importVlessEgressProfile({
    required String id,
    required int expectedRevision,
    required String displayName,
    required String uri,
    required TrafficResolverPolicy resolver,
    required String directDomains,
    VlessTLSImportOptions? tls,
  });

  Future<EnvironmentPublishResult> publishEnvironmentDraft(
    String environmentId,
    int draftRevision,
  );

  Future<EnvironmentAccountActivation> activateEnvironmentAccount(
    EnvironmentRecord environment,
    String routeId,
    String accountId,
  );

  Future<CaptureAssignment> captureAssignment(String captureKey);

  Future<CaptureAssignment> applyLatestCaptureEnvironment(
    CaptureAssignment current,
  );

  Future<ActivityPage> activities({
    String? cursor,
    int limit = 50,
    String? captureRunId,
    String? manualCaptureId,
    String? environmentId,
    String? conversationId,
  });

  Future<EvidenceSearchPage> searchEvidence(EvidenceSearchRequest request);

  Future<ExchangeSummary> activitySummary(ActivitySummaryScope scope);

  Future<ConversationPage> conversations({
    String? cursor,
    int limit = 50,
    String? captureRunId,
    String? manualCaptureId,
  });

  Future<ExchangeDetail> exchange(
    String exchangeId, {
    String contentView = 'incremental',
  });

  Future<RawEvidencePage> rawEvidence(String exchangeId);
  Future<ToolResultPage> toolResults(
    String exchangeId,
    String callId, {
    String? cursor,
  });

  Future<ExchangeContentPage> exchangeContentPage(
    String exchangeId,
    String cursor,
  );

  Future<RevealedRawEvidence> revealRawEvidence({required String envelopeId});
  Future<RetainedImagePreview> previewRawImage({
    required String envelopeId,
    required String fingerprint,
  });

  Future<String> revealRawHeader({
    required String envelopeId,
    required String name,
  });

  Future<NetworkData> loadNetwork();

  Future<List<ApprovalRecord>> pendingApprovals();

  /// Questions that are no longer waiting: answered, expired or canceled,
  /// most recently resolved first. History is best effort; a record this
  /// build cannot read is left out.
  Future<List<ApprovalRecord>> decidedApprovals();

  Future<RuntimeServerAccess> serverAccess();

  /// The networks allowed to connect to this Runtime Server.
  Future<ServerIpAllowlist> serverIpAllowlist();

  /// Replaces the allowlist when [revision] is still the stored one.
  Future<ServerIpAllowlist> replaceServerIpAllowlist({
    required int revision,
    required List<String> ranges,
  });

  Future<RuntimeRootCertificate> runtimeRootCA();

  Future<List<RuntimeUser>> runtimeUsers();

  Future<RuntimeUsageReport> runtimeUsage(RuntimeUsageQuery query);

  Future<RuntimeUsageCollection> setUsageCollection({
    required bool enabled,
    required int retentionDays,
    required int revision,
  });

  Future<RuntimeUser> createRuntimeUser({
    required String username,
    required String password,
  });

  Future<RuntimeUser> setRuntimeUserEnabled(
    String userId, {
    required bool enabled,
  });

  Future<RuntimeUser> replaceRuntimeUserPassword({
    required String userId,
    required String password,
  });

  Future<RuntimeUser> setRuntimeUserPolicy({
    required String userId,
    required bool allEnvironments,
    required List<String> allowedEnvironmentIds,
    required int dailyAgentApiCallWarning,
    required int dailyTokenWarning,
  });

  /// Discovers model IDs accepted by exactly one upstream Endpoint. A forced
  /// refresh bypasses the daemon's short-lived Endpoint + Account cache.
  /// [codexCapabilities] explicitly selects the separate official Codex catalog.
  Future<UpstreamModelCatalog> upstreamModels(
    String endpointId, {
    required String accountId,
    bool refresh = false,
    bool codexCapabilities = false,
  });

  /// Lists request-side model IDs understood by one Agent protocol. This is
  /// descriptive models.dev data and never proves upstream availability.
  Future<ClientModelCatalog> clientModels(String protocol);

  Future<UpstreamEndpoint> createUpstreamEndpoint({
    required String id,
    required String displayName,
    required String origin,
    required List<String> backendProtocols,
  });

  Future<ProviderAccount> createProviderAccount({
    required String id,
    required String displayName,
    required String upstreamEndpointId,
    bool unlinked = false,
    required String kind,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
  });

  Future<ProviderAccount> setProviderAccountAssociation({
    required ProviderAccount account,
    required UpstreamEndpoint endpoint,
    required bool linked,
  });

  Future<CodexLogin> startCodexLogin({
    required String accountId,
    required String upstreamEndpointId,
    required String displayName,
    required String callbackMode,
    bool unlinked = true,
  });
  Future<CodexLogin> codexLoginStatus(String loginId);
  Future<CodexLogin> startCodexReauthorization({
    required ProviderAccount account,
    required String callbackMode,
  });
  Future<CodexLogin> completeCodexLogin(String loginId, String callbackUrl);
  Future<void> cancelCodexLogin(String loginId);

  Future<ProviderAccount> refreshProviderAccountCredential(
    ProviderAccount account,
  );

  Future<AccountResetRedemption> redeemAccountResetCredit(
    ProviderAccount account,
    String creditId,
  );

  Future<ProviderAccount> setProviderAccountNote(
    ProviderAccount account,
    String note,
  );

  Future<ProviderAccount> setProviderAccountSettings(
    ProviderAccount account, {
    required EgressProfileRevision? egressProfile,
    required bool automaticRefresh,
    String? cyberAccessProgram,
    bool? allowTranslatedClients,
  });

  Future<ProviderAccount> replaceProviderAccountCredential({
    required ProviderAccount account,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
  });

  /// Retires an Environment. Refused, with holders, while a Capture is running.
  Future<DeletionOutcome> deleteEnvironment(String environmentId);

  /// Retires an upstream Endpoint. Refused while a published route names it or
  /// an Account is still linked to it.
  Future<DeletionOutcome> deleteUpstreamEndpoint(String endpointId);

  /// Deletes a Capture and every piece of evidence scoped to it. Refused while
  /// that Capture is still running.
  Future<DeletionOutcome> deleteCapture(String captureKey);

  /// Empties the evidence archive, keeping configuration. Refused while any
  /// Capture is running.
  Future<DeletionOutcome> clearEvidence();

  Future<ProviderAccountDeleteResult> deleteProviderAccount(
    ProviderAccount account,
  );

  Future<ConnectionPage> connections({String? cursor, int limit = 50});

  Future<EgressAttemptPage> egressAttempts({
    String? cursor,
    int limit = 50,
    String? proxyId,
  });

  Future<ApprovalRecord> decideApproval({
    required ApprovalRecord approval,
    required ApprovalChoice choice,
  });

  Future<ConnectionRuleSet> replaceConnectionRules({
    required ConnectionRuleSet current,
    required List<ConnectionRule> rules,
    required String mode,
  });

  Future<ManualCaptureContext> manualCaptureContext(String environmentId);

  Future<ManualCaptureGrantStateTag> createManualCapture({
    required ManualCaptureContext context,
    required String displayName,
    required String clientClass,
    required String lifetime,
    int? expiresInSeconds,
  });

  Future<ManualCaptureGrantStateTag> rotateManualCapture(
    ManualCaptureStateTag current,
  );

  Future<ManualCaptureStateTag> manualCaptureState(String manualCaptureId);

  Future<void> revokeManualCapture({
    required String manualCaptureId,
    required String stateTag,
  });

  Future<void> close();
}

/// Health remains useful when storage-backed inventory reads fail.
final class DashboardUnavailable implements Exception {
  const DashboardUnavailable(this.status, this.cause);

  final RuntimeStatus status;
  final Object cause;
}

final class ControlProblem implements Exception {
  const ControlProblem({
    required this.status,
    required this.reasonCode,
    required this.messageKey,
    this.detail,
    this.entry,
    this.reason,
    this.suggestion,
    this.clientAddress,
    this.maxEntries,
  });

  factory ControlProblem.fromJson(Object? json, {required int status}) {
    final value = requireObject(json, 'problem');
    requireFields(
      value,
      'problem',
      required: const {'type', 'title', 'status', 'code'},
      optional: const {
        'detail',
        'entry',
        'reason',
        'suggestion',
        'clientAddress',
        'maxRanges',
      },
    );
    final wireStatus = requireInteger(value, 'status', 'problem', minimum: 100);
    final code = requireString(value, 'code', 'problem');
    if (wireStatus != status ||
        !RegExp(r'^[a-z][a-z0-9_]{0,127}$').hasMatch(code) ||
        requireString(value, 'type', 'problem') !=
            'urn:vibermate:error:${code.replaceAll('_', '-')}' ||
        requireString(value, 'title', 'problem').length > 128) {
      throw const ControlContractException('problem response is invalid');
    }
    final detail = value.containsKey('detail')
        ? requireString(value, 'detail', 'problem')
        : null;
    if (detail != null && detail.length > 4096) {
      throw const ControlContractException('problem response is invalid');
    }
    String? shortText(String name) {
      if (!value.containsKey(name)) return null;
      final text = requireString(value, name, 'problem');
      if (text.isEmpty || text.length > 128) {
        throw const ControlContractException('problem response is invalid');
      }
      return text;
    }

    final reason = shortText('reason');
    if (reason != null && !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(reason)) {
      throw const ControlContractException('problem response is invalid');
    }
    return ControlProblem(
      status: status,
      reasonCode: code,
      messageKey: 'error.$code',
      detail: detail,
      entry: value.containsKey('entry')
          ? requireInteger(value, 'entry', 'problem')
          : null,
      reason: reason,
      suggestion: shortText('suggestion'),
      clientAddress: shortText('clientAddress'),
      maxEntries: value.containsKey('maxRanges')
          ? requireInteger(value, 'maxRanges', 'problem', minimum: 1)
          : null,
    );
  }

  final int status;
  final String reasonCode;
  final String messageKey;
  final String? detail;

  /// Zero-based index of the rejected entry in a submitted list.
  final int? entry;

  /// Machine-readable reason the entry was rejected.
  final String? reason;

  /// The value the Server suggests instead of the rejected entry.
  final String? suggestion;

  /// The requester address a submitted list would have excluded.
  final String? clientAddress;

  /// The largest list the Server accepts.
  final int? maxEntries;

  @override
  String toString() => detail == null
      ? 'Control problem $status: $reasonCode'
      : 'Control problem $status: $reasonCode — $detail';
}

final class HttpControlApi
    implements
        ControlApi,
        ACPObservationApi,
        CaptureProtectionReader,
        ProtocolPathReader,
        RuntimeStatusReader,
        ScriptActivityReader {
  @override
  Future<ProductUpdateMetadata> checkProductUpdate() async =>
      ProductUpdateMetadata.fromJson(
        await _command(
          'POST',
          '/api/v1/product-update/check',
          body: const <String, Object?>{},
        ),
      );
  @override
  Future<NativeToolOperationPage> nativeToolOperations(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  }) async {
    validateNativeCapture(captureKey);
    if (utf8.encode(cursor).length > 512 || limit < 1 || limit > 199) {
      throw const ControlContractException('Invalid native operation query');
    }
    return NativeToolOperationPage.fromJson(
      await _readNativePreview(
        '${_nativeOperationsPath(captureKey)}?limit=$limit${cursor.isEmpty ? '' : '&cursor=${Uri.encodeQueryComponent(cursor)}'}',
      ),
      captureKey,
      cursor,
      limit,
    );
  }

  @override
  Future<NativeToolOperation> nativeToolOperation(
    String captureKey,
    String operationId,
  ) async {
    nativeHex(operationId, 32);
    final value = NativeToolOperation.fromJson(
      await _readNativePreview(
        '${_nativeOperationsPath(captureKey)}/$operationId',
      ),
      captureKey,
    );
    if (value.operationId != operationId) {
      throw const ControlContractException('Native operation mismatch');
    }
    return value;
  }

  @override
  Future<NativeToolContentPage> nativeToolContent(
    String captureKey,
    String operationId,
    String part, {
    String? cursor,
  }) async {
    nativeHex(operationId, 32);
    if (part != 'tool_arguments' && part != 'tool_result' ||
        cursor != null && (cursor.isEmpty || cursor.length > 512)) {
      throw const ControlContractException('Invalid native content query');
    }
    final query = Uri(queryParameters: {'part': part, 'cursor': ?cursor}).query;
    return NativeToolContentPage.fromJson(
      await _readNativePreview(
        '${_nativeOperationsPath(captureKey)}/$operationId/content?$query',
      ),
      captureKey,
      operationId,
      part,
    );
  }

  String _nativeOperationsPath(String capture) {
    validateNativeCapture(capture);
    return '/api/v1/captures/${Uri.encodeComponent(capture)}/native-tools/operations';
  }

  String _nativeApprovalsPath(String captureKey) {
    validateNativeCapture(captureKey);
    return '/api/v1/captures/${Uri.encodeComponent(captureKey)}/native-tools/approvals';
  }

  Future<Object?> _readNativePreview(String path) async {
    await _ensureFreshSession();
    final result = await _send(
      'GET',
      path,
      token: _session.readToken,
      expectedStatus: 200,
      maximumResponseBytes: 14 << 20,
    );
    if (result.headers.value('cache-control') != 'no-store') {
      throw const ControlContractException('Native preview may be cached');
    }
    return result.payload;
  }

  String _nativeApprovalPageQuery(String cursor, int limit) {
    if (cursor.length > 256 ||
        (cursor.isNotEmpty && !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cursor)) ||
        limit < 1 ||
        limit > 199) {
      throw const ControlContractException('Invalid native page request');
    }
    return 'limit=$limit${cursor.isEmpty ? '' : '&cursor=${Uri.encodeQueryComponent(cursor)}'}';
  }

  @override
  Future<NativeApprovalPage> nativeApprovals(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  }) async {
    final query = _nativeApprovalPageQuery(cursor, limit);
    final payload = await _readNativePreview(
      '${_nativeApprovalsPath(captureKey)}?$query',
    );
    return NativeApprovalPage.fromJson(
      payload,
      captureKey,
      cursor: cursor,
      limit: limit,
    );
  }

  @override
  Future<NativeSessionApprovalPage> nativeApprovalsAcrossSessions({
    String cursor = '',
    int limit = 50,
  }) async {
    final query = _nativeApprovalPageQuery(cursor, limit);
    final payload = await _readNativePreview(
      '/api/v1/native-tools/approvals?$query',
    );
    return NativeSessionApprovalPage.fromJson(
      payload,
      cursor: cursor,
      limit: limit,
    );
  }

  @override
  Future<NativeApproval> nativeApproval(
    String captureKey,
    String approvalId,
  ) async {
    nativeHex(approvalId, 32);
    final value = NativeApproval.fromJson(
      await _readNativePreview(
        '${_nativeApprovalsPath(captureKey)}/$approvalId',
      ),
      captureKey,
    );
    if (value.id != approvalId) {
      throw const ControlContractException('Native approval ID mismatch');
    }
    return value;
  }

  @override
  Future<NativeApproval> decideNativeApproval(
    String captureKey,
    NativeApproval approval,
    NativeDecision decision,
  ) async {
    if (captureKey != approval.captureKey ||
        !approval.pending ||
        decision == NativeDecision.allowOnce && !approval.canAllow) {
      throw const ControlContractException(
        'Native approval no longer available',
      );
    }
    final value = NativeApproval.fromJson(
      await _mutation(
        'POST',
        '${_nativeApprovalsPath(captureKey)}/${approval.id}/actions/decide',
        expectedRevision: approval.revision,
        body: {
          'decision': decision.wire,
          'bindingDigest': approval.bindingDigest,
        },
      ),
      captureKey,
    );
    if (!value.sameIntent(approval) ||
        value.revision <= approval.revision ||
        value.state !=
            (decision == NativeDecision.allowOnce ? 'allowed' : 'denied')) {
      throw const ControlContractException('Native decision response mismatch');
    }
    return value;
  }

  @override
  Future<ACPRecord?> acpObservation(String captureKey) async {
    try {
      final payload = await _read(
        '/api/v1/captures/${Uri.encodeComponent(captureKey)}/acp',
      );
      final record = ACPRecord.fromJson(payload);
      if ('managed_run:${record.runId}' != captureKey) {
        throw const ControlContractException(
          'ACP Capture identity is inconsistent',
        );
      }
      return record;
    } on ControlProblem catch (error) {
      if (error.status == 404 &&
          {
            'acp_observation_not_found',
            'control_route_not_found',
          }.contains(error.reasonCode)) {
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<AccountFacts> accountFacts(
    String accountId, {
    bool history = false,
  }) async {
    if (!_validResourceId(accountId)) {
      throw const ControlContractException('account ID is invalid');
    }
    final facts = AccountFacts.fromJson(
      await _command(
        'GET',
        '/api/v1/provider-accounts/${Uri.encodeComponent(accountId)}/account-facts?kind=${history ? 'history' : 'quota'}',
        responseTimeout: _modelDiscoveryTimeout,
      ),
    );
    if (facts.accountId != accountId) {
      throw const ControlContractException(
        'account facts belong to another account',
      );
    }
    return facts;
  }

  HttpControlApi._(
    this._session,
    this._client, {
    required bool browserManagedHeaders,
    required bool renewable,
    required bool selfScoped,
    required void Function()? onSessionInvalidated,
  }) : _browserManagedHeaders = browserManagedHeaders,
       _renewable = renewable,
       _selfScoped = selfScoped,
       _onSessionInvalidated = onSessionInvalidated;

  static const _origin = 'vibermate://desktop';
  static const _maximumResponseBytes = 2 * 1024 * 1024;
  static const _maximumCodeLibraryResponseBytes = 16 * 1024 * 1024;
  // A deliberately revealed body may contain the configured 16 MiB retained
  // prefix plus Base64 and JSON overhead. Ordinary control reads stay at the
  // tighter 2 MiB boundary.
  static const _maximumRawRevealResponseBytes = 32 * 1024 * 1024;
  static const _requestTimeout = Duration(seconds: 30);
  static const _modelDiscoveryTimeout = Duration(seconds: 30);

  static Future<HttpControlApi> connect(
    DesktopSession session, {
    http.Client? client,
    bool browserManagedHeaders = false,
    bool inspectSession = true,
    bool selfScoped = false,
    void Function()? onSessionInvalidated,
  }) async {
    final api = HttpControlApi._(
      session,
      client ?? http.Client(),
      browserManagedHeaders: browserManagedHeaders,
      renewable: inspectSession,
      selfScoped: selfScoped,
      onSessionInvalidated: onSessionInvalidated,
    );
    if (inspectSession) {
      await api._inspectSession();
    } else {
      api._renewAt = session.expiresAt;
    }
    api._scheduleSessionRenewal();
    return api;
  }

  DesktopSession _session;
  final http.Client _client;
  bool _pagedExchangeReads = true;
  final bool _browserManagedHeaders;
  final bool _renewable;
  final bool _selfScoped;
  final void Function()? _onSessionInvalidated;
  int _sessionRevision = 1;
  DateTime? _renewAt;
  Future<void>? _renewal;
  String? _renewalKey;
  Timer? _sessionRenewalTimer;
  bool _closed = false;
  final _requests = <_ControlRequest>{};
  bool _sessionInvalidated = false;

  void replaceSession(DesktopSession session) {
    if (_closed || session.instanceId != _session.instanceId) {
      throw const ControlContractException(
        'Replacement Web Session does not match this Runtime',
      );
    }
    _session = session;
    _renewAt = _renewable
        ? _renewalTime(DateTime.now().toUtc(), session.expiresAt)
        : session.expiresAt;
    _sessionRevision += 1;
    _renewalKey = null;
    _sessionInvalidated = false;
    _scheduleSessionRenewal();
  }

  @override
  Future<RuntimeStatus> loadRuntimeStatus() async => RuntimeStatus.fromJson(
    await _read('/api/v1/status?recordingDiagnostics=1'),
    expectedInstanceId: _session.instanceId,
  );

  @override
  Future<DashboardData> loadDashboard() async {
    RuntimeStatus? status;
    try {
      final results = await Future.wait<Object?>([
        loadRuntimeStatus().then((value) => status = value),
        captures(),
        _read('/api/v1/environments'),
        _read('/api/v1/upstream-endpoints'),
        _read('/api/v1/provider-accounts'),
      ]);
      return DashboardData(
        status: status!,
        captures: (results[1]! as CapturePage).items,
        captureNextCursor: (results[1]! as CapturePage).nextCursor,
        environments: _page(
          results[2],
          'environments',
          (item, path) => EnvironmentRecord.fromJson(item, path),
        ),
        endpoints: _page(
          results[3],
          'upstreamEndpoints',
          (item, path) => UpstreamEndpoint.fromJson(item, path),
        ),
        accounts: _page(
          results[4],
          'providerAccounts',
          (item, path) => ProviderAccount.fromJson(item, path),
        ),
      );
    } catch (error) {
      if (status == null) rethrow;
      throw DashboardUnavailable(status!, error);
    }
  }

  @override
  Future<RuntimeStorageLocation> storageLocation() async =>
      RuntimeStorageLocation.fromJson(await _read('/api/v1/storage'));

  @override
  Future<DeletionOutcome> cleanupExpiredEvidence() async =>
      DeletionOutcome.fromJson(
        await _mutation(
          'POST',
          '/api/v1/storage/actions/cleanup-expired',
          expectedRevision: 0,
        ),
        'storageCleanup',
      );

  @override
  Future<DeletionReleased> evidenceClearPreview() async =>
      DeletionReleased.fromJson(
        await _read('/api/v1/evidence/actions/clear'),
        'evidenceClearPreview',
      );

  @override
  Future<List<LaunchEnvironmentSnapshot>> launchEnvironmentSnapshots() async =>
      LaunchEnvironmentSnapshot.parseList(
        await _read('/api/v1/launch-environment/snapshots'),
      );

  @override
  Future<RootCAStatus> rootCA() async => RootCAStatus.fromJson(
    await _read(
      '/api/v1/platform/root-ca',
      responseTimeout: const Duration(seconds: 15),
    ),
    'rootCA',
  );

  @override
  Future<RootCAMaterial> rootCAMaterial(RootCAStatus current) async {
    _validateRootCAAction(current);
    final material = RootCAMaterial.fromJson(
      await _read(
        '/api/v1/platform/root-ca/material',
        responseTimeout: const Duration(seconds: 15),
      ),
      'rootCAMaterial',
    );
    if (material.rootRevision != current.rootRevision ||
        material.fingerprint != current.fingerprint) {
      throw const ControlContractException('root CA material is stale');
    }
    return material;
  }

  @override
  Future<RootCAActionResult> replaceRootCA(RootCAStatus current) async {
    _validateRootCAAction(current);
    return RootCAActionResult.fromJson(
      await _mutation(
        'POST',
        '/api/v1/platform/root-ca/actions/replace',
        expectedRevision: current.rootRevision,
        responseTimeout: const Duration(minutes: 5),
      ),
      'rootCAReplace',
    );
  }

  static void _validateRootCAAction(RootCAStatus current) {
    if (current.rootRevision < 1 ||
        current.fingerprint.length != 64 ||
        !current.rootValid) {
      throw const ControlContractException(
        'root CA action authority is invalid',
      );
    }
  }

  @override
  Future<CapturePage> captures({String? cursor, int limit = 50}) async {
    _validatePageRequest(cursor, limit);
    if (limit > 199) {
      throw const ControlContractException(
        'Capture page limit exceeds the API maximum',
      );
    }
    final query = <String, String>{'limit': '$limit'};
    if (cursor != null) query['cursor'] = cursor;
    final uri = Uri(path: '/api/v1/captures', queryParameters: query);
    return CapturePage.fromJson(await _read(uri.toString()), 'captures');
  }

  @override
  Future<OfflineHoldSnapshot> enterOfflineHold(
    OfflineHoldSnapshot current,
  ) async {
    if (!current.canEnter) {
      throw const ControlContractException(
        'offline hold can only be entered from online',
      );
    }
    final snapshot = OfflineHoldSnapshot.fromJson(
      await _mutation(
        'POST',
        '/api/v1/offline-hold/actions/enter',
        expectedRevision: current.revision,
        responseTimeout: const Duration(minutes: 2),
      ),
      path: 'offlineHold.enter',
      afterRevision: current.revision,
    );
    if (snapshot.state != 'held' || !snapshot.safeToDisconnect) {
      throw const ControlContractException(
        'offline hold enter did not reach the safe boundary',
      );
    }
    return snapshot;
  }

  @override
  Future<OfflineHoldSnapshot> resumeOfflineHold(
    OfflineHoldSnapshot current,
  ) async {
    if (!current.canResume) {
      throw const ControlContractException(
        'offline hold can only resume from held',
      );
    }
    final snapshot = OfflineHoldSnapshot.fromJson(
      await _mutation(
        'POST',
        '/api/v1/offline-hold/actions/resume',
        expectedRevision: current.revision,
        responseTimeout: const Duration(seconds: 30),
      ),
      path: 'offlineHold.resume',
      afterRevision: current.revision,
    );
    if (!const {'online', 'releasing', 'held'}.contains(snapshot.state) ||
        (snapshot.state == 'held') != (snapshot.lastProbeReason != null)) {
      throw const ControlContractException(
        'offline hold resume response is inconsistent',
      );
    }
    return snapshot;
  }

  @override
  Future<EnvironmentDraft> environmentDraft(String environmentId) async {
    if (!_validResourceId(environmentId)) {
      throw const ControlContractException('Environment ID is invalid');
    }
    return EnvironmentDraft.fromJson(
      await _read(
        '/api/v1/environments/${Uri.encodeComponent(environmentId)}/draft',
      ),
      'environmentDraft',
      expectedEnvironmentId: environmentId,
    );
  }

  @override
  Future<EnvironmentDryRun> dryRunEnvironment(
    EnvironmentDryRunInput input,
  ) async {
    if (!_validResourceId(input.environmentId) ||
        input.revision < 1 ||
        !const {'published', 'draft'}.contains(input.source) ||
        !const {'http/1.1', 'h2'}.contains(input.clientProtocol) ||
        input.body.isEmpty) {
      throw const ControlContractException(
        'Environment dry run input is invalid',
      );
    }
    final result = await _command(
      'POST',
      '/api/v1/environments/${Uri.encodeComponent(input.environmentId)}/actions/dry-run',
      body: input.toJson(),
    );
    return EnvironmentDryRun.fromJson(result, input);
  }

  @override
  Future<EnvironmentRecord> environmentRevision(
    String environmentId,
    int revision,
  ) async {
    if (!_validResourceId(environmentId) || revision < 1) {
      throw const ControlContractException(
        'Environment revision authority is invalid',
      );
    }
    final environment = EnvironmentRecord.fromJson(
      await _read(
        '/api/v1/environments/${Uri.encodeComponent(environmentId)}/revisions/$revision',
      ),
      'environmentRevision',
    );
    if (environment.id != environmentId || environment.revision != revision) {
      throw const ControlContractException(
        'Environment revision response does not match the requested authority',
      );
    }
    return environment;
  }

  @override
  Future<EnvironmentDraft> saveEnvironmentDraft({
    required String environmentId,
    required int expectedBaseRevision,
    required EnvironmentDraftInput input,
  }) async {
    input.validateFor(environmentId, expectedBaseRevision);
    final draft = EnvironmentDraft.fromJson(
      await _mutation(
        'PUT',
        '/api/v1/environments/${Uri.encodeComponent(environmentId)}/draft',
        expectedRevision: expectedBaseRevision,
        body: input.toJson(),
      ),
      'environmentDraft',
      expectedEnvironmentId: environmentId,
    );
    final draftRevisionAdvanced = input.expectedDraftRevision == 0
        ? draft.draftRevision > 0
        : draft.draftRevision == input.expectedDraftRevision + 1;
    if (draft.baseRevision != expectedBaseRevision || !draftRevisionAdvanced) {
      throw const ControlContractException(
        'Environment draft revision did not advance',
      );
    }
    return draft;
  }

  @override
  Future<EnvironmentImpact> previewEnvironmentDraft(
    String environmentId,
    int draftRevision,
  ) async {
    if (!_validResourceId(environmentId) || draftRevision < 1) {
      throw const ControlContractException(
        'Environment draft preview authority is invalid',
      );
    }
    return EnvironmentImpact.fromJson(
      await _mutation(
        'POST',
        '/api/v1/environments/${Uri.encodeComponent(environmentId)}/draft/actions/preview',
        expectedRevision: draftRevision,
      ),
      'environmentImpact',
      expectedEnvironmentId: environmentId,
      expectedDraftRevision: draftRevision,
    );
  }

  @override
  Future<MessageTransformTestResult> testMessageTransform({
    required String wireProtocol,
    required TrafficTransformPolicy policy,
    MessageTransformTestSample? sample,
  }) async {
    if (!upstreamBackendProtocols.contains(wireProtocol)) {
      throw const ControlContractException(
        'Message transform wire protocol is invalid',
      );
    }
    return MessageTransformTestResult.fromJson(
      await _command(
        'POST',
        '/api/v1/message-transforms/actions/test',
        body: {
          'wireProtocol': wireProtocol,
          'policy': policy.toJson(),
          if (sample != null) 'sample': sample.toJson(),
        },
      ),
      'messageTransformTest',
    );
  }

  @override
  Future<AccountSelectorTestResult> testAccountSelector({
    required AccountSelectorPolicy policy,
    required AccountSelectorTestSample sample,
  }) async => AccountSelectorTestResult.fromJson(
    await _command(
      'POST',
      '/api/v1/account-selectors/actions/test',
      body: {'policy': policy.toJson(), ...sample.toJson()},
    ),
    'accountSelectorTest',
  );

  @override
  Future<CodeLibraryCatalog> codeLibrary() async => CodeLibraryCatalog.fromJson(
    await _read(
      '/api/v1/code-library',
      maximumResponseBytes: _maximumCodeLibraryResponseBytes,
    ),
    'codeLibrary',
  );

  @override
  Future<CodeLibraryCollection> createCodeLibraryCollection({
    required String id,
    required String displayName,
  }) async => CodeLibraryCollection.fromJson(
    await _mutation(
      'POST',
      '/api/v1/code-library/collections',
      expectedRevision: 0,
      expectedStatus: 201,
      body: {'id': id, 'displayName': displayName},
    ),
    'codeLibraryCollection',
  );

  @override
  Future<CodeLibraryTransformRevision> publishCodeLibraryTransform({
    required String id,
    required int expectedRevision,
    required String collectionId,
    required String displayName,
    required TrafficTransformPolicy policy,
  }) async {
    if (expectedRevision < 0) {
      throw const ControlContractException(
        'Code Library expected revision is invalid',
      );
    }
    return CodeLibraryTransformRevision.fromJson(
      await _mutation(
        'PUT',
        '/api/v1/code-library/transforms/${Uri.encodeComponent(id)}',
        expectedRevision: expectedRevision,
        body: {
          'collectionId': collectionId,
          'displayName': displayName,
          'policy': policy.toJson(),
        },
      ),
      'codeLibraryTransform',
    );
  }

  @override
  Future<CodeLibraryTransformRevision> codeLibraryTransformRevision(
    String id,
    int revision,
  ) async {
    if (revision < 1) {
      throw const ControlContractException('Code Library revision is invalid');
    }
    return CodeLibraryTransformRevision.fromJson(
      await _read(
        '/api/v1/code-library/transforms/${Uri.encodeComponent(id)}/revisions/$revision',
      ),
      'codeLibraryTransformRevision',
    );
  }

  @override
  Future<DeletionOutcome> deleteCodeLibraryTransform({
    required String id,
    required int expectedRevision,
  }) async {
    if (expectedRevision < 1) {
      throw const ControlContractException(
        'Code Library expected revision is invalid',
      );
    }
    return DeletionOutcome.fromJson(
      await _mutation(
        'DELETE',
        '/api/v1/code-library/transforms/${Uri.encodeComponent(id)}',
        expectedRevision: expectedRevision,
      ),
      'codeLibraryTransformDelete',
    );
  }

  @override
  Future<DeletionOutcome> deleteCodeLibraryAccountSelector({
    required String id,
    required int expectedRevision,
  }) async {
    if (expectedRevision < 1) {
      throw const ControlContractException(
        'Code Library expected revision is invalid',
      );
    }
    return DeletionOutcome.fromJson(
      await _mutation(
        'DELETE',
        '/api/v1/code-library/account-selectors/${Uri.encodeComponent(id)}',
        expectedRevision: expectedRevision,
      ),
      'codeLibraryAccountSelectorDelete',
    );
  }

  @override
  Future<CodeLibraryAccountSelectorRevision> publishCodeLibraryAccountSelector({
    required String id,
    required int expectedRevision,
    required String collectionId,
    required String displayName,
    required AccountSelectorPolicy policy,
  }) async {
    if (expectedRevision < 0) {
      throw const ControlContractException(
        'Code Library expected revision is invalid',
      );
    }
    return CodeLibraryAccountSelectorRevision.fromJson(
      await _mutation(
        'PUT',
        '/api/v1/code-library/account-selectors/${Uri.encodeComponent(id)}',
        expectedRevision: expectedRevision,
        body: {
          'collectionId': collectionId,
          'displayName': displayName,
          'policy': policy.toJson(),
        },
      ),
      'codeLibraryAccountSelector',
    );
  }

  @override
  Future<CodeLibraryAccountSelectorRevision> codeLibraryAccountSelectorRevision(
    String id,
    int revision,
  ) async {
    if (revision < 1) {
      throw const ControlContractException('Code Library revision is invalid');
    }
    return CodeLibraryAccountSelectorRevision.fromJson(
      await _read(
        '/api/v1/code-library/account-selectors/${Uri.encodeComponent(id)}/revisions/$revision',
      ),
      'codeLibraryAccountSelectorRevision',
    );
  }

  @override
  Future<EgressProfileCatalog> egressProfiles() async =>
      EgressProfileCatalog.fromJson(
        await _read('/api/v1/egress-profiles'),
        'egressProfiles',
      );

  @override
  Future<EgressDefaultSetting> egressDefault() async =>
      EgressDefaultSetting.fromJson(await _read('/api/v1/egress-default'));

  @override
  Future<EgressDefaultSetting> setEgressDefault(
    EgressDefaultSetting current,
    EgressProfileRevision? profile,
  ) async {
    if (profile != null) {
      EgressChoice.fromJson(profile.toJson(), 'defaultProfile');
    }
    final result = EgressDefaultSetting.fromJson(
      await _mutation(
        'PUT',
        '/api/v1/egress-default',
        expectedRevision: current.revision,
        body: {
          'profile': profile == null
              ? null
              : {'id': profile.id, 'revision': profile.revision},
        },
      ),
    );
    final expected = current.revision + (current.profile == profile ? 0 : 1);
    if (result.revision != expected || result.profile != profile) {
      throw const ControlContractException(
        'Default mutation acknowledgement is inconsistent',
      );
    }
    return result;
  }

  @override
  Future<EgressProfileRevision> publishEgressProfile({
    required String id,
    required int expectedRevision,
    required String displayName,
    required TrafficEgressPolicy policy,
  }) async {
    if (!_validResourceId(id) || expectedRevision < 0) {
      throw const ControlContractException(
        'Egress profile publish authority is invalid',
      );
    }
    return EgressProfileRevision.fromJson(
      await _mutation(
        'PUT',
        '/api/v1/egress-profiles/${Uri.encodeComponent(id)}',
        expectedRevision: expectedRevision,
        body: {'displayName': displayName, 'policy': policy.toJson()},
      ),
      'egressProfile',
    );
  }

  @override
  Future<EgressProfileRevision> importVlessEgressProfile({
    required String id,
    required int expectedRevision,
    required String displayName,
    required String uri,
    required TrafficResolverPolicy resolver,
    required String directDomains,
    VlessTLSImportOptions? tls,
  }) async {
    if (!_validResourceId(id) ||
        id == EgressProfileRevision.direct.id ||
        expectedRevision < 0 ||
        BigInt.from(expectedRevision) >= BigInt.parse('9223372036854775807')) {
      throw const ControlContractException(
        'Egress profile import authority is invalid',
      );
    }
    if (tls != null &&
        tls.mode == 'custom_ca' &&
        (tls.caPem == null ||
            tls.caPem!.trim().isEmpty ||
            utf8.encode(tls.caPem!).length > 64 * 1024)) {
      throw const ControlContractException('Custom CA input is invalid');
    }
    final response = await _mutation(
      'POST',
      '/api/v1/egress-profiles/import-vless',
      expectedRevision: expectedRevision,
      body: {
        'id': id,
        'displayName': displayName,
        'uri': uri,
        'resolver': resolver.toJson(),
        'directDomains': directDomains,
        if (tls != null)
          'tls': {
            'mode': tls.mode,
            if (tls.mode == 'custom_ca') 'caPem': tls.caPem,
          },
      },
    );
    final profile = EgressProfileRevision.fromJson(response, 'egressProfile');
    if (profile.id != id ||
        profile.revision != expectedRevision + 1 ||
        !profile.policy.proxy.isVless) {
      throw const ControlContractException(
        'Egress profile import acknowledgement is inconsistent',
      );
    }
    return profile;
  }

  @override
  Future<DeletionOutcome> deleteEgressProfile({
    required String id,
    required int expectedRevision,
  }) async {
    if (!_validResourceId(id) ||
        id == EgressProfileRevision.direct.id ||
        expectedRevision < 1) {
      throw const ControlContractException(
        'Egress profile deletion authority is invalid',
      );
    }
    return DeletionOutcome.fromJson(
      await _mutation(
        'DELETE',
        '/api/v1/egress-profiles/${Uri.encodeComponent(id)}',
        expectedRevision: expectedRevision,
      ),
      'egressProfileDelete',
    );
  }

  @override
  Future<EgressTestOutcome> testEgressProfile({
    String? egressId,
    int? revision,
    TrafficEgressPolicy? policy,
    VlessTestInput? vless,
  }) async {
    final body = <String, Object?>{
      'egressId': ?egressId,
      if (revision != null && revision > 0) 'revision': revision,
      if (policy != null) 'policy': policy.toJson(),
      if (vless != null)
        'vless': {
          'egressId': ?vless.egressId,
          if (vless.expectedRevision != null && vless.expectedRevision! > 0)
            'expectedRevision': vless.expectedRevision,
          if (vless.uri.isNotEmpty) 'uri': vless.uri,
          if (vless.tls != null)
            'tls': {
              'mode': vless.tls!.mode,
              if (vless.tls!.mode == 'custom_ca') 'caPem': vless.tls!.caPem,
            },
          'resolver': vless.resolver.toJson(),
          if (vless.directDomains.isNotEmpty)
            'directDomains': vless.directDomains,
        },
    };
    return EgressTestOutcome.fromJson(
      await _command(
        'POST',
        '/api/v1/egress-profiles/actions/test',
        body: body,
      ),
      'egressTest',
    );
  }

  @override
  Future<VlessProfileDescription> vlessProfileDescription(
    String id,
    int revision,
  ) async {
    if (!_validResourceId(id) ||
        revision < 1 ||
        BigInt.from(revision) > BigInt.parse('9223372036854775807')) {
      throw const ControlContractException(
        'VLESS settings authority is invalid',
      );
    }
    return VlessProfileDescription.fromJson(
      await _read(
        '/api/v1/egress-profiles/${Uri.encodeComponent(id)}/revisions/$revision/vless-settings',
      ),
      'vlessSettings',
    );
  }

  @override
  Future<EgressProfileRevision> egressProfileRevision(
    String id,
    int revision,
  ) async {
    if (!_validResourceId(id) || revision < 1) {
      throw const ControlContractException(
        'Egress profile revision authority is invalid',
      );
    }
    return EgressProfileRevision.fromJson(
      await _read(
        '/api/v1/egress-profiles/${Uri.encodeComponent(id)}/revisions/$revision',
      ),
      'egressProfileRevision',
    );
  }

  @override
  Future<EnvironmentPublishResult> publishEnvironmentDraft(
    String environmentId,
    int draftRevision,
  ) async {
    if (!_validResourceId(environmentId) || draftRevision < 1) {
      throw const ControlContractException(
        'Environment draft publish authority is invalid',
      );
    }
    return EnvironmentPublishResult.fromJson(
      await _mutation(
        'POST',
        '/api/v1/environments/${Uri.encodeComponent(environmentId)}/draft/actions/publish',
        expectedRevision: draftRevision,
      ),
      'environmentPublish',
      expectedEnvironmentId: environmentId,
      expectedDraftRevision: draftRevision,
    );
  }

  @override
  Future<EnvironmentAccountActivation> activateEnvironmentAccount(
    EnvironmentRecord environment,
    String routeId,
    String accountId,
  ) async {
    if (environment.systemOwned ||
        !_validResourceId(routeId) ||
        (accountId.isNotEmpty && !_validResourceId(accountId))) {
      throw const ControlContractException(
        'Environment Account activation input is invalid',
      );
    }
    return EnvironmentAccountActivation.fromJson(
      await _mutation(
        'PUT',
        '/api/v1/environments/${Uri.encodeComponent(environment.id)}/routes/${Uri.encodeComponent(routeId)}/active-account',
        expectedRevision: environment.revision,
        body: accountId.isEmpty
            ? {'mode': 'original'}
            : {'accountId': accountId},
      ),
      environmentId: environment.id,
      routeId: routeId,
      accountId: accountId,
    );
  }

  @override
  Future<CaptureAssignment> captureAssignment(String captureKey) async {
    final payload = await _read(
      '/api/v1/captures/${Uri.encodeComponent(captureKey)}/environment-assignment',
    );
    final assignment = CaptureAssignment.fromJson(payload, 'captureAssignment');
    if (assignment.captureKey != captureKey) {
      throw const ControlContractException(
        'Capture assignment identity is inconsistent',
      );
    }
    return assignment;
  }

  @override
  Future<CaptureClientProtections?> captureClientProtections(
    String captureKey,
  ) async {
    final Object? payload;
    try {
      payload = await _read(
        '/api/v1/captures/${Uri.encodeComponent(captureKey)}/client-protections',
      );
    } on ControlProblem catch (error) {
      // An older Runtime has no such route, and a Capture deleted since it was
      // listed has none to answer.
      if (error.status == 404) return null;
      rethrow;
    } on ControlContractException {
      return null;
    }
    final protections = CaptureClientProtections.tryParse(payload);
    return protections?.captureKey == captureKey ? protections : null;
  }

  @override
  Future<List<ProtocolPathCapability>?> protocolPaths() async {
    final Object? payload;
    try {
      payload = await _read('/api/v1/protocol-paths');
    } on ControlProblem catch (error) {
      if (error.status == 404) return null;
      rethrow;
    } on ControlContractException {
      return null;
    }
    try {
      return ProtocolPathCapability.listFromJson(payload, 'protocolPaths');
    } on ControlContractException {
      return null;
    }
  }

  @override
  Future<CaptureAssignment> applyLatestCaptureEnvironment(
    CaptureAssignment current,
  ) async {
    final payload = await _mutation(
      'POST',
      '/api/v1/captures/${Uri.encodeComponent(current.captureKey)}/environment-assignment/actions/apply-latest',
      expectedRevision: current.revision,
    );
    final assignment = CaptureAssignment.fromJson(payload, 'captureAssignment');
    if (assignment.captureKey != current.captureKey ||
        assignment.revision < current.revision) {
      throw const ControlContractException(
        'Capture assignment update is inconsistent',
      );
    }
    return assignment;
  }

  @override
  Future<ActivityPage> activities({
    String? cursor,
    int limit = 50,
    String? captureRunId,
    String? manualCaptureId,
    String? environmentId,
    String? conversationId,
  }) async {
    _validatePageRequest(cursor, limit);
    if ((captureRunId != null && !_validResourceId(captureRunId)) ||
        (manualCaptureId != null && !_validResourceId(manualCaptureId)) ||
        (captureRunId != null && manualCaptureId != null) ||
        (environmentId != null && !_validResourceId(environmentId)) ||
        (conversationId != null && !_validConversationId(conversationId))) {
      throw const ControlContractException('activity query is invalid');
    }
    final uri = Uri(
      path: '/api/v1/activities',
      queryParameters: {
        'kind': 'exchange',
        'limit': '$limit',
        'cursor': ?cursor,
        'captureRunId': ?captureRunId,
        'manualCaptureId': ?manualCaptureId,
        'environmentId': ?environmentId,
        'conversationId': ?conversationId,
      },
    );
    return ActivityPage.fromJson(await _read(uri.toString()), 'activities');
  }

  @override
  Future<ExchangeSummary> activitySummary(ActivitySummaryScope scope) async {
    final uri = Uri(
      path: '/api/v1/activities/summary',
      queryParameters: scope.toQueryParameters(),
    );
    final result = ExchangeSummary.fromJson(
      await _read(uri.toString()),
      'activitySummary',
    );
    if (result.scope != scope) {
      throw const ControlContractException('activity summary scope changed');
    }
    return result;
  }

  @override
  Future<EvidenceSearchPage> searchEvidence(
    EvidenceSearchRequest request,
  ) async {
    _validatePageRequest(request.cursor, request.limit);
    if (!request.valid) {
      throw const ControlContractException('evidence search is invalid');
    }
    final uri = Uri(
      path: '/api/v1/evidence/search',
      queryParameters: {
        'limit': '${request.limit}',
        'cursor': ?request.cursor,
        if (request.query.isNotEmpty) 'q': request.query,
        if (request.environmentId.isNotEmpty)
          'environmentId': request.environmentId,
        if (request.accountId.isNotEmpty) 'accountId': request.accountId,
        if (request.model.isNotEmpty) 'model': request.model,
        if (request.tool.isNotEmpty) 'tool': request.tool,
        if (request.status.isNotEmpty) 'status': request.status,
        if (request.reason.isNotEmpty) 'reason': request.reason,
        if (request.from != null)
          'from': request.from!.toUtc().toIso8601String(),
        if (request.until != null)
          'until': request.until!.toUtc().toIso8601String(),
      },
    );
    return EvidenceSearchPage.fromJson(
      await _read(uri.toString()),
      'evidenceSearch',
    );
  }

  @override
  Future<ConversationPage> conversations({
    String? cursor,
    int limit = 50,
    String? captureRunId,
    String? manualCaptureId,
  }) async {
    _validatePageRequest(cursor, limit);
    if ((captureRunId != null && !_validResourceId(captureRunId)) ||
        (manualCaptureId != null && !_validResourceId(manualCaptureId)) ||
        (captureRunId != null && manualCaptureId != null)) {
      throw const ControlContractException('Conversation query is invalid');
    }
    final uri = Uri(
      path: '/api/v1/conversations',
      queryParameters: {
        'limit': '$limit',
        'cursor': ?cursor,
        'captureRunId': ?captureRunId,
        'manualCaptureId': ?manualCaptureId,
      },
    );
    return ConversationPage.fromJson(
      await _read(uri.toString()),
      'conversations',
    );
  }

  @override
  Future<ExchangeDetail> exchange(
    String exchangeId, {
    String contentView = 'incremental',
  }) async {
    if (!_validResourceId(exchangeId) ||
        !const {'incremental', 'full', 'reading'}.contains(contentView)) {
      throw const ControlContractException('Exchange query is invalid');
    }
    final uri = Uri(
      path: '/api/v1/exchanges/${Uri.encodeComponent(exchangeId)}',
      queryParameters: {
        'contentView': contentView,
        if (_pagedExchangeReads) 'contentMode': 'paged',
      },
    );
    Object? payload;
    try {
      payload = await _read(uri.toString());
    } on ControlProblem catch (problem) {
      if (contentView == 'reading' &&
          problem.status == 422 &&
          const {
            'invalid_request',
            'invalid_control_request',
          }.contains(problem.reasonCode)) {
        return exchange(exchangeId, contentView: 'incremental');
      }
      // Older Runtimes reject the new query. Keep small legacy reads usable;
      // the ordinary 2 MiB guard is never relaxed, including on this fallback.
      if (!_pagedExchangeReads ||
          problem.status != 422 ||
          problem.reasonCode != 'invalid_request') {
        rethrow;
      }
      _pagedExchangeReads = false;
      payload = await _read(
        uri.replace(queryParameters: {'contentView': contentView}).toString(),
      );
    }
    final detail = ExchangeDetail.fromJson(payload, 'exchange');
    final projection = detail.content.requestProjection;
    if (detail.id != exchangeId ||
        (projection != null && projection.view != contentView)) {
      throw const ControlContractException(
        'Exchange response does not match the requested projection',
      );
    }
    return detail;
  }

  @override
  Future<ExchangeContentPage> exchangeContentPage(
    String exchangeId,
    String cursor,
  ) async {
    if (!_validResourceId(exchangeId) || !isValidContentCursor(cursor)) {
      throw const ControlContractException(
        'Exchange content cursor is invalid',
      );
    }
    final uri = Uri(
      path: '/api/v1/exchanges/${Uri.encodeComponent(exchangeId)}',
      queryParameters: {'contentMode': 'paged', 'contentCursor': cursor},
    );
    final page = ExchangeContentPage.fromJson(
      await _read(uri.toString()),
      'contentPage',
    );
    if (page.exchangeId != exchangeId) {
      throw const ControlContractException(
        'content page belongs to another Exchange',
      );
    }
    return page;
  }

  @override
  Future<RawEvidencePage> rawEvidence(String exchangeId) async {
    if (!_validRawEvidenceIdentity(exchangeId)) {
      throw const ControlContractException('Raw evidence query is invalid');
    }
    await _ensureFreshSession();
    final response = await _send(
      'GET',
      '/api/v1/exchanges/${Uri.encodeComponent(exchangeId)}/raw-evidence',
      token: _session.readToken,
      expectedStatus: 200,
    );
    if (response.headers.value('cache-control') != 'no-store') {
      throw const ControlContractException(
        'Raw evidence response can be cached',
      );
    }
    return RawEvidencePage.fromJson(
      response.payload,
      'rawEvidence',
      expectedExchangeId: exchangeId,
    );
  }

  @override
  Future<ToolResultPage> toolResults(
    String exchangeId,
    String callId, {
    String? cursor,
  }) async {
    if (!_validResourceId(exchangeId) ||
        callId.isEmpty ||
        callId.length > 512 ||
        (cursor != null &&
            (cursor.length > 8192 ||
                !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cursor)))) {
      throw const ControlContractException('Tool result query is invalid');
    }
    final uri = Uri(
      path: '/api/v1/exchanges/${Uri.encodeComponent(exchangeId)}/tool-results',
      queryParameters: {'callId': callId, 'cursor': ?cursor},
    );
    return ToolResultPage.fromJson(
      await _read(uri.toString()),
      exchangeId,
      callId,
    );
  }

  @override
  Future<RevealedRawEvidence> revealRawEvidence({
    required String envelopeId,
  }) async {
    if (!_validRawEvidenceIdentity(envelopeId)) {
      throw const ControlContractException('Raw evidence reveal is invalid');
    }
    await _ensureFreshSession();
    final response = await _send(
      'POST',
      '/api/v1/raw-evidence/${Uri.encodeComponent(envelopeId)}/actions/reveal?bodyView=decoded',
      token: _session.writeToken,
      expectedStatus: 200,
      maximumResponseBytes: _maximumRawRevealResponseBytes,
    );
    if (response.headers.value('cache-control') != 'no-store') {
      throw const ControlContractException(
        'Revealed raw evidence response can be cached',
      );
    }
    return RevealedRawEvidence.fromJson(
      response.payload,
      'rawReveal',
      expectedEnvelopeId: envelopeId,
    );
  }

  @override
  Future<RetainedImagePreview> previewRawImage({
    required String envelopeId,
    required String fingerprint,
  }) async {
    if (!_validRawEvidenceIdentity(envelopeId) ||
        !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(fingerprint)) {
      throw const ControlContractException('Image preview identity is invalid');
    }
    await _ensureFreshSession();
    final uri = Uri(
      path:
          '/api/v1/raw-evidence/${Uri.encodeComponent(envelopeId)}/actions/reveal',
      queryParameters: {'bodyView': 'image', 'fingerprint': fingerprint},
    );
    final response = await _send(
      'POST',
      uri.toString(),
      token: _session.writeToken,
      expectedStatus: 200,
      maximumResponseBytes: 6 << 20,
    );
    if (response.headers.value('cache-control') != 'no-store') {
      throw const ControlContractException('Image preview may be cached');
    }
    return RetainedImagePreview.fromJson(response.payload, fingerprint);
  }

  @override
  Future<ScriptActivity> scriptActivity({int days = 7}) async =>
      ScriptActivity.fromJson(
        await _read('/api/v1/scripts/activity?days=$days'),
        'scriptActivity',
      );

  @override
  Future<List<ApprovalRecord>> pendingApprovals() async {
    final page = requireObject(
      await _read('/api/v1/approvals?state=pending&limit=50'),
      'approvals',
    );
    requireFields(page, 'approvals', required: const {'items'});
    final items = requireList(page['items'], 'approvals.items');
    if (items.length > 50) {
      throw const ControlContractException(
        'pending approval response exceeds the requested page',
      );
    }
    final records = items.indexed
        .map(
          (entry) =>
              ApprovalRecord.fromJson(entry.$2, 'approvals.items[${entry.$1}]'),
        )
        .toList(growable: false);
    if (records.any((record) => record.state != 'pending')) {
      throw const ControlContractException(
        'pending approval response contains a resolved record',
      );
    }
    return records;
  }

  @override
  Future<List<ApprovalRecord>> decidedApprovals() async {
    final page = requireObject(
      await _read('/api/v1/approvals?limit=100'),
      'approvals',
    );
    requireFields(page, 'approvals', required: const {'items'});
    return decidedApprovalsOf(requireList(page['items'], 'approvals.items'));
  }

  @override
  Future<String> revealRawHeader({
    required String envelopeId,
    required String name,
  }) async {
    if (!_validRawEvidenceIdentity(envelopeId) ||
        name.length > 256 ||
        !RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$").hasMatch(name)) {
      throw const ControlContractException('Raw header reveal is invalid');
    }
    await _ensureFreshSession();
    final response = await _send(
      'POST',
      '/api/v1/raw-evidence/${Uri.encodeComponent(envelopeId)}/actions/reveal-header',
      token: _session.writeToken,
      body: {'headerName': name},
      expectedStatus: 200,
      maximumResponseBytes: 128 * 1024,
    );
    final payload = requireObject(response.payload, 'rawHeader');
    requireFields(
      payload,
      'rawHeader',
      required: const {'envelopeId', 'name', 'value'},
    );
    final value = requireStringValue(payload, 'value', 'rawHeader');
    if (response.headers.value('cache-control') != 'no-store' ||
        payload['envelopeId'] != envelopeId ||
        requireString(payload, 'name', 'rawHeader').toLowerCase() !=
            name.toLowerCase() ||
        utf8.encode(value).length > 16 * 1024 ||
        RegExp(r'[\u0000\r\n]').hasMatch(value)) {
      throw const ControlContractException('Raw header reveal is inconsistent');
    }
    return value;
  }

  @override
  Future<NetworkData> loadNetwork() async {
    final values = await Future.wait<Object?>([
      pendingApprovals(),
      connections(),
      egressAttempts(),
      _read('/api/v1/policies/connections'),
    ]);
    return NetworkData(
      approvals: values[0]! as List<ApprovalRecord>,
      connections: values[1]! as ConnectionPage,
      egressAttempts: values[2]! as EgressAttemptPage,
      rules: ConnectionRuleSet.fromJson(values[3], 'connectionRules'),
    );
  }

  @override
  Future<RuntimeServerAccess> serverAccess() async =>
      RuntimeServerAccess.fromJson(
        await _read('/api/v1/server/access'),
        'serverAccess',
      );

  @override
  Future<ServerIpAllowlist> serverIpAllowlist() async =>
      ServerIpAllowlist.fromJson(
        await _read('/api/v1/server/ip-allowlist'),
        'serverIpAllowlist',
      );

  @override
  Future<ServerIpAllowlist> replaceServerIpAllowlist({
    required int revision,
    required List<String> ranges,
  }) async => ServerIpAllowlist.fromJson(
    await _command(
      'PUT',
      '/api/v1/server/ip-allowlist',
      body: {'revision': revision, 'ranges': ranges},
    ),
    'serverIpAllowlist',
  );

  @override
  Future<RuntimeRootCertificate> runtimeRootCA() async =>
      RuntimeRootCertificate.fromJson(
        await _read('/api/v1/server/root-ca', maximumResponseBytes: 128 * 1024),
        'runtimeRootCA',
      );

  @override
  Future<List<RuntimeUser>> runtimeUsers() async {
    final value = requireObject(
      await _read('/api/v1/server/runtime-users'),
      'runtimeUsers',
    );
    requireFields(value, 'runtimeUsers', required: const {'schema', 'items'});
    if (requireString(value, 'schema', 'runtimeUsers') !=
        'vibermate-runtime-user-list-v1') {
      throw const ControlContractException(
        'Runtime User list schema is unsupported',
      );
    }
    final items = requireList(value['items'], 'runtimeUsers.items');
    if (items.length > 10000) {
      throw const ControlContractException('Runtime User list is too large');
    }
    return items.indexed
        .map(
          (entry) =>
              RuntimeUser.fromJson(entry.$2, 'runtimeUsers.items[${entry.$1}]'),
        )
        .toList(growable: false);
  }

  @override
  Future<RuntimeUsageReport> runtimeUsage(RuntimeUsageQuery query) async {
    final uri = Uri(
      path: _selfScoped
          ? '/api/v1/server/me/usage'
          : '/api/v1/server/runtime-users/usage',
      queryParameters: query.toQueryParameters(),
    );
    final report = RuntimeUsageReport.fromJson(
      await _read(uri.toString()),
      'runtimeUsage',
    );
    if (report.period.from != query.from ||
        report.period.until != query.until ||
        report.period.timeZone != query.timeZone ||
        report.dimension != query.groupBy ||
        report.filters.length != query.filters.length ||
        query.filters.entries.any(
          (entry) => report.filters[entry.key] != entry.value,
        ) ||
        report.groups.length > query.limit ||
        (query.snapshot.isNotEmpty && report.snapshot != query.snapshot)) {
      throw const ControlContractException(
        'usage response does not match its requested scope',
      );
    }
    return report;
  }

  @override
  Future<RuntimeUsageCollection> setUsageCollection({
    required bool enabled,
    required int retentionDays,
    required int revision,
  }) async {
    if (_selfScoped ||
        retentionDays < 1 ||
        retentionDays > 365 ||
        revision < 1) {
      throw const ControlContractException('invalid usage collection policy');
    }
    return RuntimeUsageCollection.fromJson(
      await _command(
        'PATCH',
        '/api/v1/server/runtime-users/usage/collection',
        body: {
          'enabled': enabled,
          'retentionDays': retentionDays,
          'revision': revision,
        },
      ),
      'usageCollection',
    );
  }

  @override
  Future<RuntimeUser> createRuntimeUser({
    required String username,
    required String password,
  }) async {
    if (username.isEmpty || password.isEmpty) {
      throw const ControlContractException(
        'Runtime User credentials are incomplete',
      );
    }
    final created = RuntimeUser.fromJson(
      await _command(
        'POST',
        '/api/v1/server/runtime-users',
        expectedStatus: 201,
        body: {
          'schema': 'vibermate-runtime-user-create-v1',
          'username': username,
          'password': password,
        },
      ),
      'runtimeUser',
    );
    if (created.username != username || !created.active) {
      throw const ControlContractException(
        'created Runtime User is inconsistent',
      );
    }
    return created;
  }

  @override
  Future<RuntimeUser> setRuntimeUserEnabled(
    String userId, {
    required bool enabled,
  }) async {
    if (userId.isEmpty) {
      throw const ControlContractException('Runtime User ID is empty');
    }
    final updated = RuntimeUser.fromJson(
      await _command(
        'PATCH',
        '/api/v1/server/runtime-users/${Uri.encodeComponent(userId)}',
        body: {
          'schema': 'vibermate-runtime-user-update-v1',
          'state': enabled ? 'active' : 'disabled',
        },
      ),
      'runtimeUser',
    );
    if (updated.id != userId || updated.active != enabled) {
      throw const ControlContractException(
        'updated Runtime User is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<RuntimeUser> replaceRuntimeUserPassword({
    required String userId,
    required String password,
  }) async {
    if (userId.isEmpty || password.length < 8) {
      throw const ControlContractException(
        'Runtime User password replacement is invalid',
      );
    }
    final updated = RuntimeUser.fromJson(
      await _command(
        'PATCH',
        '/api/v1/server/runtime-users/${Uri.encodeComponent(userId)}/password',
        body: {
          'schema': 'vibermate-runtime-user-password-v1',
          'password': password,
        },
      ),
      'runtimeUser',
    );
    if (updated.id != userId || !updated.active) {
      throw const ControlContractException(
        'updated Runtime User is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<RuntimeUser> setRuntimeUserPolicy({
    required String userId,
    required bool allEnvironments,
    required List<String> allowedEnvironmentIds,
    required int dailyAgentApiCallWarning,
    required int dailyTokenWarning,
  }) async {
    if (userId.isEmpty ||
        allEnvironments && allowedEnvironmentIds.isNotEmpty ||
        allowedEnvironmentIds.length > 128 ||
        dailyAgentApiCallWarning < 0 ||
        dailyTokenWarning < 0) {
      throw const ControlContractException('Runtime User policy is invalid');
    }
    final updated = RuntimeUser.fromJson(
      await _command(
        'PATCH',
        '/api/v1/server/runtime-users/${Uri.encodeComponent(userId)}/policy',
        body: {
          'schema': 'vibermate-runtime-user-policy-v1',
          'allEnvironments': allEnvironments,
          'allowedEnvironmentIds': allowedEnvironmentIds,
          'dailyAgentApiCallWarning': dailyAgentApiCallWarning,
          'dailyTokenWarning': dailyTokenWarning,
        },
      ),
      'runtimeUser',
    );
    if (updated.id != userId) {
      throw const ControlContractException(
        'updated Runtime User policy is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<UpstreamModelCatalog> upstreamModels(
    String endpointId, {
    required String accountId,
    bool refresh = false,
    bool codexCapabilities = false,
  }) async {
    if (!_validResourceId(endpointId) || !_validResourceId(accountId)) {
      throw const ControlContractException(
        'upstream Endpoint or Account ID is invalid',
      );
    }
    final query = Uri(
      queryParameters: {
        'accountId': accountId,
        if (refresh) 'refresh': '1',
        if (codexCapabilities) 'codexCapabilities': '1',
      },
    ).query;
    final payload = await _read(
      '/api/v1/upstream-endpoints/${Uri.encodeComponent(endpointId)}/models?$query',
      responseTimeout: _modelDiscoveryTimeout,
    );
    final catalog = UpstreamModelCatalog.fromJson(payload, 'upstreamModels');
    if (catalog.endpointId != endpointId || catalog.accountId != accountId) {
      throw const ControlContractException(
        'upstream model catalog names another Endpoint or Account',
      );
    }
    return catalog;
  }

  @override
  Future<ClientModelCatalog> clientModels(String protocol) async {
    if (!const {
      'anthropic_messages',
      'openai_responses',
      'openai_chat',
    }.contains(protocol)) {
      throw const ControlContractException('client protocol is invalid');
    }
    final query = Uri(queryParameters: {'protocol': protocol}).query;
    final payload = await _read('/api/v1/client-models?$query');
    final catalog = ClientModelCatalog.fromJson(payload, 'clientModels');
    if (catalog.protocol != protocol) {
      throw const ControlContractException(
        'client model catalog names another protocol',
      );
    }
    return catalog;
  }

  @override
  Future<UpstreamEndpoint> createUpstreamEndpoint({
    required String id,
    required String displayName,
    required String origin,
    required List<String> backendProtocols,
  }) async {
    final protocols = upstreamBackendProtocols
        .where(backendProtocols.contains)
        .toList(growable: false);
    if (!_validResourceId(id) ||
        !_validDisplayLabel(displayName) ||
        !isCanonicalProviderOrigin(origin) ||
        !validUpstreamBackendProtocols(backendProtocols) ||
        protocols.length != backendProtocols.length) {
      throw const ControlContractException(
        'upstream Endpoint input is invalid',
      );
    }
    final payload = await _mutation(
      'POST',
      '/api/v1/upstream-endpoints',
      expectedRevision: 0,
      expectedStatus: 201,
      body: {
        'id': id,
        'displayName': displayName,
        'origin': origin,
        'backendProtocols': protocols,
      },
    );
    final created = UpstreamEndpoint.fromJson(payload, 'upstreamEndpoint');
    if (created.id != id ||
        created.realmId != id ||
        created.revision != 1 ||
        created.backendProtocols.join('\u0000') != protocols.join('\u0000')) {
      throw const ControlContractException(
        'created upstream Endpoint response is inconsistent',
      );
    }
    return created;
  }

  @override
  Future<ProviderAccount> createProviderAccount({
    required String id,
    required String displayName,
    required String upstreamEndpointId,
    bool unlinked = false,
    required String kind,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
  }) async {
    headerPolicy.validate(accountKind: kind);
    if (!_validResourceId(id) ||
        !_validDisplayLabel(displayName) ||
        !_validResourceId(upstreamEndpointId) ||
        !const {
          'anthropic_api_key',
          'bearer_token',
          'codex_oauth',
        }.contains(kind) ||
        (kind == 'codex_oauth'
            ? secret.isNotEmpty || !_validCodexAuthJSON(codexAuthJson)
            : !_validSecret(secret) || codexAuthJson.isNotEmpty)) {
      throw const ControlContractException('Provider Account input is invalid');
    }
    final payload = await _mutation(
      'POST',
      '/api/v1/provider-accounts',
      expectedRevision: 0,
      expectedStatus: 201,
      body: {
        'id': id,
        'displayName': displayName,
        'upstreamEndpointId': upstreamEndpointId,
        'unlinked': unlinked,
        'kind': kind,
        if (kind == 'codex_oauth')
          'codexAuthJson': codexAuthJson
        else
          'secret': secret,
        ...headerPolicy.toJson(),
      },
    );
    final created = ProviderAccount.fromJson(payload, 'providerAccount');
    if (created.id != id ||
        (unlinked
            ? created.linkedEndpointIds.isNotEmpty
            : !created.isLinkedTo(upstreamEndpointId)) ||
        created.kind != kind ||
        created.credentialState != 'ready' ||
        created.credentialEpoch != 1) {
      throw const ControlContractException(
        'created Provider Account response is inconsistent',
      );
    }
    return created;
  }

  @override
  Future<CodexLogin> startCodexLogin({
    required String accountId,
    required String upstreamEndpointId,
    required String displayName,
    required String callbackMode,
    bool unlinked = true,
  }) async {
    if (!_validResourceId(accountId) ||
        !_validResourceId(upstreamEndpointId) ||
        utf8.encode(displayName).length > 256 ||
        !const {'loopback', 'manual'}.contains(callbackMode)) {
      throw const ControlContractException('Codex login input is invalid');
    }
    return CodexLogin.fromJson(
      await _mutation(
        'POST',
        '/api/v1/codex-oauth/logins',
        expectedRevision: 0,
        expectedStatus: 201,
        body: {
          'accountId': accountId,
          'upstreamEndpointId': upstreamEndpointId,
          'displayName': displayName,
          'callbackMode': callbackMode,
          if (!unlinked) 'unlinked': false,
        },
      ),
    );
  }

  @override
  Future<CodexLogin> startCodexReauthorization({
    required ProviderAccount account,
    required String callbackMode,
  }) async {
    if (!_validResourceId(account.id) ||
        account.kind != 'codex_oauth' ||
        account.credentialEpoch <= 0 ||
        !const {'loopback', 'manual'}.contains(callbackMode)) {
      throw const ControlContractException(
        'Codex reauthorization input is invalid',
      );
    }
    return CodexLogin.fromJson(
      await _mutation(
        'POST',
        '/api/v1/codex-oauth/logins',
        expectedRevision: account.credentialEpoch,
        expectedStatus: 201,
        body: {
          'mode': 'reauthorize',
          'accountId': account.id,
          'callbackMode': callbackMode,
        },
      ),
    );
  }

  String _codexLoginPath(String loginId) {
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(loginId)) {
      throw const ControlContractException('Codex login ID is invalid');
    }
    return '/api/v1/codex-oauth/logins/$loginId';
  }

  @override
  Future<CodexLogin> codexLoginStatus(String loginId) async {
    final view = CodexLogin.fromJson(
      await _command('GET', _codexLoginPath(loginId)),
    );
    if (view.id != loginId) {
      throw const ControlContractException('Codex login ID changed');
    }
    return view;
  }

  @override
  Future<CodexLogin> completeCodexLogin(
    String loginId,
    String callbackUrl,
  ) async {
    if (utf8.encode(callbackUrl).length > 16 * 1024) {
      throw const ControlContractException('Codex callback is too large');
    }
    final view = CodexLogin.fromJson(
      await _mutation(
        'POST',
        '${_codexLoginPath(loginId)}/callback',
        expectedRevision: 0,
        body: {'callbackUrl': callbackUrl},
        responseTimeout: const Duration(seconds: 30),
      ),
    );
    if (view.id != loginId) {
      throw const ControlContractException('Codex login ID changed');
    }
    return view;
  }

  @override
  Future<void> cancelCodexLogin(String loginId) async {
    await _mutation(
      'DELETE',
      _codexLoginPath(loginId),
      expectedRevision: 0,
      expectedStatus: 204,
    );
  }

  @override
  Future<ProviderAccount> replaceProviderAccountCredential({
    required ProviderAccount account,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
  }) async {
    headerPolicy.validate(accountKind: account.kind);
    if (!_validResourceId(account.id) ||
        (account.kind == 'codex_oauth'
            ? secret.isNotEmpty || !_validCodexAuthJSON(codexAuthJson)
            : !_validSecret(secret) || codexAuthJson.isNotEmpty)) {
      throw const ControlContractException(
        'Provider Account credential input is invalid',
      );
    }
    final payload = await _mutation(
      'PUT',
      '/api/v1/provider-accounts/${Uri.encodeComponent(account.id)}/credential',
      expectedRevision: account.credentialEpoch,
      body: {
        if (account.kind == 'codex_oauth')
          'codexAuthJson': codexAuthJson
        else
          'secret': secret,
        ...headerPolicy.toJson(),
      },
    );
    final updated = ProviderAccount.fromJson(payload, 'providerAccount');
    if (updated.id != account.id ||
        updated.credentialOrigin != account.credentialOrigin ||
        updated.kind != account.kind ||
        updated.credentialState != 'ready' ||
        updated.credentialEpoch != account.credentialEpoch + 1) {
      throw const ControlContractException(
        'Provider Account credential response is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<ProviderAccount> refreshProviderAccountCredential(
    ProviderAccount account,
  ) async {
    if (!_validResourceId(account.id) ||
        account.kind != 'codex_oauth' ||
        !account.usable) {
      throw const ControlContractException(
        'This credential cannot be refreshed',
      );
    }
    final payload = await _mutation(
      'POST',
      '/api/v1/provider-accounts/${account.id}/credential/refresh',
      expectedRevision: account.credentialEpoch,
      responseTimeout: _modelDiscoveryTimeout,
    );
    final updated = ProviderAccount.fromJson(payload, 'providerAccount');
    if (updated.id != account.id ||
        updated.credentialOrigin != account.credentialOrigin ||
        updated.kind != account.kind ||
        updated.credentialState != 'ready' ||
        updated.credentialEpoch <= account.credentialEpoch ||
        updated.codexOAuth?.chatgptAccountId !=
            account.codexOAuth?.chatgptAccountId) {
      throw const ControlContractException(
        'Refreshed credential response is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<AccountResetRedemption> redeemAccountResetCredit(
    ProviderAccount account,
    String creditId,
  ) async {
    if (!_validResourceId(account.id) ||
        account.kind != 'codex_oauth' ||
        !account.usable ||
        account.revision < 1 ||
        creditId.isEmpty ||
        creditId.length > 256 ||
        creditId.runes.any((value) => value < 32 || value == 127)) {
      throw const ControlContractException('reset redemption input is invalid');
    }
    await _ensureFreshSession();
    final response = await _send(
      'POST',
      '/api/v1/provider-accounts/${Uri.encodeComponent(account.id)}/actions/redeem-reset-credit',
      token: _session.writeToken,
      expectedStatus: 200,
      responseTimeout: _modelDiscoveryTimeout,
      body: {'creditId': creditId},
      headers: {
        'if-match': '${account.revision}',
        'Idempotency-Key': _newCapability(),
      },
    );
    final result = AccountResetRedemption.fromJson(response.payload);
    if (result.accountId != account.id ||
        result.creditId != creditId ||
        result.credentialEpoch < account.credentialEpoch) {
      throw const ControlContractException('reset redemption account changed');
    }
    return result;
  }

  @override
  Future<ProviderAccount> setProviderAccountNote(
    ProviderAccount account,
    String note,
  ) async {
    note = note.trim();
    if (!_validResourceId(account.id) || !validProviderAccountNote(note)) {
      throw const ControlContractException('Provider Account note is invalid');
    }
    final payload = await _mutation(
      'PUT',
      '/api/v1/provider-accounts/${Uri.encodeComponent(account.id)}/note',
      expectedRevision: account.noteRevision,
      body: {'note': note},
    );
    final updated = ProviderAccount.fromJson(payload, 'providerAccount');
    if (updated.id != account.id ||
        updated.note != note ||
        updated.noteRevision !=
            account.noteRevision + (note == account.note ? 0 : 1) ||
        updated.revision != account.revision ||
        updated.kind != account.kind ||
        updated.credentialOrigin != account.credentialOrigin) {
      throw const ControlContractException(
        'Provider Account note response is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<ProviderAccount> setProviderAccountSettings(
    ProviderAccount account, {
    required EgressProfileRevision? egressProfile,
    required bool automaticRefresh,
    String? cyberAccessProgram,
    bool? allowTranslatedClients,
  }) async {
    final selectedProgram = cyberAccessProgram ?? account.cyberAccessProgram;
    final selectedTranslated =
        allowTranslatedClients ?? account.allowTranslatedClients;
    if (!_validResourceId(account.id) ||
        !providerAccountCyberAccessPrograms.contains(selectedProgram) ||
        automaticRefresh && !account.supportsAutomaticRefresh ||
        selectedTranslated && !account.supportsTranslatedClients) {
      throw const ControlContractException(
        'Provider Account settings are invalid',
      );
    }
    final requestBody = <String, Object?>{
      'automaticRefresh': automaticRefresh,
      'cyberAccessProgram': selectedProgram,
      'egressProfile': egressProfile == null
          ? null
          : {'id': egressProfile.id, 'revision': egressProfile.revision},
      if (account.supportsTranslatedClients || allowTranslatedClients != null)
        'allowTranslatedClients': selectedTranslated,
    };
    final payload = await _mutation(
      'PUT',
      '/api/v1/provider-accounts/${Uri.encodeComponent(account.id)}/settings',
      expectedRevision: account.settingsRevision,
      body: requestBody,
    );
    final updated = ProviderAccount.fromJson(payload, 'providerAccount');
    final changed =
        account.egressProfile != egressProfile ||
        account.automaticRefresh != automaticRefresh ||
        account.cyberAccessProgram != selectedProgram ||
        account.allowTranslatedClients != selectedTranslated;
    if (updated.id != account.id ||
        updated.revision != account.revision ||
        updated.kind != account.kind ||
        updated.realmId != account.realmId ||
        updated.credentialOrigin != account.credentialOrigin ||
        updated.settingsRevision !=
            account.settingsRevision + (changed ? 1 : 0) ||
        updated.automaticRefresh != automaticRefresh ||
        updated.cyberAccessProgram != selectedProgram ||
        updated.allowTranslatedClients != selectedTranslated ||
        updated.egressProfile != egressProfile) {
      throw const ControlContractException(
        'Provider Account settings response is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<ProviderAccount> setProviderAccountAssociation({
    required ProviderAccount account,
    required UpstreamEndpoint endpoint,
    required bool linked,
  }) async {
    if (!_validResourceId(account.id) ||
        !_validResourceId(endpoint.id) ||
        linked && !account.canLinkTo(endpoint)) {
      throw const ControlContractException(
        'Account association is incompatible',
      );
    }
    final payload = await _mutation(
      'PUT',
      '/api/v1/provider-accounts/${Uri.encodeComponent(account.id)}/associations/${Uri.encodeComponent(endpoint.id)}',
      expectedRevision: account.associationRevision,
      body: {'linked': linked},
    );
    final updated = ProviderAccount.fromJson(payload, 'providerAccount');
    final expectedLinks = {...account.linkedEndpointIds};
    linked ? expectedLinks.add(endpoint.id) : expectedLinks.remove(endpoint.id);
    if (updated.id != account.id ||
        updated.credentialOrigin != account.credentialOrigin ||
        updated.kind != account.kind ||
        updated.revision != account.revision ||
        updated.realmId != account.realmId ||
        updated.linkedEndpointIds.length != expectedLinks.length ||
        !updated.linkedEndpointIds.every(expectedLinks.contains) ||
        updated.isLinkedTo(endpoint.id) != linked ||
        updated.associationRevision !=
            account.associationRevision +
                (account.isLinkedTo(endpoint.id) == linked ? 0 : 1)) {
      throw const ControlContractException(
        'Account association response is inconsistent',
      );
    }
    return updated;
  }

  @override
  Future<ProviderAccountDeleteResult> deleteProviderAccount(
    ProviderAccount account,
  ) async {
    if (!_validResourceId(account.id)) {
      throw const ControlContractException('Provider Account ID is invalid');
    }
    final payload = await _mutation(
      'DELETE',
      '/api/v1/provider-accounts/${Uri.encodeComponent(account.id)}',
      expectedRevision: account.credentialEpoch,
    );
    return ProviderAccountDeleteResult.fromJson(
      payload,
      'providerAccountDelete',
    );
  }

  @override
  Future<DeletionOutcome> deleteEnvironment(String environmentId) => _delete(
    '/api/v1/environments/${Uri.encodeComponent(environmentId)}',
    'environmentDelete',
    valid: _validResourceId(environmentId),
    subject: 'Environment ID',
  );

  @override
  Future<DeletionOutcome> deleteUpstreamEndpoint(String endpointId) => _delete(
    '/api/v1/upstream-endpoints/${Uri.encodeComponent(endpointId)}',
    'upstreamEndpointDelete',
    valid: _validResourceId(endpointId),
    subject: 'Upstream Endpoint ID',
  );

  @override
  Future<DeletionOutcome> deleteCapture(String captureKey) => _delete(
    '/api/v1/captures/${Uri.encodeComponent(captureKey)}',
    'captureDelete',
    valid:
        captureKey.startsWith('managed_run:') ||
        captureKey.startsWith('manual_capture:'),
    subject: 'Capture key',
  );

  @override
  Future<DeletionOutcome> clearEvidence() async => DeletionOutcome.fromJson(
    await _mutation(
      'POST',
      '/api/v1/evidence/actions/clear',
      expectedRevision: 0,
    ),
    'evidenceClear',
  );

  /// Every destructive operation answers the same shape, so they share one
  /// call. The expected revision is deliberately absent: a delete is guarded by
  /// its holders, not by a revision the user would have to hold on to.
  Future<DeletionOutcome> _delete(
    String path,
    String contractPath, {
    required bool valid,
    required String subject,
  }) async {
    if (!valid) {
      throw ControlContractException('$subject is invalid');
    }
    return DeletionOutcome.fromJson(
      await _mutation('DELETE', path, expectedRevision: 0),
      contractPath,
    );
  }

  @override
  Future<ConnectionPage> connections({String? cursor, int limit = 50}) async {
    _validatePageRequest(cursor, limit);
    final query = <String, String>{'limit': '$limit', 'view': 'latest'};
    if (cursor != null) query['cursor'] = cursor;
    final uri = Uri(path: '/api/v1/connections', queryParameters: query);
    final value = requireObject(await _read(uri.toString()), 'connections');
    final items = requireList(value['items'], 'connections.items');
    return ConnectionPage(
      items: items.indexed
          .map(
            (entry) => ConnectionRecord.fromJson(
              entry.$2,
              'connections.items[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      nextCursor: optionalString(value, 'nextCursor', 'connections'),
    );
  }

  @override
  Future<EgressAttemptPage> egressAttempts({
    String? cursor,
    int limit = 50,
    String? proxyId,
  }) async {
    _validatePageRequest(cursor, limit);
    final query = <String, String>{'limit': '$limit'};
    if (cursor != null) query['cursor'] = cursor;
    if (proxyId != null && proxyId.isNotEmpty) query['proxyId'] = proxyId;
    final uri = Uri(path: '/api/v1/egress-attempts', queryParameters: query);
    final value = requireObject(await _read(uri.toString()), 'egressAttempts');
    final items = requireList(value['items'], 'egressAttempts.items');
    return EgressAttemptPage(
      items: items.indexed
          .map(
            (entry) => EgressAttemptRecord.fromJson(
              entry.$2,
              'egressAttempts.items[${entry.$1}]',
            ),
          )
          .toList(growable: false),
      nextCursor: optionalString(value, 'nextCursor', 'egressAttempts'),
    );
  }

  @override
  Future<ApprovalRecord> decideApproval({
    required ApprovalRecord approval,
    required ApprovalChoice choice,
  }) async {
    final offered = approval.choices.any(
      (candidate) =>
          candidate.decision == choice.decision &&
          candidate.scope == choice.scope,
    );
    if (approval.state != 'pending' || !offered) {
      throw const ControlContractException(
        'approval decision is no longer available',
      );
    }
    final payload = await _mutation(
      'POST',
      '/api/v1/approvals/${Uri.encodeComponent(approval.id)}/actions/decide',
      expectedRevision: approval.revision,
      body: {
        'decision': choice.decision,
        'scope': choice.scope,
        if (choice.decision == 'deny') 'reasonCode': 'user_denied',
      },
    );
    final resolved = ApprovalRecord.fromJson(payload, 'approvalDecision');
    if (resolved.id != approval.id ||
        resolved.revision <= approval.revision ||
        resolved.decision != choice.decision ||
        resolved.decisionScope != choice.scope) {
      throw const ControlContractException(
        'approval decision response is inconsistent',
      );
    }
    return resolved;
  }

  @override
  Future<ConnectionRuleSet> replaceConnectionRules({
    required ConnectionRuleSet current,
    required List<ConnectionRule> rules,
    required String mode,
  }) async {
    if (!const {'monitor', 'ask_unknown', 'deny_unknown'}.contains(mode)) {
      throw const ControlContractException(
        'connection policy mode is unsupported',
      );
    }
    final payload = await _mutation(
      'PATCH',
      '/api/v1/policies/connections',
      expectedRevision: current.revision,
      body: {
        'rules': rules.map((rule) => rule.toJson()).toList(growable: false),
        'mode': mode,
      },
    );
    final updated = ConnectionRuleSet.fromJson(payload, 'connectionRules');
    if (updated.revision != current.revision + 1) {
      throw const ControlContractException(
        'connection policy revision did not advance',
      );
    }
    return updated;
  }

  @override
  Future<ManualCaptureContext> manualCaptureContext(
    String environmentId,
  ) async {
    if (!_validResourceId(environmentId)) {
      throw const ControlContractException('Environment ID is invalid');
    }
    await _ensureFreshSession();
    final uri = Uri(
      path: '/api/v1/manual-captures/context',
      queryParameters: {'environmentId': environmentId},
    );
    final response = await _send(
      'GET',
      uri.toString(),
      token: _session.readToken,
      expectedStatus: 200,
    );
    _manualStateTag(response, required: false);
    return ManualCaptureContext.fromJson(
      response.payload,
      'manualCaptureContext',
      expectedEnvironmentId: environmentId,
    );
  }

  @override
  Future<ManualCaptureGrantStateTag> createManualCapture({
    required ManualCaptureContext context,
    required String displayName,
    required String clientClass,
    required String lifetime,
    int? expiresInSeconds,
  }) async {
    if (!_validResourceId(context.environmentId) ||
        !_validDisplayLabel(displayName) ||
        !const {'cli', 'desktop_app', 'other'}.contains(clientClass) ||
        !const {'temporary', 'until_revoked'}.contains(lifetime) ||
        !RegExp(
          r'^ctx_[A-Za-z0-9_-]{43}$',
        ).hasMatch(context.confirmationToken) ||
        ((lifetime == 'temporary') != (expiresInSeconds != null)) ||
        (expiresInSeconds != null &&
            (expiresInSeconds < 1 ||
                expiresInSeconds > context.maxTemporarySeconds))) {
      throw const ControlContractException('Manual Capture input is invalid');
    }
    await _ensureFreshSession();
    final response = await _send(
      'POST',
      '/api/v1/manual-captures',
      token: _session.writeToken,
      expectedStatus: 201,
      body: {
        'environmentId': context.environmentId,
        'displayName': displayName,
        'clientClass': clientClass,
        'lifetime': lifetime,
        'expiresInSeconds': ?expiresInSeconds,
        'confirmationToken': context.confirmationToken,
      },
    );
    final stateTag = _manualStateTag(response, required: true)!;
    final grant = ManualCaptureGrant.fromJson(
      response.payload,
      'manualCaptureGrant',
    );
    if (grant.proxyAddress != context.proxyAddress ||
        grant.socksAddress != context.socksAddress ||
        grant.environmentId != context.environmentId ||
        grant.capture.displayName != displayName ||
        grant.capture.clientClass != clientClass ||
        grant.capture.lifetime != lifetime ||
        grant.capture.state != 'active') {
      throw const ControlContractException(
        'created Manual Capture grant is inconsistent',
      );
    }
    return ManualCaptureGrantStateTag(grant: grant, stateTag: stateTag);
  }

  @override
  Future<ManualCaptureGrantStateTag> rotateManualCapture(
    ManualCaptureStateTag current,
  ) async {
    if (!_validResourceId(current.capture.id) ||
        current.capture.state != 'active' ||
        !_validManualStateTag(current.stateTag)) {
      throw const ControlContractException(
        'Manual Capture rotation authority is invalid',
      );
    }
    await _ensureFreshSession();
    final response = await _send(
      'POST',
      '/api/v1/manual-captures/${Uri.encodeComponent(current.capture.id)}/actions/rotate-credential',
      token: _session.writeToken,
      expectedStatus: 200,
      headers: {'if-match': current.stateTag},
    );
    final stateTag = _manualStateTag(response, required: true)!;
    final grant = ManualCaptureGrant.fromJson(
      response.payload,
      'manualCaptureGrant',
      expectedCaptureId: current.capture.id,
    );
    if (stateTag == current.stateTag || grant.capture.state != 'active') {
      throw const ControlContractException(
        'rotated Manual Capture grant is inconsistent',
      );
    }
    return ManualCaptureGrantStateTag(grant: grant, stateTag: stateTag);
  }

  @override
  Future<ManualCaptureStateTag> manualCaptureState(
    String manualCaptureId,
  ) async {
    await _ensureFreshSession();
    final response = await _send(
      'GET',
      '/api/v1/manual-captures/${Uri.encodeComponent(manualCaptureId)}',
      token: _session.readToken,
      expectedStatus: 200,
    );
    final stateTag = _manualStateTag(response, required: true)!;
    return ManualCaptureStateTag.fromJson(response.payload, stateTag);
  }

  @override
  Future<void> revokeManualCapture({
    required String manualCaptureId,
    required String stateTag,
  }) async {
    await _ensureFreshSession();
    if (!_validManualStateTag(stateTag)) {
      throw const ControlContractException(
        'manual capture state tag is invalid',
      );
    }
    final response = await _send(
      'POST',
      '/api/v1/manual-captures/${Uri.encodeComponent(manualCaptureId)}/actions/revoke',
      token: _session.writeToken,
      expectedStatus: 204,
      headers: {'if-match': stateTag},
    );
    if (response.payload != null ||
        response.headers.value('cache-control') != 'no-store' ||
        response.headers.value('etag') != null) {
      throw const ControlContractException(
        'manual capture revoke response is invalid',
      );
    }
  }

  Future<Object?> _read(
    String path, {
    Duration responseTimeout = _requestTimeout,
    int maximumResponseBytes = _maximumResponseBytes,
  }) async {
    await _ensureFreshSession();
    return (await _send(
      'GET',
      path,
      token: _session.readToken,
      expectedStatus: 200,
      responseTimeout: responseTimeout,
      maximumResponseBytes: maximumResponseBytes,
    )).payload;
  }

  Future<Object?> _mutation(
    String method,
    String path, {
    required int expectedRevision,
    Object? body,
    int expectedStatus = 200,
    Duration responseTimeout = _requestTimeout,
  }) async {
    await _ensureFreshSession();
    return (await _send(
      method,
      path,
      token: _session.writeToken,
      expectedStatus: expectedStatus,
      body: body,
      responseTimeout: responseTimeout,
      headers: {
        'if-match': '$expectedRevision',
        'Idempotency-Key': _newCapability(),
      },
    )).payload;
  }

  Future<Object?> _command(
    String method,
    String path, {
    Object? body,
    int expectedStatus = 200,
    Duration responseTimeout = _requestTimeout,
  }) async {
    await _ensureFreshSession();
    return (await _send(
      method,
      path,
      token: _session.writeToken,
      expectedStatus: expectedStatus,
      body: body,
      responseTimeout: responseTimeout,
      headers: {'Idempotency-Key': _newCapability()},
    )).payload;
  }

  Future<void> _inspectSession() async {
    final response = await _send(
      'GET',
      '/api/v1/auth/sessions/current',
      token: _session.readToken,
      expectedStatus: 200,
      skipRenewal: true,
    );
    final value = requireObject(response.payload, 'sessionState');
    if (requireString(value, 'schema', 'sessionState') !=
        'vibermate-app-session-state-v1') {
      throw const ControlContractException(
        'session state schema is unsupported',
      );
    }
    _sessionRevision = requireInteger(
      value,
      'revision',
      'sessionState',
      minimum: 1,
    );
    final expiresAt = requireTimestamp(value, 'expiresAt', 'sessionState');
    _session = DesktopSession(
      baseUrl: _session.baseUrl,
      readToken: _session.readToken,
      writeToken: _session.writeToken,
      instanceId: _session.instanceId,
      expiresAt: expiresAt,
    );
    _renewAt = _renewalTime(DateTime.now().toUtc(), expiresAt);
  }

  Future<void> _ensureFreshSession() async {
    _requireOpen();
    final renewAt = _renewAt;
    if (renewAt == null || DateTime.now().toUtc().isBefore(renewAt)) return;
    if (!_renewable) {
      _notifySessionInvalidated();
      throw const ControlProblem(
        status: 401,
        reasonCode: 'server_admin_session_expired',
        messageKey: 'error.server_admin_session_expired',
      );
    }
    final existing = _renewal;
    if (existing != null) return existing;
    final renewal = _renewSession();
    _renewal = renewal;
    try {
      await renewal;
    } finally {
      if (identical(_renewal, renewal)) _renewal = null;
    }
  }

  Future<void> _renewSession() async {
    final previous = _session;
    final response = await _send(
      'POST',
      '/api/v1/auth/sessions/refresh',
      token: previous.writeToken,
      expectedStatus: 200,
      headers: {
        'if-match': '$_sessionRevision',
        // A committed rotation retires this write token. After a lost reply,
        // only the same key/revision can recover the server's replay response.
        'Idempotency-Key': _renewalKey ??= _newCapability(),
      },
      skipRenewal: true,
    );
    final value = requireObject(response.payload, 'sessionRotation');
    if (requireString(value, 'schema', 'sessionRotation') !=
            'vibermate-app-session-rotation-v1' ||
        requireInteger(value, 'revision', 'sessionRotation', minimum: 2) !=
            _sessionRevision + 1) {
      throw const ControlContractException(
        'session rotation schema is invalid',
      );
    }
    final rotated = DesktopSession(
      baseUrl: previous.baseUrl,
      readToken: requireString(value, 'readToken', 'sessionRotation'),
      writeToken: requireString(value, 'writeToken', 'sessionRotation'),
      instanceId: previous.instanceId,
      expiresAt: requireTimestamp(value, 'expiresAt', 'sessionRotation'),
    );
    if ({
          previous.readToken,
          previous.writeToken,
          rotated.readToken,
          rotated.writeToken,
        }.length !=
        4) {
      throw const ControlContractException(
        'session rotation reused a capability',
      );
    }
    _sessionRevision += 1;
    _session = rotated;
    _renewalKey = null;
    _renewAt = _renewalTime(DateTime.now().toUtc(), rotated.expiresAt);
    _scheduleSessionRenewal();
  }

  void _scheduleSessionRenewal() {
    _sessionRenewalTimer?.cancel();
    if (_closed || !_renewable || _sessionInvalidated) return;
    final renewAt = _renewAt;
    if (renewAt == null) return;
    final delay = renewAt.difference(DateTime.now().toUtc());
    _sessionRenewalTimer = Timer(
      delay.isNegative ? Duration.zero : delay,
      () => unawaited(_renewInBackground()),
    );
  }

  Future<void> _renewInBackground() async {
    try {
      await _ensureFreshSession();
      _scheduleSessionRenewal();
    } on Object {
      if (_closed || _sessionInvalidated) return;
      // Keep renewing even when a hidden workbench stops polling. Transient
      // failures replay the same command; the server still owns expiry/grants.
      _sessionRenewalTimer?.cancel();
      _sessionRenewalTimer = Timer(
        const Duration(seconds: 1),
        () => unawaited(_renewInBackground()),
      );
    }
  }

  Future<_WireResponse> _send(
    String method,
    String path, {
    required String token,
    required int expectedStatus,
    Object? body,
    Map<String, String> headers = const {},
    bool skipRenewal = false,
    bool retryRetiredRead = true,
    Duration responseTimeout = _requestTimeout,
    int maximumResponseBytes = _maximumResponseBytes,
  }) async {
    _requireOpen();
    if (!skipRenewal && path != '/api/v1/auth/sessions/current') {
      // Callers normally refresh before entering _send. This guard prevents a
      // new path from silently bypassing the session lifetime policy.
      final renewAt = _renewAt;
      if (renewAt != null && !DateTime.now().toUtc().isBefore(renewAt)) {
        throw const ControlContractException(
          'request used a session due for renewal',
        );
      }
    }
    final sentSession = _session;
    final isReadCapability = token == sentSession.readToken;
    final destination = _resolve(path);
    final owner = _ControlRequest();
    final request =
        http.AbortableRequest(
            method,
            destination,
            abortTrigger: owner.abort.future,
          )
          ..followRedirects = false
          ..headers['accept'] = 'application/json, application/problem+json'
          ..headers['authorization'] = 'Bearer $token';
    if (!_browserManagedHeaders) {
      request.headers
        ..['origin'] = _origin
        ..['sec-fetch-site'] = 'cross-site'
        ..['sec-fetch-mode'] = 'cors'
        ..['sec-fetch-dest'] = 'empty';
    }
    request.headers.addAll(headers);
    if (body != null) {
      final encoded = utf8.encode(jsonEncode(body));
      if (encoded.length > 1024 * 1024) {
        throw const ControlContractException('control request exceeded 1 MiB');
      }
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = encoded;
    }
    _requests.add(owner);
    final http.StreamedResponse response;
    final Uint8List bytes;
    try {
      (response, bytes) = await owner.receive(
        _client,
        request,
        responseTimeout,
        maximumResponseBytes,
      );
    } finally {
      _requests.remove(owner);
    }
    if (response.statusCode == 401) {
      final retired = !identical(sentSession, _session);
      if (retired &&
          method == 'GET' &&
          isReadCapability &&
          !skipRenewal &&
          retryRetiredRead &&
          sentSession.baseUrl == _session.baseUrl) {
        return _send(
          method,
          path,
          token: _session.readToken,
          expectedStatus: expectedStatus,
          body: body,
          headers: headers,
          retryRetiredRead: false,
          responseTimeout: responseTimeout,
          maximumResponseBytes: maximumResponseBytes,
        );
      }
      if (!retired) _notifySessionInvalidated();
    }
    final payload = bytes.isEmpty ? null : _decodeJson(bytes);
    if (response.statusCode != expectedStatus) {
      throw _problem(response.statusCode, payload);
    }
    if (expectedStatus == 204 && bytes.isNotEmpty) {
      throw const ControlContractException('204 response contained a body');
    }
    return _WireResponse(_WireHeaders(response.headers), payload);
  }

  Uri _resolve(String path) {
    final parsed = Uri.tryParse(path);
    if (parsed == null ||
        parsed.hasScheme ||
        !parsed.path.startsWith('/api/v1/')) {
      throw const ControlContractException('control path escaped /api/v1');
    }
    final destination = _session.baseUrl.resolveUri(parsed);
    if (destination.scheme != _session.baseUrl.scheme ||
        destination.host != _session.baseUrl.host ||
        destination.port != _session.baseUrl.port) {
      throw const ControlContractException(
        'control request escaped bootstrap origin',
      );
    }
    return destination;
  }

  Object? _decodeJson(Uint8List bytes) {
    try {
      return jsonDecode(utf8.decode(bytes, allowMalformed: false));
    } on FormatException {
      throw const ControlContractException(
        'control response was not valid JSON',
      );
    }
  }

  ControlProblem _problem(int status, Object? payload) {
    try {
      return ControlProblem.fromJson(payload, status: status);
    } on ControlContractException {
      return ControlProblem(
        status: status,
        reasonCode: 'invalid_control_response',
        messageKey: 'error.invalid_control_response',
      );
    }
  }

  List<T> _page<T>(
    Object? payload,
    String path,
    T Function(Object? item, String path) decode,
  ) {
    final value = requireObject(payload, path);
    final items = requireList(value['items'], '$path.items');
    return items.indexed
        .map((entry) => decode(entry.$2, '$path.items[${entry.$1}]'))
        .toList(growable: false);
  }

  static void _validatePageRequest(String? cursor, int limit) {
    if (limit < 1 ||
        limit > 200 ||
        (cursor != null &&
            (cursor.isEmpty ||
                cursor.length > 512 ||
                RegExp(r'\s').hasMatch(cursor)))) {
      throw const ControlContractException('page request is invalid');
    }
  }

  static bool _validResourceId(String value) =>
      RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.:-]{0,127}$').hasMatch(value);

  static bool _validConversationId(String value) =>
      RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.:-]{0,511}$').hasMatch(value);

  static bool _validRawEvidenceIdentity(String value) =>
      value.isNotEmpty &&
      utf8.encode(value).length <= 512 &&
      !RegExp(r'[\u0000\r\n\t]').hasMatch(value);

  static bool _validDisplayLabel(String value) =>
      value.isNotEmpty &&
      value.trim() == value &&
      utf8.encode(value).length <= 256 &&
      !RegExp(r'[\u0000-\u001f\u007f]').hasMatch(value);

  static bool _validSecret(String value) =>
      value.isNotEmpty &&
      utf8.encode(value).length <= 64 * 1024 &&
      !value.contains(RegExp(r'[\u0000\r\n]'));

  static bool _validCodexAuthJSON(String value) {
    if (value.isEmpty ||
        utf8.encode(value).length > 32 * 1024 ||
        value.contains('\u0000')) {
      return false;
    }
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map) return false;
      final object = Map<String, Object?>.from(decoded);
      final tokens = object['tokens'];
      if (object['auth_mode'] != 'chatgpt' || tokens is! Map) return false;
      final tokenObject = Map<String, Object?>.from(tokens);
      final accountId = tokenObject['account_id'];
      final apiKey = object['OPENAI_API_KEY'];
      final lastRefreshValue = object['last_refresh'];
      final lastRefresh = lastRefreshValue is String
          ? DateTime.tryParse(lastRefreshValue)
          : null;
      return tokenObject['id_token'] is String &&
          (tokenObject['id_token']! as String).isNotEmpty &&
          tokenObject['access_token'] is String &&
          (tokenObject['access_token']! as String).isNotEmpty &&
          tokenObject['refresh_token'] is String &&
          (tokenObject['refresh_token']! as String).isNotEmpty &&
          (accountId == null || accountId is String) &&
          (apiKey == null || apiKey == '') &&
          lastRefresh != null &&
          lastRefresh.isUtc;
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
  }

  static bool _validManualStateTag(String value) =>
      RegExp(r'^"mc_[A-Za-z0-9_-]{43}"$').hasMatch(value);

  static String? _manualStateTag(
    _WireResponse response, {
    required bool required,
  }) {
    final stateTag = response.headers.value('etag');
    if (response.headers.value('cache-control') != 'no-store' ||
        (required && (stateTag == null || !_validManualStateTag(stateTag))) ||
        (!required && stateTag != null)) {
      throw const ControlContractException(
        'Manual Capture response headers are invalid',
      );
    }
    return stateTag;
  }

  static DateTime _renewalTime(DateTime now, DateTime expiresAt) {
    final lifetime = expiresAt.difference(now);
    final oneFifth = Duration(milliseconds: lifetime.inMilliseconds ~/ 5);
    final lead = oneFifth < const Duration(seconds: 1)
        ? const Duration(seconds: 1)
        : oneFifth > const Duration(minutes: 5)
        ? const Duration(minutes: 5)
        : oneFifth;
    final candidate = expiresAt.subtract(lead);
    return candidate.isBefore(now) ? now : candidate;
  }

  static String _newCapability() {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  void _requireOpen() {
    if (_closed) throw StateError('Control API is closed');
  }

  void _notifySessionInvalidated() {
    if (_sessionInvalidated) return;
    _sessionInvalidated = true;
    _sessionRenewalTimer?.cancel();
    try {
      _onSessionInvalidated?.call();
    } on Object {
      // Session invalidation must preserve the original control failure even
      // when a presentation-layer observer has already been disposed.
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _sessionRenewalTimer?.cancel();
    _renewalKey = null;
    for (final request in _requests.toList()) {
      request.cancel(StateError('Control API is closed'));
    }
    _session = DesktopSession(
      baseUrl: _session.baseUrl,
      readToken: '___________________________________________',
      writeToken: '-------------------------------------------',
      instanceId: _session.instanceId,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
    _client.close();
  }
}

/// A safe local failure: never contains a destination, capability or body.
final class ControlRequestTimeout extends TimeoutException {
  ControlRequestTimeout(Duration duration)
    : super('Control request timed out', duration);
}

/// Owns one attempt, from sending headers through bounded body consumption.
/// Cancellation completes the caller even if a custom client ignores abortion;
/// any response that arrives later is discarded and its stream canceled.
final class _ControlRequest {
  final abort = Completer<void>();
  final _result = Completer<(http.StreamedResponse, Uint8List)>();
  Timer? _deadline;
  StreamSubscription<List<int>>? _body;

  Future<(http.StreamedResponse, Uint8List)> receive(
    http.Client client,
    http.BaseRequest request,
    Duration timeout,
    int maximumBytes,
  ) {
    _deadline = Timer(timeout, () => cancel(ControlRequestTimeout(timeout)));
    unawaited(_receive(client, request, maximumBytes));
    return _result.future;
  }

  Future<void> _receive(
    http.Client client,
    http.BaseRequest request,
    int maximumBytes,
  ) async {
    try {
      final response = await client.send(request);
      if (_result.isCompleted) {
        _discard(response);
        return;
      }
      ControlContractException oversized() => ControlContractException(
        'control response exceeded ${maximumBytes ~/ (1024 * 1024)} MiB',
      );
      final declared = response.contentLength;
      if (declared != null && declared > maximumBytes) {
        _discard(response);
        cancel(oversized());
        return;
      }
      final builder = BytesBuilder(copy: false);
      var length = 0;
      _body = response.stream.listen(
        (chunk) {
          if (_result.isCompleted) return;
          length += chunk.length;
          if (length > maximumBytes) {
            cancel(oversized());
          } else {
            builder.add(chunk);
          }
        },
        onError: (Object error, StackTrace stack) => cancel(error, stack),
        onDone: () {
          if (_result.isCompleted) return;
          _deadline?.cancel();
          _body = null;
          _result.complete((response, builder.takeBytes()));
        },
      );
      // Also handle synchronous streams that fail while listen is being set up.
      if (_result.isCompleted) _cancelBody();
    } catch (error, stack) {
      cancel(error, stack);
    }
  }

  void cancel(Object error, [StackTrace? stack]) {
    if (_result.isCompleted) return;
    _deadline?.cancel();
    _result.completeError(error, stack);
    if (!abort.isCompleted) abort.complete();
    _cancelBody();
  }

  void _cancelBody() {
    final body = _body;
    _body = null;
    if (body != null) _cancelSubscription(body);
  }

  static void _discard(http.StreamedResponse response) {
    _cancelSubscription(response.stream.listen((_) {}, onError: (Object _) {}));
  }

  static void _cancelSubscription(StreamSubscription<List<int>> subscription) {
    // Cleanup failure must not replace the original safe deadline/close error.
    unawaited(subscription.cancel().catchError((Object _) {}));
  }
}

final class _WireResponse {
  const _WireResponse(this.headers, this.payload);

  final _WireHeaders headers;
  final Object? payload;
}

final class _WireHeaders {
  const _WireHeaders(this._values);

  final Map<String, String> _values;

  String? value(String name) => _values[name.toLowerCase()];
}

/// Reads the resolved records out of an approvals page, newest first. A
/// record that cannot be read is skipped: one odd row of history must not
/// hide the rest.
List<ApprovalRecord> decidedApprovalsOf(List<Object?> items) {
  final records = <ApprovalRecord>[];
  for (final (index, item) in items.indexed) {
    try {
      final record = ApprovalRecord.fromJson(item, 'approvals.items[$index]');
      if (record.state != 'pending' && record.resolvedAt != null) {
        records.add(record);
      }
    } on ControlContractException {
      continue;
    }
  }
  records.sort((left, right) => right.resolvedAt!.compareTo(left.resolvedAt!));
  return records;
}
