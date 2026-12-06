import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/vibermate_mark.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import '../account/web_account_controls.dart';
import 'captures_view.dart';
import 'code_library_view.dart';
import 'endpoints_view.dart';
import 'environments_view.dart';
import 'evidence_search_dialog.dart';
import 'network_view.dart';
import 'provider_accounts_view.dart';
import 'settings_view.dart';
import 'usage_dashboard_view.dart';
import 'workbench_controller.dart';

// Product screenshots render the sample Preview dataset without the Preview
// markers; the published pages state that the screens show sample data.
const _productScreenshot = bool.fromEnvironment('VIBERMATE_SCREENSHOT');

bool _usesAppleShortcuts() =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

String _shortcutHint(bool apple, String key) => apple ? '⌘$key' : 'Ctrl+$key';

Offset _navTooltipRightPosition(TooltipPositionContext ctx) {
  final preferredX = ctx.target.dx + ctx.targetSize.width / 2 + 8;
  final maxX = math.max(8.0, ctx.overlaySize.width - ctx.tooltipSize.width - 8);
  final x = preferredX.clamp(8.0, maxX);
  final preferredY = ctx.target.dy - ctx.tooltipSize.height / 2;
  final maxY = math.max(
    8.0,
    ctx.overlaySize.height - ctx.tooltipSize.height - 8,
  );
  final y = preferredY.clamp(8.0, maxY);
  return Offset(x, y);
}

final class WorkbenchShell extends StatefulWidget {
  const WorkbenchShell({required this.controller, super.key});

  final WorkbenchController controller;

  @override
  State<WorkbenchShell> createState() => _WorkbenchShellState();
}

