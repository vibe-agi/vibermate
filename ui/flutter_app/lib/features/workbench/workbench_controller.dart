import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/api/control_api.dart';
import '../../core/api/acp_models.dart';
import '../../core/api/client_protections.dart';
import '../../core/api/launch_environment_snapshot.dart';
import '../../core/api/control_failure.dart';
import '../../core/api/account_facts_models.dart';
import '../../core/api/provider_origin.dart';
import '../../core/api/control_models.dart';
import '../../core/api/native_tool_models.dart';
import '../../core/api/runtime_storage.dart';
import '../../core/bootstrap/desktop_shell_bridge.dart';
import '../../core/bootstrap/root_trust_installer.dart';
import '../../core/bootstrap/public_certificate_exporter.dart';
import '../../core/bootstrap/runtime_connection.dart';
import '../../core/bootstrap/terminal_command.dart';
import '../../core/bootstrap/transparent_capture.dart';
import '../../core/preferences/workbench_preferences.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/api/product_update_api.dart';
import '../../core/update/product_version.dart';
import 'runtime_connection_guide.dart';
import 'environment_editing.dart';
import 'routing_agent_label.dart';
import 'routing_set_name.dart';

export '../../core/preferences/workbench_preferences.dart'
    show AppLanguage, WorkbenchSection, WorkbenchTheme;

enum RootCAGuideIntent { remove, replace }

/// Sub-tabs inside Approvals (`network_view.dart`), held in the controller so
/// links from Decided recently, Connection log, and Waiting can switch tabs
/// without losing unsaved Rules drafts (`approvals-1`, `approvals-8`,
/// `approvals-12`).
enum NetworkViewPanel { approvals, rules, connections, egress }

/// What a link into Access and launch is for: starting an agent on this Mac,
/// or connecting from a browser or another computer.
enum AccessFocus { terminal, remote }

/// How far typing the Terminal command gets someone on this Mac. The setup
/// guide, the Terminal command card and the launch commands all read it, so
/// they never disagree.
enum TerminalReach {
  /// Not set up, or set up and in need of repair: the command's own state
  /// says what to do.
  notReady,

  /// Set up; the login shell has not answered yet.
  checking,

  /// Typing `vibermate` works: a new Terminal window finds it, the shell
  /// could not be asked, or a launch already came through it.
  works,

  /// A launch came through, but a new Terminal window does not find
  /// `vibermate` by name: the full path is what works.
  fullPathWorks,

  /// Set up, but a new Terminal window does not find it, and nothing has
  /// been started through it.
  notFound,
}

typedef _AccountReadScope = ({int epoch, int settings, String origin});

_AccountReadScope _accountReadScope(ProviderAccount account) => (
  epoch: account.credentialEpoch,
  settings: account.settingsRevision,
  origin: account.credentialOrigin,
);

/// Combines what the ledger holds with a page just read.
///
/// A fresh read replaces a held request with the same id: a request that was
/// in progress may have finished, and its script outcomes arrive then. Only
/// loading [older] requests moves the cursor, so refreshing the newest page
/// never discards how far back the ledger already reaches.
ActivityPage mergeLedgerPage(
  ActivityPage? current,
  ActivityPage page, {
  required bool older,
}) {
  final unique = <String, ActivityRecord>{
    for (final item in current?.items ?? const <ActivityRecord>[])
      item.id: item,
    for (final item in page.items) item.id: item,
  };
  return ActivityPage(
    items: unique.values.toList(growable: false),
    nextCursor: older || current == null ? page.nextCursor : current.nextCursor,
  );
}

/// The views of one selected session.
enum CaptureDetailMode { requests, conversation, overview }

/// Filter tabs of the Requests ledger, shared across the ledger and Overview.
enum SessionLedgerFilter { all, changed, blocked, failed }

