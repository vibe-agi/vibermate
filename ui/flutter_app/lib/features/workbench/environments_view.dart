import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/control_api.dart';
import '../../core/api/account_facts_models.dart';
import '../../core/api/control_models.dart';
import '../../core/api/provider_origin.dart';
import '../../core/design/viber_theme.dart';
import 'deletion_dialog.dart';
import 'control_failure_notice.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'environment_editing.dart';
import 'environment_dry_run_dialog.dart';
import 'claude_openai_preset.dart';
import 'egress_profile_editor.dart';
import 'capture_scope_editor.dart';
import 'launch_environment_editor.dart';
import 'message_transform_editor.dart';
import 'provider_account_facts.dart';
import 'route_account_scope_editor.dart';
import 'launch_command.dart';
import 'routing_set_name.dart';
import 'workbench_controller.dart';

final class EnvironmentsView extends StatefulWidget {
  const EnvironmentsView({
    required this.controller,
    required this.copy,
    super.key,
  });

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<EnvironmentsView> createState() => _EnvironmentsViewState();
}

final class _EnvironmentsViewState extends State<EnvironmentsView> {
  bool _masterVisible = true;
  double _masterWidth = ViberMetrics.masterPaneWidth;

  WorkbenchController get controller => widget.controller;
  AppCopy get copy => widget.copy;

  @override
  Widget build(BuildContext context) {
    final environments =
        controller.data?.environments ?? const <EnvironmentRecord>[];
    return Column(
      children: [
        PageHeading(
          title: copy('environment.title'),
          help: copy('environment.subtitle'),
          copy: copy,
          trailing: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const Key('environment-quick-setup'),
                onPressed: controller.environmentMutating
                    ? null
                    : () => _openQuickSetup(context),
                icon: const Icon(Icons.auto_fix_high_outlined, size: 14),
                label: Text(copy('preset.quick_setup')),
              ),
              FilledButton.icon(
                key: const Key('environment-create'),
                onPressed: controller.environmentMutating
                    ? null
                    : () => _openNewEditor(context),
                icon: const Icon(Icons.add, size: 14),
                label: Text(copy('environment.create')),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        if (controller.environmentError case final error?)
          ControlFailureNotice(
            message: error,
            copy: copy,
            diagnostic: controller.environmentErrorDiagnostic,
          ),
        if (controller.environmentNotice case final notice?)
          InlineNotice(
            message: copy('notice.$notice'),
            onDismiss: controller.clearEnvironmentNotice,
            dismissLabel: copy('common.dismiss'),
          ),
        if (controller.inventoryNotice case final notice?)
          if (copy.maybe('notice.inventory.$notice') case final text?)
            InlineNotice(
              message: text,
              onDismiss: controller.clearInventoryNotice,
              dismissLabel: copy('common.dismiss'),
            ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 680;
              final directory = _EnvironmentDirectory(
                environments: environments,
                selectedId: controller.selectedEnvironmentId,
                onSelected: controller.selectEnvironment,
                horizontal: compact,
                copy: copy,
              );
              final detail = _EnvironmentDetail(
                controller: controller,
                environment: controller.displayedEnvironment,
                historicalRevision: controller.selectedEnvironmentRevision,
                loadingHistorical: controller.environmentRevisionLoading,
                endpoints: controller.data?.endpoints ?? const [],
                accounts: controller.data?.accounts ?? const [],
                copy: copy,
                onShowCurrent: controller.showCurrentEnvironment,
                onEdit: (environment) => _openEditor(context, environment),
                onQuickSetup: () => _openQuickSetup(context),
                masterVisible: _masterVisible,
                onToggleMaster: compact
                    ? null
                    : () => setState(() => _masterVisible = !_masterVisible),
              );
              if (compact) {
                return Column(
                  children: [
                    SizedBox(
                      height:
                          36 +
                          80 * MediaQuery.textScalerOf(context).scale(13) / 13,
                      child: directory,
                    ),
                    const Divider(height: 1),
                    Expanded(child: detail),
                  ],
                );
              }
              final maxWidth = math.min(
                ViberMetrics.masterPaneMaxWidth,
                constraints.maxWidth * 0.4,
              );
              final masterWidth = _masterWidth
                  .clamp(ViberMetrics.masterPaneMinWidth, maxWidth)
                  .toDouble();
              return Row(
                children: [
                  if (_masterVisible) ...[
                    SizedBox(
                      key: const Key('environment-master-pane'),
                      width: masterWidth,
                      child: directory,
                    ),
                    WorkbenchPaneDivider(
                      key: const Key('environment-master-divider'),
                      label: copy('common.resize_directory'),
                      onDrag: (delta) => setState(() {
                        _masterWidth = (_masterWidth + delta)
                            .clamp(ViberMetrics.masterPaneMinWidth, maxWidth)
                            .toDouble();
                      }),
                    ),
                  ],
                  Expanded(child: detail),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  void _openEditor(BuildContext context, EnvironmentRecord environment) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => _EnvironmentEditorDialog(
            controller: controller,
            environment: environment,
            copy: copy,
          ),
        ),
      ),
    );
  }

  void _openNewEditor(BuildContext context) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) =>
              _NewEnvironmentDialog(controller: controller, copy: copy),
        ),
      ),
    );
  }

  void _openQuickSetup(BuildContext context) {
    unawaited(
      showClaudeOpenAIPresetSheet(context, controller: controller, copy: copy),
    );
  }
}

final class _EnvironmentDirectory extends StatelessWidget {
  const _EnvironmentDirectory({
    required this.environments,
    required this.selectedId,
    required this.onSelected,
    required this.horizontal,
    required this.copy,
  });

  final List<EnvironmentRecord> environments;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final bool horizontal;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.viberColors.panel,
      child: ListView.builder(
        scrollDirection: horizontal ? Axis.horizontal : Axis.vertical,
        padding: EdgeInsets.symmetric(
          vertical: horizontal ? 9 : 6,
          horizontal: horizontal ? 8 : 0,
        ),
        itemCount: environments.length,
        itemBuilder: (context, index) {
          final environment = environments[index];
          final selected = environment.id == selectedId;
          final routes = environment.routes.length;
          final name = environmentDisplayName(environment, copy);
          return Semantics(
            selected: selected,
            button: true,
            label:
                '$name, ${environment.state}, '
                '${copy.format('environment.routes', {'count': '$routes'})}',
            child: Material(
              color: selected
                  ? context.viberColors.selection
                  : Colors.transparent,
              child: InkWell(
                key: Key('environment-row-${environment.id}'),
                onTap: () => onSelected(environment.id),
                child: Container(
                  width: horizontal ? 188 : null,
                  constraints: horizontal
                      ? null
                      : BoxConstraints(
                          minHeight:
                              16 +
                              39 *
                                  MediaQuery.textScalerOf(context).scale(13) /
                                  13,
                        ),
                  margin: horizontal
                      ? const EdgeInsets.only(right: 7)
                      : EdgeInsets.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: selected
                            ? context.viberColors.route
                            : Colors.transparent,
                        width: 2,
                      ),
                      bottom: BorderSide(
                        color: context.viberColors.dividerSoft,
                      ),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: horizontal
                        ? MainAxisSize.max
                        : MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          if (environment.state != 'active') ...[
                            const SizedBox(width: 6),
                            InlineStatus(
                              key: Key(
                                'environment-disabled-${environment.id}',
                              ),
                              label: copy('environment.disabled_marker'),
                              color: context.viberColors.textMuted,
                            ),
                          ],
                          if (environment.systemOwned)
                            Tooltip(
                              message: copy('environment.system_managed'),
                              child: Semantics(
                                label: copy('environment.system_managed'),
                                child: Icon(
                                  Icons.lock_outline_rounded,
                                  key: Key(
                                    'environment-system-marker-${environment.id}',
                                  ),
                                  size: 12,
                                  color: context.viberColors.textFaint,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${copy.format('common.revision', {'revision': environment.revision})} · ${copy.format('environment.routes', {'count': '$routes'})}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

final class _EnvironmentDetail extends StatelessWidget {
  const _EnvironmentDetail({
    required this.controller,
    required this.environment,
    required this.historicalRevision,
    required this.loadingHistorical,
    required this.endpoints,
    required this.accounts,
    required this.copy,
    required this.onShowCurrent,
    required this.onEdit,
    required this.onQuickSetup,
    required this.masterVisible,
    required this.onToggleMaster,
  });

  final WorkbenchController controller;
  final EnvironmentRecord? environment;
  final int? historicalRevision;
  final bool loadingHistorical;
  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final VoidCallback onShowCurrent;
  final ValueChanged<EnvironmentRecord> onEdit;
  final VoidCallback onQuickSetup;
  final bool masterVisible;
  final VoidCallback? onToggleMaster;

  @override
  Widget build(BuildContext context) {
    final value = environment;
    if (value == null) {
      return CenteredMessage(
        icon: loadingHistorical ? Icons.history : Icons.tune,
        title: copy(
          loadingHistorical
              ? 'environment.history.loading'
              : 'environment.select',
        ),
        action: loadingHistorical
            ? null
            : OutlinedButton.icon(
                key: const Key('environment-empty-quick-setup'),
                onPressed: controller.environmentMutating ? null : onQuickSetup,
                icon: const Icon(Icons.auto_fix_high_outlined, size: 14),
                label: Text(copy('preset.claude_openai.title')),
              ),
      );
    }
    final historical = historicalRevision != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 11, 16, 10),
          color: context.viberColors.panel,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final identityContent = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        environmentDisplayName(value, copy),
                        key: const Key('environment-title'),
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      if (historical)
                        StatusPill(
                          label: copy('environment.history.frozen'),
                          color: context.viberColors.route,
                        ),
                      if (value.systemOwned)
                        StatusPill(
                          label: copy('common.system'),
                          color: context.viberColors.textMuted,
                        ),
                      // An enabled set is the normal case and needs no
                      // pill; only a disabled one is marked.
                      if (value.state != 'active')
                        InlineStatus(
                          key: const Key('environment-disabled'),
                          label: copy('environment.disabled_marker'),
                          color: context.viberColors.textMuted,
                        ),
                    ],
                  ),
                  // On a narrow pane the line moves into the scrolling body,
                  // so the header never outgrows the screen.
                  if (isBuiltInRoutingSet(value) &&
                      constraints.maxWidth >= _builtInDescriptionInHeader) ...[
                    const SizedBox(height: 3),
                    _BuiltInDescription(copy: copy),
                  ],
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        copy.format('common.revision', {
                          'revision': value.revision,
                        }),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(width: 6),
                      Tooltip(
                        message: '${value.id} · ${value.digest}',
                        child: Icon(
                          Icons.info_outline,
                          size: 13,
                          color: context.viberColors.textFaint,
                          semanticLabel: copy('common.technical_details'),
                        ),
                      ),
                    ],
                  ),
                  // Recording is set for the whole routing set, not per path.
                  Text(
                    key: const Key('environment-recording-mode'),
                    '${copy('environment.recording.mode')}: ${copy('environment.recording.${value.contentRecording.mode}')}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                ],
              );
              final identity = Row(
                children: [
                  if (onToggleMaster case final toggle?) ...[
                    IconButton(
                      key: const Key('environment-directory-toggle'),
                      onPressed: toggle,
                      tooltip: copy(
                        masterVisible
                            ? 'common.hide_directory'
                            : 'common.show_directory',
                      ),
                      icon: Icon(Icons.view_sidebar_outlined, size: 15),
                    ),
                    const SizedBox(width: 5),
                  ],
                  Expanded(child: identityContent),
                ],
              );
              final actions = Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    copy.format('environment.routes', {
                      'count': value.routes.length,
                    }),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (historical)
                    OutlinedButton.icon(
                      key: const Key('environment-history-current'),
                      onPressed: onShowCurrent,
                      icon: const Icon(Icons.update, size: 13),
                      label: Text(copy('environment.history.current')),
                    ),
                  if (value.clientEndpoints.isNotEmpty &&
                      !controller.previewMode)
                    PopupMenuButton<bool>(
                      key: const Key('environment-dry-run-open'),
                      tooltip: copy('environment.dry_run.menu'),
                      enabled: !controller.environmentMutating,
                      onSelected: (_) => unawaited(
                        showDialog<void>(
                          context: context,
                          builder: (_) => EnvironmentDryRunDialog(
                            controller: controller,
                            environment: value,
                            copy: copy,
                          ),
                        ),
                      ),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: true,
                          child: Text(copy('environment.dry_run.menu')),
                        ),
                      ],
                      icon: const Icon(Icons.more_horiz, size: 18),
                    ),
                  if (!historical && !value.systemOwned)
                    OutlinedButton.icon(
                      key: const Key('environment-edit'),
                      onPressed: controller.environmentMutating
                          ? null
                          : () => onEdit(value),
                      icon: const Icon(Icons.edit_outlined, size: 13),
                      label: Text(copy('common.edit')),
                    ),
                  // Last in the cluster, and never on a built-in set: every
                  // agent started without --env runs on one.
                  if (!value.systemOwned)
                    IconButton(
                      key: const Key('environment-delete'),
                      onPressed: controller.inventoryMutating
                          ? null
                          : () => _confirmDeleteEnvironment(
                              context,
                              controller,
                              copy,
                              value,
                            ),
                      tooltip: copy('deletion.environment.confirm'),
                      icon: const Icon(Icons.delete_outline, size: 15),
                      style: quietDeleteIconButtonStyle(context),
                      constraints: const BoxConstraints.tightFor(
                        width: ViberMetrics.controlHeight,
                        height: ViberMetrics.controlHeight,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                ],
              );
              if (constraints.maxWidth < 580) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [identity, const SizedBox(height: 8), actions],
                );
              }
              return Row(
                children: [
                  Expanded(child: identity),
                  const SizedBox(width: 12),
                  actions,
                ],
              );
            },
          ),
        ),
        if (historical)
          Semantics(
            container: true,
            label: copy.format('environment.history.semantics', {
              'revision': value.revision,
            }),
            child: Container(
              key: const Key('environment-history-banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              color: context.viberColors.route.withValues(alpha: 0.07),
              child: Row(
                children: [
                  Icon(
                    Icons.history,
                    size: 14,
                    color: context.viberColors.route,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      copy.format('environment.history.detail', {
                        'revision': value.revision,
                      }),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final description =
                  isBuiltInRoutingSet(value) &&
                  constraints.maxWidth < _builtInDescriptionInHeader;
              // Above the paths: how to start an agent on this set, and the
              // sessions already running on it.
              final lead = <Widget>[
                if (description)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _BuiltInDescription(copy: copy),
                  ),
                if (!historical && value.state == 'active')
                  _StartWithRoutingSet(
                    controller: controller,
                    environment: value,
                    copy: copy,
                  ),
                if (!historical)
                  _LiveSessions(
                    controller: controller,
                    environment: value,
                    copy: copy,
                  ),
              ];
              if (value.clientEndpoints.isEmpty) {
                return ListView(
                  key: const Key('environment-detail-scroll'),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
                  children: [
                    ...lead,
                    Text(
                      copy(
                        value.systemOwned
                            ? 'environment.connection_only'
                            : 'environment.no_client_flows',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.viberColors.textMuted,
                      ),
                    ),
                  ],
                );
              }
              return ListView.builder(
                key: const Key('environment-detail-scroll'),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
                itemCount: lead.length + value.clientEndpoints.length,
                itemBuilder: (context, position) {
                  if (position < lead.length) return lead[position];
                  return _ClientEndpointPlan(
                    controller: controller,
                    environment: value,
                    clientEndpoint:
                        value.clientEndpoints[position - lead.length],
                    endpoints: endpoints,
                    accounts: accounts,
                    copy: copy,
                    activationEnabled:
                        !historical &&
                        !value.systemOwned &&
                        !controller.environmentMutating,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Below this width the header leaves the built-in set's description to the
/// scrolling body.
const _builtInDescriptionInHeader = 580.0;

/// When the built-in routing set is used, under its name.
final class _BuiltInDescription extends StatelessWidget {
  const _BuiltInDescription({required this.copy});

  final AppCopy copy;

  @override
  Widget build(BuildContext context) => Text(
    copy('environment.builtin.description'),
    key: const Key('environment-builtin-description'),
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.viberColors.text),
  );
}

/// Under an enabled set's header: the commands that start Claude Code or
/// Codex on it. The set's id is inside the command, so there is nothing to
/// look up; the built-in set's commands carry no --env.
final class _StartWithRoutingSet extends StatelessWidget {
  const _StartWithRoutingSet({
    required this.controller,
    required this.environment,
    required this.copy,
  });

  final WorkbenchController controller;
  final EnvironmentRecord environment;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('environment-launch'),
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.fromLTRB(11, 9, 10, 10),
    decoration: BoxDecoration(
      border: Border.all(color: context.viberColors.dividerSoft),
      borderRadius: ViberMetrics.surfaceRadius,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          copy('environment.launch.title'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        LaunchCommandCard(
          controller: controller,
          copy: copy,
          routingSetId: environment.id,
          keyPrefix: 'environment-launch',
          requirement: false,
          // Routing has no Terminal card of its own: until the command is
          // set up, the card leads there.
          onSetUpCommand: controller.openAccessSettings,
        ),
      ],
    ),
  );
}

/// The sessions running on this routing set right now, so an edit's reach is
/// visible before it is made. Each keeps the revision it started with.
final class _LiveSessions extends StatelessWidget {
  const _LiveSessions({
    required this.controller,
    required this.environment,
    required this.copy,
  });

  final WorkbenchController controller;
  final EnvironmentRecord environment;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final muted = theme.bodySmall?.copyWith(color: colors.textMuted);
    final sessions = [
      for (final capture in controller.runningCaptures)
        if (capture.environment?.id == environment.id) capture,
    ];
    return Padding(
      key: const Key('environment-live-sessions'),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            copy.format('environment.live.title', {
              'count': '${sessions.length}',
            }),
            style: theme.titleSmall,
          ),
          const SizedBox(height: 4),
          if (sessions.isEmpty)
            Text(
              copy(
                environment.state == 'active'
                    ? 'environment.live.none'
                    : 'environment.live.disabled',
              ),
              style: muted,
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final capture in sessions)
                  ActionChip(
                    key: Key('environment-live-${capture.key}'),
                    avatar: Icon(Icons.circle, size: 8, color: colors.verified),
                    label: Text(
                      [
                        capture.displayName,
                        if ((capture.managedRun?.workspaceLabel ?? '')
                            .isNotEmpty)
                          capture.managedRun!.workspaceLabel!,
                        if (capture.environment!.revision !=
                            environment.revision)
                          copy.format('environment.live.started_on', {
                            'revision': '${capture.environment!.revision}',
                          }),
                      ].join(' · '),
                    ),
                    onPressed: () {
                      controller.selectSection(WorkbenchSection.captures);
                      unawaited(controller.selectCapture(capture.key));
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Environment deletion is offered from the detail header rather than the
/// directory: the directory is where a user scans, and a destructive action
/// next to a row they are only passing over is an accident waiting to happen.
void _confirmDeleteEnvironment(
  BuildContext context,
  WorkbenchController controller,
  AppCopy copy,
  EnvironmentRecord environment,
) {
  // The runtime refuses while sessions run on the set; the page already
  // counts them, so the dialog says so before the attempt.
  final running = controller.runningCaptures
      .where((capture) => capture.environment?.id == environment.id)
      .length;
  unawaited(
    showDialog<DeletionOutcome>(
      context: context,
      builder: (_) => DeletionConfirmation(
        copy: copy,
        title: copy('deletion.environment.title'),
        subject: environmentDisplayName(environment, copy),
        consequence: copy('deletion.environment.consequence'),
        confirmLabel: copy('deletion.environment.confirm'),
        blocker: switch (running) {
          0 => null,
          1 => copy('deletion.environment.running_one'),
          _ => copy.format('deletion.environment.running_many', {
            'count': running,
          }),
        },
        onConfirm: () async {
          final result = await controller.deleteEnvironment(environment.id);
          if (result == null) {
            throw controller.inventoryFailure;
          }
          return result;
        },
      ),
    ),
  );
}

final class _ClientEndpointPlan extends StatelessWidget {
  const _ClientEndpointPlan({
    this.controller,
    this.environment,
    required this.clientEndpoint,
    required this.endpoints,
    required this.accounts,
    required this.copy,
    this.activationEnabled = false,
  });

  final WorkbenchController? controller;
  final EnvironmentRecord? environment;
  final EnvironmentClientEndpoint clientEndpoint;
  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final bool activationEnabled;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('environment-client-plan-${clientEndpoint.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border.all(color: context.viberColors.divider),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.input, size: 15, color: context.viberColors.route),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        clientEndpoint.clientOrigin.toString(),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        clientEndpoint.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle,
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: Text(
                    copy('environment.client_target'),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          for (final plan in clientEndpoint.protocolPlans)
            _ProtocolPlanRows(
              clientOrigin: clientEndpoint.clientOrigin,
              controller: controller,
              environment: environment,
              plan: plan,
              endpoints: endpoints,
              accounts: accounts,
              copy: copy,
              activationEnabled: activationEnabled,
            ),
        ],
      ),
    );
  }
}

final class _ProtocolPlanRows extends StatelessWidget {
  const _ProtocolPlanRows({
    this.controller,
    this.environment,
    required this.plan,
    required this.clientOrigin,
    required this.endpoints,
    required this.accounts,
    required this.copy,
    this.activationEnabled = false,
  });

  final WorkbenchController? controller;
  final EnvironmentRecord? environment;
  final EnvironmentProtocolPlan plan;
  final Uri clientOrigin;
  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final bool activationEnabled;

  @override
  Widget build(BuildContext context) {
    final upstream = plan.destination.upstream;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 560) return const SizedBox.shrink();
            final full = _fullPathTable(context, constraints.maxWidth);
            Widget label(String key, int flex) => Expanded(
              flex: flex,
              child: Text(
                copy(key),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            );
            return Container(
              width: double.infinity,
              color: context.viberColors.panelRaised.withValues(alpha: 0.45),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                children: [
                  label('environment.path.agent', full ? 2 : 3),
                  if (full) ...[
                    const SizedBox(width: 10),
                    label('environment.path.scripts', 2),
                  ],
                  const SizedBox(width: 24),
                  label('environment.path.send_to', 4),
                  const SizedBox(width: 10),
                  label('environment.path.account', full ? 5 : 4),
                  if (full) ...[
                    const SizedBox(width: 10),
                    label('environment.path.exit', 2),
                  ],
                ],
              ),
            );
          },
        ),
        if (upstream == null)
          _OriginalDestinationRow(
            clientProtocol: plan.clientProtocol,
            plan: plan,
            copy: copy,
          )
        else
          for (final route in upstream.routes)
            _RouteAuthorityRow(
              clientOrigin: clientOrigin,
              plan: plan,
              controller: controller,
              environment: environment,
              route: route,
              clientProtocol: plan.clientProtocol,
              isDefault: route.id == upstream.defaultRouteId,
              endpoint: endpoints
                  .where((endpoint) => endpoint.id == route.endpointId)
                  .firstOrNull,
              accounts: accounts,
              copy: copy,
              activationEnabled: activationEnabled,
            ),
      ],
    );
  }
}

final class _OriginalDestinationRow extends StatelessWidget {
  const _OriginalDestinationRow({
    required this.clientProtocol,
    required this.plan,
    required this.copy,
  });

  final String clientProtocol;
  final EnvironmentProtocolPlan plan;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(10),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final full = _fullPathTable(context, constraints.maxWidth);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: full ? 2 : 3,
              child: Text(
                _localizedCopy(copy, 'routes.protocol', clientProtocol),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (full) ...[
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: _PathScripts(plan: plan, copy: copy),
              ),
            ],
            const SizedBox(width: 24),
            Expanded(
              flex: 4,
              child: Text(
                copy('environment.destination.original'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: full ? 5 : 4,
              child: Text(
                copy('environment.destination.original.detail'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (full) ...[
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: _PathExit(plan: plan, copy: copy),
              ),
            ],
          ],
        );
      },
    ),
  );
}

/// Whether a path has room to read as five columns, left to right: agent,
/// audit and scripts, where it is sent, the account, and the network exit.
/// Larger text needs proportionally more room.
bool _fullPathTable(BuildContext context, double width) =>
    width >= MediaQuery.textScalerOf(context).scale(14) / 14 * 860;

/// Scripts and exit side by side under a path when the window is too narrow
/// for their own columns.
final class _PathFooter extends StatelessWidget {
  const _PathFooter({
    required this.scripts,
    required this.exit,
    required this.copy,
  });

  final Widget scripts;
  final Widget exit;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final label = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: context.viberColors.textMuted);
    Widget part(String key, Widget child) => SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(copy(key), style: label),
          child,
        ],
      ),
    );
    return Wrap(
      spacing: 24,
      runSpacing: 6,
      children: [
        part('environment.path.scripts', scripts),
        part('environment.path.exit', exit),
      ],
    );
  }
}