final class _WorkbenchShellState extends State<WorkbenchShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _attentionExpanded = false;
  int _lastAnnouncedPendingCount = 0;

  @override
  void initState() {
    super.initState();
    _lastAnnouncedPendingCount = widget.controller.pendingApprovalCount ?? 0;
    widget.controller.addListener(_onControllerChanged);
    widget.controller.onSearchRequestsRequested = _openSearchRequests;
  }

  @override
  void didUpdateWidget(covariant WorkbenchShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      if (oldWidget.controller.onSearchRequestsRequested ==
          _openSearchRequests) {
        oldWidget.controller.onSearchRequestsRequested = null;
      }
      _lastAnnouncedPendingCount = widget.controller.pendingApprovalCount ?? 0;
      widget.controller.addListener(_onControllerChanged);
      widget.controller.onSearchRequestsRequested = _openSearchRequests;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    if (widget.controller.onSearchRequestsRequested == _openSearchRequests) {
      widget.controller.onSearchRequestsRequested = null;
    }
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final count = widget.controller.pendingApprovalCount ?? 0;
    if (count > _lastAnnouncedPendingCount) {
      final copy = AppCopy.forLanguage(widget.controller.language);
      final message = copy.format('approval.attention.nav_semantic', {
        'count': count,
      });
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          message,
          Directionality.of(context),
        ),
      );
    }
    _lastAnnouncedPendingCount = count;
  }

  void _openSearchRequests() {
    if (!mounted || widget.controller.data == null) return;
    final copy = AppCopy.forLanguage(widget.controller.language);
    unawaited(
      showEvidenceSearchDialog(
        context,
        controller: widget.controller,
        copy: copy,
      ),
    );
  }

  Future<void> _confirmAndRestartRuntime(AppCopy copy) async {
    if (!mounted || !widget.controller.canRestartRuntime) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('restart-runtime-confirm-dialog'),
        title: Text(copy('status.restart.title')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: ViberMetrics.dialogCompactWidth,
          ),
          child: Text(copy('status.restart.body')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(copy('common.cancel')),
          ),
          FilledButton(
            key: const Key('restart-runtime-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(copy('status.restart.confirm')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await widget.controller.restartRuntime();
    }
  }

  void _selectSectionWithShortcut(WorkbenchSection section) {
    if (section == WorkbenchSection.usage &&
        !widget.controller.serverManagement) {
      return;
    }
    widget.controller.selectSection(section);
  }

  Map<ShortcutActivator, Intent> _shortcuts(bool apple) => {
    SingleActivator(LogicalKeyboardKey.keyR, meta: apple, control: !apple):
        const _RefreshIntent(),
    SingleActivator(LogicalKeyboardKey.keyK, meta: apple, control: !apple):
        const _SearchIntent(),
    SingleActivator(LogicalKeyboardKey.digit1, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.captures),
    SingleActivator(LogicalKeyboardKey.digit2, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.network),
    SingleActivator(LogicalKeyboardKey.digit3, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.usage),
    SingleActivator(LogicalKeyboardKey.digit4, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.environments),
    SingleActivator(LogicalKeyboardKey.digit5, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.providerAccounts),
    SingleActivator(LogicalKeyboardKey.digit6, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.codeLibrary),
    SingleActivator(LogicalKeyboardKey.digit7, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.networkExits),
    SingleActivator(LogicalKeyboardKey.comma, meta: apple, control: !apple):
        const _SectionIntent(WorkbenchSection.settings),
  };

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final apple = _usesAppleShortcuts();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final navMode = width >= _sidebarLabelBreakpoint
            ? _NavMode.sidebar
            : width >= _captionedRailBreakpoint
            ? _NavMode.captionedRail
            : _NavMode.iconRail;
        return AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final copy = AppCopy.forLanguage(controller.language);
            final attentionItems = _buildAttentionItems(context, copy);
            return Shortcuts(
              shortcuts: _shortcuts(apple),
              child: Actions(
                actions: {
                  _RefreshIntent: CallbackAction<_RefreshIntent>(
                    onInvoke: (_) =>
                        unawaited(controller.refresh(manual: true)),
                  ),
                  _SearchIntent: CallbackAction<_SearchIntent>(
                    onInvoke: (_) {
                      _openSearchRequests();
                      return null;
                    },
                  ),
                  _SectionIntent: CallbackAction<_SectionIntent>(
                    onInvoke: (intent) {
                      _selectSectionWithShortcut(intent.section);
                      return null;
                    },
                  ),
                },
                child: Focus(
                  autofocus: true,
                  child: Scaffold(
                    key: _scaffoldKey,
                    backgroundColor: context.viberColors.canvas,
                    drawer: navMode == _NavMode.iconRail
                        ? Drawer(
                            key: const Key('workbench-nav-drawer'),
                            width: _sidebarWidth,
                            backgroundColor: context.viberColors.canvas,
                            shape: const RoundedRectangleBorder(),
                            child: SafeArea(
                              child: _Sidebar(
                                controller: controller,
                                copy: copy,
                                mode: _NavMode.sidebar,
                                appleShortcuts: apple,
                                attentionItems: attentionItems,
                                onOpenSearch: () {
                                  Navigator.of(context).maybePop();
                                  _openSearchRequests();
                                },
                                onAfterNavigate: () =>
                                    Navigator.of(context).maybePop(),
                              ),
                            ),
                          )
                        : null,
                    body: Row(
                      children: [
                        FocusTraversalGroup(
                          policy: ReadingOrderTraversalPolicy(),
                          child: _Sidebar(
                            controller: controller,
                            copy: copy,
                            mode: navMode,
                            appleShortcuts: apple,
                            attentionItems: attentionItems,
                            onOpenSearch: _openSearchRequests,
                            onOpenDrawer: navMode == _NavMode.iconRail
                                ? () => _scaffoldKey.currentState?.openDrawer()
                                : null,
                          ),
                        ),
                        Expanded(
                          child: FocusTraversalGroup(
                            policy: ReadingOrderTraversalPolicy(),
                            // The inset sheet belongs to the roomy layout;
                            // narrower windows keep every pixel for content.
                            child: _WorkArea(
                              framed: navMode == _NavMode.sidebar,
                              child: _body(context, copy, attentionItems),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  List<_AttentionNoticeItem> _buildAttentionItems(
    BuildContext context,
    AppCopy copy,
  ) {
    final controller = widget.controller;
    final items = <_AttentionNoticeItem>[];
    final timeFormat = TimeFormat(copy);
    final syncedLabel = controller.lastSyncedAt != null
        ? timeFormat.time(controller.lastSyncedAt!)
        : null;
    final remoteHost = controller.remoteHostDisplay;

    // 1. Connection lost or failed manual refresh (`shell-1`).
    if (controller.connectionStale) {
      final timeText = syncedLabel ?? timeFormat.time(DateTime.now());
      items.add(
        _AttentionNoticeItem(
          key: const Key('runtime-connection-lost'),
          tone: InlineNoticeTone.warning,
          message: copy.format('status.attention.connection_lost', {
            'time': timeText,
          }),
          actionLabel: copy('status.attention.retry_now'),
          onAction: () => unawaited(controller.refresh(manual: true)),
          secondaryActionLabel:
              controller.connectionStaleLong && controller.canRestartRuntime
              ? copy('status.attention.restart_runtime')
              : null,
          onSecondaryAction:
              controller.connectionStaleLong && controller.canRestartRuntime
              ? () => unawaited(_confirmAndRestartRuntime(copy))
              : null,
        ),
      );
    } else if (controller.manualRefreshFailure case final failure?) {
      final timeText = syncedLabel ?? timeFormat.time(DateTime.now());
      items.add(
        _AttentionNoticeItem(
          key: const Key('runtime-refresh-failed'),
          tone: InlineNoticeTone.warning,
          message: copy.format('status.attention.refresh_failed', {
            'time': timeText,
          }),
          actionLabel: copy('status.attention.retry_now'),
          onAction: () => unawaited(controller.refresh(manual: true)),
          technicalDetails: failure.diagnostic ?? copy(failure.messageKey),
          technicalDetailsLabel: copy('common.technical_details'),
        ),
      );
    }

    final status = controller.runtimeStatus;

    // 2. Proxy stopped or storage failure (`shell-4`).
    if (status?.storageFailure case final failure?) {
      final technical = copy.format('status.failure.storage', {
        'operation': copy('status.failure.operation.${failure.operation}'),
        'reason': copy('status.failure.reason.${failure.reason}'),
        'at': timeFormat.dateTime(failure.at),
      });
      final baseMessage = copy.format('status.attention.storage_failure', {
        'time': timeFormat.dateTime(failure.at),
      });
      final message = controller.canRestartRuntime || remoteHost == null
          ? baseMessage
          : copy.sentences([
              baseMessage,
              copy.format('status.attention.remote_restart', {
                'host': remoteHost,
              }),
            ]);
      items.add(
        _AttentionNoticeItem(
          key: const Key('runtime-storage-failure'),
          tone: InlineNoticeTone.error,
          message: message,
          actionLabel: controller.canRestartRuntime
              ? copy('status.attention.restart_runtime')
              : copy('common.retry'),
          onAction: controller.canRestartRuntime
              ? () => unawaited(_confirmAndRestartRuntime(copy))
              : () => unawaited(controller.refresh(manual: true)),
          secondaryActionLabel: copy('status.attention.open_storage'),
          onSecondaryAction: controller.openStorageSettings,
          technicalDetails: technical,
          technicalDetailsLabel: copy('common.technical_details'),
        ),
      );
    } else if (status != null && !status.healthy) {
      final baseMessage = copy('status.attention.proxy_stopped');
      final message = controller.canRestartRuntime || remoteHost == null
          ? baseMessage
          : copy.sentences([
              baseMessage,
              copy.format('status.attention.remote_restart', {
                'host': remoteHost,
              }),
            ]);
      items.add(
        _AttentionNoticeItem(
          key: const Key('runtime-proxy-stopped'),
          tone: InlineNoticeTone.error,
          message: message,
          actionLabel: controller.canRestartRuntime
              ? copy('status.attention.restart_runtime')
              : copy('common.retry'),
          onAction: controller.canRestartRuntime
              ? () => unawaited(_confirmAndRestartRuntime(copy))
              : () => unawaited(controller.refresh(manual: true)),
          technicalDetails: _runtimeStateLabel(copy, status.state),
          technicalDetailsLabel: copy('common.technical_details'),
        ),
      );
    }

    // 3. Recording paused (low space), incomplete, or recording failure (`shell-4`).
    if (status?.recording case final recording?) {
      if (recording.lowSpacePause) {
        items.add(
          _AttentionNoticeItem(
            key: const Key('runtime-recording-low-space'),
            tone: InlineNoticeTone.error,
            message: copy('status.recording.low_space'),
            actionLabel: copy('status.attention.open_storage'),
            onAction: controller.openStorageSettings,
          ),
        );
      } else if (recording.incomplete) {
        final technical = copy.format('status.recording.evidence', {
          'state': copy('status.recording.${recording.state}'),
          'dropped': '${recording.dropped}',
          'unconfirmed': '${recording.unconfirmed}',
        });
        items.add(
          _AttentionNoticeItem(
            key: const Key('runtime-recording-state'),
            tone: InlineNoticeTone.warning,
            message: copy('status.attention.recording_incomplete'),
            technicalDetails: technical,
            technicalDetailsLabel: copy('common.technical_details'),
          ),
        );
      }
    }
    if (status?.recordingMaintenanceFailure case final failure?) {
      final technical = copy.format('status.maintenance.failure', {
        'phase': copy('status.maintenance.phase.${failure.phase}'),
        'reason': copy('status.maintenance.reason.${failure.reason}'),
        'at': timeFormat.dateTime(failure.at),
      });
      items.add(
        _AttentionNoticeItem(
          key: const Key('runtime-recording-maintenance-failure'),
          tone: InlineNoticeTone.warning,
          message: copy.format('status.attention.recording_failure', {
            'time': timeFormat.dateTime(failure.at),
          }),
          technicalDetails: technical,
          technicalDetailsLabel: copy('common.technical_details'),
        ),
      );
    }
    if (status?.recordingFailure case final failure?) {
      final technical = copy.format('status.failure.recording', {
        'operation': copy('status.failure.operation.${failure.operation}'),
        'reason': copy('status.failure.reason.${failure.reason}'),
        'at': timeFormat.dateTime(failure.at),
      });
      items.add(
        _AttentionNoticeItem(
          key: const Key('runtime-recording-failure'),
          tone: InlineNoticeTone.warning,
          message: copy.format('status.attention.recording_failure', {
            'time': timeFormat.dateTime(failure.at),
          }),
          technicalDetails: technical,
          technicalDetailsLabel: copy('common.technical_details'),
        ),
      );
    }

    // 4. Approvals waiting (`shell-2`, hidden on Approvals and deduped on Sessions).
    if (controller.data != null &&
        controller.section != WorkbenchSection.network) {
      final approvalNotice = _buildApprovalAttentionItem(copy, timeFormat);
      if (approvalNotice != null) items.add(approvalNotice);
    }

    // 5. Build mismatch (`shell-4`).
    if (controller.data != null &&
        (controller.runtimeBuildMismatch || controller.terminalBuildMismatch)) {
      items.add(
        _AttentionNoticeItem(
          key: const Key('product-build-mismatch'),
          tone: InlineNoticeTone.warning,
          message: copy.format('updates.mismatch', {
            'details': [
              copy.format('updates.app_build', {
                'build': controller.appProductBuild,
              }),
              if (controller.runtimeBuildMismatch)
                copy.format('updates.runtime_build', {
                  'build': controller.runtimeReleaseBuild!,
                }),
              if (controller.terminalBuildMismatch)
                copy.format('updates.terminal_build', {
                  'build': controller.terminalCommand!.installedBuild!,
                }),
            ].join(' · '),
          }),
          actionLabel: copy('updates.review'),
          onAction: controller.openUpdateSettings,
        ),
      );
    }

    // 6. Terminal notices (`shell-4`, hidden on Settings).
    if (controller.data != null &&
        controller.terminalManagement &&
        controller.section != WorkbenchSection.settings) {
      if (controller.terminalCommandError case final error?) {
        items.add(
          _AttentionNoticeItem(
            key: const Key('terminal-command-error-notice'),
            tone: InlineNoticeTone.error,
            message: '${copy('terminal.attention')} ${copy(error)}',
            actionLabel: copy('settings.title'),
            onAction: controller.openAccessSettings,
            onDismiss: controller.clearTerminalCommandMessage,
            dismissLabel: copy('common.dismiss'),
          ),
        );
      }
      if (controller.terminalCommandNotice case final notice?) {
        items.add(
          _AttentionNoticeItem(
            key: const Key('terminal-command-notice'),
            tone: InlineNoticeTone.warning,
            message: copy(notice),
            actionLabel: notice == 'terminal.attention'
                ? copy('settings.title')
                : null,
            onAction: notice == 'terminal.attention'
                ? controller.openAccessSettings
                : null,
            onDismiss: controller.clearTerminalCommandMessage,
            dismissLabel: copy('common.dismiss'),
          ),
        );
      }
    }

    return items;
  }

  _AttentionNoticeItem? _buildApprovalAttentionItem(
    AppCopy copy,
    TimeFormat timeFormat,
  ) {
    final controller = widget.controller;
    final count = controller.pendingApprovalCount;
    final unavailable =
        count == null && controller.approvalAttentionError != null;
    if (unavailable) {
      return _AttentionNoticeItem(
        key: const Key('approval-attention-slot'),
        tone: InlineNoticeTone.warning,
        message: copy('approval.attention.strip.unavailable'),
        actionLabel: copy('common.retry'),
        onAction: () => unawaited(controller.refreshPendingApprovals()),
      );
    }
    final netApprovals =
        controller.pendingApprovals ?? const <ApprovalRecord>[];
    final nativeList = controller.nativeApprovals;
    final selectedCapture = controller.section == WorkbenchSection.captures
        ? controller.selectedCapture
        : null;
    // On Sessions, skip only network questions that the selected session's own
    // `capture-approval-banner` actually renders (`shell-2` beginner review).
    // Native tool approvals have no session-header banner, so keep them visible
    // through `nativePendingCount`.
    bool shownInSelectedSessionBanner(ApprovalRecord item) {
      if (selectedCapture == null || item.state != 'pending') return false;
      final runId = selectedCapture.captureRunId;
      return item.subjectRefs.contains(selectedCapture.id) ||
          item.subjectRefs.contains(selectedCapture.key) ||
          (runId != null && item.subjectRefs.contains(runId));
    }

    final visibleNet = selectedCapture == null
        ? netApprovals
        : netApprovals
              .where((item) => !shownInSelectedSessionBanner(item))
              .toList(growable: false);
    final visibleNative = nativeList;
    final visibleNativeCount =
        controller.nativePendingCount ?? visibleNative.length;
    final totalVisible = visibleNet.length + visibleNativeCount;
    if (totalVisible <= 0) return null;

    DateTime? earliestExpiry;
    for (final item in visibleNet) {
      if (earliestExpiry == null || item.expiresAt.isBefore(earliestExpiry)) {
        earliestExpiry = item.expiresAt;
      }
    }
    for (final item in visibleNative) {
      if (earliestExpiry == null || item.expiresAt.isBefore(earliestExpiry)) {
        earliestExpiry = item.expiresAt;
      }
    }
    final timeText = earliestExpiry != null
        ? timeFormat.time(earliestExpiry)
        : timeFormat.time(DateTime.now());

    final String message;
    if (totalVisible == 1 && visibleNet.length == 1) {
      final item = visibleNet.first;
      final host =
          item.target?.host ?? item.subjectLabels.firstOrNull ?? item.id;
      message = copy.format('approval.attention.strip.connection', {
        'host': host,
        'time': timeText,
      });
    } else if (totalVisible == 1 && visibleNative.length == 1) {
      final item = visibleNative.first;
      final tool =
          item.intents.firstOrNull?.toolName ??
          item.intents.firstOrNull?.action ??
          item.operationId;
      message = copy.format('approval.attention.strip.tool', {
        'tool': tool,
        'time': timeText,
      });
    } else {
      message = copy.format('approval.attention.strip.several', {
        'count': totalVisible,
        'time': timeText,
      });
    }
    return _AttentionNoticeItem(
      key: const Key('approval-attention-slot'),
      tone: InlineNoticeTone.warning,
      message: message,
      actionLabel: copy('approval.attention.review'),
      onAction: () {
        controller.selectNetworkPanel(NetworkViewPanel.approvals);
        controller.selectSection(WorkbenchSection.network);
      },
    );
  }

  Widget _body(
    BuildContext context,
    AppCopy copy,
    List<_AttentionNoticeItem> attentionItems,
  ) {
    final extraCount = attentionItems.length > 1
        ? attentionItems.length - 1
        : 0;
    final expanded = _attentionExpanded && extraCount > 0;
    final slotColumn = attentionItems.isEmpty
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildNoticeWidget(
                attentionItems.first,
                trailing: extraCount > 0
                    ? TextButton(
                        key: const Key('attention-slot-toggle-more'),
                        onPressed: () => setState(
                          () => _attentionExpanded = !_attentionExpanded,
                        ),
                        child: Text(
                          expanded
                              ? copy('status.attention.less')
                              : copy.format('status.attention.more', {
                                  'count': extraCount,
                                }),
                        ),
                      )
                    : null,
              ),
              if (expanded)
                for (final item in attentionItems.skip(1))
                  _buildNoticeWidget(item),
            ],
          );
    return Column(
      children: [
        if (slotColumn != null)
          KeyedSubtree(
            key: const Key('workbench-attention-slot'),
            child: expanded
                ? ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.min(
                        320,
                        MediaQuery.sizeOf(context).height * 0.42,
                      ),
                    ),
                    child: SingleChildScrollView(child: slotColumn),
                  )
                : slotColumn,
          ),
        Expanded(child: _content(copy)),
      ],
    );
  }

  Widget _buildNoticeWidget(_AttentionNoticeItem item, {Widget? trailing}) =>
      InlineNotice(
        key: item.key,
        tone: item.tone,
        message: item.message,
        actionLabel: item.actionLabel,
        onAction: item.onAction,
        secondaryActionLabel: item.secondaryActionLabel,
        onSecondaryAction: item.onSecondaryAction,
        trailing: trailing,
        technicalDetails: item.technicalDetails,
        technicalDetailsLabel: item.technicalDetailsLabel,
        onDismiss: item.onDismiss,
        dismissLabel: item.dismissLabel ?? 'Close',
      );

  Widget _content(AppCopy copy) {
    final controller = widget.controller;
    if (controller.loading && controller.data == null) {
      return _LoadingView(copy: copy);
    }
    if (controller.data == null) {
      return _StartupFailure(
        message: copy('startup.unavailable'),
        technicalDetail: controller.errorDiagnostic ?? controller.errorMessage,
        technicalDetailsLabel: copy('common.technical_details'),
        retryLabel: copy('common.retry'),
        onRetry: () => unawaited(controller.refresh(selectDefaults: true)),
      );
    }
    return switch (controller.section) {
      WorkbenchSection.usage => UsageDashboardView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.captures => CapturesView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.environments => EnvironmentsView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.routes => EndpointsView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.providerAccounts => ProviderAccountsView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.network => NetworkView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.codeLibrary => CodeLibraryView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.networkExits => NetworkExitsView(
        controller: controller,
        copy: copy,
      ),
      WorkbenchSection.settings => SettingsView(
        controller: controller,
        copy: copy,
      ),
    };
  }
}

final class _AttentionNoticeItem {
  const _AttentionNoticeItem({
    required this.tone,
    required this.message,
    this.key,
    this.actionLabel,
    this.onAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.technicalDetails,
    this.technicalDetailsLabel,
    this.onDismiss,
    this.dismissLabel,
  });

  final Key? key;
  final InlineNoticeTone tone;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final String? technicalDetails;
  final String? technicalDetailsLabel;
  final VoidCallback? onDismiss;
  final String? dismissLabel;
}

final class _RefreshIntent extends Intent {
  const _RefreshIntent();
}

final class _SearchIntent extends Intent {
  const _SearchIntent();
}

final class _SectionIntent extends Intent {
  const _SectionIntent(this.section);

  final WorkbenchSection section;
}

final class _ViberMark extends StatelessWidget {
  const _ViberMark();

  @override
  Widget build(BuildContext context) {
    return const ViberMateMark(size: 22, framed: true);
  }
}

enum _NavMode { sidebar, captionedRail, iconRail }

/// Below this window width the labelled sidebar folds to a captioned rail.
const double _sidebarLabelBreakpoint = 1200;

/// Below this window width the captioned rail folds to an icon rail with drawer.
const double _captionedRailBreakpoint = 600;

const double _sidebarWidth = 216;
const double _captionedRailWidth = 72;
const double _iconRailWidth = 52;

final class _WorkArea extends StatelessWidget {
  const _WorkArea({required this.framed, required this.child});

  final bool framed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    if (!framed) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.panel,
          border: Border(left: BorderSide(color: colors.dividerSoft)),
        ),
        child: child,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        0,
        ViberSpacing.md,
        ViberSpacing.md,
        ViberSpacing.md,
      ),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.panel,
          border: Border.all(color: colors.dividerSoft),
          borderRadius: const BorderRadius.all(Radius.circular(12)),
        ),
        child: child,
      ),
    );
  }
}