final class WorkbenchController extends ChangeNotifier
    with WidgetsBindingObserver {
  final Map<String, ({AccountFacts facts, int settings})>
  _providerAccountQuotas = {};
  final Map<
    String,
    ({_AccountReadScope scope, Object request, Completer<AccountFacts?> result})
  >
  _providerAccountQuotaLoads = {};
  final Map<String, _AccountReadScope> _providerAccountQuotaFailures = {};
  final Map<String, ({_AccountReadScope scope, DateTime checkedAt})>
  _providerAccountQuotaChecks = {};
  static const _accountQuotaRefreshInterval = Duration(minutes: 5);

  bool get _quotaReadsAllowed => webPrincipal == null || webPrincipal!.owner;

  /// True on a local desktop runtime or when signed in to a remote Runtime
  /// Server as the Server Owner. Non-owner users on a shared remote server
  /// cannot use the personal ChatGPT plan preset.
  bool get canUseTranslatedChatGPTPreset =>
      webPrincipal == null || webPrincipal!.owner;

  List<ProtocolPathCapability>? _protocolPaths;

  /// Protocol pairs reported by `GET /api/v1/protocol-paths`, or null when the
  /// connected Runtime answered 404 / has not reported them yet.
  List<ProtocolPathCapability>? get protocolPaths => _protocolPaths;

  bool get supportsClaudeOnResponses =>
      _protocolPaths?.any(
        (path) =>
            path.clientProtocol == 'anthropic_messages' &&
            path.backendProtocol == 'openai_responses',
      ) ??
      false;

  Future<void> _refreshProtocolPaths(int generation) async {
    if (_api case final ProtocolPathReader reader) {
      try {
        final paths = await reader.protocolPaths();
        if (_disposed || generation != _dashboardGeneration) return;
        _protocolPaths = paths;
        notifyListeners();
      } catch (_) {
        // Optional capability read: leave protocolPaths as-is on transient error.
      }
    }
  }

  bool _supportsProviderAccountQuota(ProviderAccount account) {
    final origin = Uri.tryParse(account.credentialOrigin);
    return account.usable && origin != null && isChatGPTCodexOrigin(origin);
  }

  bool _providerAccountQuotaDue(ProviderAccount account) {
    final check = _providerAccountQuotaChecks[account.id];
    return providerAccountQuota(account) == null ||
        providerAccountQuotaFailed(account) ||
        check?.scope != _accountReadScope(account) ||
        _clock().difference(check!.checkedAt) >= _accountQuotaRefreshInterval;
  }

  Future<void> _refreshDueProviderAccountQuotas() =>
      _ensureProviderAccountQuotas(
        data?.accounts ?? const [],
        refresh: true,
        dueOnly: true,
      );

  void _startProviderAccountQuotaPolling() {
    if (_disposed ||
        !_observingLifecycle ||
        data == null ||
        !_quotaReadsAllowed ||
        _accountQuotaPoller != null) {
      return;
    }
    _accountQuotaPoller = Timer.periodic(
      _accountQuotaRefreshInterval,
      (_) => unawaited(_refreshDueProviderAccountQuotas()),
    );
    unawaited(_refreshDueProviderAccountQuotas());
  }

  AccountFacts? providerAccountQuota(ProviderAccount account) {
    final cached = _providerAccountQuotas[account.id];
    final facts = cached?.facts;
    return facts != null &&
            cached!.settings == account.settingsRevision &&
            facts.origin == account.credentialOrigin &&
            facts.credentialEpoch >= account.credentialEpoch
        ? facts
        : null;
  }

  bool providerAccountQuotaLoading(ProviderAccount account) =>
      _providerAccountQuotaLoads[account.id]?.scope ==
      _accountReadScope(account);

  bool providerAccountQuotaFailed(ProviderAccount account) =>
      _providerAccountQuotaFailures[account.id] == _accountReadScope(account);

  bool providerAccountQuotaSettled(ProviderAccount account) =>
      providerAccountQuota(account) != null ||
      providerAccountQuotaFailed(account);

  void invalidateProviderAccountQuota(ProviderAccount account) {
    _providerAccountQuotas.remove(account.id);
    final load = _providerAccountQuotaLoads.remove(account.id);
    if (load != null && !load.result.isCompleted) load.result.complete(null);
    _providerAccountQuotaFailures.remove(account.id);
    _providerAccountQuotaChecks.remove(account.id);
    notifyListeners();
  }

  Future<AccountFacts?> refreshProviderAccountQuota(ProviderAccount account) {
    if (_disposed || !_quotaReadsAllowed || !account.usable) {
      return Future.value(null);
    }
    final existing = _providerAccountQuotaLoads[account.id];
    if (existing?.scope == _accountReadScope(account)) {
      return existing!.result.future;
    }
    if (existing != null && !existing.result.isCompleted) {
      existing.result.complete(null);
    }
    // A distinct request also prevents a pre-redemption read from repopulating
    // the cache after invalidation, even when the account scope is unchanged.
    final load = (
      scope: _accountReadScope(account),
      request: Object(),
      result: Completer<AccountFacts?>(),
    );
    _providerAccountQuotaLoads[account.id] = load;
    _providerAccountQuotaFailures.remove(account.id);
    notifyListeners();
    unawaited(_readProviderAccountQuota(account, load));
    return load.result.future;
  }

  Future<void> _readProviderAccountQuota(
    ProviderAccount account,
    ({_AccountReadScope scope, Object request, Completer<AccountFacts?> result})
    load,
  ) async {
    AccountFacts? result;
    try {
      if (_disposed || _providerAccountQuotaLoads[account.id] != load) return;
      final facts = await accountFacts(account);
      if (_disposed || _providerAccountQuotaLoads[account.id] != load) {
        return;
      }
      final current = data?.accounts
          .where((value) => value.id == account.id)
          .firstOrNull;
      if (data != null &&
          (current == null || _accountReadScope(current) != load.scope)) {
        return;
      }
      _providerAccountQuotas[account.id] = (
        facts: facts,
        settings: load.scope.settings,
      );
      _providerAccountQuotaChecks[account.id] = (
        scope: load.scope,
        checkedAt: _clock(),
      );
      result = facts;
    } catch (_) {
      if (!_disposed && _providerAccountQuotaLoads[account.id] == load) {
        _providerAccountQuotaFailures[account.id] = load.scope;
        result = providerAccountQuota(account);
      }
    } finally {
      if (!load.result.isCompleted) load.result.complete(result);
      if (!_disposed && _providerAccountQuotaLoads[account.id] == load) {
        _providerAccountQuotaLoads.remove(account.id);
        notifyListeners();
      }
    }
  }

  Future<void> ensureProviderAccountQuotas(
    Iterable<ProviderAccount> accounts, {
    bool refresh = false,
  }) => _ensureProviderAccountQuotas(accounts, refresh: refresh);

  Future<void> _ensureProviderAccountQuotas(
    Iterable<ProviderAccount> accounts, {
    required bool refresh,
    bool dueOnly = false,
  }) async {
    if (_disposed || !_quotaReadsAllowed) return;
    final pending = accounts
        .where(
          (account) =>
              _supportsProviderAccountQuota(account) &&
              (!dueOnly || _providerAccountQuotaDue(account)) &&
              (refresh || providerAccountQuota(account) == null) &&
              (refresh || !providerAccountQuotaFailed(account)),
        )
        .toList(growable: false);
    for (var index = 0; index < pending.length; index += 4) {
      if (_disposed) return;
      await Future.wait(
        pending
            .skip(index)
            .take(4)
            .where((account) {
              final current = data?.accounts
                  .where((value) => value.id == account.id)
                  .firstOrNull;
              return (data == null ||
                      (current != null &&
                          current.usable &&
                          _accountReadScope(current) ==
                              _accountReadScope(account))) &&
                  (!dueOnly || _providerAccountQuotaDue(account));
            })
            .map(refreshProviderAccountQuota),
      );
    }
  }

  Future<AccountResetRedemption> redeemAccountResetCredit(
    ProviderAccount account,
    AccountResetCredit credit,
  ) async {
    if (account.kind != 'codex_oauth' || !account.usable || !credit.available) {
      throw const ControlContractException('reset credit is unavailable');
    }
    return _api.redeemAccountResetCredit(account, credit.id);
  }

  Future<AccountFacts> accountFacts(
    ProviderAccount account, {
    bool history = false,
  }) async {
    final facts = await _api.accountFacts(account.id, history: history);
    if (facts.accountId != account.id ||
        facts.origin != account.credentialOrigin ||
        facts.credentialEpoch < account.credentialEpoch) {
      throw const ControlContractException(
        'account facts do not match the selected credential scope',
      );
    }
    return facts;
  }

  static const _exchangeDetailCacheLimit = 64;
  static const _fullExchangeDetailCacheLimit = 2;
  static const _exchangeDetailCacheByteLimit = 8 * 1024 * 1024;
  static const _captureConversationPageCacheLimit = 24;

  WorkbenchController({
    required ControlApi api,
    required TerminalCommandService terminalCommands,
    required this.previewMode,
    required Future<void> Function() closeRuntime,
    this.serverManagement = false,
    this.terminalManagement = true,
    this.rootTrustManagement = false,
    RootTrustInstaller? rootTrustInstaller,
    PublicCertificateExporter certificateExporter =
        const PlatformPublicCertificateExporter(),
    this.runtimeTarget = 'This Mac',
    Future<void> Function()? restartRuntime,
    this.chooseStorageDirectory,
    this.moveStorage,
    this.chooseStorageBackupDirectory,
    this.backupStorage,
    this.chooseStorageRestore,
    this.restoreStorage,
    this.storageMoveNotice,
    WorkbenchPreferences initialPreferences = const WorkbenchPreferences(),
    WorkbenchPreferencesStore preferencesStore =
        const DiscardWorkbenchPreferencesStore(),
    bool preferencesWritable = true,
    WorkbenchPreferencesIssue? initialPreferencesIssue,
    ValueChanged<WorkbenchTheme>? onThemeChanged,
    ValueChanged<AppLanguage>? onLanguageChanged,
    DesktopShellBridge? shellBridge,
    String? localTimeZone,
    DateTime Function()? clock,
    ProductUpdateService? productUpdateService,
    this.webPrincipal,
    this.onSignOut,
    this.changeWebPassword,
  }) : _api = api,
       _terminalCommands = terminalCommands,
       _rootTrustInstaller = rootTrustInstaller,
       transparentCapture =
           !previewMode &&
               !kIsWeb &&
               defaultTargetPlatform == TargetPlatform.macOS
           ? TransparentCaptureController.shared
           : null,
       _certificateExporter = certificateExporter,
       _closeRuntime = closeRuntime,
       _restartRuntime = restartRuntime,
       _clock = clock ?? DateTime.now,
       _productUpdateService =
           productUpdateService ??
           ControlProductUpdateService(api: api, clock: clock),
       _preferencesStore = preferencesStore,
       _preferencesWritable = preferencesWritable,
       _onThemeChanged = onThemeChanged,
       _onLanguageChanged = onLanguageChanged,
       _shellBridge = shellBridge ?? PlatformDesktopShellBridge(),
       _localTimeZoneOverride = localTimeZone,
       _desiredPreferences = initialPreferences,
       section =
           !serverManagement &&
               initialPreferences.section == WorkbenchSection.usage
           ? WorkbenchSection.captures
           : initialPreferences.section,
       language = initialPreferences.language,
       theme = initialPreferences.theme,
       notifyApprovals = initialPreferences.notifyApprovals,
       selectedCaptureKey = initialPreferences.selectedCaptureKey,
       selectedEnvironmentId = initialPreferences.selectedEnvironmentId,
       selectedEnvironmentRevision =
           initialPreferences.selectedEnvironmentRevision,
       selectedEndpointId = initialPreferences.selectedEndpointId,
       preferenceWarning = initialPreferencesIssue?.copyKey {
    transparentCapture?.addListener(_transparentCaptureChanged);
    _shellBridge.setNavigationHandler(_handleShellNavigation);
  }

  final TransparentCaptureController? transparentCapture;

  void _transparentCaptureChanged() {
    if (!_disposed) notifyListeners();
  }

  final ControlApi _api;

  Future<List<LaunchEnvironmentSnapshot>> launchEnvironmentSnapshots() =>
      _api.launchEnvironmentSnapshots();
  final TerminalCommandService _terminalCommands;
  final RootTrustInstaller? _rootTrustInstaller;
  final PublicCertificateExporter _certificateExporter;
  final Future<void> Function() _closeRuntime;
  final Future<void> Function()? _restartRuntime;
  final Future<String?> Function()? chooseStorageDirectory;
  final Future<void> Function(String target)? moveStorage;
  final Future<String?> Function()? chooseStorageBackupDirectory;
  final Future<void> Function(String target)? backupStorage;
  final Future<StorageRestoreSelection?> Function()? chooseStorageRestore;
  final Future<void> Function(StorageRestoreSelection selection)?
  restoreStorage;
  String? storageMoveNotice;
  String? storageMoveFailure;
  bool storageMoving = false;
  final DateTime Function() _clock;
  final ProductUpdateService _productUpdateService;
  final WorkbenchPreferencesStore _preferencesStore;
  final bool _preferencesWritable;
  final ValueChanged<WorkbenchTheme>? _onThemeChanged;
  final ValueChanged<AppLanguage>? _onLanguageChanged;
  final DesktopShellBridge _shellBridge;
  VoidCallback? onSearchRequestsRequested;
  final bool previewMode;
  final bool serverManagement;
  final bool terminalManagement;
  final bool rootTrustManagement;
  final String runtimeTarget;
  final RuntimeWebPrincipal? webPrincipal;
  final Future<void> Function()? onSignOut;
  final Future<void> Function(String currentPassword, String newPassword)?
  changeWebPassword;

  RuntimeConnectionGuide get connectionGuide => RuntimeConnectionGuide(
    connectedTarget: runtimeTarget,
    advertised: serverAccess,
  );

  String get runtimeConnectTarget =>
      connectionGuide.address?.authority ?? runtimeTarget;
  String get runtimeServerURL => connectionGuide.serverURL ?? '';
  String get runtimeWebURL => connectionGuide.webURL ?? '';

  bool get accessSettingsAvailable =>
      serverManagement || terminalManagement || webPrincipal != null;

  List<SettingsDestination> get settingsDestinations => [
    SettingsDestination.preferences,
    if (accessSettingsAvailable) SettingsDestination.access,
    if (serverManagement) SettingsDestination.users,
    SettingsDestination.safety,
  ];

  /// Access and launch opens 'Browser or another device'. Only the Users
  /// pane asks for it; leaving Settings resets it.
  bool remoteConnectionGuideRequested = false;

  /// Where Access and launch scrolls when it next shows; read once.
  AccessFocus? _pendingAccessFocus;

  /// The routing set chosen under 'Send requests through' on Access and
  /// launch, kept for this app session; null is the built-in set.
  String? launchRoutingSetId;

  void setLaunchRoutingSet(String? id) {
    if (launchRoutingSetId == id) return;
    launchRoutingSetId = id;
    notifyListeners();
  }

  /// Where Access and launch should scroll, once.
  AccessFocus? takeAccessFocus() {
    final focus = _pendingAccessFocus;
    _pendingAccessFocus = null;
    return focus;
  }

  Future<RuntimeRootCertificate> loadRuntimeRootCA() => _api.runtimeRootCA();

  Future<bool> saveRuntimeRootCA(RuntimeRootCertificate certificate) =>
      _certificateExporter.save(certificate);

  DashboardData? data;
  RuntimeStatus? _inventoryFailureStatus;
  RuntimeStatus? get runtimeStatus => _inventoryFailureStatus ?? data?.status;
  NetworkData? networkData;
  List<ApprovalRecord>? pendingApprovals;

  /// Questions that were answered, expired or canceled, newest first. Null
  /// until first read; reading it is best effort and never raises a notice.
  List<ApprovalRecord>? decidedApprovals;
  List<NativeApproval> nativeApprovals = const [];
  List<NativeToolOperation> nativeOperations = const [];
  bool nativeOperationsLoading = false, nativeOperationsComplete = false;
  String? nativeOperationsError;
  bool _nativeReaderVisible = false;
  int _nativeReaderEpoch = 0;
  String _nativeOperationCursor = '';
  String? _nativeInspectionVersion;
  final _nativeOperationGenerations = <String, int>{};
  final _nativeContentLoads = <String, Future<List<NativeRecordedBlock>>>{};
  final _nativeContentCache = <String, List<NativeRecordedBlock>>{};
  int _nativeCacheBytes = 0;
  int get nativeReaderGeneration => _nativeReaderEpoch;
  final _nativeContentInvalidations = ChangeNotifier();
  Listenable get nativeContentInvalidations => _nativeContentInvalidations;
  int nativeOperationGeneration(String id) =>
      _nativeOperationGenerations[id] ?? 0;
  bool nativeContentScopeCurrent(
    NativeToolOperation operation,
    String part,
    int epoch,
    int generation,
  ) {
    if (_disposed ||
        !_nativeReaderVisible ||
        epoch != _nativeReaderEpoch ||
        operation.captureKey != selectedCaptureKey ||
        generation != nativeOperationGeneration(operation.operationId)) {
      return false;
    }
    final current = nativeOperations
        .where(
          (op) =>
              op.operationId == operation.operationId &&
              op.captureKey == operation.captureKey,
        )
        .firstOrNull;
    final descriptor = current?.part(part);
    return current?.inspectionVersion == operation.inspectionVersion &&
        current?.revision == operation.revision &&
        descriptor?.state == 'available' &&
        descriptor?.digest == operation.part(part).digest &&
        descriptor?.expiresAt?.isAfter(DateTime.now().toUtc()) == true;
  }

  void setNativeReaderVisible(bool visible) {
    if (_disposed || _nativeReaderVisible == visible) {
      return;
    }
    _nativeReaderVisible = visible;
    if (visible) {
      unawaited(refreshNativeTools());
    } else {
      _discardNativeReader();
    }
  }

  void _discardNativeReader() {
    _nativeReaderEpoch++;
    _nativeOperationCursor = '';
    _nativeInspectionVersion = null;
    nativeOperations = const [];
    nativeOperationsLoading = false;
    nativeOperationsComplete = false;
    nativeOperationsError = null;
    _nativeOperationGenerations.clear();
    _nativeContentLoads.clear();
    _nativeContentCache.clear();
    _nativeCacheBytes = 0;
    _nativeContentInvalidations.notifyListeners();
  }

  void invalidateNativeInspector(String operation) {
    if (_disposed) {
      return;
    }
    _nativeOperationGenerations[operation] =
        (_nativeOperationGenerations[operation] ?? 0) + 1;
    final marker = '/$operation/';
    _nativeContentLoads.removeWhere((key, _) => key.contains(marker));
    for (final key
        in _nativeContentCache.keys
            .where((key) => key.contains(marker))
            .toList()) {
      final removed = _nativeContentCache.remove(key)!;
      _nativeCacheBytes -= removed.fold<int>(0, (n, b) => n + b.byteSize);
    }
    _nativeContentInvalidations.notifyListeners();
  }

  Future<void> refreshNativeTools() async {
    final capture = selectedCaptureKey;
    if (_disposed ||
        !_nativeReaderVisible ||
        capture == null ||
        nativeOperationsLoading) {
      return;
    }
    final epoch = _nativeReaderEpoch;
    nativeOperationsLoading = true;
    bool current() =>
        !_disposed &&
        _nativeReaderVisible &&
        epoch == _nativeReaderEpoch &&
        capture == selectedCaptureKey;
    try {
      final previousComplete = nativeOperationsComplete;
      final page = await _api.nativeToolOperations(
        capture,
        cursor: _nativeOperationCursor,
      );
      if (!current()) {
        return;
      }
      if (_nativeInspectionVersion != null &&
          _nativeInspectionVersion != page.inspectionVersion) {
        _discardNativeReader();
        notifyListeners();
        unawaited(refreshNativeTools());
        return;
      }
      final operations = {
        for (final op in nativeOperations) op.operationId: op,
      };
      var changed = false;
      Object? readError;
      for (final op in page.items) {
        final old = operations[op.operationId];
        if (old == null ||
            old.inspectionVersion != op.inspectionVersion ||
            old.revision != op.revision ||
            old.arguments.digest != op.arguments.digest ||
            old.result.digest != op.result.digest ||
            old.arguments.state != op.arguments.state ||
            old.result.state != op.result.state) {
          invalidateNativeInspector(op.operationId);
          operations[op.operationId] = op;
          changed = true;
        }
      }
      // Revalidate known IDs even at the terminal event cursor: retention and
      // deletion are not new execution events and must still remove bodies.
      for (final id in operations.keys.toList()) {
        try {
          final op = await _api.nativeToolOperation(capture, id);
          if (!current()) {
            return;
          }
          if (op.inspectionVersion != page.inspectionVersion) {
            _discardNativeReader();
            notifyListeners();
            unawaited(refreshNativeTools());
            return;
          }
          final old = operations[id]!;
          if (old.inspectionVersion != op.inspectionVersion ||
              old.revision != op.revision ||
              old.arguments.digest != op.arguments.digest ||
              old.result.digest != op.result.digest ||
              old.arguments.state != op.arguments.state ||
              old.result.state != op.result.state) {
            invalidateNativeInspector(id);
            operations[id] = op;
            changed = true;
          }
        } on Object catch (error) {
          if (!current()) {
            return;
          }
          if (error is ControlProblem && error.status == 404) {
            invalidateNativeInspector(id);
            operations.remove(id);
            changed = true;
          } else {
            readError ??= error;
          }
        }
      }
      if (!current()) {
        return;
      }
      nativeOperationsComplete =
          readError == null && page.nextCursor == _nativeOperationCursor;
      _nativeOperationCursor = page.nextCursor;
      _nativeInspectionVersion = page.inspectionVersion;
      nativeOperations = List.unmodifiable(
        operations.values.toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
      );
      final previousError = nativeOperationsError;
      nativeOperationsError = readError == null
          ? null
          : _describeError(readError);
      if (changed ||
          previousError != nativeOperationsError ||
          previousComplete != nativeOperationsComplete) {
        notifyListeners();
      }
    } on Object catch (error) {
      if (current()) {
        if (error is ControlProblem &&
            (error.status == 409 || error.status == 422) &&
            _nativeOperationCursor.isNotEmpty) {
          _discardNativeReader();
        }
        nativeOperationsError = _describeError(error);
        notifyListeners();
      }
    } finally {
      if (current()) {
        nativeOperationsLoading = false;
      }
    }
  }

  Future<List<NativeRecordedBlock>> loadNativeToolContent(
    NativeToolOperation op,
    String part,
  ) {
    final descriptor = op.part(part);
    if (_disposed ||
        !_nativeReaderVisible ||
        op.captureKey != selectedCaptureKey ||
        descriptor.state != 'available' ||
        descriptor.digest == null) {
      return Future.error(
        const ControlContractException('Native content unavailable'),
      );
    }
    final epoch = _nativeReaderEpoch,
        generation = _nativeOperationGenerations[op.operationId] ?? 0;
    final key =
        '$epoch/${op.captureKey}/${op.operationId}/$part/${descriptor.digest}/$generation/${op.inspectionVersion}';
    final cached = _nativeContentCache.remove(key);
    if (cached != null) {
      _nativeContentCache[key] = cached;
      return Future.value(cached);
    }
    final active = _nativeContentLoads[key];
    if (active != null) {
      return active;
    }
    bool current() =>
        !_disposed &&
        _nativeReaderVisible &&
        epoch == _nativeReaderEpoch &&
        op.captureKey == selectedCaptureKey &&
        generation == (_nativeOperationGenerations[op.operationId] ?? 0);
    final future = () async {
      final blocks = <NativeRecordedBlock>[];
      final seen = <String>{};
      String? cursor;
      String? kind, mime;
      int total = 0, offset = 0, budget = 0;
      var chunks = <String>[];
      do {
        final page = await _api.nativeToolContent(
          op.captureKey,
          op.operationId,
          part,
          cursor: cursor,
        );
        if (!current() ||
            page.inspectionVersion != op.inspectionVersion ||
            page.bodyDigest != descriptor.digest) {
          throw const ControlContractException('Native content changed');
        }
        for (final block in page.blocks) {
          if (kind == null) {
            if (block.offset != 0) {
              throw const ControlContractException('Missing native fragment');
            }
            kind = block.kind;
            mime = block.mimeType;
            total = block.total;
            offset = 0;
          }
          if (kind != block.kind ||
              mime != block.mimeType ||
              total != block.total ||
              offset != block.offset) {
            throw const ControlContractException('Native fragment changed');
          }
          final length = utf8.encode(block.value).length;
          budget += length;
          if (budget > 16 << 20) {
            throw const ControlContractException('Native reassembly limit');
          }
          offset += length;
          chunks.add(block.value);
          if (block.complete) {
            blocks.add(NativeRecordedBlock(kind, chunks.join(), mime));
            kind = null;
            chunks = [];
          }
        }
        cursor = page.nextCursor;
        if (cursor != null && !seen.add(cursor)) {
          throw const ControlContractException('Repeated native cursor');
        }
      } while (cursor != null);
      if (kind != null || !current()) {
        throw const ControlContractException('Incomplete native content');
      }
      final result = List<NativeRecordedBlock>.unmodifiable(blocks);
      final size = result.fold<int>(0, (n, b) => n + b.byteSize);
      if (result.isNotEmpty && size > 0 && size <= 4 << 20) {
        while (_nativeContentCache.length >= 32 ||
            _nativeCacheBytes + size > 4 << 20) {
          final oldest = _nativeContentCache.remove(
            _nativeContentCache.keys.first,
          )!;
          _nativeCacheBytes -= oldest.fold<int>(0, (n, b) => n + b.byteSize);
        }
        _nativeContentCache[key] = result;
        _nativeCacheBytes += size;
      }
      return result;
    }();
    _nativeContentLoads[key] = future;
    unawaited(
      future.then<void>(
        (_) {
          if (identical(_nativeContentLoads[key], future)) {
            _nativeContentLoads.remove(key);
          }
        },
        onError: (Object _, StackTrace _) {
          if (identical(_nativeContentLoads[key], future)) {
            _nativeContentLoads.remove(key);
          }
        },
      ),
    );
    return future;
  }

  bool nativeApprovalScanComplete = false;
  bool nativeApprovalsLoading = false;
  String? nativeApprovalError;
  bool _nativeApprovalVisible = false;
  int _nativeApprovalEpoch = 0;
  String _nativeApprovalCursor = '';
  int _nativeDecisions = 0;

  /// Each pending question's ID and the session it waits in. Only these
  /// body-free facts outlive a hidden list; each is revalidated through its
  /// own session.
  Map<String, String> _nativePending = {};

  /// The name each session with a listed question shows under.
  Map<String, String> _nativeSessionNames = {};

  /// Whether tool questions are listed for every session at once. A Runtime
  /// from before that list answers only for the selected session, and the
  /// list then follows the selection as it always did.
  bool nativeApprovalsForAllSessions = true;
  bool get nativeApprovalAttention => _nativePending.isNotEmpty;
  int? get nativePendingCount =>
      nativeApprovalScanComplete ? _nativePending.length : null;

  /// The name a session with a waiting tool question shows under.
  String? nativeSessionName(String captureKey) =>
      _nativeSessionNames[captureKey] ??
      data?.captures
          .where((capture) => capture.key == captureKey)
          .firstOrNull
          ?.displayName;

  void setNativeApprovalsVisible(bool visible) {
    _nativeApprovalVisible = visible;
    if (visible) {
      unawaited(refreshNativeApprovals());
    } else {
      _nativeApprovalEpoch++;
      nativeApprovals = const [];
      nativeApprovalsLoading = false;
    }
  }

  void _discardNativeApprovals() {
    _nativeApprovalEpoch++;
    _nativeApprovalCursor = '';
    nativeApprovals = const [];
    nativeApprovalScanComplete = false;
    nativeApprovalsLoading = false;
    nativeApprovalError = null;
    _nativePending = {};
    _nativeSessionNames = {};
  }

  Future<void> refreshNativeApprovals() async {
    var allSessions = nativeApprovalsForAllSessions;
    final capture = selectedCaptureKey;
    if (_disposed ||
        !allSessions && capture == null ||
        nativeApprovalsLoading ||
        _nativeDecisions != 0) {
      return;
    }
    final epoch = _nativeApprovalEpoch;
    final previousIDs = _nativePending;
    final previousComplete = nativeApprovalScanComplete;
    final previousError = nativeApprovalError;
    bool current() =>
        !_disposed &&
        epoch == _nativeApprovalEpoch &&
        allSessions == nativeApprovalsForAllSessions &&
        (allSessions || capture == selectedCaptureKey);
    nativeApprovalsLoading = true;
    try {
      final updated = <String, NativeApproval>{};
      final pending = <String, String>{};
      final names = <String, String>{};
      // Revalidate known pending questions directly, each in its own session.
      // The discovery cursor traverses the current set and restarts after
      // every exhausted scan.
      for (final MapEntry(key: id, value: owner) in _nativePending.entries) {
        try {
          final approval = await _api.nativeApproval(owner, id);
          if (!current()) return;
          final previous = nativeApprovals
              .where((item) => item.id == id)
              .firstOrNull;
          if (previous != null && !previous.sameIntent(approval)) {
            throw const ControlContractException(
              'Native approval intent changed',
            );
          }
          if (approval.pending) {
            pending[approval.id] = owner;
            if (_nativeSessionNames[owner] case final name?) {
              names[owner] = name;
            }
            if (_nativeApprovalVisible) updated[approval.id] = approval;
          }
        } on ControlProblem catch (error) {
          if (error.status != 404) rethrow;
        }
      }
      List<NativeApproval> discovered;
      String next;
      try {
        (discovered, next) = await _nativeApprovalPage(
          allSessions,
          capture,
          into: names,
        );
      } on ControlProblem catch (error) {
        if (!allSessions ||
            error.status != 404 ||
            error.reasonCode != 'control_route_not_found') {
          rethrow;
        }
        if (!current()) return;
        // This Runtime predates the list across sessions.
        allSessions = nativeApprovalsForAllSessions = false;
        _nativeApprovalCursor = '';
        (discovered, next) = capture == null
            ? (const <NativeApproval>[], '')
            : await _nativeApprovalPage(false, capture, into: names);
      }
      if (!current()) return;
      for (final approval in discovered) {
        if (approval.pending) {
          pending[approval.id] = approval.captureKey;
          if (_nativeApprovalVisible) updated[approval.id] = approval;
        }
      }
      nativeApprovalScanComplete = next.isEmpty;
      _nativeApprovalCursor = next;
      _nativePending = pending;
      _nativeSessionNames = names;
      nativeApprovals = _nativeApprovalVisible
          ? List.unmodifiable(updated.values)
          : const [];
      nativeApprovalError = null;
    } on ControlContractException catch (error) {
      // A question whose intent changed, or a response that breaks the
      // contract, cannot be shown or answered: start over from a fresh read.
      if (!current()) return;
      nativeApprovals = const [];
      nativeApprovalScanComplete = false;
      _nativeApprovalCursor = '';
      _nativePending = {};
      _nativeSessionNames = {};
      nativeApprovalError = _describeError(error);
    } catch (error) {
      // A failed read says nothing about the questions already verified.
      // Keep them on screen, since each one is an agent waiting, and retry on
      // the next refresh; a decision is still checked by its own session.
      if (!current()) return;
      nativeApprovalScanComplete = false;
      _nativeApprovalCursor = '';
      nativeApprovalError = _describeError(error);
    } finally {
      if (current()) {
        nativeApprovalsLoading = false;
        _syncShellBridge();
        _maybeNotifyNewApprovals();
        if (_nativeApprovalVisible ||
            previousComplete != nativeApprovalScanComplete ||
            previousError != nativeApprovalError ||
            previousIDs.length != _nativePending.length ||
            previousIDs.keys.any((id) => !_nativePending.containsKey(id))) {
          notifyListeners();
        }
      }
    }
  }

  /// One discovery page: across sessions, or the selected session's own.
  /// Session names delivered with the page are added to [into].
  Future<(List<NativeApproval>, String)> _nativeApprovalPage(
    bool allSessions,
    String? capture, {
    Map<String, String>? into,
  }) async {
    if (!allSessions) {
      final page = await _api.nativeApprovals(
        capture!,
        cursor: _nativeApprovalCursor,
      );
      return (page.items, page.nextCursor);
    }
    final page = await _api.nativeApprovalsAcrossSessions(
      cursor: _nativeApprovalCursor,
    );
    for (final item in page.items) {
      into?[item.approval.captureKey] = item.captureDisplayName;
    }
    return ([for (final item in page.items) item.approval], page.nextCursor);
  }

  Future<void> decideNativeApproval(
    NativeApproval approval,
    NativeDecision decision,
  ) async {
    if (_disposed ||
        !_nativeApprovalVisible ||
        !nativeApprovalsForAllSessions &&
            approval.captureKey != selectedCaptureKey ||
        !nativeApprovals.any((item) => identical(item, approval)) ||
        !approval.pending ||
        decision == NativeDecision.allowOnce && !approval.canAllow) {
      return;
    }
    // Invalidate reads started before this decision, and drop its preview
    // immediately. A network error requires a fresh scoped read.
    final epoch = ++_nativeApprovalEpoch;
    nativeApprovalsLoading = false;
    nativeApprovals = List.unmodifiable(
      nativeApprovals.where((item) => item.id != approval.id),
    );
    // Keep the body-free ID until the decision is confirmed. If its response
    // is lost, the next scoped GET must reconcile it even with no new events.
    _nativeDecisions++;
    notifyListeners();
    try {
      // Decided in the question's own session, whichever one is selected.
      await _api.decideNativeApproval(approval.captureKey, approval, decision);
      if (!_disposed && epoch == _nativeApprovalEpoch) {
        _nativePending.remove(approval.id);
      }
    } catch (error) {
      if (!_disposed && epoch == _nativeApprovalEpoch) {
        nativeApprovalError = _describeError(error);
      }
    } finally {
      _nativeDecisions--;
    }
    if (!_disposed && epoch == _nativeApprovalEpoch) notifyListeners();
  }

  ConversationPage? selectedCaptureConversations;
  ActivityPage? selectedCapturePage;
  bool showCaptureRequestRecords = false;
  bool _captureRecordsAsLedger = true;

  /// The requests of the whole selected session, across its conversations.
  /// The request ledger reads this; the conversation views keep their own
  /// per-conversation page.
  ActivityPage? captureLedgerPage;
  bool captureLedgerLoading = false;
  bool captureLedgerFailed = false;
  bool captureLedgerWholeSession = true;
  SessionLedgerFilter captureLedgerFilter = SessionLedgerFilter.all;
  String? captureLedgerSelectedId;
  String? captureLedgerOpenedId;
  String? highlightedConversationActivityId;
  Timer? _conversationHighlightTimer;
  ExchangeSummary? captureHeaderSummary;
  ExchangeSummary? captureLedgerScopeSummary;
  RuntimeUsageReport? captureHeaderUsage;
  int _captureHeaderSummaryGeneration = 0;
  bool captureFinishedRefreshed = false;
  int _captureLedgerGeneration = 0;
  int _captureLedgerTick = 0;

  /// How many request ledgers are on screen. A running session is only
  /// re-read while someone is looking at its ledger.
  int captureLedgerViewers = 0;
  bool _captureViewChosen = false;
  bool summarizeClientSession = false;
  int captureOverviewRefresh = 0;
  int manualRefreshGeneration = 0;
  bool manualRefreshInFlight = false;
  bool _manualRefreshCheckVisible = false;
  DateTime? lastManualRefreshSucceededAt;
  ControlFailure? manualRefreshFailure;
  DateTime? lastSyncedAt;
  int consecutivePollFailures = 0;
  DateTime? _pollFailingSince;
  DateTime? _pollStartedAt;
  bool _wasConnectionStale = false;
  bool _lastNotifiedStale = false;
  bool _lastNotifiedLongStale = false;
  Timer? _refreshCheckTimer;
  bool notifyApprovals;
  int? _lastBadgeCount;
  int? _lastActiveRunCount;
  AppLanguage? _lastActiveRunLanguage;
  bool _approvalNotificationsSeeded = false;
  final Set<String> _notifiedApprovalIds = <String>{};

  bool get connectionStale =>
      _pollFailingSince != null &&
      _clock().difference(_pollFailingSince!) >= const Duration(seconds: 15);

  bool get connectionStaleLong =>
      _pollFailingSince != null &&
      _clock().difference(_pollFailingSince!) >= const Duration(seconds: 60);

  bool get manualRefreshRecentlySucceeded => _manualRefreshCheckVisible;

  bool get canRestartRuntime =>
      _restartRuntime != null && !previewMode && !kIsWeb;

  bool get isLocalDesktopRuntime => !kIsWeb && !connectionGuide.isRemote;

  String? get remoteHostDisplay {
    if (connectionGuide.isRemote && connectionGuide.address != null) {
      return connectionGuide.address!.host;
    }
    if (kIsWeb && runtimeTarget.isNotEmpty && runtimeTarget != 'This Mac') {
      return runtimeTarget;
    }
    return null;
  }

  int get activeManagedRunCount =>
      runningCaptures.where((capture) => !capture.isManual).length;

  Future<void> restartRuntime() async {
    final restart = _restartRuntime;
    if (_disposed || restart == null) return;
    await restart();
  }

  void openStorageSettings() => openSafetySettings();

  void _handleShellNavigation(String target) {
    if (_disposed) return;
    if (target == 'search') {
      onSearchRequestsRequested?.call();
      return;
    }
    final destination = WorkbenchSection.fromWire(target);
    if (destination == null) return;
    if (destination == WorkbenchSection.usage && !serverManagement) return;
    selectSection(destination);
  }

  void _tickConnectionHealth() {
    if (_disposed) return;
    final allowed =
        _pollingVisible &&
        data != null &&
        !loading &&
        !mutating &&
        !networkMutating &&
        !inventoryMutating &&
        !environmentMutating;
    if (!allowed) {
      if (_pollFailingSince != null || _pollStartedAt != null) {
        _pollFailingSince = null;
        _pollStartedAt = null;
        _syncStaleNotification();
      }
      return;
    }
    if (_pollInFlight && _pollStartedAt != null && _pollFailingSince == null) {
      if (_clock().difference(_pollStartedAt!) >= const Duration(seconds: 15)) {
        _pollFailingSince = _pollStartedAt;
      }
    }
    _syncStaleNotification();
  }

  void _syncStaleNotification() {
    final stale = connectionStale;
    final longStale = connectionStaleLong;
    if (stale) _wasConnectionStale = true;
    if (stale != _lastNotifiedStale || longStale != _lastNotifiedLongStale) {
      _lastNotifiedStale = stale;
      _lastNotifiedLongStale = longStale;
      notifyListeners();
    }
  }

  void _recordSyncSuccess({bool fromManual = false}) {
    final recoveredFromStale = connectionStale || _wasConnectionStale;
    lastSyncedAt = _clock();
    consecutivePollFailures = 0;
    _pollFailingSince = null;
    _wasConnectionStale = false;
    _lastNotifiedStale = false;
    _lastNotifiedLongStale = false;
    manualRefreshFailure = null;
    if (recoveredFromStale && !fromManual && !_disposed) {
      unawaited(_refreshDashboard(awaitDetail: false, manual: false));
    }
  }

  void _recordPollFailure() {
    consecutivePollFailures += 1;
    _pollFailingSince ??= _clock();
    _syncStaleNotification();
  }

  void _syncShellBridge() {
    if (_disposed) return;
    final badgeCount = pendingApprovalCount ?? 0;
    if (_lastBadgeCount != badgeCount) {
      _lastBadgeCount = badgeCount;
      unawaited(_shellBridge.setApprovalBadge(badgeCount));
    }
    final activeRuns = activeManagedRunCount;
    if (_lastActiveRunCount != activeRuns ||
        _lastActiveRunLanguage != language) {
      _lastActiveRunCount = activeRuns;
      _lastActiveRunLanguage = language;
      final copy = AppCopy.forLanguage(language);
      final body = activeRuns == 1
          ? copy('app.quit.body_one')
          : copy.format('app.quit.body', {'count': activeRuns});
      unawaited(
        _shellBridge.setActiveRuns(
          count: activeRuns,
          quitTitle: copy('app.quit.title'),
          quitBody: body,
          cancelLabel: copy('common.cancel'),
          quitLabel: copy('app.quit.confirm'),
        ),
      );
    }
  }

  void _maybeNotifyNewApprovals() {
    if (_disposed || previewMode) return;
    final items = pendingApprovals;
    if (items == null) return;
    final ids = <String>{
      for (final item in items) 'net:${item.id}',
      for (final id in _nativePending.keys) 'native:$id',
    };
    if (!_approvalNotificationsSeeded) {
      _approvalNotificationsSeeded = true;
      _notifiedApprovalIds
        ..clear()
        ..addAll(ids);
      return;
    }
    final fresh = ids.difference(_notifiedApprovalIds);
    _notifiedApprovalIds
      ..clear()
      ..addAll(ids);
    if (fresh.isEmpty || !notifyApprovals) return;
    final copy = AppCopy.forLanguage(language);
    final freshNet = items
        .where((item) => fresh.contains('net:${item.id}'))
        .toList(growable: false);
    final String body;
    final String notificationId;
    if (fresh.length == 1 && freshNet.length == 1) {
      final first = freshNet.first;
      final host =
          first.target?.host ?? first.subjectLabels.firstOrNull ?? first.id;
      notificationId = 'approval-${first.id}';
      body = copy.format('approval.notification.connection', {'host': host});
    } else if (fresh.length == 1) {
      final nativeId = fresh.first.substring('native:'.length);
      final native = nativeApprovals
          .where((item) => item.id == nativeId)
          .firstOrNull;
      final toolName =
          native?.intents.firstOrNull?.toolName ??
          native?.intents.firstOrNull?.action ??
          '';
      notificationId = 'approval-native-$nativeId';
      body = toolName.isNotEmpty
          ? copy.format('approval.notification.tool', {'tool': toolName})
          : copy.format('approval.notification.several', {'count': 1});
    } else {
      notificationId =
          'approval-burst-${fresh.length}-${_clock().millisecondsSinceEpoch}';
      body = copy.format('approval.notification.several', {
        'count': fresh.length,
      });
    }
    unawaited(
      _shellBridge.notifyApproval(
        id: notificationId,
        title: copy('approval.notification.title'),
        body: body,
      ),
    );
  }

  EnvironmentDraft? reviewedEnvironmentDraft;
  EnvironmentImpact? reviewedEnvironmentImpact;
  EnvironmentRecord? historicalEnvironment;
  CaptureAssignment? selectedAssignment;

  /// The client protections that act on the selected Capture, from a Runtime
  /// that can say. Null while unread, when the Runtime cannot answer, and
  /// when the read failed; the session then shows no protections.
  CaptureClientProtections? selectedCaptureProtections;
  int _captureProtectionsGeneration = 0;
  bool selectedCaptureLaunchIncomplete = false;
  String? captureDetailError;
  ControlFailure? captureInspectionFailure;
  Object? _captureAssignmentRequest;
  String? _captureAssignmentError;
  ACPRecord? selectedACP;
  TerminalCommandStatus? terminalCommand;
  RuntimeServerAccess? serverAccess;

  /// The networks allowed to connect to the Server; null until loaded.
  ServerIpAllowlist? serverIpAllowlist;
  bool serverIpAllowlistSaving = false;
  int _serverIpAllowlistReadGeneration = 0;

  /// The allowlist as typed but not yet saved, with the revision it started
  /// from; null when nothing differs from the saved list. It is held here,
  /// not in the panel, so a trip to another page or Settings section keeps
  /// it, and saving it still fails on a list someone saved meanwhile.
  ({String text, int revision})? get serverIpAllowlistDraft =>
      _serverIpAllowlistDraft;
  ({String text, int revision})? _serverIpAllowlistDraft;

  /// Records the panel's [text] as the draft, or clears it with null.
  void editServerIpAllowlistDraft(String? text, {required int revision}) {
    final had = _serverIpAllowlistDraft != null;
    _serverIpAllowlistDraft = text == null
        ? null
        : (text: text, revision: revision);
    // Only the sidebar's dot depends on it; keystrokes need no rebuild.
    if (had != (text != null)) notifyListeners();
  }

  /// The pages holding unsaved changes, which the sidebar marks. In-page
  /// drafts live in this controller so that switching pages never loses
  /// them; editors in dialogs and full pages ask before discarding instead.
  Set<WorkbenchSection> get sectionsWithDrafts => {
    if (_serverIpAllowlistDraft != null) WorkbenchSection.settings,
    if (connectionRulesDraftDirty) WorkbenchSection.network,
  };

  /// The Settings sections holding unsaved changes, marked beside the section
  /// title so a Settings dot leads straight to the draft.
  Set<SettingsDestination> get settingsDestinationsWithDrafts => {
    if (_serverIpAllowlistDraft != null) SettingsDestination.access,
  };
  List<RuntimeUser>? runtimeUsers;
  RuntimeUsageReport? runtimeUsage;
  RootCAStatus? rootCAStatus;

  /// Set once 'Install and trust' succeeds in this app session: the launches
  /// that had already stopped before their agent started by then.
  Set<String>? _launchesStoppedBeforeRootTrust;

  /// This Mac came to trust ViberMate's certificate from this app session.
  bool get rootTrustedHere => _launchesStoppedBeforeRootTrust != null;

  /// [capture] stopped before this Mac came to trust ViberMate's certificate
  /// here, so the missing trust may be what stopped it.
  bool stoppedBeforeRootTrust(CaptureRecord capture) =>
      _launchesStoppedBeforeRootTrust?.contains(capture.key) ?? false;

  ProductUpdateResult? productUpdate;
  bool productUpdateLoading = false;
  RuntimeStorageLocation? storageLocation;
  RuntimeStorageLocation? previousStorageLocation;
  bool storageLocationLoading = false;
  int _storageLocationGeneration = 0;
  bool _storageLocationRefreshRequested = false;
  Future<void>? _storageLocationRefresh;
  bool storageLocationFailed = false;
  bool storageCleanupRunning = false;
  bool storageArchivePreviewLoading = false;
  String? storageCleanupNotice;
  String? storageCleanupError;
  String? storageArchivePreviewError;
  RootCAGuideIntent? rootCAGuideIntent;
  CapturedMessageTransformSample? capturedMessageTransformSample;
  int usageRangeDays = 7;
  final String? _localTimeZoneOverride;
  String usageTimeZone = 'UTC';
  bool usageTimeZoneFallback = false;
  bool _usageTimeZoneResolved = false;

  static String? _sanitizeUsageTimeZone(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null ||
        trimmed.isEmpty ||
        utf8.encode(trimmed).length > 128 ||
        trimmed.runes.any(
          (character) => character < 0x20 || character == 0x7f,
        )) {
      return null;
    }
    return trimmed;
  }

  Future<void> _ensureUsageTimeZone() async {
    if (_usageTimeZoneResolved) return;
    final override = _sanitizeUsageTimeZone(_localTimeZoneOverride);
    if (override != null) {
      usageTimeZone = override;
      usageTimeZoneFallback = false;
      _usageTimeZoneResolved = true;
      return;
    }
    final resolved = _sanitizeUsageTimeZone(await _shellBridge.localTimeZone());
    if (_disposed) return;
    if (resolved != null) {
      usageTimeZone = resolved;
      usageTimeZoneFallback = false;
    } else {
      usageTimeZone = 'UTC';
      usageTimeZoneFallback = true;
    }
    _usageTimeZoneResolved = true;
  }

  Future<void> setUsageRange(int days) async {
    if (![7, 30, 90, 365].contains(days) || days == usageRangeDays) return;
    final previous = usageRangeDays;
    usageRangeDays = days;
    notifyListeners();
    await refreshUsage();
    if (!_disposed && usageError != null && usageRangeDays == days) {
      usageRangeDays = previous;
      notifyListeners();
    }
  }

  Future<bool> setUsageCollection({
    required bool enabled,
    required int retentionDays,
  }) async {
    final policy = runtimeUsage?.collection;
    if (_disposed ||
        !serverManagement ||
        policy == null ||
        usageLoading ||
        runtimeUserMutating) {
      return false;
    }
    runtimeUserMutating = true;
    usageError = null;
    notifyListeners();
    try {
      await _api.setUsageCollection(
        enabled: enabled,
        retentionDays: retentionDays,
        revision: policy.revision,
      );
      if (_disposed) return false;
      runtimeUserMutating = false;
      await refreshUsage();
      return usageError == null;
    } catch (error) {
      if (_disposed) return false;
      runtimeUserMutating = false;
      usageError = _describeError(error);
      notifyListeners();
      return false;
    }
  }

  WorkbenchSection section;
  AppLanguage language;
  WorkbenchTheme theme;
  String? selectedCaptureKey;
  String? selectedCaptureConversationKey;
  String? selectedEnvironmentId;
  int? selectedEnvironmentRevision;
  String? selectedEndpointId;
  String? preferenceWarning;
  String? errorMessage;
  String? errorDiagnostic;
  String? operationNotice;
  String? networkError;
  String? networkErrorDiagnostic;
  String? captureDirectoryError;
  String? networkNotice;
  Map<String, Object> networkNoticeParams = const {};
  NetworkViewPanel networkPanel = NetworkViewPanel.approvals;
  String? pendingRuleEditId;
  ({String host, int port})? pendingApprovalFocusTarget;
  bool connectionRulesShowRecentHostsPrompt = false;
  ConnectionRuleSet? _rulesDraftBase;
  List<ConnectionRule> _rulesDraft = const [];
  String? _rulesDraftMode;
  bool _rulesDraftConflict = false;
  String? inventoryError;
  String? inventoryErrorDiagnostic;
  String? inventoryNotice;
  Map<String, Object> inventoryNoticeParams = const {};
  EgressDefaultSetting? cachedDefaultEgress;
  Future<EgressDefaultSetting?>? _loadingDefaultEgress;
  String? environmentError;
  String? environmentErrorDiagnostic;
  String? environmentNotice;
  Map<String, Object> environmentNoticeParams = const {};
  Future<void> Function()? environmentNoticeUndo;
  WorkbenchSection endpointsReturnSection = WorkbenchSection.providerAccounts;
  String? terminalCommandError;
  String? terminalCommandNotice;
  String? serverManagementError;
  String? rootCAError;
  String? approvalAttentionError;
  bool loading = true;
  bool detailLoading = false;
  bool mutating = false;
  bool networkLoading = false;
  bool captureDirectoryLoading = false;
  bool captureActivitiesLoading = false;
  bool networkMutating = false;
  bool inventoryMutating = false;
  bool environmentMutating = false;
  bool environmentRevisionLoading = false;
  bool terminalCommandLoading = false;
  bool terminalCommandMutating = false;
  bool serverManagementLoading = false;
  bool usageLoading = false;
  String? usageError;
  Future<void>? _usageRefresh;
  String? _usageRefreshKey;
  int _usageGeneration = 0;
  DateTime? _usageLastChecked;
  bool runtimeUserMutating = false;
  bool rootCALoading = false;
  bool rootCAMutating = false;
  bool rootCARestartRequired = false;
  bool pendingApprovalsLoading = false;
  int _dashboardGeneration = 0;
  int _selectionGeneration = 0;
  int _environmentRevisionGeneration = 0;
  final LinkedHashMap<String, ExchangeDetail> _exchangeDetails =
      LinkedHashMap<String, ExchangeDetail>();
  final LinkedHashMap<String, ActivityPage> _captureConversationPages =
      LinkedHashMap<String, ActivityPage>();
  final Map<String, Future<ExchangeDetail?>> _exchangeLoads = {};
  final Map<String, int> _exchangeLoadGenerations = {};
  final Map<String, ({String message, ControlFailure failure})>
  _exchangeErrors = {};
  int _exchangeLoadGeneration = 0;
  int _activityInspectionGeneration = 0;
  final LinkedHashMap<String, RawEvidencePage> _rawEvidencePages =
      LinkedHashMap<String, RawEvidencePage>();
  final Set<String> _loadingRawEvidence = {};
  final Map<String, String> _rawEvidenceErrors = {};
  final Map<String, UpstreamModelCatalog> _upstreamModelCatalogs = {};
  final Map<String, String> _upstreamModelCatalogScopes = {};
  final Map<String, int> _upstreamModelCatalogLoads = {};
  final Map<String, ClientModelCatalog> _clientModelCatalogs = {};
  Future<CodeLibraryCatalog>? _codeLibraryCatalog;
  int _rawEvidenceGeneration = 0;

  int settingsTab = 0;
  Timer? _poller;
  Timer? _evidencePoller;
  Timer? _accountQuotaPoller;
  bool _pollInFlight = false;
  bool _evidencePollInFlight = false;
  bool _pollingVisible = true;
  bool _observingLifecycle = false;
  int _captureDetailLoads = 0;
  bool _disposed = false;
  WorkbenchPreferences? _desiredPreferences;
  WorkbenchPreferences? _pendingPreferences;
  Future<void> _preferenceDrain = Future<void>.value();
  bool _preferenceDraining = false;

  List<CaptureRecord> get runningCaptures {
    final values =
        data?.captures.where((capture) => capture.running).toList() ?? [];
    values.sort(_compareCaptureActivity);
    return values;
  }

  List<CaptureRecord> get historicalCaptures {
    final values =
        data?.captures.where((capture) => !capture.running).toList() ?? [];
    values.sort(_compareCaptureActivity);
    return values;
  }

  CaptureRecord? get selectedCapture {
    final key = selectedCaptureKey;
    if (key == null) return null;
    return data?.captures.where((capture) => capture.key == key).firstOrNull;
  }

  static int _compareCaptureActivity(CaptureRecord left, CaptureRecord right) {
    final order = right.activityAt.compareTo(left.activityAt);
    return order != 0 ? order : left.key.compareTo(right.key);
  }

  EnvironmentRecord? get selectedEnvironment {
    final id = selectedEnvironmentId;
    if (id == null) return null;
    return data?.environments
        .where((environment) => environment.id == id)
        .firstOrNull;
  }

  EnvironmentRecord? get displayedEnvironment =>
      historicalEnvironment ?? selectedEnvironment;

  bool get inspectingHistoricalEnvironment =>
      selectedEnvironmentRevision != null;

  UpstreamEndpoint? get selectedEndpoint {
    final id = selectedEndpointId;
    if (id == null) return null;
    return data?.endpoints.where((endpoint) => endpoint.id == id).firstOrNull;
  }

  String _upstreamModelCatalogKey(
    String endpointId,
    String accountId, {
    bool codexCapabilities = false,
  }) => '$endpointId\u0000$accountId${codexCapabilities ? '\u0000codex' : ''}';

  String _upstreamModelScope(String endpointId, String accountId) {
    final endpoint = data?.endpoints
        .where((value) => value.id == endpointId)
        .firstOrNull;
    final account = data?.accounts
        .where((value) => value.id == accountId)
        .firstOrNull;
    return '${endpoint?.revision}:${endpoint?.origin}:${endpoint?.state}:'
        '${account?.revision}:${account?.credentialEpoch}:'
        '${account?.settingsRevision}:${account?.associationRevision}:'
        '${account?.credentialOrigin}:${account?.usable}:'
        '${account?.isLinkedTo(endpointId)}';
  }

  UpstreamModelCatalog? upstreamModelCatalog(
    String endpointId,
    String accountId, {
    bool codexCapabilities = false,
  }) {
    final key = _upstreamModelCatalogKey(
      endpointId,
      accountId,
      codexCapabilities: codexCapabilities,
    );
    return _upstreamModelCatalogScopes[key] ==
            _upstreamModelScope(endpointId, accountId)
        ? _upstreamModelCatalogs[key]
        : null;
  }

  Future<UpstreamModelCatalog> upstreamModels(
    String endpointId, {
    required String accountId,
    bool refresh = false,
    bool codexCapabilities = false,
  }) async {
    final key = _upstreamModelCatalogKey(
      endpointId,
      accountId,
      codexCapabilities: codexCapabilities,
    );
    final scope = _upstreamModelScope(endpointId, accountId);
    final generation = (_upstreamModelCatalogLoads[key] ?? 0) + 1;
    _upstreamModelCatalogLoads[key] = generation;
    // The server cache is TTL-, endpoint-, account-revision- and credential-
    // epoch-bound. Keep a last-known snapshot for display while loading, but
    // never let an unbounded UI cache bypass those availability checks.
    final catalog = await _api.upstreamModels(
      endpointId,
      accountId: accountId,
      refresh: refresh,
      codexCapabilities: codexCapabilities,
    );
    if (!_disposed &&
        _upstreamModelCatalogLoads[key] == generation &&
        _upstreamModelScope(endpointId, accountId) == scope) {
      _upstreamModelCatalogs[key] = catalog;
      _upstreamModelCatalogScopes[key] = scope;
      notifyListeners();
    }
    return catalog;
  }

  ClientModelCatalog? clientModelCatalog(String protocol) =>
      _clientModelCatalogs[protocol];

  Future<ClientModelCatalog> clientModels(
    String protocol, {
    bool refresh = false,
  }) async {
    if (!refresh) {
      final cached = _clientModelCatalogs[protocol];
      if (cached != null) return cached;
    }
    final catalog = await _api.clientModels(protocol);
    if (!_disposed) {
      _clientModelCatalogs[protocol] = catalog;
      notifyListeners();
    }
    return catalog;
  }

  Future<MessageTransformTestResult> testMessageTransform({
    required String wireProtocol,
    required TrafficTransformPolicy policy,
    MessageTransformTestSample? sample,
  }) => _api.testMessageTransform(
    wireProtocol: wireProtocol,
    policy: policy,
    sample: sample,
  );

  Future<AccountSelectorTestResult> testAccountSelector({
    required AccountSelectorPolicy policy,
    required AccountSelectorTestSample sample,
  }) => _api.testAccountSelector(policy: policy, sample: sample);

  Future<EnvironmentDryRun> dryRunEnvironment(EnvironmentDryRunInput input) =>
      _api.dryRunEnvironment(input);

  Future<EvidenceSearchPage> searchEvidence(EvidenceSearchRequest request) =>
      _inspectionRead(() => _api.searchEvidence(request));

  Future<EnvironmentDraft> environmentDraft(String environmentId) =>
      _api.environmentDraft(environmentId);

  Future<CodeLibraryCatalog> codeLibrary({bool refresh = false}) {
    if (refresh) _codeLibraryCatalog = null;
    return _codeLibraryCatalog ??= _loadCodeLibrary();
  }

  Future<CodeLibraryCatalog> _loadCodeLibrary() async {
    try {
      return await _api.codeLibrary();
    } on Object {
      _codeLibraryCatalog = null;
      rethrow;
    }
  }

  Future<T> _codeLibraryMutation<T>(Future<T> mutation) async {
    final result = await mutation;
    _codeLibraryCatalog = null;
    return result;
  }

  Future<CodeLibraryCollection> createCodeLibraryCollection({
    required String displayName,
  }) => _codeLibraryMutation(
    _api.createCodeLibraryCollection(
      id: 'collection.custom.${_newUuid()}',
      displayName: displayName,
    ),
  );

  Future<CodeLibraryTransformRevision> createCodeLibraryTransform({
    required String collectionId,
    required String displayName,
    required TrafficTransformPolicy policy,
  }) => _codeLibraryMutation(
    _api.publishCodeLibraryTransform(
      id: 'transform.custom.${_newUuid()}',
      expectedRevision: 0,
      collectionId: collectionId,
      displayName: displayName,
      policy: policy,
    ),
  );

  Future<CodeLibraryTransformRevision> publishCodeLibraryTransform({
    required String id,
    required int expectedRevision,
    required String collectionId,
    required String displayName,
    required TrafficTransformPolicy policy,
  }) => _codeLibraryMutation(
    _api.publishCodeLibraryTransform(
      id: id,
      expectedRevision: expectedRevision,
      collectionId: collectionId,
      displayName: displayName,
      policy: policy,
    ),
  );

  Future<CodeLibraryTransformRevision> codeLibraryTransformRevision(
    String id,
    int revision,
  ) => _api.codeLibraryTransformRevision(id, revision);

  Future<DeletionOutcome> deleteCodeLibraryTransform({
    required String id,
    required int expectedRevision,
  }) => _codeLibraryMutation(
    _api.deleteCodeLibraryTransform(id: id, expectedRevision: expectedRevision),
  );

  Future<CodeLibraryAccountSelectorRevision> createCodeLibraryAccountSelector({
    required String collectionId,
    required String displayName,
    required AccountSelectorPolicy policy,
  }) => _codeLibraryMutation(
    _api.publishCodeLibraryAccountSelector(
      id: 'selector.custom.${_newUuid()}',
      expectedRevision: 0,
      collectionId: collectionId,
      displayName: displayName,
      policy: policy,
    ),
  );

  Future<CodeLibraryAccountSelectorRevision> publishCodeLibraryAccountSelector({
    required String id,
    required int expectedRevision,
    required String collectionId,
    required String displayName,
    required AccountSelectorPolicy policy,
  }) => _codeLibraryMutation(
    _api.publishCodeLibraryAccountSelector(
      id: id,
      expectedRevision: expectedRevision,
      collectionId: collectionId,
      displayName: displayName,
      policy: policy,
    ),
  );

  Future<CodeLibraryAccountSelectorRevision> codeLibraryAccountSelectorRevision(
    String id,
    int revision,
  ) => _api.codeLibraryAccountSelectorRevision(id, revision);

  Future<DeletionOutcome> deleteCodeLibraryAccountSelector({
    required String id,
    required int expectedRevision,
  }) => _codeLibraryMutation(
    _api.deleteCodeLibraryAccountSelector(
      id: id,
      expectedRevision: expectedRevision,
    ),
  );

  final List<PendingRoutingEdit> _pendingRoutingEdits = <PendingRoutingEdit>[];

  PendingRoutingEdit? get pendingRoutingEdit =>
      _pendingRoutingEdits.isEmpty ? null : _pendingRoutingEdits.first;

  /// Requests that Routing immediately open an editor (or new-set flow) with
  /// pre-applied changes (e.g. attaching/detaching/updating a message script
  /// or updating a network exit) and optionally jump straight to Impact Review.
  void openRoutingWithPendingEdit(PendingRoutingEdit request) {
    openRoutingWithPendingEdits([request]);
  }

  /// Queues one or more Routing edits to run one after another.
  void openRoutingWithPendingEdits(List<PendingRoutingEdit> requests) {
    if (requests.isEmpty) return;
    _pendingRoutingEdits
      ..clear()
      ..addAll(requests);
    final first = _pendingRoutingEdits.first;
    if (first.environmentId != null) {
      selectEnvironment(first.environmentId!);
    }
    selectSection(WorkbenchSection.environments);
    notifyListeners();
  }

  PendingRoutingEdit? takePendingRoutingEdit() {
    if (_pendingRoutingEdits.isEmpty) return null;
    final pending = _pendingRoutingEdits.removeAt(0);
    if (_pendingRoutingEdits.isNotEmpty &&
        _pendingRoutingEdits.first.environmentId != null) {
      selectEnvironment(_pendingRoutingEdits.first.environmentId!);
    }
    return pending;
  }

  String? _pendingEgressFilter;

  String? get pendingEgressFilter => _pendingEgressFilter;

  /// Navigates to Approvals › Outgoing attempts with the search filter
  /// pre-filled for [exitId].
  void openOutgoingAttemptsForExit(String exitId) {
    _pendingEgressFilter = exitId;
    selectNetworkPanel(NetworkViewPanel.egress);
    selectSection(WorkbenchSection.network);
    notifyListeners();
  }

  String? takePendingEgressFilter() {
    final pending = _pendingEgressFilter;
    _pendingEgressFilter = null;
    return pending;
  }

  String newEgressProfileId() => 'profile.custom.${_newUuid()}';

  Future<EgressProfileCatalog> egressProfiles() => _api.egressProfiles();

  Future<EgressDefaultSetting> egressDefault() async {
    final setting = await _api.egressDefault();
    if (!_disposed) {
      cachedDefaultEgress = setting;
    }
    return setting;
  }

  /// Best-effort read of the runtime's default network exit so account sign-in
  /// and quota errors can name the exit ViberMate connects through.
  Future<EgressDefaultSetting?> ensureDefaultEgressLoaded() {
    if (cachedDefaultEgress != null) return Future.value(cachedDefaultEgress);
    return _loadingDefaultEgress ??= () async {
      try {
        final setting = await _api.egressDefault();
        if (!_disposed) {
          cachedDefaultEgress = setting;
          notifyListeners();
        }
        return setting;
      } catch (_) {
        return null;
      } finally {
        _loadingDefaultEgress = null;
      }
    }();
  }

  Future<EgressDefaultSetting> setEgressDefault(
    EgressDefaultSetting current,
    EgressProfileRevision? profile,
  ) async {
    final acknowledged = await _api.setEgressDefault(current, profile);
    if (!_disposed) {
      cachedDefaultEgress = acknowledged;
      notifyListeners();
    }
    return acknowledged;
  }

  Future<EgressProfileRevision> createEgressProfile({
    String? id,
    required String displayName,
    required TrafficEgressPolicy policy,
  }) => _api.publishEgressProfile(
    id: id ?? newEgressProfileId(),
    expectedRevision: 0,
    displayName: displayName,
    policy: policy,
  );

  Future<EgressProfileRevision> publishEgressProfile({
    required String id,
    required int expectedRevision,
    required String displayName,
    required TrafficEgressPolicy policy,
  }) => _api.publishEgressProfile(
    id: id,
    expectedRevision: expectedRevision,
    displayName: displayName,
    policy: policy,
  );

  Future<EgressProfileRevision> createVlessEgressProfile({
    String? id,
    required String displayName,
    required String uri,
    required TrafficResolverPolicy resolver,
    required String directDomains,
    VlessTLSImportOptions? tls,
  }) => importVlessEgressProfile(
    id: id ?? newEgressProfileId(),
    expectedRevision: 0,
    displayName: displayName,
    uri: uri,
    resolver: resolver,
    directDomains: directDomains,
    tls: tls,
  );

  Future<EgressProfileRevision> importVlessEgressProfile({
    required String id,
    required int expectedRevision,
    required String displayName,
    required String uri,
    required TrafficResolverPolicy resolver,
    required String directDomains,
    VlessTLSImportOptions? tls,
  }) => _api.importVlessEgressProfile(
    id: id,
    expectedRevision: expectedRevision,
    displayName: displayName,
    uri: uri,
    resolver: resolver,
    directDomains: directDomains,
    tls: tls,
  );

  Future<DeletionOutcome> deleteEgressProfile({
    required String id,
    required int expectedRevision,
  }) => _api.deleteEgressProfile(id: id, expectedRevision: expectedRevision);

  Future<EgressTestOutcome> testEgressProfile({
    String? egressId,
    int? revision,
    TrafficEgressPolicy? policy,
    VlessTestInput? vless,
  }) => _api.testEgressProfile(
    egressId: egressId,
    revision: revision,
    policy: policy,
    vless: vless,
  );

  Future<EgressAttemptPage> egressAttemptsForExit(
    String exitId, {
    int limit = 10,
  }) => _api.egressAttempts(limit: limit, proxyId: exitId);

  Future<VlessProfileDescription> vlessProfileDescription(
    String id,
    int revision,
  ) => _api.vlessProfileDescription(id, revision);

  int? get pendingApprovalCount =>
      pendingApprovals == null && !nativeApprovalAttention
      ? null
      : (pendingApprovals?.length ?? 0) + (nativePendingCount ?? 0);

  List<ActivityRecord> get selectedActivities =>
      selectedCapturePage?.items ?? const [];

  /// Which of the three views of a session is showing. The request ledger
  /// and the conversation are two readings of the same request records.
  CaptureDetailMode get captureDetailMode => !showCaptureRequestRecords
      ? CaptureDetailMode.overview
      : _captureRecordsAsLedger
      ? CaptureDetailMode.requests
      : CaptureDetailMode.conversation;

  void selectCaptureDetailMode(CaptureDetailMode mode) {
    if (_disposed || captureDetailMode == mode) return;
    _captureViewChosen = true;
    showCaptureRequestRecords = mode != CaptureDetailMode.overview;
    if (mode != CaptureDetailMode.overview) {
      _captureRecordsAsLedger = mode == CaptureDetailMode.requests;
    }
    notifyListeners();
  }

  void selectCaptureLedgerScope(bool wholeSession) {
    if (_disposed || captureLedgerWholeSession == wholeSession) return;
    captureLedgerWholeSession = wholeSession;
    notifyListeners();
    unawaited(refreshCaptureHeaderSummary());
  }

  void selectCaptureLedgerFilter(SessionLedgerFilter filter) {
    if (_disposed || captureLedgerFilter == filter) return;
    captureLedgerFilter = filter;
    notifyListeners();
  }

  void selectCaptureLedgerRequest(String? activityId, {bool openFull = false}) {
    if (_disposed) return;
    captureLedgerSelectedId = activityId;
    captureLedgerOpenedId = openFull ? activityId : null;
    notifyListeners();
  }

  void openCaptureRequestsFiltered(SessionLedgerFilter filter) {
    if (_disposed) return;
    _captureViewChosen = true;
    showCaptureRequestRecords = true;
    _captureRecordsAsLedger = true;
    captureLedgerFilter = filter;
    captureLedgerOpenedId = null;
    notifyListeners();
    if (captureLedgerWholeSession && captureLedgerPage == null) {
      unawaited(loadCaptureLedger());
    }
  }

  /// Selects [captureKey], switches to Requests, and opens [activityId] in
  /// the inspector. Used by Search requests' "Open session" action.
  Future<void> openCaptureRequestFromSearch(
    String captureKey,
    String activityId,
  ) async {
    if (_disposed) return;
    selectSection(WorkbenchSection.captures);
    await selectCapture(captureKey);
    if (_disposed) return;
    _captureViewChosen = true;
    showCaptureRequestRecords = true;
    _captureRecordsAsLedger = true;
    captureLedgerWholeSession = true;
    captureLedgerFilter = SessionLedgerFilter.all;
    captureLedgerSelectedId = activityId;
    captureLedgerOpenedId = null;
    notifyListeners();
    await loadCaptureLedger();
  }

  /// Switches to the Conversation tab for [activity], loading up to five
  /// earlier pages if needed, and highlights the message for ~2 seconds.
  /// Returns true when the request is present in the loaded conversation.
  Future<bool> showRequestInConversation(ActivityRecord activity) async {
    if (_disposed) return false;
    final convKey = activity.conversation.id;
    if (captureConversations.any((item) => item.key == convKey)) {
      await selectCaptureConversation(convKey);
    }
    if (_disposed) return false;
    selectCaptureDetailMode(CaptureDetailMode.conversation);
    var found = selectedActivities.any((item) => item.id == activity.id);
    for (
      var step = 0;
      !found && step < 5 && selectedCapturePage?.nextCursor != null;
      step += 1
    ) {
      await loadMoreSelectedCapture();
      if (_disposed) return false;
      found = selectedActivities.any((item) => item.id == activity.id);
    }
    _conversationHighlightTimer?.cancel();
    highlightedConversationActivityId = found ? activity.id : null;
    notifyListeners();
    if (found) {
      _conversationHighlightTimer = Timer(const Duration(seconds: 2), () {
        if (_disposed) return;
        highlightedConversationActivityId = null;
        notifyListeners();
      });
    }
    return found;
  }

  /// Loads the session-level summary (and optional usage) once per selection
  /// and on ledger poll ticks, keeping the header stat row, exact filter tab
  /// counts, and Overview consistent without per-row requests.
  Future<void> refreshCaptureHeaderSummary({bool includeUsage = false}) async {
    final capture = selectedCapture;
    if (_disposed || capture == null || capture.isACP) return;
    final generation = ++_captureHeaderSummaryGeneration;
    final wholeScope = capture.isManual
        ? ActivitySummaryScope(manualCaptureId: capture.id)
        : ActivitySummaryScope(captureRunId: capture.captureRunId!);
    final conversationId = !captureLedgerWholeSession
        ? selectedCaptureConversationKey
        : null;
    final ledgerScope = (conversationId != null && conversationId.isNotEmpty)
        ? (capture.isManual
              ? ActivitySummaryScope(
                  manualCaptureId: capture.id,
                  conversationId: conversationId,
                )
              : ActivitySummaryScope(
                  captureRunId: capture.captureRunId!,
                  conversationId: conversationId,
                ))
        : wholeScope;
    try {
      final whole = await loadActivitySummary(wholeScope);
      if (_disposed || generation != _captureHeaderSummaryGeneration) return;
      captureHeaderSummary = whole;
      if (ledgerScope == wholeScope) {
        captureLedgerScopeSummary = whole;
      } else {
        try {
          final scoped = await loadActivitySummary(ledgerScope);
          if (_disposed || generation != _captureHeaderSummaryGeneration) {
            return;
          }
          captureLedgerScopeSummary = scoped;
        } on Object {
          if (_disposed || generation != _captureHeaderSummaryGeneration) {
            return;
          }
          captureLedgerScopeSummary = null;
        }
      }
      notifyListeners();
      if (includeUsage || captureHeaderUsage == null) {
        try {
          final usage = await loadCaptureUsage(wholeScope, whole.generatedAt);
          if (_disposed || generation != _captureHeaderSummaryGeneration) {
            return;
          }
          captureHeaderUsage = usage;
          notifyListeners();
        } on Object {
          // Optional usage readout never blocks the header or ledger.
        }
      }
    } on Object {
      // Optional summary readout never blocks the session header or ledger.
    }
  }

  void openScriptInLibrary(String? scriptId) {
    if (_disposed) return;
    selectSection(WorkbenchSection.codeLibrary);
  }

  void openAccountInAccounts(String? accountId) {
    if (_disposed) return;
    selectSection(WorkbenchSection.providerAccounts);
  }

  void openNetworkExitInExits(String? exitId) {
    if (_disposed) return;
    selectSection(WorkbenchSection.networkExits);
  }

  void openApprovalsSection() {
    if (_disposed) return;
    selectSection(WorkbenchSection.network);
  }

  /// Loads the first page of the session ledger, or the next older page with
  /// [more]. A [quiet] call refreshes the newest page without a loading state,
  /// for a session that is still running.
  Future<void> loadCaptureLedger({
    bool more = false,
    bool quiet = false,
  }) async {
    final capture = selectedCapture;
    if (_disposed || capture == null || captureLedgerLoading) return;
    final current = captureLedgerPage;
    final cursor = more ? current?.nextCursor : null;
    if (more && cursor == null) return;
    final generation = _captureLedgerGeneration;
    captureLedgerLoading = true;
    if (!quiet) notifyListeners();
    try {
      final page = await _captureActivityPage(
        capture,
        cursor: cursor,
        limit: 100,
      );
      if (_disposed || generation != _captureLedgerGeneration) return;
      captureLedgerPage = mergeLedgerPage(current, page, older: more);
      captureLedgerFailed = false;
      if (!capture.running && (quiet || current != null)) {
        captureFinishedRefreshed = true;
      }
      if (!more) {
        unawaited(refreshCaptureHeaderSummary(includeUsage: current == null));
      }
      if (quiet) _recordSyncSuccess();
    } catch (error) {
      if (_disposed || generation != _captureLedgerGeneration) return;
      // A failed quiet refresh keeps what is on screen and feeds the shared
      // connection-staleness counter without adding a separate error surface.
      if (quiet) {
        _recordPollFailure();
      } else {
        captureLedgerFailed = true;
      }
    }
    captureLedgerLoading = false;
    notifyListeners();
  }

  void _pollCaptureLedger() {
    final capture = selectedCapture;
    if (_disposed ||
        !_pollingVisible ||
        section != WorkbenchSection.captures ||
        capture == null ||
        captureLedgerPage == null ||
        captureLedgerViewers <= 0) {
      return;
    }
    final pending = captureLedgerPage!.items.any(
      (item) => item.status == 'pending',
    );
    if (!capture.running && !pending) return;
    _captureLedgerTick += 1;
    if (_captureLedgerTick % 5 != 0) return;
    unawaited(loadCaptureLedger(quiet: true));
  }

  void selectCaptureRequestRecords(bool show) {
    _captureViewChosen = true;
    if (showCaptureRequestRecords == show) return;
    showCaptureRequestRecords = show;
    notifyListeners();
  }

  void selectCaptureSummarySession(bool session) {
    if (summarizeClientSession == session) return;
    summarizeClientSession = session;
    notifyListeners();
  }

  ActivitySummaryScope? get captureSummaryScope {
    final capture = selectedCapture;
    if (capture == null) return null;
    final identity = selectedCaptureConversation?.conversation.clientIdentity;
    if (summarizeClientSession && identity != null) {
      return ActivitySummaryScope(
        client: identity.client,
        sessionId: identity.sessionId,
      );
    }
    return capture.isManual
        ? ActivitySummaryScope(manualCaptureId: capture.id)
        : ActivitySummaryScope(captureRunId: capture.captureRunId!);
  }

  Future<ExchangeSummary> loadActivitySummary(
    ActivitySummaryScope scope,
  ) async {
    final capture = selectedCapture;
    final revision = capture?.manualCapture?.credentialRevision;
    final bound =
        capture != null &&
        capture.isManual &&
        scope.manualCaptureId == capture.id;
    final summary = await _inspectionRead(() => _api.activitySummary(scope));
    if (bound &&
        (selectedCaptureKey != capture.key ||
            selectedCapture?.manualCapture?.credentialRevision != revision ||
            summary.captureObservation != null &&
                summary.captureObservation!.credentialRevision != revision)) {
      throw const ControlContractException(
        'Capture authorization summary is no longer current',
      );
    }
    return summary;
  }

  Future<RuntimeUsageReport> loadCaptureUsage(
    ActivitySummaryScope scope,
    DateTime at,
  ) {
    // Capture-scoped usage only needs civil days covering the Capture's life.
    // A fixed 366-day window forced ScanUsage to build a 366-row day CTE on
    // every overview poll even when the Capture lasted hours.
    final capture = selectedCapture;
    final start = capture?.createdAt.toUtc() ?? at.toUtc();
    final untilDay = DateTime.utc(
      at.year,
      at.month,
      at.day,
    ).add(const Duration(days: 1));
    final fromDay = DateTime.utc(start.year, start.month, start.day);
    var days = untilDay.difference(fromDay).inDays;
    if (days < 1) days = 1;
    if (days > 366) days = 366;
    return _api.runtimeUsage(
      _usageQuery(days: days, filters: scope.usageFilters, at: at),
    );
  }

  /// Read the independent, body-free ledger for exactly one request. Never use
  /// a broader report as this request's usage when an older Server lacks the
  /// filter or a preview/API implementation ignores it.
  Future<RuntimeUsageReport> loadExchangeUsage(String exchangeId) async {
    final report = await _api.runtimeUsage(
      _usageQuery(days: 366, filters: {'exchange': exchangeId}),
    );
    if (report.filters.length != 1 ||
        report.filters['exchange'] != exchangeId ||
        report.dimension.isNotEmpty ||
        report.total == null ||
        report.total!.agentApiCalls > 1) {
      throw const ControlContractException(
        'request usage does not match its exact scope',
      );
    }
    return report;
  }

  List<ConversationSummary> get captureConversations =>
      selectedCaptureConversations?.items
          .map(ConversationSummary.fromRecord)
          .toList(growable: false) ??
      const [];

  ConversationSummary? get selectedCaptureConversation {
    final key = selectedCaptureConversationKey;
    if (key == null) return null;
    return captureConversations.where((value) => value.key == key).firstOrNull;
  }

  ExchangeDetail? exchangeDetail(
    String exchangeId, {
    String contentView = 'incremental',
  }) {
    final key = '$exchangeId:$contentView';
    final cached = _exchangeDetails.remove(key);
    if (cached != null) _exchangeDetails[key] = cached;
    return cached;
  }

  bool exchangeIsLoading(
    String exchangeId, {
    String contentView = 'incremental',
  }) => _exchangeLoads.containsKey('$exchangeId:$contentView');

  String? exchangeError(
    String exchangeId, {
    String contentView = 'incremental',
  }) => _exchangeErrors['$exchangeId:$contentView']?.message;

  ControlFailure? exchangeFailure(
    String exchangeId, {
    String contentView = 'incremental',
  }) => _exchangeErrors['$exchangeId:$contentView']?.failure;

  RawEvidencePage? rawEvidence(String exchangeId) =>
      _rawEvidencePages[exchangeId];

  bool rawEvidenceIsLoading(String exchangeId) =>
      _loadingRawEvidence.contains(exchangeId);

  String? rawEvidenceError(String exchangeId) => _rawEvidenceErrors[exchangeId];

  String activityAccountLabel(ActivityRecord activity) {
    final id = activity.accountId;
    if (id == null) return '';
    return data?.accounts
            .where((account) => account.id == id)
            .firstOrNull
            ?.displayName ??
        id;
  }

  String activityEndpointLabel(ActivityRecord activity) {
    final environment = data?.environments
        .where((value) => value.id == activity.environmentId)
        .firstOrNull;
    final route = environment?.routes
        .where((value) => value.id == activity.routeId)
        .firstOrNull;
    final endpointId = route?.endpointId;
    if (endpointId == null) return '';
    return data?.endpoints
            .where((endpoint) => endpoint.id == endpointId)
            .firstOrNull
            ?.displayName ??
        endpointId;
  }

  Future<void> initialize() async {
    if (_disposed) return;
    if (!_observingLifecycle) {
      WidgetsFlutterBinding.ensureInitialized().addObserver(this);
      _observingLifecycle = true;
    }
    if (serverManagement) {
      await _ensureUsageTimeZone();
      if (_disposed) return;
    }
    await _refreshDashboard(awaitDetail: false, manual: false);
    if (_disposed) return;
    if (terminalManagement) await _maintainTerminalCommand();
    if (_disposed) return;
    final environmentId = selectedEnvironmentId;
    final revision = selectedEnvironmentRevision;
    if (environmentId != null && revision != null) {
      await inspectEnvironmentRevision(
        environmentId,
        revision,
        navigate: false,
      );
    }
    if (_disposed) return;
    _poller ??= Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_poll()),
    );
    // Follow the visible live conversation independently of slow inventory
    // reads. This bounded point query never reloads accounts or credentials.
    _evidencePoller ??= Timer.periodic(const Duration(seconds: 1), (_) {
      _tickConnectionHealth();
      unawaited(_pollSelectedEvidence());
      _pollCaptureLedger();
    });
    if (storageMoveNotice != null) {
      selectSection(WorkbenchSection.settings);
      selectSettingsTab(
        settingsDestinations.indexOf(SettingsDestination.safety),
      );
    }
  }

  Future<void> refreshRootCA({bool quiet = false}) async {
    if (_disposed || !rootTrustManagement || rootCALoading || rootCAMutating) {
      return;
    }
    if (!quiet) {
      rootCALoading = true;
      rootCAError = null;
      notifyListeners();
    }
    try {
      final status = await _api.rootCA();
      if (_disposed) return;
      rootCAStatus = status;
      final guideIntent = rootCAGuideIntent;
      if (guideIntent != null && status.certificatePresent == 'absent') {
        rootCAGuideIntent = null;
      }
      rootCAError = null;
      rootCALoading = false;
      notifyListeners();
    } catch (error) {
      if (_disposed || quiet) return;
      rootCALoading = false;
      rootCAError = _describeError(error);
      notifyListeners();
    }
  }

  Future<bool> installAndTrustRootCA() => _installAndTrustRootCA();

  Future<bool> openRootCARemovalGuide() =>
      _showRootCAGuide(RootCAGuideIntent.remove);

  Future<bool> replaceRootCA() async {
    final current = rootCAStatus;
    if (current != null && current.certificatePresent != 'absent') {
      return _showRootCAGuide(RootCAGuideIntent.replace);
    }
    final accepted = await _applyRootCAAction(
      (status) => _api.replaceRootCA(status),
    );
    if (accepted && rootCARestartRequired && _restartRuntime != null) {
      await restartForRootReset();
    }
    return accepted;
  }

  Future<bool> _showRootCAGuide(RootCAGuideIntent intent) async {
    if (_disposed ||
        rootCAStatus == null ||
        rootCAMutating ||
        rootCARestartRequired) {
      return false;
    }
    rootCAError = null;
    operationNotice = null;
    rootCAGuideIntent = intent;
    notifyListeners();
    return true;
  }

  Future<bool> _installAndTrustRootCA() async {
    final current = rootCAStatus;
    final installer = _rootTrustInstaller;
    if (_disposed ||
        current == null ||
        installer == null ||
        rootCAMutating ||
        rootCARestartRequired) {
      return false;
    }
    rootCAMutating = true;
    rootCAError = null;
    operationNotice = null;
    notifyListeners();
    try {
      final material = await _api.rootCAMaterial(current);
      await installer.install(material);
      if (_disposed) return false;
      final observed = await _api.rootCA();
      if (_disposed) return false;
      rootCAStatus = observed;
      rootCAMutating = false;
      if (observed.rootRevision != current.rootRevision ||
          observed.fingerprint != current.fingerprint ||
          !observed.installed) {
        rootCAError = 'root_trust_install_not_confirmed';
        notifyListeners();
        return false;
      }
      rootCAGuideIntent = null;
      operationNotice = 'root_ca_updated';
      _launchesStoppedBeforeRootTrust = {
        ...?_launchesStoppedBeforeRootTrust,
        for (final capture in data?.captures ?? const <CaptureRecord>[])
          if (capture.stoppedBeforeStart) capture.key,
      };
      notifyListeners();
      return true;
    } catch (error) {
      if (_disposed) return false;
      try {
        rootCAStatus = await _api.rootCA();
      } on Object {
        // Preserve the installation failure as the actionable primary error.
      }
      if (_disposed) return false;
      rootCAMutating = false;
      rootCAError = switch (error) {
        RootTrustInstallerException exception =>
          'root_trust_install_${exception.failure.name}',
        _ => _describeError(error),
      };
      notifyListeners();
      return false;
    }
  }

  Future<void> restartForRootReset() async {
    final restart = _restartRuntime;
    if (_disposed || restart == null) return;
    await restart();
  }

  Future<bool> _applyRootCAAction(
    Future<RootCAActionResult> Function(RootCAStatus current) call,
  ) async {
    final current = rootCAStatus;
    if (_disposed ||
        current == null ||
        rootCAMutating ||
        rootCARestartRequired) {
      return false;
    }
    rootCAMutating = true;
    rootCAError = null;
    operationNotice = null;
    notifyListeners();
    try {
      final result = await call(current);
      if (_disposed) return false;
      rootCAStatus = result.status;
      rootCAMutating = false;
      rootCARestartRequired = result.restartRequired;
      final accepted = result.completed || result.restartRequired;
      operationNotice = accepted
          ? result.restartRequired
                ? 'root_ca_restart_required'
                : 'root_ca_updated'
          : null;
      notifyListeners();
      return accepted;
    } catch (error) {
      if (_disposed) return false;
      rootCAMutating = false;
      rootCAError = _describeError(error);
      notifyListeners();
      return false;
    }
  }

  Future<void> refresh({
    bool selectDefaults = false,
    bool manual = false,
  }) async {
    await _refreshDashboard(selectDefaults: selectDefaults, manual: manual);
  }

  Future<bool> refreshCodexReauthorizationAccount() =>
      _refreshDashboard(awaitDetail: false, manual: false);

  Future<bool> _refreshDashboard({
    bool selectDefaults = false,
    bool awaitDetail = true,
    bool manual = false,
  }) async {
    if (_disposed || inventoryMutating || environmentMutating) return false;
    unawaited(transparentCapture?.refresh());
    final generation = ++_dashboardGeneration;
    captureOverviewRefresh += 1;
    if (manual) {
      manualRefreshGeneration += 1;
      manualRefreshInFlight = true;
      manualRefreshFailure = null;
    }
    if (data == null) loading = true;
    errorMessage = null;
    errorDiagnostic = null;
    notifyListeners();
    try {
      final updated = await _api.loadDashboard();
      if (_disposed || generation != _dashboardGeneration) {
        if (manual && manualRefreshInFlight) {
          manualRefreshInFlight = false;
          if (!_disposed) notifyListeners();
        }
        return false;
      }
      _inventoryFailureStatus = null;
      data = updated;
      _repairDashboardSelections(updated, forceCaptureDefault: selectDefaults);
      // The detail of the selected session loads below either way.
      _selectionChangedForSetup = false;
      loading = false;
      _recordSyncSuccess(fromManual: manual);
      _syncShellBridge();
      _startProviderAccountQuotaPolling();
      notifyListeners();
      final refreshes = <Future<void>>[
        refreshPendingApprovals(),
        _refreshProtocolPaths(generation),
      ];
      if (selectedCapture != null) {
        // Explicit refresh awaits visible evidence; initialization and account
        // readiness remain independent of this optional read. Approval
        // discovery starts concurrently in both cases.
        final detail = _loadCaptureDetail(selectedCapture!);
        if (awaitDetail) {
          refreshes.add(detail);
        } else {
          unawaited(detail);
        }
      }
      await Future.wait(refreshes);
      if (section == WorkbenchSection.network) {
        unawaited(_refreshNetwork());
      }
      if (section == WorkbenchSection.settings ||
          section == WorkbenchSection.usage) {
        if (serverManagement) await refreshServerManagement();
        if (section == WorkbenchSection.settings && terminalManagement) {
          await refreshTerminalCommand();
        }
        if (section == WorkbenchSection.settings && rootTrustManagement) {
          await refreshRootCA();
        }
      }
      if (manual && !_disposed && generation == _dashboardGeneration) {
        manualRefreshInFlight = false;
        _manualRefreshCheckVisible = true;
        lastManualRefreshSucceededAt = _clock();
        _refreshCheckTimer?.cancel();
        _refreshCheckTimer = Timer(const Duration(seconds: 2), () {
          _manualRefreshCheckVisible = false;
          if (!_disposed) notifyListeners();
        });
        notifyListeners();
      }
    } catch (error) {
      if (_disposed || generation != _dashboardGeneration) {
        if (manual && manualRefreshInFlight) {
          manualRefreshInFlight = false;
          if (!_disposed) notifyListeners();
        }
        return false;
      }
      loading = false;
      if (manual) {
        manualRefreshInFlight = false;
        if (data != null) {
          manualRefreshFailure = ControlFailure.from(error);
        }
      }
      if (error is DashboardUnavailable) _inventoryFailureStatus = error.status;
      errorMessage = _describeError(error);
      errorDiagnostic = _describeDiagnostic(error);
      notifyListeners();
      return false;
    }
    return !_disposed && generation == _dashboardGeneration;
  }

  bool get _pollNeedsInventory =>
      section == WorkbenchSection.captures ||
      section == WorkbenchSection.settings ||
      section == WorkbenchSection.usage ||
      // Account settings can change on another client; the open editor must
      // observe the remote revision before the next local edit.
      section == WorkbenchSection.providerAccounts;

  Future<void> _poll() async {
    if (_disposed ||
        !_pollingVisible ||
        _pollInFlight ||
        loading ||
        captureDirectoryLoading ||
        mutating ||
        networkMutating ||
        inventoryMutating ||
        environmentMutating) {
      return;
    }
    _pollInFlight = true;
    _pollStartedAt = _clock();
    final generation = _dashboardGeneration;
    try {
      // Off Captures/Settings/Usage/Accounts, only refresh readiness —
      // inventory rides section switches and explicit mutations.
      if (!_pollNeedsInventory && _api is RuntimeStatusReader) {
        await _pollRuntimeStatusOnly(generation);
        if (section == WorkbenchSection.network) {
          await _refreshNetwork(quiet: true);
        }
        return;
      }
      final updated = await _api.loadDashboard();
      if (_disposed ||
          generation != _dashboardGeneration ||
          inventoryMutating) {
        return;
      }
      final previous = data;
      final hadInventoryFailure = _inventoryFailureStatus != null;
      final hadStaleOrRefreshFailure =
          connectionStale ||
          _wasConnectionStale ||
          manualRefreshFailure != null;
      _inventoryFailureStatus = null;
      data = _mergePolledDashboard(previous, updated);
      _repairDashboardSelections(data!);
      _recordSyncSuccess();
      _syncShellBridge();
      _startProviderAccountQuotaPolling();
      final setupSelection = _selectionChangedForSetup;
      _selectionChangedForSetup = false;
      if (hadInventoryFailure ||
          hadStaleOrRefreshFailure ||
          setupSelection ||
          !_sameDashboard(previous, data!)) {
        notifyListeners();
      }
      if (setupSelection && selectedCapture != null) {
        unawaited(_loadCaptureDetail(selectedCapture!));
      }
      if (section != WorkbenchSection.network) {
        await refreshPendingApprovals(quiet: true);
      }
      final capture = selectedCapture;
      // A Capture opened before the first retained body latches stats-only.
      // While it is still running, re-probe so a later full body remounts the
      // directory instead of staying on statistics until a manual refresh.
      if (section == WorkbenchSection.captures &&
          capture != null &&
          capture.running &&
          _summaryBodiesAbsent) {
        final scope = capture.isManual
            ? ActivitySummaryScope(manualCaptureId: capture.id)
            : ActivitySummaryScope(captureRunId: capture.captureRunId!);
        try {
          final summary = await loadActivitySummary(scope);
          if (summary.contentBodiesAvailable == true) {
            _summaryBodiesAbsent = false;
            await _loadCaptureDetail(capture, quiet: true);
          }
        } on Object {
          // Keep the latched statistics view; the next tick retries.
        }
      }
      // Native tool chrome is off the stats-only overview; do not poll it.
      if (!_captureBodiesKnownAbsent) {
        await refreshNativeTools();
      }
      // Stats-only Captures already refresh counts on the 15s overview timer.
      // Reloading conversations(200) here only re-arms the identity indexer.
      if (section == WorkbenchSection.captures &&
          capture != null &&
          !_evidencePollInFlight &&
          !_captureBodiesKnownAbsent &&
          (captureDetailError != null ||
              (!capture.running &&
                  !selectedActivities.any(
                    (item) => item.status == 'pending',
                  )))) {
        await _loadCaptureDetail(capture, quiet: true);
      }
      if (section == WorkbenchSection.network) {
        await _refreshNetwork(quiet: true);
      }
      if (section == WorkbenchSection.settings ||
          section == WorkbenchSection.usage) {
        if (serverManagement) await refreshServerManagement(quiet: true);
        if (section == WorkbenchSection.settings && terminalManagement) {
          await refreshTerminalCommand(quiet: true);
        }
        if (section == WorkbenchSection.settings) {
          unawaited(transparentCapture?.refresh());
        }
      }
    } catch (error) {
      // A transient poll must not replace useful evidence with an error page.
      // Valid health evidence must still survive failed inventory reads.
      if (!_disposed && generation == _dashboardGeneration) {
        _recordPollFailure();
        if (error is DashboardUnavailable) {
          final previous = runtimeStatus;
          _inventoryFailureStatus = error.status;
          if (previous == null || !_sameRuntimeStatus(previous, error.status)) {
            notifyListeners();
          }
        }
      }
    } finally {
      _pollInFlight = false;
      _pollStartedAt = null;
    }
  }

  Future<void> _pollRuntimeStatusOnly(int generation) async {
    final status = await (_api as RuntimeStatusReader).loadRuntimeStatus();
    if (_disposed || generation != _dashboardGeneration || data == null) {
      return;
    }
    final previous = data!;
    final hadInventoryFailure = _inventoryFailureStatus != null;
    final hadStaleOrRefreshFailure =
        connectionStale || _wasConnectionStale || manualRefreshFailure != null;
    _inventoryFailureStatus = null;
    _recordSyncSuccess();
    if (_sameRuntimeStatus(previous.status, status) &&
        !hadInventoryFailure &&
        !hadStaleOrRefreshFailure) {
      return;
    }
    data = DashboardData(
      status: status,
      captures: previous.captures,
      captureNextCursor: previous.captureNextCursor,
      environments: previous.environments,
      endpoints: previous.endpoints,
      accounts: previous.accounts,
    );
    notifyListeners();
  }

  /// Launch summary EXISTS or directory AvailableBodies already proved that no
  /// full conversation body remains. Statistics do not need the activity
  /// timeline, so evidence polling must not refill an empty page every second.
  bool _summaryBodiesAbsent = false;

  bool get captureBodiesKnownAbsent =>
      _summaryBodiesAbsent ||
      (captureConversations.isNotEmpty &&
          captureConversations.every(
            (conversation) => conversation.latest.contentAvailable == false,
          ));

  bool get _captureBodiesKnownAbsent => captureBodiesKnownAbsent;

  Future<void> _pollSelectedEvidence() async {
    final capture = selectedCapture;
    if (_disposed ||
        !_pollingVisible ||
        section != WorkbenchSection.captures ||
        capture == null ||
        _evidencePollInFlight ||
        _captureDetailLoads != 0 ||
        captureDetailError != null ||
        loading ||
        detailLoading ||
        captureActivitiesLoading ||
        inventoryMutating ||
        environmentMutating ||
        _captureBodiesKnownAbsent ||
        (!capture.running &&
            !selectedActivities.any((item) => item.status == 'pending'))) {
      return;
    }
    _evidencePollInFlight = true;
    final generation = _selectionGeneration;
    final conversationKey = selectedCaptureConversationKey;
    try {
      if (conversationKey == null || capture.isManual) {
        // A manual Capture can receive independent Exchanges after its first.
        // Probe the newest Activity without reloading its directory each tick.
        final latest = await _captureActivityPage(capture, limit: 1);
        if (_disposed ||
            generation != _selectionGeneration ||
            capture.key != selectedCaptureKey ||
            conversationKey != selectedCaptureConversationKey) {
          return;
        }
        final newest = captureConversations.firstOrNull;
        final observed = latest.items.firstOrNull;
        if (observed != null &&
            (newest == null ||
                observed.id != newest.latest.id ||
                observed.occurredAt != newest.latest.occurredAt ||
                observed.reasonCode != newest.latest.reasonCode ||
                observed.status != newest.latest.status ||
                observed.contentAvailable != newest.latest.contentAvailable)) {
          await _loadCaptureDetail(
            capture,
            quiet: true,
            followLatest: capture.isManual && conversationKey == newest?.key,
          );
          return;
        }
        if (conversationKey == null ||
            !selectedActivities.any((item) => item.status == 'pending')) {
          return;
        }
      }
      final latest = await _captureActivityPage(
        capture,
        conversationId: conversationKey,
        limit: 100,
      );
      if (_disposed ||
          generation != _selectionGeneration ||
          capture.key != selectedCaptureKey ||
          conversationKey != selectedCaptureConversationKey) {
        return;
      }
      if (latest.items.isEmpty) {
        // A pending Exchange can acquire its native Conversation on completion.
        // Resolve that identity before replacing a useful visible timeline.
        await _loadCaptureDetail(capture, quiet: true);
        return;
      }
      final current = selectedCapturePage;
      if (current != null &&
          current.nextCursor == latest.nextCursor &&
          current.items.length == latest.items.length &&
          current.items.indexed.every((entry) {
            final other = latest.items[entry.$1];
            return entry.$2.id == other.id &&
                entry.$2.occurredAt == other.occurredAt &&
                entry.$2.reasonCode == other.reasonCode &&
                entry.$2.status == other.status &&
                entry.$2.contentAvailable == other.contentAvailable;
          })) {
        return;
      }
      selectedCapturePage = _reconcileCaptureConversationPage(current, latest);
      _cacheCaptureConversationPage(
        capture.key,
        conversationKey,
        selectedCapturePage!,
      );
      notifyListeners();
    } catch (_) {
      // Background failure retains readable evidence. Explicit refresh exposes
      // errors, and the ordinary directory poll repairs changed identities.
    } finally {
      _evidencePollInFlight = false;
    }
  }

  Future<void> loadMoreCaptures() async {
    final current = data;
    final cursor = current?.captureNextCursor;
    if (_disposed ||
        loading ||
        inventoryMutating ||
        environmentMutating ||
        current == null ||
        cursor == null ||
        captureDirectoryLoading) {
      return;
    }
    captureDirectoryLoading = true;
    captureDirectoryError = null;
    final generation = _dashboardGeneration;
    notifyListeners();
    try {
      final page = await _api.captures(cursor: cursor);
      if (_disposed ||
          generation != _dashboardGeneration ||
          inventoryMutating) {
        if (!_disposed) {
          captureDirectoryLoading = false;
          notifyListeners();
        }
        return;
      }
      final merged = <String, CaptureRecord>{
        for (final capture in current.captures) capture.key: capture,
        for (final capture in page.items) capture.key: capture,
      };
      data = _dashboardWith(
        current,
        captures: merged.values.toList(growable: false),
        captureNextCursor: page.nextCursor,
        replaceCaptureCursor: true,
      );
      captureDirectoryLoading = false;
      notifyListeners();
    } catch (error) {
      if (_disposed) return;
      captureDirectoryLoading = false;
      captureDirectoryError = _describeError(error);
      notifyListeners();
    }
  }

  void selectSection(WorkbenchSection value) {
    if (value == WorkbenchSection.usage && !serverManagement) return;
    if (section == value) return;
    if (section == WorkbenchSection.settings) {
      remoteConnectionGuideRequested = false;
      _pendingAccessFocus = null;
    }
    section = value;
    operationNotice = null;
    notifyListeners();
    if (value == WorkbenchSection.network && networkData == null) {
      unawaited(_refreshNetwork());
    }
    if (value == WorkbenchSection.settings || value == WorkbenchSection.usage) {
      if (value == WorkbenchSection.settings) {
        unawaited(transparentCapture?.refresh());
      }
      if (serverManagement &&
          (serverAccess == null ||
              runtimeUsers == null ||
              value == WorkbenchSection.usage)) {
        unawaited(refreshServerManagement());
      }
      if (terminalManagement && terminalCommand == null) {
        unawaited(refreshTerminalCommand());
      }
      if (value == WorkbenchSection.settings &&
          rootTrustManagement &&
          rootCAStatus == null) {
        unawaited(refreshRootCA());
      }
    }
  }

  void selectSettingsTab(int value) {
    if (value < 0 ||
        value >= settingsDestinations.length ||
        settingsTab == value) {
      return;
    }
    settingsTab = value;
    notifyListeners();
    if (settingsDestinations[value] == SettingsDestination.safety &&
        storageLocation == null) {
      unawaited(refreshStorageLocation());
    }
  }

  Future<void> refreshStorageLocation() async {
    if (_disposed) return;
    final running = _storageLocationRefresh;
    if (running != null) {
      _storageLocationRefreshRequested = true;
      await running;
      return;
    }
    final completion = Completer<void>();
    final refresh = completion.future;
    _storageLocationRefresh = refresh;
    try {
      await _refreshStorageLocationLoop();
    } finally {
      if (identical(_storageLocationRefresh, refresh)) {
        _storageLocationRefresh = null;
      }
      completion.complete();
      if (!_disposed) {
        storageLocationLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _refreshStorageLocationLoop() async {
    storageLocationLoading = true;
    do {
      _storageLocationRefreshRequested = false;
      final generation = _storageLocationGeneration;
      storageLocationFailed = false;
      notifyListeners();
      try {
        final location = await _api.storageLocation();
        if (_disposed) return;
        // Cleanup acceptance invalidates both the statistics and certificate
        // from earlier reads. The owner drains the queued fresh read below.
        if (generation != _storageLocationGeneration) continue;
        previousStorageLocation = storageLocation;
        storageLocation = location;
        if (storageCleanupNotice == 'settings.storage.cleanup_pending' &&
            !location.cleanupPreview.cleanupPending &&
            location.lastCleanup != null) {
          storageCleanupNotice = location.lastCleanup!.countsIncomplete
              ? 'settings.storage.cleanup_partial'
              : 'settings.storage.cleanup_complete';
        }
      } catch (_) {
        if (_disposed) return;
        if (generation == _storageLocationGeneration) {
          storageLocationFailed = true;
        }
      }
    } while (_storageLocationRefreshRequested && !_disposed);
  }

  Future<DeletionOutcome> cleanupExpiredEvidence() async {
    if (_disposed || storageCleanupRunning) {
      throw const ControlContractException('storage cleanup is unavailable');
    }
    storageCleanupRunning = true;
    storageCleanupNotice = null;
    storageCleanupError = null;
    notifyListeners();
    try {
      final outcome = await _api.cleanupExpiredEvidence();
      if (_disposed) {
        throw const ControlContractException('storage cleanup is unavailable');
      }
      if (outcome.deleted) {
        ++_storageLocationGeneration;
        storageCleanupNotice = outcome.released?.cleanupPending == true
            ? 'settings.storage.cleanup_pending'
            : outcome.released?.countsIncomplete == true
            ? 'settings.storage.cleanup_partial'
            : 'settings.storage.cleanup_complete';
        _invalidateEvidenceCaches();
      }
      unawaited(refreshStorageLocation());
      return outcome;
    } catch (error) {
      if (!_disposed) storageCleanupError = _describeError(error);
      rethrow;
    } finally {
      if (!_disposed) {
        storageCleanupRunning = false;
        notifyListeners();
      }
    }
  }

  Future<DeletionReleased?> loadEvidenceClearPreview() async {
    if (_disposed || storageArchivePreviewLoading) return null;
    storageArchivePreviewLoading = true;
    storageArchivePreviewError = null;
    notifyListeners();
    try {
      final preview = await _api.evidenceClearPreview();
      if (_disposed) return null;
      return preview;
    } catch (error) {
      if (!_disposed) storageArchivePreviewError = _describeError(error);
      return null;
    } finally {
      if (!_disposed) {
        storageArchivePreviewLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> relocateStorage(String target) async {
    final action = moveStorage;
    if (action == null) return;
    await _runStorageAction(() => action(target));
  }

  Future<void> createStorageBackup(String target) async {
    final action = backupStorage;
    if (action == null) return;
    await _runStorageAction(() => action(target));
  }

  Future<void> restoreStorageBackup(StorageRestoreSelection selection) async {
    final action = restoreStorage;
    if (action == null) return;
    await _runStorageAction(() => action(selection));
  }

  Future<void> _runStorageAction(Future<void> Function() action) async {
    if (_disposed || storageMoving) return;
    storageMoving = true;
    storageMoveFailure = null;
    storageMoveNotice = null;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      if (_disposed) return;
      storageMoveFailure = storageMoveErrorKey(error);
    } finally {
      if (!_disposed) {
        storageMoving = false;
        notifyListeners();
      }
    }
  }

  Future<String?> pickStorageDirectory() async {
    return _pickStoragePath(chooseStorageDirectory);
  }

  Future<String?> pickStorageBackupDirectory() async {
    return _pickStoragePath(chooseStorageBackupDirectory);
  }

  Future<StorageRestoreSelection?> pickStorageRestore() async {
    if (_disposed || storageMoving || chooseStorageRestore == null) return null;
    try {
      return await chooseStorageRestore!();
    } catch (_) {
      if (!_disposed) {
        storageMoveFailure = 'settings.storage.picker_failed';
        notifyListeners();
      }
      return null;
    }
  }

  Future<String?> _pickStoragePath(Future<String?> Function()? picker) async {
    if (_disposed || storageMoving || picker == null) return null;
    try {
      return await picker();
    } catch (_) {
      if (!_disposed) {
        storageMoveFailure = 'settings.storage.picker_failed';
        notifyListeners();
      }
      return null;
    }
  }

  static String storageMoveErrorKey(Object error) {
    final code = error.toString();
    return 'settings.storage.${const {'storage_target_invalid', 'storage_in_use', 'storage_copy_failed', 'storage_validation_failed', 'storage_settings_invalid', 'backup_validation_failed', 'backup_incompatible'}.contains(code) ? code : 'storage_copy_failed'}';
  }

  void openRuntimeUsersSettings() {
    if (!serverManagement) return;
    settingsTab = settingsDestinations.indexOf(SettingsDestination.users);
    section = WorkbenchSection.settings;
    operationNotice = null;
    notifyListeners();
    if (runtimeUsers == null || serverAccess == null) {
      unawaited(refreshServerManagement());
    }
  }

  /// Opens Access and launch on [focus]: the Terminal command for starting
  /// an agent on this Mac, or the remote guide for a browser or another
  /// computer.
  void openAccessSettings({AccessFocus focus = AccessFocus.terminal}) {
    if (!accessSettingsAvailable) return;
    settingsTab = settingsDestinations.indexOf(SettingsDestination.access);
    remoteConnectionGuideRequested = focus == AccessFocus.remote;
    _pendingAccessFocus = focus;
    section = WorkbenchSection.settings;
    operationNotice = null;
    notifyListeners();
    if (terminalManagement && terminalCommand == null) {
      unawaited(refreshTerminalCommand());
    }
    if (serverManagement && (runtimeUsers == null || serverAccess == null)) {
      unawaited(refreshServerManagement());
    }
  }

  /// Hidden with 'Hide guide' for the rest of this app session.
  bool setupGuideHidden = false;

  /// Shown again from Access and launch, even after the first request.
  bool _setupGuideRequested = false;

  /// The session whose first request completed the setup guide. It carries
  /// the 'Connected' notice until that is dismissed.
  String? setupConnectedCaptureKey;

  /// The connected session, when it was already open from the guide as its
  /// first request arrived.
  String? _setupBackCaptureKey;

  /// Whether [captureKey], opened from the guide, keeps its way back to the
  /// guide while it shows the 'Connected' notice.
  bool keepsSetupBack(String captureKey) =>
      _setupBackCaptureKey == captureKey &&
      setupConnectedCaptureKey == captureKey;

  bool? _setupGuideWasEligible;
  bool _selectionChangedForSetup = false;

  /// Whether Sessions shows the setup guide when its filter is empty: until
  /// the first request of any session arrives, unless it was hidden. Decided
  /// from every loaded session, never from a filtered list.
  bool get setupGuideEligible => _setupGuideEligibleFor(data);

  bool _setupGuideEligibleFor(DashboardData? value) {
    if (value == null || setupGuideHidden || !accessSettingsAvailable) {
      return false;
    }
    if (_setupGuideRequested) return true;
    return value.captureNextCursor == null &&
        !value.captures.any((capture) => capture.observation == 'observed');
  }

  void hideSetupGuide() {
    if (setupGuideHidden) return;
    setupGuideHidden = true;
    _setupGuideRequested = false;
    final current = data;
    if (current != null) _repairDashboardSelections(current);
    final capture = selectedCapture;
    if (capture != null && selectedAssignment == null && !detailLoading) {
      unawaited(_loadCaptureDetail(capture));
    }
    notifyListeners();
  }

  /// Opens Sessions on the setup guide, from Access and launch.
  void showSetupGuide() {
    setupGuideHidden = false;
    _setupGuideRequested = true;
    _setupGuideWasEligible = true;
    // Leaving Settings forgets where a link into Access and launch pointed.
    remoteConnectionGuideRequested = false;
    _pendingAccessFocus = null;
    section = WorkbenchSection.captures;
    operationNotice = null;
    if (selectedCaptureKey != null) {
      selectedCaptureKey = null;
      _resetCaptureDetail();
    }
    notifyListeners();
    unawaited(refreshSetupFacts());
  }

  /// Leaves the session opened from the guide and shows the guide again,
  /// asking for it when its last step has completed meanwhile.
  void backToSetupGuide() {
    if (!setupGuideEligible) {
      showSetupGuide();
      return;
    }
    if (selectedCaptureKey == null) return;
    selectedCaptureKey = null;
    _resetCaptureDetail();
    operationNotice = null;
    notifyListeners();
  }

  void dismissSetupConnected() {
    if (setupConnectedCaptureKey == null) return;
    setupConnectedCaptureKey = null;
    notifyListeners();
  }

  /// Rereads what the guide's steps depend on: the Terminal command, the
  /// certificate and, on a Server, its address. Called when the guide or
  /// Access and launch shows and when the window regains focus; never on the
  /// five-second poll, because the Terminal command check starts the
  /// packaged binary.
  ///
  /// [checkShell] also asks the login shell whether a new Terminal window
  /// finds the command, which starts the person's shell and runs their
  /// profile: only the guide and Access and launch ask, while on screen.
  /// Calls that overlap share one read, so a focus reads the packaged binary
  /// and the certificate once.
  Future<void> refreshSetupFacts({bool checkShell = false}) {
    if (_disposed) return Future<void>.value();
    if (checkShell) _requestShellCheck();
    final inFlight = _setupFactsRead;
    if (inFlight != null) {
      // A shell check asked for after the read began runs once it ends.
      return checkShell
          ? inFlight.then((_) => _runRequestedShellCheck())
          : inFlight;
    }
    final read = _readSetupFacts();
    _setupFactsRead = read;
    return read.whenComplete(() {
      if (identical(_setupFactsRead, read)) _setupFactsRead = null;
    });
  }

  Future<void>? _setupFactsRead;

  Future<void> _readSetupFacts() async {
    await Future.wait([
      if (terminalManagement)
        refreshTerminalCommand(quiet: terminalCommand != null),
      if (rootTrustManagement) refreshRootCA(quiet: rootCAStatus != null),
      // A Server's guide shows its own address in the commands.
      if (!terminalManagement && serverManagement && serverAccess == null)
        refreshServerManagement(quiet: true),
    ]);
  }

  /// The releases of an agent this build can connect through ViberMate on
  /// this machine; null when the Runtime does not say.
  List<String>? supportedClientVersions(String clientAdapterId) {
    final api = _api;
    return api is SupportedClientVersionsSource
        ? (api as SupportedClientVersionsSource).supportedClientVersions(
            clientAdapterId,
          )
        : null;
  }

  /// Settings > Safety and data, where saved requests are kept and deleted.
  void openSafetySettings() {
    selectSection(WorkbenchSection.settings);
    selectSettingsTab(settingsDestinations.indexOf(SettingsDestination.safety));
  }

  void openUpdateSettings() {
    settingsTab = settingsDestinations.indexOf(SettingsDestination.preferences);
    section = WorkbenchSection.settings;
    operationNotice = null;
    notifyListeners();
  }

  String get appProductBuild => productVersionLabel;

  String? get runtimeReleaseBuild {
    final build = data?.status.productBuild;
    return build != null && parseProductVersion(build) != null ? build : null;
  }

  bool get runtimeBuildMismatch {
    final runtime = runtimeReleaseBuild;
    return runtime != null &&
        compareProductVersions(
              parseProductVersion(runtime)!,
              parseProductVersion(productVersionLabel)!,
            ) !=
            0;
  }

  bool get terminalBuildMismatch {
    final status = terminalCommand;
    if (status == null || status.installedBuild == null) return false;
    final source = parseProductVersion(status.sourceBuild);
    final installed = parseProductVersion(status.installedBuild!);
    return source != null &&
        installed != null &&
        compareProductVersions(source, installed) != 0;
  }

  Future<void> checkProductUpdate() async {
    if (_disposed || productUpdateLoading) return;
    productUpdateLoading = true;
    notifyListeners();
    ProductUpdateResult result;
    try {
      result = await _productUpdateService.check();
    } on Object {
      result = ProductUpdateResult(
        state: ProductUpdateState.unavailable,
        channel: ProductInstallChannel.manual,
        checkedAt: _clock().toUtc(),
      );
    }
    if (_disposed) return;
    productUpdate = result;
    productUpdateLoading = false;
    notifyListeners();
  }

  Future<void> refreshServerManagement({bool quiet = false}) async {
    if (section == WorkbenchSection.usage) {
      await refreshUsage(quiet: quiet);
      return;
    }
    if (_disposed ||
        !serverManagement ||
        serverManagementLoading ||
        runtimeUserMutating) {
      return;
    }
    if (!quiet) {
      serverManagementLoading = true;
      serverManagementError = null;
      notifyListeners();
    }
    try {
      final requests = <Future<Object>>[
        _api.serverAccess(),
        _api.runtimeUsers(),
      ];
      final updated = await Future.wait<Object>(requests);
      if (_disposed) return;
      serverAccess = updated[0] as RuntimeServerAccess;
      runtimeUsers = List<RuntimeUser>.unmodifiable(
        updated[1] as List<RuntimeUser>,
      );
      await _loadServerIpAllowlist();
      if (_disposed) return;
      serverManagementLoading = false;
      serverManagementError = null;
      notifyListeners();
    } catch (error) {
      if (_disposed || quiet) return;
      serverManagementLoading = false;
      serverManagementError = _describeError(error);
      notifyListeners();
    }
  }

  // The allowlist is one panel of Server management; failing to read it must
  // not make users, access and the rest unavailable.
  Future<void> _loadServerIpAllowlist() async {
    final generation = ++_serverIpAllowlistReadGeneration;
    try {
      final loaded = await _api.serverIpAllowlist();
      if (!_disposed && generation == _serverIpAllowlistReadGeneration) {
        serverIpAllowlist = loaded;
      }
    } catch (_) {}
  }

  /// Saves [ranges] as the Server IP allowlist. Returns null when saved, or
  /// the error that explains why not. After a conflict the latest stored list
  /// is loaded so the Owner reviews it before saving again.
  Future<Object?> saveServerIpAllowlist(
    List<String> ranges, {
    int? baseRevision,
  }) async {
    final current = serverIpAllowlist;
    if (_disposed || !serverManagement || current == null) {
      return StateError('Server IP allowlist is unavailable');
    }
    if (serverIpAllowlistSaving) {
      return StateError('Server IP allowlist is already being saved');
    }
    serverIpAllowlistSaving = true;
    notifyListeners();
    try {
      final saved = await _api.replaceServerIpAllowlist(
        revision: baseRevision ?? current.revision,
        ranges: ranges,
      );
      if (_disposed) return null;
      // Acknowledged mutations supersede every read started before them.
      _serverIpAllowlistReadGeneration++;
      serverIpAllowlist = saved;
      _serverIpAllowlistDraft = null;
      serverIpAllowlistSaving = false;
      notifyListeners();
      return null;
    } catch (error) {
      if (_disposed) return error;
      if (error is ControlProblem && error.status == 409) {
        await _loadServerIpAllowlist();
        if (_disposed) return error;
        // The panel shows the latest list for review; the draft was for
        // a list that no longer exists.
        _serverIpAllowlistDraft = null;
      }
      serverIpAllowlistSaving = false;
      notifyListeners();
      return error;
    }
  }

  Future<RuntimeUsageReport> loadUsagePage(RuntimeUsageQuery query) =>
      _api.runtimeUsage(query);

  Future<void> refreshUsage({bool quiet = false}) async {
    if (_disposed || !serverManagement) return;
    if (!_usageTimeZoneResolved) {
      await _ensureUsageTimeZone();
      if (_disposed) return;
    }
    final query = _usageQuery();
    final key = query.toQueryParameters().toString();
    if (_usageRefreshKey == key && _usageRefresh != null) {
      return _usageRefresh!;
    }
    if (quiet &&
        _usageLastChecked != null &&
        _clock().difference(_usageLastChecked!) < const Duration(seconds: 15)) {
      return;
    }
    _usageRefreshKey = key;
    final generation = ++_usageGeneration;
    final future = _loadUsage(query, generation).whenComplete(() {
      if (generation == _usageGeneration) _usageRefresh = null;
    });
    _usageRefresh = future;
    return future;
  }

  Future<void> _loadUsage(RuntimeUsageQuery query, int generation) async {
    usageLoading = true;
    usageError = null;
    _usageLastChecked = _clock();
    notifyListeners();
    try {
      final report = await _api.runtimeUsage(query);
      if (_disposed || generation != _usageGeneration) return;
      runtimeUsage = report;
    } catch (error) {
      if (_disposed || generation != _usageGeneration) return;
      usageError = _describeError(error);
    } finally {
      if (!_disposed && generation == _usageGeneration) {
        usageLoading = false;
        notifyListeners();
      }
    }
  }

  DateTime usageTodayCivilDate({DateTime? at}) {
    final instant = at ?? _clock();
    final localized = usageTimeZoneFallback
        ? instant.toUtc()
        : instant.toLocal();
    return DateTime.utc(localized.year, localized.month, localized.day);
  }

  RuntimeUsageQuery _usageQuery({
    int? days,
    Map<String, String> filters = const {},
    DateTime? at,
  }) {
    final until = usageTodayCivilDate(at: at).add(const Duration(days: 1));
    final from = until.subtract(Duration(days: days ?? usageRangeDays));
    String civilDate(DateTime value) => [
      value.year.toString().padLeft(4, '0'),
      value.month.toString().padLeft(2, '0'),
      value.day.toString().padLeft(2, '0'),
    ].join('-');
    return RuntimeUsageQuery(
      from: civilDate(from),
      until: civilDate(until),
      timeZone: usageTimeZone,
      filters: filters,
    );
  }

  Future<RuntimeUser?> createRuntimeUser({
    required String username,
    required String password,
  }) async {
    if (_disposed || !serverManagement || runtimeUserMutating) return null;
    runtimeUserMutating = true;
    serverManagementError = null;
    notifyListeners();
    try {
      final created = await _api.createRuntimeUser(
        username: username,
        password: password,
      );
      if (_disposed) return null;
      runtimeUsers = List<RuntimeUser>.unmodifiable(
        [...?runtimeUsers, created]
          ..sort((left, right) => left.username.compareTo(right.username)),
      );
      runtimeUserMutating = false;
      notifyListeners();
      unawaited(refreshServerManagement(quiet: true));
      return created;
    } catch (error) {
      if (_disposed) return null;
      serverManagementError = _describeError(error);
      runtimeUserMutating = false;
      notifyListeners();
      return null;
    }
  }

  Future<bool> setRuntimeUserEnabled(
    String userId, {
    required bool enabled,
  }) async {
    if (_disposed || !serverManagement || runtimeUserMutating) return false;
    runtimeUserMutating = true;
    serverManagementError = null;
    notifyListeners();
    try {
      final updated = await _api.setRuntimeUserEnabled(
        userId,
        enabled: enabled,
      );
      if (_disposed) return false;
      runtimeUsers = List<RuntimeUser>.unmodifiable([
        for (final user in runtimeUsers ?? const <RuntimeUser>[])
          if (user.id == userId) updated else user,
      ]);
      runtimeUserMutating = false;
      notifyListeners();
      unawaited(refreshServerManagement(quiet: true));
      return true;
    } catch (error) {
      if (_disposed) return false;
      serverManagementError = _describeError(error);
      runtimeUserMutating = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> replaceRuntimeUserPassword({
    required String userId,
    required String password,
  }) async {
    if (_disposed || !serverManagement || runtimeUserMutating) return false;
    runtimeUserMutating = true;
    serverManagementError = null;
    notifyListeners();
    try {
      final updated = await _api.replaceRuntimeUserPassword(
        userId: userId,
        password: password,
      );
      if (_disposed) return false;
      runtimeUsers = List<RuntimeUser>.unmodifiable([
        for (final user in runtimeUsers ?? const <RuntimeUser>[])
          if (user.id == updated.id) updated else user,
      ]);
      runtimeUserMutating = false;
      notifyListeners();
      return true;
    } catch (error) {
      if (_disposed) return false;
      runtimeUserMutating = false;
      serverManagementError = _describeError(error);
      notifyListeners();
      return false;
    }
  }

  Future<bool> setRuntimeUserPolicy({
    required RuntimeUser user,
    required bool allEnvironments,
    required List<String> allowedEnvironmentIds,
    required int dailyAgentApiCallWarning,
    required int dailyTokenWarning,
  }) async {
    if (_disposed || !serverManagement || runtimeUserMutating) return false;
    runtimeUserMutating = true;
    serverManagementError = null;
    notifyListeners();
    try {
      final updated = await _api.setRuntimeUserPolicy(
        userId: user.id,
        allEnvironments: allEnvironments,
        allowedEnvironmentIds: allowedEnvironmentIds,
        dailyAgentApiCallWarning: dailyAgentApiCallWarning,
        dailyTokenWarning: dailyTokenWarning,
      );
      if (_disposed) return false;
      runtimeUsers = List<RuntimeUser>.unmodifiable([
        for (final candidate in runtimeUsers ?? const <RuntimeUser>[])
          if (candidate.id == updated.id) updated else candidate,
      ]);
      runtimeUserMutating = false;
      notifyListeners();
      unawaited(refreshServerManagement(quiet: true));
      return true;
    } catch (error) {
      if (_disposed) return false;
      runtimeUserMutating = false;
      serverManagementError = _describeError(error);
      notifyListeners();
      return false;
    }
  }

  /// Rereads the Terminal command. [checkShell] also asks the login shell
  /// whether a new Terminal window finds it; the five-second poll never
  /// does, because that starts the person's shell and runs their profile.
  Future<void> refreshTerminalCommand({
    bool quiet = false,
    bool checkShell = false,
  }) async {
    if (checkShell) _requestShellCheck();
    // A read or change under way runs the requested check when it ends.
    if (_disposed || terminalCommandLoading || terminalCommandMutating) return;
    if (!quiet) {
      terminalCommandLoading = true;
      terminalCommandError = null;
      notifyListeners();
    }
    try {
      final updated = await _terminalCommands.inspect();
      if (_disposed) return;
      terminalCommand = _withShellCheck(updated);
      terminalCommandLoading = false;
      notifyListeners();
    } catch (error) {
      if (_disposed) return;
      if (!quiet) {
        terminalCommandLoading = false;
        terminalCommandError = _terminalCommandError(error);
        notifyListeners();
      }
    }
    await _runRequestedShellCheck();
  }

  /// What the login shell last answered for the command at
  /// [_shellCheckTarget]. A status read keeps it while that target stays.
  ShellCommandCheck? _shellCheck;
  String? _shellCheckTarget;
  bool _shellCheckRunning = false;

  /// A check was asked for and starts when the read under way ends.
  bool _shellCheckRequested = false;

  /// The login shell is being asked, or is about to be, whether a new
  /// Terminal window finds the command.
  bool get terminalShellCheckPending =>
      _shellCheckRunning || _shellCheckRequested;

  /// A `vibermate run` launch reached this Runtime, which proves Terminal
  /// found the command, however it was typed.
  bool get launchedFromTerminal =>
      data?.captures.any((capture) => capture.kind == 'managed_run') ?? false;

  /// How far typing the Terminal command gets someone on this Mac.
  TerminalReach get terminalReach {
    final status = terminalCommand;
    if (status == null || !status.ready) return TerminalReach.notReady;
    final launched = launchedFromTerminal;
    return switch (status.shellFindsCommand) {
      ShellCommandLookup.notFound =>
        launched ? TerminalReach.fullPathWorks : TerminalReach.notFound,
      null when !launched && terminalShellCheckPending =>
        TerminalReach.checking,
      _ => TerminalReach.works,
    };
  }

  /// Whether to copy `vibermate` or its full path is not known yet: the
  /// shell is being asked and has not answered for this command. A launch
  /// that already came through proves only the form that ran, so this holds
  /// even then; it lasts at most the check's few seconds.
  bool get launchFormPending =>
      terminalManagement &&
      terminalShellCheckPending &&
      terminalCommand?.shellFindsCommand == null;

  /// Someone can start an agent with the Terminal command, by name or by
  /// its full path.
  bool get terminalCommandWorks => switch (terminalReach) {
    TerminalReach.works || TerminalReach.fullPathWorks => true,
    _ => false,
  };

  /// The guide or Access and launch is about to show and will ask the
  /// shell: its first frame already says it is checking instead of showing
  /// Ready and then changing. Nothing is notified; the page reads this as it
  /// builds.
  void expectShellCheck() {
    if (terminalManagement && !_shellCheckRunning) _shellCheckRequested = true;
  }

  void _requestShellCheck() {
    // A check already running answers this request too.
    if (!terminalManagement || _shellCheckRunning || _shellCheckRequested) {
      return;
    }
    _shellCheckRequested = true;
    final status = terminalCommand;
    // Nothing has answered for this command yet: say it is being checked.
    if (status != null && status.ready && status.shellFindsCommand == null) {
      notifyListeners();
    }
  }

  Future<void> _runRequestedShellCheck() =>
      _shellCheckRequested ? checkTerminalShell() : Future<void>.value();

  TerminalCommandStatus _withShellCheck(TerminalCommandStatus status) {
    final check = _shellCheck;
    if (check == null ||
        !status.ready ||
        status.targetPath != _shellCheckTarget) {
      return status;
    }
    return status.withShellCheck(check);
  }

  /// Asks the login shell whether a new Terminal window finds the installed
  /// command. Runs after setting the command up or repairing it, on the
  /// Terminal card's refresh button, and when Settings or the setup guide
  /// shows or the window regains focus; never on the poll.
  Future<void> checkTerminalShell() async {
    final status = terminalCommand;
    if (_disposed || _shellCheckRunning) return;
    if (!terminalManagement || status == null || !status.ready) {
      // Nothing to ask about: a command that is not set up is not checked.
      _shellCheckRequested = false;
      return;
    }
    _shellCheckRequested = false;
    _shellCheckRunning = true;
    notifyListeners();
    ShellCommandCheck check;
    try {
      check = await _terminalCommands.checkShell(status);
    } on Object {
      check = ShellCommandCheck.unknown;
    }
    _shellCheckRunning = false;
    if (_disposed) return;
    final current = terminalCommand;
    if (current == null || current.targetPath != status.targetPath) {
      notifyListeners();
      return;
    }
    _shellCheck = check;
    _shellCheckTarget = status.targetPath;
    terminalCommand = _withShellCheck(current);
    notifyListeners();
  }

  // Once per App startup, maintain only an existing receipt-owned link.
  // Never install a new command or replace a package-manager/user-owned file.
  Future<void> _maintainTerminalCommand() async {
    await refreshTerminalCommand();
    if (_disposed) return;
    final current = terminalCommand;
    final operation = current?.canRefresh == true
        ? TerminalCommandOperation.refresh
        : current?.canRepair == true
        ? TerminalCommandOperation.repair
        : null;
    if (operation == null) {
      if (current != null &&
          !current.canInstall &&
          current.state != TerminalCommandState.current) {
        terminalCommandNotice = 'terminal.attention';
        notifyListeners();
      }
      return;
    }
    if (await changeTerminalCommand(operation)) {
      terminalCommandNotice = operation == TerminalCommandOperation.refresh
          ? 'terminal.notice.auto_refreshed'
          : 'terminal.notice.auto_repaired';
      notifyListeners();
    }
  }

  /// What each message script did to the last week's requests. Null until
  /// read, and stays null when the Runtime cannot answer.
  ScriptActivity? scriptActivity;

  Future<void> refreshScriptActivity() async {
    final api = _api;
    if (api is! ScriptActivityReader) return;
    try {
      final value = await (api as ScriptActivityReader).scriptActivity();
      if (_disposed) return;
      scriptActivity = value;
      notifyListeners();
    } catch (_) {
      // The counts are a convenience; the script library works without them.
    }
  }

  Future<void> refreshDecidedApprovals() async {
    try {
      final decided = await _api.decidedApprovals();
      if (_disposed) return;
      decidedApprovals = decided;
      notifyListeners();
    } catch (_) {
      // History is a convenience. What is waiting stays authoritative.
    }
  }

  Future<void> refreshPendingApprovals({bool quiet = false}) async {
    await refreshNativeApprovals();
    if (_disposed || pendingApprovalsLoading || networkMutating) return;
    if (!quiet) {
      pendingApprovalsLoading = true;
      approvalAttentionError = null;
      notifyListeners();
    }
    try {
      final updated = await _api.pendingApprovals();
      if (_disposed) return;
      final changed = !_sameApprovals(
        pendingApprovals ?? const <ApprovalRecord>[],
        updated,
      );
      pendingApprovals = updated;
      // A question leaving the waiting list means something was decided.
      if (changed || decidedApprovals == null) {
        unawaited(refreshDecidedApprovals());
      }
      final clearedError = approvalAttentionError != null;
      approvalAttentionError = null;
      pendingApprovalsLoading = false;
      _syncShellBridge();
      _maybeNotifyNewApprovals();
      if (!quiet || changed || clearedError) notifyListeners();
    } catch (error) {
      if (_disposed || quiet) return;
      approvalAttentionError = _describeError(error);
      pendingApprovalsLoading = false;
      notifyListeners();
    }
  }

  Future<bool> changeTerminalCommand(TerminalCommandOperation operation) async {
    final current = terminalCommand;
    final allowed =
        current != null &&
        switch (operation) {
          TerminalCommandOperation.install => current.canInstall,
          TerminalCommandOperation.refresh => current.canRefresh,
          TerminalCommandOperation.repair => current.canRepair,
          TerminalCommandOperation.remove => current.canRemove,
        };
    if (_disposed || terminalCommandMutating || !allowed) return false;
    terminalCommandMutating = true;
    terminalCommandError = null;
    terminalCommandNotice = null;
    notifyListeners();
    try {
      final updated = await _terminalCommands.execute(operation);
      if (_disposed) return false;
      if (operation == TerminalCommandOperation.remove) _shellCheck = null;
      terminalCommand = _withShellCheck(updated);
      terminalCommandNotice = switch (operation) {
        TerminalCommandOperation.install => 'terminal.notice.installed',
        TerminalCommandOperation.refresh => 'terminal.notice.refreshed',
        TerminalCommandOperation.repair => 'terminal.notice.repaired',
        TerminalCommandOperation.remove => 'terminal.notice.removed',
      };
      terminalCommandMutating = false;
      notifyListeners();
      // A command just set up or repaired is only useful once a new Terminal
      // window finds it. A removed one is not checked, which also settles a
      // check asked for meanwhile.
      unawaited(checkTerminalShell());
      return true;
    } catch (error) {
      if (_disposed) return false;
      final original = _terminalCommandError(error);
      try {
        terminalCommand = _withShellCheck(await _terminalCommands.inspect());
      } on Object {
        // Preserve the mutation failure; reconciliation is best effort only.
      }
      if (_disposed) return false;
      terminalCommandError = original;
      terminalCommandMutating = false;
      notifyListeners();
      // A check asked for while the change ran still gets its answer.
      unawaited(_runRequestedShellCheck());
      return false;
    }
  }

  void clearTerminalCommandMessage() {
    terminalCommandError = null;
    terminalCommandNotice = null;
    notifyListeners();
  }

  Future<ExchangeDetail?> loadExchangeDetail(
    String exchangeId, {
    String contentView = 'incremental',
    bool refresh = false,
  }) {
    final key = '$exchangeId:$contentView';
    if (!refresh) {
      final cached = exchangeDetail(exchangeId, contentView: contentView);
      // Pending metadata, absent content and request-only content are snapshots,
      // not final response publication facts. Reopening rechecks them once.
      if (cached != null &&
          cached.status != 'pending' &&
          cached.content.state == 'recorded' &&
          cached.content.response != null) {
        return Future<ExchangeDetail?>.value(cached);
      }
    }
    if (!refresh) {
      final active = _exchangeLoads[key];
      if (active != null) return active;
    }
    final generation = ++_exchangeLoadGeneration;
    _exchangeLoadGenerations[key] = generation;
    _exchangeErrors.remove(key);
    final load = _fetchExchangeDetail(
      key,
      exchangeId,
      contentView: contentView,
      generation: generation,
      inspectionGeneration: _activityInspectionGeneration,
    );
    _exchangeLoads[key] = load;
    notifyListeners();
    return load;
  }

  // Page ownership stays with the visible inspector; do not accumulate every
  // visited history/body page in the shared Exchange cache.
  Future<ExchangeContentPage> loadExchangeContentPage(
    String exchangeId,
    String cursor,
  ) => _inspectionRead(() => _api.exchangeContentPage(exchangeId, cursor));

  Future<ToolResultPage> loadToolResults(
    String exchangeId,
    String callId, {
    String? cursor,
  }) => _inspectionRead(
    () => _api.toolResults(exchangeId, callId, cursor: cursor),
  );

  Future<ExchangeDetail?> _fetchExchangeDetail(
    String key,
    String exchangeId, {
    required String contentView,
    required int generation,
    required int inspectionGeneration,
  }) async {
    try {
      final detail = await _inspectionRead(
        () => _api.exchange(exchangeId, contentView: contentView),
      );
      if (_disposed || inspectionGeneration != _activityInspectionGeneration) {
        return null;
      }
      if (_disposed || _exchangeLoadGenerations[key] != generation) {
        return detail;
      }
      _exchangeDetails.remove(key);
      _exchangeDetails[key] = detail;
      _trimExchangeDetailCache();
      return detail;
    } catch (error) {
      if (_disposed || _exchangeLoadGenerations[key] != generation) {
        return null;
      }
      final failure = ControlFailure.from(error);
      _exchangeErrors[key] = (
        message: error is TimeoutException
            ? _describeError(error)
            : AppCopy.forLanguage(language)(failure.messageKey),
        failure: failure,
      );
      return null;
    } finally {
      if (_exchangeLoadGenerations[key] == generation) {
        _exchangeLoadGenerations.remove(key);
        _exchangeLoads.remove(key);
        if (!_disposed) notifyListeners();
      }
    }
  }

  void _trimExchangeDetailCache() {
    while (_exchangeDetails.keys.where((key) => key.endsWith(':full')).length >
        _fullExchangeDetailCacheLimit) {
      final oldestFull = _exchangeDetails.keys.firstWhere(
        (key) => key.endsWith(':full'),
      );
      _exchangeDetails.remove(oldestFull);
    }
    while (_exchangeDetails.length > _exchangeDetailCacheLimit) {
      _exchangeDetails.remove(_exchangeDetails.keys.first);
    }
    var bytes = _exchangeDetails.values.fold<int>(
      0,
      (total, detail) => total + _exchangeDetailBytes(detail),
    );
    // Keep the newly loaded item even when one exchange exceeds the budget.
    while (bytes > _exchangeDetailCacheByteLimit &&
        _exchangeDetails.length > 1) {
      final removed = _exchangeDetails.remove(_exchangeDetails.keys.first)!;
      bytes -= _exchangeDetailBytes(removed);
    }
  }

  // ponytail: content-size estimate, not Dart heap size; profile RSS before
  // adding per-object accounting.
  static int _exchangeDetailBytes(ExchangeDetail detail) {
    final content = detail.content;
    final request = content.request;
    Iterable<ExchangeContentBlock> blocks() sync* {
      if (request != null) {
        yield* request.system;
        for (final message in request.messages) {
          yield* message.blocks;
        }
      }
      if (content.response case final response?) yield* response.blocks;
    }

    return blocks().fold<int>(
      1024,
      (total, block) =>
          total + 256 + max(block.originalSize, block.text?.length ?? 0),
    );
  }

  Future<RawEvidencePage?> loadRawEvidence(
    String exchangeId, {
    bool refresh = false,
  }) async {
    if (!refresh) {
      final cached = _rawEvidencePages.remove(exchangeId);
      if (cached != null) {
        _rawEvidencePages[exchangeId] = cached;
        return cached;
      }
    }
    if (_loadingRawEvidence.contains(exchangeId)) return null;
    final generation = _rawEvidenceGeneration;
    _loadingRawEvidence.add(exchangeId);
    _rawEvidenceErrors.remove(exchangeId);
    notifyListeners();
    try {
      final page = await _api.rawEvidence(exchangeId);
      if (_disposed || generation != _rawEvidenceGeneration) return page;
      _rawEvidencePages.remove(exchangeId);
      _rawEvidencePages[exchangeId] = page;
      while (_rawEvidencePages.length > 64) {
        _rawEvidencePages.remove(_rawEvidencePages.keys.first);
      }
      _loadingRawEvidence.remove(exchangeId);
      notifyListeners();
      return page;
    } catch (error) {
      if (_disposed || generation != _rawEvidenceGeneration) return null;
      _loadingRawEvidence.remove(exchangeId);
      _rawEvidenceErrors[exchangeId] = _describeError(error);
      notifyListeners();
      return null;
    }
  }

  Future<RevealedRawEvidence?> revealRawEvidence({
    required String exchangeId,
    required String envelopeId,
  }) async {
    _rawEvidenceErrors.remove(exchangeId);
    notifyListeners();
    try {
      final revealed = await _api.revealRawEvidence(envelopeId: envelopeId);
      if (_disposed) {
        revealed.clearBody();
        return null;
      }
      return revealed;
    } catch (error) {
      if (_disposed) return null;
      _rawEvidenceErrors[exchangeId] = _describeError(error);
      notifyListeners();
      return null;
    }
  }

  Future<RetainedImagePreview> loadImagePreview(
    String exchangeId,
    String fingerprint,
  ) async {
    // Keep pixels with the visible widget, never in the shared metadata cache.
    final page = await _api.rawEvidence(exchangeId);
    for (final layer in const ['client_ingress', 'provider_egress']) {
      for (final item in page.items.where(
        (e) => e.layer == layer && e.revealAvailable,
      )) {
        try {
          final preview = await _api.previewRawImage(
            envelopeId: item.envelopeId,
            fingerprint: fingerprint,
          );
          if (_disposed) {
            preview.bytes.fillRange(0, preview.bytes.length, 0);
            throw StateError('closed');
          }
          return preview;
        } on ControlProblem catch (problem) {
          if (problem.status != 410 && problem.status != 404) rethrow;
        }
      }
    }
    throw const ControlProblem(
      status: 410,
      reasonCode: 'image_unavailable',
      messageKey: 'reader.image_unavailable',
    );
  }

  Future<String> revealRawHeader({
    required String envelopeId,
    required String name,
  }) async {
    final generation = _rawEvidenceGeneration;
    final value = await _api.revealRawHeader(
      envelopeId: envelopeId,
      name: name,
    );
    if (_disposed || generation != _rawEvidenceGeneration) {
      throw const ControlContractException(
        'Raw header view is no longer active',
      );
    }
    return value;
  }

  Future<bool> copyMessageTransformSample(String exchangeId) async {
    final activity = selectedActivities
        .where((value) => value.id == exchangeId)
        .firstOrNull;
    final captured = await loadMessageTransformSample(
      exchangeId,
      activity: activity,
    );
    if (captured == null) return false;
    capturedMessageTransformSample = captured;
    section = WorkbenchSection.codeLibrary;
    notifyListeners();
    return true;
  }

  Future<CapturedMessageTransformSample?> loadMessageTransformSample(
    String exchangeId, {
    ActivityRecord? activity,
  }) async {
    final page = await loadRawEvidence(exchangeId);
    if (page == null) return null;
    final pair = _messageTransformSamplePair(page);
    if (pair == null) {
      _rawEvidenceErrors[exchangeId] = 'message_transform_sample_unavailable';
      notifyListeners();
      return null;
    }
    RevealedRawEvidence? requestReveal;
    RevealedRawEvidence? responseReveal;
    try {
      final revealed = await Future.wait([
        _api.revealRawEvidence(envelopeId: pair.request.envelopeId),
        _api.revealRawEvidence(envelopeId: pair.response.envelopeId),
      ]);
      requestReveal = revealed[0];
      responseReveal = revealed[1];
      final captured = CapturedMessageTransformSample.fromRawEvidence(
        request: requestReveal,
        response: responseReveal,
        runtime: _messageTransformRuntime(activity),
      );
      _rawEvidenceErrors.remove(exchangeId);
      notifyListeners();
      return captured;
    } on Object catch (error) {
      _rawEvidenceErrors[exchangeId] = _describeError(error);
      notifyListeners();
      return null;
    } finally {
      requestReveal?.clearBody();
      responseReveal?.clearBody();
    }
  }

  MessageTransformTestRuntime? _messageTransformRuntime(
    ActivityRecord? activity,
  ) {
    if (activity == null) return null;
    final run = data?.captures
        .where((value) => value.captureRunId == activity.captureRunId)
        .firstOrNull
        ?.managedRun;
    return MessageTransformTestRuntime(
      userName: run?.localUserLabel ?? '',
      homeDirectory: run?.homeDirectory ?? '',
      operatingSystem: run?.operatingSystem ?? '',
      operatingSystemVersion: run?.operatingSystemVersion ?? '',
      architecture: run?.architecture ?? '',
      timeZone: run?.timeZone ?? '',
      workspaceRoot: run?.cwd ?? '',
      workspaceLabel: run?.workspaceLabel ?? '',
      turnStartedAt: activity.occurredAt,
    );
  }

  bool canCopyMessageTransformSample(String exchangeId) =>
      _messageTransformSamplePair(rawEvidence(exchangeId)) != null;

  void clearMessageTransformSample() {
    if (capturedMessageTransformSample == null) return;
    capturedMessageTransformSample = null;
    notifyListeners();
  }

  Future<void> refreshNetwork() => _refreshNetwork();

  ConnectionRuleSet? get rulesDraftBase =>
      _rulesDraftBase ?? networkData?.rules;

  List<ConnectionRule> get rulesDraft => _rulesDraftBase != null
      ? List.unmodifiable(_rulesDraft)
      : (networkData?.rules.rules ?? const []);

  String get rulesDraftMode =>
      _rulesDraftMode ?? networkData?.rules.mode ?? 'monitor';

  bool get connectionRulesDraftConflict => _rulesDraftConflict;

  bool get connectionRulesDraftDirty {
    final base = _rulesDraftBase;
    if (base == null) return false;
    final mode = _rulesDraftMode ?? base.mode;
    return mode != base.mode || !_sameConnectionRules(_rulesDraft, base.rules);
  }

  bool get rulesDraftModeChanged {
    final base = _rulesDraftBase;
    if (base == null) return false;
    return (_rulesDraftMode ?? base.mode) != base.mode;
  }

  Set<String> get rulesDraftAddedIds {
    final base = _rulesDraftBase;
    if (base == null) return const {};
    final baseIds = {for (final rule in base.rules) rule.id};
    return {
      for (final rule in _rulesDraft)
        if (!baseIds.contains(rule.id)) rule.id,
    };
  }

  Set<String> get rulesDraftChangedIds {
    final base = _rulesDraftBase;
    if (base == null) return const {};
    final baseById = {for (final rule in base.rules) rule.id: rule};
    return {
      for (final rule in _rulesDraft)
        if (baseById[rule.id] case final previous?)
          if (!_sameConnectionRule(rule, previous)) rule.id,
    };
  }

  List<ConnectionRule> get rulesDraftRemoved {
    final base = _rulesDraftBase;
    if (base == null) return const [];
    final currentIds = {for (final rule in _rulesDraft) rule.id};
    return List.unmodifiable([
      for (final rule in base.rules)
        if (!currentIds.contains(rule.id)) rule,
    ]);
  }

  void _adoptConnectionRulesDraft(ConnectionRuleSet incoming) {
    _rulesDraftBase = incoming;
    _rulesDraft = List<ConnectionRule>.of(incoming.rules);
    _rulesDraftMode = incoming.mode;
    _rulesDraftConflict = false;
    connectionRulesShowRecentHostsPrompt = false;
  }

  void _reconcileConnectionRulesDraft(ConnectionRuleSet incoming) {
    final base = _rulesDraftBase;
    if (base == null) {
      _adoptConnectionRulesDraft(incoming);
      return;
    }
    if (incoming.revision == base.revision) return;
    if (!connectionRulesDraftDirty ||
        (incoming.mode == rulesDraftMode &&
            _sameConnectionRules(incoming.rules, _rulesDraft))) {
      _adoptConnectionRulesDraft(incoming);
    } else {
      _rulesDraftConflict = true;
    }
  }

  void _ensureConnectionRulesDraftInitialized() {
    if (_rulesDraftBase == null && networkData != null) {
      _adoptConnectionRulesDraft(networkData!.rules);
    }
  }

  void _syncDraftConflictAfterEdit() {
    if (!connectionRulesDraftDirty) {
      _rulesDraftConflict = false;
      final latest = networkData?.rules;
      if (latest != null &&
          _rulesDraftBase != null &&
          latest.revision != _rulesDraftBase!.revision) {
        _adoptConnectionRulesDraft(latest);
      }
    }
  }

  void setConnectionRulesDraftMode(String mode) {
    _ensureConnectionRulesDraftInitialized();
    _rulesDraftMode = mode;
    connectionRulesShowRecentHostsPrompt =
        mode == 'ask_unknown' || mode == 'deny_unknown';
    _syncDraftConflictAfterEdit();
    notifyListeners();
  }

  void upsertConnectionRuleDraft(ConnectionRule rule, {String? previousId}) {
    _ensureConnectionRulesDraftInitialized();
    final targetId = previousId ?? rule.id;
    final index = _rulesDraft.indexWhere(
      (candidate) => candidate.id == targetId,
    );
    if (index < 0) {
      _rulesDraft = [..._rulesDraft, rule];
    } else {
      final updated = List<ConnectionRule>.of(_rulesDraft);
      updated[index] = rule;
      _rulesDraft = updated;
    }
    _syncDraftConflictAfterEdit();
    notifyListeners();
  }

  void removeConnectionRuleDraft(String ruleId) {
    _ensureConnectionRulesDraftInitialized();
    _rulesDraft = _rulesDraft
        .where((candidate) => candidate.id != ruleId)
        .toList(growable: false);
    _syncDraftConflictAfterEdit();
    notifyListeners();
  }

  void undoRemoveConnectionRuleDraft(String ruleId) {
    final base = _rulesDraftBase;
    if (base == null) return;
    final original = base.rules
        .where((candidate) => candidate.id == ruleId)
        .firstOrNull;
    if (original == null) return;
    if (_rulesDraft.any((candidate) => candidate.id == ruleId)) return;
    _rulesDraft = [..._rulesDraft, original];
    _syncDraftConflictAfterEdit();
    notifyListeners();
  }

  void addConnectionRulesToDraft(List<ConnectionRule> rules) {
    if (rules.isEmpty) return;
    _ensureConnectionRulesDraftInitialized();
    final existingIds = {for (final rule in _rulesDraft) rule.id};
    final additions = [
      for (final rule in rules)
        if (existingIds.add(rule.id)) rule,
    ];
    if (additions.isEmpty) return;
    _rulesDraft = [..._rulesDraft, ...additions];
    _syncDraftConflictAfterEdit();
    notifyListeners();
  }

  void discardConnectionRulesDraft() {
    final latest = networkData?.rules;
    if (latest == null) return;
    _adoptConnectionRulesDraft(latest);
    notifyListeners();
  }

  void reloadConnectionRulesFromPublished() {
    final latest = networkData?.rules;
    if (latest == null) return;
    _adoptConnectionRulesDraft(latest);
    notifyListeners();
  }

  Future<bool> saveConnectionRulesDraft() async {
    final base = rulesDraftBase;
    if (base == null) return false;
    final saved = await replaceConnectionRules(
      base: base,
      rules: List<ConnectionRule>.unmodifiable(rulesDraft),
      mode: rulesDraftMode,
    );
    if (saved) return true;
    await _refreshNetwork();
    if (!_disposed &&
        networkData != null &&
        _rulesDraftBase != null &&
        networkData!.rules.revision != _rulesDraftBase!.revision) {
      _rulesDraftConflict = true;
      notifyListeners();
    }
    return false;
  }

  void selectNetworkPanel(NetworkViewPanel panel, {bool clearNotice = true}) {
    networkPanel = panel;
    setNativeApprovalsVisible(panel == NetworkViewPanel.approvals);
    if (clearNotice) {
      networkNotice = null;
      networkNoticeParams = const {};
    }
    notifyListeners();
  }

  void openRulesWithModeDraft(String mode) {
    _ensureConnectionRulesDraftInitialized();
    _rulesDraftMode = mode;
    connectionRulesShowRecentHostsPrompt =
        mode == 'ask_unknown' || mode == 'deny_unknown';
    _syncDraftConflictAfterEdit();
    selectNetworkPanel(NetworkViewPanel.rules);
  }

  void openRuleInRules(String ruleId) {
    pendingRuleEditId = ruleId;
    selectNetworkPanel(NetworkViewPanel.rules);
  }

  void openRuleForHostPort(String host, int port) {
    final normalizedHost = host.toLowerCase();
    final candidates = rulesDraft;
    final match =
        candidates
            .where(
              (rule) =>
                  rule.match == 'exact_host_port' &&
                  rule.host.toLowerCase() == normalizedHost &&
                  rule.port == port,
            )
            .firstOrNull ??
        candidates
            .where(
              (rule) =>
                  rule.match == 'exact_host' &&
                  rule.host.toLowerCase() == normalizedHost,
            )
            .firstOrNull;
    pendingRuleEditId = match?.id;
    selectNetworkPanel(NetworkViewPanel.rules);
  }

  String? consumePendingRuleEditId() {
    final id = pendingRuleEditId;
    pendingRuleEditId = null;
    return id;
  }

  void openWaitingForTarget(String host, int port) {
    pendingApprovalFocusTarget = (host: host.toLowerCase(), port: port);
    selectNetworkPanel(NetworkViewPanel.approvals);
  }

  ({String host, int port})? consumePendingApprovalFocusTarget() {
    final target = pendingApprovalFocusTarget;
    pendingApprovalFocusTarget = null;
    return target;
  }

  Future<void> openSessionFromApproval(String captureKey) async {
    selectSection(WorkbenchSection.captures);
    await selectCapture(captureKey);
  }

  Future<void> _refreshNetwork({bool quiet = false}) async {
    await refreshNativeApprovals();
    if (_disposed || networkLoading || networkMutating) return;
    if (!quiet) {
      networkLoading = true;
      _clearNetworkError();
      notifyListeners();
    }
    try {
      final previousWaitingIds = {
        for (final item
            in networkData?.approvals ??
                pendingApprovals ??
                const <ApprovalRecord>[])
          item.id,
      };
      final updated = await _api.loadNetwork();
      if (_disposed) return;
      networkData = updated;
      pendingApprovals = updated.approvals;
      _reconcileConnectionRulesDraft(updated.rules);
      approvalAttentionError = null;
      networkLoading = false;
      final updatedWaitingIds = {for (final item in updated.approvals) item.id};
      final waitingShrunk = previousWaitingIds.any(
        (id) => !updatedWaitingIds.contains(id),
      );
      notifyListeners();
      if (waitingShrunk || decidedApprovals == null) {
        unawaited(refreshDecidedApprovals());
      }
    } catch (error) {
      if (_disposed || quiet) return;
      networkLoading = false;
      _setNetworkError(error);
      notifyListeners();
    }
  }

  void _invalidateNetworkContinuation(Object error) {
    if (error is! ControlProblem ||
        (error.status != 409 && error.status != 422)) {
      return;
    }
    final current = networkData;
    if (current == null) return;
    networkData = NetworkData(
      approvals: current.approvals,
      rules: current.rules,
      connections: const ConnectionPage(items: [], nextCursor: null),
      egressAttempts: const EgressAttemptPage(items: [], nextCursor: null),
    );
  }

  Future<void> loadMoreConnections() async {
    final current = networkData;
    final cursor = current?.connections.nextCursor;
    if (current == null || cursor == null || networkLoading) return;
    networkLoading = true;
    _clearNetworkError();
    notifyListeners();
    try {
      final page = await _api.connections(cursor: cursor);
      if (_disposed) return;
      networkData = NetworkData(
        approvals: current.approvals,
        connections: ConnectionPage(
          items: [...current.connections.items, ...page.items],
          nextCursor: page.nextCursor,
        ),
        egressAttempts: current.egressAttempts,
        rules: current.rules,
      );
      networkLoading = false;
      notifyListeners();
    } catch (error) {
      if (_disposed) return;
      networkLoading = false;
      _invalidateNetworkContinuation(error);
      _setNetworkError(error);
      notifyListeners();
    }
  }

  Future<void> loadMoreEgressAttempts() async {
    final current = networkData;
    final cursor = current?.egressAttempts.nextCursor;
    if (current == null || cursor == null || networkLoading) return;
    networkLoading = true;
    _clearNetworkError();
    notifyListeners();
    try {
      final page = await _api.egressAttempts(cursor: cursor);
      if (_disposed) return;
      networkData = NetworkData(
        approvals: current.approvals,
        connections: current.connections,
        egressAttempts: EgressAttemptPage(
          items: [...current.egressAttempts.items, ...page.items],
          nextCursor: page.nextCursor,
        ),
        rules: current.rules,
      );
      networkLoading = false;
      notifyListeners();
    } catch (error) {
      if (_disposed) return;
      networkLoading = false;
      _invalidateNetworkContinuation(error);
      _setNetworkError(error);
      notifyListeners();
    }
  }

  Future<bool> decideApproval(
    ApprovalRecord approval,
    ApprovalChoice choice, {
    String? targetLabel,
  }) async {
    final current = networkData;
    if (networkMutating) return false;
    networkMutating = true;
    _clearNetworkError();
    networkNotice = null;
    networkNoticeParams = const {};
    notifyListeners();
    try {
      final resolved = await _api.decideApproval(
        approval: approval,
        choice: choice,
      );
      if (_disposed) return false;
      if (current != null) {
        networkData = NetworkData(
          approvals: current.approvals
              .where((candidate) => candidate.id != resolved.id)
              .toList(growable: false),
          connections: current.connections,
          egressAttempts: current.egressAttempts,
          rules: current.rules,
        );
      }
      pendingApprovals = pendingApprovals
          ?.where((candidate) => candidate.id != resolved.id)
          .toList(growable: false);
      final target =
          targetLabel ??
          (approval.target != null
              ? '${approval.target!.host}:${approval.target!.port}'
              : approval.subjectLabels.isNotEmpty
              ? approval.subjectLabels.join(', ')
              : approval.kind);
      final permanent = choice.scope == 'host_port';
      networkNotice = resolved.state == 'allowed'
          ? (permanent
                ? 'network.approval_always_allowed'
                : 'network.approval_allowed_once')
          : (permanent
                ? 'network.approval_always_blocked'
                : 'network.approval_blocked_once');
      networkNoticeParams = {'target': target};
      networkMutating = false;
      notifyListeners();
      await refreshDecidedApprovals();
      if (permanent && !_disposed) {
        unawaited(_refreshNetwork(quiet: true));
      }
      return true;
    } catch (error) {
      if (_disposed) return false;
      networkMutating = false;
      _setNetworkError(error);
      notifyListeners();
      return false;
    }
  }

  Future<bool> replaceConnectionRules({
    required ConnectionRuleSet base,
    required List<ConnectionRule> rules,
    required String mode,
  }) async {
    final current = networkData;
    if (current == null || networkMutating) return false;
    networkMutating = true;
    _clearNetworkError();
    networkNotice = null;
    networkNoticeParams = const {};
    notifyListeners();
    try {
      final updated = await _api.replaceConnectionRules(
        // The draft must be fenced by the revision it was created from. A
        // background poll may already have observed a newer rule set; using
        // that revision here would turn an honest CAS into a lost update.
        current: base,
        rules: rules,
        mode: mode,
      );
      if (_disposed) return false;
      networkData = NetworkData(
        approvals: current.approvals,
        connections: current.connections,
        egressAttempts: current.egressAttempts,
        rules: updated,
      );
      _adoptConnectionRulesDraft(updated);
      networkMutating = false;
      networkNotice = 'network.rules_saved';
      networkNoticeParams = const {};
      notifyListeners();
      return true;
    } catch (error) {
      if (_disposed) return false;
      networkMutating = false;
      _setNetworkError(error);
      notifyListeners();
      return false;
    }
  }

  Future<UpstreamEndpoint?> createUpstreamEndpoint({
    required String displayName,
    required String origin,
    required List<String> backendProtocols,
  }) async {
    final current = data;
    if (current == null || !_beginInventoryMutation()) return null;
    try {
      final created = await _api.createUpstreamEndpoint(
        id: 'target.custom.${_newUuid()}',
        displayName: displayName.trim(),
        origin: origin.trim(),
        backendProtocols: backendProtocols,
      );
      if (_disposed) return null;
      final endpoints = [...current.endpoints, created]
        ..sort((left, right) => left.id.compareTo(right.id));
      data = _dashboardWith(current, endpoints: endpoints);
      selectedEndpointId = created.id;
      inventoryMutating = false;
      inventoryNotice = 'endpoint_created';
      notifyListeners();
      return created;
    } catch (error) {
      if (_disposed) return null;
      inventoryMutating = false;
      _setInventoryError(error);
      notifyListeners();
      return null;
    }
  }

  Future<ProviderAccount?> createProviderAccount({
    required UpstreamEndpoint endpoint,
    required String displayName,
    required String kind,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
    bool unlinked = true,
  }) async {
    final current = data;
    if (current == null ||
        !endpoint.accountKinds.contains(kind) ||
        !_beginInventoryMutation()) {
      return null;
    }
    try {
      final provider = switch (kind) {
        'anthropic_api_key' => 'anthropic',
        'bearer_token' => 'bearer',
        'codex_oauth' => 'codex',
        _ => 'account',
      };
      final created = await _api.createProviderAccount(
        id: 'account.$provider.${_newUuid()}',
        displayName: displayName.trim(),
        upstreamEndpointId: endpoint.id,
        unlinked: unlinked,
        kind: kind,
        secret: secret,
        codexAuthJson: codexAuthJson,
        headerPolicy: headerPolicy,
      );
      if (_disposed) return null;
      final accounts = [...current.accounts, created]
        ..sort((left, right) => left.id.compareTo(right.id));
      data = _dashboardWith(current, accounts: accounts);
      inventoryMutating = false;
      final isLinked = !unlinked && created.isLinkedTo(endpoint.id);
      inventoryNotice = isLinked ? 'account_created_linked' : 'account_created';
      inventoryNoticeParams = isLinked
          ? {'service': endpoint.displayName}
          : const {};
      notifyListeners();
      return created;
    } catch (error) {
      if (_disposed) return null;
      inventoryMutating = false;
      _setInventoryError(error);
      notifyListeners();
      return null;
    }
  }

  Future<ProviderAccount?> setProviderAccountNote(
    ProviderAccount account,
    String note,
  ) async {
    if (!_beginInventoryMutation()) return null;
    try {
      final updated = await _api.setProviderAccountNote(account, note);
      if (_disposed || data == null) return null;
      data = _dashboardWith(
        data!,
        accounts: [
          for (final candidate in data!.accounts)
            if (candidate.id == updated.id) updated else candidate,
        ],
      );
      return updated;
    } catch (error) {
      if (error is ControlProblem && error.status == 409) {
        // Keep the mutation guard while loading the competing edit. The normal
        // dashboard refresh deliberately skips work during inventory mutations.
        try {
          final latest = await _api.loadDashboard();
          if (!_disposed && data != null) {
            data = _dashboardWith(data!, accounts: latest.accounts);
          }
        } catch (_) {
          // The editor still owns its unsaved draft if the reload also fails.
        }
        if (!_disposed) inventoryError = 'provider_accounts.note.conflict';
      } else if (!_disposed) {
        inventoryError = 'provider_accounts.note.failed';
      }
      return null;
    } finally {
      if (!_disposed) {
        inventoryMutating = false;
        notifyListeners();
      }
    }
  }

  Future<ProviderAccount?> setProviderAccountSettings(
    ProviderAccount account, {
    required EgressProfileRevision? egressProfile,
    required bool automaticRefresh,
    String? cyberAccessProgram,
    bool? allowTranslatedClients,
  }) async {
    if (!_beginInventoryMutation()) return null;
    try {
      final updated = await _api.setProviderAccountSettings(
        account,
        egressProfile: egressProfile,
        automaticRefresh: automaticRefresh,
        cyberAccessProgram: cyberAccessProgram ?? account.cyberAccessProgram,
        allowTranslatedClients:
            allowTranslatedClients ?? account.allowTranslatedClients,
      );
      if (_disposed || data == null) return null;
      data = _dashboardWith(
        data!,
        accounts: [
          for (final candidate in data!.accounts)
            if (candidate.id == updated.id) updated else candidate,
        ],
      );
      if (updated.settingsRevision != account.settingsRevision) {
        invalidateProviderAccountQuota(updated);
      }
      return updated;
    } catch (error) {
      if (error is ControlProblem && error.status == 409) {
        try {
          final latest = await _api.loadDashboard();
          if (!_disposed && data != null) {
            data = _dashboardWith(data!, accounts: latest.accounts);
          }
        } catch (_) {
          // Keep the failed setting visible; never silently overwrite it.
        }
        if (!_disposed) inventoryError = 'provider_accounts.settings.conflict';
      } else if (!_disposed) {
        inventoryError = error is TimeoutException
            ? _describeError(error)
            : 'provider_accounts.settings.failed';
      }
      return null;
    } finally {
      if (!_disposed) {
        inventoryMutating = false;
        notifyListeners();
      }
    }
  }

  Future<bool> setProviderAccountAssociation({
    required ProviderAccount account,
    required UpstreamEndpoint endpoint,
    required bool linked,
  }) async {
    if (!_beginInventoryMutation()) return false;
    try {
      final updated = await _api.setProviderAccountAssociation(
        account:
            data!.accounts
                .where((value) => value.id == account.id)
                .firstOrNull ??
            account,
        endpoint: endpoint,
        linked: linked,
      );
      if (_disposed || data == null) return false;
      data = _dashboardWith(
        data!,
        accounts: [
          for (final candidate in data!.accounts)
            if (candidate.id == updated.id) updated else candidate,
        ],
      );
      inventoryNotice = linked ? 'account_linked' : 'account_unlinked';
      return true;
    } catch (error) {
      await _reconcileAccountConflict(error);
      if (!_disposed) _setInventoryError(error);
      return false;
    } finally {
      if (!_disposed) {
        inventoryMutating = false;
        notifyListeners();
      }
    }
  }

  Future<CodexLogin> startCodexLogin({
    required UpstreamEndpoint endpoint,
    required String displayName,
    required String callbackMode,
    bool unlinked = true,
  }) => _api.startCodexLogin(
    accountId: 'account.codex.${_newUuid()}',
    upstreamEndpointId: endpoint.id,
    displayName: displayName.trim(),
    callbackMode: callbackMode,
    unlinked: unlinked,
  );

  /// Refreshes after browser sign-in completes, ensures the chosen link when
  /// requested (falling back if an older server left it unlinked), and sets
  /// the visible inventory notice (`accounts-1`).
  Future<ProviderAccount?> finishCodexCreate({
    required UpstreamEndpoint endpoint,
    required bool linkToService,
    required String? accountId,
  }) async {
    await refresh();
    if (_disposed) return null;
    final accounts = data?.accounts ?? const <ProviderAccount>[];
    var created = accountId != null && accountId.isNotEmpty
        ? accounts.where((a) => a.id == accountId).firstOrNull
        : null;
    created ??= accounts
        .where((a) => a.kind == 'codex_oauth' && a.usable)
        .lastOrNull;
    var linked = created != null && created.isLinkedTo(endpoint.id);
    if (linkToService && created != null && !linked) {
      linked = await setProviderAccountAssociation(
        account: created,
        endpoint: endpoint,
        linked: true,
      );
      if (_disposed) return null;
      created =
          data?.accounts.where((a) => a.id == created!.id).firstOrNull ??
          created;
      if (!linked) {
        // Keep the account unlinked and leave the link failure error visible.
        inventoryNotice = 'account_created';
        inventoryNoticeParams = const {};
        notifyListeners();
        return created;
      }
    }
    inventoryNotice = linked ? 'account_created_linked' : 'account_created';
    inventoryNoticeParams = linked
        ? {'service': endpoint.displayName}
        : const {};
    notifyListeners();
    return created;
  }

  Future<CodexLogin> codexLoginStatus(String loginId) =>
      _api.codexLoginStatus(loginId);
  Future<CodexLogin> startCodexReauthorization({
    required ProviderAccount account,
    required String callbackMode,
  }) => _api.startCodexReauthorization(
    account: account,
    callbackMode: callbackMode,
  );

  Future<void> finishCodexReauthorization(ProviderAccount account) async {
    invalidateProviderAccountQuota(account);
    await _refreshDashboard(awaitDetail: false);
    if (_disposed) return;
    inventoryNotice = 'account_reauthorized';
    notifyListeners();
  }

  Future<CodexLogin> completeCodexLogin(String loginId, String callbackUrl) =>
      _api.completeCodexLogin(loginId, callbackUrl);
  Future<void> cancelCodexLogin(String loginId) =>
      _api.cancelCodexLogin(loginId);

  String? refreshingProviderAccountId;

  Future<ProviderAccount?> refreshProviderAccountCredential(
    ProviderAccount account,
  ) async {
    if (data == null ||
        account.kind != 'codex_oauth' ||
        !account.usable ||
        !_beginInventoryMutation()) {
      return null;
    }
    refreshingProviderAccountId = account.id;
    notifyListeners();
    try {
      final updated = await _api.refreshProviderAccountCredential(account);
      if (_disposed) return null;
      final current = data!;
      data = _dashboardWith(
        current,
        accounts: current.accounts
            .map(
              (candidate) => candidate.id == updated.id ? updated : candidate,
            )
            .toList(growable: false),
      );
      inventoryNotice = 'credential_refreshed';
      return updated;
    } catch (error) {
      if (_disposed) return null;
      _setInventoryError(error);
      if (error is ControlProblem &&
          error.reasonCode == 'provider_account_conflict') {
        inventoryError = 'provider_accounts.refresh.conflict';
      }
      // Permanent refresh failures can advance the stored reconnect state.
      // Reconcile safe account metadata, without reading quota or history.
      try {
        final refreshed = await _api.loadDashboard();
        if (!_disposed) {
          data = refreshed;
          _repairDashboardSelections(refreshed);
        }
      } catch (_) {
        /* Keep the refresh error if reconciliation also fails. */
      }
      return null;
    } finally {
      if (!_disposed) {
        inventoryMutating = false;
        refreshingProviderAccountId = null;
        notifyListeners();
      }
    }
  }

  Future<ProviderAccount?> replaceProviderAccountCredential({
    required ProviderAccount account,
    required String secret,
    String codexAuthJson = '',
    required ProviderAccountHeaderPolicy headerPolicy,
  }) async {
    final current = data;
    if (current == null || !_beginInventoryMutation()) return null;
    try {
      final updated = await _api.replaceProviderAccountCredential(
        account: account,
        secret: secret,
        codexAuthJson: codexAuthJson,
        headerPolicy: headerPolicy,
      );
      if (_disposed) return null;
      final accounts = current.accounts
          .map((candidate) => candidate.id == updated.id ? updated : candidate)
          .toList(growable: false);
      data = _dashboardWith(current, accounts: accounts);
      inventoryMutating = false;
      inventoryNotice = 'credential_replaced';
      notifyListeners();
      return updated;
    } catch (error) {
      if (_disposed) return null;
      inventoryMutating = false;
      _setInventoryError(error);
      notifyListeners();
      return null;
    }
  }

  Future<ProviderAccountDeleteResult?> deleteProviderAccount(
    ProviderAccount account,
  ) async {
    final current = data;
    if (current == null || !_beginInventoryMutation()) return null;
    try {
      final result = await _api.deleteProviderAccount(account);
      if (_disposed) return null;
      if (result.deleted) {
        data = _dashboardWith(
          current,
          accounts: current.accounts
              .where((candidate) => candidate.id != account.id)
              .toList(growable: false),
        );
        inventoryNotice = 'account_deleted';
      }
      inventoryMutating = false;
      notifyListeners();
      return result;
    } catch (error) {
      if (_disposed) return null;
      inventoryMutating = false;
      _setInventoryError(error);
      notifyListeners();
      return null;
    }
  }

  /// Retires an Environment. Returns the runtime's answer so the caller can
  /// show the holders when it refused; a null means the call itself failed.
  Future<DeletionOutcome?> deleteEnvironment(String environmentId) =>
      _runDeletion(
        () => _api.deleteEnvironment(environmentId),
        onDeleted: (current) => _dashboardWith(
          current,
          environments: current.environments
              .where((candidate) => candidate.id != environmentId)
              .toList(growable: false),
        ),
        notice: 'environment_deleted',
      );

  Future<DeletionOutcome?> deleteUpstreamEndpoint(String endpointId) =>
      _runDeletion(
        () => _api.deleteUpstreamEndpoint(endpointId),
        onDeleted: (current) => _dashboardWith(
          current,
          endpoints: current.endpoints
              .where((candidate) => candidate.id != endpointId)
              .toList(growable: false),
        ),
        notice: 'endpoint_deleted',
      );

  Future<DeletionOutcome?> deleteCapture(String captureKey) => _runDeletion(
    () => _api.deleteCapture(captureKey),
    onDeleted: (current) => _dashboardWith(
      current,
      captures: current.captures
          .where((candidate) => candidate.key != captureKey)
          .toList(growable: false),
    ),
    notice: 'capture_deleted',
    afterDeleted: () {
      _invalidateEvidenceCaches();
      if (selectedCaptureKey == captureKey) {
        selectedCaptureKey = null;
        _resetCaptureDetail();
      }
    },
    reloadCaptureDetail: true,
  );

  Future<bool> applyLatestSelectedCaptureEnvironment() async {
    final capture = selectedCapture;
    final current = selectedAssignment;
    final latest = data?.environments
        .where((environment) => environment.id == current?.environmentId)
        .firstOrNull;
    if (capture == null ||
        !capture.running ||
        current == null ||
        latest == null ||
        latest.revision <= current.environmentRevision ||
        mutating) {
      return false;
    }
    final captureKey = capture.key;
    mutating = true;
    errorMessage = null;
    operationNotice = null;
    notifyListeners();
    try {
      final updated = await _api.applyLatestCaptureEnvironment(current);
      if (_disposed) return false;
      if (selectedCaptureKey == captureKey) {
        selectedAssignment = updated;
        operationNotice = 'capture_environment_applied';
        // What a protection acts on follows the routing set now in use.
        _loadCaptureProtections(capture);
      }
      mutating = false;
      notifyListeners();
      return true;
    } catch (error) {
      if (_disposed) return false;
      if (selectedCaptureKey == captureKey) {
        errorMessage = _describeError(error);
      }
      mutating = false;
      notifyListeners();
      return false;
    }
  }

  Future<DeletionOutcome?> clearEvidence() => _runDeletion(
    _api.clearEvidence,
    onDeleted: (current) => _dashboardWith(current, captures: const []),
    notice: 'archive_cleared',
    afterDeleted: () {
      selectedCaptureKey = null;
      _resetCaptureDetail();
      _invalidateEvidenceCaches();
      unawaited(refreshStorageLocation());
    },
  );

  /// Every destructive action runs through here, so they share one mutation
  /// gate, one error surface and one rule: local state changes only when the
  /// runtime says the delete happened. A refusal leaves the workbench exactly
  /// as it was, which is what makes it safe to show the holders and let the
  /// user try again.
  Future<DeletionOutcome?> _runDeletion(
    Future<DeletionOutcome> Function() call, {
    required DashboardData Function(DashboardData current) onDeleted,
    required String notice,
    void Function()? afterDeleted,
    bool reloadCaptureDetail = false,
  }) async {
    final current = data;
    if (current == null || !_beginInventoryMutation()) return null;
    final generation = _dashboardGeneration;
    try {
      final outcome = await call();
      if (_disposed || generation != _dashboardGeneration) return null;
      if (outcome.deleted) {
        data = onDeleted(current);
        afterDeleted?.call();
        _repairDashboardSelections(data!);
        inventoryNotice = notice;
        notifyListeners();
        try {
          final refreshed = await _api.loadDashboard();
          if (_disposed || generation != _dashboardGeneration) return outcome;
          data = refreshed;
          _repairDashboardSelections(refreshed);
        } catch (error) {
          if (_disposed || generation != _dashboardGeneration) return outcome;
          // The deletion is already authoritative. Keep the local projection
          // honest and surface only the failed reconciliation.
          _setInventoryError(error);
          inventoryError = 'error.deleted_refresh_failed';
        }
      }
      inventoryMutating = false;
      notifyListeners();
      if (outcome.deleted && reloadCaptureDetail) {
        final capture = selectedCapture;
        if (capture != null) unawaited(_loadCaptureDetail(capture));
      }
      return outcome;
    } catch (error) {
      if (_disposed) return null;
      inventoryMutating = false;
      _setInventoryError(error);
      notifyListeners();
      return null;
    }
  }

  void _repairDashboardSelections(
    DashboardData updated, {
    bool forceCaptureDefault = false,
  }) {
    final previousCaptureKey = selectedCaptureKey;
    final captureExists =
        previousCaptureKey != null &&
        updated.captures.any((capture) => capture.key == previousCaptureKey);
    final guide = _setupGuideEligibleFor(updated);
    final connected =
        _setupGuideWasEligible == true && !guide && !setupGuideHidden
        ? _newestObservedCapture(updated)
        : null;
    _setupGuideWasEligible = guide;
    final selected = captureExists
        ? updated.captures.firstWhere(
            (capture) => capture.key == previousCaptureKey,
          )
        : null;
    // A launch that stopped before its agent started gives way to the next
    // run, so the moment it connects shows the session that did. Only a run
    // that appeared since the last read counts: a stopped launch opened
    // beside a run that was already listed stays open.
    final listedBefore = _listedCaptureKeys;
    _listedCaptureKeys = {for (final capture in updated.captures) capture.key};
    final successor =
        selected != null && selected.stoppedBeforeStart && listedBefore != null
        ? updated.captures
              .where(
                (capture) =>
                    capture.kind == 'managed_run' &&
                    capture.running &&
                    !listedBefore.contains(capture.key) &&
                    capture.createdAt.isAfter(selected.createdAt),
              )
              .fold<CaptureRecord?>(
                null,
                (newest, capture) =>
                    newest == null ||
                        capture.createdAt.isAfter(newest.createdAt)
                    ? capture
                    : newest,
              )
        : null;
    if (connected != null) {
      // The guide's last step just completed: open the session that did it.
      selectedCaptureKey = connected.key;
      setupConnectedCaptureKey = connected.key;
      _setupBackCaptureKey = connected.key == previousCaptureKey
          ? connected.key
          : null;
      _selectionChangedForSetup = connected.key != previousCaptureKey;
    } else if (successor != null) {
      selectedCaptureKey = successor.key;
      _selectionChangedForSetup = true;
    } else if (guide) {
      // The guide owns the wide pane: nothing is opened for the person, and
      // a session they opened themselves stays open.
      if (!captureExists) selectedCaptureKey = null;
    } else if (forceCaptureDefault || !captureExists) {
      final running =
          updated.captures
              .where((capture) => capture.running)
              .toList(growable: false)
            ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
      final history =
          updated.captures
              .where((capture) => !capture.running)
              .toList(growable: false)
            ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
      selectedCaptureKey = running.firstOrNull?.key ?? history.firstOrNull?.key;
    }
    if (selectedCaptureKey != previousCaptureKey) {
      _resetCaptureDetail();
    }

    final environmentExists =
        selectedEnvironmentId != null &&
        updated.environments.any(
          (environment) => environment.id == selectedEnvironmentId,
        );
    if (selectedEnvironmentRevision == null && !environmentExists) {
      _environmentRevisionGeneration += 1;
      selectedEnvironmentId = updated.environments.firstOrNull?.id;
      historicalEnvironment = null;
      environmentRevisionLoading = false;
      reviewedEnvironmentDraft = null;
      reviewedEnvironmentImpact = null;
      environmentError = null;
      environmentNotice = null;
    }

    final endpointExists =
        selectedEndpointId != null &&
        updated.endpoints.any((endpoint) => endpoint.id == selectedEndpointId);
    if (!endpointExists) {
      selectedEndpointId = updated.endpoints.firstOrNull?.id;
    }
  }

  /// The sessions listed when selections were last repaired; null before
  /// the first read.
  Set<String>? _listedCaptureKeys;

  static CaptureRecord? _newestObservedCapture(DashboardData value) {
    CaptureRecord? newest;
    for (final capture in value.captures) {
      if (capture.observation != 'observed') continue;
      if (newest == null || capture.activityAt.isAfter(newest.activityAt)) {
        newest = capture;
      }
    }
    return newest;
  }

  void _resetCaptureDetail() {
    _discardNativeReader();
    // Tool questions listed for every session do not follow the selection.
    if (!nativeApprovalsForAllSessions) _discardNativeApprovals();
    _selectionGeneration += 1;
    selectedAssignment = null;
    _captureProtectionsGeneration += 1;
    selectedCaptureProtections = null;
    selectedCaptureLaunchIncomplete = false;
    if (errorMessage == captureDetailError) errorMessage = null;
    captureDetailError = null;
    captureInspectionFailure = null;
    _captureAssignmentRequest = null;
    _captureAssignmentError = null;
    selectedACP = null;
    selectedCaptureConversations = null;
    selectedCaptureConversationKey = null;
    selectedCapturePage = null;
    _captureLedgerGeneration += 1;
    captureLedgerPage = null;
    captureLedgerLoading = false;
    captureLedgerFailed = false;
    // Every session opens the same way: its whole request ledger.
    _captureRecordsAsLedger = true;
    captureLedgerWholeSession = true;
    captureLedgerFilter = SessionLedgerFilter.all;
    captureLedgerSelectedId = null;
    captureLedgerOpenedId = null;
    _conversationHighlightTimer?.cancel();
    highlightedConversationActivityId = null;
    _captureHeaderSummaryGeneration += 1;
    captureHeaderSummary = null;
    captureLedgerScopeSummary = null;
    captureHeaderUsage = null;
    captureFinishedRefreshed = false;
    showCaptureRequestRecords = false;
    _captureViewChosen = false;
    _summaryBodiesAbsent = false;
    summarizeClientSession = false;
    detailLoading = false;
    captureActivitiesLoading = false;
  }

  Future<T> _inspectionRead<T>(Future<T> Function() read) async {
    final generation = _activityInspectionGeneration;
    final selection = _selectionGeneration;
    try {
      final result = await read();
      if (_disposed || generation != _activityInspectionGeneration) {
        throw const ControlProblem(
          status: 409,
          reasonCode: 'inspection_changed',
          messageKey: 'error.inspection_changed',
        );
      }
      return result;
    } catch (error) {
      // A source/visibility conflict still invalidates retained evidence.
      // An old selection's operational failure cannot describe a newer one.
      final unavailableInOldSelection =
          selection != _selectionGeneration &&
          error is ControlProblem &&
          error.status == 503 &&
          error.reasonCode == 'inspection_unavailable';
      if (!unavailableInOldSelection) {
        _invalidateActivityInspection(error);
      }
      rethrow;
    }
  }

  bool _invalidateActivityInspection(Object error) {
    if (_disposed) return false;
    if (error is! ControlProblem ||
        (error.status != 409 &&
            error.status != 422 &&
            !(error.status == 503 &&
                error.reasonCode == 'inspection_unavailable'))) {
      return false;
    }
    _clearActivityInspection();
    final previous = captureDetailError;
    captureDetailError = _describeError(error);
    if ((error.status == 409 && error.reasonCode == 'inspection_changed') ||
        (error.status == 503 && error.reasonCode == 'inspection_unavailable')) {
      captureInspectionFailure = ControlFailure.from(error);
      if (errorMessage == previous && errorMessage != _captureAssignmentError) {
        errorMessage = null;
      }
    } else {
      captureInspectionFailure = null;
      errorMessage = captureDetailError;
    }
    notifyListeners();
    return true;
  }

  void _clearActivityInspection() {
    _activityInspectionGeneration++;
    // These are optional projections of one source/visibility view. Required
    // Capture selection, assignments, and approvals retain their own owners.
    _selectionGeneration++;
    _exchangeLoadGeneration++;
    _exchangeDetails.clear();
    _exchangeLoads.clear();
    _exchangeLoadGenerations.clear();
    _exchangeErrors.clear();
    _captureConversationPages.clear();
    // Invalidated evidence is unknown, not a successfully read empty page.
    selectedCapturePage = null;
    selectedCaptureConversations = null;
    _summaryBodiesAbsent = false;
    captureActivitiesLoading = false;
    detailLoading = false;
  }

  void _invalidateEvidenceCaches() {
    _clearActivityInspection();
    _discardNativeReader();
    _discardNativeApprovals();
    _exchangeLoadGeneration += 1;
    _exchangeDetails.clear();
    _exchangeLoads.clear();
    _exchangeLoadGenerations.clear();
    _exchangeErrors.clear();
    _rawEvidenceGeneration += 1;
    _rawEvidencePages.clear();
    _loadingRawEvidence.clear();
    _rawEvidenceErrors.clear();
    _captureConversationPages.clear();
  }

  String _captureConversationPageKey(
    String captureKey,
    String conversationKey,
  ) => '$captureKey\u0000$conversationKey';

  ActivityPage? _cachedCaptureConversationPage(
    String captureKey,
    String conversationKey,
  ) {
    final key = _captureConversationPageKey(captureKey, conversationKey);
    final cached = _captureConversationPages.remove(key);
    if (cached != null) _captureConversationPages[key] = cached;
    return cached;
  }

  void _cacheCaptureConversationPage(
    String captureKey,
    String conversationKey,
    ActivityPage page,
  ) {
    final key = _captureConversationPageKey(captureKey, conversationKey);
    _captureConversationPages.remove(key);
    _captureConversationPages[key] = page;
    while (_captureConversationPages.length >
        _captureConversationPageCacheLimit) {
      _captureConversationPages.remove(_captureConversationPages.keys.first);
    }
  }

  ActivityPage _reconcileCaptureConversationPage(
    ActivityPage? retained,
    ActivityPage latest,
  ) {
    if (retained == null) return latest;
    return ActivityPage(
      items: mergePolledWindow(
        retained.items,
        latest.items,
        identity: (item) => item.id,
        recency: (item) => item.occurredAt,
      ),
      // A retained page may include older pages which the newest bounded
      // window cannot describe. Keep its continuation boundary until an
      // explicit load-more request advances it.
      nextCursor: retained.nextCursor,
    );
  }

  void clearInventoryNotice() {
    inventoryNotice = null;
    inventoryNoticeParams = const {};
    notifyListeners();
  }

  void clearNetworkNotice() {
    networkNotice = null;
    networkNoticeParams = const {};
    notifyListeners();
  }

  Future<void> selectCapture(String captureKey) async {
    if (selectedCaptureKey == captureKey &&
        selectedAssignment != null &&
        captureDetailError == null) {
      // Assignment can finish before optional detail during initialization.
      // Explicit selection still promises complete visible evidence, while
      // retaining independently loaded approval state for this same Capture.
      final capture = selectedCapture;
      if (_captureDetailLoads != 0 && capture != null) {
        await _loadCaptureDetail(capture);
      }
      return;
    }
    selectedCaptureKey = captureKey;
    // Sessions listed when the person chose this one, including older pages
    // loaded since the last read, never replace it.
    _listedCaptureKeys = {
      ...?_listedCaptureKeys,
      for (final capture in data?.captures ?? const <CaptureRecord>[])
        capture.key,
    };
    _resetCaptureDetail();
    operationNotice = null;
    notifyListeners();
    final capture = selectedCapture;
    if (capture != null) await _loadCaptureDetail(capture);
  }

  void selectEnvironment(String environmentId) {
    _environmentRevisionGeneration += 1;
    selectedEnvironmentId = environmentId;
    selectedEnvironmentRevision = null;
    historicalEnvironment = null;
    environmentRevisionLoading = false;
    reviewedEnvironmentDraft = null;
    reviewedEnvironmentImpact = null;
    environmentError = null;
    environmentNotice = null;
    environmentNoticeParams = const {};
    environmentNoticeUndo = null;
    operationNotice = null;
    notifyListeners();
  }

  Future<EnvironmentRecord?> inspectEnvironmentRevision(
    String environmentId,
    int revision, {
    String? expectedDigest,
    bool navigate = true,
  }) async {
    if (_disposed || revision < 1) return null;
    final generation = ++_environmentRevisionGeneration;
    selectedEnvironmentId = environmentId;
    selectedEnvironmentRevision = revision;
    historicalEnvironment = null;
    environmentRevisionLoading = true;
    reviewedEnvironmentDraft = null;
    reviewedEnvironmentImpact = null;
    environmentError = null;
    environmentNotice = null;
    environmentNoticeParams = const {};
    environmentNoticeUndo = null;
    operationNotice = null;
    if (navigate) section = WorkbenchSection.environments;
    notifyListeners();
    try {
      final environment = await _api.environmentRevision(
        environmentId,
        revision,
      );
      if (expectedDigest != null && environment.digest != expectedDigest) {
        throw const ControlContractException(
          'Frozen Environment digest does not match the stored revision',
        );
      }
      if (_disposed || generation != _environmentRevisionGeneration) {
        return null;
      }
      historicalEnvironment = environment;
      environmentRevisionLoading = false;
      notifyListeners();
      return environment;
    } catch (error) {
      if (_disposed || generation != _environmentRevisionGeneration) {
        return null;
      }
      environmentRevisionLoading = false;
      _setEnvironmentError(error);
      notifyListeners();
      return null;
    }
  }

  void showCurrentEnvironment() {
    _environmentRevisionGeneration += 1;
    selectedEnvironmentRevision = null;
    historicalEnvironment = null;
    environmentRevisionLoading = false;
    environmentError = null;
    environmentNotice = null;
    environmentNoticeParams = const {};
    environmentNoticeUndo = null;
    reviewedEnvironmentDraft = null;
    reviewedEnvironmentImpact = null;
    if (selectedEnvironment == null) {
      selectedEnvironmentId = data?.environments.firstOrNull?.id;
    }
    notifyListeners();
  }

  Future<EnvironmentImpact?> reviewSelectedEnvironment(
    EnvironmentDraftInput candidate, {
    EnvironmentRecord? baseEnvironment,
  }) async {
    final environment = baseEnvironment ?? selectedEnvironment;
    if (environment == null ||
        environment.id != selectedEnvironmentId ||
        selectedEnvironmentRevision != null ||
        environment.systemOwned ||
        environmentMutating) {
      return null;
    }
    return _reviewEnvironmentDraft(
      environmentId: environment.id,
      expectedBaseRevision: environment.revision,
      baseClientEndpoints: environment.clientEndpoints,
      candidate: candidate,
      requireCurrentSelection: true,
    );
  }

  Future<EnvironmentImpact?> reviewNewEnvironment(
    String environmentId,
    EnvironmentDraftInput candidate,
  ) => _reviewEnvironmentDraft(
    environmentId: environmentId,
    expectedBaseRevision: 0,
    baseClientEndpoints: const [],
    candidate: candidate,
    requireCurrentSelection: false,
  );

  Future<EnvironmentImpact?> _reviewEnvironmentDraft({
    required String environmentId,
    required int expectedBaseRevision,
    required List<EnvironmentClientEndpoint> baseClientEndpoints,
    required EnvironmentDraftInput candidate,
    required bool requireCurrentSelection,
  }) async {
    if (!_beginEnvironmentMutation()) return null;
    environmentNotice = null;
    environmentNoticeParams = const {};
    environmentNoticeUndo = null;
    reviewedEnvironmentDraft = null;
    reviewedEnvironmentImpact = null;
    notifyListeners();
    try {
      final preparedEndpoints = prepareEnvironmentDraftEndpoints(
        base: baseClientEndpoints,
        edited: candidate.clientEndpoints,
        upstreamEndpoints: data?.endpoints ?? const [],
        availableAccounts: data?.accounts ?? const [],
      );
      var expectedDraftRevision = 0;
      try {
        final existing = await _api.environmentDraft(environmentId);
        if (existing.baseRevision != expectedBaseRevision) {
          throw const ControlProblem(
            status: 409,
            reasonCode: 'revision_conflict',
            messageKey: 'error.revision_conflict',
          );
        }
        expectedDraftRevision = existing.draftRevision;
      } on ControlProblem catch (problem) {
        if (problem.status != 404 ||
            problem.reasonCode != 'environment_draft_not_found') {
          rethrow;
        }
      }
      final draft = await _api.saveEnvironmentDraft(
        environmentId: environmentId,
        expectedBaseRevision: expectedBaseRevision,
        input: candidate.copyWith(
          expectedDraftRevision: expectedDraftRevision,
          clientEndpoints: preparedEndpoints,
        ),
      );
      final impact = await _api.previewEnvironmentDraft(
        environmentId,
        draft.draftRevision,
      );
      if (impact.baseRevision != draft.baseRevision ||
          impact.candidateDigest != draft.candidateDigest) {
        throw const ControlContractException(
          'Environment impact does not match the reviewed draft',
        );
      }
      if (_disposed) return null;
      if (requireCurrentSelection && selectedEnvironmentId != environmentId) {
        environmentMutating = false;
        notifyListeners();
        return null;
      }
      reviewedEnvironmentDraft = draft;
      reviewedEnvironmentImpact = impact;
      environmentMutating = false;
      notifyListeners();
      return impact;
    } catch (error) {
      if (_disposed) return null;
      if (requireCurrentSelection && selectedEnvironmentId != environmentId) {
        environmentMutating = false;
        notifyListeners();
        return null;
      }
      environmentMutating = false;
      _setEnvironmentError(error);
      notifyListeners();
      return null;
    }
  }

  Future<EnvironmentPublishResult?> publishReviewedEnvironment({
    bool accountChanged = false,
  }) async {
    final draft = reviewedEnvironmentDraft;
    final impact = reviewedEnvironmentImpact;
    final current = data;
    if (draft == null ||
        impact == null ||
        current == null ||
        environmentMutating ||
        draft.environmentId != impact.environmentId ||
        draft.draftRevision != impact.draftRevision) {
      return null;
    }
    if (!_beginEnvironmentMutation()) return null;
    notifyListeners();
    try {
      final result = await _api.publishEnvironmentDraft(
        draft.environmentId,
        draft.draftRevision,
      );
      if (_disposed) return null;
      final environments =
          [
            for (final candidate in current.environments)
              if (candidate.id != result.environment.id) candidate,
            result.environment,
          ]..sort((left, right) {
            if (left.systemOwned != right.systemOwned) {
              return left.systemOwned ? -1 : 1;
            }
            return left.id.compareTo(right.id);
          });
      data = _dashboardWith(current, environments: environments);
      selectedEnvironmentId = result.environment.id;
      selectedEnvironmentRevision = null;
      historicalEnvironment = null;
      reviewedEnvironmentDraft = null;
      reviewedEnvironmentImpact = null;
      environmentMutating = false;
      environmentNotice = accountChanged
          ? 'environment.published_account'
          : 'environment.published';
      environmentNoticeParams = const {};
      environmentNoticeUndo = null;
      notifyListeners();
      return result;
    } catch (error) {
      if (_disposed) return null;
      environmentMutating = false;
      _setEnvironmentError(error);
      notifyListeners();
      return null;
    }
  }

  Future<EnvironmentAccountActivation?> activateEnvironmentAccount(
    EnvironmentRecord environment,
    String routeId,
    String accountId, {
    bool isUndo = false,
  }) async {
    final current = data;
    if (current == null ||
        environment.systemOwned ||
        environmentMutating ||
        !_beginEnvironmentMutation()) {
      return null;
    }
    String? previousAccountId;
    Uri? matchedOrigin;
    String? matchedProtocol;
    for (final client in environment.clientEndpoints) {
      for (final plan in client.protocolPlans) {
        for (final route in plan.routes) {
          if (route.id == routeId) {
            matchedOrigin = client.clientOrigin;
            matchedProtocol = plan.clientProtocol;
            previousAccountId = route.accountPolicy.mode == 'original'
                ? ''
                : route.accountPolicy.fixedAccountId;
          }
        }
      }
    }
    environmentNotice = null;
    environmentNoticeParams = const {};
    environmentNoticeUndo = null;
    notifyListeners();
    try {
      final result = await _api.activateEnvironmentAccount(
        environment,
        routeId,
        accountId,
      );
      if (_disposed) return null;
      final environments =
          [
            for (final candidate in current.environments)
              if (candidate.id != result.environment.id) candidate,
            result.environment,
          ]..sort((left, right) {
            if (left.systemOwned != right.systemOwned) {
              return left.systemOwned ? -1 : 1;
            }
            return left.id.compareTo(right.id);
          });
      data = _dashboardWith(current, environments: environments);
      if (selectedEnvironmentId == result.environment.id) {
        selectedEnvironmentRevision = null;
        historicalEnvironment = null;
      }
      environmentMutating = false;
      final copy = AppCopy.forLanguage(language);
      final agentName = matchedOrigin != null && matchedProtocol != null
          ? agentLabelForClientPlan(matchedOrigin, matchedProtocol, copy)
          : environmentDisplayName(result.environment, copy);
      final accountName = accountId.isEmpty
          ? copy('environment.account.original')
          : current.accounts
                    .where((candidate) => candidate.id == accountId)
                    .firstOrNull
                    ?.displayName ??
                accountId;
      final setName = environmentDisplayName(result.environment, copy);
      final runningCount = result.runningCaptureCount;
      environmentNotice = runningCount <= 0
          ? 'environment.account_activated_none'
          : runningCount == 1
          ? 'environment.account_activated_one'
          : 'environment.account_activated';
      environmentNoticeParams = {
        'agent': agentName,
        'set': setName,
        'account': accountName,
        'count': runningCount,
      };
      if (!isUndo &&
          previousAccountId != null &&
          previousAccountId != accountId) {
        final expectedRevision = result.environment.revision;
        final targetEnvId = result.environment.id;
        final restoreAccountId = previousAccountId;
        environmentNoticeUndo = () async {
          final latest = data?.environments
              .where((candidate) => candidate.id == targetEnvId)
              .firstOrNull;
          if (latest == null || latest.revision != expectedRevision) {
            _setEnvironmentError(
              const ControlProblem(
                status: 409,
                reasonCode: 'revision_conflict',
                messageKey: 'error.revision_conflict',
              ),
            );
            environmentNotice = null;
            environmentNoticeParams = const {};
            environmentNoticeUndo = null;
            notifyListeners();
            return;
          }
          await activateEnvironmentAccount(
            latest,
            routeId,
            restoreAccountId,
            isUndo: true,
          );
        };
      }
      notifyListeners();
      return result;
    } catch (error) {
      if (_disposed) return null;
      environmentMutating = false;
      _setEnvironmentError(error);
      notifyListeners();
      return null;
    }
  }

  void clearEnvironmentReview() {
    reviewedEnvironmentDraft = null;
    reviewedEnvironmentImpact = null;
    environmentError = null;
    notifyListeners();
  }

  void clearEnvironmentNotice() {
    environmentNotice = null;
    environmentNoticeParams = const {};
    environmentNoticeUndo = null;
    notifyListeners();
  }

  void openEndpointsFromRouting(String endpointId) {
    selectedEndpointId = endpointId;
    endpointsReturnSection = WorkbenchSection.environments;
    operationNotice = null;
    section = WorkbenchSection.routes;
    notifyListeners();
  }

  void returnFromEndpoints() {
    final target = endpointsReturnSection;
    endpointsReturnSection = WorkbenchSection.providerAccounts;
    selectSection(target);
  }

  void selectEndpoint(String endpointId) {
    selectedEndpointId = endpointId;
    operationNotice = null;
    notifyListeners();
  }

  void setLanguage(AppLanguage value) {
    if (language == value) return;
    language = value;
    _onLanguageChanged?.call(value);
    _syncShellBridge();
    notifyListeners();
  }

  void setTheme(WorkbenchTheme value) {
    if (theme == value) return;
    theme = value;
    _onThemeChanged?.call(value);
    notifyListeners();
  }

  void setNotifyApprovals(bool value) {
    if (notifyApprovals == value) return;
    notifyApprovals = value;
    notifyListeners();
  }

  WorkbenchPreferences get currentPreferences => WorkbenchPreferences(
    language: language,
    theme: theme,
    section: section,
    selectedCaptureKey: selectedCaptureKey,
    selectedEnvironmentId: selectedEnvironmentId,
    selectedEnvironmentRevision: selectedEnvironmentRevision,
    selectedEndpointId: selectedEndpointId,
    notifyApprovals: notifyApprovals,
  );

  void retryPreferenceSave() {
    if (!_preferencesWritable || _disposed) return;
    _desiredPreferences = null;
    _queuePreferencesIfChanged();
  }

  Future<void> flushPreferences() async {
    if (_pendingPreferences != null && !_preferenceDraining) {
      _startPreferenceDrain();
    }
    await _preferenceDrain;
  }

  @override
  void notifyListeners() {
    if (!_disposed) _queuePreferencesIfChanged();
    super.notifyListeners();
  }

  void _queuePreferencesIfChanged() {
    if (!_preferencesWritable) return;
    final snapshot = currentPreferences;
    if (snapshot == _desiredPreferences) return;
    _desiredPreferences = snapshot;
    _pendingPreferences = snapshot;
    if (!_preferenceDraining) _startPreferenceDrain();
  }

  void _startPreferenceDrain() {
    _preferenceDraining = true;
    _preferenceDrain = _drainPreferenceWrites();
  }

  Future<void> _drainPreferenceWrites() async {
    while (true) {
      final next = _pendingPreferences;
      if (next == null) break;
      _pendingPreferences = null;
      try {
        await _preferencesStore.write(next.encode());
      } on Object {
        _preferenceDraining = false;
        if (!_disposed) {
          preferenceWarning = WorkbenchPreferencesIssue.saveFailed.copyKey;
          super.notifyListeners();
        }
        return;
      }
      if (!_disposed && preferenceWarning != null) {
        preferenceWarning = null;
        super.notifyListeners();
      }
    }
    _preferenceDraining = false;
  }

  Future<void> _loadCaptureDetail(
    CaptureRecord capture, {
    bool quiet = false,
    bool followLatest = false,
  }) async {
    if (quiet && (captureActivitiesLoading || _captureDetailLoads != 0)) return;
    _captureDetailLoads += 1;
    final generation = ++_selectionGeneration;
    final assignmentRequest = Object();
    _captureAssignmentRequest = assignmentRequest;
    final currentPage = selectedCapturePage;
    final currentConversationKey = selectedCaptureConversationKey;
    final previousConversation = selectedCaptureConversation;
    if (!quiet) {
      detailLoading = true;
      errorMessage = null;
      notifyListeners();
    }
    try {
      final launchScope = capture.isManual
          ? ActivitySummaryScope(manualCaptureId: capture.id)
          : ActivitySummaryScope(captureRunId: capture.captureRunId!);
      // Future.wait keeps every sibling error handled. Starting assignment
      // first and then throwing synchronously from a later sibling would
      // orphan that Future and surface it as an uncaught zone error.
      bool ownsAssignmentRequest() =>
          !_disposed &&
          identical(_captureAssignmentRequest, assignmentRequest) &&
          selectedCaptureKey == capture.key &&
          selectedCapture?.manualCapture?.credentialRevision ==
              capture.manualCapture?.credentialRevision;
      final assignmentFuture = _loadCaptureAssignment(capture)
          .then<CaptureAssignment?>(
            (assignment) {
              // Assignment and evidence are independent reads. A failed index
              // must not turn a confirmed assignment into an unassigned run.
              if (ownsAssignmentRequest()) {
                selectedAssignment = assignment;
                selectedCaptureLaunchIncomplete =
                    assignment == null || capture.stoppedBeforeStart;
                if (errorMessage == _captureAssignmentError) {
                  errorMessage = null;
                }
                _captureAssignmentError = null;
              }
              return assignment;
            },
            onError: (Object error, StackTrace stackTrace) {
              // This is required control state, so preserve its failure even when
              // a sibling optional inspection already invalidated that generation.
              if (ownsAssignmentRequest()) {
                _captureAssignmentError = _describeError(error);
                errorMessage = _captureAssignmentError;
                notifyListeners();
              }
              Error.throwWithStackTrace(error, stackTrace);
            },
          );
      // Launch summary carries an EXISTS for retained full bodies. When the
      // Server proves absence, skip conversations(200) identity enrichment.
      final summaryFuture = _futureOrError(
        () => loadActivitySummary(launchScope),
      );
      final acpFuture = capture.isACP && _api is ACPObservationApi
          ? (_api as ACPObservationApi).acpObservation(capture.key)
          : Future<ACPRecord?>.value();
      // Optional, so it never waits on or fails the rest of the detail.
      _loadCaptureProtections(capture);
      final values = await Future.wait<Object?>([
        assignmentFuture,
        summaryFuture,
        acpFuture,
      ]);
      if (_disposed ||
          generation != _selectionGeneration ||
          selectedCaptureKey != capture.key ||
          selectedCapture?.manualCapture?.credentialRevision !=
              capture.manualCapture?.credentialRevision) {
        return;
      }
      final assignment = values[0] as CaptureAssignment?;
      final summary = values[1]! as ExchangeSummary;
      final acp = values[2] as ACPRecord?;
      selectedAssignment = assignment;
      selectedACP = acp;
      selectedCaptureLaunchIncomplete =
          selectedAssignment == null || capture.stoppedBeforeStart;
      // The stopped launch offers "Install and trust" only when this Mac is
      // known not to trust the certificate.
      if (capture.stoppedBeforeStart &&
          rootTrustManagement &&
          rootCAStatus == null) {
        unawaited(refreshRootCA(quiet: true));
      }
      if (summary.contentBodiesAvailable == false) {
        _summaryBodiesAbsent = true;
        selectedCaptureConversations = const ConversationPage(
          items: [],
          nextCursor: null,
        );
        selectedCaptureConversationKey = null;
        selectedCapturePage = const ActivityPage(items: [], nextCursor: null);
        if (!_captureViewChosen) {
          showCaptureRequestRecords = false;
          _captureViewChosen = true;
        }
        captureActivitiesLoading = false;
        detailLoading = false;
        if (errorMessage == captureDetailError) errorMessage = null;
        captureDetailError = null;
        captureInspectionFailure = null;
        notifyListeners();
        return;
      }
      _summaryBodiesAbsent = summary.contentBodiesAvailable == false;
      final conversationPage = await _captureConversationPage(
        capture,
        limit: 200,
      );
      if (_disposed ||
          generation != _selectionGeneration ||
          selectedCaptureKey != capture.key ||
          selectedCapture?.manualCapture?.credentialRevision !=
              capture.manualCapture?.credentialRevision) {
        return;
      }
      selectedCaptureConversations = conversationPage;
      final available = captureConversations;
      if (followLatest && available.isNotEmpty) {
        selectedCaptureConversationKey = available.first.key;
      } else if (!available.any(
        (value) => value.key == selectedCaptureConversationKey,
      )) {
        final migrated =
            previousConversation?.conversation.kind == 'pending_exchange'
            ? available
                  .where(
                    (value) =>
                        value.latest.id == previousConversation!.latest.id,
                  )
                  .firstOrNull
            : null;
        selectedCaptureConversationKey =
            migrated?.key ?? _preferredCaptureConversation(available)?.key;
      }
      final selectedKey = selectedCaptureConversationKey;
      final cached = selectedKey == null
          ? null
          : _cachedCaptureConversationPage(capture.key, selectedKey);
      // Directory AvailableBodies is a bounded metadata check. When every
      // conversation already proves absent bodies, skip the activity timeline
      // fetch — statistics use activitySummary, not this page.
      final directoryBodies = available
          .map((conversation) => conversation.latest.contentAvailable)
          .toList(growable: false);
      final anyRetainedBody = directoryBodies.any((value) => value == true);
      final allKnownAbsent =
          directoryBodies.isNotEmpty &&
          directoryBodies.every((value) => value == false);
      if (!_captureViewChosen &&
          available.isEmpty &&
          capture.kind == 'managed_run' &&
          capture.running &&
          capture.observation == 'waiting_for_traffic') {
        // Nothing to summarise yet: the request list says what it waits for,
        // and the first request decides the view as usual.
        showCaptureRequestRecords = true;
      }
      if (!_captureViewChosen && (anyRetainedBody || allKnownAbsent)) {
        showCaptureRequestRecords = anyRetainedBody;
        _captureViewChosen = true;
      }
      final latest = selectedKey == null || allKnownAbsent
          ? const ActivityPage(items: [], nextCursor: null)
          : await _captureActivityPage(
              capture,
              conversationId: selectedKey,
              limit: 100,
            );
      if (_disposed ||
          generation != _selectionGeneration ||
          selectedCaptureKey != capture.key ||
          selectedCapture?.manualCapture?.credentialRevision !=
              capture.manualCapture?.credentialRevision) {
        return;
      }
      final retained =
          quiet &&
              currentPage != null &&
              currentConversationKey == selectedCaptureConversationKey
          ? currentPage
          : cached;
      selectedCapturePage = allKnownAbsent
          ? const ActivityPage(items: [], nextCursor: null)
          : _reconcileCaptureConversationPage(retained, latest);
      if (!_captureViewChosen) {
        // The selected independent request may still be pending. Other
        // conversations can already prove retained bodies; do not hide their
        // records just because the newest request has no terminal row yet.
        final completed = selectedActivities
            .followedBy(available.map((conversation) => conversation.latest))
            .where((record) => record.status != 'pending');
        if (completed.isNotEmpty) {
          showCaptureRequestRecords = completed.any(
            // Unknown availability is not evidence of retained bodies.
            (record) => record.contentAvailable == true,
          );
          _captureViewChosen = true;
        }
      }
      if (selectedKey != null) {
        _cacheCaptureConversationPage(
          capture.key,
          selectedKey,
          selectedCapturePage!,
        );
      }
      captureActivitiesLoading = false;
      detailLoading = false;
      if (errorMessage == captureDetailError) errorMessage = null;
      captureDetailError = null;
      captureInspectionFailure = null;
      notifyListeners();
    } catch (error) {
      if (_disposed || generation != _selectionGeneration) return;
      captureActivitiesLoading = false;
      detailLoading = false;
      _invalidateActivityInspection(error);
      captureDetailError = _describeError(error);
      if (error is ControlProblem &&
          ((error.status == 409 && error.reasonCode == 'inspection_changed') ||
              (error.status == 503 &&
                  error.reasonCode == 'inspection_unavailable'))) {
        captureInspectionFailure = ControlFailure.from(error);
      } else {
        captureInspectionFailure = null;
        errorMessage = captureDetailError;
      }
      notifyListeners();
    } finally {
      _captureDetailLoads -= 1;
    }
  }

  /// Reads which client protections act on [capture]. Only the newest read
  /// for the selection still on screen applies, so a slower answer for an
  /// earlier session or an earlier routing set is dropped. Any failure leaves
  /// null, which hides the section.
  void _loadCaptureProtections(CaptureRecord capture) {
    if (_api case final CaptureProtectionReader reader) {
      final generation = ++_captureProtectionsGeneration;
      unawaited(() async {
        CaptureClientProtections? protections;
        try {
          protections = await reader.captureClientProtections(capture.key);
        } catch (_) {
          protections = null;
        }
        if (_disposed ||
            generation != _captureProtectionsGeneration ||
            selectedCaptureKey != capture.key) {
          return;
        }
        selectedCaptureProtections = protections;
        notifyListeners();
      }());
    }
  }

  Future<CaptureAssignment?> _loadCaptureAssignment(
    CaptureRecord capture,
  ) async {
    try {
      return await _api.captureAssignment(capture.key);
    } on ControlProblem catch (error) {
      // Older pre-launch failures can leave a finished run without a child
      // record or assignment. Recording placeholders are not traffic proof.
      if (error.status == 404 &&
          error.reasonCode == 'capture_assignment_not_found' &&
          !capture.isManual &&
          capture.observation == 'waiting_for_traffic' &&
          !capture.running &&
          capture.managedRun?.processId == null) {
        return null;
      }
      rethrow;
    }
  }

  Future<ActivityPage> _captureActivityPage(
    CaptureRecord capture, {
    String? cursor,
    String? conversationId,
    required int limit,
  }) {
    final nativeSession =
        conversationId != null &&
        captureConversations.any(
          (value) =>
              value.key == conversationId &&
              value.conversation.evidence == 'explicit_session',
        );
    return _api.activities(
      cursor: cursor,
      limit: limit,
      // A Capture is one launch boundary. A proven native Client Session may
      // continue through a later launch, so its exact projection is the query
      // authority and the current Capture must not truncate the timeline.
      captureRunId: nativeSession || capture.isManual
          ? null
          : capture.captureRunId,
      manualCaptureId: nativeSession || !capture.isManual ? null : capture.id,
      conversationId: conversationId,
    );
  }

  Future<ConversationPage> _captureConversationPage(
    CaptureRecord capture, {
    String? cursor,
    required int limit,
  }) => _api.conversations(
    cursor: cursor,
    limit: limit,
    captureRunId: capture.isManual ? null : capture.captureRunId,
    manualCaptureId: capture.isManual ? capture.id : null,
  );

  ConversationSummary? _preferredCaptureConversation(
    List<ConversationSummary> values,
  ) =>
      values.where((value) => value.conversation.kind == 'main').firstOrNull ??
      values.where((value) => value.conversation.kind == 'agent').firstOrNull ??
      values.firstOrNull;

  Future<void> selectCaptureConversation(
    String key, {
    bool scopeLedger = false,
  }) async {
    final capture = selectedCapture;
    if (capture == null ||
        !captureConversations.any((value) => value.key == key)) {
      return;
    }
    if (scopeLedger && captureLedgerWholeSession) {
      captureLedgerWholeSession = false;
      unawaited(refreshCaptureHeaderSummary());
      notifyListeners();
    }
    if (selectedCaptureConversationKey == key && selectedCapturePage != null) {
      return;
    }
    final generation = ++_selectionGeneration;
    final captureKey = capture.key;
    selectedCaptureConversationKey = key;
    if (scopeLedger || !captureLedgerWholeSession) {
      unawaited(refreshCaptureHeaderSummary());
    }
    if (_captureBodiesKnownAbsent) {
      selectedCapturePage = const ActivityPage(items: [], nextCursor: null);
      captureActivitiesLoading = false;
      notifyListeners();
      return;
    }
    final cached = _cachedCaptureConversationPage(captureKey, key);
    selectedCapturePage = cached;
    captureActivitiesLoading = true;
    errorMessage = null;
    notifyListeners();
    try {
      final page = await _captureActivityPage(
        capture,
        conversationId: key,
        limit: 100,
      );
      if (_disposed ||
          generation != _selectionGeneration ||
          selectedCaptureKey != captureKey ||
          selectedCaptureConversationKey != key) {
        return;
      }
      selectedCapturePage = _reconcileCaptureConversationPage(cached, page);
      _cacheCaptureConversationPage(captureKey, key, selectedCapturePage!);
      captureActivitiesLoading = false;
      notifyListeners();
    } catch (error) {
      if (_disposed || generation != _selectionGeneration) return;
      captureActivitiesLoading = false;
      if (!_invalidateActivityInspection(error)) {
        errorMessage = _describeError(error);
      }
      notifyListeners();
    }
  }

  Future<void> loadMoreSelectedCapture() async {
    final capture = selectedCapture;
    final current = selectedCapturePage;
    final cursor = current?.nextCursor;
    if (capture == null ||
        current == null ||
        cursor == null ||
        captureActivitiesLoading) {
      return;
    }
    final captureKey = capture.key;
    final conversationKey = selectedCaptureConversationKey;
    final generation = _selectionGeneration;
    captureActivitiesLoading = true;
    errorMessage = null;
    notifyListeners();
    try {
      final page = await _captureActivityPage(
        capture,
        cursor: cursor,
        conversationId: selectedCaptureConversationKey,
        limit: 100,
      );
      if (_disposed ||
          generation != _selectionGeneration ||
          selectedCaptureKey != captureKey ||
          selectedCaptureConversationKey != conversationKey) {
        return;
      }
      final unique = <String, ActivityRecord>{
        for (final item in current.items) item.id: item,
        for (final item in page.items) item.id: item,
      };
      selectedCapturePage = ActivityPage(
        items: unique.values.toList(growable: false),
        nextCursor: page.nextCursor,
      );
      if (conversationKey != null) {
        _cacheCaptureConversationPage(
          captureKey,
          conversationKey,
          selectedCapturePage!,
        );
      }
      captureActivitiesLoading = false;
      notifyListeners();
    } catch (error) {
      if (_disposed ||
          generation != _selectionGeneration ||
          selectedCaptureKey != captureKey ||
          selectedCaptureConversationKey != conversationKey) {
        return;
      }
      captureActivitiesLoading = false;
      if (!_invalidateActivityInspection(error)) {
        errorMessage = _describeError(error);
      }
      notifyListeners();
    }
  }

  Future<bool> revokeSelectedManualCapture() async {
    final capture = selectedCapture;
    if (capture == null || !capture.isManual || !capture.running || mutating) {
      return false;
    }
    mutating = true;
    errorMessage = null;
    operationNotice = null;
    notifyListeners();
    try {
      final current = await _api.manualCaptureState(capture.id);
      if (current.state != 'active') {
        throw const ControlProblem(
          status: 409,
          reasonCode: 'manual_capture_not_active',
          messageKey: 'error.manual_capture_not_active',
        );
      }
      await _api.revokeManualCapture(
        manualCaptureId: capture.id,
        stateTag: current.stateTag,
      );
      final updated = await _api.loadDashboard();
      if (_disposed) return false;
      data = updated;
      operationNotice = 'manual_capture.revoked';
      mutating = false;
      notifyListeners();
      return true;
    } catch (error) {
      if (_disposed) return false;
      errorMessage = _describeError(error);
      mutating = false;
      notifyListeners();
      return false;
    }
  }

  Future<ManualCaptureContext?> loadManualCaptureContext(
    String environmentId,
  ) async {
    errorMessage = null;
    notifyListeners();
    try {
      return await _api.manualCaptureContext(environmentId);
    } catch (error) {
      if (_disposed) return null;
      errorMessage = _describeError(error);
      notifyListeners();
      return null;
    }
  }

  Future<ManualCaptureGrantStateTag?> createManualCapture({
    required ManualCaptureContext context,
    required String displayName,
    required String clientClass,
    required String lifetime,
    int? expiresInSeconds,
  }) async {
    if (mutating) return null;
    mutating = true;
    errorMessage = null;
    operationNotice = null;
    notifyListeners();
    try {
      final created = await _api.createManualCapture(
        context: context,
        displayName: displayName.trim(),
        clientClass: clientClass,
        lifetime: lifetime,
        expiresInSeconds: expiresInSeconds,
      );
      final updated = await _api.loadDashboard();
      if (_disposed) return null;
      data = updated;
      final key = 'manual_capture:${created.grant.capture.id}';
      if (selectedCaptureKey != key) {
        selectedCaptureKey = key;
        // What was read for the session open before belongs to it, not to
        // the new login: its requests would show under the new name.
        _resetCaptureDetail();
      }
      operationNotice = 'manual_capture.created';
      mutating = false;
      notifyListeners();
      final capture = selectedCapture;
      if (capture != null) await _loadCaptureDetail(capture);
      return created;
    } catch (error) {
      if (_disposed) return null;
      errorMessage = _describeError(error);
      mutating = false;
      notifyListeners();
      return null;
    }
  }

  Future<ManualCaptureGrantStateTag?> rotateSelectedManualCapture() async {
    final capture = selectedCapture;
    if (capture == null || !capture.isManual || !capture.running || mutating) {
      return null;
    }
    mutating = true;
    errorMessage = null;
    operationNotice = null;
    notifyListeners();
    try {
      final current = await _api.manualCaptureState(capture.id);
      if (current.state != 'active') {
        throw const ControlProblem(
          status: 409,
          reasonCode: 'manual_capture_not_active',
          messageKey: 'error.manual_capture_not_active',
        );
      }
      final rotated = await _api.rotateManualCapture(current);
      final updated = await _api.loadDashboard();
      if (_disposed) return null;
      data = updated;
      operationNotice = 'manual_capture.rotated';
      mutating = false;
      notifyListeners();
      return rotated;
    } catch (error) {
      if (_disposed) return null;
      errorMessage = _describeError(error);
      mutating = false;
      notifyListeners();
      return null;
    }
  }

  void clearNotice() {
    operationNotice = null;
    notifyListeners();
  }

  String _describeError(Object error) {
    final copy = AppCopy.forLanguage(language);
    return switch (error) {
      DashboardUnavailable failure => _describeError(failure.cause),
      TimeoutException() => copy('error.control_timeout'),
      EnvironmentUpstreamReferenceException() => copy(
        'error.environment_upstream_changed',
      ),
      _ => copy(ControlFailure.from(error).messageKey),
    };
  }

  String _describeDiagnostic(Object error) => switch (error) {
    DashboardUnavailable failure => _describeDiagnostic(failure.cause),
    ControlProblem() =>
      ControlFailure.from(error).diagnostic ?? error.reasonCode,
    ControlContractException contract => contract.message,
    _ => error.toString(),
  };

  bool _beginInventoryMutation() {
    if (_disposed || data == null || inventoryMutating || environmentMutating) {
      return false;
    }
    _invalidateDashboardReads();
    inventoryMutating = true;
    inventoryError = null;
    inventoryErrorDiagnostic = null;
    inventoryNotice = null;
    inventoryNoticeParams = const {};
    notifyListeners();
    return true;
  }

  bool _beginEnvironmentMutation() {
    if (_disposed || data == null || inventoryMutating || environmentMutating) {
      return false;
    }
    _invalidateDashboardReads();
    environmentMutating = true;
    environmentError = null;
    environmentErrorDiagnostic = null;
    return true;
  }

  void _invalidateDashboardReads() {
    // Reads started before a write cannot roll back the successful local result.
    ++_dashboardGeneration;
    loading = false;
    captureDirectoryLoading = false;
  }

  ControlFailure get inventoryFailure => ControlFailure(
    inventoryError ?? 'error.control_result_unknown',
    inventoryErrorDiagnostic,
  );

  void _clearNetworkError() {
    networkError = null;
    networkErrorDiagnostic = null;
  }

  void _setNetworkError(Object error) {
    final failure = ControlFailure.from(error);
    networkError = failure.messageKey;
    networkErrorDiagnostic = failure.diagnostic;
  }

  void _setInventoryError(Object error) {
    final failure = ControlFailure.from(error);
    inventoryError = failure.messageKey;
    inventoryErrorDiagnostic = failure.diagnostic;
  }

  Future<void> _reconcileAccountConflict(Object error) async {
    if (error is! ControlProblem ||
        error.reasonCode != 'provider_account_conflict') {
      return;
    }
    try {
      final latest = await _api.loadDashboard();
      if (!_disposed && data != null) {
        data = _dashboardWith(
          data!,
          accounts: latest.accounts,
          endpoints: latest.endpoints,
        );
      }
    } catch (_) {
      // Preserve the failed operation and the user's draft if refresh also fails.
    }
  }

  void _setEnvironmentError(Object error) {
    final failure = switch (error) {
      EnvironmentUpstreamReferenceException() => const ControlFailure(
        'error.environment_upstream_changed',
        'environment_upstream_incompatible',
      ),
      EnvironmentAccountSelectionException() => const ControlFailure(
        'error.account_selection_empty',
        'environment_account_selection_empty',
      ),
      _ => ControlFailure.from(error),
    };
    environmentError = failure.messageKey;
    environmentErrorDiagnostic = failure.diagnostic;
  }

  String _terminalCommandError(Object error) => switch (error) {
    TerminalCommandException exception => exception.failure.copyKey,
    _ => 'terminal.error.failed',
  };

  static DashboardData _dashboardWith(
    DashboardData current, {
    RuntimeStatus? status,
    List<CaptureRecord>? captures,
    String? captureNextCursor,
    bool replaceCaptureCursor = false,
    List<EnvironmentRecord>? environments,
    List<UpstreamEndpoint>? endpoints,
    List<ProviderAccount>? accounts,
  }) => DashboardData(
    status: status ?? current.status,
    captures: captures ?? current.captures,
    captureNextCursor: replaceCaptureCursor
        ? captureNextCursor
        : current.captureNextCursor,
    environments: environments ?? current.environments,
    endpoints: endpoints ?? current.endpoints,
    accounts: accounts ?? current.accounts,
  );

  static DashboardData _mergePolledDashboard(
    DashboardData? current,
    DashboardData updated,
  ) {
    if (current == null || current.captures.length <= updated.captures.length) {
      return updated;
    }
    final captures = <String, CaptureRecord>{
      for (final capture in current.captures) capture.key: capture,
      for (final capture in updated.captures) capture.key: capture,
    };
    return DashboardData(
      status: updated.status,
      captures: captures.values.toList(growable: false),
      captureNextCursor: current.captureNextCursor,
      environments: updated.environments,
      endpoints: updated.endpoints,
      accounts: updated.accounts,
    );
  }

  static bool _sameDashboard(DashboardData? left, DashboardData right) {
    if (left == null ||
        left.captureNextCursor != right.captureNextCursor ||
        !_sameRuntimeStatus(left.status, right.status)) {
      return false;
    }
    return _sameList(left.captures, right.captures, _sameCapture) &&
        _sameList(left.environments, right.environments, _sameEnvironment) &&
        _sameList(left.endpoints, right.endpoints, _sameEndpoint) &&
        _sameList(left.accounts, right.accounts, _sameAccount);
  }

  static bool _sameRuntimeStatus(RuntimeStatus left, RuntimeStatus right) {
    final a = left.offlineHold;
    final b = right.offlineHold;
    return left.ready == right.ready &&
        left.productBuild == right.productBuild &&
        left.state == right.state &&
        left.host == right.host &&
        left.schemaRevision == right.schemaRevision &&
        left.storage == right.storage &&
        left.storageFailure == right.storageFailure &&
        left.recordingFailure == right.recordingFailure &&
        left.recordingMaintenanceFailure == right.recordingMaintenanceFailure &&
        left.recording == right.recording &&
        left.environmentProjection == right.environmentProjection &&
        listEquals(
          left.unavailableEnvironments,
          right.unavailableEnvironments,
        ) &&
        left.instanceId == right.instanceId &&
        left.startedAt == right.startedAt &&
        left.stoppedAt == right.stoppedAt &&
        left.stopReasonCode == right.stopReasonCode &&
        a.state == b.state &&
        a.revision == b.revision &&
        a.since == b.since &&
        a.activeActions == b.activeActions &&
        a.enteringActions == b.enteringActions &&
        a.activeEgress == b.activeEgress &&
        a.queuedRequests == b.queuedRequests &&
        a.heldBytes == b.heldBytes &&
        a.safeToDisconnect == b.safeToDisconnect &&
        mapEquals(a.activeByKind, b.activeByKind) &&
        mapEquals(a.queuedByKind, b.queuedByKind) &&
        a.lastProbeReason == b.lastProbeReason;
  }

  static bool _sameCapture(CaptureRecord left, CaptureRecord right) =>
      left.key == right.key &&
      left.displayName == right.displayName &&
      left.state == right.state &&
      left.observation == right.observation &&
      left.createdAt == right.createdAt &&
      left.updatedAt == right.updatedAt;

  static bool _sameEnvironment(
    EnvironmentRecord left,
    EnvironmentRecord right,
  ) =>
      left.id == right.id &&
      left.name == right.name &&
      left.state == right.state &&
      left.revision == right.revision &&
      left.digest == right.digest;

  static bool _sameEndpoint(UpstreamEndpoint left, UpstreamEndpoint right) =>
      left.id == right.id &&
      left.displayName == right.displayName &&
      left.origin == right.origin &&
      left.realmId == right.realmId &&
      left.state == right.state &&
      left.revision == right.revision &&
      listEquals(left.backendProtocols, right.backendProtocols) &&
      listEquals(left.capabilities, right.capabilities) &&
      listEquals(left.accountKinds, right.accountKinds);

  static bool _sameAccount(ProviderAccount left, ProviderAccount right) {
    final a = left.codexOAuth;
    final b = right.codexOAuth;
    final ta = left.tokenInfo;
    final tb = right.tokenInfo;
    return left.id == right.id &&
        left.displayName == right.displayName &&
        left.note == right.note &&
        left.noteRevision == right.noteRevision &&
        left.settingsRevision == right.settingsRevision &&
        left.automaticRefresh == right.automaticRefresh &&
        left.cyberAccessProgram == right.cyberAccessProgram &&
        left.supportsAutomaticRefresh == right.supportsAutomaticRefresh &&
        left.allowTranslatedClients == right.allowTranslatedClients &&
        left.supportsTranslatedClients == right.supportsTranslatedClients &&
        left.egressProfile == right.egressProfile &&
        left.credentialOrigin == right.credentialOrigin &&
        listEquals(left.linkedEndpointIds, right.linkedEndpointIds) &&
        left.associationRevision == right.associationRevision &&
        left.kind == right.kind &&
        left.realmId == right.realmId &&
        left.state == right.state &&
        left.revision == right.revision &&
        left.credentialState == right.credentialState &&
        left.credentialEpoch == right.credentialEpoch &&
        listEquals(left.setHeaderNames, right.setHeaderNames) &&
        listEquals(left.deleteHeaderNames, right.deleteHeaderNames) &&
        ((a == null && b == null) ||
            (a != null &&
                b != null &&
                a.chatgptAccountId == b.chatgptAccountId &&
                a.email == b.email &&
                a.userId == b.userId &&
                a.planType == b.planType &&
                a.fedRamp == b.fedRamp &&
                a.expiresAt == b.expiresAt &&
                a.lastRefresh == b.lastRefresh &&
                a.state == b.state)) &&
        ((ta == null && tb == null) ||
            (ta != null &&
                tb != null &&
                ta.chatgptAccountId == tb.chatgptAccountId &&
                ta.email == tb.email &&
                ta.userId == tb.userId &&
                ta.planType == tb.planType &&
                ta.issuedAt == tb.issuedAt &&
                ta.authenticatedAt == tb.authenticatedAt &&
                ta.expiresAt == tb.expiresAt));
  }

  static bool _sameApprovals(
    List<ApprovalRecord> left,
    List<ApprovalRecord> right,
  ) => _sameList(
    left,
    right,
    (a, b) =>
        a.id == b.id &&
        a.revision == b.revision &&
        a.state == b.state &&
        a.requestCount == b.requestCount &&
        a.waiterCount == b.waiterCount &&
        a.expiresAt == b.expiresAt &&
        a.resolvedAt == b.resolvedAt,
  );

  static bool _sameList<T>(
    List<T> left,
    List<T> right,
    bool Function(T left, T right) same,
  ) {
    if (identical(left, right)) return true;
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!same(left[index], right[index])) return false;
    }
    return true;
  }

  static String _newUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  String newEnvironmentChildIdentityNonce() => _newUuid();

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    transparentCapture?.removeListener(_transparentCaptureChanged);
    if (_observingLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _observingLifecycle = false;
    }
    _poller?.cancel();
    _evidencePoller?.cancel();
    _accountQuotaPoller?.cancel();
    _conversationHighlightTimer?.cancel();
    _refreshCheckTimer?.cancel();
    _shellBridge.dispose();
    for (final load in _providerAccountQuotaLoads.values) {
      if (!load.result.isCompleted) load.result.complete(null);
    }
    _providerAccountQuotaLoads.clear();
    _invalidateEvidenceCaches();
    _nativeContentInvalidations.dispose();
    unawaited(_flushPreferencesAndCloseRuntime());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.resumed && setupGuideEligible) {
      // Back from Terminal, where the person may have just set something up.
      // The shell is asked only while the guide or Access and launch shows.
      unawaited(refreshSetupFacts());
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _pollingVisible = false;
      _pollFailingSince = null;
      _pollStartedAt = null;
      _syncStaleNotification();
    } else if (state == AppLifecycleState.resumed && !_pollingVisible) {
      _pollingVisible = true;
      unawaited(_refreshDueProviderAccountQuotas());
      unawaited(refresh(manual: false));
    }
  }

  Future<void> _flushPreferencesAndCloseRuntime() async {
    try {
      await flushPreferences().timeout(const Duration(milliseconds: 750));
    } on Object {
      // Preference state is non-authoritative. Runtime shutdown must not be
      // held hostage by a stalled platform channel during application exit.
    } finally {
      await _closeRuntime();
    }
  }
}

({RawEvidenceEnvelope request, RawEvidenceEnvelope response})?
_messageTransformSamplePair(RawEvidencePage? page) {
  if (page == null) return null;
  for (final response in page.items.reversed) {
    if (response.layer != 'transform_response_input' ||
        response.payloadState != 'captured' ||
        !response.revealAvailable ||
        response.attemptId == null ||
        response.statusCode == null ||
        response.trailerCount != 0 ||
        response.redactedCredentialFields.isNotEmpty ||
        !const {
          'message_transform_input',
          'message_transform_stream_input',
        }.contains(response.representation)) {
      continue;
    }
    for (final request in page.items.reversed) {
      if (request.layer == 'transform_request_input' &&
          request.payloadState == 'captured' &&
          request.revealAvailable &&
          request.attemptId == response.attemptId &&
          request.scopeKind == response.scopeKind &&
          request.scopeId == response.scopeId &&
          request.method == 'POST' &&
          const {
            '/v1/messages',
            '/v1/responses',
            '/v1/chat/completions',
          }.contains(request.path) &&
          request.representation == 'message_transform_input' &&
          request.trailerCount == 0 &&
          request.redactedCredentialFields.isEmpty) {
        return (request: request, response: response);
      }
    }
  }
  return null;
}

final class ConversationSummary {
  const ConversationSummary({
    required this.key,
    required this.conversation,
    required this.firstObservedAt,
    required this.latest,
    required this.turnCount,
    required this.captureRunId,
  });

  factory ConversationSummary.fromRecord(ConversationRecord record) =>
      ConversationSummary(
        key: record.conversation.id,
        conversation: record.conversation,
        firstObservedAt: record.firstObservedAt,
        latest: record.latest,
        turnCount: record.turnCount,
        captureRunId: record.latest.captureRunId,
      );

  final String key;
  final ActivityConversationRef conversation;
  final DateTime firstObservedAt;
  final ActivityRecord latest;
  final int turnCount;
  final String? captureRunId;

  bool get exchangeScoped => const {
    'pending_exchange',
    'isolated_subagent',
    'isolated_exchange',
  }.contains(conversation.kind);
}

/// The number of Activities a Capture keeps in memory while it is watched.
///
/// A poll used to union its newest window into everything already held and
/// keep the result, so a Capture that kept producing Exchanges grew this list
/// without limit. The whole workbench rebuilds on every controller change, so
/// the cost of that list is paid on every notification: the UI degraded the
/// longer a live Capture stayed open, until it stopped answering clicks.
///
/// Five pages is deep enough that ordinary scrolling never reaches the edge,
/// and the tail is not lost — `loadMoreCaptureActivities` fetches it again.
const retainedCaptureActivityLimit = 500;

/// Turns a synchronous throw from [start] into a Future error so siblings
/// already in flight stay observed by Future.wait.
Future<T> _futureOrError<T>(Future<T> Function() start) {
  try {
    return start();
  } catch (error, stack) {
    return Future<T>.error(error, stack);
  }
}

/// Merges a freshly polled window into what is already held.
///
/// Two rules the previous inline version got wrong. A record present in both
/// takes its **newer** value, so a status that changed between polls lands
/// instead of being overwritten by the copy already in hand. And the result is
/// bounded, oldest first, because this list is rebuilt on every notification.
List<T> mergePolledWindow<T>(
  Iterable<T> current,
  Iterable<T> latest, {
  required String Function(T) identity,
  required Comparable<Object> Function(T) recency,
  int limit = retainedCaptureActivityLimit,
}) {
  final byIdentity = <String, T>{};
  for (final item in current) {
    byIdentity[identity(item)] = item;
  }
  for (final item in latest) {
    byIdentity[identity(item)] = item;
  }
  final ordered = byIdentity.values.toList()
    ..sort((left, right) => recency(right).compareTo(recency(left)));
  if (ordered.length <= limit) return ordered;
  return ordered.sublist(0, limit);
}

/// Describes a pre-filled Routing edit initiated from another page (such as
/// Scripts' "Turn on…", "Turn off…", "Update…", or Network exits' "Update…").
/// Routing consumes it and opens the standard editor + Impact Review flow so
/// every change is still reviewed before publishing.
final class PendingRoutingEdit {
  const PendingRoutingEdit({
    this.environmentId,
    this.createNew = false,
    this.initialName,
    this.clientEndpoints,
    this.clientToolAccess,
    this.openReviewImmediately = false,
    this.postPublishNoticeKey,
    this.postPublishNoticeParams = const {},
  });

  final String? environmentId;
  final bool createNew;
  final String? initialName;
  final List<EnvironmentClientEndpoint>? clientEndpoints;
  final EnvironmentClientToolAccess? clientToolAccess;
  final bool openReviewImmediately;
  final String? postPublishNoticeKey;
  final Map<String, Object> postPublishNoticeParams;
}

bool _sameConnectionRule(ConnectionRule left, ConnectionRule right) =>
    left.id == right.id &&
    left.priority == right.priority &&
    left.decision == right.decision &&
    left.match == right.match &&
    left.host == right.host &&
    left.port == right.port;

bool _sameConnectionRules(
  List<ConnectionRule> left,
  List<ConnectionRule> right,
) {
  if (left.length != right.length) return false;
  final leftSorted = List<ConnectionRule>.of(left)
    ..sort((a, b) => a.id.compareTo(b.id));
  final rightSorted = List<ConnectionRule>.of(right)
    ..sort((a, b) => a.id.compareTo(b.id));
  for (var index = 0; index < leftSorted.length; index += 1) {
    if (!_sameConnectionRule(leftSorted[index], rightSorted[index])) {
      return false;
    }
  }
  return true;
}