/// The message scripts that run on a path, in the order they run.
final class _PathScripts extends StatelessWidget {
  const _PathScripts({required this.plan, required this.copy});

  final EnvironmentProtocolPlan plan;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted);
    if (plan.transforms.isEmpty) {
      return Text(copy('environment.path.no_scripts'), style: muted);
    }
    return Column(
      key: Key('environment-path-scripts-${plan.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final transform in plan.transforms)
          Text(
            transform.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

/// Where a path's traffic leaves: an account's own exit wins over the
/// path's, which wins over the default exit.
final class _PathExit extends StatelessWidget {
  const _PathExit({required this.plan, required this.copy, this.account});

  final EnvironmentProtocolPlan plan;
  final AppCopy copy;
  final ProviderAccount? account;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final muted = theme.bodySmall?.copyWith(
      color: context.viberColors.textMuted,
    );
    String name(EgressProfileRevision profile) =>
        profile.id == EgressProfileRevision.direct.id
        ? copy('environment.egress.proxy.direct')
        : profile.displayName;
    final (String title, String detail) = switch ((
      account?.egressProfile,
      plan.egressProfile,
    )) {
      (final EgressProfileRevision pinned, _) => (
        name(pinned),
        copy('environment.path.exit_account'),
      ),
      (_, final EgressProfileRevision profile) => (
        name(profile),
        copy.format('settings.egress.revision', {'revision': profile.revision}),
      ),
      _ => (
        copy('environment.path.default_exit'),
        copy('environment.path.exit_inherit'),
      ),
    };
    return Column(
      key: Key('environment-path-exit-${plan.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.bodyMedium,
        ),
        Text(
          detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: muted,
        ),
      ],
    );
  }
}

final class _RouteAuthorityRow extends StatelessWidget {
  const _RouteAuthorityRow({
    this.controller,
    this.environment,
    required this.plan,
    required this.route,
    required this.clientProtocol,
    required this.clientOrigin,
    required this.isDefault,
    required this.endpoint,
    required this.accounts,
    required this.copy,
    this.activationEnabled = false,
  });

  final WorkbenchController? controller;
  final EnvironmentRecord? environment;
  final EnvironmentProtocolPlan plan;
  final EnvironmentRoute route;
  final String clientProtocol;
  final Uri clientOrigin;
  final bool isDefault;
  final UpstreamEndpoint? endpoint;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final bool activationEnabled;

  @override
  Widget build(BuildContext context) {
    final candidates =
        accounts
            .where(
              (account) =>
                  account.isLinkedTo(route.endpointId) &&
                  route.accountPolicy.accounts.any(
                    (selected) => selected.id == account.id,
                  ) &&
                  account.credentialOrigin == route.endpointOrigin.toString(),
            )
            .toList(growable: false)
          ..sort(
            (left, right) => left.displayName.compareTo(right.displayName),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560;
        final full = _fullPathTable(context, constraints.maxWidth);
        final client = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _localizedCopy(copy, 'routes.protocol', clientProtocol),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              copy('environment.destination.upstream'),
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
        final upstream = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Tooltip(
                    message: route.id,
                    child: Text(
                      endpoint?.displayName ?? route.endpointId,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                InlineStatus(
                  label: isDefault
                      ? copy('environment.route.default')
                      : copy('environment.route.fallback'),
                  color: isDefault
                      ? context.viberColors.route
                      : context.viberColors.textMuted,
                ),
              ],
            ),
            Text(
              '${_localizedCopy(copy, 'routes.protocol', route.backendProtocol)} · ${route.endpointOrigin}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: monoStyle,
            ),
            Text(
              route.backendProtocol == clientProtocol
                  ? copy('environment.path.same_protocol')
                  : copy.format('environment.path.translated', {
                      'protocol': _localizedCopy(
                        copy,
                        'routes.protocol',
                        route.backendProtocol,
                      ),
                    }),
              key: Key('environment-path-translation-${route.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.viberColors.textMuted,
              ),
            ),
          ],
        );
        final fixedAccount = route.accountPolicy.mode == 'fixed'
            ? accounts
                  .where(
                    (account) =>
                        account.id == route.accountPolicy.fixedAccountId,
                  )
                  .firstOrNull
            : null;
        final exit = _PathExit(plan: plan, copy: copy, account: fixedAccount);
        final scripts = _PathScripts(plan: plan, copy: copy);
        final accountList = _RouteAccountActivationGroup(
          key: ValueKey(route.id),
          controller: controller,
          environment: environment,
          route: route,
          endpoint: endpoint,
          accounts: candidates,
          copy: copy,
          enabled: activationEnabled,
          allowOriginal:
              route.backendProtocol == clientProtocol &&
              route.endpointOrigin == clientOrigin,
        );
        return Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: context.viberColors.dividerSoft),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compact) ...[
                client,
                const SizedBox(height: 5),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.arrow_forward,
                      size: 14,
                      color: context.viberColors.route,
                    ),
                    const SizedBox(width: 7),
                    Expanded(child: upstream),
                  ],
                ),
                const SizedBox(height: 6),
                accountList,
                const SizedBox(height: 6),
                _PathFooter(scripts: scripts, exit: exit, copy: copy),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: full ? 2 : 3, child: client),
                    if (full) ...[
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: scripts),
                    ],
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Icon(
                        Icons.arrow_forward,
                        size: 14,
                        color: context.viberColors.route,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(flex: 4, child: upstream),
                    const SizedBox(width: 10),
                    Expanded(flex: full ? 5 : 4, child: accountList),
                    if (full) ...[
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: exit),
                    ],
                  ],
                ),
              if (!compact && !full)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: _PathFooter(scripts: scripts, exit: exit, copy: copy),
                ),
            ],
          ),
        );
      },
    );
  }
}

final class _RouteAccountActivationGroup extends StatefulWidget {
  const _RouteAccountActivationGroup({
    super.key,
    required this.controller,
    required this.environment,
    required this.route,
    required this.endpoint,
    required this.accounts,
    required this.copy,
    required this.enabled,
    required this.allowOriginal,
  });

  final WorkbenchController? controller;
  final EnvironmentRecord? environment;
  final EnvironmentRoute route;
  final UpstreamEndpoint? endpoint;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final bool enabled;
  final bool allowOriginal;

  @override
  State<_RouteAccountActivationGroup> createState() =>
      _RouteAccountActivationGroupState();
}