typedef _NavEntry = ({
  WorkbenchSection section,
  IconData icon,
  String labelKey,
  String railLabelKey,
  String key,
  String shortcutKey,
});

const _watchEntries = <_NavEntry>[
  (
    section: WorkbenchSection.captures,
    icon: Icons.adjust,
    labelKey: 'nav.captures',
    railLabelKey: 'nav.rail.captures',
    key: 'captures',
    shortcutKey: '1',
  ),
  (
    section: WorkbenchSection.network,
    icon: Icons.security_outlined,
    labelKey: 'nav.network',
    railLabelKey: 'nav.rail.network',
    key: 'network',
    shortcutKey: '2',
  ),
];

const _usageEntry = (
  section: WorkbenchSection.usage,
  icon: Icons.bar_chart_outlined,
  labelKey: 'nav.usage',
  railLabelKey: 'nav.rail.usage',
  key: 'usage',
  shortcutKey: '3',
);

const _controlEntries = <_NavEntry>[
  (
    section: WorkbenchSection.environments,
    icon: Icons.tune,
    labelKey: 'nav.environments',
    railLabelKey: 'nav.rail.environments',
    key: 'environments',
    shortcutKey: '4',
  ),
  (
    section: WorkbenchSection.providerAccounts,
    icon: Icons.key_outlined,
    labelKey: 'nav.provider_accounts',
    railLabelKey: 'nav.rail.provider_accounts',
    key: 'provider-accounts',
    shortcutKey: '5',
  ),
  (
    section: WorkbenchSection.codeLibrary,
    icon: Icons.data_object_rounded,
    labelKey: 'nav.code_library',
    railLabelKey: 'nav.rail.code_library',
    key: 'code-library',
    shortcutKey: '6',
  ),
  (
    section: WorkbenchSection.networkExits,
    icon: Icons.public,
    labelKey: 'nav.network_exits',
    railLabelKey: 'nav.rail.network_exits',
    key: 'network-exits',
    shortcutKey: '7',
  ),
];

