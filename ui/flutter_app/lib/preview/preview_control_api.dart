import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../core/api/client_protections.dart';
import '../core/api/control_api.dart';
import '../core/api/account_facts_models.dart';
import '../core/api/control_models.dart';
import '../core/api/native_tool_models.dart';
import '../core/api/provider_origin.dart';
import '../core/api/runtime_storage.dart';

final class PreviewControlApi
    implements
        ControlApi,
        CaptureProtectionReader,
        ProtocolPathReader,
        RuntimeStatusReader,
        ScriptActivityReader,
        SupportedClientVersionsSource {
  @override
  Future<List<ProtocolPathCapability>?> protocolPaths() async {
    _requireOpen();
    return const [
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
        clientProtocol: 'anthropic_messages',
        backendProtocol: 'openai_responses',
        translated: true,
        chatgptTarget: 'opt_in',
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
  }

  /// The releases the preview catalogue holds; the Runtime does not report
  /// this list yet.
  @override
  List<String>? supportedClientVersions(String clientAdapterId) =>
      switch (clientAdapterId) {
        'claude-code' => const ['2.1.220'],
        'codex-cli' => const ['0.145.0'],
        _ => null,
      };

  @override
  Future<ProductUpdateMetadata> checkProductUpdate() async =>
      throw const ControlContractException(
        'Product update unavailable in preview',
      );
  @override
  Future<NativeToolOperationPage> nativeToolOperations(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  }) async => NativeToolOperationPage(
    const [],
    cursor.isEmpty ? 'preview-tail' : cursor,
    '0' * 64,
  );
  @override
  Future<NativeToolOperation> nativeToolOperation(
    String captureKey,
    String operationId,
  ) => throw UnsupportedError('No native operation in preview');
  @override
  Future<NativeToolContentPage> nativeToolContent(
    String captureKey,
    String operationId,
    String part, {
    String? cursor,
  }) => throw UnsupportedError('No native content in preview');
  bool _nativeApprovalResolved = false;

  NativeApproval _buildPreviewNativeApproval({String state = 'pending'}) {
    final expiresAt = DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 8))
        .toIso8601String();
    final map = <String, Object?>{
      'id': 'a' * 32,
      'operationId': 'b' * 32,
      'captureKey': 'managed_run:run-2',
      'environment': {'id': 'work', 'revision': 1, 'digest': '1' * 64},
      'revision': state == 'pending' ? 1 : 2,
      'state': state,
      'expiresAt': expiresAt,
      'bindingDigest': '2' * 64,
      'previewState': state == 'pending' ? 'available' : 'unavailable',
      'credentialOwner': 'original_client',
      if (state == 'pending')
        'preview': {
          'truncated': false,
          'intents': [
            {
              'toolName': 'read_file',
              'action': 'tool_call',
              'target': 'https://mcp.workspace.example',
              'truncated': false,
              'arguments': {
                'path': 'internal/toolapproval/authority.go',
                'start_line': 120,
                'end_line': 210,
                'encoding': 'utf-8',
                'include_line_numbers': true,
                'workspace': 'vibermate',
                'reason': 'Inspect approval wait handling before editing',
              },
            },
          ],
        },
    };
    return NativeApproval.fromJson(map, 'managed_run:run-2');
  }

  @override
  Future<NativeApprovalPage> nativeApprovals(
    String captureKey, {
    String cursor = '',
    int limit = 50,
  }) async {
    _requireOpen();
    if (!_seedConfiguration ||
        _nativeApprovalResolved ||
        captureKey != 'managed_run:run-2' ||
        cursor.isNotEmpty) {
      return const NativeApprovalPage([], '');
    }
    return NativeApprovalPage([_buildPreviewNativeApproval()], '');
  }

  @override
  Future<NativeApproval> nativeApproval(
    String captureKey,
    String approvalId,
  ) async {
    _requireOpen();
    if (!_seedConfiguration ||
        captureKey != 'managed_run:run-2' ||
        approvalId != 'a' * 32) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'approval_not_found',
        messageKey: 'error.approval_not_found',
      );
    }
    return _buildPreviewNativeApproval(
      state: _nativeApprovalResolved ? 'allowed' : 'pending',
    );
  }

  @override
  Future<NativeSessionApprovalPage> nativeApprovalsAcrossSessions({
    String cursor = '',
    int limit = 50,
  }) async {
    _requireOpen();
    if (!_seedConfiguration || _nativeApprovalResolved || cursor.isNotEmpty) {
      return const NativeSessionApprovalPage([], '');
    }
    final approval = _buildPreviewNativeApproval();
    final sessionApproval = NativeSessionApproval.fromJson({
      'captureDisplayName': 'Codex',
      'approval': {
        'id': approval.id,
        'operationId': approval.operationId,
        'captureKey': approval.captureKey,
        'environment': {
          'id': approval.environment.id,
          'revision': approval.environment.revision,
          'digest': approval.environment.digest,
        },
        'revision': approval.revision,
        'state': approval.state,
        'expiresAt': approval.expiresAt.toIso8601String(),
        'bindingDigest': approval.bindingDigest,
        'previewState': approval.previewState,
        'credentialOwner': approval.credentialOwner,
        'preview': {
          'truncated': false,
          'intents': [
            {
              'toolName': 'read_file',
              'action': 'tool_call',
              'target': 'https://mcp.workspace.example',
              'truncated': false,
              'arguments': {
                'path': 'internal/toolapproval/authority.go',
                'start_line': 120,
                'end_line': 210,
                'encoding': 'utf-8',
                'include_line_numbers': true,
                'workspace': 'vibermate',
                'reason': 'Inspect approval wait handling before editing',
              },
            },
          ],
        },
      },
    });
    return NativeSessionApprovalPage([sessionApproval], '');
  }

  @override
  Future<NativeApproval> decideNativeApproval(
    String captureKey,
    NativeApproval approval,
    NativeDecision decision,
  ) async {
    _requireOpen();
    if (!_seedConfiguration ||
        _nativeApprovalResolved ||
        captureKey != 'managed_run:run-2' ||
        approval.id != 'a' * 32) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    _nativeApprovalResolved = true;
    return _buildPreviewNativeApproval(
      state: decision == NativeDecision.allowOnce ? 'allowed' : 'denied',
    );
  }

  RuntimeUsageCollection _usageCollection = RuntimeUsageCollection(
    enabled: true,
    retentionDays: 365,
    revision: 1,
    collectingSince: DateTime.utc(2026, 1, 1),
  );

  @override
  Future<RuntimeUsageCollection> setUsageCollection({
    required bool enabled,
    required int retentionDays,
    required int revision,
  }) async {
    _requireOpen();
    if (revision != _usageCollection.revision) {
      throw const ControlContractException('Usage policy changed');
    }
    return _usageCollection = RuntimeUsageCollection(
      enabled: enabled,
      retentionDays: retentionDays,
      revision: revision + 1,
      collectingSince: _usageCollection.collectingSince ?? _now,
    );
  }

  @override
  Future<EnvironmentDryRun> dryRunEnvironment(EnvironmentDryRunInput input) =>
      Future<EnvironmentDryRun>.error(
        UnsupportedError('The design preview does not run routing sets'),
      );

  @override
  Future<AccountResetRedemption> redeemAccountResetCredit(
    ProviderAccount account,
    String creditId,
  ) async => throw const ControlContractException(
    'The preview cannot consume an upstream reset credit',
  );

  @override
  launchEnvironmentSnapshots() async => const [];
  @override
  Future<RuntimeStorageLocation> storageLocation() async =>
      _seedConfiguration ? _seededStorageLocation() : _freshStorageLocation();

  RuntimeStorageLocation _freshStorageLocation() => RuntimeStorageLocation(
    dataDirectory:
        '/Users/mira/Library/Application Support/io.vibermate.desktop',
    databasePath:
        '/Users/mira/Library/Application Support/io.vibermate.desktop/runtime.db',
    collectedAt: _now,
    databaseBytes: 448 << 10,
    walBytes: 32 << 10,
    sharedMemoryBytes: 32 << 10,
    evidenceBytes: 0,
    reusableBytes: 0,
    filesystemAvailableBytes: 24 * 1024 * 1024 * 1024,
    lowSpaceThresholdBytes: 1024 * 1024 * 1024,
    capacityState: 'healthy',
    cleanupPreview: const DeletionReleased(
      exchanges: 0,
      envelopes: 0,
      activities: 0,
      connections: 0,
      attempts: 0,
      approvals: 0,
      assignments: 0,
      captures: 0,
    ),
  );

  RuntimeStorageLocation _seededStorageLocation() => RuntimeStorageLocation(
    dataDirectory:
        '/Users/mira/Library/Application Support/io.vibermate.desktop',
    databasePath:
        '/Users/mira/Library/Application Support/io.vibermate.desktop/runtime.db',
    collectedAt: _now,
    databaseBytes: 192 << 20,
    walBytes: 8 << 20,
    sharedMemoryBytes: 1 << 20,
    evidenceBytes: 128 << 20,
    reusableBytes: _expiredStorageCleaned ? 20 << 20 : 16 << 20,
    // Keep these values above JavaScript's 32-bit bitwise range; Flutter web
    // otherwise wraps `24 << 30` to zero and creates an invalid healthy state.
    filesystemAvailableBytes: 24 * 1024 * 1024 * 1024,
    lowSpaceThresholdBytes: 1024 * 1024 * 1024,
    capacityState: 'healthy',
    cleanupPreview: DeletionReleased(
      exchanges: _expiredStorageCleaned ? 0 : 3,
      envelopes: _expiredStorageCleaned ? 0 : 12,
      activities: 0,
      connections: 0,
      attempts: 0,
      approvals: 0,
      assignments: 0,
      captures: 0,
    ),
  );

  @override
  Future<DeletionReleased> evidenceClearPreview() async => !_seedConfiguration
      ? const DeletionReleased(
          exchanges: 0,
          envelopes: 0,
          activities: 0,
          connections: 0,
          attempts: 0,
          approvals: 0,
          assignments: 0,
          captures: 0,
        )
      : const DeletionReleased(
          exchanges: 744,
          envelopes: 3055,
          activities: 795,
          connections: 148,
          attempts: 761,
          approvals: 12,
          assignments: 20,
          captures: 20,
        );

  @override
  Future<AccountFacts> accountFacts(
    String accountId, {
    bool history = false,
  }) async {
    final account = _accounts.firstWhere((value) => value.id == accountId);
    return AccountFacts.fromJson({
      'accountId': account.id,
      'credentialEpoch': account.credentialEpoch,
      'origin': account.credentialOrigin,
      'adapterId': 'chatgpt-codex',
      'adapterRevision': 1,
      'observedAt': DateTime.now().toUtc().toIso8601String(),
      'state': 'known',
      if (!history) 'planType': 'pro',
      if (!history)
        'rateLimitResets': {'availableCount': 1, 'applicableAvailableCount': 1},
      'limits': history
          ? <Object?>[]
          : [
              {
                'id': 'codex',
                'allowed': true,
                'limitReached': false,
                'primary': {
                  'usedPercent': 25,
                  'windowSeconds': 18000,
                  'resetAfterSeconds': 3600,
                  'resetAt':
                      DateTime.now()
                          .toUtc()
                          .add(const Duration(hours: 1))
                          .millisecondsSinceEpoch ~/
                      1000,
                },
                'secondary': {
                  'usedPercent': 63,
                  'windowSeconds': 604800,
                  'resetAfterSeconds': 259200,
                  'resetAt':
                      DateTime.now()
                          .toUtc()
                          .add(const Duration(days: 3))
                          .millisecondsSinceEpoch ~/
                      1000,
                },
              },
            ],
      if (history)
        'history': {
          'lifetimeTokens': 1200,
          'peakDailyTokens': 300,
          'daily': <Object?>[],
          'partial': false,
        },
    });
  }

  @override
  Future<String> revealRawHeader({
    required String envelopeId,
    required String name,
  }) async {
    throw const ControlContractException(
      'No retained overwrite value in preview evidence',
    );
  }

  PreviewControlApi({
    int dashboardCaptureLimit = 50,
    ControlProblem? upstreamModelFailure,
    bool seedCaptures = true,
    bool seedRuntimeUsers = true,
    bool seedConfiguration = true,
    bool retainConversationBodies = true,
    String productBuild = 'preview',
  }) : _dashboardCaptureLimit = dashboardCaptureLimit,
       _upstreamModelFailure = upstreamModelFailure,
       _retainConversationBodies = retainConversationBodies,
       _seedConfiguration = seedConfiguration,
       _productBuild = productBuild {
    if (dashboardCaptureLimit < 1 || dashboardCaptureLimit > 199) {
      throw ArgumentError.value(dashboardCaptureLimit, 'dashboardCaptureLimit');
    }
    if (!seedRuntimeUsers) _runtimeUsers.clear();
    // The seeded routing sets reach their accounts and services through
    // firstWhere, so they are built before an unseeded install drops those.
    _environments = seedConfiguration
        ? _initialEnvironments()
        : [_systemEnvironment()];
    if (!seedConfiguration) {
      _accounts.clear();
      _endpoints.removeWhere(
        (endpoint) => !_builtInEndpointIds.contains(endpoint.id),
      );
      // The shipped default: no rules, and nothing waits for a decision.
      _rules = const ConnectionRuleSet(revision: 1, rules: [], mode: 'monitor');
    }
    for (final environment in _environments) {
      _environmentHistory[_environmentRevisionKey(
            environment.id,
            environment.revision,
          )] =
          environment;
      if (!environment.systemOwned) {
        _environmentDraftCounters[environment.id] = environment.revision;
      }
    }
    if (seedCaptures) _seedSessions();
  }

  /// A fresh install: no sessions, accounts, extra services or routing sets,
  /// no rules, approvals or usage, an untrusted root certificate, and (through
  /// [previewFreshTerminalCommand]) a Terminal command that is not set up.
  ///
  /// [stage] fixes one point of the first run, so each state of the setup
  /// guide can be rendered and tested. [arrive] plays a short timeline instead:
  /// the first request arriving, or a launch that stops before its agent starts.
  factory PreviewControlApi.freshInstall({
    PreviewFreshStage stage = PreviewFreshStage.start,
    PreviewFreshArrival? arrive,
    PreviewFreshClient client = PreviewFreshClient.known,
    String productBuild = 'preview',
  }) {
    final api = PreviewControlApi(
      seedCaptures: false,
      seedRuntimeUsers: false,
      seedConfiguration: false,
      productBuild: productBuild,
    );
    api._freshClient = client;
    api._stageFreshInstall(stage);
    if (arrive != null) api._playFreshArrival(arrive);
    return api;
  }

  void _seedSessions() {
    for (var index = 0; index < 8; index += 1) {
      final id = 'run-${index + 1}';
      final capture = CaptureRecord(
        key: 'managed_run:$id',
        id: id,
        kind: 'managed_run',
        displayName: index.isEven ? 'Claude Code' : 'Codex',
        state: index < 7 ? 'attached' : 'finished',
        observation: 'observed',
        createdAt: _now.subtract(Duration(hours: index + 1)),
        updatedAt: _now.subtract(Duration(minutes: index * 3 + 1)),
        activityAt: _now.subtract(Duration(minutes: index * 3 + 1)),
        managedRun: ManagedRunSummary(
          executableLabel: index.isEven ? 'claude' : 'codex',
          cwd: index < 4
              ? '/Users/mira/Code/vibermate'
              : '/Users/mira/Code/agent-lab-${index - 3}',
          canonicalExecutablePath: index.isEven
              ? '/usr/local/bin/claude'
              : '/usr/local/bin/codex',
          recognition: 'verified',
          clientAdapter: CaptureClientAdapter(
            id: index.isEven ? 'claude-code' : 'codex-cli',
            revision: 1,
            version: index.isEven ? '2.1.220' : '0.145.0',
            catalogRevision: 1,
            source: 'prelaunch_digest_catalog',
            installShape: index.isEven
                ? 'native_single_binary'
                : 'npm_wrapper_native_child',
            launchRecipe: index.isEven
                ? 'node_env_proxy'
                : 'codex_responses_http',
          ),
          expiresAt: _now.add(const Duration(hours: 1)),
          localUserLabel: 'mira',
          homeDirectory: '/Users/mira',
          operatingSystem: 'darwin',
          operatingSystemVersion: '26.0',
          architecture: 'arm64',
          timeZone: 'Asia/Singapore',
          machineId: _previewMachineId,
          machineRegistrationRevision: 1,
          workspaceId: index < 4 ? _previewWorkspaceId : _identity(9 + index),
          workspaceLabel: index < 4 ? 'vibermate' : 'agent-lab-${index - 3}',
          workspaceEvidence: 'local_launcher',
          workspaceDerivationRevision: 1,
          processId: 7300 + index,
          firstObservedAt: _now.subtract(Duration(minutes: index * 3 + 2)),
        ),
      );
      _captures[capture.key] = capture;
      final assignedEnvironment = _environments.firstWhere(
        (value) => value.id == (index < 5 ? 'work' : 'research'),
      );
      _assignments[capture.key] = CaptureAssignment(
        captureKey: capture.key,
        captureId: capture.id,
        captureKind: capture.kind,
        environmentId: assignedEnvironment.id,
        environmentRevision: assignedEnvironment.revision,
        environmentDigest: assignedEnvironment.digest,
        launchEnvironmentRevision: assignedEnvironment.revision,
        launchEnvironmentDigest: assignedEnvironment.digest,
        revision: 1,
        source: 'launch',
        updatedAt: capture.createdAt,
      );
    }
    // Official builds newer than the preview catalogue: Claude Code on a
    // routing set that sends it Upstream, and Codex on the built-in set that
    // keeps every request's original destination.
    _seedRecognizedRun(id: 'run-9', codex: false, environmentId: 'work');
    _seedRecognizedRun(
      id: 'run-10',
      codex: true,
      environmentId: 'system_transparent',
    );
    const manualId = 'manual-figma';
    final manual = CaptureRecord(
      key: 'manual_capture:$manualId',
      id: manualId,
      kind: 'manual_capture',
      displayName: 'Figma Desktop',
      state: 'active',
      observation: 'observed',
      createdAt: _now.subtract(const Duration(hours: 6)),
      updatedAt: _now.subtract(const Duration(minutes: 2)),
      manualCapture: ManualCaptureSummary(
        clientClass: 'desktop_app',
        lifetime: 'until_revoked',
        credentialRevision: 2,
        lastObservedAt: _now.subtract(const Duration(minutes: 2)),
      ),
    );
    _captures[manual.key] = manual;
    final manualEnvironment = _environments.firstWhere(
      (value) => value.id == 'work',
    );
    _assignments[manual.key] = CaptureAssignment(
      captureKey: manual.key,
      captureId: manual.id,
      captureKind: manual.kind,
      environmentId: 'work',
      environmentRevision: manualEnvironment.revision,
      environmentDigest: manualEnvironment.digest,
      launchEnvironmentRevision: manualEnvironment.revision,
      launchEnvironmentDigest: manualEnvironment.digest,
      revision: 1,
      source: 'manual_create',
      updatedAt: _now.subtract(const Duration(hours: 1)),
    );
    _manualRecords[manualId] = ManualCaptureRecord(
      id: manualId,
      displayName: manual.displayName,
      clientClass: manual.manualCapture!.clientClass,
      lifetime: manual.manualCapture!.lifetime,
      state: manual.state,
      observation: manual.observation,
      createdAt: manual.createdAt,
      updatedAt: manual.updatedAt,
      expiresAt: null,
      lastObservedAt: manual.manualCapture!.lastObservedAt,
    );
    _manualVersions[manualId] = manual.manualCapture!.credentialRevision;
  }

  /// A running session of an official build that is not in the preview
  /// catalogue: recognized by its publisher's signature, so it has no adapter
  /// and no version, as the Runtime reports it.
  void _seedRecognizedRun({
    required String id,
    required bool codex,
    required String environmentId,
  }) {
    final index = _captures.length;
    final activityAt = _now.subtract(Duration(minutes: 3 * index + 1));
    final capture = CaptureRecord(
      key: 'managed_run:$id',
      id: id,
      kind: 'managed_run',
      displayName: codex ? 'Codex' : 'Claude Code',
      state: 'attached',
      observation: 'observed',
      createdAt: _now.subtract(Duration(hours: index + 1)),
      updatedAt: activityAt,
      activityAt: activityAt,
      managedRun: ManagedRunSummary(
        executableLabel: codex ? 'codex' : 'claude',
        cwd: '/Users/mira/Code/vibermate',
        canonicalExecutablePath: codex
            ? '/opt/homebrew/bin/codex'
            : '/Users/mira/.local/bin/claude',
        recognition: 'recognized',
        clientAdapter: null,
        expiresAt: _now.add(const Duration(hours: 1)),
        localUserLabel: 'mira',
        homeDirectory: '/Users/mira',
        operatingSystem: 'darwin',
        operatingSystemVersion: '26.0',
        architecture: 'arm64',
        timeZone: 'Asia/Singapore',
        machineId: _previewMachineId,
        machineRegistrationRevision: 1,
        workspaceId: _previewWorkspaceId,
        workspaceLabel: 'vibermate',
        workspaceEvidence: 'local_launcher',
        workspaceDerivationRevision: 1,
        processId: 7300 + index,
        firstObservedAt: activityAt.subtract(const Duration(minutes: 1)),
      ),
    );
    _captures[capture.key] = capture;
    final environment = _environments.firstWhere(
      (value) => value.id == environmentId,
    );
    _assignments[capture.key] = CaptureAssignment(
      captureKey: capture.key,
      captureId: capture.id,
      captureKind: capture.kind,
      environmentId: environment.id,
      environmentRevision: environment.revision,
      environmentDigest: environment.digest,
      launchEnvironmentRevision: environment.revision,
      launchEnvironmentDigest: environment.digest,
      revision: 1,
      source: 'launch',
      updatedAt: capture.createdAt,
    );
  }

  /// Answers like the Runtime's client-protections route, from the session's
  /// release tier and the routing set it launched with and uses now.
  @override
  Future<CaptureClientProtections?> captureClientProtections(
    String captureKey,
  ) async {
    _requireOpen();
    final capture = _captures[captureKey];
    if (capture == null) return null;
    final managed = capture.managedRun;
    final adapter = managed?.clientAdapter;
    final (client, basis) = switch (managed?.recognition) {
      'verified' when adapter != null => (
        adapter.id,
        ClientProtectionBasis.exactRelease,
      ),
      'recognized' => (
        switch (managed!.executableLabel) {
          'claude' => 'claude-code',
          'codex' => 'codex-cli',
          _ => null,
        },
        ClientProtectionBasis.recognizedClient,
      ),
      _ => (null, null),
    };
    final assignment = _assignments[captureKey];
    if (client == null || basis == null || assignment == null) {
      return CaptureClientProtections(
        captureKey: captureKey,
        client: client,
        protections: const [],
      );
    }
    EnvironmentRecord? revision(int number) =>
        _environmentHistory[_environmentRevisionKey(
          assignment.environmentId,
          number,
        )] ??
        _environments
            .where(
              (value) =>
                  value.id == assignment.environmentId &&
                  value.revision == number,
            )
            .firstOrNull;
    bool upstream(EnvironmentRecord? environment, String protocol) =>
        environment?.clientEndpoints.any(
          (endpoint) => endpoint.protocolPlans.any(
            (plan) =>
                plan.clientProtocol == protocol &&
                plan.destination.isUpstream &&
                (plan.destination.upstream?.routes.isNotEmpty ?? false),
          ),
        ) ??
        false;
    final launch = revision(assignment.launchEnvironmentRevision);
    final current = revision(assignment.environmentRevision);
    CaptureClientProtection row(
      ClientProtectionId id,
      ClientProtectionBasis basis,
      ClientProtectionApplier appliedBy, {
      ClientProtectionReason? withheld,
      bool active = true,
    }) => CaptureClientProtection(
      id: id,
      basis: basis,
      state: withheld != null
          ? ClientProtectionState.off
          : active
          ? ClientProtectionState.on
          : ClientProtectionState.inactive,
      reason:
          withheld ??
          (active ? null : ClientProtectionReason.originalDestination),
      appliedBy: appliedBy,
    );
    final protections = switch (client) {
      'claude-code' => [
        row(
          ClientProtectionId.coreOwnedStreamingFallback,
          basis,
          ClientProtectionApplier.launcher,
          // An exact release sets it wherever the launch protects an
          // endpoint; a recognized one only toward an Upstream route.
          active: basis == ClientProtectionBasis.exactRelease
              ? launch?.clientEndpoints.isNotEmpty ?? false
              : upstream(launch, 'anthropic_messages'),
        ),
        row(
          ClientProtectionId.structuredWorkspaceTools,
          basis,
          ClientProtectionApplier.runtime,
          withheld: managed!.workspaceEvidence == 'local_launcher'
              ? null
              : ClientProtectionReason.remoteWorkspace,
          active: upstream(current, 'anthropic_messages'),
        ),
      ],
      'codex-cli' => [
        row(
          ClientProtectionId.responsesDataKeepalive,
          basis,
          ClientProtectionApplier.runtime,
          active: upstream(current, 'openai_responses'),
        ),
        row(
          ClientProtectionId.responsesWebSocketHttpFallback,
          ClientProtectionBasis.operationCatalog,
          ClientProtectionApplier.runtime,
        ),
      ],
      _ => const <CaptureClientProtection>[],
    };
    return CaptureClientProtections(
      captureKey: captureKey,
      client: client,
      protections: protections,
    );
  }

  static const _builtInEndpointIds = {
    'target.anthropic.official',
    'target.openai.official',
    'target.codex.official',
  };

  /// Sets up the fresh install at [stage]. Every stage after [start] has the
  /// Terminal command ready; that half lives in the Terminal command service.
  void _stageFreshInstall(PreviewFreshStage stage) {
    switch (stage) {
      case PreviewFreshStage.start || PreviewFreshStage.command:
        break;
      case PreviewFreshStage.trusted:
        setRootTrustForPreview(installed: true);
      case PreviewFreshStage.waiting:
        addFreshRun(codex: false, phase: PreviewFreshRunPhase.waiting);
      case PreviewFreshStage.failed:
        addFreshRun(codex: true, phase: PreviewFreshRunPhase.neverStarted);
      case PreviewFreshStage.observed:
        // The guide is on screen first; the first request then arrives on the
        // next read, as it would a few seconds after the agent started.
        final id = addFreshRun(
          codex: false,
          phase: PreviewFreshRunPhase.waiting,
        );
        _observeOnDashboardRead = (id: id, read: _dashboardReads + 2);
    }
  }

  void _playFreshArrival(PreviewFreshArrival arrive) {
    switch (arrive) {
      case PreviewFreshArrival.firstRequest:
        _arrivalTimers.add(
          Timer(const Duration(seconds: 8), () {
            if (_closed) return;
            final id = addFreshRun(
              codex: false,
              phase: PreviewFreshRunPhase.waiting,
            );
            _arrivalTimers.add(
              Timer(const Duration(seconds: 8), () {
                if (!_closed) observeFreshRun(id);
              }),
            );
          }),
        );
      case PreviewFreshArrival.failedLaunch:
        _arrivalTimers.add(
          Timer(const Duration(seconds: 8), () {
            if (!_closed) {
              addFreshRun(
                codex: true,
                phase: PreviewFreshRunPhase.neverStarted,
              );
            }
          }),
        );
    }
  }

  PreviewFreshClient _freshClient = PreviewFreshClient.known;
  final List<Timer> _arrivalTimers = [];
  int _dashboardReads = 0;
  ({String id, int read})? _observeOnDashboardRead;
  int _freshRuns = 0;

  /// The number of requests each preview session holds; seeded sessions keep
  /// their fixed counts.
  final Map<String, int> _exchangeCounts = {};

  int _exchangeCount(CaptureRecord capture) =>
      _exchangeCounts[capture.id] ?? (capture.id == 'run-1' ? 224 : 24);

  /// Adds one `vibermate run` launch, at [phase] of its first minute, and
  /// returns its id. It runs Claude Code or Codex unless [program] names
  /// another one, on the built-in routing set unless [environmentId] names
  /// another.
  String addFreshRun({
    required bool codex,
    required PreviewFreshRunPhase phase,
    String? recognition,
    String? version,
    String? program,
    String environmentId = 'system_transparent',
  }) {
    _requireOpen();
    // A launch that started picks up the dataset's client build: a known
    // release, an official build not yet listed, or one that was not checked.
    if (recognition == null) {
      final started = phase != PreviewFreshRunPhase.neverStarted;
      switch (started ? _freshClient : PreviewFreshClient.known) {
        case PreviewFreshClient.known:
          recognition = 'verified';
        case PreviewFreshClient.recognized:
          recognition = 'recognized';
        case PreviewFreshClient.unverified:
          recognition = 'unverified';
      }
    }
    _freshRuns += 1;
    final id = 'run-fresh-$_freshRuns';
    final started = phase != PreviewFreshRunPhase.neverStarted;
    final observed = phase == PreviewFreshRunPhase.observed;
    // Each later launch starts a little later, as runs do.
    final createdAt = _now.subtract(
      Duration(minutes: 2) - Duration(seconds: 10 * _freshRuns),
    );
    final observedAt = _now.subtract(const Duration(minutes: 1));
    final capture = CaptureRecord(
      key: 'managed_run:$id',
      id: id,
      kind: 'managed_run',
      displayName: program ?? (codex ? 'Codex' : 'Claude Code'),
      state: started ? 'attached' : 'finished',
      observation: observed ? 'observed' : 'waiting_for_traffic',
      createdAt: createdAt,
      updatedAt: observed ? observedAt : createdAt,
      activityAt: observed ? observedAt : createdAt,
      managedRun: ManagedRunSummary(
        executableLabel: program ?? (codex ? 'codex' : 'claude'),
        cwd: '/Users/mira/Code/my-project',
        canonicalExecutablePath: codex
            ? '/opt/homebrew/bin/codex'
            : '/Users/mira/.local/bin/claude',
        recognition: recognition,
        // Like the Runtime, only a verified release has an adapter, and
        // with it a version; a signed or unchecked build has neither.
        clientAdapter: recognition != 'verified'
            ? null
            : CaptureClientAdapter(
                id: codex ? 'codex-cli' : 'claude-code',
                revision: 1,
                version: version ?? (codex ? '0.145.0' : '2.1.220'),
                catalogRevision: 1,
                source: 'prelaunch_digest_catalog',
                installShape: codex
                    ? 'npm_wrapper_native_child'
                    : 'native_single_binary',
                launchRecipe: codex ? 'codex_responses_http' : 'node_env_proxy',
              ),
        expiresAt: _now.add(const Duration(hours: 1)),
        localUserLabel: 'mira',
        homeDirectory: '/Users/mira',
        operatingSystem: 'darwin',
        operatingSystemVersion: '26.0',
        architecture: 'arm64',
        timeZone: 'Asia/Singapore',
        machineId: _previewMachineId,
        machineRegistrationRevision: 1,
        workspaceId: _identity(40),
        workspaceLabel: 'my-project',
        workspaceEvidence: 'local_launcher',
        workspaceDerivationRevision: 1,
        processId: started ? 8100 + _freshRuns : null,
        firstObservedAt: observed ? observedAt : null,
      ),
    );
    _captures[capture.key] = capture;
    _exchangeCounts[id] = observed ? 1 : 0;
    final environment = _environments.firstWhere(
      (value) => value.id == environmentId,
    );
    _assignments[capture.key] = CaptureAssignment(
      captureKey: capture.key,
      captureId: capture.id,
      captureKind: capture.kind,
      environmentId: environment.id,
      environmentRevision: environment.revision,
      environmentDigest: environment.digest,
      launchEnvironmentRevision: environment.revision,
      launchEnvironmentDigest: environment.digest,
      revision: 1,
      source: 'launch',
      updatedAt: capture.createdAt,
    );
    return id;
  }

  /// The first request of a waiting fresh run arrives.
  void observeFreshRun(String id) {
    _requireOpen();
    final capture = _captures['managed_run:$id'];
    final managed = capture?.managedRun;
    if (capture == null || managed == null || !capture.running) {
      throw StateError('no running preview run $id');
    }
    final observedAt = _now.subtract(const Duration(minutes: 1));
    _captures[capture.key] = CaptureRecord(
      key: capture.key,
      id: capture.id,
      kind: capture.kind,
      displayName: capture.displayName,
      state: capture.state,
      observation: 'observed',
      createdAt: capture.createdAt,
      updatedAt: observedAt,
      activityAt: observedAt,
      managedRun: ManagedRunSummary(
        executableLabel: managed.executableLabel,
        cwd: managed.cwd,
        canonicalExecutablePath: managed.canonicalExecutablePath,
        recognition: managed.recognition,
        clientAdapter: managed.clientAdapter,
        expiresAt: managed.expiresAt,
        localUserLabel: managed.localUserLabel,
        homeDirectory: managed.homeDirectory,
        operatingSystem: managed.operatingSystem,
        operatingSystemVersion: managed.operatingSystemVersion,
        architecture: managed.architecture,
        timeZone: managed.timeZone,
        machineId: managed.machineId,
        machineRegistrationRevision: managed.machineRegistrationRevision,
        workspaceId: managed.workspaceId,
        workspaceLabel: managed.workspaceLabel,
        workspaceEvidence: managed.workspaceEvidence,
        workspaceDerivationRevision: managed.workspaceDerivationRevision,
        processId: managed.processId,
        firstObservedAt: observedAt,
      ),
    );
    _exchangeCounts[id] = 1;
  }

  final bool _seedConfiguration;
  final String _productBuild;

  final int _dashboardCaptureLimit;
  final bool _retainConversationBodies;
  final ControlProblem? _upstreamModelFailure;
  bool _expiredStorageCleaned = false;

  static final _now = DateTime.utc(2026, 8, 10, 9, 42);
  static String _identity(int byte) =>
      base64Url.encode(List<int>.filled(32, byte)).replaceAll('=', '');
  static final _previewMachineId = _identity(7);
  static final _previewWorkspaceId = _identity(8);
  static final _contextToken = 'ctx_${List.filled(43, 'C').join()}';
  static const _previewDigest =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  static final _previewRootDER = Uint8List.fromList(
    utf8.encode('ViberMate deterministic Preview Root certificate'),
  );
  static final _previewRootFingerprint = crypto.sha256
      .convert(_previewRootDER)
      .toString();

  final Map<String, CaptureRecord> _captures = {};
  final Map<String, CaptureAssignment> _assignments = {};
  final Map<String, ManualCaptureRecord> _manualRecords = {};
  final Map<String, int> _manualVersions = {};
  final List<CodeLibraryCollection> _codeLibraryCollections = [];
  final Map<String, List<CodeLibraryTransformRevision>> _codeLibraryRevisions =
      {};
  final Set<String> _archivedTransformIds = {};
  final Map<String, List<CodeLibraryAccountSelectorRevision>>
  _accountSelectorRevisions = {};
  final Set<String> _archivedAccountSelectorIds = {};
  final Map<String, List<EgressProfileRevision>> _egressProfileRevisions = {
    EgressProfileRevision.direct.id: [EgressProfileRevision.direct],
  };
  final Set<String> _archivedEgressProfileIds = {};
  ApprovalRecord _approval = _pendingApproval;
  ConnectionRuleSet _rules = const ConnectionRuleSet(
    revision: 3,
    rules: [
      ConnectionRule(
        id: 'allow-anthropic',
        priority: 10,
        decision: 'allow',
        match: 'exact_host_port',
        host: 'api.anthropic.com',
        port: 443,
      ),
      ConnectionRule(
        id: 'review-source-control',
        priority: 20,
        decision: 'ask',
        match: 'exact_host',
        host: 'github.com',
        port: null,
      ),
      ConnectionRule(
        id: 'remembered.telemetry443preview01',
        priority: 100,
        decision: 'deny',
        match: 'exact_host_port',
        host: 'telemetry.example.net',
        port: 443,
      ),
    ],
    mode: 'ask_unknown',
  );
  final RuntimeServerAccess _serverAccess = const RuntimeServerAccess(
    transport: 'http',
    authentication: 'runtime_user_password',
    sessionPolicy: 'reusable_until_logout_disable_or_expiry',
    targets: ['192.168.1.44:9666'],
  );
  RootCAStatus _rootCAStatus = RootCAStatus(
    rootRevision: 1,
    fingerprint: _previewRootFingerprint,
    algorithm: 'ecdsa-p256',
    notBefore: DateTime.utc(2026, 8, 10),
    notAfter: DateTime.utc(2036, 8, 7),
    rootValid: true,
    certificatePresent: 'absent',
    trustDecision: 'untrusted',
    evidenceRevision: 'macos-fixture-v1',
    observedAt: _now,
    available: true,
    reason: null,
  );
  final List<RuntimeUser> _runtimeUsers = [
    RuntimeUser(
      id: 'user.preview.alice',
      username: 'alice',
      state: 'active',
      role: 'owner',
      createdAt: DateTime.utc(2026, 8, 24, 9),
      updatedAt: DateTime.utc(2026, 8, 24, 9),
    ),
  ];
  bool _closed = false;
  OfflineHoldSnapshot _offline = OfflineHoldSnapshot(
    state: 'online',
    revision: 1,
    since: _now.subtract(const Duration(hours: 19)),
    activeActions: 0,
    enteringActions: 0,
    activeEgress: 0,
    queuedRequests: 0,
    heldBytes: 0,
    safeToDisconnect: false,
    activeByKind: const {},
    queuedByKind: const {},
    lastProbeReason: null,
  );

  static final ApprovalRecord _pendingApproval = ApprovalRecord(
    id: 'approval-network-github',
    revision: 2,
    kind: 'network_ask',
    state: 'pending',
    risk: 'medium',
    titleKey: 'approval.networkAsk.title',
    summaryKey: 'approval.networkAsk.summary',
    aggregateKey: 'network:github.com:443',
    exchangeId: null,
    environmentId: null,
    environmentRevision: null,
    environmentDigest: null,
    routeId: null,
    routeRevision: null,
    target: const ApprovalTarget(host: 'github.com', port: 443),
    subjectRefs: const ['github.com:443'],
    subjectLabels: const ['github.com'],
    sourceLabels: const ['Claude Code', 'Codex'],
    sessionKeys: const ['managed_run:run-1', 'managed_run:run-2'],
    requestCount: 3,
    waiterCount: 2,
    choices: const [
      ApprovalChoice(
        decision: 'allow-once',
        scope: 'request',
        labelKey: 'approval.networkAsk.choice.allowOnce',
      ),
      ApprovalChoice(
        decision: 'allow-once',
        scope: 'host_port',
        labelKey: 'approval.networkAsk.choice.allowHostPort',
      ),
      ApprovalChoice(
        decision: 'deny',
        scope: 'request',
        labelKey: 'approval.networkAsk.choice.denyOnce',
      ),
      ApprovalChoice(
        decision: 'deny',
        scope: 'host_port',
        labelKey: 'approval.networkAsk.choice.denyHostPort',
      ),
    ],
    createdAt: _now.subtract(const Duration(minutes: 2)),
    expiresAt: _now.add(const Duration(minutes: 8)),
    resolvedAt: null,
    decision: null,
    decisionScope: null,
    terminalReason: null,
  );

  static final List<ConnectionRecord> _connectionEvidence = List.generate(
    27,
    (index) => ConnectionRecord(
      sequence: 180 - index,
      connectionId: 'connection-${index + 1}',
      sourceLabel: index.isEven ? 'Claude Code' : 'Codex',
      sourceConfidence: 'verified',
      environmentId: index < 12 ? 'work' : 'research',
      environmentName: index < 12 ? 'Work' : 'Research',
      requestedHost: index == 7
          ? 'github.com'
          : switch (index % 4) {
              0 => 'api.anthropic.com',
              1 => 'api.openai.com',
              2 => 'github.com',
              _ => 'tokyo.orbitrelay.example',
            },
      observedSni: index == 7 || index % 4 == 2 ? 'github.com' : null,
      routeHost: null,
      ip: '203.0.113.${index + 10}',
      port: 443,
      decision: index == 7 ? 'ask' : 'allow',
      ruleId: index == 7 || index % 4 == 2
          ? 'review-source-control'
          : index % 4 == 0
          ? 'allow-anthropic'
          : 'mode.monitor',
      egressScope: 'network',
      egressSource: 'network_rule',
      decryption: index % 5 == 0 ? 'blind' : 'mitm',
      phase: index == 7
          ? 'asked'
          : index < 3
          ? 'connected'
          : 'closed',
      bytesUp: index == 7 ? 0 : 640 + index * 71,
      bytesDown: index == 7 ? 0 : 2048 + index * 139,
      // Connections 1..18 stay within the last hour so today's egress attempts
      // and session requests that reference them remain consistent; 19..27 are
      // unreferenced earlier-day connections (over 24 h back in every time zone)
      // showing how older log rows carry their date.
      startedAt: index < 18
          ? _now.subtract(Duration(minutes: index * 3 + 1))
          : _now.subtract(Duration(hours: 26, minutes: (index - 18) * 7 + 1)),
      endedAt: index < 3 || index == 7
          ? null
          : index < 18
          ? _now.subtract(Duration(minutes: index * 3))
          : _now.subtract(Duration(hours: 26, minutes: (index - 18) * 7)),
      outcome: index < 3 || index == 7 ? null : 'completed',
      errorClass: null,
    ),
  );

  static final List<EgressAttemptRecord> _egressEvidence = List.generate(
    22,
    (index) => EgressAttemptRecord(
      sequence: index + 1,
      id: 'egress-${index + 1}',
      connectionId: 'connection-${index % 18 + 1}',
      purpose: index % 6 == 0 ? 'route_operation' : 'provider_attempt',
      payloadClass: index % 6 == 0 ? 'control' : 'client_semantic',
      parentKind: 'upstream_attempt',
      parentId: 'attempt-${index + 1}',
      exchangeId: 'exchange-${index + 1}',
      caller: 'core',
      callerId: null,
      targetOrigin: index.isEven
          ? 'https://api.anthropic.com'
          : 'https://api.openai.com',
      authority: 'environment',
      policyId: index < 12 ? 'egress.work' : 'egress.research',
      policyRevision: 1,
      ruleId: null,
      proxyId: null,
      reusedTransport: index % 3 != 0,
      startedAt: _now.subtract(Duration(minutes: index * 2 + 1)),
      terminal: true,
      outcome: index == 9 ? 'failed' : 'completed',
      errorClass: index == 9 ? 'provider_timeout' : null,
      bytesOut: 320 + index * 53,
      bytesIn: index == 9 ? 0 : 1040 + index * 97,
      completedAt: _now.subtract(Duration(minutes: index * 2)),
    ),
  );

  final List<UpstreamEndpoint> _endpoints = [
    UpstreamEndpoint(
      id: 'target.anthropic.official',
      displayName: 'Anthropic API',
      origin: Uri.parse('https://api.anthropic.com'),
      realmId: 'anthropic.official',
      backendProtocols: const ['anthropic_messages'],
      capabilities: const ['messages', 'streaming', 'tool_calls'],
      accountKinds: const ['anthropic_api_key', 'bearer_token'],
      state: 'active',
      revision: 1,
    ),
    UpstreamEndpoint(
      id: 'target.openai.official',
      displayName: 'OpenAI API',
      origin: Uri.parse('https://api.openai.com'),
      realmId: 'openai.platform',
      backendProtocols: const ['openai_responses', 'openai_chat'],
      capabilities: const ['messages', 'streaming', 'tool_calls'],
      accountKinds: const ['bearer_token'],
      state: 'active',
      revision: 1,
    ),
    UpstreamEndpoint(
      id: 'target.codex.official',
      displayName: 'ChatGPT',
      origin: Uri.parse('https://chatgpt.com'),
      realmId: 'openai.chatgpt',
      backendProtocols: const ['openai_responses'],
      capabilities: const ['messages', 'streaming', 'tool_calls'],
      accountKinds: const ['codex_oauth', 'bearer_token'],
      state: 'active',
      revision: 1,
    ),
    UpstreamEndpoint(
      id: 'target.orbit.relay',
      displayName: 'Orbit Relay · Tokyo',
      origin: Uri.parse('https://tokyo.orbitrelay.example'),
      realmId: 'relay.orbit.tokyo',
      backendProtocols: const ['anthropic_messages', 'openai_responses'],
      capabilities: const ['messages', 'streaming', 'tool_calls'],
      accountKinds: const ['anthropic_api_key', 'bearer_token'],
      state: 'active',
      revision: 4,
    ),
  ];

  final List<ProviderAccount> _accounts = [
    ProviderAccount(
      id: 'anthropic-work',
      displayName: 'Anthropic · Work',
      credentialOrigin: 'https://api.anthropic.com',
      linkedEndpointIds: const ['target.anthropic.official'],
      kind: 'anthropic_api_key',
      realmId: 'anthropic.official',
      state: 'active',
      revision: 2,
      credentialState: 'ready',
      credentialEpoch: 3,
      setHeaderNames: const [],
      deleteHeaderNames: const [],
    ),
    ProviderAccount(
      id: 'anthropic-lab',
      displayName: 'Anthropic · Lab',
      credentialOrigin: 'https://api.anthropic.com',
      linkedEndpointIds: const ['target.anthropic.official'],
      kind: 'anthropic_api_key',
      realmId: 'anthropic.official',
      state: 'active',
      revision: 1,
      credentialState: 'ready',
      credentialEpoch: 1,
      setHeaderNames: const [],
      deleteHeaderNames: const [],
    ),
    ProviderAccount(
      id: 'openai-work',
      displayName: 'OpenAI · Work',
      credentialOrigin: 'https://api.openai.com',
      linkedEndpointIds: const ['target.openai.official'],
      kind: 'bearer_token',
      realmId: 'openai.platform',
      state: 'active',
      revision: 1,
      credentialState: 'ready',
      credentialEpoch: 2,
      setHeaderNames: const [],
      deleteHeaderNames: const [],
    ),
    ProviderAccount(
      id: 'orbit-team',
      displayName: 'Orbit · Team Pool',
      credentialOrigin: 'https://tokyo.orbitrelay.example',
      linkedEndpointIds: const ['target.orbit.relay'],
      kind: 'anthropic_api_key',
      realmId: 'relay.orbit.tokyo',
      state: 'active',
      revision: 3,
      credentialState: 'ready',
      credentialEpoch: 5,
      setHeaderNames: const ['X-Team'],
      deleteHeaderNames: const ['X-Legacy'],
    ),
    ProviderAccount(
      id: 'codex-pro',
      displayName: 'ChatGPT · Pro',
      credentialOrigin: 'https://chatgpt.com',
      linkedEndpointIds: const ['target.codex.official'],
      kind: 'codex_oauth',
      realmId: 'openai.chatgpt',
      state: 'active',
      revision: 2,
      credentialState: 'ready',
      credentialEpoch: 4,
      automaticRefresh: true,
      supportsAutomaticRefresh: true,
      supportsTranslatedClients: true,
      setHeaderNames: const [],
      deleteHeaderNames: const [],
      codexOAuth: _previewCodexOAuth(
        jsonEncode({
          'auth_mode': 'chatgpt',
          'tokens': {'account_id': 'workspace-preview'},
          'last_refresh': '2026-08-10T08:00:00Z',
        }),
      ),
    ),
  ];

  late final List<EnvironmentRecord> _environments;
  final Map<String, EnvironmentRecord> _environmentHistory = {};
  final Map<String, EnvironmentDraft> _environmentDrafts = {};
  final Map<String, int> _environmentDraftCounters = {};

  static EnvironmentRecord _systemEnvironment() => _environment(
    id: 'system_transparent',
    name: 'System Transparent',
    revision: 1,
    digestCharacter: '1',
    systemOwned: true,
    endpoints: [
      _originalClientEndpoint(
        id: 'system-anthropic',
        origin: 'https://api.anthropic.com',
        protocol: 'anthropic_messages',
      ),
      _originalClientEndpoint(
        id: 'system-openai',
        origin: 'https://api.openai.com',
        protocol: 'openai_responses',
      ),
      _originalClientEndpoint(
        id: 'system-chatgpt',
        origin: 'https://chatgpt.com',
        protocol: 'openai_responses',
      ),
    ],
  );

  List<EnvironmentRecord> _initialEnvironments() => [
    _systemEnvironment(),
    _environment(
      id: 'work',
      name: 'Work',
      revision: 7,
      digestCharacter: '2',
      endpoints: [
        _clientEndpoint(
          id: 'claude-client',
          origin: 'https://api.anthropic.com',
          protocol: 'anthropic_messages',
          routes: [
            _route(
              id: 'anthropic-direct',
              endpointId: 'target.anthropic.official',
              protocol: 'anthropic_messages',
              accountIds: const ['anthropic-work', 'anthropic-lab'],
            ),
            _route(
              id: 'orbit-fallback',
              endpointId: 'target.orbit.relay',
              protocol: 'anthropic_messages',
              accountIds: const ['orbit-team'],
            ),
          ],
          defaultRouteId: 'anthropic-direct',
        ),
        _clientEndpoint(
          id: 'codex-client',
          origin: 'https://api.openai.com',
          protocol: 'openai_responses',
          routes: [
            _route(
              id: 'openai-direct',
              endpointId: 'target.openai.official',
              protocol: 'openai_responses',
              accountIds: const ['openai-work'],
            ),
          ],
          defaultRouteId: 'openai-direct',
        ),
      ],
    ),
    _environment(
      id: 'research',
      name: 'Research',
      revision: 3,
      digestCharacter: '3',
      endpoints: [
        _clientEndpoint(
          id: 'research-claude',
          origin: 'https://api.anthropic.com',
          protocol: 'anthropic_messages',
          routes: [
            _route(
              id: 'research-orbit',
              endpointId: 'target.orbit.relay',
              protocol: 'anthropic_messages',
              accountIds: const ['orbit-team'],
            ),
          ],
          defaultRouteId: 'research-orbit',
        ),
      ],
    ),
  ];

  static String _environmentRevisionKey(String environmentId, int revision) =>
      '$environmentId@$revision';

  static EnvironmentRecord _environment({
    required String id,
    required String name,
    required int revision,
    required String digestCharacter,
    required List<EnvironmentClientEndpoint> endpoints,
    bool systemOwned = false,
  }) => EnvironmentRecord(
    id: id,
    name: name,
    state: 'active',
    revision: revision,
    digest: List.filled(64, digestCharacter).join(),
    systemOwned: systemOwned,
    clientEndpoints: endpoints,
    pluginBindings: const [],
    budgetPolicy: const EnvironmentBudgetPolicy(id: '', revision: 0),
    contentRecording: const EnvironmentContentRecordingPolicy(
      mode: 'full',
      retentionDays: 30,
    ),
    launchEnvironment: const EnvironmentLaunchPolicy.empty(),
    policySet: const EnvironmentPolicySet(toolMode: 'observe'),
  );

  static EnvironmentClientEndpoint _clientEndpoint({
    required String id,
    required String origin,
    required String protocol,
    required List<EnvironmentRoute> routes,
    required String defaultRouteId,
  }) => EnvironmentClientEndpoint(
    id: id,
    revision: 1,
    clientOrigin: Uri.parse(origin),
    protocolPlans: [
      EnvironmentProtocolPlan(
        id: '$id-plan',
        revision: 1,
        clientProtocol: protocol,
        clientAdapterPolicy: EnvironmentClientAdapterPolicy(
          id: '$id-adapter',
          revision: 1,
        ),
        destination: EnvironmentDestination.upstream(
          EnvironmentUpstreamPlan(
            defaultRouteId: defaultRouteId,
            routeSet: EnvironmentRouteSet(
              id: '$id-routes',
              revision: 1,
              candidateRouteIds: routes
                  .map((route) => route.id)
                  .toList(growable: false),
            ),
            routes: routes,
          ),
        ),
        egressProfile: EgressProfileRevision.direct,
        transforms: const [],
        pluginBindings: const [],
      ),
    ],
  );

  static EnvironmentClientEndpoint _originalClientEndpoint({
    required String id,
    required String origin,
    required String protocol,
  }) => EnvironmentClientEndpoint(
    id: id,
    revision: 1,
    clientOrigin: Uri.parse(origin),
    protocolPlans: [
      EnvironmentProtocolPlan(
        id: '$id-plan',
        revision: 1,
        clientProtocol: protocol,
        clientAdapterPolicy: EnvironmentClientAdapterPolicy(
          id: '$id-adapter',
          revision: 1,
        ),
        destination: const EnvironmentDestination.original(),
        egressProfile: EgressProfileRevision.direct,
        transforms: const [],
        pluginBindings: const [],
      ),
    ],
  );

  EnvironmentRoute _route({
    required String id,
    required String endpointId,
    required String protocol,
    required List<String> accountIds,
  }) {
    final endpoint = _endpoints.firstWhere(
      (candidate) => candidate.id == endpointId,
    );
    final account = _accounts.firstWhere(
      (candidate) => candidate.id == accountIds.first,
    );
    return EnvironmentRoute(
      id: id,
      revision: 1,
      providerTarget: EnvironmentProviderTarget(
        id: endpoint.id,
        revision: endpoint.revision,
        origin: endpoint.origin,
        realmId: endpoint.realmId,
        capabilities: endpoint.capabilities,
      ),
      backendProtocol: protocol,
      accountPolicy: RouteAccountPolicy(
        revision: 1,
        mode: 'fixed',
        fixedAccountId: account.id,
        selector: null,
        accounts: [
          RouteAccountReference(
            id: account.id,
            revision: account.revision,
            displayName: account.displayName,
          ),
        ],
      ),
      modelPolicy: const EnvironmentModelPolicy(
        revision: 1,
        mode: 'passthrough',
        mappings: [],
      ),
      wireProfileRef: 'follow-client',
      pluginBindings: const [],
    );
  }

  @override
  Future<RuntimeStatus> loadRuntimeStatus() async {
    _requireOpen();
    return RuntimeStatus(
      // A fresh Mac has no SOCKS5 listener and no VLESS support set up.
      networkAccess: _seedConfiguration
          ? null
          : const HostNetworkAccess(socksAddress: null, vlessAvailable: false),
      ready: true,
      productBuild: _productBuild,
      state: 'initialized',
      host: 'desktop',
      schemaRevision: 3,
      storage: 'healthy',
      environmentProjection: 'healthy',
      unavailableEnvironments: null,
      offlineHold: _offline,
      instanceId: 'preview-instance',
      startedAt: _now.subtract(const Duration(hours: 19)),
      stoppedAt: null,
      stopReasonCode: null,
    );
  }

  @override
  Future<DashboardData> loadDashboard() async {
    _requireOpen();
    _dashboardReads += 1;
    if (_observeOnDashboardRead case final pending?
        when _dashboardReads >= pending.read) {
      _observeOnDashboardRead = null;
      observeFreshRun(pending.id);
    }
    final capturePage = await captures(limit: _dashboardCaptureLimit);
    return DashboardData(
      status: await loadRuntimeStatus(),
      captures: capturePage.items,
      captureNextCursor: capturePage.nextCursor,
      environments: List.unmodifiable(_environments),
      endpoints: List.unmodifiable(_endpoints),
      accounts: List.unmodifiable(_accounts),
    );
  }

  @override
  Future<RootCAStatus> rootCA() async {
    _requireOpen();
    return _rootCAStatus;
  }

  @override
  Future<RootCAMaterial> rootCAMaterial(RootCAStatus current) async {
    _requireOpen();
    _validateRootCARevision(current);
    return RootCAMaterial.fromJson({
      'rootRevision': _rootCAStatus.rootRevision,
      'fingerprint': _rootCAStatus.fingerprint,
      'certificateDerBase64': base64Encode(_previewRootDER),
    }, 'rootCAMaterial');
  }

  /// Keeps [environmentId]'s request content for [retentionDays], in place,
  /// so what the app says about that set can be checked against a value
  /// other than the shipped default.
  void setRetentionForPreview(
    String environmentId, {
    required int retentionDays,
  }) {
    _requireOpen();
    final index = _environments.indexWhere(
      (environment) => environment.id == environmentId,
    );
    if (index < 0) throw StateError('no preview routing set $environmentId');
    final environment = _environments[index];
    _environments[index] = environment.copyWith(
      contentRecording: EnvironmentContentRecordingPolicy(
        mode: environment.contentRecording.mode,
        retentionDays: retentionDays,
      ),
    );
  }

  void setRootTrustForPreview({required bool installed}) {
    _requireOpen();
    _rootCAStatus = _rootCAStatus.copyWith(
      certificatePresent: installed ? 'present' : 'absent',
      trustDecision: installed ? 'trusted' : 'untrusted',
      clearReason: true,
    );
  }

  @override
  Future<RootCAActionResult> replaceRootCA(RootCAStatus current) async {
    _requireOpen();
    _validateRootCARevision(current);
    if (_captures.values.any((capture) => capture.running)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'root_reset_active_captures',
        messageKey: 'error.root_reset_active_captures',
      );
    }
    if (_rootCAStatus.certificatePresent != 'absent' ||
        _rootCAStatus.trustDecision != 'untrusted') {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'root_reset_requires_removal',
        messageKey: 'error.root_reset_requires_removal',
      );
    }
    _rootCAStatus = _rootCAStatus.copyWith(
      certificatePresent: 'absent',
      trustDecision: 'untrusted',
      clearReason: true,
    );
    return RootCAActionResult(
      status: _rootCAStatus,
      resultStatus: 'applied',
      reason: 'applied',
      completed: false,
      restartRequired: true,
    );
  }

  void _validateRootCARevision(RootCAStatus current) {
    if (current.rootRevision != _rootCAStatus.rootRevision ||
        current.fingerprint != _rootCAStatus.fingerprint) {
      throw const ControlContractException('root CA revision is stale');
    }
  }

  @override
  Future<CapturePage> captures({String? cursor, int limit = 50}) async {
    _requireOpen();
    if (limit < 1 || limit > 199) {
      throw const ControlContractException('Capture page limit is invalid');
    }
    var offset = 0;
    if (cursor != null) {
      final match = RegExp(
        r'^preview-captures-([1-9][0-9]*)$',
      ).firstMatch(cursor);
      if (match == null) {
        throw const ControlContractException('Capture cursor is invalid');
      }
      offset = int.parse(match.group(1)!);
    }
    final values = _captures.values.toList(growable: false)
      ..sort((left, right) {
        if (left.running != right.running) return left.running ? -1 : 1;
        final activity = right.activityAt.compareTo(left.activityAt);
        if (activity != 0) return activity;
        final leftKind = left.kind == 'managed_run' ? 0 : 1;
        final rightKind = right.kind == 'managed_run' ? 0 : 1;
        if (leftKind != rightKind) return leftKind.compareTo(rightKind);
        return left.id.compareTo(right.id);
      });
    if (offset > values.length) {
      throw const ControlContractException('Capture cursor is stale');
    }
    final requestedEnd = offset + limit;
    final end = requestedEnd < values.length ? requestedEnd : values.length;
    // Like the Runtime, each listed capture says which routing set it is on
    // and carries compact outcome counts for the session list.
    CaptureRecord withAnnotations(CaptureRecord capture) {
      final assignment = _assignments[capture.key];
      final activities = _previewActivitiesFor(capture);
      CaptureActivitySummary? summary;
      if (activities.isNotEmpty) {
        var changed = 0;
        var blocked = 0;
        var failed = 0;
        for (final record in activities) {
          final isBlocked =
              record.reasonCode == 'message_transform_blocked' ||
              record.scripts.any((script) => script.blocked);
          if (isBlocked) {
            blocked += 1;
          } else if (record.status == 'failed') {
            failed += 1;
          }
          if (record.scripts.any((script) => script.changedMessage)) {
            changed += 1;
          }
        }
        summary = CaptureActivitySummary(
          requests: activities.length,
          changed: changed,
          blocked: blocked,
          failed: failed,
        );
      }
      if (assignment == null && summary == null) return capture;
      return CaptureRecord(
        key: capture.key,
        id: capture.id,
        kind: capture.kind,
        displayName: capture.displayName,
        state: capture.state,
        observation: capture.observation,
        createdAt: capture.createdAt,
        updatedAt: capture.updatedAt,
        activityAt: capture.activityAt,
        managedRun: capture.managedRun,
        manualCapture: capture.manualCapture,
        transport: capture.transport,
        environment: assignment == null
            ? null
            : CaptureEnvironmentRef(
                id: assignment.environmentId,
                revision: assignment.environmentRevision,
              ),
        summary: summary,
      );
    }

    return CapturePage(
      items: List.unmodifiable(
        values.sublist(offset, end).map(withAnnotations),
      ),
      nextCursor: end < values.length ? 'preview-captures-$end' : null,
    );
  }

  @override
  Future<OfflineHoldSnapshot> enterOfflineHold(
    OfflineHoldSnapshot current,
  ) async {
    _requireOpen();
    if (current.revision != _offline.revision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    if (!_offline.canEnter) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_transition',
        messageKey: 'error.invalid_transition',
      );
    }
    _offline = OfflineHoldSnapshot(
      state: 'held',
      revision: current.revision + 2,
      since: _now,
      activeActions: 0,
      enteringActions: 0,
      activeEgress: 0,
      queuedRequests: 0,
      heldBytes: 0,
      safeToDisconnect: true,
      activeByKind: const {},
      queuedByKind: const {},
      lastProbeReason: null,
    );
    return _offline;
  }

  @override
  Future<OfflineHoldSnapshot> resumeOfflineHold(
    OfflineHoldSnapshot current,
  ) async {
    _requireOpen();
    if (current.revision != _offline.revision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    if (!_offline.canResume) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_transition',
        messageKey: 'error.invalid_transition',
      );
    }
    _offline = OfflineHoldSnapshot(
      state: 'online',
      revision: current.revision + 3,
      since: _now,
      activeActions: 0,
      enteringActions: 0,
      activeEgress: 0,
      queuedRequests: 0,
      heldBytes: 0,
      safeToDisconnect: false,
      activeByKind: const {},
      queuedByKind: const {},
      lastProbeReason: null,
    );
    return _offline;
  }

  @override
  Future<EnvironmentRecord> environmentRevision(
    String environmentId,
    int revision,
  ) async {
    _requireOpen();
    final environment =
        _environmentHistory[_environmentRevisionKey(environmentId, revision)];
    if (environment == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'environment_revision_not_found',
        messageKey: 'error.environment_revision_not_found',
      );
    }
    return environment;
  }

  @override
  Future<EnvironmentDraft> environmentDraft(String environmentId) async {
    _requireOpen();
    final draft = _environmentDrafts[environmentId];
    if (draft == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'environment_draft_not_found',
        messageKey: 'error.environment_draft_not_found',
      );
    }
    return draft;
  }

  @override
  Future<EnvironmentDraft> saveEnvironmentDraft({
    required String environmentId,
    required int expectedBaseRevision,
    required EnvironmentDraftInput input,
  }) async {
    _requireOpen();
    input.validateFor(environmentId, expectedBaseRevision);
    final currentIndex = _environments.indexWhere(
      (environment) => environment.id == environmentId,
    );
    final current = currentIndex < 0 ? null : _environments[currentIndex];
    if (current?.systemOwned == true) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'environment_system_owned',
        messageKey: 'error.environment_system_owned',
      );
    }
    final existingDraft = _environmentDrafts[environmentId];
    if ((current?.revision ?? 0) != expectedBaseRevision ||
        (existingDraft?.draftRevision ?? 0) != input.expectedDraftRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final allocatedDraftRevision =
        (_environmentDraftCounters[environmentId] ?? 0) + 1;
    _environmentDraftCounters[environmentId] = allocatedDraftRevision;
    final draftRevision = allocatedDraftRevision;
    final digest = _environmentDigest(
      '$environmentId:$expectedBaseRevision:$draftRevision:${input.toJson()}',
    );
    final candidate = EnvironmentRecord(
      id: environmentId,
      name: input.name,
      state: input.state,
      revision: expectedBaseRevision + 1,
      digest: digest,
      systemOwned: false,
      clientEndpoints: input.clientEndpoints,
      pluginBindings: input.pluginBindings,
      budgetPolicy: input.budgetPolicy,
      contentRecording: input.contentRecording,
      launchEnvironment: input.launchEnvironment,
      policySet: input.policySet,
      clientToolAccess: input.clientToolAccessEnabled
          ? _previewClientToolAccess(current, environmentId, draftRevision)
          : null,
    );
    final draft = EnvironmentDraft(
      environmentId: environmentId,
      baseRevision: expectedBaseRevision,
      draftRevision: draftRevision,
      candidateDigest: digest,
      candidate: candidate,
    );
    _environmentDrafts[environmentId] = draft;
    return draft;
  }

  // Demo-only shape: this API has no native transport, login, or execution
  // authority. Production preparation lives in the Go runtime's builder.
  EnvironmentClientToolAccess _previewClientToolAccess(
    EnvironmentRecord? published,
    String environmentId,
    int draftRevision,
  ) => EnvironmentClientToolAccess(
    enabled: true,
    route:
        published?.clientToolAccess?.route ??
        EnvironmentClientToolRoute(
          id: 'preview.tools.${_environmentDigest(environmentId).substring(0, 16)}.$draftRevision',
          revision: 1,
          targetOrigin: Uri.parse('https://chatgpt.com'),
          path: '/backend-api/ps/mcp',
          credentialOwner: 'original_client',
          egressProfile: EgressProfileRevision.direct,
          contract: 'codex_legacy_2025_06_18',
        ),
  );

  @override
  Future<EnvironmentImpact> previewEnvironmentDraft(
    String environmentId,
    int draftRevision,
  ) async {
    _requireOpen();
    return _environmentImpact(environmentId, draftRevision);
  }

  @override
  Future<MessageTransformTestResult> testMessageTransform({
    required String wireProtocol,
    required TrafficTransformPolicy policy,
    MessageTransformTestSample? sample,
  }) async {
    _requireOpen();
    throw const ControlProblem(
      status: 501,
      reasonCode: 'message_transform_test_unavailable',
      messageKey: 'error.message_transform_test_unavailable',
    );
  }

  @override
  Future<AccountSelectorTestResult> testAccountSelector({
    required AccountSelectorPolicy policy,
    required AccountSelectorTestSample sample,
  }) async {
    _requireOpen();
    throw const ControlProblem(
      status: 501,
      reasonCode: 'account_selector_test_unavailable',
      messageKey: 'error.account_selector_test_unavailable',
    );
  }

  @override
  Future<CodeLibraryCatalog> codeLibrary() async {
    _requireOpen();
    return CodeLibraryCatalog(
      collections: List.unmodifiable(_codeLibraryCollections),
      transforms: List.unmodifiable(
        _codeLibraryRevisions.entries
            .where(
              (entry) =>
                  !_archivedTransformIds.contains(entry.key) &&
                  entry.value.isNotEmpty,
            )
            .map((entry) => entry.value.last),
      ),
      accountSelectors: List.unmodifiable(
        _accountSelectorRevisions.entries
            .where(
              (entry) =>
                  !_archivedAccountSelectorIds.contains(entry.key) &&
                  entry.value.isNotEmpty,
            )
            .map((entry) => entry.value.last),
      ),
    );
  }

  @override
  Future<CodeLibraryCollection> createCodeLibraryCollection({
    required String id,
    required String displayName,
  }) async {
    _requireOpen();
    final collection = CodeLibraryCollection.fromJson({
      'id': id,
      'displayName': displayName,
    }, 'codeLibraryCollection');
    if (_codeLibraryCollections.any((item) => item.id == collection.id)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'code_library_conflict',
        messageKey: 'error.code_library_conflict',
      );
    }
    _codeLibraryCollections.add(collection);
    return collection;
  }

  @override
  Future<CodeLibraryTransformRevision> publishCodeLibraryTransform({
    required String id,
    required int expectedRevision,
    required String collectionId,
    required String displayName,
    required TrafficTransformPolicy policy,
  }) async {
    _requireOpen();
    final revisions =
        _codeLibraryRevisions[id] ?? const <CodeLibraryTransformRevision>[];
    final currentRevision = revisions.lastOrNull?.revision ?? 0;
    if (currentRevision != expectedRevision ||
        !_codeLibraryCollections.any((item) => item.id == collectionId)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'code_library_conflict',
        messageKey: 'error.code_library_conflict',
      );
    }
    final revision = CodeLibraryTransformRevision.fromJson({
      'id': id,
      'revision': currentRevision + 1,
      'collectionId': collectionId,
      'displayName': displayName,
      'policy': policy.toJson(),
      'publishedAt': _now
          .add(Duration(seconds: currentRevision + 1))
          .toIso8601String(),
    }, 'codeLibraryTransform');
    _codeLibraryRevisions[id] = [...revisions, revision];
    return revision;
  }

  @override
  Future<CodeLibraryTransformRevision> codeLibraryTransformRevision(
    String id,
    int revision,
  ) async {
    _requireOpen();
    final match = _codeLibraryRevisions[id]
        ?.where((item) => item.revision == revision)
        .firstOrNull;
    if (match == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'code_library_not_found',
        messageKey: 'error.code_library_not_found',
      );
    }
    return match;
  }

  @override
  Future<DeletionOutcome> deleteCodeLibraryTransform({
    required String id,
    required int expectedRevision,
  }) async {
    _requireOpen();
    final revisions = _codeLibraryRevisions[id];
    if (revisions == null ||
        revisions.isEmpty ||
        _archivedTransformIds.contains(id)) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'code_library_not_found',
        messageKey: 'error.code_library_not_found',
      );
    }
    if (revisions.last.revision != expectedRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'code_library_conflict',
        messageKey: 'error.code_library_conflict',
      );
    }
    final holders = <DeletionHolder>[];
    for (final env in _environments) {
      for (final endpoint in env.clientEndpoints) {
        for (final plan in endpoint.protocolPlans) {
          if (plan.transforms.any((t) => t.id == id)) {
            holders.add(
              DeletionHolder(
                kind: 'environment_route',
                id: '${env.id}/${plan.id}',
                label: env.name,
                detail: plan.id,
              ),
            );
          }
        }
      }
    }
    if (holders.isNotEmpty) {
      return DeletionOutcome(
        deleted: false,
        holderCount: holders.length,
        holders: holders,
        released: null,
      );
    }
    _archivedTransformIds.add(id);
    return const DeletionOutcome(
      deleted: true,
      holderCount: 0,
      holders: [],
      released: null,
    );
  }

  @override
  Future<DeletionOutcome> deleteCodeLibraryAccountSelector({
    required String id,
    required int expectedRevision,
  }) async {
    _requireOpen();
    final revisions = _accountSelectorRevisions[id];
    if (revisions == null ||
        revisions.isEmpty ||
        _archivedAccountSelectorIds.contains(id)) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'code_library_not_found',
        messageKey: 'error.code_library_not_found',
      );
    }
    if (revisions.last.revision != expectedRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'code_library_conflict',
        messageKey: 'error.code_library_conflict',
      );
    }
    final holders = <DeletionHolder>[];
    for (final env in _environments) {
      for (final route in env.routes) {
        if (route.accountPolicy.selector?.id == id) {
          holders.add(
            DeletionHolder(
              kind: 'environment_route',
              id: '${env.id}/${route.id}',
              label: env.name,
              detail: route.id,
            ),
          );
        }
      }
    }
    if (holders.isNotEmpty) {
      return DeletionOutcome(
        deleted: false,
        holderCount: holders.length,
        holders: holders,
        released: null,
      );
    }
    _archivedAccountSelectorIds.add(id);
    return const DeletionOutcome(
      deleted: true,
      holderCount: 0,
      holders: [],
      released: null,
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
    _requireOpen();
    final revisions =
        _accountSelectorRevisions[id] ??
        const <CodeLibraryAccountSelectorRevision>[];
    final currentRevision = revisions.lastOrNull?.revision ?? 0;
    if (currentRevision != expectedRevision ||
        !_codeLibraryCollections.any((item) => item.id == collectionId)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'code_library_conflict',
        messageKey: 'error.code_library_conflict',
      );
    }
    final revision = CodeLibraryAccountSelectorRevision.fromJson({
      'id': id,
      'revision': currentRevision + 1,
      'collectionId': collectionId,
      'displayName': displayName,
      'policy': policy.toJson(),
      'publishedAt': _now
          .add(Duration(seconds: currentRevision + 1))
          .toIso8601String(),
    }, 'codeLibraryAccountSelector');
    _accountSelectorRevisions[id] = [...revisions, revision];
    return revision;
  }

  @override
  Future<CodeLibraryAccountSelectorRevision> codeLibraryAccountSelectorRevision(
    String id,
    int revision,
  ) async {
    _requireOpen();
    final match = _accountSelectorRevisions[id]
        ?.where((item) => item.revision == revision)
        .firstOrNull;
    if (match == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'code_library_not_found',
        messageKey: 'error.code_library_not_found',
      );
    }
    return match;
  }

  @override
  Future<EgressProfileCatalog> egressProfiles() async {
    _requireOpen();
    return EgressProfileCatalog(
      items: List.unmodifiable(
        _egressProfileRevisions.entries
            .where(
              (entry) =>
                  entry.value.isNotEmpty &&
                  !_archivedEgressProfileIds.contains(entry.key),
            )
            .map((entry) => entry.value.last),
      ),
    );
  }

  int _egressDefaultRevision = 1;
  EgressProfileRevision? _egressDefaultProfile;

  @override
  Future<EgressDefaultSetting> egressDefault() async {
    _requireOpen();
    return EgressDefaultSetting.fromJson({
      'revision': _egressDefaultRevision,
      'profile': _egressDefaultProfile?.toJson(),
      'effective': {
        'profile': (_egressDefaultProfile ?? EgressProfileRevision.direct)
            .toJson(),
        'source': _egressDefaultProfile == null ? 'builtin' : 'global',
        'defaultRevision': _egressDefaultRevision,
      },
    });
  }

  @override
  Future<EgressDefaultSetting> setEgressDefault(
    EgressDefaultSetting current,
    EgressProfileRevision? profile,
  ) async {
    _requireOpen();
    if (current.revision != _egressDefaultRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'egress_profile_conflict',
        messageKey: 'error.egress_profile_conflict',
      );
    }
    final selected = profile == null
        ? null
        : await egressProfileRevision(profile.id, profile.revision);
    if (_egressDefaultProfile != selected) {
      _egressDefaultProfile = selected;
      _egressDefaultRevision++;
    }
    return egressDefault();
  }

  @override
  Future<EgressProfileRevision> publishEgressProfile({
    required String id,
    required int expectedRevision,
    required String displayName,
    required TrafficEgressPolicy policy,
  }) async {
    _requireOpen();
    final revisions =
        _egressProfileRevisions[id] ?? const <EgressProfileRevision>[];
    final currentRevision = _archivedEgressProfileIds.contains(id)
        ? 0
        : (revisions.lastOrNull?.revision ?? 0);
    if (id == EgressProfileRevision.direct.id ||
        (expectedRevision == 0 && revisions.isNotEmpty) ||
        currentRevision != expectedRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'egress_profile_conflict',
        messageKey: 'error.egress_profile_conflict',
      );
    }
    final revision = EgressProfileRevision.fromJson({
      'id': id,
      'revision': currentRevision + 1,
      'displayName': displayName,
      'policy': policy.toJson(),
      'publishedAt': _now
          .add(Duration(seconds: currentRevision + 1))
          .toIso8601String(),
    }, 'egressProfile');
    _egressProfileRevisions[id] = [...revisions, revision];
    return revision;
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
    _requireOpen();
    throw UnsupportedError('Private node import is unavailable in preview');
  }

  @override
  Future<VlessProfileDescription> vlessProfileDescription(
    String id,
    int revision,
  ) async {
    _requireOpen();
    throw UnsupportedError('Private node settings are unavailable in preview');
  }

  @override
  Future<DeletionOutcome> deleteEgressProfile({
    required String id,
    required int expectedRevision,
  }) async {
    _requireOpen();
    if (id == EgressProfileRevision.direct.id) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_request',
        messageKey: 'error.invalid_request',
      );
    }
    final revisions = _egressProfileRevisions[id];
    if (revisions == null ||
        revisions.isEmpty ||
        _archivedEgressProfileIds.contains(id)) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'egress_profile_not_found',
        messageKey: 'error.egress_profile_not_found',
      );
    }
    if (revisions.last.revision != expectedRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'egress_profile_conflict',
        messageKey: 'error.egress_profile_conflict',
      );
    }
    final holders = <DeletionHolder>[];
    if (_egressDefaultProfile?.id == id) {
      holders.add(
        const DeletionHolder(
          kind: 'default_exit',
          id: 'egress-default',
          label: 'Default exit',
          detail: '',
        ),
      );
    }
    for (final env in _environments) {
      for (final endpoint in env.clientEndpoints) {
        for (final plan in endpoint.protocolPlans) {
          if (plan.egressProfile is EgressProfileRevision &&
              (plan.egressProfile as EgressProfileRevision).id == id) {
            holders.add(
              DeletionHolder(
                kind: 'environment_route',
                id: '${env.id}/${plan.id}',
                label: env.name,
                detail: endpoint.clientOrigin.host,
              ),
            );
          }
        }
      }
      if (env.clientToolAccess?.route case final route?) {
        if (route.egressProfile is EgressProfileRevision &&
            (route.egressProfile as EgressProfileRevision).id == id) {
          holders.add(
            DeletionHolder(
              kind: 'environment_route',
              id: '${env.id}/${route.id}',
              label: env.name,
              detail: route.targetOrigin.host,
            ),
          );
        }
      }
    }
    for (final account in _accounts) {
      if (account.egressProfile?.id == id) {
        holders.add(
          DeletionHolder(
            kind: 'provider_account',
            id: account.id,
            label: account.displayName,
            detail: '',
          ),
        );
      }
    }
    if (holders.isNotEmpty) {
      return DeletionOutcome(
        deleted: false,
        holderCount: holders.length,
        holders: holders,
        released: null,
      );
    }
    _archivedEgressProfileIds.add(id);
    return const DeletionOutcome(
      deleted: true,
      holderCount: 0,
      holders: [],
      released: null,
    );
  }

  @override
  Future<EgressTestOutcome> testEgressProfile({
    String? egressId,
    int? revision,
    TrafficEgressPolicy? policy,
    VlessTestInput? vless,
  }) async {
    _requireOpen();
    if (vless != null) {
      return const EgressTestOutcome(ok: true, latencyMs: 142);
    }
    final targetPolicy =
        policy ??
        (egressId != null
            ? (_egressProfileRevisions[egressId]?.lastOrNull?.policy)
            : null);
    if (targetPolicy == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'egress_profile_not_found',
        messageKey: 'error.egress_profile_not_found',
      );
    }
    if (targetPolicy.proxy.kind == 'socks5' &&
        (targetPolicy.proxy.endpoint?.endsWith(':9999') ?? false)) {
      return EgressTestOutcome(
        ok: false,
        errorClass: 'connection_failed',
        proxyEndpoint: targetPolicy.proxy.endpoint,
      );
    }
    return EgressTestOutcome(
      ok: true,
      latencyMs: targetPolicy.proxy.kind == 'direct' ? 38 : 118,
    );
  }

  @override
  Future<EgressProfileRevision> egressProfileRevision(
    String id,
    int revision,
  ) async {
    _requireOpen();
    final match = _egressProfileRevisions[id]
        ?.where((item) => item.revision == revision)
        .firstOrNull;
    if (match == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'egress_profile_not_found',
        messageKey: 'error.egress_profile_not_found',
      );
    }
    return match;
  }

  @override
  Future<EnvironmentPublishResult> publishEnvironmentDraft(
    String environmentId,
    int draftRevision,
  ) async {
    _requireOpen();
    final draft = _environmentDrafts[environmentId];
    if (draft == null || draft.draftRevision != draftRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final currentIndex = _environments.indexWhere(
      (environment) => environment.id == environmentId,
    );
    if ((currentIndex < 0 ? 0 : _environments[currentIndex].revision) !=
        draft.baseRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final impact = _environmentImpact(environmentId, draftRevision);
    if (currentIndex < 0) {
      _environments.add(draft.candidate);
    } else {
      _environments[currentIndex] = draft.candidate;
    }
    _environmentHistory[_environmentRevisionKey(
          draft.candidate.id,
          draft.candidate.revision,
        )] =
        draft.candidate;
    _environmentDrafts.remove(environmentId);
    return EnvironmentPublishResult(
      environment: draft.candidate,
      impact: impact,
    );
  }

  @override
  Future<EnvironmentAccountActivation> activateEnvironmentAccount(
    EnvironmentRecord environment,
    String routeId,
    String accountId,
  ) async {
    _requireOpen();
    final index = _environments.indexWhere(
      (candidate) => candidate.id == environment.id,
    );
    if (index < 0 ||
        _environments[index].revision != environment.revision ||
        environment.systemOwned) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final route = environment.routes
        .where((candidate) => candidate.id == routeId)
        .firstOrNull;
    final account = _accounts
        .where((candidate) => candidate.id == accountId)
        .firstOrNull;
    final original = accountId.isEmpty;
    if (route == null ||
        !{'fixed', 'original'}.contains(route.accountPolicy.mode) ||
        (original
            ? !environment.clientEndpoints.any(
                (endpoint) =>
                    endpoint.clientOrigin == route.endpointOrigin &&
                    endpoint.protocolPlans.any(
                      (plan) =>
                          plan.clientProtocol == route.backendProtocol &&
                          plan.routes.any(
                            (candidate) => candidate.id == routeId,
                          ),
                    ),
              )
            : (!route.accountPolicy.accounts.any(
                    (candidate) => candidate.id == accountId,
                  ) ||
                  account == null ||
                  !account.usable ||
                  !account.isLinkedTo(route.endpointId)))) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'provider_account_unavailable',
        messageKey: 'error.provider_account_unavailable',
      );
    }
    final document = environment.toJson();
    document['revision'] = environment.revision + 1;
    document['digest'] = List.filled(64, '0').join();
    var changed = false;
    for (final endpointValue in document['clientEndpoints']! as List<Object?>) {
      final endpoint = endpointValue! as JsonObject;
      for (final planValue in endpoint['protocolPlans']! as List<Object?>) {
        final plan = planValue! as JsonObject;
        final destination = plan['destination']! as JsonObject;
        final upstream = destination['upstream'] as JsonObject?;
        if (upstream == null) continue;
        for (final routeValue in upstream['routes']! as List<Object?>) {
          final routeDocument = routeValue! as JsonObject;
          if (routeDocument['id'] != routeId) continue;
          final policy = routeDocument['accountPolicy']! as JsonObject;
          endpoint['revision'] = (endpoint['revision']! as int) + 1;
          plan['revision'] = (plan['revision']! as int) + 1;
          routeDocument['revision'] = (routeDocument['revision']! as int) + 1;
          policy['revision'] = (policy['revision']! as int) + 1;
          policy['mode'] = original ? 'original' : 'fixed';
          policy.remove('selector');
          routeDocument.remove('allowAccountHistory');
          if (original) {
            policy.remove('fixedAccountId');
          } else {
            policy['fixedAccountId'] = accountId;
          }
          policy['accounts'] = [
            for (final selected in route.accountPolicy.accounts)
              (account != null && selected.id == account.id
                      ? RouteAccountReference(
                          id: account.id,
                          revision: account.revision,
                          displayName: account.displayName,
                        )
                      : selected)
                  .toJson(),
          ];
          changed = true;
        }
      }
    }
    if (!changed) {
      throw const ControlContractException(
        'Preview Environment Route was not found',
      );
    }
    document['digest'] = crypto.sha256
        .convert(utf8.encode(jsonEncode(document)))
        .toString();
    final updated = EnvironmentRecord.fromJson(
      document,
      'previewEnvironmentActivation',
    );
    _environments[index] = updated;
    _environmentHistory[_environmentRevisionKey(updated.id, updated.revision)] =
        updated;
    final running = _assignments.values.where((assignment) {
      final capture = _captures[assignment.captureKey];
      return assignment.environmentId == updated.id && capture?.running == true;
    }).length;
    return EnvironmentAccountActivation(
      environment: updated,
      routeId: routeId,
      accountId: accountId,
      runningCaptureCount: running,
    );
  }

  EnvironmentImpact _environmentImpact(
    String environmentId,
    int draftRevision,
  ) {
    final draft = _environmentDrafts[environmentId];
    if (draft == null || draft.draftRevision != draftRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final continuing = _captures.values
        .where(
          (capture) =>
              capture.running &&
              _assignments[capture.key]?.environmentId == environmentId,
        )
        .map(
          (capture) => EnvironmentImpactCapture(
            captureKind: capture.kind,
            captureId: capture.id,
          ),
        )
        .toList(growable: false);
    return EnvironmentImpact(
      environmentId: environmentId,
      baseRevision: draft.baseRevision,
      draftRevision: draftRevision,
      candidateDigest: draft.candidateDigest,
      continuingCaptures: continuing,
    );
  }

  static String _environmentDigest(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    final pieces = <String>[];
    for (var index = 0; index < 8; index += 1) {
      hash = ((hash ^ index) * 0x01000193) & 0xffffffff;
      pieces.add(hash.toRadixString(16).padLeft(8, '0'));
    }
    return pieces.join();
  }

  @override
  Future<ClientModelCatalog> clientModels(String protocol) async {
    _requireOpen();
    final providerId = switch (protocol) {
      'anthropic_messages' => 'anthropic',
      'openai_responses' || 'openai_chat' => 'openai',
      _ => throw const ControlProblem(
        status: 422,
        reasonCode: 'client_protocol_unsupported',
        messageKey: 'error.client_protocol_unsupported',
      ),
    };
    final models = providerId == 'anthropic'
        ? const [
            ClientModel(
              id: 'claude-sonnet-4-5',
              canonicalId: 'anthropic/claude-sonnet-4-5',
              displayName: 'Claude Sonnet 4.5',
              description: '',
              family: 'claude-sonnet',
              reasoning: true,
              toolCalls: true,
              structuredOutput: true,
              attachments: true,
              openWeights: false,
              contextLimit: 200000,
              outputLimit: 64000,
              inputModalities: ['text', 'image'],
              outputModalities: ['text'],
              knowledgeCutoff: '',
              releaseDate: '2025-09-29',
            ),
            ClientModel(
              id: 'claude-haiku-4-5',
              canonicalId: 'anthropic/claude-haiku-4-5',
              displayName: 'Claude Haiku 4.5',
              description: '',
              family: 'claude-haiku',
              reasoning: true,
              toolCalls: true,
              structuredOutput: true,
              attachments: true,
              openWeights: false,
              contextLimit: 200000,
              outputLimit: 64000,
              inputModalities: ['text', 'image'],
              outputModalities: ['text'],
              knowledgeCutoff: '',
              releaseDate: '2025-10-01',
            ),
          ]
        : const [
            ClientModel(
              id: 'gpt-5.4',
              canonicalId: 'openai/gpt-5.4',
              displayName: 'GPT-5.4',
              description: '',
              family: 'gpt-5',
              reasoning: true,
              toolCalls: true,
              structuredOutput: true,
              attachments: true,
              openWeights: false,
              contextLimit: 400000,
              outputLimit: 128000,
              inputModalities: ['text', 'image'],
              outputModalities: ['text'],
              knowledgeCutoff: '',
              releaseDate: '',
            ),
          ];
    return ClientModelCatalog(
      protocol: protocol,
      providerId: providerId,
      metadataSource: 'models.dev',
      models: models,
    );
  }

  @override
  Future<UpstreamModelCatalog> upstreamModels(
    String endpointId, {
    required String accountId,
    bool refresh = false,
    bool codexCapabilities = false,
  }) async {
    _requireOpen();
    final failure = _upstreamModelFailure;
    if (failure != null) throw failure;
    final endpoint = _endpoints
        .where((candidate) => candidate.id == endpointId)
        .firstOrNull;
    if (endpoint == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'upstream_endpoint_not_found',
        messageKey: 'error.upstream_endpoint_not_found',
      );
    }
    final account = _accounts
        .where((candidate) => candidate.id == accountId)
        .firstOrNull;
    if (account == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'provider_account_not_found',
        messageKey: 'error.provider_account_not_found',
      );
    }
    if (!account.usable || !account.isLinkedTo(endpoint.id)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'provider_account_conflict',
        messageKey: 'error.provider_account_conflict',
      );
    }
    final models = switch (endpoint.id) {
      'target.anthropic.official' => const [
        UpstreamModel(
          id: 'claude-sonnet-4-5-20250929',
          displayName: 'Claude Sonnet 4.5',
          ownedBy: 'anthropic',
          verifiedAvailable: true,
          contextLimit: 200000,
          outputLimit: 64000,
        ),
        UpstreamModel(
          id: 'claude-haiku-4-5-20251001',
          displayName: 'Claude Haiku 4.5',
          ownedBy: 'anthropic',
          verifiedAvailable: true,
          contextLimit: 200000,
          outputLimit: 64000,
        ),
      ],
      'target.openai.official' => const [
        UpstreamModel(
          id: 'gpt-6.2-astra',
          displayName: 'GPT-6.2 Astra',
          ownedBy: 'openai',
          verifiedAvailable: true,
          contextLimit: 400000,
          outputLimit: 128000,
        ),
        UpstreamModel(
          id: 'gpt-6.2-sol',
          displayName: 'GPT-6.2 Sol',
          ownedBy: 'openai',
          verifiedAvailable: true,
          contextLimit: 400000,
          outputLimit: 128000,
        ),
        UpstreamModel(
          id: 'gpt-6-luna',
          displayName: 'GPT-6 Luna',
          ownedBy: 'openai',
          verifiedAvailable: true,
          contextLimit: 400000,
          outputLimit: 128000,
        ),
        UpstreamModel(
          id: 'gpt-5.4',
          displayName: 'GPT-5.4',
          ownedBy: 'openai',
          verifiedAvailable: true,
          contextLimit: 400000,
          outputLimit: 128000,
        ),
      ],
      'target.codex.official' => const [
        UpstreamModel(
          id: 'gpt-6.2-astra',
          displayName: 'GPT-6.2 Astra',
          ownedBy: 'openai',
          verifiedAvailable: true,
          contextLimit: 272000,
          outputLimit: 128000,
        ),
        UpstreamModel(
          id: 'gpt-6.2-sol',
          displayName: 'GPT-6.2 Sol',
          ownedBy: 'openai',
          verifiedAvailable: true,
          contextLimit: 272000,
          outputLimit: 128000,
        ),
        UpstreamModel(
          id: 'gpt-6-luna',
          displayName: 'GPT-6 Luna',
          ownedBy: 'openai',
          verifiedAvailable: true,
          contextLimit: 272000,
          outputLimit: 128000,
        ),
      ],
      _ => const [
        UpstreamModel(
          id: 'relay-default',
          displayName: '',
          ownedBy: '',
          verifiedAvailable: true,
          contextLimit: 0,
          outputLimit: 0,
        ),
      ],
    };
    return UpstreamModelCatalog(
      endpointId: endpoint.id,
      endpointRevision: endpoint.revision,
      accountId: account.id,
      accountRevision: account.revision,
      credentialEpoch: account.credentialEpoch,
      observedAt: _now,
      availabilitySource: 'endpoint',
      models: models,
    );
  }

  @override
  Future<UpstreamEndpoint> createUpstreamEndpoint({
    required String id,
    required String displayName,
    required String origin,
    required List<String> backendProtocols,
  }) async {
    _requireOpen();
    if (_endpoints.any((endpoint) => endpoint.id == id)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    if (!validUpstreamBackendProtocols(backendProtocols)) {
      throw const ControlContractException(
        'upstream Endpoint input is invalid',
      );
    }
    final protocols = upstreamBackendProtocols
        .where(backendProtocols.contains)
        .toList(growable: false);
    final anthropic = protocols.contains('anthropic_messages');
    final endpoint = UpstreamEndpoint(
      id: id,
      displayName: displayName,
      origin: Uri.parse(origin),
      realmId: id,
      backendProtocols: protocols,
      capabilities: const ['messages', 'streaming', 'tool_calls'],
      accountKinds: anthropic
          ? const ['anthropic_api_key', 'bearer_token']
          : isChatGPTCodexOrigin(Uri.parse(origin)) &&
                protocols.contains('openai_responses')
          ? const ['codex_oauth', 'bearer_token']
          : const ['bearer_token'],
      state: 'active',
      revision: 1,
    );
    _endpoints.add(endpoint);
    return endpoint;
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
    _requireOpen();
    headerPolicy.validate(accountKind: kind);
    final endpoint = _endpoints
        .where((candidate) => candidate.id == upstreamEndpointId)
        .firstOrNull;
    if (endpoint == null || !endpoint.accountKinds.contains(kind)) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'upstream_endpoint_not_found',
        messageKey: 'error.upstream_endpoint_not_found',
      );
    }
    if ((kind == 'codex_oauth' &&
            (secret.isNotEmpty || codexAuthJson.isEmpty)) ||
        (kind != 'codex_oauth' &&
            (secret.isEmpty || codexAuthJson.isNotEmpty))) {
      throw const ControlContractException(
        'Provider Account credential input is invalid',
      );
    }
    if (_accounts.any((account) => account.id == id)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final account = ProviderAccount(
      id: id,
      displayName: displayName,
      credentialOrigin: endpoint.origin.toString(),
      linkedEndpointIds: unlinked ? const [] : [upstreamEndpointId],
      kind: kind,
      realmId: endpoint.realmId,
      state: 'active',
      revision: 1,
      credentialState: 'ready',
      credentialEpoch: 1,
      settingsRevision: 1,
      supportsAutomaticRefresh: kind == 'codex_oauth',
      supportsTranslatedClients: endpoint.realmId == 'openai.chatgpt',
      setHeaderNames: headerPolicy.setHeaders.keys.toList(growable: false)
        ..sort(),
      deleteHeaderNames: [...headerPolicy.deleteHeaders]..sort(),
      codexOAuth: kind == 'codex_oauth'
          ? _previewCodexOAuth(codexAuthJson)
          : null,
    );
    _accounts.add(account);
    return account;
  }

  final _codexLogins = <String, CodexLogin>{};
  final _codexReauthorizations = <String, ProviderAccount>{};
  final _codexLoginTargets =
      <String, ({String id, String endpoint, String name, bool unlinked})>{};

  @override
  Future<CodexLogin> startCodexLogin({
    required String accountId,
    required String upstreamEndpointId,
    required String displayName,
    required String callbackMode,
    bool unlinked = true,
  }) async {
    _requireOpen();
    final endpoint = _endpoints.singleWhere(
      (endpoint) => endpoint.id == upstreamEndpointId,
    );
    if (!endpoint.accountKinds.contains('codex_oauth')) {
      throw const ControlContractException(
        'OAuth is unavailable for this service',
      );
    }
    final id = 'preview_${_codexLogins.length}'.padRight(43, '0');
    final view = CodexLogin(
      id: id,
      state: 'pending',
      callbackMode: 'manual',
      authorizationUrl: Uri.https('auth.openai.com', '/oauth/authorize', {
        'state': id,
        'code_challenge_method': 'S256',
        'code_challenge': id,
        'redirect_uri': 'http://localhost:1455/auth/callback',
      }).toString(),
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 15)),
    );
    _codexLogins[id] = view;
    _codexLoginTargets[id] = (
      id: accountId,
      endpoint: upstreamEndpointId,
      name: displayName,
      unlinked: unlinked,
    );
    return view;
  }

  @override
  Future<CodexLogin> codexLoginStatus(String loginId) async {
    _requireOpen();
    return _codexLogins[loginId]!;
  }

  @override
  Future<CodexLogin> startCodexReauthorization({
    required ProviderAccount account,
    required String callbackMode,
  }) async {
    _requireOpen();
    final current = _accounts
        .where((value) => value.id == account.id)
        .firstOrNull;
    if (current == null ||
        current.credentialEpoch != account.credentialEpoch ||
        account.credentialEpoch <= 0 ||
        account.kind != 'codex_oauth' ||
        !const {'manual', 'loopback'}.contains(callbackMode)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final id = 'preview_${_codexLogins.length}'.padRight(43, '0');
    _codexReauthorizations[id] = current;
    return _codexLogins[id] = CodexLogin(
      id: id,
      state: 'pending',
      callbackMode: 'manual',
      authorizationUrl: Uri.https('auth.openai.com', '/oauth/authorize', {
        'state': id,
        'code_challenge_method': 'S256',
        'code_challenge': id,
        'redirect_uri': 'http://localhost:1455/auth/callback',
      }).toString(),
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 15)),
    );
  }

  @override
  Future<CodexLogin> completeCodexLogin(
    String loginId,
    String callbackUrl,
  ) async {
    _requireOpen();
    final current = _codexLogins[loginId]!;
    if (!current.active) return current;
    final callback = Uri.tryParse(callbackUrl);
    if (callback == null ||
        callback.origin != 'http://localhost:1455' ||
        callback.path != '/auth/callback' ||
        callback.queryParameters['state'] != loginId ||
        (callback.queryParameters['code'] ?? '').isEmpty) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_control_request',
        messageKey: 'error.invalid_control_request',
      );
    }
    final reauthorizing = _codexReauthorizations[loginId];
    if (reauthorizing != null) {
      final index = _accounts.indexWhere(
        (value) => value.id == reauthorizing.id,
      );
      final account = index < 0 ? null : _accounts[index];
      if (account == null ||
          account.credentialEpoch != reauthorizing.credentialEpoch) {
        return _codexLogins[loginId] = CodexLogin(
          id: loginId,
          state: 'failed',
          callbackMode: current.callbackMode,
          authorizationUrl: '',
          expiresAt: current.expiresAt,
          reason: 'login_account_changed',
        );
      }
      final oauth = account.codexOAuth!;
      _accounts[index] = ProviderAccount(
        id: account.id,
        displayName: account.displayName,
        note: account.note,
        noteRevision: account.noteRevision,
        credentialOrigin: account.credentialOrigin,
        linkedEndpointIds: account.linkedEndpointIds,
        associationRevision: account.associationRevision,
        kind: account.kind,
        realmId: account.realmId,
        state: account.state,
        revision: account.revision,
        credentialState: 'ready',
        credentialEpoch: account.credentialEpoch + 1,
        setHeaderNames: account.setHeaderNames,
        deleteHeaderNames: account.deleteHeaderNames,
        settingsRevision: account.settingsRevision,
        automaticRefresh: account.automaticRefresh,
        cyberAccessProgram: account.cyberAccessProgram,
        supportsAutomaticRefresh: account.supportsAutomaticRefresh,
        allowTranslatedClients: account.allowTranslatedClients,
        supportsTranslatedClients: account.supportsTranslatedClients,
        egressProfile: account.egressProfile,
        tokenInfo: account.tokenInfo,
        codexOAuth: CodexOAuthAccount(
          chatgptAccountId: oauth.chatgptAccountId,
          email: oauth.email,
          userId: oauth.userId,
          planType: oauth.planType,
          fedRamp: oauth.fedRamp,
          expiresAt: null,
          lastRefresh: DateTime.now().toUtc(),
          state: 'ready',
        ),
      );
      return _codexLogins[loginId] = CodexLogin(
        id: loginId,
        state: 'completed',
        callbackMode: current.callbackMode,
        authorizationUrl: '',
        expiresAt: current.expiresAt,
        accountId: account.id,
      );
    }
    final target = _codexLoginTargets[loginId]!;
    final created = await createProviderAccount(
      id: target.id,
      displayName: target.name.isEmpty ? 'Codex · Preview' : target.name,
      upstreamEndpointId: target.endpoint,
      unlinked: target.unlinked,
      kind: 'codex_oauth',
      secret: '',
      headerPolicy: const ProviderAccountHeaderPolicy(),
      codexAuthJson: jsonEncode({
        'auth_mode': 'chatgpt',
        'tokens': {
          'account_id': 'workspace-preview',
          'id_token': 'synthetic-id',
          'access_token': 'synthetic-access',
          'refresh_token': 'synthetic-refresh',
        },
        'last_refresh': DateTime.now().toUtc().toIso8601String(),
      }),
    );
    final index = _accounts.indexWhere((value) => value.id == created.id);
    _accounts[index] = created.withSettings(
      settingsRevision: created.settingsRevision,
      egressProfile: created.egressProfile,
      automaticRefresh: true,
    );
    return _codexLogins[loginId] = CodexLogin(
      id: loginId,
      state: 'completed',
      callbackMode: current.callbackMode,
      authorizationUrl: '',
      expiresAt: current.expiresAt,
      accountId: target.id,
    );
  }

  @override
  Future<void> cancelCodexLogin(String loginId) async {
    _requireOpen();
    final current = _codexLogins[loginId];
    if (current == null || !current.active) return;
    _codexLogins[loginId] = CodexLogin(
      id: loginId,
      state: 'cancelled',
      callbackMode: current.callbackMode,
      authorizationUrl: '',
      expiresAt: current.expiresAt,
    );
  }

  @override
  Future<ProviderAccount> replaceProviderAccountCredential({
    required ProviderAccount account,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
  }) async {
    _requireOpen();
    headerPolicy.validate(accountKind: account.kind);
    if ((account.kind == 'codex_oauth' &&
            (secret.isNotEmpty || codexAuthJson.isEmpty)) ||
        (account.kind != 'codex_oauth' &&
            (secret.isEmpty || codexAuthJson.isNotEmpty))) {
      throw const ControlContractException(
        'Provider Account credential input is invalid',
      );
    }
    final index = _accounts.indexWhere(
      (candidate) => candidate.id == account.id,
    );
    if (index < 0) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'provider_account_not_found',
        messageKey: 'error.provider_account_not_found',
      );
    }
    final current = _accounts[index];
    if (current.credentialEpoch != account.credentialEpoch) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final updated = ProviderAccount(
      id: current.id,
      displayName: current.displayName,
      note: current.note,
      noteRevision: current.noteRevision,
      credentialOrigin: current.credentialOrigin,
      linkedEndpointIds: current.linkedEndpointIds,
      associationRevision: current.associationRevision,
      kind: current.kind,
      realmId: current.realmId,
      state: current.state,
      revision: current.revision,
      credentialState: 'ready',
      credentialEpoch: current.credentialEpoch + 1,
      settingsRevision: current.settingsRevision,
      automaticRefresh: current.automaticRefresh,
      cyberAccessProgram: current.cyberAccessProgram,
      supportsAutomaticRefresh: current.supportsAutomaticRefresh,
      allowTranslatedClients: current.allowTranslatedClients,
      supportsTranslatedClients: current.supportsTranslatedClients,
      egressProfile: current.egressProfile,
      setHeaderNames: headerPolicy.setHeaders.keys.toList(growable: false)
        ..sort(),
      deleteHeaderNames: [...headerPolicy.deleteHeaders]..sort(),
      codexOAuth: current.kind == 'codex_oauth'
          ? _previewCodexOAuth(codexAuthJson)
          : null,
    );
    _accounts[index] = updated;
    return updated;
  }

  @override
  Future<ProviderAccount> refreshProviderAccountCredential(
    ProviderAccount account,
  ) async {
    _requireOpen();
    final index = _accounts.indexWhere((item) => item.id == account.id);
    if (index < 0 || account.kind != 'codex_oauth') {
      throw const ControlContractException(
        'This credential cannot be refreshed',
      );
    }
    final current = _accounts[index];
    if (current.credentialEpoch != account.credentialEpoch) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'provider_account_conflict',
        messageKey: 'error.provider_account_conflict',
      );
    }
    final oauth = current.codexOAuth!;
    final updated = ProviderAccount(
      id: current.id,
      displayName: current.displayName,
      note: current.note,
      noteRevision: current.noteRevision,
      credentialOrigin: current.credentialOrigin,
      linkedEndpointIds: current.linkedEndpointIds,
      associationRevision: current.associationRevision,
      kind: current.kind,
      realmId: current.realmId,
      state: current.state,
      revision: current.revision,
      credentialState: 'ready',
      credentialEpoch: current.credentialEpoch + 1,
      settingsRevision: current.settingsRevision,
      automaticRefresh: current.automaticRefresh,
      cyberAccessProgram: current.cyberAccessProgram,
      supportsAutomaticRefresh: current.supportsAutomaticRefresh,
      allowTranslatedClients: current.allowTranslatedClients,
      supportsTranslatedClients: current.supportsTranslatedClients,
      egressProfile: current.egressProfile,
      setHeaderNames: current.setHeaderNames,
      deleteHeaderNames: current.deleteHeaderNames,
      codexOAuth: CodexOAuthAccount(
        chatgptAccountId: oauth.chatgptAccountId,
        email: oauth.email,
        userId: oauth.userId,
        planType: oauth.planType,
        fedRamp: oauth.fedRamp,
        expiresAt: _now.add(const Duration(hours: 1)),
        lastRefresh: _now,
        state: 'ready',
      ),
    );
    _accounts[index] = updated;
    return updated;
  }

  @override
  Future<ProviderAccount> setProviderAccountNote(
    ProviderAccount account,
    String note,
  ) async {
    _requireOpen();
    note = note.trim();
    if (!validProviderAccountNote(note)) {
      throw const ControlContractException('Provider Account note is invalid');
    }
    final index = _accounts.indexWhere((value) => value.id == account.id);
    if (index < 0 || _accounts[index].noteRevision != account.noteRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'provider_account_conflict',
        messageKey: 'error.provider_account_conflict',
      );
    }
    final current = _accounts[index];
    final updated = current.withNote(
      note,
      current.noteRevision + (note == current.note ? 0 : 1),
    );
    _accounts[index] = updated;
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
    _requireOpen();
    final index = _accounts.indexWhere((value) => value.id == account.id);
    if (index < 0 ||
        _accounts[index].settingsRevision != account.settingsRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'provider_account_conflict',
        messageKey: 'error.provider_account_conflict',
      );
    }
    final current = _accounts[index];
    final selectedProgram = cyberAccessProgram ?? current.cyberAccessProgram;
    final selectedTranslated =
        allowTranslatedClients ?? current.allowTranslatedClients;
    if (!providerAccountCyberAccessPrograms.contains(selectedProgram) ||
        automaticRefresh && !current.supportsAutomaticRefresh ||
        selectedTranslated && !current.supportsTranslatedClients ||
        egressProfile != null &&
            await egressProfileRevision(
                  egressProfile.id,
                  egressProfile.revision,
                ) !=
                egressProfile) {
      throw const ControlContractException(
        'Provider Account settings are invalid',
      );
    }
    final changed =
        current.egressProfile != egressProfile ||
        current.automaticRefresh != automaticRefresh ||
        current.cyberAccessProgram != selectedProgram ||
        current.allowTranslatedClients != selectedTranslated;
    final updated = current.withSettings(
      settingsRevision: current.settingsRevision + (changed ? 1 : 0),
      egressProfile: egressProfile,
      automaticRefresh: automaticRefresh,
      cyberAccessProgram: selectedProgram,
      allowTranslatedClients: selectedTranslated,
    );
    _accounts[index] = updated;
    return updated;
  }

  @override
  Future<ProviderAccount> setProviderAccountAssociation({
    required ProviderAccount account,
    required UpstreamEndpoint endpoint,
    required bool linked,
  }) async {
    _requireOpen();
    final index = _accounts.indexWhere((value) => value.id == account.id);
    if (index < 0 ||
        _accounts[index].associationRevision != account.associationRevision ||
        linked && !account.canLinkTo(endpoint)) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'provider_account_conflict',
        messageKey: 'error.provider_account_conflict',
      );
    }
    final current = _accounts[index];
    if (current.isLinkedTo(endpoint.id) == linked) return current;
    if (!linked &&
        _environments.any(
          (environment) => environment.routes.any(
            (route) =>
                route.endpointId == endpoint.id &&
                route.accountPolicy.accounts.any(
                  (value) => value.id == account.id,
                ),
          ),
        )) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'provider_account_in_use',
        messageKey: 'error.provider_account_in_use',
      );
    }
    final ids = [...current.linkedEndpointIds];
    if (linked) {
      ids.add(endpoint.id);
    } else {
      ids.remove(endpoint.id);
    }
    ids.sort();
    final updated = current.withAssociations(
      ids,
      current.associationRevision + 1,
    );
    _accounts[index] = updated;
    return updated;
  }

  // The fixture answers deletions the way the runtime does: a Capture that is
  // running holds the archive, and everything else completes. It exists so the
  // confirmation flow can be exercised without a daemon, including the refusal
  // path, which is the half that is easy to leave untested.
  @override
  Future<DeletionOutcome> deleteEnvironment(String environmentId) async {
    if (environmentId == 'work') {
      return const DeletionOutcome(
        deleted: false,
        holderCount: 1,
        holders: [
          DeletionHolder(
            kind: 'running_capture',
            id: 'managed_run:run-1',
            label: 'claude',
            detail: 'attached',
          ),
        ],
        released: null,
      );
    }
    _environments.removeWhere((value) => value.id == environmentId);
    return const DeletionOutcome(
      deleted: true,
      holderCount: 0,
      holders: [],
      released: null,
    );
  }

  @override
  Future<DeletionOutcome> deleteUpstreamEndpoint(String endpointId) async {
    return const DeletionOutcome(
      deleted: false,
      holderCount: 1,
      holders: [
        DeletionHolder(
          kind: 'environment_route',
          id: 'work/route-anthropic',
          label: 'Work',
          detail: 'route-anthropic',
        ),
      ],
      released: null,
    );
  }

  @override
  Future<DeletionOutcome> deleteCapture(String captureKey) async {
    final capture = _captures[captureKey];
    if (capture != null && capture.running) {
      return DeletionOutcome(
        deleted: false,
        holderCount: 1,
        holders: [
          DeletionHolder(
            kind: 'running_capture',
            id: captureKey,
            label: capture.displayName,
            detail: capture.state,
          ),
        ],
        released: null,
      );
    }
    _captures.remove(captureKey);
    return const DeletionOutcome(
      deleted: true,
      holderCount: 0,
      holders: [],
      released: DeletionReleased(
        exchanges: 24,
        envelopes: 96,
        activities: 24,
        connections: 8,
        attempts: 24,
        approvals: 3,
        assignments: 1,
        captures: 1,
      ),
    );
  }

  @override
  Future<DeletionOutcome> clearEvidence() async {
    final running = _captures.values.where((capture) => capture.running);
    if (running.isNotEmpty) {
      return DeletionOutcome(
        deleted: false,
        holderCount: running.length,
        holders: running
            .map(
              (capture) => DeletionHolder(
                kind: 'running_capture',
                id: capture.key,
                label: capture.displayName,
                detail: capture.state,
              ),
            )
            .toList(growable: false),
        released: null,
      );
    }
    return const DeletionOutcome(
      deleted: true,
      holderCount: 0,
      holders: [],
      released: DeletionReleased(
        exchanges: 744,
        envelopes: 3055,
        activities: 795,
        connections: 148,
        attempts: 761,
        approvals: 12,
        assignments: 20,
        captures: 20,
      ),
    );
  }

  @override
  Future<DeletionOutcome> cleanupExpiredEvidence() async {
    final released = _expiredStorageCleaned
        ? const DeletionReleased(
            exchanges: 0,
            envelopes: 0,
            activities: 0,
            connections: 0,
            attempts: 0,
            approvals: 0,
            assignments: 0,
            captures: 0,
          )
        : const DeletionReleased(
            exchanges: 3,
            envelopes: 12,
            activities: 0,
            connections: 0,
            attempts: 0,
            approvals: 0,
            assignments: 0,
            captures: 0,
          );
    _expiredStorageCleaned = true;
    return DeletionOutcome(
      deleted: true,
      holderCount: 0,
      holders: const [],
      released: released,
    );
  }

  @override
  Future<ProviderAccountDeleteResult> deleteProviderAccount(
    ProviderAccount account,
  ) async {
    _requireOpen();
    final index = _accounts.indexWhere(
      (candidate) => candidate.id == account.id,
    );
    if (index < 0) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'provider_account_not_found',
        messageKey: 'error.provider_account_not_found',
      );
    }
    final current = _accounts[index];
    if (current.credentialEpoch != account.credentialEpoch) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final references = <ProviderAccountReference>[];
    for (final environment in _environments) {
      for (final route in environment.routes) {
        if (route.accountPolicy.accounts.any(
          (reference) => reference.id == account.id,
        )) {
          references.add(
            ProviderAccountReference(
              environmentId: environment.id,
              environmentName: environment.name,
              environmentRevision: environment.revision,
              routeId: route.id,
              routeRevision: 1,
            ),
          );
        }
      }
    }
    if (references.isNotEmpty) {
      return ProviderAccountDeleteResult(
        deleted: false,
        referenceCount: references.length,
        references: references,
      );
    }
    _accounts.removeAt(index);
    return const ProviderAccountDeleteResult(
      deleted: true,
      referenceCount: 0,
      references: [],
    );
  }

  @override
  Future<CaptureAssignment> captureAssignment(String captureKey) async {
    _requireOpen();
    final value = _assignments[captureKey];
    if (value == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'capture_assignment_not_found',
        messageKey: 'error.capture_assignment_not_found',
      );
    }
    return value;
  }

  @override
  Future<CaptureAssignment> applyLatestCaptureEnvironment(
    CaptureAssignment current,
  ) async {
    _requireOpen();
    final stored = _assignments[current.captureKey];
    if (stored == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'capture_assignment_not_found',
        messageKey: 'error.capture_assignment_not_found',
      );
    }
    if (stored.revision != current.revision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final latest = _environments.firstWhere(
      (value) => value.id == stored.environmentId,
    );
    if (latest.revision == stored.environmentRevision &&
        latest.digest == stored.environmentDigest) {
      return stored;
    }
    final updated = CaptureAssignment(
      captureKey: stored.captureKey,
      captureId: stored.captureId,
      captureKind: stored.captureKind,
      environmentId: stored.environmentId,
      environmentRevision: latest.revision,
      environmentDigest: latest.digest,
      launchEnvironmentRevision: stored.launchEnvironmentRevision,
      launchEnvironmentDigest: stored.launchEnvironmentDigest,
      revision: stored.revision + 1,
      source: stored.source,
      updatedAt: _now,
    );
    _assignments[current.captureKey] = updated;
    return updated;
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
    _requireOpen();
    if (captureRunId != null && manualCaptureId != null) {
      throw const ControlContractException(
        'Activity query has more than one Capture authority',
      );
    }
    final offset = _previewOffset(cursor, 'activities');
    final values = _allPreviewActivities()
        .where(
          (activity) =>
              (captureRunId == null || activity.captureRunId == captureRunId) &&
              (manualCaptureId == null ||
                  activity.manualCaptureId == manualCaptureId) &&
              (environmentId == null ||
                  activity.environmentId == environmentId) &&
              (conversationId == null ||
                  activity.conversation.id == conversationId),
        )
        .toList(growable: false);
    final end = (offset + limit).clamp(0, values.length).toInt();
    return ActivityPage(
      items: values.sublist(offset, end),
      nextCursor: end < values.length ? 'activities-$end' : null,
    );
  }

  @override
  Future<ExchangeSummary> activitySummary(ActivitySummaryScope scope) async {
    _requireOpen();
    scope.toQueryParameters();
    final values = _allPreviewActivities().where((record) {
      if (scope.captureRunId.isNotEmpty) {
        if (record.captureRunId != scope.captureRunId) return false;
        return scope.conversationId.isEmpty ||
            record.conversation.id == scope.conversationId;
      }
      if (scope.manualCaptureId.isNotEmpty) {
        if (record.manualCaptureId != scope.manualCaptureId) return false;
        return scope.conversationId.isEmpty ||
            record.conversation.id == scope.conversationId;
      }
      final identity = record.conversation.clientIdentity;
      return identity?.client == scope.client &&
          identity?.sessionId == scope.sessionId;
    }).toList()..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    final failures = <String, int>{};
    var blocked = 0;
    var changed = 0;
    for (final record in values) {
      if (record.status == 'failed') {
        final reason = record.reasonCode ?? '';
        failures[reason] = (failures[reason] ?? 0) + 1;
      }
      if (record.reasonCode == 'message_transform_blocked' ||
          record.scripts.any((script) => script.blocked)) {
        blocked += 1;
      }
      if (record.scripts.any((script) => script.changedMessage)) {
        changed += 1;
      }
    }
    int count(String status) =>
        values.where((record) => record.status == status).length;
    final launch =
        scope.captureRunId.isNotEmpty || scope.manualCaptureId.isNotEmpty;
    return ExchangeSummary(
      scope: scope,
      generatedAt: _now,
      requests: values.length,
      succeeded: count('succeeded'),
      failed: count('failed'),
      blocked: blocked,
      changed: changed,
      canceled: count('canceled'),
      pending: count('pending'),
      firstObservedAt: values.firstOrNull?.occurredAt,
      lastObservedAt: values.lastOrNull?.occurredAt,
      failures: failures,
      otherFailures: 0,
      contentBodiesAvailable: launch ? _retainConversationBodies : null,
    );
  }

  @override
  Future<EvidenceSearchPage> searchEvidence(
    EvidenceSearchRequest request,
  ) async {
    _requireOpen();
    if (!request.valid) {
      throw const ControlContractException('evidence search is invalid');
    }
    final offset = _previewOffset(request.cursor, 'search');
    final query = request.query.toLowerCase();
    bool contains(String value, String needle) =>
        value.toLowerCase().contains(needle.toLowerCase());
    final values = <EvidenceSearchHit>[];
    for (final activity in _allPreviewActivities()) {
      if (activity.occurredAt.isBefore(request.from ?? DateTime.utc(1)) ||
          !activity.occurredAt.isBefore(
            request.until ?? DateTime.utc(9999, 12, 31),
          ) ||
          (request.environmentId.isNotEmpty &&
              activity.environmentId != request.environmentId) ||
          (request.accountId.isNotEmpty &&
              activity.accountId != request.accountId) ||
          (request.status.isNotEmpty && activity.status != request.status) ||
          (request.reason.isNotEmpty &&
              !(contains(activity.reasonCode ?? '', request.reason) ||
                  (request.reason.toLowerCase() == 'message_transform_failed' &&
                      activity.reasonCode == 'message_transform_blocked')))) {
        continue;
      }
      final capture = _captures.values
          .where(
            (value) =>
                value.id == activity.captureRunId ||
                value.id == activity.manualCaptureId,
          )
          .firstOrNull;
      if (capture == null) continue;
      final detail = await exchange(activity.id);
      final contentAvailable = detail.content.state == 'recorded';
      final requestedModel = contentAvailable
          ? detail.content.request?.requestedModel ?? ''
          : '';
      final effectiveModel = contentAvailable
          ? detail.content.response?.effectiveModel ??
                detail.content.request?.effectiveModel ??
                ''
          : '';
      final reportedModel = contentAvailable
          ? detail.content.response?.reportedModel ?? ''
          : '';
      final toolNames = contentAvailable
          ? detail.content.request?.tools
                    .map((tool) => tool.name)
                    .toSet()
                    .toList(growable: false) ??
                const <String>[]
          : const <String>[];
      if (request.model.isNotEmpty &&
          ![
            requestedModel,
            effectiveModel,
            reportedModel,
          ].any((value) => contains(value, request.model))) {
        continue;
      }
      if (request.tool.isNotEmpty &&
          !toolNames.any((value) => contains(value, request.tool))) {
        continue;
      }
      final context = EvidenceSearchContext(
        workspaceId: capture.managedRun?.workspaceId ?? '',
        workspaceLabel: capture.managedRun?.workspaceLabel ?? '',
        captureLabel: capture.displayName,
        requestedModel: requestedModel,
        effectiveModel: effectiveModel,
        reportedModel: reportedModel,
        toolNames: toolNames,
        contentAvailable: contentAvailable,
      );
      final matches = <String>{};
      if (request.environmentId.isNotEmpty) matches.add('environment');
      if (request.accountId.isNotEmpty) matches.add('account');
      if (request.model.isNotEmpty) matches.add('model');
      if (request.tool.isNotEmpty) matches.add('tool');
      if (request.status.isNotEmpty) matches.add('status');
      if (request.reason.isNotEmpty) matches.add('error');
      if (request.from != null) matches.add('time');
      if (query.isNotEmpty) {
        var textMatched = false;
        if ([
          context.workspaceId,
          context.workspaceLabel,
        ].any((value) => contains(value, query))) {
          matches.add('workspace');
          textMatched = true;
        }
        if ([
          capture.id,
          context.captureLabel,
        ].any((value) => contains(value, query))) {
          matches.add('capture');
          textMatched = true;
        }
        if ([
          activity.conversation.id,
          activity.conversation.displayName ?? '',
        ].any((value) => contains(value, query))) {
          matches.add('conversation');
          textMatched = true;
        }
        if (contains(activity.environmentId, query)) {
          matches.add('environment');
          textMatched = true;
        }
        if (contains(activity.accountId ?? '', query)) {
          matches.add('account');
          textMatched = true;
        }
        if ([
          requestedModel,
          effectiveModel,
          reportedModel,
        ].any((value) => contains(value, query))) {
          matches.add('model');
          textMatched = true;
        }
        if (toolNames.any((value) => contains(value, query))) {
          matches.add('tool');
          textMatched = true;
        }
        if (contains(activity.status, query)) {
          matches.add('status');
          textMatched = true;
        }
        if (contains(activity.reasonCode ?? '', query)) {
          matches.add('error');
          textMatched = true;
        }
        if (contains(activity.source.displayName, query)) {
          matches.add('source');
          textMatched = true;
        }
        if (contains(activity.id, query)) {
          matches.add('exchange');
          textMatched = true;
        }
        if (!textMatched) continue;
      }
      values.add(
        EvidenceSearchHit(
          activity: activity,
          context: context,
          matches: matches.toList(growable: false),
        ),
      );
    }
    final end = (offset + request.limit).clamp(0, values.length).toInt();
    return EvidenceSearchPage(
      items: values.sublist(offset, end),
      nextCursor: end < values.length ? 'search-$end' : null,
    );
  }

  @override
  Future<ConversationPage> conversations({
    String? cursor,
    int limit = 50,
    String? captureRunId,
    String? manualCaptureId,
  }) async {
    _requireOpen();
    if (captureRunId != null && manualCaptureId != null) {
      throw const ControlContractException(
        'Conversation query has more than one Capture authority',
      );
    }
    final offset = _previewOffset(cursor, 'conversations');
    final grouped = <String, List<ActivityRecord>>{};
    for (final activity in _allPreviewActivities()) {
      if (captureRunId != null && activity.captureRunId != captureRunId) {
        continue;
      }
      if (manualCaptureId != null &&
          activity.manualCaptureId != manualCaptureId) {
        continue;
      }
      (grouped[activity.conversation.id] ??= []).add(activity);
    }
    final values =
        grouped.values
            .map((activities) {
              activities.sort(
                (left, right) => left.occurredAt.compareTo(right.occurredAt),
              );
              return ConversationRecord(
                conversation: activities.first.conversation,
                firstObservedAt: activities.first.occurredAt,
                turnCount: activities.length,
                latest: activities.last,
              );
            })
            .toList(growable: false)
          ..sort((left, right) {
            final time = right.firstObservedAt.compareTo(left.firstObservedAt);
            if (time != 0) return time;
            final name = (left.conversation.displayName ?? '')
                .toLowerCase()
                .compareTo(
                  (right.conversation.displayName ?? '').toLowerCase(),
                );
            if (name != 0) return name;
            return left.conversation.id.compareTo(right.conversation.id);
          });
    final end = (offset + limit).clamp(0, values.length).toInt();
    return ConversationPage(
      items: values.sublist(offset, end),
      nextCursor: end < values.length ? 'conversations-$end' : null,
    );
  }

  @override
  Future<ExchangeDetail> exchange(
    String exchangeId, {
    String contentView = 'incremental',
  }) async {
    _requireOpen();
    final activity = _allPreviewActivities()
        .where((candidate) => candidate.id == exchangeId)
        .firstOrNull;
    if (activity == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'exchange_not_found',
        messageKey: 'error.exchange_not_found',
      );
    }
    return _previewExchange(activity, contentView);
  }

  @override
  Future<ExchangeContentPage> exchangeContentPage(
    String exchangeId,
    String cursor,
  ) async {
    _requireOpen();
    // Preview's retained fixtures fit in one page and issue no remote cursors.
    if (cursor == 'preview-complete-record' &&
        _allPreviewActivities().any((value) => value.id == exchangeId)) {
      final bytes = utf8.encode(
        '{"kind":"reasoning","availability":"omitted","originalSize":0,"providerSource":"preview","providerKind":"metadata"}',
      );
      return ExchangeContentPage.fromJson({
        'exchangeId': exchangeId,
        'kind': 'block_bytes',
        'messages': [],
        'blocks': [],
        'offset': 0,
        'total': bytes.length,
        'data': base64.encode(bytes),
      }, 'preview.blockPage');
    }
    throw const ControlContractException(
      'Preview content cursor is unavailable',
    );
  }

  @override
  Future<RawEvidencePage> rawEvidence(String exchangeId) async {
    _requireOpen();
    if (!_allPreviewActivities().any((value) => value.id == exchangeId)) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'exchange_not_found',
        messageKey: 'error.exchange_not_found',
      );
    }
    final observed = _now.subtract(const Duration(seconds: 4));
    final requestBody = utf8.encode(
      '{"model":"claude-sonnet-4-5","stream":true}',
    );
    final providerRequestBody = utf8.encode(
      '{"model":"claude-sonnet-4-5-20250929","stream":true}',
    );
    final responseBody = utf8.encode(
      '{"type":"message","content":[{"type":"text","text":"sample"}]}',
    );
    final clientResponseBody = utf8.encode(
      '{"type":"message","content":[{"type":"text","text":"sample (filtered)"}]}',
    );
    return RawEvidencePage(
      items: [
        RawEvidenceEnvelope(
          envelopeId: 'raw-preview-client-$exchangeId',
          layer: 'client_ingress',
          scopeKind: 'managed_run',
          scopeId: 'run-preview-$exchangeId',
          exchangeId: exchangeId,
          observedAt: observed.subtract(const Duration(milliseconds: 1)),
          expiresAt: observed.add(const Duration(days: 30)),
          method: 'POST',
          scheme: 'https',
          authority: 'api.anthropic.com',
          path: '/v1/messages',
          contentType: 'application/json',
          headerCount: 2,
          trailerCount: 0,
          bodyBytes: requestBody.length,
          bodySha256: crypto.sha256.convert(requestBody).toString(),
          digestScope: 'full_body',
          payloadState: 'captured',
          redactedCredentialFields: const ['Authorization'],
          revealAvailable: true,
        ),
        RawEvidenceEnvelope(
          envelopeId: 'raw-preview-$exchangeId',
          layer: 'provider_egress',
          scopeKind: 'managed_run',
          scopeId: 'run-preview-$exchangeId',
          exchangeId: exchangeId,
          attemptId: 'attempt-preview-$exchangeId',
          observedAt: observed,
          expiresAt: observed.add(const Duration(days: 30)),
          method: 'POST',
          statusCode: null,
          scheme: 'https',
          authority: 'api.anthropic.com',
          path: '/v1/messages',
          rawQuery: null,
          contentType: 'application/json',
          contentEncoding: null,
          headerCount: 2,
          trailerCount: 0,
          bodyBytes: providerRequestBody.length,
          bodySha256: crypto.sha256.convert(providerRequestBody).toString(),
          digestScope: 'full_body',
          payloadState: 'captured',
          payloadReason: null,
          redactedCredentialFields: const ['Authorization'],
          revealAvailable: true,
        ),
        RawEvidenceEnvelope(
          envelopeId: 'raw-preview-provider-response-$exchangeId',
          layer: 'provider_response',
          scopeKind: 'managed_run',
          scopeId: 'run-preview-$exchangeId',
          exchangeId: exchangeId,
          attemptId: 'attempt-preview-$exchangeId',
          observedAt: observed.add(const Duration(milliseconds: 2)),
          expiresAt: observed.add(const Duration(days: 30)),
          statusCode: 200,
          contentType: 'application/json',
          headerCount: 1,
          trailerCount: 0,
          bodyBytes: responseBody.length,
          bodySha256: crypto.sha256.convert(responseBody).toString(),
          digestScope: 'full_body',
          payloadState: 'captured',
          redactedCredentialFields: const [],
          revealAvailable: true,
        ),
        RawEvidenceEnvelope(
          envelopeId: 'raw-preview-transform-request-$exchangeId',
          layer: 'transform_request_input',
          scopeKind: 'managed_run',
          scopeId: 'run-preview-$exchangeId',
          exchangeId: exchangeId,
          attemptId: 'attempt-preview-$exchangeId',
          observedAt: observed.add(const Duration(milliseconds: 1)),
          expiresAt: observed.add(const Duration(days: 30)),
          method: 'POST',
          path: '/v1/messages',
          contentType: 'application/json',
          representation: 'message_transform_input',
          headerCount: 1,
          trailerCount: 0,
          bodyBytes: requestBody.length,
          bodySha256: crypto.sha256.convert(requestBody).toString(),
          digestScope: 'full_body',
          payloadState: 'captured',
          redactedCredentialFields: const [],
          revealAvailable: true,
        ),
        RawEvidenceEnvelope(
          envelopeId: 'raw-preview-client-response-$exchangeId',
          layer: 'client_downstream',
          scopeKind: 'managed_run',
          scopeId: 'run-preview-$exchangeId',
          exchangeId: exchangeId,
          attemptId: 'attempt-preview-$exchangeId',
          observedAt: observed.add(const Duration(milliseconds: 3)),
          expiresAt: observed.add(const Duration(days: 30)),
          statusCode: 200,
          contentType: 'application/json',
          headerCount: 1,
          trailerCount: 0,
          bodyBytes: clientResponseBody.length,
          bodySha256: crypto.sha256.convert(clientResponseBody).toString(),
          digestScope: 'full_body',
          payloadState: 'captured',
          redactedCredentialFields: const [],
          revealAvailable: true,
        ),
        RawEvidenceEnvelope(
          envelopeId: 'raw-preview-transform-response-$exchangeId',
          layer: 'transform_response_input',
          scopeKind: 'managed_run',
          scopeId: 'run-preview-$exchangeId',
          exchangeId: exchangeId,
          attemptId: 'attempt-preview-$exchangeId',
          observedAt: observed.add(const Duration(milliseconds: 2)),
          expiresAt: observed.add(const Duration(days: 30)),
          statusCode: 200,
          contentType: 'application/json',
          representation: 'message_transform_input',
          headerCount: 1,
          trailerCount: 0,
          bodyBytes: responseBody.length,
          bodySha256: crypto.sha256.convert(responseBody).toString(),
          digestScope: 'full_body',
          payloadState: 'captured',
          redactedCredentialFields: const [],
          revealAvailable: true,
        ),
      ],
      recovery: const RawEvidenceRecovery(
        recoveredUncleanWriters: 0,
        purgedExpiredEnvelopes: 0,
        maximumPossibleLossMs: 0,
      ),
      writer: const RawEvidenceWriter(
        state: 'active',
        admittedRecords: 6,
        durableWatermark: 6,
        queueRecords: 0,
        queueBytes: 0,
        lastFailure: null,
        maximumUnflushedTimeMs: 250,
      ),
    );
  }

  @override
  Future<ToolResultPage> toolResults(
    String exchangeId,
    String callId, {
    String? cursor,
  }) async => const ToolResultPage(items: []);

  @override
  Future<RevealedRawEvidence> revealRawEvidence({
    required String envelopeId,
  }) async {
    _requireOpen();
    const requestPrefix = 'raw-preview-transform-request-';
    const responsePrefix = 'raw-preview-transform-response-';
    const providerResponsePrefix = 'raw-preview-provider-response-';
    const clientResponsePrefix = 'raw-preview-client-response-';
    const clientPrefix = 'raw-preview-client-';
    const rawPrefix = 'raw-preview-';
    if (!envelopeId.startsWith(rawPrefix)) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_control_request',
        messageKey: 'error.invalid_control_request',
      );
    }
    final exchangeId = envelopeId.startsWith(requestPrefix)
        ? envelopeId.substring(requestPrefix.length)
        : envelopeId.startsWith(responsePrefix)
        ? envelopeId.substring(responsePrefix.length)
        : envelopeId.startsWith(providerResponsePrefix)
        ? envelopeId.substring(providerResponsePrefix.length)
        : envelopeId.startsWith(clientResponsePrefix)
        ? envelopeId.substring(clientResponsePrefix.length)
        : envelopeId.startsWith(clientPrefix)
        ? envelopeId.substring(clientPrefix.length)
        : envelopeId.substring(rawPrefix.length);
    final page = await rawEvidence(exchangeId);
    final envelope = page.items.firstWhere(
      (candidate) => candidate.envelopeId == envelopeId,
    );
    final transformInput = envelope.layer.startsWith('transform_');
    final body = switch (envelope.layer) {
      'provider_egress' =>
        '{"model":"claude-sonnet-4-5-20250929","stream":true}',
      'provider_response' =>
        '{"type":"message","content":[{"type":"text","text":"sample"}]}',
      'transform_response_input' =>
        '{"type":"message","content":[{"type":"text","text":"sample"}]}',
      'client_downstream' =>
        '{"type":"message","content":[{"type":"text","text":"sample (filtered)"}]}',
      _ => '{"model":"claude-sonnet-4-5","stream":true}',
    };
    return RevealedRawEvidence(
      envelope: envelope,
      headers: transformInput
          ? const [
              RawHeaderField(
                name: 'Content-Type',
                values: ['application/json'],
                redacted: [],
              ),
            ]
          : const [
              // The real product stores no recognized credential header
              // value, so the fixture shows the retained digest evidence.
              RawHeaderField(
                name: 'Authorization',
                values: [],
                redacted: [
                  RawRedactedValue(
                    digest:
                        'b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3'
                        'b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3',
                    bytes: 108,
                  ),
                ],
              ),
              RawHeaderField(
                name: 'Content-Type',
                values: ['application/json'],
                redacted: [],
              ),
            ],
      trailers: const [],
      body: Uint8List.fromList(utf8.encode(body)),
      frames: const [],
    );
  }

  @override
  Future<RetainedImagePreview> previewRawImage({
    required String envelopeId,
    required String fingerprint,
  }) async {
    throw const ControlProblem(
      status: 410,
      reasonCode: 'image_unavailable',
      messageKey: 'reader.image_unavailable',
    );
  }

  List<ActivityRecord> _allPreviewActivities() {
    final values = _captures.values
        .expand(_previewActivitiesFor)
        .toList(growable: false);
    values.sort((left, right) => right.occurredAt.compareTo(left.occurredAt));
    return values;
  }

  List<ActivityRecord> _previewActivitiesFor(CaptureRecord capture) {
    final assignment = _assignments[capture.key]!;
    final environment = _environments
        .where((candidate) => candidate.id == assignment.environmentId)
        .first;
    final route = environment.routes.firstOrNull;
    final account = route == null
        ? null
        : _accounts
              .where(
                (candidate) =>
                    candidate.id == route.accountPolicy.fixedAccountId,
              )
              .firstOrNull;
    final count = _exchangeCount(capture);
    final values = List.generate(count, (index) {
      final reasonCode = switch (index) {
        214 || 215 => 'provider_status_rejected',
        216 => 'provider_transport_failed',
        217 => 'unsupported_client_input',
        218 => 'provider_response_idle',
        205 when capture.id == 'run-1' => 'message_transform_blocked',
        _ => null,
      };
      final providerStatus = switch (index) {
        214 => 401,
        215 => 429,
        _ => 0,
      };
      // A few requests in the first preview session were touched by scripts,
      // so the request ledger has something to show.
      final scripts = capture.id != 'run-1'
          ? const <ScriptOutcome>[]
          : switch (index) {
              197 || 209 || 211 => const [
                ScriptOutcome(
                  scriptId: 'transform.mask-secrets',
                  revision: 4,
                  name: 'Mask secrets',
                  stage: 'request',
                  outcome: 'changed',
                  blockReason: null,
                  applications: 1,
                  changed: 1,
                  headersChanged: false,
                  bodyChanged: true,
                  bytesBefore: 4812,
                  bytesAfter: 4770,
                ),
              ],
              205 => const [
                ScriptOutcome(
                  scriptId: 'transform.mask-secrets',
                  revision: 4,
                  name: 'Mask secrets',
                  stage: 'request',
                  outcome: 'unchanged',
                  blockReason: null,
                  applications: 1,
                  changed: 0,
                  headersChanged: false,
                  bodyChanged: false,
                  bytesBefore: 2210,
                  bytesAfter: 2210,
                ),
                ScriptOutcome(
                  scriptId: 'transform.block-dangerous-commands',
                  revision: 2,
                  name: 'Block dangerous commands',
                  stage: 'request',
                  outcome: 'blocked',
                  blockReason: 'destructive-command',
                  applications: 1,
                  changed: 0,
                  headersChanged: false,
                  bodyChanged: false,
                  bytesBefore: 2210,
                  bytesAfter: 2210,
                ),
              ],
              _ => const <ScriptOutcome>[],
            };
      final succeeded = reasonCode == null;
      // A fresh run's first request is the prompt someone just typed.
      final toolCall =
          index % 4 == 0 && !_exchangeCounts.containsKey(capture.id);
      final conversation = _previewConversation(capture, index);
      return ActivityRecord(
        scripts: scripts,
        contentAvailable: _retainConversationBodies,
        id: '${capture.id}-exchange-${index + 1}',
        occurredAt: _now.subtract(Duration(minutes: (count - 1 - index) * 4)),
        title: toolCall ? 'Tool-assisted request' : 'Agent exchange',
        // The newest of many requests is still streaming; a single first
        // request has already completed.
        status: _retainConversationBodies && index == count - 1 && count > 1
            ? 'pending'
            : succeeded
            ? 'succeeded'
            : 'failed',
        reasonCode: reasonCode,
        providerStatus: providerStatus,
        requestPreview: !_retainConversationBodies
            ? null
            : ActivityRequestPreview(
                kind: toolCall ? 'tool_call' : 'text',
                text: toolCall ? 'workspace.read' : _previewPrompt(index),
                truncated: false,
              ),
        source: ActivitySourceRef(
          kind: capture.isManual ? 'manual_proxy' : 'capture_run',
          displayName: capture.displayName,
          recognition: capture.managedRun?.recognition ?? 'configured',
        ),
        conversation: conversation,
        environment: FrozenEnvironmentRef(
          id: environment.id,
          revision: environment.revision,
          digest: environment.digest,
          clientEndpointId:
              environment.clientEndpoints.firstOrNull?.id ?? 'transparent',
          clientEndpointRevision: 1,
          protocolPlanId:
              environment
                  .clientEndpoints
                  .firstOrNull
                  ?.protocolPlans
                  .firstOrNull
                  ?.id ??
              'transparent',
          protocolPlanRevision: 1,
          routeId: route?.id ?? 'client-passthrough',
          routeRevision: 1,
          accountId: account?.id,
          accountRevision: account?.revision,
          credentialEpoch: account?.credentialEpoch,
        ),
        parentRefs: ActivityParentRefs(
          exchangeId: '${capture.id}-exchange-${index + 1}',
          captureRunId: capture.captureRunId,
          manualCaptureId: capture.isManual ? capture.id : null,
          connectionId: 'connection-${index % 18 + 1}',
        ),
      );
    });
    values.sort((left, right) => right.occurredAt.compareTo(left.occurredAt));
    return values;
  }

  ActivityConversationRef _previewConversation(
    CaptureRecord capture,
    int index,
  ) {
    final exchangeId = '${capture.id}-exchange-${index + 1}';
    if (capture.isManual) {
      return ActivityConversationRef(
        id: 'exchange:$exchangeId',
        displayName: null,
        kind: 'isolated_exchange',
        evidence: 'exchange_boundary',
        actor: null,
      );
    }
    if (capture.id == 'run-1' && index % 17 == 5) {
      return ActivityConversationRef(
        id: 'exchange:$exchangeId',
        displayName: null,
        kind: 'isolated_subagent',
        evidence: 'client_asserted_subagent',
        actor: null,
      );
    }
    if (capture.id == 'run-1' && index % 13 == 3) {
      final identity = _previewClientIdentity(
        capture,
        index,
        actorId: '/root/reviewer',
        actorLabel: 'reviewer',
      );
      return ActivityConversationRef(
        id: '${_previewClientSessionProjectionPrefix(identity)}:agent:${_previewConversationProjectionDigest('/root/reviewer')}',
        displayName: 'reviewer',
        kind: 'agent',
        evidence: 'explicit_actor',
        actor: '/root/reviewer',
        clientIdentity: identity,
      );
    }
    if (capture.id == 'run-2') {
      final identity = _previewClientIdentity(capture, index);
      final threadId = identity.protocolIds
          .where((value) => value.name == 'codex.thread_id')
          .first
          .value;
      return ActivityConversationRef(
        id: '${_previewClientSessionProjectionPrefix(identity)}:thread:${_previewConversationProjectionDigest(threadId)}:main',
        displayName: capture.displayName,
        kind: 'main',
        evidence: 'explicit_session',
        actor: null,
        clientIdentity: identity,
      );
    }
    final identity = _previewClientIdentity(capture, index);
    return ActivityConversationRef(
      id: '${_previewClientSessionProjectionPrefix(identity)}:main',
      displayName: capture.displayName,
      kind: 'main',
      evidence: 'explicit_session',
      actor: null,
      clientIdentity: identity,
    );
  }

  String _previewClientSessionProjectionPrefix(AgentClientIdentity identity) =>
      'client_session:${identity.client}:${_previewConversationProjectionDigest(identity.sessionId)}';

  String _previewConversationProjectionDigest(String value) => base64Url
      .encode(crypto.sha256.convert(utf8.encode(value)).bytes)
      .replaceAll('=', '');

  AgentClientIdentity _previewClientIdentity(
    CaptureRecord capture,
    int index, {
    String? actorId,
    String? actorLabel,
  }) {
    final client = capture.managedRun?.executableLabel == 'codex'
        ? 'codex'
        : 'claude';
    final sessionVariant = capture.id == 'run-2'
        ? (index < 12 ? 'primary' : 'resumed')
        : null;
    final sessionId = sessionVariant == null
        ? '$client-session-${capture.id}'
        : '$client-session-${capture.id}-$sessionVariant';
    final responseId = 'response-${capture.id}-exchange-${index + 1}';
    final exchangeCount = _exchangeCount(capture);
    final observedAt = _now.subtract(
      Duration(minutes: (exchangeCount - 1 - index) * 4),
    );
    if (client == 'codex') {
      final threadId =
          actorId ??
          'codex-thread-${capture.id}${sessionVariant == null ? '' : '-$sessionVariant'}';
      return AgentClientIdentity(
        client: client,
        sessionId: sessionId,
        sessionResumable: true,
        actorId: actorId == null ? null : threadId,
        actorLabel: actorLabel,
        actorType: actorId == null ? null : 'reviewer',
        actorIsSubagent: actorId != null,
        providerResponseId: responseId,
        providerMessageId: null,
        source: 'client_local_state',
        confidence: 'exact',
        observedAt: observedAt,
        protocolIds: [
          AgentClientEvidenceValue(
            name: 'codex.call_id',
            value: 'call-${capture.id}-${index + 1}',
          ),
          AgentClientEvidenceValue(
            name: 'codex.response_item_id',
            value: 'item-${capture.id}-${index + 1}',
          ),
          AgentClientEvidenceValue(name: 'codex.session_id', value: sessionId),
          AgentClientEvidenceValue(name: 'codex.thread_id', value: threadId),
          AgentClientEvidenceValue(
            name: 'codex.turn_id',
            value: 'turn-${capture.id}-${index + 1}',
          ),
        ],
        attributes: const [
          AgentClientEvidenceValue(
            name: 'codex.cli_version',
            value: '0.101.0-preview',
          ),
          AgentClientEvidenceValue(
            name: 'codex.originator',
            value: 'codex_cli_rs',
          ),
        ],
      );
    }
    return AgentClientIdentity(
      client: client,
      sessionId: sessionId,
      sessionResumable: true,
      actorId: actorId,
      actorLabel: actorLabel,
      actorType: actorId == null ? null : 'reviewer',
      actorIsSubagent: actorId != null,
      providerResponseId: responseId,
      providerMessageId: responseId,
      source: 'client_local_state',
      confidence: 'exact',
      observedAt: observedAt,
      protocolIds: [
        AgentClientEvidenceValue(
          name: 'claude.event_uuid',
          value: 'event-${capture.id}-${index + 1}',
        ),
        AgentClientEvidenceValue(
          name: 'claude.request_id',
          value: 'request-${capture.id}-${index + 1}',
        ),
      ],
      attributes: const [
        AgentClientEvidenceValue(name: 'claude.skill', value: 'code-review'),
      ],
    );
  }

  @override
  Future<List<ApprovalRecord>> pendingApprovals() async {
    _requireOpen();
    if (!_seedConfiguration) return const [];
    return _approval.state == 'pending' ? [_approval] : const [];
  }

  @override
  Future<List<ApprovalRecord>> decidedApprovals() async {
    _requireOpen();
    if (!_seedConfiguration) return const [];
    ApprovalRecord past(
      String id,
      String host,
      String state,
      Duration ago, {
      String? scope,
      String? reason,
    }) => ApprovalRecord(
      id: id,
      revision: 2,
      kind: 'network_ask',
      state: state,
      risk: _pendingApproval.risk,
      titleKey: _pendingApproval.titleKey,
      summaryKey: _pendingApproval.summaryKey,
      aggregateKey: 'network:$host:443',
      exchangeId: null,
      environmentId: null,
      environmentRevision: null,
      environmentDigest: null,
      routeId: null,
      routeRevision: null,
      target: ApprovalTarget(host: host, port: 443),
      subjectRefs: _pendingApproval.subjectRefs,
      subjectLabels: ['$host:443'],
      requestCount: 1,
      waiterCount: 1,
      choices: _pendingApproval.choices,
      createdAt: _now.subtract(ago + const Duration(seconds: 20)),
      expiresAt: _now.subtract(ago - const Duration(minutes: 5)),
      resolvedAt: _now.subtract(ago),
      decision: switch (state) {
        'allowed' => 'allow-once',
        'denied' => 'deny',
        _ => null,
      },
      decisionScope: scope,
      terminalReason: reason,
    );

    return [
      if (_approval.state != 'pending') _approval,
      past(
        'approval-past-npm',
        'registry.npmjs.org',
        'allowed',
        const Duration(minutes: 6),
        scope: 'request',
      ),
      past(
        'approval-past-telemetry',
        'telemetry.example.net',
        'denied',
        const Duration(minutes: 31),
        scope: 'host_port',
        reason: 'user_denied',
      ),
      past(
        'approval-past-pypi',
        'pypi.org',
        'expired',
        const Duration(hours: 1),
        reason: 'approval_expired',
      ),
    ];
  }

  @override
  Future<ScriptActivity> scriptActivity({int days = 7}) async {
    _requireOpen();
    final since = _now.subtract(Duration(days: days));
    if (!_seedConfiguration) {
      return ScriptActivity(
        since: since,
        coveredFrom: since,
        generatedAt: _now,
        requests: _allPreviewActivities().length,
        truncated: false,
        scripts: const [],
      );
    }
    // Matches the script outcomes on the first preview session's requests.
    return ScriptActivity(
      since: since,
      coveredFrom: since,
      generatedAt: _now,
      requests: 224,
      truncated: false,
      scripts: const [
        ScriptTally(
          scriptId: 'transform.block-dangerous-commands',
          name: 'Block dangerous commands',
          revision: 2,
          requests: 1,
          changed: 0,
          blocked: 1,
          failed: 0,
          blockReasons: [(reason: 'destructive-command', count: 1)],
        ),
        ScriptTally(
          scriptId: 'transform.mask-secrets',
          name: 'Mask secrets',
          revision: 4,
          requests: 4,
          changed: 3,
          blocked: 0,
          failed: 0,
          blockReasons: [],
        ),
      ],
    );
  }

  @override
  Future<NetworkData> loadNetwork() async {
    _requireOpen();
    return NetworkData(
      approvals: await pendingApprovals(),
      connections: await connections(limit: 10),
      egressAttempts: await egressAttempts(limit: 10),
      rules: _rules,
    );
  }

  @override
  Future<RuntimeServerAccess> serverAccess() async {
    _requireOpen();
    return _serverAccess;
  }

  // Preview behaves like a Server reached from a browser at this address.
  static const _previewClientAddress = '198.51.100.23';
  int _ipAllowlistRevision = 0;
  List<String> _ipAllowlist = const [];
  DateTime? _ipAllowlistUpdatedAt;

  ServerIpAllowlist get _ipAllowlistView => ServerIpAllowlist(
    revision: _ipAllowlistRevision,
    ranges: _ipAllowlist,
    maxRanges: _previewMaxAllowlist,
    updatedAt: _ipAllowlistUpdatedAt,
    clientAddress: _previewClientAddress,
    refusedCount: 12,
    lastRefusedAddress: '203.0.113.77',
    lastRefusedAt: _now.subtract(const Duration(minutes: 7)),
    trustedProxies: const [],
  );

  @override
  Future<ServerIpAllowlist> serverIpAllowlist() async {
    _requireOpen();
    return _ipAllowlistView;
  }

  @override
  Future<ServerIpAllowlist> replaceServerIpAllowlist({
    required int revision,
    required List<String> ranges,
  }) async {
    _requireOpen();
    if (ranges.length > _previewMaxAllowlist) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'ip_allowlist_too_long',
        messageKey: 'error.ip_allowlist_too_long',
        maxEntries: _previewMaxAllowlist,
      );
    }
    final networks = <_PreviewNetwork>[];
    for (final (index, raw) in ranges.indexed) {
      final (network, reason, suggestion) = _PreviewNetwork.parse(raw);
      if (network == null) {
        throw ControlProblem(
          status: 422,
          reasonCode: 'ip_allowlist_entry_invalid',
          messageKey: 'error.ip_allowlist_entry_invalid',
          entry: index,
          reason: reason,
          suggestion: suggestion,
        );
      }
      if (!networks.any((known) => known.text == network.text)) {
        networks.add(network);
      }
    }
    final client = _PreviewNetwork.parse(_previewClientAddress).$1!;
    if (networks.isNotEmpty &&
        !networks.any((network) => network.contains(client))) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'ip_allowlist_excludes_requester',
        messageKey: 'error.ip_allowlist_excludes_requester',
        clientAddress: _previewClientAddress,
      );
    }
    if (revision != _ipAllowlistRevision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'ip_allowlist_conflict',
        messageKey: 'error.ip_allowlist_conflict',
      );
    }
    _ipAllowlistRevision += 1;
    _ipAllowlist = List.unmodifiable(networks.map((network) => network.text));
    _ipAllowlistUpdatedAt = _now;
    return _ipAllowlistView;
  }

  @override
  Future<RuntimeRootCertificate> runtimeRootCA() async {
    _requireOpen();
    throw UnsupportedError('preview Runtime Root CA unavailable');
  }

  @override
  Future<List<RuntimeUser>> runtimeUsers() async {
    _requireOpen();
    return List.unmodifiable(_runtimeUsers);
  }

  @override
  Future<RuntimeUsageReport> runtimeUsage(RuntimeUsageQuery query) async {
    _requireOpen();
    query.toQueryParameters();
    if (query.filters['exchange'] case final id?) {
      final activity = _allPreviewActivities()
          .where((a) => a.id == id)
          .firstOrNull;
      final observed = activity != null && activity.status != 'pending';
      final response = activity == null
          ? null
          : _previewExchange(activity, 'incremental').content.response;
      final calls = observed ? 1 : 0;
      RuntimeTokenAggregate field(ExchangeUsageValue? value) =>
          RuntimeTokenAggregate(
            tokens: observed && value?.known == true ? value!.tokens! : 0,
            knownCalls: observed && value?.known == true ? 1 : 0,
            unknownCalls: observed && value?.known != true ? 1 : 0,
          );
      final tokens = RuntimeTokenUsage(
        inputUncached: field(response?.usage.inputUncached),
        cacheWrite: field(response?.usage.cacheWrite),
        cacheRead: field(response?.usage.cacheRead),
        output: field(response?.usage.output),
        reasoning: field(response?.usage.reasoning),
      );
      // This class is only the explicit Preview backend, never live pricing.
      final cost = RuntimeCostEstimate(
        nanoUsd: observed && response != null ? 4500000 : 0,
        pricedCalls: observed && response != null ? 1 : 0,
        unpricedCalls: observed && response == null ? 1 : 0,
      );
      final total = RuntimeUsageGroup(
        id: 'all',
        label: 'all',
        agentApiCalls: calls,
        succeeded: observed && activity.status == 'succeeded' ? 1 : 0,
        failed: observed && activity.status == 'failed' ? 1 : 0,
        canceled: observed && activity.status == 'canceled' ? 1 : 0,
        tokens: tokens,
        cost: cost,
      );
      final date = DateTime.parse(
        query.until,
      ).subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
      return RuntimeUsageReport(
        generatedAt: _now,
        period: RuntimeUsagePeriod(
          from: query.from,
          until: query.until,
          timeZone: query.timeZone,
        ),
        snapshot: List.filled(64, 'a').join(),
        collection: _usageCollection,
        pricing: RuntimePricingInfo(state: 'ready', updatedAt: _now),
        total: total,
        filters: query.filters,
        days: !observed
            ? const []
            : [
                RuntimeDayUsage(
                  date: date,
                  agentApiCalls: calls,
                  succeeded: total.succeeded,
                  failed: total.failed,
                  canceled: total.canceled,
                  modelUnavailableCalls: response == null ? 1 : 0,
                  tokens: tokens,
                  cost: cost,
                ),
              ],
      );
    }
    if (!_seedConfiguration) return _emptyUsageReport(query);
    const cost = RuntimeCostEstimate(
      nanoUsd: 46035000,
      pricedCalls: 18,
      partialCalls: 2,
    );
    const tokens = RuntimeTokenUsage(
      inputUncached: RuntimeTokenAggregate(
        tokens: 25864,
        knownCalls: 18,
        unknownCalls: 0,
      ),
      cacheWrite: RuntimeTokenAggregate(
        tokens: 0,
        knownCalls: 0,
        unknownCalls: 18,
      ),
      cacheRead: RuntimeTokenAggregate(
        tokens: 4200,
        knownCalls: 16,
        unknownCalls: 2,
      ),
      output: RuntimeTokenAggregate(
        tokens: 1318,
        knownCalls: 18,
        unknownCalls: 0,
      ),
      reasoning: RuntimeTokenAggregate(
        tokens: 0,
        knownCalls: 0,
        unknownCalls: 18,
      ),
    );

    RuntimeUsageGroup makeGroup(
      String id,
      String label,
      String dimension, {
      String evidence = '',
    }) => RuntimeUsageGroup(
      id: id,
      label: label,
      dimension: dimension,
      evidence: evidence,
      agentApiCalls: 18,
      succeeded: 16,
      failed: 2,
      canceled: 0,
      tokens: tokens,
      cost: cost,
    );
    final callerKind = _runtimeUsers.isEmpty ? 'local' : 'member';
    final grouped = query.groupBy.isNotEmpty;
    final claudeTokens = const RuntimeTokenUsage(
      inputUncached: RuntimeTokenAggregate(
        tokens: 9420,
        knownCalls: 6,
        unknownCalls: 0,
      ),
      cacheWrite: RuntimeTokenAggregate(
        tokens: 3840,
        knownCalls: 6,
        unknownCalls: 0,
      ),
      cacheRead: RuntimeTokenAggregate(
        tokens: 2400,
        knownCalls: 6,
        unknownCalls: 0,
      ),
      output: RuntimeTokenAggregate(
        tokens: 640,
        knownCalls: 6,
        unknownCalls: 0,
      ),
      reasoning: RuntimeTokenAggregate(
        tokens: 0,
        knownCalls: 0,
        unknownCalls: 6,
      ),
    );
    final codexTokens = const RuntimeTokenUsage(
      inputUncached: RuntimeTokenAggregate(
        tokens: 16444,
        knownCalls: 12,
        unknownCalls: 0,
      ),
      cacheWrite: RuntimeTokenAggregate(
        tokens: 0,
        knownCalls: 0,
        unknownCalls: 12,
      ),
      cacheRead: RuntimeTokenAggregate(
        tokens: 1800,
        knownCalls: 10,
        unknownCalls: 2,
      ),
      output: RuntimeTokenAggregate(
        tokens: 678,
        knownCalls: 12,
        unknownCalls: 0,
      ),
      reasoning: RuntimeTokenAggregate(
        tokens: 0,
        knownCalls: 0,
        unknownCalls: 12,
      ),
    );
    const claudeCost = RuntimeCostEstimate(
      nanoUsd: 31200000,
      pricedCalls: 6,
      partialCalls: 0,
    );
    const codexCost = RuntimeCostEstimate(
      nanoUsd: 14835000,
      pricedCalls: 12,
      partialCalls: 2,
    );
    final groups = switch (query.groupBy) {
      'project' => [
        makeGroup(
          'project-one',
          'vibe-agi/vibermate',
          'project',
          evidence: 'remote',
        ),
      ],
      'branch' => [
        makeGroup('branch:main', 'main', 'branch', evidence: 'launch_snapshot'),
      ],
      'caller' => [makeGroup('alice', 'alice', 'caller', evidence: callerKind)],
      'model' => [makeGroup('gpt-5', 'gpt-5', 'model')],
      'profile' => [makeGroup('general', 'General', 'profile')],
      'account' => [makeGroup('team-dev', 'team-dev', 'account')],
      'source' => [makeGroup(callerKind, callerKind, 'source')],
      'client' => [
        RuntimeUsageGroup(
          id: 'codex',
          label: 'Codex',
          dimension: 'client',
          agentApiCalls: 12,
          succeeded: 10,
          failed: 2,
          canceled: 0,
          tokens: codexTokens,
          cost: codexCost,
        ),
        RuntimeUsageGroup(
          id: 'claude',
          label: 'Claude Code',
          dimension: 'client',
          agentApiCalls: 6,
          succeeded: 6,
          failed: 0,
          canceled: 0,
          tokens: claudeTokens,
          cost: claudeCost,
        ),
      ],
      _ => [makeGroup('all', 'All', '')],
    };
    if (grouped && groups.length > 1) {
      groups.sort((left, right) {
        if (query.sortBy == 'cost') {
          final leftPriced = left.cost.pricedCalls > 0;
          final rightPriced = right.cost.pricedCalls > 0;
          if (leftPriced != rightPriced) return leftPriced ? -1 : 1;
          if (left.cost.nanoUsd != right.cost.nanoUsd) {
            return right.cost.nanoUsd.compareTo(left.cost.nanoUsd);
          }
        }
        if (left.agentApiCalls != right.agentApiCalls) {
          return right.agentApiCalls.compareTo(left.agentApiCalls);
        }
        return left.id.compareTo(right.id);
      });
    }
    final group = groups.first;
    final date = DateTime.parse(
      query.until,
    ).subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
    return RuntimeUsageReport(
      generatedAt: _now,
      period: RuntimeUsagePeriod(
        from: query.from,
        until: query.until,
        timeZone: query.timeZone,
      ),
      snapshot: List.filled(64, 'a').join(),
      collection: _usageCollection,
      pricing: RuntimePricingInfo(state: 'ready', updatedAt: _now),
      total: grouped ? null : group,
      dimension: query.groupBy,
      filters: query.filters,
      days: grouped
          ? const []
          : [
              RuntimeDayUsage(
                date: date,
                agentApiCalls: 18,
                succeeded: 16,
                failed: 2,
                canceled: 0,
                modelUnavailableCalls: 0,
                tokens: tokens,
                cost: cost,
              ),
            ],
      groups: grouped ? groups : const [],
    );
  }

  RuntimeUsageReport _emptyUsageReport(RuntimeUsageQuery query) {
    const none = RuntimeTokenAggregate(
      tokens: 0,
      knownCalls: 0,
      unknownCalls: 0,
    );
    final grouped = query.groupBy.isNotEmpty;
    return RuntimeUsageReport(
      generatedAt: _now,
      period: RuntimeUsagePeriod(
        from: query.from,
        until: query.until,
        timeZone: query.timeZone,
      ),
      snapshot: List.filled(64, 'a').join(),
      collection: _usageCollection,
      pricing: RuntimePricingInfo(state: 'ready', updatedAt: _now),
      total: grouped
          ? null
          : const RuntimeUsageGroup(
              id: 'all',
              label: 'All',
              agentApiCalls: 0,
              succeeded: 0,
              failed: 0,
              canceled: 0,
              tokens: RuntimeTokenUsage(
                inputUncached: none,
                cacheWrite: none,
                cacheRead: none,
                output: none,
                reasoning: none,
              ),
              cost: RuntimeCostEstimate(),
            ),
      dimension: query.groupBy,
      filters: query.filters,
      days: const [],
      groups: const [],
    );
  }

  @override
  Future<RuntimeUser> createRuntimeUser({
    required String username,
    required String password,
  }) async {
    _requireOpen();
    if (username.isEmpty ||
        password.length < 8 ||
        _runtimeUsers.any((user) => user.username == username)) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_runtime_user',
        messageKey: 'error.invalid_runtime_user',
      );
    }
    final now = DateTime.now().toUtc();
    final role = _runtimeUsers.any((user) => user.owner) ? 'member' : 'owner';
    final created = RuntimeUser(
      id: 'user.preview.${_runtimeUsers.length + 1}',
      username: username,
      state: 'active',
      role: role,
      createdAt: now,
      updatedAt: now,
    );
    _runtimeUsers.add(created);
    return created;
  }

  @override
  Future<RuntimeUser> setRuntimeUserEnabled(
    String userId, {
    required bool enabled,
  }) async {
    _requireOpen();
    final index = _runtimeUsers.indexWhere((user) => user.id == userId);
    if (index < 0) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'runtime_user_not_found',
        messageKey: 'error.runtime_user_not_found',
      );
    }
    final current = _runtimeUsers[index];
    final updated = RuntimeUser(
      id: current.id,
      username: current.username,
      state: enabled ? 'active' : 'disabled',
      role: current.role,
      createdAt: current.createdAt,
      updatedAt: DateTime.now().toUtc(),
      allowedEnvironmentIds: current.allowedEnvironmentIds,
      dailyAgentApiCallWarning: current.dailyAgentApiCallWarning,
      dailyTokenWarning: current.dailyTokenWarning,
    );
    _runtimeUsers[index] = updated;
    return updated;
  }

  @override
  Future<RuntimeUser> replaceRuntimeUserPassword({
    required String userId,
    required String password,
  }) async {
    _requireOpen();
    final index = _runtimeUsers.indexWhere((user) => user.id == userId);
    if (index < 0 || password.length < 8) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_runtime_user_password',
        messageKey: 'error.invalid_runtime_user_password',
      );
    }
    final current = _runtimeUsers[index];
    if (!current.active) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'runtime_user_disabled',
        messageKey: 'error.runtime_user_disabled',
      );
    }
    final updated = RuntimeUser(
      id: current.id,
      username: current.username,
      state: current.state,
      createdAt: current.createdAt,
      updatedAt: DateTime.now().toUtc(),
      role: current.role,
      allowedEnvironmentIds: current.allowedEnvironmentIds,
      dailyAgentApiCallWarning: current.dailyAgentApiCallWarning,
      dailyTokenWarning: current.dailyTokenWarning,
    );
    _runtimeUsers[index] = updated;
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
    _requireOpen();
    final index = _runtimeUsers.indexWhere((user) => user.id == userId);
    if (index < 0 ||
        allEnvironments && allowedEnvironmentIds.isNotEmpty ||
        allowedEnvironmentIds.length > 128 ||
        allowedEnvironmentIds.toSet().length != allowedEnvironmentIds.length ||
        dailyAgentApiCallWarning < 0 ||
        dailyTokenWarning < 0) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_runtime_user_policy',
        messageKey: 'error.invalid_runtime_user_policy',
      );
    }
    final current = _runtimeUsers[index];
    final updated = RuntimeUser(
      id: current.id,
      username: current.username,
      state: current.state,
      role: current.role,
      createdAt: current.createdAt,
      updatedAt: DateTime.now().toUtc(),
      allEnvironments: allEnvironments,
      allowedEnvironmentIds: List.unmodifiable(
        [...allowedEnvironmentIds]..sort(),
      ),
      dailyAgentApiCallWarning: dailyAgentApiCallWarning,
      dailyTokenWarning: dailyTokenWarning,
    );
    _runtimeUsers[index] = updated;
    return updated;
  }

  @override
  Future<ConnectionPage> connections({String? cursor, int limit = 50}) async {
    _requireOpen();
    final offset = _previewOffset(cursor, 'connections');
    final evidence = _seedConfiguration
        ? _connectionEvidence
        : const <ConnectionRecord>[];
    final end = (offset + limit).clamp(0, evidence.length).toInt();
    return ConnectionPage(
      items: evidence.sublist(offset, end),
      nextCursor: end < evidence.length ? 'connections-$end' : null,
    );
  }

  @override
  Future<EgressAttemptPage> egressAttempts({
    String? cursor,
    int limit = 50,
    String? proxyId,
  }) async {
    _requireOpen();
    final offset = _previewOffset(cursor, 'egress');
    final base = _seedConfiguration
        ? _egressEvidence
        : const <EgressAttemptRecord>[];
    final evidence = (proxyId == null || proxyId.isEmpty)
        ? base
        : base.where((item) => item.proxyId == proxyId).toList(growable: false);
    final end = (offset + limit).clamp(0, evidence.length).toInt();
    return EgressAttemptPage(
      items: evidence.sublist(offset, end),
      nextCursor: end < evidence.length ? 'egress-$end' : null,
    );
  }

  @override
  Future<ApprovalRecord> decideApproval({
    required ApprovalRecord approval,
    required ApprovalChoice choice,
  }) async {
    _requireOpen();
    if (_approval.state != 'pending' ||
        _approval.id != approval.id ||
        _approval.revision != approval.revision ||
        !approval.choices.any(
          (candidate) =>
              candidate.decision == choice.decision &&
              candidate.scope == choice.scope,
        )) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    _approval = ApprovalRecord(
      id: approval.id,
      revision: approval.revision + 1,
      kind: approval.kind,
      state: choice.decision == 'deny' ? 'denied' : 'allowed',
      risk: approval.risk,
      titleKey: approval.titleKey,
      summaryKey: approval.summaryKey,
      aggregateKey: approval.aggregateKey,
      exchangeId: approval.exchangeId,
      environmentId: approval.environmentId,
      environmentRevision: approval.environmentRevision,
      environmentDigest: approval.environmentDigest,
      routeId: approval.routeId,
      routeRevision: approval.routeRevision,
      target: approval.target,
      subjectRefs: approval.subjectRefs,
      subjectLabels: approval.subjectLabels,
      sourceLabels: approval.sourceLabels,
      sessionKeys: approval.sessionKeys,
      requestCount: approval.requestCount,
      waiterCount: approval.waiterCount,
      choices: approval.choices,
      createdAt: approval.createdAt,
      expiresAt: approval.expiresAt,
      resolvedAt: _now,
      decision: choice.decision,
      decisionScope: choice.scope,
      terminalReason: choice.decision == 'deny' ? 'user_denied' : null,
    );
    if (choice.scope == 'host_port' && approval.target != null) {
      final target = approval.target!;
      final decision = choice.decision == 'deny' ? 'deny' : 'allow';
      final remembered = ConnectionRule(
        id: 'remembered.${approval.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '')}',
        priority: 100,
        decision: decision,
        match: 'exact_host_port',
        host: target.host,
        port: target.port,
      );
      final updatedRules = [
        for (final rule in _rules.rules)
          if (!(rule.match == 'exact_host_port' &&
              rule.host == target.host &&
              rule.port == target.port))
            rule,
        remembered,
      ];
      _rules = ConnectionRuleSet(
        revision: _rules.revision + 1,
        rules: List.unmodifiable(updatedRules),
        mode: _rules.mode,
      );
    }
    return _approval;
  }

  @override
  Future<ConnectionRuleSet> replaceConnectionRules({
    required ConnectionRuleSet current,
    required List<ConnectionRule> rules,
    required String mode,
  }) async {
    _requireOpen();
    if (current.revision != _rules.revision) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    _rules = ConnectionRuleSet(
      revision: current.revision + 1,
      rules: List.unmodifiable(rules),
      mode: mode,
    );
    return _rules;
  }

  @override
  Future<ManualCaptureStateTag> manualCaptureState(
    String manualCaptureId,
  ) async {
    _requireOpen();
    final capture = _manualRecords[manualCaptureId];
    if (capture == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'manual_capture_not_found',
        messageKey: 'error.manual_capture_not_found',
      );
    }
    return ManualCaptureStateTag(
      capture: capture,
      stateTag: _tagFor(manualCaptureId),
    );
  }

  @override
  Future<ManualCaptureContext> manualCaptureContext(
    String environmentId,
  ) async {
    _requireOpen();
    final environment = _environments
        .where((candidate) => candidate.id == environmentId)
        .firstOrNull;
    if (environment == null) {
      throw const ControlProblem(
        status: 404,
        reasonCode: 'environment_not_found',
        messageKey: 'error.environment_not_found',
      );
    }
    return _manualContextFor(environment);
  }

  @override
  Future<ManualCaptureGrantStateTag> createManualCapture({
    required ManualCaptureContext context,
    required String displayName,
    required String clientClass,
    required String lifetime,
    int? expiresInSeconds,
  }) async {
    _requireOpen();
    final environment = _environments
        .where((candidate) => candidate.id == context.environmentId)
        .firstOrNull;
    final reviewed = environment == null
        ? null
        : _manualContextFor(environment);
    if (reviewed == null ||
        context.confirmationToken != reviewed.confirmationToken ||
        context.proxyAddress != reviewed.proxyAddress ||
        context.environmentRevision != reviewed.environmentRevision ||
        context.environmentDigest != reviewed.environmentDigest ||
        context.launchAuthorityDigest != reviewed.launchAuthorityDigest) {
      throw const ControlProblem(
        status: 409,
        reasonCode: 'manual_capture_context_stale',
        messageKey: 'error.manual_capture_context_stale',
      );
    }
    final id = 'manual-preview-${_manualRecords.length + 1}';
    final record = ManualCaptureRecord(
      id: id,
      displayName: displayName,
      clientClass: clientClass,
      lifetime: lifetime,
      state: 'active',
      observation: 'waiting_for_traffic',
      createdAt: _now,
      updatedAt: _now,
      expiresAt: lifetime == 'temporary'
          ? _now.add(Duration(seconds: expiresInSeconds!))
          : null,
      lastObservedAt: null,
    );
    _manualRecords[id] = record;
    _manualVersions[id] = 1;
    // A new proxy login has no requests until its app uses the proxy.
    _exchangeCounts[id] = 0;
    _captures['manual_capture:$id'] = CaptureRecord(
      key: 'manual_capture:$id',
      id: id,
      kind: 'manual_capture',
      displayName: displayName,
      state: 'active',
      observation: 'waiting_for_traffic',
      createdAt: _now,
      updatedAt: _now,
      manualCapture: ManualCaptureSummary(
        clientClass: clientClass,
        lifetime: lifetime,
        credentialRevision: 1,
        expiresAt: record.expiresAt,
      ),
    );
    _assignments['manual_capture:$id'] = CaptureAssignment(
      captureKey: 'manual_capture:$id',
      captureId: id,
      captureKind: 'manual_capture',
      environmentId: context.environmentId,
      environmentRevision: context.environmentRevision,
      environmentDigest: context.environmentDigest,
      launchEnvironmentRevision: context.environmentRevision,
      launchEnvironmentDigest: context.environmentDigest,
      revision: 1,
      source: 'manual_create',
      updatedAt: _now,
    );
    return ManualCaptureGrantStateTag(
      grant: _manualGrant(record, context.environmentId),
      stateTag: _tagFor(id),
    );
  }

  @override
  Future<ManualCaptureGrantStateTag> rotateManualCapture(
    ManualCaptureStateTag current,
  ) async {
    _requireOpen();
    final id = current.capture.id;
    final record = _manualRecords[id];
    if (record == null ||
        record.state != 'active' ||
        current.stateTag != _tagFor(id)) {
      throw const ControlProblem(
        status: 412,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    _manualVersions[id] = _manualVersions[id]! + 1;
    final updatedRecord = ManualCaptureRecord(
      id: record.id,
      displayName: record.displayName,
      clientClass: record.clientClass,
      lifetime: record.lifetime,
      state: record.state,
      observation: record.observation,
      createdAt: record.createdAt,
      updatedAt: _now,
      expiresAt: record.expiresAt,
      lastObservedAt: record.lastObservedAt,
    );
    _manualRecords[id] = updatedRecord;
    final aggregate = _captures['manual_capture:$id']!;
    _captures['manual_capture:$id'] = CaptureRecord(
      key: aggregate.key,
      id: aggregate.id,
      kind: aggregate.kind,
      displayName: aggregate.displayName,
      state: aggregate.state,
      observation: aggregate.observation,
      createdAt: aggregate.createdAt,
      updatedAt: _now,
      activityAt: aggregate.activityAt,
      manualCapture: ManualCaptureSummary(
        clientClass: aggregate.manualCapture!.clientClass,
        lifetime: aggregate.manualCapture!.lifetime,
        credentialRevision: _manualVersions[id]!,
        expiresAt: aggregate.manualCapture!.expiresAt,
        lastObservedAt: aggregate.manualCapture!.lastObservedAt,
      ),
    );
    final environmentId = _assignments['manual_capture:$id']!.environmentId;
    return ManualCaptureGrantStateTag(
      grant: _manualGrant(updatedRecord, environmentId),
      stateTag: _tagFor(id),
    );
  }

  @override
  Future<void> revokeManualCapture({
    required String manualCaptureId,
    required String stateTag,
  }) async {
    _requireOpen();
    if (!_manualVersions.containsKey(manualCaptureId) ||
        stateTag != _tagFor(manualCaptureId)) {
      throw const ControlProblem(
        status: 412,
        reasonCode: 'revision_conflict',
        messageKey: 'error.revision_conflict',
      );
    }
    final key = 'manual_capture:$manualCaptureId';
    final capture = _captures[key];
    if (capture == null) return;
    final record = _manualRecords[manualCaptureId]!;
    _manualRecords[manualCaptureId] = ManualCaptureRecord(
      id: record.id,
      displayName: record.displayName,
      clientClass: record.clientClass,
      lifetime: record.lifetime,
      state: 'revoked',
      observation: record.observation,
      createdAt: record.createdAt,
      updatedAt: _now,
      expiresAt: record.expiresAt,
      lastObservedAt: record.lastObservedAt,
    );
    _captures[key] = CaptureRecord(
      key: capture.key,
      id: capture.id,
      kind: capture.kind,
      displayName: capture.displayName,
      state: 'revoked',
      observation: capture.observation,
      createdAt: capture.createdAt,
      updatedAt: _now,
      activityAt: capture.observation == 'observed' ? capture.activityAt : _now,
      manualCapture: capture.manualCapture,
    );
  }

  ExchangeDetail _previewExchange(ActivityRecord activity, String view) {
    const thinkingEvidence = '''Inspect the evidence boundary.
Confirm the client Session identity.
Keep the requested model distinct from the upstream model.
Preserve the provider response model as evidence.
Do not infer a vendor from the model ID.
Read the selected Account transport.
Keep credential values outside the evidence body.
Verify the exact upstream request path.
Observe the first protocol boundary.
Retain the raw provider stream.
Project plaintext Thinking separately.
Keep opaque signatures out of plaintext.
Associate the Turn with its Conversation.
Associate the Conversation with its Session.
Keep Subagent identity explicit.
Do not group by timestamps.
Do not group by display titles.
Keep resume on the same Session.
Check the frozen Environment revision.
Record the terminal outcome.''';
    const firstMultiBlockTail = '''
Evidence line 01
Evidence line 02
Evidence line 03
Evidence line 04
Evidence line 05
Evidence line 06
Evidence line 07
Evidence line 08
Evidence line 09
Evidence line 10
Evidence line 11
Evidence line 12
Evidence line 13
Evidence line 14
Evidence line 15
Evidence line 16''';
    const secondMultiBlockEvidence = '''<environment_context>
  <cwd>/Users/mira/Code/vibermate</cwd>
  <shell>zsh</shell>
  <current_date>2026-08-23</current_date>
  <timezone>Asia/Singapore</timezone>
  <line>06</line>
  <line>07</line>
  <line>08</line>
  <line>09</line>
  <line>10</line>
  <line>11</line>
  <line>12</line>
  <line>13</line>
  <line>14</line>
  <line>15</line>
  <line>16</line>
</environment_context>''';
    final match = RegExp(r'-exchange-(\d+)$').firstMatch(activity.id);
    final index = (int.tryParse(match?.group(1) ?? '1') ?? 1) - 1;
    final checkpoint = index == 0;
    final inherited = checkpoint ? 0 : 2;
    final allMessages = <ExchangeContentMessage>[
      ExchangeContentMessage(
        role: 'system',
        agent: null,
        blocks: [
          _previewTextBlock(
            'You are operating inside ${activity.environment.id}.',
          ),
        ],
      ),
      if (!checkpoint)
        ExchangeContentMessage(
          role: 'user',
          agent: null,
          blocks: [
            _previewTextBlock(
              'Inspect the current workspace.\n\n'
              '```text\n'
              'WRAPPING-CHECK: this intentionally long diagnostic line must wrap inside the message column instead of creating a horizontal scrollbar that hides the remaining evidence.\n'
              '```\n\n'
              'hello${index == 221 ? firstMultiBlockTail : ''}',
            ),
            if (index == 221) _previewTextBlock(secondMultiBlockEvidence),
          ],
        ),
      ExchangeContentMessage(
        role: 'user',
        agent: null,
        blocks: [
          _previewTextBlock(
            index % 4 == 0
                ? 'Read the project notes and summarize the next action.'
                : _previewPrompt(index),
          ),
        ],
      ),
    ];
    final visibleMessages = view == 'full' || checkpoint
        ? allMessages
        : allMessages.skip(inherited).toList(growable: false);
    final toolTurn = index % 4 == 0;
    final terminal = activity.status != 'pending';
    final failed = activity.status == 'failed';
    final rejectedBeforeUpstream =
        activity.reasonCode == 'unsupported_client_input';
    final transportFailure = activity.reasonCode == 'provider_transport_failed';
    final providerRejected = activity.reasonCode == 'provider_status_rejected';
    final agentTurn = activity.source.displayName == 'Codex' && index >= 20;
    final routeId = activity.routeId ?? '';
    final attempt = EgressAttemptRecord(
      sequence: 1,
      id: 'egress-${activity.id}',
      connectionId: activity.parentRefs.connectionId,
      purpose: 'provider_attempt',
      payloadClass: 'client_semantic',
      parentKind: 'upstream_attempt',
      parentId: 'attempt-${activity.id}',
      exchangeId: activity.id,
      caller: 'core',
      callerId: null,
      targetOrigin: routeId.contains('openai')
          ? 'https://api.openai.com'
          : routeId.contains('orbit')
          ? 'https://tokyo.orbitrelay.example'
          : 'https://api.anthropic.com',
      authority: 'environment',
      policyId: 'egress.${activity.environmentId}',
      policyRevision: 1,
      accountId: 'account.work',
      accountSettingsRevision: 4,
      proxyRevision: 1,
      ruleId: null,
      proxyId: 'profile.direct',
      reusedTransport: index.isEven,
      startedAt: activity.occurredAt,
      terminal: terminal,
      outcome: terminal ? (failed ? 'failed' : 'completed') : null,
      errorClass: failed
          ? transportFailure
                ? 'connection_failed'
                : providerRejected
                ? 'provider_status'
                : 'provider_timeout'
          : null,
      bytesOut: 420 + index * 7,
      bytesIn: providerRejected
          ? 128
          : failed
          ? 0
          : 1280 + index * 17,
      completedAt: terminal
          ? activity.occurredAt.add(const Duration(milliseconds: 840))
          : null,
    );
    final response = terminal && !failed
        ? ExchangeResponse(
            id: 'response-${activity.id}',
            requestedModel: 'claude-sonnet-4-5',
            effectiveModel: 'claude-sonnet-4-5',
            reportedModel: 'claude-sonnet-4-5-20250929',
            stopReason: toolTurn ? 'tool_use' : 'end_turn',
            blocks: [
              if (index == 221)
                ExchangeContentBlock(
                  kind: 'reasoning',
                  availability: 'recorded',
                  text: thinkingEvidence,
                  originalSize: thinkingEvidence.length,
                  callId: null,
                  toolName: null,
                  toolNamespace: null,
                  arguments: null,
                  toolError: false,
                  providerSource: 'anthropic-messages',
                  providerKind: 'thinking',
                  fingerprint: null,
                  agent: null,
                ),
              if (index == 221)
                ExchangeContentBlock(
                  kind: 'reasoning',
                  availability: 'recorded',
                  text: thinkingEvidence,
                  originalSize: thinkingEvidence.length,
                  callId: null,
                  toolName: null,
                  toolNamespace: null,
                  arguments: null,
                  toolError: false,
                  providerSource: 'openai-responses',
                  providerKind: 'reasoning_summary',
                  fingerprint: null,
                  agent: null,
                ),
              if (toolTurn)
                ExchangeContentBlock(
                  kind: 'tool_call',
                  availability: 'recorded',
                  text: null,
                  originalSize: 25,
                  callId: 'call-read-notes',
                  toolName: 'Read',
                  toolNamespace: null,
                  arguments: {'path': 'README.md'},
                  toolError: false,
                  providerSource: null,
                  providerKind: null,
                  fingerprint: null,
                  agent: agentTurn
                      ? const ExchangeAgentContext(
                          agentName: 'root',
                          author: null,
                          recipient: null,
                        )
                      : null,
                )
              else
                _previewTextBlock(
                  index == 219
                      ? '### Long captured response\n\n'
                            '- Preserve **frozen evidence**.\n'
                            '- Verify `stateTag` before mutation.\n'
                            '- Keep the exact client session ID.\n'
                            '- Keep the exact Agent ID.\n'
                            '- Keep the exact parent Agent ID.\n'
                            '- Preserve request headers.\n'
                            '- Preserve request bytes.\n'
                            '- Preserve response headers.\n'
                            '- Preserve response bytes.\n'
                            '- Record provider attempts.\n'
                            '- Record tool calls.\n'
                            '- Record usage.\n'
                            '- Record thinking summaries.\n'
                            '- Record signature metadata.\n'
                            '- Keep failures non-destructive.\n'
                            '- Flush admitted evidence before shutdown.'
                      : index == 221
                      ? '### Verified result\n\nThe runtime evidence is consistent; continue with the next bounded change.\n\n- Preserve **frozen evidence**.\n- Verify `stateTag` before mutation.'
                      : 'The runtime evidence is consistent; continue with the next bounded change.',
                ),
            ],
            usage: const ExchangeUsage(
              inputUncached: ExchangeUsageValue(
                known: true,
                tokens: 1240,
                source: 'provider',
              ),
              cacheWrite: ExchangeUsageValue(
                known: true,
                tokens: 0,
                source: 'provider',
              ),
              cacheRead: ExchangeUsageValue(
                known: true,
                tokens: 384,
                source: 'provider',
              ),
              output: ExchangeUsageValue(
                known: true,
                tokens: 96,
                source: 'provider',
              ),
              reasoning: ExchangeUsageValue(
                known: false,
                tokens: null,
                source: null,
              ),
            ),
            protocolEvidence: const [],
          )
        : null;
    return ExchangeDetail(
      id: activity.id,
      status: activity.status,
      environment: activity.environment,
      parentRefs: activity.parentRefs,
      diagnosis: rejectedBeforeUpstream
          ? const ExchangeDiagnosis(
              providerStatus: null,
              providerField: null,
              clientField: 'messages',
              clientPath: r'$.messages[0].content',
            )
          : transportFailure
          ? const ExchangeDiagnosis(
              providerStatus: null,
              providerField: 'upstream',
              clientField: null,
              clientPath: null,
            )
          : providerRejected
          ? ExchangeDiagnosis(
              providerStatus: index == 215 ? 429 : 401,
              providerField: 'upstream',
              clientField: null,
              clientPath: null,
            )
          : failed
          ? const ExchangeDiagnosis(
              providerStatus: 504,
              providerField: 'upstream',
              clientField: null,
              clientPath: null,
            )
          : null,
      clientIdentity: activity.conversation.clientIdentity,
      processingTrace: ExchangeProcessingTrace(
        egressProxyId: null,
        pluginRunIds: const [],
        attempts: rejectedBeforeUpstream ? const [] : [attempt],
        result: activity.reasonCode ?? activity.status,
      ),
      content: activity.contentAvailable == false
          ? const ExchangeContentDetail(
              state: 'not_recorded',
              mode: null,
              recordedAt: null,
              expiresAt: null,
              requestProjection: null,
              agentConversation: null,
              request: null,
              response: null,
            )
          : ExchangeContentDetail(
              state: 'recorded',
              mode: 'full',
              recordedAt: activity.occurredAt,
              expiresAt: activity.occurredAt.add(const Duration(days: 30)),
              requestProjection: ExchangeRequestProjection(
                view: view,
                relationship: checkpoint ? 'checkpoint' : 'incremental',
                inheritedMessageCount: inherited,
                totalMessageCount: allMessages.length,
                fullSnapshotAvailable: inherited > 0,
              ),
              agentConversation: agentTurn
                  ? const AgentConversationProjection(
                      scope: 'capture_run',
                      agents: [
                        AgentConversationAgent(name: 'root'),
                        AgentConversationAgent(name: 'reviewer'),
                      ],
                      relationships: [
                        AgentConversationRelationship(
                          source: 'root',
                          target: 'reviewer',
                          kind: 'message',
                        ),
                      ],
                      actions: [
                        AgentConversationAction(
                          callId: 'preview-agent-call',
                          name: 'spawn_agent',
                          status: 'completed',
                          sourceAgent: 'root',
                          resultAgent: 'reviewer',
                          attributed: true,
                        ),
                      ],
                    )
                  : null,
              request: ExchangeRequest(
                requestedModel: 'claude-sonnet-4-5',
                effectiveModel: 'claude-sonnet-4-5',
                maxOutputTokens: 4096,
                stream: true,
                // Only one fixture Exchange carries a top-level instruction
                // parameter. A fixture exists to exercise a surface, not to make every
                // other fixture taller.
                system: activity.id.endsWith('-exchange-222')
                    ? [
                        _previewTextBlock(
                          'You are an interactive agent. Stay precise.',
                        ),
                      ]
                    : const [],
                messages: visibleMessages,
                tools: toolTurn
                    ? const [
                        ExchangeToolDefinition(name: 'Read', namespace: null),
                      ]
                    : const [],
                protocolEvidence: const [],
              ),
              response: response,
            ),
    );
  }

  static ExchangeContentBlock _previewTextBlock(String text) =>
      ExchangeContentBlock(
        kind: 'text',
        availability: 'recorded',
        text: text,
        originalSize: text.length,
        callId: null,
        toolName: null,
        toolNamespace: null,
        arguments: null,
        toolError: false,
        providerSource: null,
        providerKind: null,
        fingerprint: null,
        agent: null,
      );

  ManualCaptureGrant _manualGrant(
    ManualCaptureRecord record,
    String environmentId,
  ) {
    final environment = _environments
        .where((candidate) => candidate.id == environmentId)
        .first;
    final context = _manualContextFor(environment);
    return ManualCaptureGrant(
      capture: record,
      proxyAddress: context.proxyAddress,
      proxyUsername: 'capture:${record.id}',
      proxyPassword: 'preview-password-${_manualVersions[record.id]}',
      environmentId: environmentId,
      assignmentRevision: _assignments['manual_capture:${record.id}']!.revision,
      launchAuthorityDigest: context.launchAuthorityDigest,
      protectedAuthorities: context.protectedAuthorities,
      managedCredentialAuthorities: context.managedCredentialAuthorities,
      root: context.root,
    );
  }

  ManualCaptureContext _manualContextFor(EnvironmentRecord environment) {
    final protected =
        environment.clientEndpoints
            .map(
              (endpoint) =>
                  '${endpoint.clientOrigin.host}:${endpoint.clientOrigin.hasPort ? endpoint.clientOrigin.port : 443}',
            )
            .toSet()
            .toList(growable: false)
          ..sort();
    final managed =
        environment.routes
            .map((route) => route.endpointOrigin.host)
            .toSet()
            .toList(growable: false)
          ..sort();
    return ManualCaptureContext(
      confirmationToken: _contextToken,
      proxyAddress: 'http://127.0.0.1:43123',
      environmentId: environment.id,
      environmentRevision: environment.revision,
      environmentDigest: environment.digest,
      launchAuthorityDigest: _previewDigest,
      protectedAuthorities: protected,
      managedCredentialAuthorities: managed,
      defaultTemporarySeconds: 3600,
      maxTemporarySeconds: 86400,
      root: protected.isEmpty
          ? null
          : const ManualCaptureRoot(
              kind: 'local_path',
              derSha256:
                  'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
              fingerprint: 'BB:BB:BB:BB:BB:BB',
              pemPath:
                  '/Users/mira/Library/Application Support/ViberMate/root.pem',
            ),
    );
  }

  String _tagFor(String manualCaptureId) {
    final version = _manualVersions[manualCaptureId]!;
    final payload = version.toRadixString(36).padLeft(43, 'A');
    return '"mc_$payload"';
  }

  void _requireOpen() {
    if (_closed) throw StateError('Preview control is closed');
  }

  int _previewOffset(String? cursor, String prefix) {
    if (cursor == null) return 0;
    final parts = cursor.split('-');
    final offset = parts.length == 2 && parts.first == prefix
        ? int.tryParse(parts.last)
        : null;
    if (offset == null || offset < 0) {
      throw const ControlProblem(
        status: 422,
        reasonCode: 'invalid_request',
        messageKey: 'error.invalid_request',
      );
    }
    return offset;
  }

  @override
  Future<void> close() async {
    _closed = true;
    for (final timer in _arrivalTimers) {
      timer.cancel();
    }
    _arrivalTimers.clear();
  }
}

CodexOAuthAccount _previewCodexOAuth(String authJSON) {
  try {
    final value = Map<String, Object?>.from(jsonDecode(authJSON) as Map);
    final tokens = Map<String, Object?>.from(value['tokens']! as Map);
    final selectedAccountID = tokens['account_id'];
    final accountID =
        selectedAccountID is String && selectedAccountID.isNotEmpty
        ? selectedAccountID
        : _previewJWTAccountID(tokens['id_token']) ??
              _previewJWTAccountID(tokens['access_token']);
    final lastRefresh = DateTime.tryParse(value['last_refresh']! as String);
    if (value['auth_mode'] != 'chatgpt' ||
        accountID == null ||
        accountID.isEmpty ||
        lastRefresh == null ||
        !lastRefresh.isUtc) {
      throw const FormatException();
    }
    return CodexOAuthAccount(
      chatgptAccountId: accountID,
      email: null,
      userId: null,
      planType: null,
      fedRamp: false,
      expiresAt: null,
      lastRefresh: lastRefresh,
      state: 'ready',
    );
  } on Object {
    throw const ControlContractException(
      'Codex OAuth auth.json input is invalid',
    );
  }
}

String? _previewJWTAccountID(Object? token) {
  if (token is! String) return null;
  final parts = token.split('.');
  if (parts.length != 3 || parts.any((part) => part.isEmpty)) return null;
  try {
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    if (payload is! Map) return null;
    final auth = payload['https://api.openai.com/auth'];
    if (auth is! Map) return null;
    final accountID = auth['chatgpt_account_id'];
    return accountID is String && accountID.isNotEmpty ? accountID : null;
  } on Object {
    return null;
  }
}

// Realistic prompts make Preview read like real work. Exchange 222 keeps the
// prompt its regression tests search for.
const _previewPrompts = [
  'Add retry with backoff to the upstream client and cover it with a test.',
  'Continue with the next verified implementation step.',
  'Why does the usage report count cached tokens twice? Find the cause.',
  'Review this diff for data races before we merge.',
  'Rename the session store and update every caller.',
];

String _previewPrompt(int index) =>
    _previewPrompts[index % _previewPrompts.length];

const _previewMaxAllowlist = 256;

/// A CIDR network for Preview, validated like the Runtime Server does.
final class _PreviewNetwork {
  const _PreviewNetwork(this.bytes, this.prefixLength, this.text);

  final List<int> bytes;
  final int prefixLength;
  final String text;

  /// Returns the network, or the reason it is invalid and a suggestion.
  static (_PreviewNetwork?, String?, String?) parse(String raw) {
    final entry = raw.trim();
    if (entry.isEmpty) return (null, 'empty', null);
    if (entry.length > 64) return (null, 'length', null);
    if (entry.contains('%')) return (null, 'zone', null);
    final slash = entry.indexOf('/');
    final addressText = slash < 0 ? entry : entry.substring(0, slash);
    final List<int> bytes;
    try {
      bytes = addressText.contains(':')
          ? Uri.parseIPv6Address(addressText)
          : Uri.parseIPv4Address(addressText);
    } on FormatException {
      return (null, 'syntax', null);
    }
    final bits = bytes.length * 8;
    final prefixLength = slash < 0
        ? bits
        : int.tryParse(entry.substring(slash + 1)) ?? -1;
    if (prefixLength < 0 || prefixLength > bits) {
      return (null, 'syntax', null);
    }
    if (bytes.length == 16 &&
        bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 0xff &&
        bytes[11] == 0xff) {
      return (null, 'ipv4_mapped', null);
    }
    final masked = _mask(bytes, prefixLength);
    final canonical = _format(masked, prefixLength);
    for (var index = 0; index < bytes.length; index++) {
      if (bytes[index] != masked[index]) {
        return (null, 'host_bits', canonical);
      }
    }
    return (_PreviewNetwork(masked, prefixLength, canonical), null, null);
  }

  bool contains(_PreviewNetwork address) =>
      address.bytes.length == bytes.length &&
      _mask(
        address.bytes,
        prefixLength,
      ).indexed.every((entry) => entry.$2 == bytes[entry.$1]);

  static List<int> _mask(List<int> bytes, int prefixLength) => [
    for (var index = 0; index < bytes.length; index++)
      switch (prefixLength - index * 8) {
        >= 8 => bytes[index],
        <= 0 => 0,
        final kept => bytes[index] & (0xff << (8 - kept)) & 0xff,
      },
  ];

  static String _format(List<int> bytes, int prefixLength) {
    final address = bytes.length == 4 ? bytes.join('.') : _ipv6Text(bytes);
    return prefixLength == bytes.length * 8
        ? address
        : '$address/$prefixLength';
  }

  /// RFC 5952 text: lowercase groups, the longest run of two or more zero
  /// groups compressed to "::".
  static String _ipv6Text(List<int> bytes) {
    final groups = [
      for (var index = 0; index < 16; index += 2)
        (bytes[index] << 8) | bytes[index + 1],
    ];
    var bestStart = -1;
    var bestLength = 1;
    for (var start = 0; start < groups.length;) {
      if (groups[start] != 0) {
        start++;
        continue;
      }
      var end = start;
      while (end < groups.length && groups[end] == 0) {
        end++;
      }
      if (end - start > bestLength) {
        bestStart = start;
        bestLength = end - start;
      }
      start = end;
    }
    String text(Iterable<int> values) =>
        values.map((value) => value.toRadixString(16)).join(':');
    if (bestStart < 0) return text(groups);
    return '${text(groups.take(bestStart))}::'
        '${text(groups.skip(bestStart + bestLength))}';
  }
}

/// A point of the first run that the fresh-install preview can start at.
enum PreviewFreshStage {
  /// Nothing set up: no Terminal command, root certificate not trusted.
  start,

  /// The Terminal command is ready.
  command,

  /// The Terminal command is ready and the root certificate trusted.
  trusted,

  /// Claude Code is running and has not sent a request yet.
  waiting,

  /// A Codex launch stopped before Codex started.
  failed,

  /// Claude Code is waiting, and its first request arrives on the next read.
  observed;

  static PreviewFreshStage? parse(String? value) =>
      values.where((stage) => stage.name == value).firstOrNull;
}

/// A short timeline the fresh-install preview plays from its start.
enum PreviewFreshArrival {
  /// After 8 s Claude Code starts; 8 s later its first request arrives.
  firstRequest,

  /// After 8 s a Codex launch stops before Codex starts.
  failedLaunch;

  static PreviewFreshArrival? parse(String? value) => switch (value) {
    '1' => firstRequest,
    'failed' => failedLaunch,
    _ => null,
  };
}

/// How far one fresh `vibermate run` launch got.
enum PreviewFreshRunPhase { waiting, observed, neverStarted }

/// Which build of the agent the fresh-install preview's launches run.
enum PreviewFreshClient {
  /// A release in the catalogue.
  known,

  /// Signed by its publisher, but not in the catalogue yet.
  recognized,

  /// A known agent this build could not check; it gets no certificate.
  unverified;

  static PreviewFreshClient parse(String? value) =>
      values.where((client) => client.name == value).firstOrNull ?? known;
}