final class _RouteAccountActivationGroupState
    extends State<_RouteAccountActivationGroup> {
  String _quotaSignature = '';
  List<String> _accountOrder = const [];
  bool _refreshing = false;
  int _refreshGeneration = 0;

  String _refreshScope(_RouteAccountActivationGroup value) => value.accounts
      .map(
        (account) =>
            '${account.id}:${account.credentialEpoch}:${account.settingsRevision}:'
            '${account.credentialOrigin}:${account.usable}',
      )
      .join('|');

  @override
  void didUpdateWidget(covariant _RouteAccountActivationGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        _refreshScope(oldWidget) != _refreshScope(widget)) {
      _refreshGeneration++;
      _refreshing = false;
      _quotaSignature = '';
    }
  }

  bool _supportsQuota(ProviderAccount account) =>
      account.usable &&
      isChatGPTCodexOrigin(Uri.parse(account.credentialOrigin));

  List<ProviderAccount> _orderedAccounts() {
    final controller = widget.controller;
    final eligible = widget.accounts
        .where(_supportsQuota)
        .toList(growable: false);
    final signature = eligible
        .map((a) => '${a.id}:${a.credentialEpoch}:${a.settingsRevision}')
        .join('|');
    if (controller != null && signature != _quotaSignature) {
      _quotaSignature = signature;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(controller.ensureProviderAccountQuotas(eligible));
        }
      });
    }
    final accounts = [...widget.accounts];
    final previous = {
      for (final (index, id) in _accountOrder.indexed) id: index,
    };
    final original = {
      for (final (index, account) in accounts.indexed) account.id: index,
    };
    int stable(ProviderAccount a, ProviderAccount b) =>
        (previous[a.id] ?? previous.length + original[a.id]!).compareTo(
          previous[b.id] ?? previous.length + original[b.id]!,
        );
    if (controller == null ||
        _refreshing ||
        eligible.any(
          (a) =>
              !controller.providerAccountQuotaSettled(a) ||
              controller.providerAccountQuotaLoading(a),
        )) {
      accounts.sort(stable);
    } else {
      final windows = <String, AccountQuotaWindow>{};
      for (final account in eligible) {
        final facts = controller.providerAccountQuota(account);
        if (facts?.state != 'known' ||
            controller.providerAccountQuotaFailed(account)) {
          continue;
        }
        final window = accountQuotaWindows(facts).firstOrNull;
        if (window != null &&
            window.windowSeconds > 0 &&
            window.resetAt.isAfter(DateTime.now())) {
          windows[account.id] = window;
        }
      }
      // Compare the same main window (normally 7 days), never a 5-hour quota
      // against a 7-day quota. Missing/expired observations sort after known ones.
      final period = windows.values.fold(
        0,
        (longest, window) => math.max(longest, window.windowSeconds),
      );
      DateTime? reset(ProviderAccount account) =>
          windows[account.id]?.windowSeconds == period
          ? windows[account.id]?.resetAt
          : null;
      accounts.sort((a, b) {
        final left = reset(a), right = reset(b);
        final compared = left == null
            ? (right == null ? 0 : 1)
            : right == null
            ? -1
            : left.compareTo(right);
        return compared == 0 ? stable(a, b) : compared;
      });
    }
    _accountOrder = accounts.map((a) => a.id).toList(growable: false);
    return accounts;
  }

  Future<void> _refreshQuota() async {
    if (_refreshing || widget.controller == null) return;
    final generation = _refreshGeneration;
    setState(() => _refreshing = true);
    try {
      await widget.controller!.ensureProviderAccountQuotas(
        widget.accounts.where(_supportsQuota),
        refresh: true,
      );
    } finally {
      if (mounted && generation == _refreshGeneration) {
        setState(() => _refreshing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final environment = widget.environment;
    final route = widget.route;
    final endpoint = widget.endpoint;
    final copy = widget.copy;
    final enabled = widget.enabled;
    final manual = route.accountPolicy.mode != 'javascript';
    final accounts = manual ? _orderedAccounts() : widget.accounts;
    final service = endpoint?.displayName ?? route.endpointId;
    return Container(
      key: Key('environment-account-group-${route.id}'),
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised.withValues(alpha: 0.35),
        border: Border.all(color: context.viberColors.dividerSoft),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: copy('environment.account.reset_order'),
                  child: Text(
                    copy.format('environment.account.group', {
                      'service': service,
                    }),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ),
              if (controller != null)
                IconButton(
                  key: Key('environment-account-manage-${route.id}'),
                  tooltip: copy('environment.account.manage_links'),
                  onPressed: () {
                    controller.selectEndpoint(route.endpointId);
                    controller.selectSection(WorkbenchSection.routes);
                  },
                  icon: const Icon(Icons.link_outlined, size: 17),
                ),
              if (controller != null && accounts.any(_supportsQuota))
                IconButton(
                  key: Key('environment-account-refresh-${route.id}'),
                  tooltip: copy('environment.account.refresh'),
                  onPressed: _refreshing ? null : _refreshQuota,
                  icon: _refreshing
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        )
                      : const Icon(Icons.refresh, size: 17),
                ),
            ],
          ),
          if (manual && widget.allowOriginal) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.person_outline, size: 18),
              title: Text(copy('environment.account.original')),
              trailing: _AccountActivationControl(
                controlKey: Key('environment-account-original-${route.id}'),
                name: copy('environment.account.original'),
                active: route.accountPolicy.mode == 'original',
                enabled: enabled && controller != null && environment != null,
                copy: copy,
                onActivate: () => unawaited(
                  controller!.activateEnvironmentAccount(
                    environment!,
                    route.id,
                    '',
                  ),
                ),
              ),
            ),
            if (route.accountPolicy.mode == 'original')
              Text(
                copy('environment.account.original_active'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
          if (!manual && route.accountPolicy.selector != null) ...[
            Row(
              children: [
                Icon(
                  Icons.data_object,
                  size: 14,
                  color: context.viberColors.route,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${route.accountPolicy.selector!.displayName} · r${route.accountPolicy.selector!.revision}',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              copy('environment.account.script_active'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ] else if (accounts.isEmpty && route.accountPolicy.mode != 'original')
            Text(
              copy('environment.account.no_linked'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final account in accounts) ...[
              _RouteAccountActivationRow(
                key: ValueKey(account.id),
                account: account,
                active: account.id == route.accountPolicy.fixedAccountId,
                enabled:
                    enabled &&
                    account.usable &&
                    controller != null &&
                    environment != null,
                copy: copy,
                quota: _supportsQuota(account) && controller != null
                    ? ProviderAccountQuotaMini(
                        facts: controller.providerAccountQuota(account),
                        loading: controller.providerAccountQuotaLoading(
                          account,
                        ),
                        failed: controller.providerAccountQuotaFailed(account),
                        copy: copy,
                      )
                    : null,
                onActivate: () => unawaited(
                  controller!.activateEnvironmentAccount(
                    environment!,
                    route.id,
                    account.id,
                  ),
                ),
              ),
              if (account != accounts.last) const SizedBox(height: 5),
            ],
          if (manual) ...[
            const SizedBox(height: 6),
            Text(
              copy('environment.account.activation_scope'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

final class _RouteAccountActivationRow extends StatelessWidget {
  const _RouteAccountActivationRow({
    super.key,
    required this.account,
    required this.active,
    required this.enabled,
    required this.copy,
    required this.onActivate,
    this.quota,
  });

  final ProviderAccount account;
  final bool active;
  final bool enabled;
  final AppCopy copy;
  final VoidCallback onActivate;
  final Widget? quota;

  @override
  Widget build(BuildContext context) {
    final identity = account.note.isNotEmpty
        ? account.note
        : account.codexOAuth?.email ?? account.tokenInfo?.email;
    return Container(
      key: Key('environment-account-option-${account.id}'),
      padding: const EdgeInsets.fromLTRB(7, 6, 6, 6),
      decoration: BoxDecoration(
        color: active
            ? context.viberColors.verified.withValues(alpha: 0.07)
            : context.viberColors.canvas,
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Row(
        children: [
          Icon(
            Icons.key_outlined,
            size: 14,
            color: account.usable
                ? context.viberColors.verified
                : context.viberColors.textFaint,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (identity != null && identity.isNotEmpty)
                  Text(
                    identity,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ?quota,
              ],
            ),
          ),
          const SizedBox(width: 6),
          _AccountActivationControl(
            controlKey: Key('environment-account-activate-${account.id}'),
            name: account.displayName,
            active: active,
            enabled: enabled,
            copy: copy,
            onActivate: onActivate,
          ),
        ],
      ),
    );
  }
}

final class _AccountActivationControl extends StatefulWidget {
  const _AccountActivationControl({
    required this.controlKey,
    required this.name,
    required this.active,
    required this.enabled,
    required this.copy,
    required this.onActivate,
  });

  final Key controlKey;
  final String name;
  final bool active;
  final bool enabled;
  final AppCopy copy;
  final VoidCallback onActivate;

  @override
  State<_AccountActivationControl> createState() =>
      _AccountActivationControlState();
}

final class _AccountActivationControlState
    extends State<_AccountActivationControl> {
  final _focusNode = FocusNode();
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_focusChanged);
  }

  void _focusChanged() => setState(() {});

  @override
  void dispose() {
    _focusNode.removeListener(_focusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final intent =
        widget.enabled && !widget.active && (_hovered || _focusNode.hasFocus);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: MergeSemantics(
        child: Semantics(
          selected: widget.active,
          child: IconButton.outlined(
            key: widget.controlKey,
            focusNode: _focusNode,
            tooltip: widget.copy.format(
              widget.active
                  ? 'environment.account.active_named'
                  : 'environment.account.activate_named',
              {'name': widget.name},
            ),
            onPressed: widget.enabled && !widget.active
                ? widget.onActivate
                : null,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: const EdgeInsets.all(6),
            style: IconButton.styleFrom(
              foregroundColor: intent ? colors.verified : colors.textMuted,
              backgroundColor: intent
                  ? colors.verified.withValues(alpha: .12)
                  : colors.panel,
              disabledForegroundColor: widget.active
                  ? colors.verified
                  : colors.textFaint,
              disabledBackgroundColor: widget.active
                  ? colors.verified.withValues(alpha: .14)
                  : colors.panel,
              side: BorderSide(
                color: _focusNode.hasFocus
                    ? colors.focus
                    : widget.active || intent
                    ? colors.verified.withValues(alpha: .6)
                    : colors.divider,
              ),
              shape: const RoundedRectangleBorder(
                borderRadius: ViberMetrics.controlRadius,
              ),
            ).copyWith(animationDuration: duration),
            icon: AnimatedSwitcher(
              duration: duration,
              transitionBuilder: (child, animation) =>
                  ScaleTransition(scale: animation, child: child),
              child: Icon(
                widget.active || intent
                    ? Icons.check_rounded
                    : Icons.play_arrow_rounded,
                key: ValueKey((widget.active, intent)),
                size: 18,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _EnvironmentEditorPageFrame extends StatelessWidget {
  const _EnvironmentEditorPageFrame({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    required this.backLabel,
    required this.onBack,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final String backLabel;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            unawaited(Navigator.of(context).maybePop()),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: context.viberColors.canvas,
          body: SafeArea(
            child: Column(
              children: [
                SizedBox(
                  height: 52,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ViberSpacing.md,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: backLabel,
                          onPressed: onBack,
                          icon: const Icon(Icons.arrow_back, size: 18),
                        ),
                        const SizedBox(width: ViberSpacing.xs),
                        Expanded(
                          child: DefaultTextStyle(
                            style: Theme.of(context).textTheme.titleLarge!,
                            child: title,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1080),
                      child: Padding(
                        padding: const EdgeInsets.all(ViberSpacing.xl),
                        child: content,
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: ViberDialogInsets.actions,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      spacing: ViberSpacing.sm,
                      runSpacing: ViberSpacing.xs,
                      alignment: WrapAlignment.end,
                      children: actions,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _NewEnvironmentDialog extends StatefulWidget {
  const _NewEnvironmentDialog({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_NewEnvironmentDialog> createState() => _NewEnvironmentDialogState();
}

final class _NewEnvironmentDialogState extends State<_NewEnvironmentDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _id = TextEditingController();
  late final TextEditingController _retention;
  List<EnvironmentClientEndpoint> _clientEndpoints = const [];
  String _recordingMode = 'full';
  String _toolMode = 'observe';
  bool _clientToolAccessEnabled = false;
  EnvironmentLaunchPolicy _launchEnvironment =
      const EnvironmentLaunchPolicy.empty();
  EnvironmentCaptureScope? _captureScope;
  String? _draftEnvironmentId;
  bool _idEdited = false;
  bool _submitted = false;
  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    _retention = TextEditingController(text: '30');
  }

  @override
  void dispose() {
    _name.dispose();
    _id.dispose();
    _retention.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final media = MediaQuery.sizeOf(context);
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final impact = widget.controller.reviewedEnvironmentImpact;
        final draft = widget.controller.reviewedEnvironmentDraft;
        final reviewed =
            impact != null &&
            draft != null &&
            impact.environmentId == (_draftEnvironmentId ?? _id.text);
        return _EnvironmentEditorPageFrame(
          key: const Key('environment-create-page'),
          backLabel: copy('common.back'),
          onBack: widget.controller.environmentMutating ? null : _close,
          title: Text(copy('environment.create.title')),
          content: SizedBox(
            key: const Key('environment-create-frame'),
            width: double.infinity,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: media.height),
              child: reviewed
                  ? SingleChildScrollView(
                      key: const Key('environment-create-impact'),
                      child: _EnvironmentImpactReview(
                        impact: impact,
                        draft: draft,
                        endpoints:
                            widget.controller.data?.endpoints ?? const [],
                        accounts: widget.controller.data?.accounts ?? const [],
                        copy: copy,
                      ),
                    )
                  : Form(
                      key: _formKey,
                      child: SingleChildScrollView(
                        key: const Key('environment-create-form'),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              copy('environment.create.scope'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 9),
                            _EditorSectionLabel(
                              label: copy('environment.edit.identity'),
                            ),
                            const SizedBox(height: 6),
                            ResponsiveFormGrid(
                              children: [
                                CompactLabeledControl(
                                  label: copy('environment.field.name'),
                                  child: TextFormField(
                                    key: const Key('environment-create-name'),
                                    controller: _name,
                                    autofocus: true,
                                    maxLength: 256,
                                    textAlignVertical: TextAlignVertical.center,
                                    decoration: const InputDecoration(
                                      counterText: '',
                                    ),
                                    onChanged: (value) {
                                      if (!_idEdited) {
                                        _id.text = _environmentSlug(value);
                                      }
                                    },
                                    validator: (value) =>
                                        value == null ||
                                            value.isEmpty ||
                                            value.trim() != value
                                        ? copy('environment.validation.name')
                                        : null,
                                  ),
                                ),
                                CompactLabeledControl(
                                  label: copy('environment.field.id'),
                                  detail: copy('environment.field.id.detail'),
                                  child: TextFormField(
                                    key: const Key('environment-create-id'),
                                    controller: _id,
                                    enabled: _draftEnvironmentId == null,
                                    maxLength: 128,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    textAlignVertical: TextAlignVertical.center,
                                    decoration: const InputDecoration(
                                      counterText: '',
                                    ),
                                    onChanged: (_) => _idEdited = true,
                                    validator: (value) =>
                                        value == null ||
                                            !RegExp(
                                              r'^[a-z0-9][a-z0-9._-]{0,127}$',
                                            ).hasMatch(value) ||
                                            value == 'system_transparent'
                                        ? copy('environment.validation.id')
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _EnvironmentEditorTabs(
                              selected: _selectedTab,
                              copy: copy,
                              onSelected: (value) =>
                                  setState(() => _selectedTab = value),
                            ),
                            const SizedBox(height: 10),
                            Offstage(
                              offstage: _selectedTab != 0,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _EditorSectionLabel(
                                    label: copy('environment.edit.routes'),
                                    detail: copy(
                                      'environment.edit.routes.detail',
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  _EnvironmentEndpointAdder(
                                    controller: widget.controller,
                                    current: _clientEndpoints,
                                    endpoints:
                                        widget.controller.data?.endpoints ??
                                        const [],
                                    accounts:
                                        widget.controller.data?.accounts ??
                                        const [],
                                    copy: copy,
                                    enabled:
                                        !widget.controller.environmentMutating,
                                    onOriginal:
                                        (
                                          clientEndpointId,
                                          protocolPlanId,
                                          clientOrigin,
                                          clientProtocol,
                                        ) => setState(() {
                                          _clientEndpoints =
                                              appendEnvironmentOriginalDestination(
                                                endpoints: _clientEndpoints,
                                                clientEndpointId:
                                                    clientEndpointId,
                                                protocolPlanId: protocolPlanId,
                                                clientOrigin: clientOrigin,
                                                clientProtocol: clientProtocol,
                                                identityNonce: widget.controller
                                                    .newEnvironmentChildIdentityNonce(),
                                              );
                                        }),
                                    onAdd:
                                        (
                                          clientEndpointId,
                                          protocolPlanId,
                                          clientOrigin,
                                          clientProtocol,
                                          endpoint,
                                          backendProtocol,
                                          accountPolicy,
                                        ) => setState(() {
                                          _clientEndpoints =
                                              appendEnvironmentUpstreamEndpoint(
                                                endpoints: _clientEndpoints,
                                                clientEndpointId:
                                                    clientEndpointId,
                                                protocolPlanId: protocolPlanId,
                                                clientOrigin: clientOrigin,
                                                clientProtocol: clientProtocol,
                                                backendProtocol:
                                                    backendProtocol,
                                                protocolPaths: widget
                                                    .controller
                                                    .protocolPaths,
                                                upstreamEndpoint: endpoint,
                                                accountPolicy: accountPolicy,
                                                availableAccounts:
                                                    widget
                                                        .controller
                                                        .data
                                                        ?.accounts ??
                                                    const [],
                                                identityNonce: widget.controller
                                                    .newEnvironmentChildIdentityNonce(),
                                              );
                                        }),
                                  ),
                                  const SizedBox(height: 8),
                                  if (_clientEndpoints.isEmpty)
                                    _EditorEmptyState(
                                      key: const Key(
                                        'environment-capture-only-state',
                                      ),
                                      text: copy(
                                        'environment.edit.routes.empty',
                                      ),
                                    )
                                  else
                                    for (final (index, endpoint)
                                        in _clientEndpoints.indexed)
                                      _EnvironmentEndpointEditor(
                                        controller: widget.controller,
                                        endpoint: endpoint,
                                        initiallyExpanded: index == 0,
                                        endpoints:
                                            widget.controller.data?.endpoints ??
                                            const [],
                                        accounts:
                                            widget.controller.data?.accounts ??
                                            const [],
                                        copy: copy,
                                        enabled: !widget
                                            .controller
                                            .environmentMutating,
                                        onRemove: () => setState(() {
                                          _clientEndpoints = [
                                            for (final value
                                                in _clientEndpoints)
                                              if (value.id != endpoint.id)
                                                value,
                                          ];
                                        }),
                                        onEgressChanged: (plan, profile) =>
                                            setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentProtocolEgressProfile(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    profile: profile,
                                                  );
                                            }),
                                        onTransformChanged:
                                            (plan, transforms) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentProtocolTransforms(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    transforms: transforms,
                                                  );
                                            }),
                                        onAccountChanged:
                                            (
                                              plan,
                                              route,
                                              policy,
                                            ) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentRouteAccountPolicy(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    routeId: route.id,
                                                    policy: policy,
                                                    availableAccounts:
                                                        widget
                                                            .controller
                                                            .data
                                                            ?.accounts ??
                                                        const [],
                                                  );
                                            }),
                                        onHistoryChanged:
                                            (
                                              plan,
                                              route,
                                              allowed,
                                            ) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentRouteAccountHistory(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    routeId: route.id,
                                                    allowed: allowed,
                                                  );
                                            }),
                                        onModelChanged:
                                            (
                                              plan,
                                              route,
                                              mappings,
                                            ) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentRouteModelMappings(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    routeId: route.id,
                                                    mappings: mappings,
                                                  );
                                            }),
                                      ),
                                ],
                              ),
                            ),
                            Offstage(
                              offstage: _selectedTab != 1,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _EditorSectionLabel(
                                    label: copy('environment.edit.policy'),
                                    detail: copy(
                                      'environment.edit.policy.detail',
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  ResponsiveFormGrid(
                                    maxColumns: 3,
                                    children: [
                                      CompactLabeledControl(
                                        label: copy(
                                          'environment.policy.tool_mode',
                                        ),
                                        child: CompactSelectField<String>(
                                          key: const Key(
                                            'environment-create-tool-mode',
                                          ),
                                          initialValue: _toolMode,
                                          isExpanded: true,
                                          items: [
                                            for (final value in const [
                                              'observe',
                                              'review',
                                              'strict',
                                            ])
                                              DropdownMenuItem(
                                                value: value,
                                                child: Text(
                                                  copy(
                                                    'environment.policy.$value',
                                                  ),
                                                ),
                                              ),
                                          ],
                                          onChanged:
                                              widget
                                                  .controller
                                                  .environmentMutating
                                              ? null
                                              : (value) => setState(
                                                  () => _toolMode = value!,
                                                ),
                                        ),
                                      ),
                                      CompactLabeledControl(
                                        label: copy(
                                          'environment.recording.mode',
                                        ),
                                        detail: copy(
                                          'environment.recording.$_recordingMode.detail',
                                        ),
                                        child: CompactSelectField<String>(
                                          key: const Key(
                                            'environment-create-recording',
                                          ),
                                          initialValue: _recordingMode,
                                          isExpanded: true,
                                          items: [
                                            for (final value in const [
                                              'full',
                                              'metadata_only',
                                              'off',
                                            ])
                                              DropdownMenuItem(
                                                value: value,
                                                child: Text(
                                                  copy(
                                                    'environment.recording.$value',
                                                  ),
                                                ),
                                              ),
                                          ],
                                          onChanged:
                                              widget
                                                  .controller
                                                  .environmentMutating
                                              ? null
                                              : (value) => setState(
                                                  () => _recordingMode = value!,
                                                ),
                                        ),
                                      ),
                                      if (_recordingMode != 'off')
                                        CompactLabeledControl(
                                          label: copy(
                                            'environment.recording.retention',
                                          ),
                                          child: TextFormField(
                                            key: const Key(
                                              'environment-create-retention',
                                            ),
                                            controller: _retention,
                                            keyboardType: TextInputType.number,
                                            textAlignVertical:
                                                TextAlignVertical.center,
                                            decoration: InputDecoration(
                                              suffixText: copy(
                                                'environment.recording.days',
                                              ),
                                            ),
                                            validator: (value) {
                                              final days = int.tryParse(
                                                value ?? '',
                                              );
                                              return days == null ||
                                                      days < 1 ||
                                                      days > 3650
                                                  ? copy(
                                                      'environment.validation.retention',
                                                    )
                                                  : null;
                                            },
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ClientToolPermissionControl(
                                    controlKey: const Key(
                                      'environment-create-client-tool-access',
                                    ),
                                    copy: copy,
                                    enabled: _clientToolAccessEnabled,
                                    onChanged:
                                        widget.controller.environmentMutating
                                        ? null
                                        : (value) => setState(
                                            () => _clientToolAccessEnabled =
                                                value,
                                          ),
                                  ),
                                  const SizedBox(height: 8),
                                  LaunchEnvironmentEditorButton(
                                    policy: _launchEnvironment,
                                    loadSnapshots: widget
                                        .controller
                                        .launchEnvironmentSnapshots,
                                    copy: copy,
                                    enabled:
                                        !widget.controller.environmentMutating,
                                    onChanged: (policy) => setState(
                                      () => _launchEnvironment = policy,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  CaptureScopeEditorButton(
                                    scope: _captureScope,
                                    copy: copy,
                                    enabled:
                                        !widget.controller.environmentMutating,
                                    onChanged: (scope) =>
                                        setState(() => _captureScope = scope),
                                  ),
                                ],
                              ),
                            ),
                            if (_submitted &&
                                widget.controller.environmentError != null) ...[
                              const SizedBox(height: 9),
                              ControlFailureNotice(
                                message: widget.controller.environmentError!,
                                copy: copy,
                                diagnostic: widget
                                    .controller
                                    .environmentErrorDiagnostic,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          actions: reviewed
              ? [
                  TextButton(
                    key: const Key('environment-create-impact-back'),
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : widget.controller.clearEnvironmentReview,
                    child: Text(copy('common.back')),
                  ),
                  if (!widget.controller.previewMode)
                    OutlinedButton.icon(
                      key: const Key('environment-draft-dry-run-open'),
                      onPressed: widget.controller.environmentMutating
                          ? null
                          : () => unawaited(
                              showDialog<void>(
                                context: context,
                                builder: (_) => EnvironmentDryRunDialog(
                                  controller: widget.controller,
                                  environment: draft.candidate,
                                  reviewedDraft: draft,
                                  publishedAvailable: false,
                                  copy: copy,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.play_arrow_outlined, size: 14),
                      label: Text(copy('environment.dry_run.open')),
                    ),
                  FilledButton.icon(
                    key: const Key('environment-create-publish'),
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : _publish,
                    icon: const Icon(Icons.publish_outlined, size: 14),
                    label: Text(copy('environment.publish')),
                  ),
                ]
              : [
                  TextButton(
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : _close,
                    child: Text(copy('common.cancel')),
                  ),
                  FilledButton.icon(
                    key: const Key('environment-create-review'),
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : _review,
                    icon: const Icon(Icons.rule_outlined, size: 14),
                    label: Text(copy('environment.review')),
                  ),
                ],
        );
      },
    );
  }

  Future<void> _review() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitted = true);
    final environmentId = _draftEnvironmentId ?? _id.text;
    final retentionDays = _recordingMode == 'off'
        ? 0
        : int.parse(_retention.text);
    final impact = await widget.controller.reviewNewEnvironment(
      environmentId,
      EnvironmentDraftInput(
        expectedDraftRevision: 0,
        name: _name.text,
        state: 'active',
        clientEndpoints: _clientEndpoints,
        pluginBindings: const [],
        budgetPolicy: const EnvironmentBudgetPolicy(id: '', revision: 0),
        contentRecording: EnvironmentContentRecordingPolicy(
          mode: _recordingMode,
          retentionDays: retentionDays,
        ),
        launchEnvironment: _launchEnvironment,
        policySet: EnvironmentPolicySet(toolMode: _toolMode),
        clientToolAccessEnabled: _clientToolAccessEnabled,
        captureScope: _captureScope,
      ),
    );
    if (!mounted) return;
    if (impact != null) _draftEnvironmentId = environmentId;
    setState(() {});
  }

  Future<void> _publish() async {
    final result = await widget.controller.publishReviewedEnvironment();
    if (!mounted || result == null) return;
    Navigator.pop(context);
  }

  void _close() {
    widget.controller.clearEnvironmentReview();
    Navigator.pop(context);
  }
}

String _environmentSlug(String value) {
  var slug = value
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 64) slug = slug.substring(0, 64);
  return slug;
}

final class _EnvironmentEditorDialog extends StatefulWidget {
  const _EnvironmentEditorDialog({
    required this.controller,
    required this.environment,
    required this.copy,
  });

  final WorkbenchController controller;
  final EnvironmentRecord environment;
  final AppCopy copy;

  @override
  State<_EnvironmentEditorDialog> createState() =>
      _EnvironmentEditorDialogState();
}

final class _EnvironmentEditorDialogState
    extends State<_EnvironmentEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _retention;
  late String _state;
  late String _recordingMode;
  late String _toolMode;
  late bool _clientToolAccessEnabled;
  late EnvironmentLaunchPolicy _launchEnvironment;
  late EnvironmentCaptureScope? _captureScope;
  late List<EnvironmentClientEndpoint> _clientEndpoints;
  bool _submitted = false;
  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    final environment = widget.environment;
    _name = TextEditingController(text: environment.name);
    _state = environment.state;
    _recordingMode = environment.contentRecording.mode;
    _retention = TextEditingController(
      text:
          '${environment.contentRecording.retentionDays == 0 ? 30 : environment.contentRecording.retentionDays}',
    );
    _toolMode = environment.policySet.toolMode;
    _clientToolAccessEnabled = environment.clientToolAccessEnabled;
    _launchEnvironment = environment.launchEnvironment;
    _captureScope = environment.captureScope;
    _clientEndpoints = environment.clientEndpoints;
  }

  @override
  void dispose() {
    _name.dispose();
    _retention.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final media = MediaQuery.sizeOf(context);
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final impact = widget.controller.reviewedEnvironmentImpact;
        final draft = widget.controller.reviewedEnvironmentDraft;
        final reviewed =
            impact != null &&
            draft != null &&
            impact.environmentId == widget.environment.id;
        return _EnvironmentEditorPageFrame(
          key: const Key('environment-editor-page'),
          backLabel: copy('common.back'),
          onBack: widget.controller.environmentMutating ? null : _close,
          title: Wrap(
            spacing: 9,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                copy.format('environment.edit.title', {
                  'name': widget.environment.name,
                }),
              ),
              StatusPill(
                label: 'r${widget.environment.revision}',
                color: context.viberColors.textMuted,
              ),
            ],
          ),
          content: SizedBox(
            key: const Key('environment-editor-frame'),
            width: double.infinity,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: media.height),
              child: reviewed
                  ? SingleChildScrollView(
                      key: const Key('environment-impact-review'),
                      child: _EnvironmentImpactReview(
                        impact: impact,
                        draft: draft,
                        endpoints:
                            widget.controller.data?.endpoints ?? const [],
                        accounts: widget.controller.data?.accounts ?? const [],
                        copy: copy,
                      ),
                    )
                  : Form(
                      key: _formKey,
                      child: SingleChildScrollView(
                        key: const Key('environment-editor-form'),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _EditorSectionLabel(
                              label: copy('environment.edit.identity'),
                            ),
                            const SizedBox(height: 6),
                            ResponsiveFormGrid(
                              children: [
                                CompactLabeledControl(
                                  label: copy('environment.field.name'),
                                  child: TextFormField(
                                    key: const Key('environment-editor-name'),
                                    controller: _name,
                                    autofocus: true,
                                    maxLength: 256,
                                    textAlignVertical: TextAlignVertical.center,
                                    decoration: const InputDecoration(
                                      counterText: '',
                                    ),
                                    validator: (value) =>
                                        value == null ||
                                            value.isEmpty ||
                                            value.trim() != value
                                        ? copy('environment.validation.name')
                                        : null,
                                  ),
                                ),
                                CompactLabeledControl(
                                  label: copy('environment.field.state'),
                                  child: CompactSelectField<String>(
                                    key: const Key('environment-editor-state'),
                                    initialValue: _state,
                                    isExpanded: true,
                                    items: [
                                      for (final value in const [
                                        'active',
                                        'disabled',
                                      ])
                                        DropdownMenuItem(
                                          value: value,
                                          child: Text(
                                            copy('environment.state.$value'),
                                          ),
                                        ),
                                    ],
                                    onChanged:
                                        widget.controller.environmentMutating
                                        ? null
                                        : (value) =>
                                              setState(() => _state = value!),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _EnvironmentEditorTabs(
                              selected: _selectedTab,
                              copy: copy,
                              onSelected: (value) =>
                                  setState(() => _selectedTab = value),
                            ),
                            const SizedBox(height: 10),
                            Offstage(
                              offstage: _selectedTab != 1,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _EditorSectionLabel(
                                    label: copy('environment.edit.policy'),
                                    detail: copy(
                                      'environment.edit.policy.detail',
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  ResponsiveFormGrid(
                                    maxColumns: 3,
                                    children: [
                                      CompactLabeledControl(
                                        label: copy(
                                          'environment.policy.tool_mode',
                                        ),
                                        child: CompactSelectField<String>(
                                          key: const Key(
                                            'environment-editor-tool-mode',
                                          ),
                                          initialValue: _toolMode,
                                          isExpanded: true,
                                          items: [
                                            for (final value in const [
                                              'observe',
                                              'review',
                                              'strict',
                                            ])
                                              DropdownMenuItem(
                                                value: value,
                                                child: Text(
                                                  copy(
                                                    'environment.policy.$value',
                                                  ),
                                                ),
                                              ),
                                          ],
                                          onChanged:
                                              widget
                                                  .controller
                                                  .environmentMutating
                                              ? null
                                              : (value) => setState(
                                                  () => _toolMode = value!,
                                                ),
                                        ),
                                      ),
                                      CompactLabeledControl(
                                        label: copy(
                                          'environment.recording.mode',
                                        ),
                                        detail: copy(
                                          'environment.recording.$_recordingMode.detail',
                                        ),
                                        child: CompactSelectField<String>(
                                          key: const Key(
                                            'environment-editor-recording',
                                          ),
                                          initialValue: _recordingMode,
                                          isExpanded: true,
                                          items: [
                                            for (final value in const [
                                              'full',
                                              'metadata_only',
                                              'off',
                                            ])
                                              DropdownMenuItem(
                                                value: value,
                                                child: Text(
                                                  copy(
                                                    'environment.recording.$value',
                                                  ),
                                                ),
                                              ),
                                          ],
                                          onChanged:
                                              widget
                                                  .controller
                                                  .environmentMutating
                                              ? null
                                              : (value) => setState(
                                                  () => _recordingMode = value!,
                                                ),
                                        ),
                                      ),
                                      if (_recordingMode != 'off')
                                        CompactLabeledControl(
                                          label: copy(
                                            'environment.recording.retention',
                                          ),
                                          child: TextFormField(
                                            key: const Key(
                                              'environment-editor-retention',
                                            ),
                                            controller: _retention,
                                            keyboardType: TextInputType.number,
                                            textAlignVertical:
                                                TextAlignVertical.center,
                                            decoration: InputDecoration(
                                              suffixText: copy(
                                                'environment.recording.days',
                                              ),
                                            ),
                                            validator: (value) {
                                              final days = int.tryParse(
                                                value ?? '',
                                              );
                                              return days == null ||
                                                      days < 1 ||
                                                      days > 3650
                                                  ? copy(
                                                      'environment.validation.retention',
                                                    )
                                                  : null;
                                            },
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ClientToolPermissionControl(
                                    controlKey: const Key(
                                      'environment-editor-client-tool-access',
                                    ),
                                    copy: copy,
                                    enabled: _clientToolAccessEnabled,
                                    onChanged:
                                        widget.controller.environmentMutating
                                        ? null
                                        : (value) => setState(
                                            () => _clientToolAccessEnabled =
                                                value,
                                          ),
                                  ),
                                  const SizedBox(height: 8),
                                  LaunchEnvironmentEditorButton(
                                    policy: _launchEnvironment,
                                    loadSnapshots: widget
                                        .controller
                                        .launchEnvironmentSnapshots,
                                    copy: copy,
                                    enabled:
                                        !widget.controller.environmentMutating,
                                    onChanged: (policy) => setState(
                                      () => _launchEnvironment = policy,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  CaptureScopeEditorButton(
                                    scope: _captureScope,
                                    copy: copy,
                                    enabled:
                                        !widget.controller.environmentMutating,
                                    onChanged: (scope) =>
                                        setState(() => _captureScope = scope),
                                  ),
                                ],
                              ),
                            ),
                            Offstage(
                              offstage: _selectedTab != 0,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _EditorSectionLabel(
                                    label: copy('environment.edit.routes'),
                                    detail: copy(
                                      'environment.edit.routes.detail',
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  _EnvironmentEndpointAdder(
                                    controller: widget.controller,
                                    current: _clientEndpoints,
                                    endpoints:
                                        widget.controller.data?.endpoints ??
                                        const [],
                                    accounts:
                                        widget.controller.data?.accounts ??
                                        const [],
                                    copy: copy,
                                    enabled:
                                        !widget.controller.environmentMutating,
                                    onOriginal:
                                        (
                                          clientEndpointId,
                                          protocolPlanId,
                                          clientOrigin,
                                          clientProtocol,
                                        ) => setState(() {
                                          _clientEndpoints =
                                              appendEnvironmentOriginalDestination(
                                                endpoints: _clientEndpoints,
                                                clientEndpointId:
                                                    clientEndpointId,
                                                protocolPlanId: protocolPlanId,
                                                clientOrigin: clientOrigin,
                                                clientProtocol: clientProtocol,
                                                identityNonce: widget.controller
                                                    .newEnvironmentChildIdentityNonce(),
                                              );
                                        }),
                                    onAdd:
                                        (
                                          clientEndpointId,
                                          protocolPlanId,
                                          clientOrigin,
                                          clientProtocol,
                                          endpoint,
                                          backendProtocol,
                                          accountPolicy,
                                        ) => setState(() {
                                          _clientEndpoints =
                                              appendEnvironmentUpstreamEndpoint(
                                                endpoints: _clientEndpoints,
                                                clientEndpointId:
                                                    clientEndpointId,
                                                protocolPlanId: protocolPlanId,
                                                clientOrigin: clientOrigin,
                                                clientProtocol: clientProtocol,
                                                backendProtocol:
                                                    backendProtocol,
                                                protocolPaths: widget
                                                    .controller
                                                    .protocolPaths,
                                                upstreamEndpoint: endpoint,
                                                accountPolicy: accountPolicy,
                                                availableAccounts:
                                                    widget
                                                        .controller
                                                        .data
                                                        ?.accounts ??
                                                    const [],
                                                identityNonce: widget.controller
                                                    .newEnvironmentChildIdentityNonce(),
                                              );
                                        }),
                                  ),
                                  const SizedBox(height: 8),
                                  if (_clientEndpoints.isEmpty)
                                    _EditorEmptyState(
                                      key: const Key(
                                        'environment-capture-only-state',
                                      ),
                                      text: copy(
                                        'environment.edit.routes.empty',
                                      ),
                                    )
                                  else
                                    for (final (index, endpoint)
                                        in _clientEndpoints.indexed)
                                      _EnvironmentEndpointEditor(
                                        controller: widget.controller,
                                        endpoint: endpoint,
                                        initiallyExpanded: index == 0,
                                        endpoints:
                                            widget.controller.data?.endpoints ??
                                            const [],
                                        accounts:
                                            widget.controller.data?.accounts ??
                                            const [],
                                        copy: copy,
                                        enabled: !widget
                                            .controller
                                            .environmentMutating,
                                        onRemove: () => setState(() {
                                          _clientEndpoints = [
                                            for (final value
                                                in _clientEndpoints)
                                              if (value.id != endpoint.id)
                                                value,
                                          ];
                                        }),
                                        onEgressChanged: (plan, profile) =>
                                            setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentProtocolEgressProfile(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    profile: profile,
                                                  );
                                            }),
                                        onTransformChanged:
                                            (plan, transforms) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentProtocolTransforms(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    transforms: transforms,
                                                  );
                                            }),
                                        onAccountChanged:
                                            (
                                              plan,
                                              route,
                                              policy,
                                            ) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentRouteAccountPolicy(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    routeId: route.id,
                                                    policy: policy,
                                                    availableAccounts:
                                                        widget
                                                            .controller
                                                            .data
                                                            ?.accounts ??
                                                        const [],
                                                  );
                                            }),
                                        onHistoryChanged:
                                            (
                                              plan,
                                              route,
                                              allowed,
                                            ) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentRouteAccountHistory(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    routeId: route.id,
                                                    allowed: allowed,
                                                  );
                                            }),
                                        onModelChanged:
                                            (
                                              plan,
                                              route,
                                              mappings,
                                            ) => setState(() {
                                              _clientEndpoints =
                                                  assignEnvironmentRouteModelMappings(
                                                    endpoints: _clientEndpoints,
                                                    clientEndpointId:
                                                        endpoint.id,
                                                    protocolPlanId: plan.id,
                                                    routeId: route.id,
                                                    mappings: mappings,
                                                  );
                                            }),
                                      ),
                                ],
                              ),
                            ),
                            if (_submitted &&
                                widget.controller.environmentError != null) ...[
                              const SizedBox(height: 10),
                              ControlFailureNotice(
                                message: widget.controller.environmentError!,
                                copy: copy,
                                diagnostic: widget
                                    .controller
                                    .environmentErrorDiagnostic,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          actions: reviewed
              ? [
                  TextButton(
                    key: const Key('environment-impact-back'),
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : widget.controller.clearEnvironmentReview,
                    child: Text(copy('common.back')),
                  ),
                  if (!widget.controller.previewMode)
                    OutlinedButton.icon(
                      key: const Key('environment-draft-dry-run-open'),
                      onPressed: widget.controller.environmentMutating
                          ? null
                          : () => unawaited(
                              showDialog<void>(
                                context: context,
                                builder: (_) => EnvironmentDryRunDialog(
                                  controller: widget.controller,
                                  environment: widget.environment,
                                  reviewedDraft: draft,
                                  copy: copy,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.play_arrow_outlined, size: 14),
                      label: Text(copy('environment.dry_run.open')),
                    ),
                  FilledButton.icon(
                    key: const Key('environment-publish'),
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : _publish,
                    icon: widget.controller.environmentMutating
                        ? const SizedBox.square(
                            dimension: 13,
                            child: CircularProgressIndicator(strokeWidth: 1.5),
                          )
                        : const Icon(Icons.publish_outlined, size: 14),
                    label: Text(copy('environment.publish')),
                  ),
                ]
              : [
                  TextButton(
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : _close,
                    child: Text(copy('common.cancel')),
                  ),
                  FilledButton.icon(
                    key: const Key('environment-review'),
                    onPressed: widget.controller.environmentMutating
                        ? null
                        : _review,
                    icon: widget.controller.environmentMutating
                        ? const SizedBox.square(
                            dimension: 13,
                            child: CircularProgressIndicator(strokeWidth: 1.5),
                          )
                        : const Icon(Icons.rule_outlined, size: 14),
                    label: Text(copy('environment.review')),
                  ),
                ],
        );
      },
    );
  }

  Future<void> _review() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitted = true);
    final retentionDays = _recordingMode == 'off'
        ? 0
        : int.parse(_retention.text);
    await widget.controller.reviewSelectedEnvironment(
      EnvironmentDraftInput.fromEnvironment(
        widget.environment,
        expectedDraftRevision: 0,
        name: _name.text,
        state: _state,
        clientEndpoints: _clientEndpoints,
        contentRecording: EnvironmentContentRecordingPolicy(
          mode: _recordingMode,
          retentionDays: retentionDays,
        ),
        launchEnvironment: _launchEnvironment,
        policySet: EnvironmentPolicySet(toolMode: _toolMode),
        clientToolAccessEnabled: _clientToolAccessEnabled,
      ).withCaptureScope(_captureScope),
      baseEnvironment: widget.environment,
    );
    if (mounted) setState(() {});
  }

  Future<void> _publish() async {
    final result = await widget.controller.publishReviewedEnvironment();
    if (!mounted || result == null) return;
    Navigator.pop(context);
  }

  void _close() {
    widget.controller.clearEnvironmentReview();
    Navigator.pop(context);
  }
}

final class ClientToolPermissionControl extends StatelessWidget {
  const ClientToolPermissionControl({
    super.key,
    required this.controlKey,
    required this.copy,
    required this.enabled,
    required this.onChanged,
  });
  final Key controlKey;
  final AppCopy copy;
  final bool enabled;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Icon(Icons.build_outlined, size: 16),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(copy('environment.client_tools.label')),
            const SizedBox(height: 4),
            Text(
              copy('environment.client_tools.detail'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      Switch(
        key: controlKey,
        value: enabled,
        onChanged: onChanged == null
            ? null
            : (value) async {
                if (!value) {
                  onChanged!(false);
                  return;
                }
                final allowed = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(copy('environment.client_tools.label')),
                    content: SizedBox(
                      width: ViberMetrics.dialogStandardWidth,
                      child: Text(copy('environment.client_tools.consent')),
                    ),
                    actions: [
                      TextButton(
                        key: const Key('client-tool-consent-cancel'),
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(copy('common.cancel')),
                      ),
                      FilledButton(
                        key: const Key('client-tool-consent-allow'),
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(copy('environment.client_tools.allow')),
                      ),
                    ],
                  ),
                );
                if (allowed == true && context.mounted) onChanged!(true);
              },
      ),
    ],
  );
}

final class _EditorSectionLabel extends StatelessWidget {
  const _EditorSectionLabel({required this.label, this.detail});

  final String label;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return CompactFormSectionHeader(
      title: label,
      detail: detail,
      uppercase: true,
    );
  }
}

final class _EnvironmentEditorTabs extends StatelessWidget {
  const _EnvironmentEditorTabs({
    required this.selected,
    required this.copy,
    required this.onSelected,
  });

  final int selected;
  final AppCopy copy;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised,
        border: Border.all(color: context.viberColors.dividerSoft),
        borderRadius: ViberMetrics.controlRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          _tab(
            context,
            value: 0,
            key: const Key('environment-tab-traffic'),
            icon: Icons.alt_route_rounded,
            label: copy('environment.tab.traffic'),
          ),
          Container(
            width: 1,
            height: ViberMetrics.controlHeight,
            color: context.viberColors.dividerSoft,
          ),
          _tab(
            context,
            value: 1,
            key: const Key('environment-tab-runtime'),
            icon: Icons.policy_outlined,
            label: copy('environment.tab.runtime'),
          ),
        ],
      ),
    );
  }

  Widget _tab(
    BuildContext context, {
    required int value,
    required Key key,
    required IconData icon,
    required String label,
  }) {
    final active = selected == value;
    final foreground = active
        ? context.viberColors.route
        : context.viberColors.textMuted;
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        child: InkWell(
          key: key,
          onTap: () => onSelected(value),
          child: Container(
            height: ViberMetrics.controlHeight + 6,
            decoration: BoxDecoration(
              color: active
                  ? context.viberColors.selection.withValues(alpha: 0.8)
                  : Colors.transparent,
              border: Border(
                bottom: BorderSide(
                  color: active
                      ? context.viberColors.route
                      : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 13, color: foreground),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _EditorEmptyState extends StatelessWidget {
  const _EditorEmptyState({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised.withValues(alpha: 0.5),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Row(
        children: [
          const Icon(Icons.visibility_outlined, size: 14),
          const SizedBox(width: 7),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

typedef _RouteAccountChanged =
    void Function(
      EnvironmentProtocolPlan plan,
      EnvironmentRoute route,
      RouteAccountPolicy policy,
    );

typedef _RouteModelChanged =
    void Function(
      EnvironmentProtocolPlan plan,
      EnvironmentRoute route,
      List<EnvironmentModelMapping> mappings,
    );

typedef _ProtocolEgressChanged =
    void Function(EnvironmentProtocolPlan plan, EgressChoice profile);

typedef _ProtocolTransformChanged =
    void Function(
      EnvironmentProtocolPlan plan,
      List<CodeLibraryTransformRevision> transforms,
    );

typedef _EndpointAdded =
    void Function(
      String? clientEndpointId,
      String? protocolPlanId,
      Uri clientOrigin,
      String clientProtocol,
      UpstreamEndpoint endpoint,
      String backendProtocol,
      RouteAccountPolicy accountPolicy,
    );

typedef _OriginalDestinationSelected =
    void Function(
      String? clientEndpointId,
      String? protocolPlanId,
      Uri clientOrigin,
      String clientProtocol,
    );

final class _ClientPlanTarget {
  const _ClientPlanTarget({
    required this.clientOrigin,
    required this.clientProtocol,
    this.clientEndpointId,
    this.protocolPlanId,
    this.destinationKind,
  });

  factory _ClientPlanTarget.existing(
    EnvironmentClientEndpoint endpoint,
    EnvironmentProtocolPlan plan,
  ) => _ClientPlanTarget(
    clientOrigin: endpoint.clientOrigin,
    clientProtocol: plan.clientProtocol,
    clientEndpointId: endpoint.id,
    protocolPlanId: plan.id,
    destinationKind: plan.destination.kind,
  );

  final Uri clientOrigin;
  final String clientProtocol;
  final String? clientEndpointId;
  final String? protocolPlanId;
  final String? destinationKind;

  bool get exists => clientEndpointId != null && protocolPlanId != null;

  String get key => '$clientOrigin\u0000$clientProtocol';
}

List<_ClientPlanTarget> _clientPlanTargets(
  List<EnvironmentClientEndpoint> current,
) {
  final targets = <_ClientPlanTarget>[
    _ClientPlanTarget(
      clientOrigin: Uri.parse('https://api.anthropic.com'),
      clientProtocol: 'anthropic_messages',
    ),
    _ClientPlanTarget(
      clientOrigin: Uri.parse('https://api.openai.com'),
      clientProtocol: 'openai_responses',
    ),
    _ClientPlanTarget(
      clientOrigin: Uri.parse('https://chatgpt.com'),
      clientProtocol: 'openai_responses',
    ),
  ];
  for (final endpoint in current) {
    for (final plan in endpoint.protocolPlans) {
      final existing = _ClientPlanTarget.existing(endpoint, plan);
      final index = targets.indexWhere((target) => target.key == existing.key);
      if (index < 0) {
        targets.add(existing);
      } else {
        targets[index] = existing;
      }
    }
  }
  return List.unmodifiable(targets);
}

final class _EnvironmentEndpointAdder extends StatefulWidget {
  const _EnvironmentEndpointAdder({
    required this.controller,
    required this.current,
    required this.endpoints,
    required this.accounts,
    required this.copy,
    required this.enabled,
    required this.onOriginal,
    required this.onAdd,
  });

  final WorkbenchController controller;
  final List<EnvironmentClientEndpoint> current;
  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final bool enabled;
  final _OriginalDestinationSelected onOriginal;
  final _EndpointAdded onAdd;

  @override
  State<_EnvironmentEndpointAdder> createState() =>
      _EnvironmentEndpointAdderState();
}

final class _EnvironmentEndpointAdderState
    extends State<_EnvironmentEndpointAdder> {
  final _pendingFieldKey = GlobalKey<FormFieldState<String>>();
  late final Future<CodeLibraryCatalog> _codeLibrary;
  String _targetKey = '';
  String _destinationKind = 'original';
  String _endpointId = '';
  String? _backendProtocol;
  RouteAccountPolicy? _accountPolicy;
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    _codeLibrary = widget.controller.codeLibrary();
  }

  @override
  Widget build(BuildContext context) {
    final protocolPaths = widget.controller.protocolPaths;
    final targets = _clientPlanTargets(widget.current);
    final existingTargets = targets.where((target) => target.exists).toList();
    final target = targets
        .where((candidate) => candidate.key == _targetKey)
        .firstOrNull;
    final effectiveTarget =
        target ?? (existingTargets.length == 1 ? existingTargets.single : null);
    final destinationKind = _targetKey.isEmpty
        ? effectiveTarget?.destinationKind ?? _destinationKind
        : _destinationKind;
    final originalDestination = destinationKind == 'original';
    bool alreadyAdded(UpstreamEndpoint endpoint) =>
        effectiveTarget != null &&
        effectiveTarget.protocolPlanId != null &&
        widget.current
            .firstWhere(
              (client) => client.id == effectiveTarget.clientEndpointId,
            )
            .protocolPlans
            .firstWhere((plan) => plan.id == effectiveTarget.protocolPlanId)
            .routes
            .any((route) => route.endpointId == endpoint.id);

    final available = widget.endpoints
        .where(
          (endpoint) =>
              endpoint.state == 'active' &&
              effectiveTarget != null &&
              upstreamEndpointSupportsClientProtocol(
                endpoint,
                effectiveTarget.clientProtocol,
                protocolPaths: protocolPaths,
                accounts: widget.accounts,
              ) &&
              !alreadyAdded(endpoint),
        )
        .toList(growable: false);
    final blocked = effectiveTarget == null
        ? const <UpstreamEndpoint>[]
        : widget.endpoints
              .where(
                (endpoint) =>
                    endpoint.state == 'active' &&
                    !alreadyAdded(endpoint) &&
                    endpointTranslationBlockReasonForClient(
                          endpoint,
                          effectiveTarget.clientProtocol,
                          protocolPaths: protocolPaths,
                          accounts: widget.accounts,
                        ) ==
                        'chatgpt_plan_native_only',
              )
              .toList(growable: false);
    final selected = available
        .where((endpoint) => endpoint.id == _endpointId)
        .firstOrNull;
    final supportedBackends = (selected == null || effectiveTarget == null)
        ? const <String>[]
        : supportedBackendProtocolsForClient(
            effectiveTarget.clientProtocol,
            selected,
            protocolPaths: protocolPaths,
            accounts: widget.accounts,
          );
    final effectiveBackend =
        _backendProtocol != null && supportedBackends.contains(_backendProtocol)
        ? _backendProtocol
        : supportedBackends.firstOrNull;
    final translatedChatGPT =
        selected != null &&
        effectiveTarget != null &&
        effectiveBackend != null &&
        effectiveBackend != effectiveTarget.clientProtocol &&
        isChatGPTPlanEndpoint(selected);
    final linked = selected == null
        ? const <ProviderAccount>[]
        : widget.accounts
              .where(
                (account) =>
                    account.isLinkedTo(selected.id) &&
                    (!translatedChatGPT || account.allowTranslatedClients),
              )
              .toList(growable: false);
    final owned = linked
        .where((account) => account.usable)
        .toList(growable: false);
    final canAdd =
        selected != null &&
        effectiveBackend != null &&
        _accountPolicy != null &&
        (!translatedChatGPT || _accountPolicy!.mode == 'fixed') &&
        (_accountPolicy!.accounts.isNotEmpty ||
            _accountPolicy!.mode == 'original') &&
        _accountPolicy!.accounts.every(
          (reference) => owned.any(
            (account) =>
                account.id == reference.id &&
                account.revision == reference.revision,
          ),
        );
    final canApply = effectiveTarget != null && (originalDestination || canAdd);
    return FormField<String>(
      key: _pendingFieldKey,
      initialValue: '',
      validator: (_) {
        if (!_pending) return null;
        if (!originalDestination && !canAdd) {
          return widget.copy('environment.endpoint.account_required');
        }
        return widget.copy('environment.endpoint.pending');
      },
      builder: (field) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            key: const Key('environment-client-flow-composer'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: context.viberColors.panelRaised.withValues(alpha: 0.42),
              border: Border.all(
                color: field.hasError
                    ? Theme.of(context).colorScheme.error
                    : context.viberColors.dividerSoft,
              ),
              borderRadius: ViberMetrics.surfaceRadius,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 470;
                final targetField = CompactLabeledControl(
                  label: widget.copy('environment.mapping.client'),
                  detail: effectiveTarget?.clientProtocol == 'openai_responses'
                      ? widget.copy('environment.mapping.codex_login_hint')
                      : null,
                  child: CompactSelectField<String>(
                    key: const Key('environment-client-plan-target'),
                    initialValue: effectiveTarget?.key,
                    isExpanded: true,
                    decoration: InputDecoration(
                      hintText: targets.length > 1
                          ? widget.copy('environment.endpoint.client_choose')
                          : null,
                    ),
                    menuItemHeight: 48,
                    menuMaxLines: 2,
                    selectedItemBuilder: (context, selectedItem) {
                      final candidate = targets.firstWhere(
                        (target) => target.key == selectedItem.value,
                      );
                      return Text(
                        '${widget.copy('routes.protocol.${candidate.clientProtocol}')} · ${candidate.clientOrigin.host}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      );
                    },
                    items: [
                      for (final candidate in targets)
                        DropdownMenuItem(
                          value: candidate.key,
                          child: SizedBox(
                            key: Key(
                              'environment-client-plan-option-${candidate.clientProtocol}-${candidate.clientOrigin}',
                            ),
                            width: double.infinity,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.copy(
                                    'routes.protocol.${candidate.clientProtocol}',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  candidate.clientOrigin.toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: monoStyle.copyWith(
                                    color: context.viberColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                    onChanged: !widget.enabled || targets.isEmpty
                        ? null
                        : (value) {
                            setState(() {
                              _targetKey = value ?? '';
                              _destinationKind =
                                  targets
                                      .where(
                                        (candidate) => candidate.key == value,
                                      )
                                      .firstOrNull
                                      ?.destinationKind ??
                                  'original';
                              _endpointId = '';
                              _backendProtocol = null;
                              _accountPolicy = null;
                              _pending = true;
                            });
                            field.didChange('');
                          },
                  ),
                );
                final destinationField = CompactLabeledControl(
                  label: widget.copy('environment.destination.label'),
                  child: CompactSegmentedControl<String>(
                    key: const Key('environment-destination-kind'),
                    expanded: true,
                    segments: [
                      CompactSegment(
                        value: 'original',
                        icon: Icons.language,
                        label: widget.copy(
                          'environment.destination.original.short',
                        ),
                      ),
                      CompactSegment(
                        value: 'upstream',
                        icon: Icons.alt_route,
                        label: widget.copy(
                          'environment.destination.upstream.short',
                        ),
                      ),
                    ],
                    selected: destinationKind,
                    onSelected: !widget.enabled || effectiveTarget == null
                        ? null
                        : (selection) {
                            setState(() {
                              _destinationKind = selection;
                              _endpointId = '';
                              _backendProtocol = null;
                              _accountPolicy = null;
                              _pending = true;
                            });
                            field.didChange(effectiveTarget.key);
                          },
                  ),
                );
                final destinationDetail = effectiveTarget == null
                    ? widget.copy('environment.destination.choose_first')
                    : originalDestination
                    ? widget.copy('environment.destination.original.detail')
                    : widget.copy('environment.destination.upstream.detail');
                final endpointField = CompactLabeledControl(
                  label: widget.copy('environment.endpoint.add'),
                  child: CompactSelectField<String>(
                    key: const Key('environment-endpoint-catalog'),
                    initialValue:
                        available.any((value) => value.id == _endpointId)
                        ? _endpointId
                        : null,
                    isExpanded: true,
                    menuItemHeight: blocked.isNotEmpty
                        ? 46
                        : ViberMetrics.compactControlHeight,
                    menuMaxLines: blocked.isNotEmpty ? 2 : 1,
                    selectedItemBuilder: (context, selectedItem) {
                      final endpoint = available.firstWhere(
                        (candidate) => candidate.id == selectedItem.value,
                      );
                      final backend =
                          effectiveBackend ??
                          (effectiveTarget == null
                              ? null
                              : preferredBackendProtocolForClient(
                                  effectiveTarget.clientProtocol,
                                  endpoint,
                                  protocolPaths: protocolPaths,
                                  accounts: widget.accounts,
                                ));
                      final translated =
                          effectiveTarget != null &&
                          backend != null &&
                          backend != effectiveTarget.clientProtocol;
                      final suffix = translated
                          ? widget.copy.format('environment.path.translated', {
                              'protocol': _localizedCopy(
                                widget.copy,
                                'routes.protocol',
                                backend,
                              ),
                            })
                          : endpoint.origin.toString();
                      return Text(
                        '${endpoint.displayName} · $suffix',
                        overflow: TextOverflow.ellipsis,
                      );
                    },
                    items: [
                      for (final endpoint in available)
                        DropdownMenuItem(
                          value: endpoint.id,
                          child: Builder(
                            builder: (context) {
                              final backend = effectiveTarget == null
                                  ? null
                                  : preferredBackendProtocolForClient(
                                      effectiveTarget.clientProtocol,
                                      endpoint,
                                      protocolPaths: protocolPaths,
                                      accounts: widget.accounts,
                                    );
                              final translated =
                                  effectiveTarget != null &&
                                  backend != null &&
                                  backend != effectiveTarget.clientProtocol;
                              final suffix = translated
                                  ? widget.copy
                                        .format('environment.path.translated', {
                                          'protocol': _localizedCopy(
                                            widget.copy,
                                            'routes.protocol',
                                            backend,
                                          ),
                                        })
                                  : endpoint.origin.toString();
                              return Text(
                                '${endpoint.displayName} · $suffix',
                                overflow: TextOverflow.ellipsis,
                              );
                            },
                          ),
                        ),
                      for (final endpoint in blocked)
                        DropdownMenuItem(
                          value: endpoint.id,
                          enabled: false,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                endpoint.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.viberColors.textFaint,
                                ),
                              ),
                              Text(
                                widget.copy(
                                  'environment.endpoint.chatgpt_native_only',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: context.viberColors.textFaint,
                                    ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    onChanged: !widget.enabled || available.isEmpty
                        ? null
                        : (value) {
                            final endpoint = available.firstWhere(
                              (candidate) => candidate.id == value,
                            );
                            final backends = effectiveTarget == null
                                ? const <String>[]
                                : supportedBackendProtocolsForClient(
                                    effectiveTarget.clientProtocol,
                                    endpoint,
                                    protocolPaths: protocolPaths,
                                    accounts: widget.accounts,
                                  );
                            final chosenBackend = backends.firstOrNull;
                            final isTranslatedChatGPT =
                                effectiveTarget != null &&
                                chosenBackend != null &&
                                chosenBackend !=
                                    effectiveTarget.clientProtocol &&
                                isChatGPTPlanEndpoint(endpoint);
                            final accounts = widget.accounts.where(
                              (account) =>
                                  account.isLinkedTo(endpoint.id) &&
                                  account.usable &&
                                  (!isTranslatedChatGPT ||
                                      account.allowTranslatedClients),
                            );
                            setState(() {
                              _endpointId = endpoint.id;
                              _backendProtocol = chosenBackend;
                              _accountPolicy = accounts.firstOrNull == null
                                  ? (!isTranslatedChatGPT &&
                                            endpoint.origin ==
                                                effectiveTarget?.clientOrigin &&
                                            endpoint.backendProtocols.contains(
                                              effectiveTarget?.clientProtocol,
                                            )
                                        ? const RouteAccountPolicy(
                                            revision: 1,
                                            mode: 'original',
                                            fixedAccountId: '',
                                            selector: null,
                                            accounts: [],
                                          )
                                        : null)
                                  : fixedRouteAccountPolicy(accounts.first);
                              _pending = true;
                            });
                            field.didChange(endpoint.id);
                          },
                  ),
                );
                final sendAsField =
                    selected != null && supportedBackends.length > 1
                    ? CompactLabeledControl(
                        label: widget.copy('environment.endpoint.send_as'),
                        child: CompactSelectField<String>(
                          key: const Key('environment-endpoint-send-as'),
                          initialValue: effectiveBackend,
                          isExpanded: true,
                          items: [
                            for (final protocol in supportedBackends)
                              DropdownMenuItem(
                                value: protocol,
                                child: Text(switch (protocol) {
                                  'openai_responses' => widget.copy(
                                    'environment.endpoint.send_as.responses',
                                  ),
                                  'openai_chat' => widget.copy(
                                    'environment.endpoint.send_as.chat',
                                  ),
                                  _ => _localizedCopy(
                                    widget.copy,
                                    'routes.protocol',
                                    protocol,
                                  ),
                                }, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: !widget.enabled
                              ? null
                              : (value) {
                                  if (value == null) return;
                                  setState(() {
                                    _backendProtocol = value;
                                    _pending = true;
                                  });
                                },
                        ),
                      )
                    : null;
                final currentPolicy = _accountPolicy;
                final accountField = currentPolicy == null
                    ? CompactLabeledControl(
                        label: widget.copy('environment.account'),
                        child: Text(
                          widget.copy(
                            selected == null
                                ? 'environment.account.select_service'
                                : linked.isEmpty
                                ? 'environment.account.no_links'
                                : 'environment.account.none',
                          ),
                        ),
                      )
                    : RouteAccountScopeButton(
                        key: Key(
                          'environment-endpoint-accounts-${selected?.id ?? 'none'}',
                        ),
                        policy: currentPolicy,
                        accounts: linked,
                        copy: widget.copy,
                        loadLibrary: () => _codeLibrary,
                        allowOriginal:
                            !translatedChatGPT &&
                            selected?.origin == effectiveTarget?.clientOrigin &&
                            (selected?.backendProtocols.contains(
                                  effectiveTarget?.clientProtocol,
                                ) ??
                                false),
                        onChanged: widget.enabled
                            ? (policy) {
                                setState(() {
                                  _accountPolicy = policy;
                                  _pending = true;
                                });
                                field.didChange(_endpointId);
                              }
                            : null,
                      );
                final add = OutlinedButton.icon(
                  key: Key(
                    originalDestination
                        ? 'environment-use-original'
                        : 'environment-add-endpoint',
                  ),
                  onPressed: !widget.enabled || !canApply ? null : _apply,
                  icon: Icon(
                    effectiveTarget == null
                        ? Icons.add
                        : originalDestination
                        ? Icons.language
                        : Icons.add,
                    size: 13,
                  ),
                  label: Text(
                    widget.copy(
                      effectiveTarget == null
                          ? 'environment.endpoint.add_client_flow'
                          : originalDestination
                          ? 'environment.destination.original.action'
                          : 'environment.endpoint.add_action',
                    ),
                  ),
                );
                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      targetField,
                      const SizedBox(height: 7),
                      destinationField,
                      if (!originalDestination) ...[
                        const SizedBox(height: 7),
                        endpointField,
                      ],
                      if (!originalDestination && sendAsField != null) ...[
                        const SizedBox(height: 7),
                        sendAsField,
                      ],
                      if (!originalDestination && selected != null) ...[
                        const SizedBox(height: 7),
                        accountField,
                      ],
                      const SizedBox(height: 8),
                      _ClientFlowCommitRow(
                        detail: destinationDetail,
                        action: add,
                        stacked: true,
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: targetField),
                        const SizedBox(width: 8),
                        Expanded(flex: 2, child: destinationField),
                      ],
                    ),
                    if (!originalDestination) ...[
                      const SizedBox(height: 7),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 4, child: endpointField),
                          if (selected != null) ...[
                            const SizedBox(width: 8),
                            Expanded(flex: 3, child: accountField),
                          ],
                        ],
                      ),
                      if (sendAsField != null) ...[
                        const SizedBox(height: 7),
                        sendAsField,
                      ],
                    ],
                    const SizedBox(height: 8),
                    _ClientFlowCommitRow(
                      detail: destinationDetail,
                      action: add,
                    ),
                  ],
                );
              },
            ),
          ),
          if (field.errorText != null) ...[
            const SizedBox(height: 5),
            Row(
              key: const Key('environment-endpoint-pending-error'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 13,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    field.errorText!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _apply() {
    final targets = _clientPlanTargets(widget.current);
    final existingTargets = targets.where((target) => target.exists).toList();
    final target =
        targets.where((candidate) => candidate.key == _targetKey).firstOrNull ??
        (existingTargets.length == 1 ? existingTargets.single : null);
    if (target == null) return;
    final destinationKind = _targetKey.isEmpty
        ? target.destinationKind ?? _destinationKind
        : _destinationKind;
    if (destinationKind == 'original') {
      widget.onOriginal(
        target.clientEndpointId,
        target.protocolPlanId,
        target.clientOrigin,
        target.clientProtocol,
      );
    } else {
      final endpoint = widget.endpoints.firstWhere(
        (candidate) => candidate.id == _endpointId,
      );
      final backendProtocol =
          _backendProtocol ??
          preferredBackendProtocolForClient(
            target.clientProtocol,
            endpoint,
            protocolPaths: widget.controller.protocolPaths,
            accounts: widget.accounts,
          );
      final accountPolicy = _accountPolicy;
      if (accountPolicy == null) return;
      widget.onAdd(
        target.clientEndpointId,
        target.protocolPlanId,
        target.clientOrigin,
        target.clientProtocol,
        endpoint,
        backendProtocol,
        accountPolicy,
      );
    }
    setState(() {
      _endpointId = '';
      _backendProtocol = null;
      _accountPolicy = null;
      _pending = false;
    });
    _pendingFieldKey.currentState?.reset();
  }
}

final class _ClientFlowCommitRow extends StatelessWidget {
  const _ClientFlowCommitRow({
    required this.detail,
    required this.action,
    this.stacked = false,
  });

  final String detail;
  final Widget action;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final guidance = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            Icons.info_outline,
            size: 13,
            color: context.viberColors.textMuted,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(detail, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          guidance,
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerRight, child: action),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: guidance),
        const SizedBox(width: 12),
        action,
      ],
    );
  }
}

final class _EnvironmentEndpointEditor extends StatelessWidget {
  const _EnvironmentEndpointEditor({
    required this.controller,
    required this.endpoint,
    required this.endpoints,
    required this.accounts,
    required this.copy,
    required this.enabled,
    required this.initiallyExpanded,
    required this.onRemove,
    required this.onEgressChanged,
    required this.onTransformChanged,
    required this.onAccountChanged,
    required this.onModelChanged,
    required this.onHistoryChanged,
  });

  final WorkbenchController controller;
  final EnvironmentClientEndpoint endpoint;
  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final bool enabled;
  final bool initiallyExpanded;
  final VoidCallback onRemove;
  final _ProtocolEgressChanged onEgressChanged;
  final _ProtocolTransformChanged onTransformChanged;
  final _RouteAccountChanged onAccountChanged;
  final _RouteModelChanged onModelChanged;
  final void Function(EnvironmentProtocolPlan, EnvironmentRoute, bool)
  onHistoryChanged;

  @override
  Widget build(BuildContext context) {
    final routeCount = endpoint.protocolPlans.fold<int>(
      0,
      (count, plan) => count + plan.routes.length,
    );
    return Container(
      key: Key('environment-client-endpoint-${endpoint.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border.all(color: context.viberColors.divider),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey('environment-endpoint-expansion-${endpoint.id}'),
          initiallyExpanded: initiallyExpanded,
          maintainState: true,
          dense: true,
          tilePadding: const EdgeInsets.fromLTRB(9, 1, 5, 1),
          childrenPadding: EdgeInsets.zero,
          leading: Icon(
            Icons.input,
            size: 14,
            color: context.viberColors.route,
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  endpoint.clientOrigin.toString(),
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Tooltip(
                message: endpoint.id,
                child: Icon(
                  Icons.info_outline,
                  size: 13,
                  color: context.viberColors.textFaint,
                  semanticLabel: copy('common.technical_details'),
                ),
              ),
              IconButton(
                key: Key('environment-remove-endpoint-${endpoint.id}'),
                onPressed: enabled ? onRemove : null,
                tooltip: copy('environment.endpoint.remove'),
                icon: const Icon(Icons.close, size: 14),
              ),
            ],
          ),
          subtitle: Text(
            routeCount == 0
                ? copy('environment.destination.original.detail')
                : copy.format('environment.endpoint.routes', {
                    'count': routeCount,
                  }),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          children: [
            const Divider(height: 1),
            for (final plan in endpoint.protocolPlans)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  EgressProfileButton(
                    selectionScope: controller,
                    plan: plan,
                    copy: copy,
                    enabled: enabled,
                    loadProfiles: controller.egressProfiles,
                    loadDefault: controller.egressDefault,
                    onChanged: (profile) => onEgressChanged(plan, profile),
                  ),
                  MessageTransformPipelineButton(
                    plan: plan,
                    copy: copy,
                    enabled: enabled,
                    loadLibrary: controller.codeLibrary,
                    onChanged: (transforms) =>
                        onTransformChanged(plan, transforms),
                  ),
                  if (plan.destination.isOriginal)
                    _OriginalDestinationEditorRow(plan: plan, copy: copy)
                  else
                    for (final route in plan.routes)
                      _RouteAccountEditor(
                        clientOrigin: endpoint.clientOrigin,
                        controller: controller,
                        plan: plan,
                        route: route,
                        upstreamEndpoint: endpoints
                            .where(
                              (candidate) => candidate.id == route.endpointId,
                            )
                            .firstOrNull,
                        accounts: accounts,
                        copy: copy,
                        enabled: enabled,
                        onChanged: (account) =>
                            onAccountChanged(plan, route, account),
                        onModelChanged: (mappings) =>
                            onModelChanged(plan, route, mappings),
                        onHistoryChanged: (allowed) =>
                            onHistoryChanged(plan, route, allowed),
                      ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

final class _OriginalDestinationEditorRow extends StatelessWidget {
  const _OriginalDestinationEditorRow({required this.plan, required this.copy});

  final EnvironmentProtocolPlan plan;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => Container(
    key: Key('environment-original-destination-${plan.id}'),
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.language, size: 15, color: context.viberColors.verified),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_localizedCopy(copy, 'routes.protocol', plan.clientProtocol)} · ${copy('environment.destination.original')}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 2),
              Text(
                copy('environment.destination.original.detail'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

final class _RouteAccountEditor extends StatelessWidget {
  const _RouteAccountEditor({
    required this.controller,
    required this.clientOrigin,
    required this.plan,
    required this.route,
    required this.upstreamEndpoint,
    required this.accounts,
    required this.copy,
    required this.enabled,
    required this.onChanged,
    required this.onModelChanged,
    required this.onHistoryChanged,
  });

  final WorkbenchController controller;
  final Uri clientOrigin;
  final EnvironmentProtocolPlan plan;
  final EnvironmentRoute route;
  final UpstreamEndpoint? upstreamEndpoint;
  final List<ProviderAccount> accounts;
  final AppCopy copy;
  final bool enabled;
  final ValueChanged<RouteAccountPolicy> onChanged;
  final ValueChanged<List<EnvironmentModelMapping>> onModelChanged;
  final ValueChanged<bool> onHistoryChanged;

  @override
  Widget build(BuildContext context) {
    final available =
        accounts
            .where(
              (account) =>
                  account.isLinkedTo(route.endpointId) &&
                  account.credentialOrigin == route.endpointOrigin.toString(),
            )
            .toList(growable: false)
          ..sort(
            (left, right) => left.displayName.compareTo(right.displayName),
          );
    final mappings = route.modelPolicy.mappings;
    final modelLabel = mappings.isEmpty
        ? copy('environment.model.passthrough')
        : copy.format('environment.model.mapping_count', {
            'count': mappings.length,
          });
    return Padding(
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 470;
          final authority = _RouteEditorAuthority(
            route: route,
            endpoint: upstreamEndpoint,
            copy: copy,
          );
          final accountControl = RouteAccountScopeButton(
            key: Key('environment-route-accounts-${route.id}'),
            policy: route.accountPolicy,
            accounts: available,
            copy: copy,
            loadLibrary: controller.codeLibrary,
            allowOriginal:
                route.endpointOrigin == clientOrigin &&
                route.backendProtocol == plan.clientProtocol,
            onChanged: !enabled
                ? null
                : (policy) {
                    onChanged(policy);
                    if (policy.mode == 'fixed' &&
                        policy.fixedAccountId !=
                            route.accountPolicy.fixedAccountId) {
                      unawaited(
                        controller
                            .upstreamModels(
                              route.endpointId,
                              accountId: policy.fixedAccountId,
                            )
                            .then<void>((_) {})
                            .onError((_, _) {}),
                      );
                    }
                  },
          );
          final modelSelector = CompactLabeledControl(
            label: copy('environment.model.label'),
            detail: mappings.isEmpty
                ? copy('environment.model.passthrough.detail')
                : mappings.any((mapping) => mapping.isGlob)
                ? copy('environment.model.glob.detail')
                : copy('environment.model.map.detail'),
            child: SizedBox(
              width: double.infinity,
              height: ViberMetrics.controlHeight,
              child: OutlinedButton.icon(
                key: Key('environment-route-model-${route.id}'),
                onPressed: enabled
                    ? () => unawaited(_selectModels(context, mappings))
                    : null,
                icon: Icon(
                  mappings.isEmpty
                      ? Icons.sync_alt_rounded
                      : Icons.model_training_outlined,
                  size: 14,
                ),
                label: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    modelLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                ),
              ),
            ),
          );
          final controls = compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    authority,
                    const SizedBox(height: 7),
                    accountControl,
                    const SizedBox(height: 7),
                    modelSelector,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 4, child: authority),
                    const SizedBox(width: 10),
                    Expanded(flex: 4, child: accountControl),
                    const SizedBox(width: 10),
                    Expanded(flex: 4, child: modelSelector),
                  ],
                );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              controls,
              if (isChatGPTCodexOrigin(route.endpointOrigin)) ...[
                const SizedBox(height: 12),
                Text(
                  copy('environment.account_history.scope'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (route.accountPolicy.mode == 'fixed')
                  CompactCheckboxField(
                    key: Key('environment-route-account-history-${route.id}'),
                    label: copy('environment.account_history.allow'),
                    description: copy('environment.account_history.detail'),
                    value: route.allowAccountHistory,
                    onChanged: enabled ? onHistoryChanged : null,
                  )
                else if (route.accountPolicy.mode == 'original')
                  Text(
                    copy('environment.account.original_active'),
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else
                  Text(
                    copy('environment.account_history.ambiguous'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _selectModels(
    BuildContext context,
    List<EnvironmentModelMapping> mappings,
  ) async {
    final catalogAccountId = route.accountPolicy.mode == 'fixed'
        ? route.accountPolicy.fixedAccountId
        : '';
    final catalogAccount = catalogAccountId.isEmpty
        ? null
        : accounts
              .where((account) => account.id == catalogAccountId)
              .firstOrNull;
    final selection = await showDialog<List<EnvironmentModelMapping>>(
      context: context,
      barrierDismissible: true,
      builder: (context) => _ModelMappingsDialog(
        controller: controller,
        clientProtocol: plan.clientProtocol,
        endpoint: upstreamEndpoint,
        endpointId: route.endpointId,
        accountId: catalogAccountId.isEmpty ? null : catalogAccountId,
        account: catalogAccount,
        initialMappings: mappings,
        copy: copy,
      ),
    );
    if (selection != null) onModelChanged(selection);
  }
}

final class _ModelMappingsDialog extends StatefulWidget {
  const _ModelMappingsDialog({
    required this.controller,
    required this.clientProtocol,
    required this.endpoint,
    required this.endpointId,
    required this.accountId,
    required this.account,
    required this.initialMappings,
    required this.copy,
  });

  final WorkbenchController controller;
  final String clientProtocol;
  final UpstreamEndpoint? endpoint;
  final String endpointId;
  final String? accountId;
  final ProviderAccount? account;
  final List<EnvironmentModelMapping> initialMappings;
  final AppCopy copy;

  @override
  State<_ModelMappingsDialog> createState() => _ModelMappingsDialogState();
}

final class _ModelMappingDraft {
  _ModelMappingDraft({
    required this.requested,
    required this.upstream,
    this.match = EnvironmentModelMatch.exact,
  });

  String requested;
  String upstream;
  EnvironmentModelMatch match;

  bool get isGlob => match == EnvironmentModelMatch.glob;
}

/// The friendly name of a pattern the Claude Code preset writes, keyed on the
/// exact pattern. Other patterns show only themselves.
String? _modelGlobLabelKey(String pattern) => switch (pattern) {
  'claude-*opus*' => 'environment.model.glob.opus',
  'claude-*sonnet*' => 'environment.model.glob.sonnet',
  'claude-*haiku*' => 'environment.model.glob.haiku',
  'claude-*fable*' => 'environment.model.glob.fable',
  'claude-*' => 'environment.model.glob.other',
  _ => null,
};

final class _ModelMappingsDialogState extends State<_ModelMappingsDialog> {
  late final List<_ModelMappingDraft> _drafts;
  ClientModelCatalog? _clientCatalog;
  UpstreamModelCatalog? _upstreamCatalog;
  Object? _clientLoadError;
  Object? _upstreamLoadError;
  bool _clientLoading = false;
  bool _upstreamLoading = false;
  String? _validationError;

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _drafts = widget.initialMappings
        .map(
          (mapping) => _ModelMappingDraft(
            requested: mapping.requestedModel,
            upstream: mapping.upstreamModel,
            match: mapping.match,
          ),
        )
        .toList();
    if (_drafts.isEmpty) {
      _drafts.add(_ModelMappingDraft(requested: '', upstream: ''));
    }
    _clientCatalog = widget.controller.clientModelCatalog(
      widget.clientProtocol,
    );
    final accountId = widget.accountId;
    if (accountId != null) {
      _upstreamCatalog = widget.controller.upstreamModelCatalog(
        widget.endpointId,
        accountId,
      );
    }
    unawaited(_loadClient());
    if (accountId != null) unawaited(_loadUpstream());
  }

  Future<void> _loadClient({bool refresh = false}) async {
    setState(() {
      _clientLoading = true;
      _clientLoadError = null;
    });
    try {
      final catalog = await widget.controller.clientModels(
        widget.clientProtocol,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() => _clientCatalog = catalog);
    } catch (error) {
      if (!mounted) return;
      setState(() => _clientLoadError = error);
    } finally {
      if (mounted) setState(() => _clientLoading = false);
    }
  }

  Future<void> _loadUpstream({bool refresh = false}) async {
    final accountId = widget.accountId;
    if (accountId == null) return;
    setState(() {
      _upstreamLoading = true;
      _upstreamLoadError = null;
    });
    try {
      final catalog = await widget.controller.upstreamModels(
        widget.endpointId,
        accountId: accountId,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() => _upstreamCatalog = catalog);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _upstreamLoadError = error;
        _upstreamCatalog = null;
      });
    } finally {
      if (mounted) setState(() => _upstreamLoading = false);
    }
  }

  bool _validModelId(String value) {
    if (value.isEmpty || utf8.encode(value).length > 256) {
      return false;
    }
    return !RegExp(r'[\u0000-\u001f\u007f-\u009f\ufeff]').hasMatch(value);
  }

  String _loadErrorMessage(Object? error) {
    if (error is ControlProblem) {
      if (error.reasonCode == 'model_catalog_timeout') {
        return copy('environment.model.load_timeout');
      }
      if (error.reasonCode == 'model_catalog_authentication_rejected') {
        return copy('environment.model.authentication_rejected');
      }
      return copy.format('environment.model.load_problem', {
        'status': error.status,
        'code': error.reasonCode,
      });
    }
    return copy('environment.model.load_error');
  }

  void _save() {
    final mappings = <EnvironmentModelMapping>[];
    final requested = <(String, EnvironmentModelMatch)>{};
    for (final draft in _drafts) {
      final left = draft.requested;
      final right = draft.upstream;
      if (left.isEmpty && right.isEmpty) continue;
      if (draft.isGlob &&
          _validModelId(left) &&
          !isValidEnvironmentModelGlob(left)) {
        setState(
          () => _validationError = copy('environment.model.glob.invalid'),
        );
        return;
      }
      if (!_validModelId(left) || !_validModelId(right)) {
        setState(
          () => _validationError = copy('environment.model.mapping_invalid'),
        );
        return;
      }
      if (!requested.add((left, draft.match))) {
        setState(
          () => _validationError = copy('environment.model.mapping_duplicate'),
        );
        return;
      }
      mappings.add(
        EnvironmentModelMapping(
          requestedModel: left,
          upstreamModel: right,
          match: draft.match,
        ),
      );
    }
    if (mappings.where((mapping) => mapping.isGlob).length >
        maxEnvironmentRouteModelGlobs) {
      setState(
        () => _validationError = copy.format(
          'environment.model.glob.too_many',
          {'count': maxEnvironmentRouteModelGlobs},
        ),
      );
      return;
    }
    mappings.sort(compareEnvironmentModelMappings);
    Navigator.of(
      context,
    ).pop(List<EnvironmentModelMapping>.unmodifiable(mappings));
  }

  @override
  Widget build(BuildContext context) {
    final endpointName = widget.endpoint?.displayName ?? widget.endpointId;
    final endpointModelsUrl = widget.endpoint == null
        ? widget.endpointId
        : upstreamModelsUrl(widget.endpoint!.origin);
    final authHintKey =
        widget.endpoint != null &&
            isChatGPTCodexOrigin(widget.endpoint!.origin) &&
            widget.account?.kind == 'bearer_token'
        ? 'environment.model.auth_hint.chatgpt'
        : 'environment.model.auth_hint.${widget.account?.kind}';
    final accountAuthority = widget.account == null
        ? copy('environment.model.account_missing_authority')
        : copy.format('environment.model.account_authority', {
            'account': widget.account!.displayName,
            'kind': copy('routes.account.kind.${widget.account!.kind}'),
            'transport': copy(
              'routes.account.transport.${widget.account!.kind}',
            ),
          });
    final requestModels = (_clientCatalog?.models ?? const <ClientModel>[])
        .map(
          (model) => _CatalogModelChoice(
            id: model.id,
            label: model.displayName.isEmpty ? model.id : model.displayName,
            detail: model.canonicalId,
          ),
        )
        .toList(growable: false);
    final upstreamModels = (_upstreamCatalog?.models ?? const <UpstreamModel>[])
        .map(
          (model) => _CatalogModelChoice(
            id: model.id,
            label: model.displayName.isEmpty ? model.id : model.displayName,
            detail: model.ownedBy,
          ),
        )
        .toList(growable: false);
    final maximumHeight = math.min(
      660.0,
      MediaQuery.sizeOf(context).height - 48,
    );

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        key: const Key('environment-model-selector'),
        constraints: BoxConstraints(maxWidth: 760, maxHeight: maximumHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          copy('environment.model.dialog.title'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          copy.format('environment.model.dialog.scope', {
                            'endpoint': endpointName,
                          }),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: copy('common.dismiss'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 16),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final requestSource = _ModelCatalogSource(
                    key: const Key('environment-model-request-source'),
                    marker: 'A',
                    title: copy('environment.model.request_catalog'),
                    subtitle: 'models.dev · ${widget.clientProtocol}',
                    authority: copy('environment.model.request_authority'),
                    count: _clientCatalog?.models.length,
                    loading: _clientLoading,
                    failed: _clientLoadError != null,
                    onRefresh: () => unawaited(_loadClient(refresh: true)),
                    refreshLabel: copy('environment.model.refresh_client'),
                  );
                  final upstreamSource = _ModelCatalogSource(
                    key: const Key('environment-model-upstream-source'),
                    marker: 'B',
                    title: copy('environment.model.upstream_catalog'),
                    subtitle: endpointModelsUrl,
                    authority: accountAuthority,
                    count: _upstreamCatalog?.models.length,
                    loading: _upstreamLoading,
                    failed:
                        widget.accountId == null || _upstreamLoadError != null,
                    onRefresh: widget.accountId == null
                        ? null
                        : () => unawaited(_loadUpstream(refresh: true)),
                    refreshLabel: copy('environment.model.refresh_upstream'),
                  );
                  if (constraints.maxWidth < 520) {
                    return Column(
                      children: [
                        requestSource,
                        const SizedBox(height: 6),
                        upstreamSource,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: requestSource),
                      const SizedBox(width: 8),
                      Expanded(child: upstreamSource),
                    ],
                  );
                },
              ),
              const SizedBox(height: 6),
              Text(
                copy('environment.model.catalog_sources'),
                key: const Key('environment-model-catalog-explanation'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (_drafts.any((draft) => draft.isGlob)) ...[
                const SizedBox(height: 4),
                Text(
                  copy('environment.model.glob.detail'),
                  key: const Key('environment-model-glob-detail'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (_clientLoadError != null || _upstreamLoadError != null) ...[
                const SizedBox(height: 6),
                if (_clientLoadError != null)
                  _ModelLoadMessage(
                    label: copy('environment.model.client_load_error'),
                    detail: _loadErrorMessage(_clientLoadError),
                  ),
                if (_upstreamLoadError != null)
                  _ModelLoadMessage(
                    label: copy('environment.model.upstream_load_error'),
                    detail: _loadErrorMessage(_upstreamLoadError),
                  ),
                if (_upstreamLoadError != null && widget.account != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      '${copy(authHintKey)} ${copy('environment.model.manual_available')}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ] else if (widget.accountId == null) ...[
                const SizedBox(height: 6),
                _ModelLoadMessage(
                  label: copy('environment.model.account_required'),
                  detail: copy('environment.model.manual_available'),
                ),
              ],
              const SizedBox(height: 8),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: context.viberColors.divider),
                    borderRadius: ViberMetrics.surfaceRadius,
                  ),
                  child: ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      for (final entry in _drafts.indexed) ...[
                        _ModelMappingEditor(
                          key: ObjectKey(entry.$2),
                          index: entry.$1,
                          draft: entry.$2,
                          requestModels: requestModels,
                          upstreamModels: upstreamModels,
                          canRemove:
                              _drafts.length > 1 ||
                              entry.$2.requested.isNotEmpty ||
                              entry.$2.upstream.isNotEmpty,
                          onChanged: () {
                            // A pattern's friendly label follows its text.
                            if (_validationError != null || entry.$2.isGlob) {
                              setState(() => _validationError = null);
                            }
                          },
                          onMatchChanged: (match) {
                            setState(() {
                              entry.$2.match = match;
                              _validationError = null;
                            });
                          },
                          onRemove: () {
                            setState(() {
                              _drafts.remove(entry.$2);
                              if (_drafts.isEmpty) {
                                _drafts.add(
                                  _ModelMappingDraft(
                                    requested: '',
                                    upstream: '',
                                  ),
                                );
                              }
                              _validationError = null;
                            });
                          },
                          copy: copy,
                        ),
                        if (entry.$1 != _drafts.length - 1)
                          const SizedBox(height: 7),
                      ],
                      const SizedBox(height: 7),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const Key('environment-model-add'),
                          onPressed: () {
                            setState(() {
                              _drafts.add(
                                _ModelMappingDraft(requested: '', upstream: ''),
                              );
                              _validationError = null;
                            });
                          },
                          icon: const Icon(Icons.add, size: 14),
                          label: Text(copy('environment.model.add')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_validationError != null) ...[
                const SizedBox(height: 6),
                InlineNotice(message: _validationError!, error: true),
              ],
              const SizedBox(height: 9),
              Row(
                children: [
                  TextButton.icon(
                    key: const Key('environment-model-passthrough'),
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(const <EnvironmentModelMapping>[]),
                    icon: const Icon(Icons.sync_alt_rounded, size: 14),
                    label: Text(copy('environment.model.clear')),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(copy('common.cancel')),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    key: const Key('environment-model-save'),
                    onPressed: _save,
                    child: Text(copy('environment.model.save')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _ModelCatalogSource extends StatelessWidget {
  const _ModelCatalogSource({
    required this.marker,
    required this.title,
    required this.subtitle,
    required this.authority,
    required this.count,
    required this.loading,
    required this.failed,
    required this.onRefresh,
    required this.refreshLabel,
    super.key,
  });

  final String marker;
  final String title;
  final String subtitle;
  final String authority;
  final int? count;
  final bool loading;
  final bool failed;
  final VoidCallback? onRefresh;
  final String refreshLabel;

  @override
  Widget build(BuildContext context) {
    final stateColor = failed
        ? context.viberColors.danger
        : count != null
        ? context.viberColors.verified
        : context.viberColors.textMuted;
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 7, 5, 7),
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised.withValues(alpha: 0.45),
        border: Border.all(color: context.viberColors.divider),
        borderRadius: ViberMetrics.surfaceRadius,
      ),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.viberColors.route.withValues(alpha: 0.10),
              borderRadius: ViberMetrics.controlRadius,
            ),
            child: Text(
              marker,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: context.viberColors.route,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Tooltip(
              message: subtitle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (loading)
                        const SizedBox.square(
                          dimension: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.4),
                        )
                      else
                        Text(
                          count == null ? '—' : '$count',
                          style: Theme.of(
                            context,
                          ).textTheme.labelSmall?.copyWith(color: stateColor),
                        ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: monoStyle.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    authority,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: ViberMetrics.controlHeight,
            height: ViberMetrics.controlHeight,
            child: IconButton(
              tooltip: refreshLabel,
              onPressed: loading ? null : onRefresh,
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.refresh_rounded, size: 15),
            ),
          ),
        ],
      ),
    );
  }
}

final class _ModelLoadMessage extends StatelessWidget {
  const _ModelLoadMessage({required this.label, required this.detail});

  final String label;
  final String detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 13,
          color: context.viberColors.textMuted,
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label ',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                TextSpan(text: detail),
              ],
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    ),
  );
}

final class _CatalogModelChoice {
  const _CatalogModelChoice({
    required this.id,
    required this.label,
    required this.detail,
  });

  final String id;
  final String label;
  final String detail;
}

final class _ModelMappingEditor extends StatelessWidget {
  const _ModelMappingEditor({
    required this.index,
    required this.draft,
    required this.requestModels,
    required this.upstreamModels,
    required this.canRemove,
    required this.onChanged,
    required this.onMatchChanged,
    required this.onRemove,
    required this.copy,
    super.key,
  });

  final int index;
  final _ModelMappingDraft draft;
  final List<_CatalogModelChoice> requestModels;
  final List<_CatalogModelChoice> upstreamModels;
  final bool canRemove;
  final VoidCallback onChanged;
  final ValueChanged<EnvironmentModelMatch> onMatchChanged;
  final VoidCallback onRemove;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final requested = _CatalogModelField(
      fieldKey: Key('environment-model-requested-$index'),
      optionKeyPrefix: 'requested-$index',
      initialValue: draft.requested,
      label: copy('environment.model.requested'),
      hint: copy(
        draft.isGlob
            ? 'environment.model.glob.hint'
            : 'environment.model.requested_hint',
      ),
      options: requestModels,
      onChanged: (value) {
        draft.requested = value;
        onChanged();
      },
    );
    final globLabelKey = draft.isGlob
        ? _modelGlobLabelKey(draft.requested)
        : null;
    final upstream = _CatalogModelField(
      fieldKey: Key('environment-model-upstream-$index'),
      optionKeyPrefix: 'upstream-$index',
      initialValue: draft.upstream,
      label: copy('environment.model.upstream'),
      hint: copy('environment.model.upstream_hint'),
      options: upstreamModels,
      onChanged: (value) {
        draft.upstream = value;
        onChanged();
      },
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 6, 5, 8),
      decoration: BoxDecoration(
        color: context.viberColors.panelRaised.withValues(alpha: 0.34),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    copy.format('environment.model.mapping', {
                      'index': index + 1,
                    }),
                    if (globLabelKey != null) copy(globLabelKey),
                  ].join(' · '),
                  key: Key('environment-model-mapping-label-$index'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              const SizedBox(width: 6),
              SegmentedButton<EnvironmentModelMatch>(
                key: Key('environment-model-match-$index'),
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  ButtonSegment(
                    value: EnvironmentModelMatch.exact,
                    label: Text(
                      copy('environment.model.match.exact'),
                      key: Key('environment-model-match-$index-exact'),
                      softWrap: false,
                    ),
                  ),
                  ButtonSegment(
                    value: EnvironmentModelMatch.glob,
                    label: Text(
                      copy('environment.model.match.glob'),
                      key: Key('environment-model-match-$index-glob'),
                      softWrap: false,
                    ),
                  ),
                ],
                selected: {draft.match},
                onSelectionChanged: (value) => onMatchChanged(value.single),
              ),
              const SizedBox(width: 2),
              SizedBox(
                width: ViberMetrics.controlHeight,
                height: ViberMetrics.controlHeight,
                child: IconButton(
                  key: Key('environment-model-remove-$index'),
                  tooltip: copy('environment.model.remove'),
                  onPressed: canRemove ? onRemove : null,
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.close_rounded, size: 14),
                ),
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 490) {
                return Column(
                  children: [
                    requested,
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Icon(
                        Icons.arrow_downward_rounded,
                        size: 14,
                        color: context.viberColors.route,
                      ),
                    ),
                    upstream,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: requested),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 15,
                      color: context.viberColors.route,
                    ),
                  ),
                  Expanded(child: upstream),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

final class _CatalogModelField extends StatefulWidget {
  const _CatalogModelField({
    required this.fieldKey,
    required this.optionKeyPrefix,
    required this.initialValue,
    required this.label,
    required this.hint,
    required this.options,
    required this.onChanged,
  });

  final Key fieldKey;
  final String optionKeyPrefix;
  final String initialValue;
  final String label;
  final String hint;
  final List<_CatalogModelChoice> options;
  final ValueChanged<String> onChanged;

  @override
  State<_CatalogModelField> createState() => _CatalogModelFieldState();
}

final class _CatalogModelFieldState extends State<_CatalogModelField> {
  late final _CatalogEditingController _controller;
  FocusNode _focusNode = FocusNode();
  int _catalogRevision = 0;

  @override
  void initState() {
    super.initState();
    _controller = _CatalogEditingController(text: widget.initialValue);
  }

  @override
  void didUpdateWidget(covariant _CatalogModelField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.options;
    final current = widget.options;
    if (old.length == current.length &&
        old.indexed.every(
          (entry) =>
              entry.$2.id == current[entry.$1].id &&
              entry.$2.label == current[entry.$1].label &&
              entry.$2.detail == current[entry.$1].detail,
        )) {
      return;
    }
    // RawAutocomplete caches suggestions by field text, not catalog contents.
    // Recreate that cache after discovery/refresh, then seed it from the current
    // editing value once its listener is attached. Preserve text and selection,
    // and transfer focus to the fresh field without generating an input edit.
    final previousFocus = _focusNode;
    final restoreFocus = previousFocus.hasFocus;
    _focusNode = FocusNode();
    _catalogRevision += 1;
    final revision = _catalogRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      previousFocus.dispose();
      if (mounted && revision == _catalogRevision && restoreFocus) {
        _focusNode.requestFocus();
        _controller.catalogChanged();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Autocomplete<_CatalogModelChoice>(
    key: ValueKey(_catalogRevision),
    textEditingController: _controller,
    focusNode: _focusNode,
    displayStringForOption: (option) => option.id,
    optionsBuilder: (value) {
      final query = value.text.trim().toLowerCase();
      return widget.options
          .where(
            (option) =>
                query.isEmpty ||
                option.id.toLowerCase().contains(query) ||
                option.label.toLowerCase().contains(query) ||
                option.detail.toLowerCase().contains(query),
          )
          .take(80);
    },
    onSelected: (option) => widget.onChanged(option.id),
    fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
        CompactLabeledControl(
          label: widget.label,
          child: TextField(
            key: widget.fieldKey,
            controller: controller,
            focusNode: focusNode,
            // Automatic select-all on focus would overwrite the search prefix
            // with the next keystroke after an asynchronous catalog refresh.
            selectAllOnFocus: false,
            onChanged: widget.onChanged,
            onSubmitted: (_) => onSubmitted(),
            style: monoStyle,
            decoration: InputDecoration(hintText: widget.hint),
          ),
        ),
    optionsViewBuilder: (context, onSelected, visibleOptions) {
      final values = visibleOptions.toList(growable: false);
      return Align(
        alignment: Alignment.topLeft,
        child: Material(
          color: context.viberColors.panel,
          elevation: 8,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: context.viberColors.divider),
            borderRadius: ViberMetrics.surfaceRadius,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.min(360.0, MediaQuery.sizeOf(context).width - 48),
              maxHeight: 230,
            ),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 3),
              shrinkWrap: true,
              itemCount: values.length,
              itemBuilder: (context, index) {
                final option = values[index];
                return InkWell(
                  key: Key(
                    'environment-model-${widget.optionKeyPrefix}-option-${option.id}',
                  ),
                  onTap: () => onSelected(option),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          option.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (option.id != option.label)
                          Text(
                            option.id,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: monoStyle.copyWith(
                              color: context.viberColors.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

final class _CatalogEditingController extends TextEditingController {
  _CatalogEditingController({super.text});

  // A new suggestion catalog is a dependency change even when the editing
  // value is identical. Only notify after the fresh Autocomplete has mounted.
  void catalogChanged() => notifyListeners();
}

final class _RouteEditorAuthority extends StatelessWidget {
  const _RouteEditorAuthority({
    required this.route,
    required this.endpoint,
    required this.copy,
  });

  final EnvironmentRoute route;
  final UpstreamEndpoint? endpoint;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.arrow_forward,
              size: 13,
              color: context.viberColors.route,
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                endpoint?.displayName ?? route.endpointId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          route.endpointOrigin.toString(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: monoStyle,
        ),
        Text(
          '${route.id} · ${_localizedCopy(copy, 'routes.protocol', route.backendProtocol)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: monoStyle.copyWith(color: context.viberColors.textFaint),
        ),
      ],
    );
  }
}

final class _EnvironmentImpactReview extends StatelessWidget {
  const _EnvironmentImpactReview({
    required this.impact,
    required this.draft,
    required this.endpoints,
    required this.accounts,
    required this.copy,
  });

  final EnvironmentImpact impact;
  final EnvironmentDraft draft;
  final List<UpstreamEndpoint> endpoints;
  final List<ProviderAccount> accounts;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final captures = impact.continuingCaptures;
    final candidate = draft.candidate;
    return Semantics(
      liveRegion: true,
      container: true,
      label: copy('environment.impact.title'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  copy('environment.impact.title'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              StatusPill(
                label: copy('environment.impact.future_only'),
                color: context.viberColors.route,
                icon: Icons.schedule,
              ),
            ],
          ),
          const SizedBox(height: 13),
          _EditorSectionLabel(label: copy('environment.impact.summary')),
          const SizedBox(height: 5),
          Text(
            environmentDisplayName(candidate, copy),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          SelectableText(
            '${candidate.id} · r${candidate.revision} · ${copy('environment.state.${candidate.state}')}',
            style: monoStyle.copyWith(color: context.viberColors.textMuted),
          ),
          const SizedBox(height: 6),
          Text(
            '${copy('environment.recording.mode')}: ${copy('environment.recording.${candidate.contentRecording.mode}')}'
            '${candidate.contentRecording.mode == 'off' ? '' : ' · ${candidate.contentRecording.retentionDays} ${copy('environment.recording.days')}'}'
            '  ·  ${copy('environment.policy.tool_mode')}: ${copy('environment.policy.${candidate.policySet.toolMode}')}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Text(
            copy(
              candidate.clientToolAccessEnabled
                  ? 'environment.client_tools.on'
                  : 'environment.client_tools.off',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 9),
          if (candidate.clientEndpoints.isEmpty)
            Text(
              copy('environment.edit.routes.empty'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final endpoint in candidate.clientEndpoints)
              _ClientEndpointPlan(
                clientEndpoint: endpoint,
                endpoints: endpoints,
                accounts: accounts,
                copy: copy,
              ),
          const SizedBox(height: 12),
          Divider(height: 1, color: context.viberColors.divider),
          const SizedBox(height: 12),
          Text(
            copy('environment.impact.description'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 13),
          _EditorSectionLabel(
            label: copy.format('environment.impact.continuing', {
              'count': captures.length,
            }),
          ),
          const SizedBox(height: 5),
          if (captures.isEmpty)
            Text(
              copy('environment.impact.none'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: context.viberColors.divider),
                borderRadius: ViberMetrics.surfaceRadius,
              ),
              child: Column(
                children: [
                  for (final capture in captures.take(12))
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: context.viberColors.dividerSoft,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            capture.captureKind == 'managed_run'
                                ? Icons.terminal
                                : Icons.link,
                            size: 13,
                            color: context.viberColors.textMuted,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              capture.captureId,
                              overflow: TextOverflow.ellipsis,
                              style: monoStyle.copyWith(
                                color: context.viberColors.text,
                              ),
                            ),
                          ),
                          Text(
                            copy('environment.impact.unchanged'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  if (captures.length > 12)
                    Padding(
                      padding: const EdgeInsets.all(7),
                      child: Text(
                        copy.format('environment.impact.more', {
                          'count': captures.length - 12,
                        }),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _localizedCopy(AppCopy copy, String family, String value) {
  final key = '$family.$value';
  return copy.maybe(key) ?? value;
}