/// The one navigation surface: every destination is visible and labelled, in
/// the order a request meets them. It sits on the frame, not on a panel.
final class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.controller,
    required this.copy,
    required this.mode,
    required this.appleShortcuts,
    required this.attentionItems,
    required this.onOpenSearch,
    this.onOpenDrawer,
    this.onAfterNavigate,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final _NavMode mode;
  final bool appleShortcuts;
  final List<_AttentionNoticeItem> attentionItems;
  final VoidCallback onOpenSearch;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onAfterNavigate;

  bool get _labelled => mode == _NavMode.sidebar;

  double get _width => switch (mode) {
    _NavMode.sidebar => _sidebarWidth,
    _NavMode.captionedRail => _captionedRailWidth,
    _NavMode.iconRail => _iconRailWidth,
  };

  String _brandLocation(bool preview) {
    if (preview) return copy('status.location.sample_data');
    return controller.remoteHostDisplay ?? copy('status.location.this_mac');
  }

  String? _approvalSemanticValue() {
    final count = controller.pendingApprovalCount;
    final unavailable =
        count == null && controller.approvalAttentionError != null;
    if (unavailable) return copy('approval.attention.nav_unavailable');
    if (count != null && count > 0) {
      return copy.format('approval.attention.pill', {'count': count});
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final preview = controller.previewMode && !_productScreenshot;
    final runningCount = controller.runningCaptures.length;
    String? unsaved(WorkbenchSection section, String label) =>
        controller.sectionsWithDrafts.contains(section)
        ? copy.format('nav.unsaved', {'page': label})
        : null;
    void navigate(WorkbenchSection section) {
      controller.selectSection(section);
      onAfterNavigate?.call();
    }

    Widget item(
      _NavEntry entry, {
      Widget? trailing,
      String? semanticValue,
      String? railBadgeText,
    }) => _NavItem(
      key: Key('workbench-tab-${entry.key}'),
      icon: entry.icon,
      label: copy(entry.labelKey),
      railLabel: copy(entry.railLabelKey),
      unsavedLabel: unsaved(entry.section, copy(entry.labelKey)),
      shortcut: _shortcutHint(appleShortcuts, entry.shortcutKey),
      mode: mode,
      semanticValue: semanticValue,
      railBadgeText: railBadgeText,
      // Services are managed from Accounts, so Accounts stays selected.
      selected:
          controller.section == entry.section ||
          (entry.section == WorkbenchSection.providerAccounts &&
              controller.section == WorkbenchSection.routes),
      trailing: trailing,
      onPressed: () => navigate(entry.section),
    );

    final searchShortcut = _shortcutHint(appleShortcuts, 'K');

    return SizedBox(
      width: _width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mode == _NavMode.iconRail && onOpenDrawer != null)
            Padding(
              padding: const EdgeInsets.only(top: ViberSpacing.sm),
              child: Center(
                child: Semantics(
                  label: copy('nav.menu'),
                  button: true,
                  child: Tooltip(
                    message: copy('nav.menu'),
                    excludeFromSemantics: true,
                    positionDelegate: _navTooltipRightPosition,
                    child: IconButton(
                      key: const Key('workbench-nav-menu-button'),
                      onPressed: onOpenDrawer,
                      icon: const Icon(Icons.menu, size: 18),
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ),
            ),
          SizedBox(
            height: mode == _NavMode.iconRail ? 40 : 48,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: _labelled ? ViberSpacing.xl : 0,
              ),
              child: Row(
                mainAxisAlignment: _labelled
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  const _ViberMark(),
                  if (_labelled) ...[
                    const SizedBox(width: ViberSpacing.md),
                    Text(
                      copy('app.name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(width: ViberSpacing.sm),
                    Expanded(
                      child: Text(
                        _brandLocation(preview),
                        key: const Key('workbench-brand-location'),
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.textFaint,
                          fontSize: ViberType.utility,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (controller.data != null)
            _GlobalSearchTrigger(
              mode: mode,
              label: copy('evidence_search.open'),
              shortcut: searchShortcut,
              onPressed: onOpenSearch,
            ),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _NavGroupLabel(
                    label: copy('nav.group.watch'),
                    mode: mode,
                    first: true,
                  ),
                  item(
                    _watchEntries[0],
                    semanticValue: controller.data == null
                        ? null
                        : copy.format('status.running', {
                            'count': runningCount,
                          }),
                    railBadgeText: controller.data != null && runningCount > 0
                        ? '$runningCount'
                        : null,
                    trailing: controller.data == null || !_labelled
                        ? null
                        : Text(
                            copy.format('status.running', {
                              'count': runningCount,
                            }),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.textFaint),
                          ),
                  ),
                  item(
                    _watchEntries[1],
                    semanticValue: _approvalSemanticValue(),
                    trailing: _ApprovalAttention(
                      controller: controller,
                      copy: copy,
                      compact: !_labelled,
                    ),
                  ),
                  if (controller.serverManagement)
                    KeyedSubtree(
                      key: const Key('usage-dashboard-nav'),
                      child: item(_usageEntry),
                    ),
                  _NavGroupLabel(label: copy('nav.group.control'), mode: mode),
                  for (final entry in _controlEntries) item(entry),
                ],
              ),
            ),
          ),
          if (controller.webPrincipal case final principal?)
            Padding(
              padding: const EdgeInsets.only(bottom: ViberSpacing.xs),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: WebAccountButton(
                    principal: principal,
                    copy: copy,
                    compact: !_labelled,
                    onChangePassword: controller.changeWebPassword,
                    onSignOut: controller.onSignOut,
                  ),
                ),
              ),
            ),
          _NavItem(
            key: const Key('workbench-settings-nav'),
            icon: Icons.settings_outlined,
            label: copy('nav.settings'),
            railLabel: copy('nav.rail.settings'),
            unsavedLabel: unsaved(
              WorkbenchSection.settings,
              copy('nav.settings'),
            ),
            shortcut: _shortcutHint(appleShortcuts, ','),
            mode: mode,
            selected: controller.section == WorkbenchSection.settings,
            onPressed: () => navigate(WorkbenchSection.settings),
          ),
          _RuntimeStatusRow(
            controller: controller,
            copy: copy,
            mode: mode,
            appleShortcuts: appleShortcuts,
            attentionItems: attentionItems,
            onOpenSettings: () => navigate(WorkbenchSection.settings),
          ),
          const SizedBox(height: ViberSpacing.sm),
        ],
      ),
    );
  }
}

final class _GlobalSearchTrigger extends StatefulWidget {
  const _GlobalSearchTrigger({
    required this.mode,
    required this.label,
    required this.shortcut,
    required this.onPressed,
  });

  final _NavMode mode;
  final String label;
  final String shortcut;
  final VoidCallback onPressed;

  @override
  State<_GlobalSearchTrigger> createState() => _GlobalSearchTriggerState();
}

final class _GlobalSearchTriggerState extends State<_GlobalSearchTrigger> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final tooltipText = '${widget.label}  ${widget.shortcut}';
    if (widget.mode != _NavMode.sidebar) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: ViberSpacing.sm,
          vertical: ViberSpacing.xs,
        ),
        child: Center(
          child: Tooltip(
            message: tooltipText,
            excludeFromSemantics: true,
            positionDelegate: _navTooltipRightPosition,
            child: Semantics(
              label: tooltipText,
              button: true,
              excludeSemantics: true,
              child: Material(
                color: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: ViberMetrics.surfaceRadius,
                  side: _focused
                      ? BorderSide(color: colors.focus, width: 1.5)
                      : BorderSide.none,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('workbench-global-search'),
                  onTap: widget.onPressed,
                  focusColor: Colors.transparent,
                  onFocusChange: (focused) =>
                      setState(() => _focused = focused),
                  child: SizedBox(
                    width: 34,
                    height: 30,
                    child: Icon(
                      Icons.search,
                      size: 16,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ViberSpacing.md,
        0,
        ViberSpacing.md,
        ViberSpacing.sm,
      ),
      child: Tooltip(
        message: tooltipText,
        excludeFromSemantics: true,
        positionDelegate: _navTooltipRightPosition,
        child: Semantics(
          label: tooltipText,
          button: true,
          excludeSemantics: true,
          child: Material(
            color: colors.panel,
            shape: RoundedRectangleBorder(
              borderRadius: ViberMetrics.controlRadius,
              side: BorderSide(
                color: _focused ? colors.focus : colors.divider,
                width: _focused ? 1.5 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('workbench-global-search'),
              onTap: widget.onPressed,
              focusColor: Colors.transparent,
              onFocusChange: (focused) => setState(() => _focused = focused),
              child: SizedBox(
                height: ViberMetrics.controlHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: Row(
                    children: [
                      Icon(Icons.search, size: 14, color: colors.textFaint),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.textMuted),
                        ),
                      ),
                      Text(
                        widget.shortcut,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.textFaint,
                          fontSize: ViberType.micro,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _NavGroupLabel extends StatelessWidget {
  const _NavGroupLabel({
    required this.label,
    required this.mode,
    this.first = false,
  });

  final String label;
  final _NavMode mode;
  final bool first;

  @override
  Widget build(BuildContext context) {
    if (mode == _NavMode.iconRail) {
      return first
          ? const SizedBox(height: ViberSpacing.xs)
          : Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ViberSpacing.lg,
                vertical: ViberSpacing.md,
              ),
              child: Divider(height: 1, color: context.viberColors.dividerSoft),
            );
    }
    if (mode == _NavMode.captionedRail) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          ViberSpacing.xs,
          first ? ViberSpacing.sm : ViberSpacing.lg,
          ViberSpacing.xs,
          ViberSpacing.xs,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontSize: 10,
            color: context.viberColors.textFaint,
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        ViberSpacing.xl + ViberSpacing.xxs,
        first ? ViberSpacing.sm : ViberSpacing.xl + ViberSpacing.xs,
        ViberSpacing.xl,
        ViberSpacing.sm,
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.viberColors.textFaint),
      ),
    );
  }
}

final class _NavItem extends StatefulWidget {
  const _NavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.railLabel,
    required this.mode,
    required this.selected,
    required this.onPressed,
    this.shortcut,
    this.trailing,
    this.unsavedLabel,
    this.semanticValue,
    this.railBadgeText,
  });

  final IconData icon;
  final String label;
  final String railLabel;

  /// '{page}: unsaved changes' while the page holds a draft, which shows as
  /// a small dot: no number, so it can't be read as the approvals count.
  final String? unsavedLabel;
  final String? shortcut;
  final _NavMode mode;
  final bool selected;
  final VoidCallback onPressed;
  final Widget? trailing;
  final String? semanticValue;
  final String? railBadgeText;

  @override
  State<_NavItem> createState() => _NavItemState();
}

final class _NavItemState extends State<_NavItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final labelled = widget.mode == _NavMode.sidebar;
    final captioned = widget.mode == _NavMode.captionedRail;
    final baseName = widget.unsavedLabel ?? widget.label;
    final semanticLabel = widget.semanticValue == null
        ? baseName
        : '$baseName, ${widget.semanticValue}';
    final tooltipText = widget.shortcut == null
        ? semanticLabel
        : '$semanticLabel  ${widget.shortcut}';
    final foreground = widget.selected ? colors.text : colors.textMuted;
    final iconWidget = Icon(widget.icon, size: 17, color: foreground);
    final unsavedDot = widget.unsavedLabel == null
        ? null
        : Container(
            key: const Key('nav-unsaved-dot'),
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: colors.warning,
              shape: BoxShape.circle,
            ),
          );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: labelled ? ViberSpacing.md : ViberSpacing.xs + 2,
        vertical: 1,
      ),
      child: Tooltip(
        message: tooltipText,
        excludeFromSemantics: true,
        positionDelegate: _navTooltipRightPosition,
        triggerMode:
            labelled &&
                widget.shortcut == null &&
                widget.unsavedLabel == null &&
                widget.semanticValue == null
            ? TooltipTriggerMode.manual
            : null,
        child: Semantics(
          label: semanticLabel,
          selected: widget.selected,
          button: true,
          excludeSemantics: true,
          child: Material(
            color: widget.selected ? colors.selection : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: ViberMetrics.surfaceRadius,
              side: _focused
                  ? BorderSide(color: colors.focus, width: 1.5)
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onPressed,
              canRequestFocus: true,
              focusColor: Colors.transparent,
              onFocusChange: (focused) => setState(() => _focused = focused),
              child: labelled
                  ? SizedBox(
                      height: ViberMetrics.optionRowHeight,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ViberSpacing.md + ViberSpacing.xxs,
                        ),
                        child: Row(
                          children: [
                            iconWidget,
                            const SizedBox(width: ViberSpacing.md + 2),
                            Expanded(
                              child: Text(
                                widget.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: widget.selected
                                          ? colors.text
                                          : colors.text.withValues(alpha: 0.86),
                                      fontWeight: widget.selected
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                              ),
                            ),
                            if (unsavedDot case final dot?) ...[
                              const SizedBox(width: ViberSpacing.sm),
                              dot,
                            ],
                            if (widget.trailing case final trailing?) ...[
                              const SizedBox(width: ViberSpacing.sm),
                              trailing,
                            ],
                          ],
                        ),
                      ),
                    )
                  : captioned
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 5,
                        horizontal: 2,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 34,
                            height: 22,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.center,
                              children: [
                                iconWidget,
                                if (unsavedDot case final dot?)
                                  Positioned(top: 1, left: 2, child: dot),
                                if (widget.trailing case final trailing?)
                                  Positioned(
                                    top: -4,
                                    right: -4,
                                    child: trailing,
                                  )
                                else if (widget.railBadgeText case final text?)
                                  Positioned(
                                    top: -2,
                                    right: -2,
                                    child: Text(
                                      text,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            fontSize: 10,
                                            color: colors.textFaint,
                                            height: 1,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.railLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  fontSize: ViberType.utility,
                                  color: widget.selected
                                      ? colors.text
                                      : colors.textMuted,
                                  fontWeight: widget.selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  height: 1.1,
                                ),
                          ),
                        ],
                      ),
                    )
                  : SizedBox(
                      height: ViberMetrics.optionRowHeight,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          iconWidget,
                          if (unsavedDot case final dot?)
                            Positioned(top: 5, left: 6, child: dot),
                          if (widget.trailing case final trailing?)
                            Positioned(top: 1, right: 1, child: trailing),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pending decisions ride on the Approvals row, where they are answered.
final class _ApprovalAttention extends StatelessWidget {
  const _ApprovalAttention({
    required this.controller,
    required this.copy,
    required this.compact,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final count = controller.pendingApprovalCount;
    final nativePending = controller.nativeApprovalAttention;
    final partialNative =
        nativePending && !controller.nativeApprovalScanComplete;
    final unavailable =
        count == null && controller.approvalAttentionError != null;
    if (!unavailable && !nativePending && (count == null || count == 0)) {
      return const SizedBox.shrink();
    }
    final badgeColor = unavailable ? colors.danger : colors.warning;
    if (!compact) {
      final pillText = unavailable
          ? '!'
          : partialNative
          ? '•'
          : copy.format('approval.attention.pill', {
              'count': count == 50 ? '50+' : '${count ?? 0}',
            });
      return Container(
        key: const Key('approval-attention'),
        constraints: const BoxConstraints(minWidth: 20, minHeight: 18),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: badgeColor.withValues(alpha: 0.14),
          borderRadius: ViberMetrics.pillRadius,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            pillText,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: badgeColor,
              fontSize: ViberType.utility,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ),
      );
    }

    // Rail badge (`shell-2`): solid fill >= 16px, 11px w600 figure, 2px ring
    // in rail colour; light white-on-#92400E, dark #1A1205-on-#E2B25A.
    final figure = unavailable
        ? '!'
        : partialNative
        ? '•'
        : count == 50
        ? '50+'
        : '${count ?? 0}';
    final onFill = unavailable
        ? Colors.white
        : dark
        ? const Color(0xFF1A1205)
        : Colors.white;
    return Container(
      key: const Key('approval-attention'),
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: badgeColor,
        borderRadius: ViberMetrics.pillRadius,
        border: Border.all(color: colors.canvas, width: 2),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          figure,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: onFill,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            height: 1.0,
          ),
        ),
      ),
    );
  }
}

/// Runtime health and the manual refresh, at the foot of the sidebar.
final class _RuntimeStatusRow extends StatelessWidget {
  const _RuntimeStatusRow({
    required this.controller,
    required this.copy,
    required this.mode,
    required this.appleShortcuts,
    required this.attentionItems,
    required this.onOpenSettings,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final _NavMode mode;
  final bool appleShortcuts;
  final List<_AttentionNoticeItem> attentionItems;
  final VoidCallback onOpenSettings;

  bool get _labelled => mode == _NavMode.sidebar;

  String _versionNumber() {
    final build = controller.appProductBuild.trim();
    if (build.isEmpty) return '';
    return build.startsWith('v') || build.startsWith('V')
        ? build.substring(1)
        : build;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final status = controller.runtimeStatus;
    final preview = controller.previewMode && !_productScreenshot;
    final recordingDegraded =
        status?.recordingFailure != null ||
        status?.recording?.incomplete == true ||
        status?.recording?.lowSpacePause == true ||
        status?.recordingMaintenanceFailure != null;
    final stale = controller.connectionStale;
    final healthy =
        !stale &&
        status?.healthy == true &&
        status?.storageFailure == null &&
        !recordingDegraded;
    final version = _versionNumber();
    final stateWords = stale
        ? copy('status.footer.reconnecting')
        : healthy
        ? (version.isEmpty
              ? copy('status.footer.running_plain')
              : copy.format('status.footer.running', {'version': version}))
        : copy('status.footer.needs_attention');
    final dotColor = stale
        ? colors.warning
        : healthy
        ? colors.verified
        : status?.storageFailure != null || status?.healthy == false
        ? colors.danger
        : colors.warning;
    final timeFormat = TimeFormat(copy);
    final updatedTime = controller.lastSyncedAt != null
        ? timeFormat.time(controller.lastSyncedAt!)
        : null;
    final refreshShortcut = _shortcutHint(appleShortcuts, 'R');
    final refreshTooltip = updatedTime != null
        ? copy.format('status.refresh.updated', {
            'shortcut': refreshShortcut,
            'time': updatedTime,
          })
        : '${copy('status.refresh')}  $refreshShortcut';
    final showCheck =
        !controller.manualRefreshInFlight &&
        controller.manualRefreshRecentlySucceeded;
    final refreshIcon = controller.manualRefreshInFlight
        ? const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          )
        : showCheck
        ? Icon(Icons.check, size: 16, color: colors.verified)
        : !_labelled && stale
        ? Icon(Icons.sync_problem, size: 16, color: colors.warning)
        : const Icon(Icons.refresh, size: 16);
    final refreshLabel = !_labelled && stale ? stateWords : refreshTooltip;
    final refresh = Semantics(
      label: refreshLabel,
      button: true,
      child: Tooltip(
        message: refreshLabel,
        excludeFromSemantics: true,
        positionDelegate: _navTooltipRightPosition,
        child: IconButton(
          key: const Key('workbench-manual-refresh'),
          onPressed: controller.manualRefreshInFlight
              ? null
              : () => unawaited(controller.refresh(manual: true)),
          icon: refreshIcon,
          constraints: const BoxConstraints.tightFor(
            width: ViberMetrics.controlHeight,
            height: ViberMetrics.controlHeight,
          ),
          padding: EdgeInsets.zero,
        ),
      ),
    );

    final locationLine = preview
        ? copy('status.location.sample_data')
        : controller.remoteHostDisplay != null
        ? copy.format('status.popover.connected_to', {
            'host': controller.remoteHostDisplay!,
          })
        : copy('status.popover.running_local');

    final primaryProblem = attentionItems
        .where((item) => item.key != const Key('approval-attention-slot'))
        .firstOrNull;

    Widget statusMenuTrigger({required Widget child}) => MenuAnchor(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(colors.panel),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        side: WidgetStatePropertyAll(BorderSide(color: colors.divider)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: ViberMetrics.surfaceRadius),
        ),
      ),
      menuChildren: [
        Padding(
          key: const Key('runtime-status-popover'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  locationLine,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (updatedTime != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    copy.format('status.popover.updated', {
                      'time': updatedTime,
                    }),
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
                  ),
                ],
                if (primaryProblem != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    primaryProblem.message,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: primaryProblem.tone == InlineNoticeTone.error
                          ? colors.danger
                          : colors.warning,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (primaryProblem?.actionLabel != null &&
            primaryProblem?.onAction != null)
          MenuItemButton(
            onPressed: primaryProblem!.onAction,
            child: Text(primaryProblem.actionLabel!),
          ),
        MenuItemButton(
          key: const Key('runtime-status-open-settings'),
          onPressed: onOpenSettings,
          child: Text(copy('status.popover.open_settings')),
        ),
      ],
      builder: (context, menuController, _) => InkWell(
        key: const Key('workbench-footer-status'),
        borderRadius: ViberMetrics.controlRadius,
        onTap: () {
          if (menuController.isOpen) {
            menuController.close();
          } else {
            menuController.open();
          }
        },
        child: child,
      ),
    );

    if (!_labelled) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          refresh,
          Tooltip(
            message: stateWords,
            excludeFromSemantics: true,
            positionDelegate: _navTooltipRightPosition,
            child: Semantics(
              label: stateWords,
              button: true,
              excludeSemantics: true,
              child: statusMenuTrigger(
                child: Padding(
                  padding: const EdgeInsets.all(ViberSpacing.sm),
                  child: Icon(Icons.circle, size: 7, color: dotColor),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(
        left: ViberSpacing.lg,
        right: ViberSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: statusMenuTrigger(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ViberSpacing.sm,
                  vertical: ViberSpacing.xs,
                ),
                child: Row(
                  children: [
                    Icon(Icons.circle, size: 7, color: dotColor),
                    const SizedBox(width: ViberSpacing.md),
                    Expanded(
                      child: Text(
                        stateWords,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: healthy ? colors.textFaint : dotColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          refresh,
        ],
      ),
    );
  }
}

String _runtimeStateLabel(AppCopy copy, String value) {
  final key = 'status.state.$value';
  final localized = copy.maybe(key);
  if (localized != null) return localized;
  return value.replaceAll('_', ' ');
}

final class _LoadingView extends StatelessWidget {
  const _LoadingView({required this.copy});

  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CompactProgressIndicator(),
          const SizedBox(height: 12),
          Text(
            copy('common.loading'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

final class _StartupFailure extends StatelessWidget {
  const _StartupFailure({
    required this.message,
    required this.technicalDetail,
    required this.technicalDetailsLabel,
    required this.retryLabel,
    required this.onRetry,
  });

  final String message;
  final String? technicalDetail;
  final String technicalDetailsLabel;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 28,
                color: context.viberColors.danger,
              ),
              const SizedBox(height: 9),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (technicalDetail case final detail?) ...[
                const SizedBox(height: 6),
                CompactDisclosure(
                  toggleKey: const Key('startup-technical-details'),
                  alignment: Alignment.center,
                  label: technicalDetailsLabel,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SelectableText(
                      detail,
                      style: monoStyle.copyWith(
                        color: context.viberColors.textMuted,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onRetry, child: Text(retryLabel)),
            ],
          ),
        ),
      ),
    );
  }
}
