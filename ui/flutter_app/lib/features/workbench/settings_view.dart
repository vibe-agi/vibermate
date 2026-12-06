import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/runtime_storage.dart';
import '../../core/bootstrap/terminal_command.dart';
import '../../core/bootstrap/transparent_capture.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import '../../core/api/product_update_api.dart';
import 'acp_setup.dart';
import 'runtime_root_ca_panel.dart';
import '../../core/api/control_api.dart' show ControlProblem;
import '../../core/api/control_models.dart';
import 'deletion_dialog.dart';
import 'launch_command.dart';
import 'setup_guide.dart' show SetupFactsWatcher, setupRootTrusted;
import 'runtime_connection_guide.dart';
import 'server_deployment_guide.dart';
import 'workbench_controller.dart';
import 'routing_set_name.dart';

export 'network_exits_view.dart' show NetworkExitsPane, NetworkExitsView;

final class SettingsView extends StatelessWidget {
  const SettingsView({required this.controller, required this.copy, super.key});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final destinations = controller.settingsDestinations;
    return LayoutBuilder(
      builder: (context, viewport) {
        final wide = viewport.maxWidth >= 1000;
        final panes = TabBarView(
          physics: wide ? const NeverScrollableScrollPhysics() : null,
          children: [
            for (final destination in destinations)
              switch (destination) {
                SettingsDestination.preferences => _GeneralSettingsPane(
                  controller: controller,
                  copy: copy,
                  showHeader: wide,
                ),
                SettingsDestination.access => _AccessSettingsPane(
                  controller: controller,
                  copy: copy,
                  showHeader: wide,
                ),
                SettingsDestination.users => _UsersSettingsPane(
                  controller: controller,
                  copy: copy,
                  showHeader: wide,
                ),
                SettingsDestination.safety => _SafetyDataSettingsPane(
                  controller: controller,
                  copy: copy,
                  showHeader: wide,
                ),
              },
          ],
        );
        final activeDestination = destinations[controller.settingsTab];
        final (activeTitle, activeDetail) = _settingsDestinationHelp(
          copy,
          controller,
          activeDestination,
        );
        final draftDestinations = controller.settingsDestinationsWithDrafts;
        return DefaultTabController(
          key: ValueKey('settings-tab-${controller.settingsTab}'),
          length: destinations.length,
          initialIndex: controller.settingsTab,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PageHeading(
                title: copy('settings.title'),
                help: copy(
                  controller.serverManagement
                      ? 'settings.subtitle.server'
                      : 'settings.subtitle',
                ),
                copy: copy,
              ),
              if (!wide)
                Material(
                  color: context.viberColors.panel,
                  child: LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth < 600
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Semantics(
                                    label: copy('settings.section'),
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<SettingsDestination>(
                                        key: const Key(
                                          'settings-section-picker',
                                        ),
                                        isExpanded: true,
                                        value: activeDestination,
                                        items: [
                                          for (final destination
                                              in destinations)
                                            DropdownMenuItem(
                                              key: Key(
                                                'settings-option-${destination.name}',
                                              ),
                                              value: destination,
                                              child: _SettingsDestinationOption(
                                                destination: destination,
                                                label:
                                                    _settingsDestinationLabel(
                                                      copy,
                                                      destination,
                                                    ),
                                                hasDraft: draftDestinations
                                                    .contains(destination),
                                                copy: copy,
                                              ),
                                            ),
                                        ],
                                        onChanged: (destination) {
                                          if (destination != null) {
                                            controller.selectSettingsTab(
                                              destinations.indexOf(destination),
                                            );
                                          }
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                ContextHelpButton(
                                  key: const Key('settings-section-help'),
                                  title: activeTitle,
                                  message: activeDetail,
                                  copy: copy,
                                ),
                              ],
                            ),
                          )
                        : Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: TabBar(
                                    isScrollable: true,
                                    tabAlignment: TabAlignment.start,
                                    dividerHeight: 0,
                                    onTap: controller.selectSettingsTab,
                                    tabs: <Widget>[
                                      for (final destination in destinations)
                                        switch (destination) {
                                          SettingsDestination.preferences =>
                                            _SettingsTab(
                                              key: const Key(
                                                'settings-tab-general',
                                              ),
                                              icon: Icons.tune,
                                              label: copy(
                                                'settings.tab.preferences',
                                              ),
                                              hasDraft: draftDestinations
                                                  .contains(destination),
                                              copy: copy,
                                            ),
                                          SettingsDestination.access =>
                                            _SettingsTab(
                                              key: const Key(
                                                'settings-tab-access',
                                              ),
                                              icon: Icons.link,
                                              label: copy(
                                                'settings.tab.access',
                                              ),
                                              hasDraft: draftDestinations
                                                  .contains(destination),
                                              copy: copy,
                                            ),
                                          SettingsDestination.users =>
                                            _SettingsTab(
                                              key: const Key(
                                                'settings-tab-users',
                                              ),
                                              icon: Icons.group_outlined,
                                              label: copy('settings.tab.users'),
                                              hasDraft: draftDestinations
                                                  .contains(destination),
                                              copy: copy,
                                            ),
                                          SettingsDestination.safety =>
                                            _SettingsTab(
                                              key: const Key(
                                                'settings-tab-safety',
                                              ),
                                              icon: Icons.shield_outlined,
                                              label: copy(
                                                'settings.tab.safety',
                                              ),
                                              hasDraft: draftDestinations
                                                  .contains(destination),
                                              copy: copy,
                                            ),
                                        },
                                    ],
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: ContextHelpButton(
                                  key: const Key('settings-section-help'),
                                  title: activeTitle,
                                  message: activeDetail,
                                  copy: copy,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              const Divider(height: 1),
              if (controller.inventoryNotice case final notice?)
                if (copy.maybe('notice.inventory.$notice') case final text?)
                  InlineNotice(
                    message: text,
                    onDismiss: controller.clearInventoryNotice,
                    dismissLabel: copy('common.dismiss'),
                  ),
              Expanded(
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 264,
                            child: _SettingsSectionList(
                              destinations: destinations,
                              selected: controller.settingsTab,
                              draftDestinations: draftDestinations,
                              copy: copy,
                              onSelect: controller.selectSettingsTab,
                            ),
                          ),
                          Expanded(child: panes),
                        ],
                      )
                    : panes,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Settings sections as a list beside the content on wide windows, each with
/// one line saying what it holds.
final class _SettingsSectionList extends StatelessWidget {
  const _SettingsSectionList({
    required this.destinations,
    required this.selected,
    required this.draftDestinations,
    required this.copy,
    required this.onSelect,
  });

  final List<SettingsDestination> destinations;
  final int selected;
  final Set<SettingsDestination> draftDestinations;
  final AppCopy copy;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 14, 8, 14),
      children: [
        for (final (index, destination) in destinations.indexed)
          Builder(
            builder: (context) {
              final label = _settingsDestinationLabel(copy, destination);
              final hasDraft = draftDestinations.contains(destination);
              return Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Semantics(
                  button: true,
                  selected: index == selected,
                  label: hasDraft
                      ? copy.format('nav.unsaved', {'page': label})
                      : null,
                  child: Material(
                    color: index == selected
                        ? colors.panelRaised
                        : Colors.transparent,
                    borderRadius: ViberMetrics.controlRadius,
                    child: InkWell(
                      key: Key('settings-tab-${_settingsTabKey(destination)}'),
                      borderRadius: ViberMetrics.controlRadius,
                      onTap: () => onSelect(index),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    label,
                                    style: theme.bodyMedium?.copyWith(
                                      fontWeight: index == selected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (hasDraft) ...[
                                  const SizedBox(width: ViberSpacing.sm),
                                  _SettingsUnsavedDot(destination: destination),
                                ],
                              ],
                            ),
                            Text(
                              copy(
                                'settings.section_detail.${_settingsTabKey(destination)}',
                              ),
                              style: theme.bodySmall?.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

final class _SettingsUnsavedDot extends StatelessWidget {
  const _SettingsUnsavedDot({required this.destination});

  final SettingsDestination destination;

  @override
  Widget build(BuildContext context) => Container(
    key: Key('settings-unsaved-dot-${_settingsTabKey(destination)}'),
    width: 7,
    height: 7,
    decoration: BoxDecoration(
      color: context.viberColors.warning,
      shape: BoxShape.circle,
    ),
  );
}

final class _SettingsDestinationOption extends StatelessWidget {
  const _SettingsDestinationOption({
    required this.destination,
    required this.label,
    required this.hasDraft,
    required this.copy,
  });

  final SettingsDestination destination;
  final String label;
  final bool hasDraft;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => Semantics(
    label: hasDraft ? copy.format('nav.unsaved', {'page': label}) : null,
    child: Row(
      children: [
        Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
        if (hasDraft) ...[
          const SizedBox(width: ViberSpacing.sm),
          _SettingsUnsavedDot(destination: destination),
        ],
      ],
    ),
  );
}

String _settingsTabKey(SettingsDestination destination) =>
    switch (destination) {
      SettingsDestination.preferences => 'general',
      SettingsDestination.access => 'access',
      SettingsDestination.users => 'users',
      SettingsDestination.safety => 'safety',
    };

String _settingsDestinationLabel(
  AppCopy copy,
  SettingsDestination destination,
) => copy(switch (destination) {
  SettingsDestination.preferences => 'settings.tab.preferences',
  SettingsDestination.access => 'settings.tab.access',
  SettingsDestination.users => 'settings.tab.users',
  SettingsDestination.safety => 'settings.tab.safety',
});

(String, String) _settingsDestinationHelp(
  AppCopy copy,
  WorkbenchController controller,
  SettingsDestination destination,
) => switch (destination) {
  SettingsDestination.preferences => (
    copy('settings.preferences.title'),
    copy('settings.preferences.detail'),
  ),
  SettingsDestination.access => (
    copy('settings.access.title'),
    copy(
      controller.terminalManagement
          ? 'settings.access.detail.local'
          : 'settings.access.detail.server',
    ),
  ),
  SettingsDestination.users => (
    copy('settings.tab.users'),
    copy('server.users.description'),
  ),
  SettingsDestination.safety => (
    copy('settings.safety.title'),
    copy('settings.safety.detail'),
  ),
};

final class _SettingsTab extends StatelessWidget {
  const _SettingsTab({
    required this.icon,
    required this.label,
    required this.copy,
    this.hasDraft = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final AppCopy copy;
  final bool hasDraft;

  @override
  Widget build(BuildContext context) => Tab(
    height: ViberMetrics.toolbarHeight,
    child: Semantics(
      label: hasDraft ? copy.format('nav.unsaved', {'page': label}) : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15),
          const SizedBox(width: 6),
          Text(label),
          if (hasDraft) ...[
            const SizedBox(width: 6),
            Container(
              key: const Key('settings-tab-unsaved-dot'),
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: context.viberColors.warning,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

final class _SettingsPaneLayout extends StatelessWidget {
  const _SettingsPaneLayout({
    required this.scrollKey,
    required this.children,
    this.header,
  });

  final Key scrollKey;
  final Widget? header;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    key: scrollKey,
    padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
    children: [
      Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (header case final heading?) ...[
                heading,
                const SizedBox(height: 10),
                Divider(height: 1, color: context.viberColors.dividerSoft),
                const SizedBox(height: 6),
              ],
              ...children,
            ],
          ),
        ),
      ),
    ],
  );
}

final class _SettingsPaneHeader extends StatelessWidget {
  const _SettingsPaneHeader({
    required this.icon,
    required this.title,
    required this.detail,
    required this.copy,
  });

  final IconData icon;
  final String title;
  final String detail;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => ContextHelpHeading(
    title: title,
    message: detail,
    copy: copy,
    style: Theme.of(
      context,
    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
  );
}

/// One shared section header across every Settings pane: 17 px route-colored
/// icon, titleSmall w600 title, optional (i) help, optional StatusPill,
/// right-aligned actions, and one optional muted description line below.
final class _SettingsSectionHeader extends StatelessWidget {
  const _SettingsSectionHeader({
    required this.icon,
    required this.title,
    this.iconColor,
    this.help,
    this.copy,
    this.status,
    this.trailing = const <Widget>[],
    this.detail,
  });

  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? help;
  final AppCopy? copy;
  final Widget? status;
  final List<Widget> trailing;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final titleStyle = Theme.of(
      context,
    ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600);
    final headingRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(icon, size: 17, color: iconColor ?? colors.route),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title, style: titleStyle),
              if (help != null && copy != null)
                ContextHelpButton(title: title, message: help!, copy: copy!),
              ?status,
            ],
          ),
        ),
        for (final action in trailing) ...[const SizedBox(width: 6), action],
      ],
    );
    if (detail == null) return headingRow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        headingRow,
        const SizedBox(height: 3),
        Text(
          detail!,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
        ),
      ],
    );
  }
}

final class _SettingsSurface extends StatelessWidget {
  const _SettingsSurface({
    required this.child,
    this.topBorder = true,
    super.key,
  });

  final Widget child;
  final bool topBorder;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: topBorder
          ? Border(top: BorderSide(color: context.viberColors.dividerSoft))
          : null,
    ),
    child: Padding(
      padding: EdgeInsets.only(top: topBorder ? 14 : 6, bottom: 14),
      child: child,
    ),
  );
}

final class _GeneralSettingsPane extends StatelessWidget {
  const _GeneralSettingsPane({
    required this.controller,
    required this.copy,
    this.showHeader = true,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool showHeader;

  @override
  Widget build(BuildContext context) => _SettingsPaneLayout(
    scrollKey: const Key('settings-scroll'),
    header: showHeader
        ? _SettingsPaneHeader(
            icon: Icons.tune,
            title: copy('settings.preferences.title'),
            detail: copy('settings.preferences.detail'),
            copy: copy,
          )
        : null,
    children: [
      if (controller.preferenceWarning case final warning?) ...[
        InlineNotice(
          key: const Key('preferences-warning'),
          message: copy(warning),
          error: true,
        ),
        const SizedBox(height: 10),
      ],
      _SettingsSurface(
        topBorder: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 28,
              runSpacing: 12,
              children: [
                _PreferenceControl(
                  label: copy('settings.appearance'),
                  child: CompactSegmentedControl<WorkbenchTheme>(
                    key: const Key('settings-theme'),
                    segments: [
                      CompactSegment(
                        value: WorkbenchTheme.system,
                        label: copy('settings.auto'),
                      ),
                      CompactSegment(
                        value: WorkbenchTheme.light,
                        label: copy('settings.light'),
                      ),
                      CompactSegment(
                        value: WorkbenchTheme.dark,
                        label: copy('settings.dark'),
                      ),
                    ],
                    minSegmentWidth: 42,
                    expanded: true,
                    selected: controller.theme,
                    onSelected: controller.setTheme,
                  ),
                ),
                _PreferenceControl(
                  label: copy('settings.language'),
                  child: CompactSegmentedControl<AppLanguage>(
                    key: const Key('settings-language'),
                    segments: [
                      CompactSegment(
                        value: AppLanguage.english,
                        label: copy('settings.english'),
                      ),
                      CompactSegment(
                        value: AppLanguage.simplifiedChinese,
                        label: copy('settings.chinese'),
                      ),
                    ],
                    expanded: true,
                    selected: controller.language,
                    onSelected: controller.setLanguage,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy('settings.preferences.notify_approvals'),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        copy('settings.preferences.notify_approvals.detail'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Semantics(
                  label: copy('settings.preferences.notify_approvals'),
                  child: CompactSwitch(
                    switchKey: const Key('settings-notify-approvals'),
                    value: controller.notifyApprovals,
                    onChanged: controller.setNotifyApprovals,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _SettingsSurface(
        child: _SettingsSectionHeader(
          icon: Icons.memory,
          title: copy('settings.runtime'),
          detail: controller.previewMode
              ? copy('settings.preview')
              : controller.serverManagement
              ? copy.format('settings.remote', {
                  'target': controller.runtimeConnectTarget,
                })
              : copy('settings.live'),
        ),
      ),
      const SizedBox(height: 12),
      // Transparent capture is a way to launch agents, so it lives on
      // Access and launch wherever that page exists.
      if (controller.transparentCapture case final capture?
          when !controller.accessSettingsAvailable) ...[
        _TransparentCapturePanel(controller: capture, copy: copy),
        const SizedBox(height: 12),
      ],
      _ProductUpdatePanel(controller: controller, copy: copy),
    ],
  );
}

final class _TransparentCapturePanel extends StatelessWidget {
  const _TransparentCapturePanel({
    required this.controller,
    required this.copy,
  });

  final TransparentCaptureController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => _SettingsSurface(
    key: const Key('transparent-capture-panel'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingsSectionHeader(
          icon: Icons.hub_outlined,
          title: copy('settings.transparent_capture.title'),
          detail: copy('settings.transparent_capture.detail'),
          trailing: [
            Semantics(
              label: copy('settings.transparent_capture.title'),
              child: Switch(
                key: const Key('transparent-capture-toggle'),
                value: controller.enabled,
                onChanged:
                    controller.busy ||
                        (!controller.enabled && !controller.canEnable)
                    ? null
                    : controller.setEnabled,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          copy('settings.transparent_capture.state.${controller.state}'),
          key: const Key('transparent-capture-state'),
          style: Theme.of(context).textTheme.labelMedium,
        ),
        if (controller.error case final error?) ...[
          const SizedBox(height: 8),
          InlineNotice(message: error, error: true),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('transparent-capture-system-settings'),
          onPressed: controller.busy ? null : controller.openSystemSettings,
          icon: const Icon(Icons.open_in_new, size: 14),
          label: Text(copy('settings.transparent_capture.system_settings')),
        ),
      ],
    ),
  );
}

final class _ProductUpdatePanel extends StatelessWidget {
  const _ProductUpdatePanel({required this.controller, required this.copy});

  static final _releases = Uri.https(
    'github.com',
    '/vibe-agi/vibermate/releases',
  );
  static const _brewCommand = 'brew upgrade --cask vibe-agi/tap/vibermate';

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final update = controller.productUpdate;
    final runtimeBuild = controller.data?.status.productBuild ?? '—';
    final terminalBuild = controller.terminalCommand?.installedBuild;
    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.system_update_alt,
          size: 17,
          color: context.viberColors.route,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy('updates.title'),
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 3),
              Text(
                copy('updates.detail'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final check = OutlinedButton.icon(
      key: const Key('product-update-check'),
      onPressed: controller.productUpdateLoading
          ? null
          : () => unawaited(controller.checkProductUpdate()),
      icon: controller.productUpdateLoading
          ? const CompactProgressIndicator()
          : const Icon(Icons.refresh, size: 15),
      label: Text(copy('updates.check')),
    );
    return _SettingsSurface(
      key: const Key('product-update-panel'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth < 520
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      heading,
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerLeft, child: check),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: heading),
                      const SizedBox(width: 12),
                      check,
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _UpdateBuildFact(
                label: copy('updates.app'),
                value: controller.appProductBuild,
              ),
              _UpdateBuildFact(
                label: copy('updates.runtime'),
                value: runtimeBuild,
              ),
              if (terminalBuild != null)
                _UpdateBuildFact(
                  label: copy('updates.terminal'),
                  value: terminalBuild,
                ),
              if (controller.data?.status.instanceId.trim()
                  case final instanceId? when instanceId.isNotEmpty)
                _CopyableBuildFact(
                  key: const Key('updates-instance-id'),
                  copyButtonKey: const Key('updates-instance-id-copy'),
                  label: copy('updates.instance_id'),
                  value: instanceId,
                  copyTooltip: copy.format('common.copy', {
                    'field': copy('updates.instance_id'),
                  }),
                  copiedLabel: copy('common.copied'),
                ),
            ],
          ),
          if (controller.runtimeBuildMismatch ||
              controller.terminalBuildMismatch) ...[
            const SizedBox(height: 9),
            InlineNotice(message: copy('updates.mismatch_detail'), error: true),
          ],
          if (update != null) ...[
            const SizedBox(height: 9),
            if (update.state == ProductUpdateState.unavailable)
              InlineNotice(message: copy('updates.unavailable'))
            else
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    copy(
                      update.state == ProductUpdateState.available
                          ? 'updates.available'
                          : 'updates.current',
                    ),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: update.state == ProductUpdateState.available
                          ? context.viberColors.warning
                          : context.viberColors.verified,
                    ),
                  ),
                  Text(
                    [
                      if (update.availableVersion != null)
                        update.availableVersion!,
                      if (update.releaseName != null) update.releaseName!,
                    ].join(' · '),
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Text(
              copy(switch (update.channel) {
                ProductInstallChannel.homebrew => 'updates.guide.homebrew',
                ProductInstallChannel.webServer => 'updates.guide.server',
                ProductInstallChannel.manual => 'updates.guide.manual',
              }),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 7),
            Wrap(
              spacing: 8,
              runSpacing: 7,
              children: [
                if (update.channel == ProductInstallChannel.homebrew)
                  FilledButton.icon(
                    key: const Key('product-update-copy-brew'),
                    onPressed: () => unawaited(
                      Clipboard.setData(
                        const ClipboardData(text: _brewCommand),
                      ),
                    ),
                    icon: const Icon(Icons.copy, size: 14),
                    label: Text(copy('updates.copy_brew')),
                  ),
                OutlinedButton.icon(
                  key: const Key('product-update-open-release'),
                  onPressed: () => unawaited(
                    launchUrl(
                      update.releaseUrl ?? _releases,
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 14),
                  label: Text(copy('updates.release_notes')),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            copy('updates.no_auto_install'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

final class _UpdateBuildFact extends StatelessWidget {
  const _UpdateBuildFact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: '$label  '),
        TextSpan(text: value, style: monoStyle),
      ],
    ),
    style: Theme.of(context).textTheme.bodySmall,
  );
}

final class _CopyableBuildFact extends StatefulWidget {
  const _CopyableBuildFact({
    required this.label,
    required this.value,
    required this.copyTooltip,
    required this.copiedLabel,
    this.copyButtonKey,
    super.key,
  });

  final String label;
  final String value;
  final String copyTooltip;
  final String copiedLabel;
  final Key? copyButtonKey;

  @override
  State<_CopyableBuildFact> createState() => _CopyableBuildFactState();
}

final class _CopyableBuildFactState extends State<_CopyableBuildFact> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.value));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${widget.label}  '),
                TextSpan(text: widget.value, style: monoStyle),
              ],
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(width: 2),
        Tooltip(
          message: _copied ? widget.copiedLabel : widget.copyTooltip,
          child: IconButton(
            key: widget.copyButtonKey,
            onPressed: () => unawaited(_copy()),
            icon: Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 13,
              color: _copied ? colors.verified : colors.textMuted,
            ),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ],
    );
  }
}

final class _AccessSettingsPane extends StatefulWidget {
  const _AccessSettingsPane({
    required this.controller,
    required this.copy,
    this.showHeader = true,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool showHeader;

  @override
  State<_AccessSettingsPane> createState() => _AccessSettingsPaneState();
}

final class _AccessSettingsPaneState extends State<_AccessSettingsPane> {
  final _terminalKey = GlobalKey();
  final _remoteKey = GlobalKey();

  WorkbenchController get controller => widget.controller;
  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _scrollToFocus();
  }

  @override
  void didUpdateWidget(covariant _AccessSettingsPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scrollToFocus();
  }

  /// A link into this page names what it is for; bring that into view once
  /// the page has been laid out.
  void _scrollToFocus() {
    final focus = controller.takeAccessFocus();
    if (focus == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = switch (focus) {
        AccessFocus.terminal => _terminalKey,
        AccessFocus.remote => _remoteKey,
      };
      final context = target.currentContext;
      if (!mounted || context == null) return;
      // Scroll only as far as needed: a card already on screen stays put.
      unawaited(
        Scrollable.ensureVisible(
          context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ).then(
          (_) => context.mounted
              ? Scrollable.ensureVisible(
                  context,
                  alignmentPolicy:
                      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                )
              : null,
        ),
      );
    });
  }

  // On this Mac, showing the page or returning to the window rechecks the
  // Terminal command, whether Terminal finds it, and the certificate.
  @override
  Widget build(BuildContext context) => controller.terminalManagement
      ? SetupFactsWatcher(controller: controller, child: _localPane(context))
      : _serverPane(context);

  Widget _header() => _SettingsPaneHeader(
    icon: Icons.link,
    title: copy('settings.access.title'),
    detail: copy(
      controller.terminalManagement
          ? 'settings.access.detail.local'
          : 'settings.access.detail.server',
    ),
    copy: copy,
  );

  Widget _showGuide() => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      key: const Key('settings-show-setup-guide'),
      onPressed: controller.showSetupGuide,
      icon: const Icon(Icons.checklist, size: 15),
      label: Text(copy('setup.show')),
    ),
  );

  Widget _editorGuide() => ACPSetupGuide(
    copy: copy,
    program:
        controller.terminalCommand?.targetPath ?? '/absolute/path/to/vibermate',
    serverURL: controller.terminalManagement ? '' : controller.runtimeServerURL,
  );

  /// The Mac app: starting Claude Code or Codex first, then the optional
  /// ways, each folded away, and the listener details last.
  Widget _localPane(BuildContext context) {
    final access = controller.runtimeStatus?.networkAccess;
    final remote =
        controller.serverManagement || controller.webPrincipal != null;
    final rootTrusted = setupRootTrusted(controller);
    // Shown while this Mac does not trust the certificate, and kept, ticked,
    // once it came to trust it in this app session, so trusting it here is
    // confirmed in place instead of the step vanishing.
    final trustStep =
        rootTrusted == false ||
        (rootTrusted == true && controller.rootTrustedHere);
    // This Mac's Server listens on this Mac only: a browser here can open
    // it, another computer cannot.
    final browserOnly =
        controller.connectionGuide.security ==
        ServerConnectionSecurity.loopbackHttp;
    return _SettingsPaneLayout(
      scrollKey: const Key('settings-access-scroll'),
      header: widget.showHeader ? _header() : null,
      children: [
        _showGuide(),
        const SizedBox(height: 8),
        _AccessSectionTitle(
          key: const Key('access-start'),
          title: copy('terminal.run.title'),
          detail: copy('terminal.run.detail'),
        ),
        const SizedBox(height: 10),
        _AccessStep(
          key: const Key('access-step-install'),
          title: copy.format('terminal.run.step', {
            'number': 1,
            'title': copy('terminal.run.step.install'),
          }),
          child: KeyedSubtree(
            key: _terminalKey,
            child: _TerminalCommandPanel(controller: controller, copy: copy),
          ),
        ),
        if (trustStep)
          _AccessStep(
            key: const Key('access-step-trust'),
            title: copy.format('terminal.run.step', {
              'number': 2,
              'title': copy('terminal.run.step.trust'),
            }),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CodexCertificateRow(
                  controller: controller,
                  copy: copy,
                  keyPrefix: 'access',
                  explain: false,
                ),
                // A cancelled macOS prompt or an unconfirmed trust says so
                // here, where the button was pressed.
                if (controller.rootCAError case final error?) ...[
                  const SizedBox(height: 8),
                  InlineNotice(
                    key: const Key('access-root-ca-error'),
                    message: rootCAErrorMessage(copy, error),
                    error: true,
                  ),
                ],
              ],
            ),
          ),
        _AccessStep(
          key: const Key('access-step-copy'),
          title: copy.format('terminal.run.step', {
            'number': trustStep ? 3 : 2,
            'title': copy('terminal.run.step.copy'),
          }),
          child: KeyedSubtree(
            key: const Key('managed-run-guide'),
            child: _LaunchRoutingChoice(controller: controller, copy: copy),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          copy('settings.access.local.no_account'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        _AccessSection(
          key: const Key('access-editor-section'),
          title: copy('settings.access.editor.title'),
          detail: copy('settings.access.editor.detail'),
          children: [_editorGuide()],
        ),
        if (controller.transparentCapture case final capture?)
          _transparentSection(capture),
        _AccessSection(
          key: ValueKey(
            'access-other-section-${controller.remoteConnectionGuideRequested}',
          ),
          title: copy('settings.access.other.title'),
          detail: copy('settings.access.other.detail'),
          // An unsaved allowlist edit opens the way back to it.
          initiallyExpanded:
              controller.remoteConnectionGuideRequested ||
              controller.serverIpAllowlistDraft != null,
          children: [
            if (remote)
              KeyedSubtree(
                key: _remoteKey,
                child: ExpansionTile(
                  key: ValueKey(
                    'settings-remote-guide-${controller.remoteConnectionGuideRequested}',
                  ),
                  initiallyExpanded:
                      controller.remoteConnectionGuideRequested ||
                      controller.serverIpAllowlistDraft != null,
                  dense: true,
                  expandedAlignment: Alignment.centerLeft,
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  // A part of 'Other ways to connect', indented under it in
                  // a quieter style than the section's own title.
                  tilePadding: const EdgeInsets.only(left: 12),
                  childrenPadding: const EdgeInsets.fromLTRB(12, 0, 0, 8),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(
                    copy(
                      browserOnly
                          ? 'settings.access.browser.title'
                          : 'settings.access.team.title',
                    ),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    copy(
                      browserOnly
                          ? 'settings.access.browser.detail'
                          : 'settings.access.team.optional',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                  children: [
                    _RemoteAccessGuide(controller: controller, copy: copy),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            ServerDeploymentGuide(copy: copy),
            const SizedBox(height: 8),
          ],
        ),
        if (access != null) ...[
          const SizedBox(height: 8),
          CompactDisclosure(
            key: const Key('access-technical-details'),
            toggleKey: const Key('access-technical-details-toggle'),
            label: copy('common.technical_details'),
            child: Padding(
              padding: const EdgeInsets.only(left: 18, top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // What the listener is for, so 'Not enabled' doesn't read
                  // as something to fix.
                  Text(
                    copy('settings.access.socks.purpose'),
                    key: const Key('access-socks-purpose'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _NetworkAccessFacts(access: access, copy: copy, vless: false),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// A Server or the Web workbench: today's order, connecting from another
  /// computer being the point of the page.
  Widget _serverPane(BuildContext context) => _SettingsPaneLayout(
    scrollKey: const Key('settings-access-scroll'),
    header: widget.showHeader ? _header() : null,
    children: [
      _showGuide(),
      const SizedBox(height: 8),
      if (controller.runtimeStatus?.networkAccess case final access?)
        _NetworkAccessFacts(access: access, copy: copy),
      if (controller.serverManagement) ...[
        const SizedBox(height: 14),
        ServerDeploymentGuide(copy: copy),
      ],
      if (controller.runtimeServerURL.isNotEmpty) ...[
        const SizedBox(height: 16),
        _AccessSection(
          key: const Key('access-editor-section'),
          title: copy('settings.access.editor.title'),
          detail: copy('settings.access.editor.detail'),
          children: [_editorGuide()],
        ),
      ],
      if (controller.serverManagement || controller.webPrincipal != null) ...[
        const SizedBox(height: 16),
        KeyedSubtree(
          key: _remoteKey,
          child: _RemoteAccessGuide(controller: controller, copy: copy),
        ),
      ],
      if (controller.transparentCapture case final capture?) ...[
        const SizedBox(height: 16),
        _transparentSection(capture),
      ],
    ],
  );

  Widget _transparentSection(TransparentCaptureController capture) =>
      _AccessSection(
        key: const Key('access-transparent-section'),
        title: copy('settings.access.transparent.title'),
        badge: copy('settings.access.transparent.badge'),
        detail: copy('settings.access.transparent.detail'),
        children: [_TransparentCapturePanel(controller: capture, copy: copy)],
      );
}

/// One numbered step of starting an agent on this Mac.
final class _AccessStep extends StatelessWidget {
  const _AccessStep({required this.title, required this.child, super.key});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        child,
      ],
    ),
  );
}

/// Step 3 on Access and launch: which routing set requests go through, and
/// the commands that start an agent on it. The built-in set comes first and
/// stays the default, so a beginner's command is unchanged; the choice
/// appears only once another routing set is enabled.
final class _LaunchRoutingChoice extends StatelessWidget {
  const _LaunchRoutingChoice({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final sets = [
      for (final environment
          in controller.data?.environments ?? const <EnvironmentRecord>[])
        if (environment.state == 'active' && !isBuiltInRoutingSet(environment))
          environment,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final chosen = sets
        .where((environment) => environment.id == controller.launchRoutingSetId)
        .firstOrNull;
    final muted = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sets.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: CompactLabeledControl(
                label: copy('terminal.run.send_through'),
                child: CompactSelectField<String>(
                  key: const Key('access-routing-set'),
                  initialValue: chosen?.id ?? builtInRoutingSetId,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      key: const Key('access-routing-set-built-in'),
                      value: builtInRoutingSetId,
                      child: Text(copy('terminal.run.builtin_choice')),
                    ),
                    for (final environment in sets)
                      DropdownMenuItem(
                        key: Key('access-routing-set-${environment.id}'),
                        value: environment.id,
                        child: Text(environmentDisplayName(environment, copy)),
                      ),
                  ],
                  onChanged: (value) => controller.setLaunchRoutingSet(
                    value == builtInRoutingSetId ? null : value,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        LaunchCommandCard(
          controller: controller,
          copy: copy,
          routingSetId: chosen?.id,
          // The step's title already says where to run them, and the
          // Terminal card above says to set the command up first.
          lead: false,
          installHint: false,
          // Without another routing set to choose, the way to one is Routing.
          onUseRoutingSet: sets.isEmpty
              ? () => controller.selectSection(WorkbenchSection.environments)
              : null,
        ),
        // What the choice does: the section line already says what happens
        // without a routing set.
        if (chosen != null || sets.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            chosen != null
                ? copy.format('terminal.run.after_set', {
                    'name': environmentDisplayName(chosen, copy),
                  })
                : copy('terminal.run.choose_set'),
            key: const Key('access-launch-detail'),
            style: muted,
          ),
        ],
      ],
    );
  }
}

/// The title of a section of Access and launch, with one line under it.
final class _AccessSectionTitle extends StatelessWidget {
  const _AccessSectionTitle({
    required this.title,
    required this.detail,
    super.key,
  });

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // The page's main path: above its numbered steps and the cards in them.
      Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 2),
      Text(
        detail,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted),
      ),
    ],
  );
}

/// An optional way to use ViberMate on Access and launch, folded away until
/// someone opens it.
final class _AccessSection extends StatelessWidget {
  const _AccessSection({
    required this.title,
    required this.detail,
    required this.children,
    this.badge,
    this.initiallyExpanded = false,
    super.key,
  });

  final String title;
  final String detail;
  final String? badge;
  final bool initiallyExpanded;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.viberColors.dividerSoft)),
    ),
    child: ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      dense: true,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      expandedAlignment: Alignment.centerLeft,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      shape: const Border(),
      collapsedShape: const Border(),
      title: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          if (badge case final label?)
            StatusPill(label: label, color: context.viberColors.warning),
        ],
      ),
      subtitle: Text(
        detail,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted),
      ),
      children: children,
    ),
  );
}

final class _NetworkAccessFacts extends StatelessWidget {
  const _NetworkAccessFacts({
    required this.access,
    required this.copy,
    this.vless = true,
  });
  final HostNetworkAccess access;
  final AppCopy copy;

  /// The VLESS engine line; on this Mac it sits with the network exits.
  final bool vless;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('settings-network-access'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        copy('settings.access.socks'),
        style: Theme.of(context).textTheme.labelLarge,
      ),
      const SizedBox(height: 2),
      if (access.socksAddress case final address?)
        SelectableText(address, style: monoStyle)
      else
        Text(
          copy('settings.access.network.disabled'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      if (vless) ...[
        const SizedBox(height: 4),
        Text(
          copy(
            access.vlessAvailable
                ? 'settings.access.vless.installed'
                : 'settings.access.vless.absent',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ],
  );
}

final class _RemoteAccessGuide extends StatelessWidget {
  const _RemoteAccessGuide({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (controller.serverManagement) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('settings-access-manage-users'),
            onPressed: controller.openRuntimeUsersSettings,
            icon: const Icon(Icons.group_outlined, size: 15),
            label: Text(copy('server.access.manage_users')),
          ),
        ),
        const SizedBox(height: 8),
      ],
      _ServerAccessPanel(controller: controller, copy: copy),
      if (controller.serverManagement) ...[
        const SizedBox(height: 12),
        _ServerIpAllowlistPanel(controller: controller, copy: copy),
      ],
    ],
  );
}

/// Lets the Owner choose which networks may connect to the Server.
final class _ServerIpAllowlistPanel extends StatefulWidget {
  const _ServerIpAllowlistPanel({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_ServerIpAllowlistPanel> createState() =>
      _ServerIpAllowlistPanelState();
}

final class _ServerIpAllowlistPanelState
    extends State<_ServerIpAllowlistPanel> {
  final _text = TextEditingController();
  int? _shownRevision;
  String? _problem;
  bool _saved = false;

  /// Set while the panel itself replaces the text, which is not an edit.
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    // An edit begun before leaving the page comes back as it was.
    if (widget.controller.serverIpAllowlistDraft case final draft?) {
      _text.text = draft.text;
      _shownRevision = draft.revision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(Scrollable.ensureVisible(context, alignment: 0.2));
      });
    }
    _text.addListener(_edited);
  }

  @override
  void dispose() {
    _text
      ..removeListener(_edited)
      ..dispose();
    super.dispose();
  }

  void _edited() {
    if (_saved || _problem != null) {
      setState(() {
        _saved = false;
        _problem = null;
      });
    } else {
      setState(() {});
    }
    final allowlist = widget.controller.serverIpAllowlist;
    if (_showing || allowlist == null) return;
    widget.controller.editServerIpAllowlistDraft(
      _dirty(allowlist) ? _text.text : null,
      revision: _shownRevision ?? allowlist.revision,
    );
  }

  /// Non-empty lines with the 1-based line each came from.
  List<(int, String)> get _entries => [
    for (final (index, line) in _text.text.split('\n').indexed)
      if (line.trim().isNotEmpty) (index + 1, line.trim()),
  ];

  bool _dirty(ServerIpAllowlist allowlist) {
    final entries = _entries.map((entry) => entry.$2).toList();
    return entries.length != allowlist.ranges.length ||
        entries.indexed.any((entry) => entry.$2 != allowlist.ranges[entry.$1]);
  }

  void _show(ServerIpAllowlist allowlist) {
    _shownRevision = allowlist.revision;
    _showing = true;
    _text.text = allowlist.ranges.join('\n');
    _showing = false;
  }

  void _addMine(String address) {
    final text = _text.text.trimRight();
    _text.text = text.isEmpty ? address : '$text\n$address';
  }

  Future<void> _save() async {
    final entries = _entries;
    final error = await widget.controller.saveServerIpAllowlist([
      for (final entry in entries) entry.$2,
    ], baseRevision: _shownRevision);
    if (!mounted) return;
    final latest = widget.controller.serverIpAllowlist;
    setState(() {
      if (error == null) {
        if (latest != null) _show(latest);
        _saved = true;
        _problem = null;
        return;
      }
      if (error is ControlProblem && error.status == 409 && latest != null) {
        _show(latest);
      }
      _saved = false;
      _problem = _describe(error, entries);
    });
  }

  String _describe(Object error, List<(int, String)> entries) {
    final copy = widget.copy;
    if (error is! ControlProblem) {
      return copy.format('server.ip_allowlist.error.failed', {
        'error': error.toString(),
      });
    }
    switch (error.reasonCode) {
      case 'ip_allowlist_entry_invalid':
        final index = error.entry;
        final line = index != null && index < entries.length
            ? entries[index].$1
            : 0;
        final reason = copy.format(
          'server.ip_allowlist.reason.${error.reason ?? 'syntax'}',
          {'suggestion': error.suggestion ?? ''},
        );
        return copy.format('server.ip_allowlist.error.line', {
          'line': line,
          'reason': reason,
        });
      case 'ip_allowlist_excludes_requester':
        return copy.format('server.ip_allowlist.error.excludes', {
          'address': error.clientAddress ?? '?',
        });
      case 'ip_allowlist_too_long':
        return copy.format('server.ip_allowlist.error.too_long', {
          'max': error.maxEntries ?? 256,
        });
      case 'ip_allowlist_conflict':
        return copy('server.ip_allowlist.error.conflict');
      default:
        return copy.format('server.ip_allowlist.error.failed', {
          'error': '${error.reasonCode} (${error.status})',
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final allowlist = widget.controller.serverIpAllowlist;
    if (allowlist != null &&
        allowlist.revision != _shownRevision &&
        (_shownRevision == null || !_dirty(allowlist))) {
      _show(allowlist);
    }
    final saving = widget.controller.serverIpAllowlistSaving;
    final dirty = allowlist != null && _dirty(allowlist);
    final client = allowlist?.clientAddress;
    final small = Theme.of(context).textTheme.bodySmall;
    return _SettingsSurface(
      key: const Key('server-ip-allowlist'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SettingsSectionHeader(
            icon: Icons.lan_outlined,
            title: copy('server.ip_allowlist.title'),
            help: copy('server.ip_allowlist.help'),
            copy: copy,
          ),
          const SizedBox(height: 6),
          if (allowlist == null)
            InlineNotice(message: copy('server.ip_allowlist.unavailable'))
          else ...[
            Text(
              allowlist.restricted
                  ? copy.format('server.ip_allowlist.restricted', {
                      'count': allowlist.ranges.length,
                    })
                  // On this Mac's own address nothing outside reaches it
                  // directly, so 'Any address' would be a false alarm.
                  : copy(
                      widget.controller.connectionGuide.security ==
                              ServerConnectionSecurity.loopbackHttp
                          ? 'server.ip_allowlist.none'
                          : 'server.ip_allowlist.open',
                    ),
              key: const Key('server-ip-allowlist-state'),
            ),
            const SizedBox(height: 4),
            Text(
              client == null
                  ? copy('server.ip_allowlist.app')
                  : copy.format('server.ip_allowlist.client', {
                      'address': client,
                    }),
              style: small,
            ),
            if (client != null && _loopbackAddress(client)) ...[
              const SizedBox(height: 8),
              InlineNotice(
                key: const Key('server-ip-allowlist-loopback-hint'),
                message: copy.format('server.ip_allowlist.loopback_hint', {
                  'address': client,
                }),
              ),
            ] else if (allowlist.trustedProxies.isNotEmpty)
              Text(
                copy.format('server.ip_allowlist.trusted', {
                  'proxies': allowlist.trustedProxies.join(', '),
                }),
                key: const Key('server-ip-allowlist-trusted'),
                style: small,
              )
            else if (client != null && _sharedAddress(client))
              Text(
                copy.format('server.ip_allowlist.private_hint', {
                  'address': client,
                }),
                key: const Key('server-ip-allowlist-private-hint'),
                style: small,
              ),
            if (allowlist.proxyHeaderProblems > 0) ...[
              const SizedBox(height: 8),
              InlineNotice(
                key: const Key('server-ip-allowlist-proxy-problems'),
                message: copy.format('server.ip_allowlist.proxy_problems', {
                  'count': allowlist.proxyHeaderProblems,
                }),
                error: true,
              ),
            ],
            const SizedBox(height: 10),
            CompactLabeledControl(
              label: copy('server.ip_allowlist.field'),
              child: TextField(
                key: const Key('server-ip-allowlist-field'),
                controller: _text,
                minLines: 3,
                maxLines: 10,
                enabled: !saving,
                style: monoStyle,
                keyboardType: TextInputType.multiline,
                decoration: const InputDecoration(
                  hintText: '203.0.113.0/24\n2001:db8::/32\n198.51.100.7',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            if (_problem case final problem?) ...[
              const SizedBox(height: 8),
              InlineNotice(
                key: const Key('server-ip-allowlist-problem'),
                message: problem,
                error: true,
              ),
            ] else if (_saved) ...[
              const SizedBox(height: 8),
              InlineNotice(
                key: const Key('server-ip-allowlist-saved'),
                message: copy('server.ip_allowlist.saved'),
                onDismiss: () => setState(() => _saved = false),
                dismissLabel: copy('common.dismiss'),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('server-ip-allowlist-save'),
                  onPressed: dirty && !saving ? () => unawaited(_save()) : null,
                  icon: const Icon(Icons.save_outlined, size: 15),
                  label: Text(copy('server.ip_allowlist.save')),
                ),
                if (client != null &&
                    !_entries.any((entry) => entry.$2 == client))
                  OutlinedButton.icon(
                    key: const Key('server-ip-allowlist-add-mine'),
                    onPressed: saving ? null : () => _addMine(client),
                    icon: const Icon(Icons.add, size: 15),
                    label: Text(copy('server.ip_allowlist.add_mine')),
                  ),
                if (dirty)
                  TextButton(
                    key: const Key('server-ip-allowlist-revert'),
                    onPressed: saving
                        ? null
                        : () {
                            setState(() => _show(allowlist));
                            widget.controller.editServerIpAllowlistDraft(
                              null,
                              revision: allowlist.revision,
                            );
                          },
                    child: Text(copy('server.ip_allowlist.revert')),
                  ),
              ],
            ),
            if (allowlist.refusedCount > 0) ...[
              const SizedBox(height: 10),
              Text(
                allowlist.lastRefusedAddress != null &&
                        allowlist.lastRefusedAt != null
                    ? copy.format('server.ip_allowlist.refused', {
                        'count': allowlist.refusedCount,
                        'address': allowlist.lastRefusedAddress!,
                        'time': TimeFormat(
                          copy,
                        ).compact(allowlist.lastRefusedAt!),
                      })
                    : copy.format('server.ip_allowlist.refused_count', {
                        'count': allowlist.refusedCount,
                      }),
                key: const Key('server-ip-allowlist-refused'),
                style: small,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

final class _UsersSettingsPane extends StatelessWidget {
  const _UsersSettingsPane({
    required this.controller,
    required this.copy,
    this.showHeader = true,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool showHeader;

  @override
  Widget build(BuildContext context) => _SettingsPaneLayout(
    scrollKey: const Key('settings-users-scroll'),
    header: showHeader
        ? _SettingsPaneHeader(
            icon: Icons.group_outlined,
            title: copy('settings.tab.users'),
            detail: copy('server.users.description'),
            copy: copy,
          )
        : null,
    children: [
      _RuntimeUsersPanel(controller: controller, copy: copy),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          key: const Key('settings-users-open-access'),
          onPressed: () =>
              controller.openAccessSettings(focus: AccessFocus.remote),
          icon: const Icon(Icons.link, size: 15),
          label: Text(copy('server.users.connection_guide')),
        ),
      ),
    ],
  );
}

final class _SafetyDataSettingsPane extends StatelessWidget {
  const _SafetyDataSettingsPane({
    required this.controller,
    required this.copy,
    this.showHeader = true,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final localMac = controller.terminalManagement;
    final hasCertificate =
        controller.rootTrustManagement || controller.serverManagement;
    final connectionSection = controller.accessSettingsAvailable
        ? _ServerConnectionSettingsPanel(
            controller: controller,
            copy: copy,
            topBorder: localMac,
          )
        : null;
    final certificateSection = controller.rootTrustManagement
        ? _RootCASettingsPanel(
            controller: controller,
            copy: copy,
            topBorder: !localMac && connectionSection != null,
          )
        : controller.serverManagement
        ? RuntimeRootCAPanel(
            controller: controller,
            copy: copy,
            topBorder: !localMac && connectionSection != null,
          )
        : null;
    final storageSection = _StorageDisclosure(
      copy: copy,
      controller: controller,
      topBorder: localMac
          ? hasCertificate
          : (connectionSection != null || hasCertificate),
    );
    return _SettingsPaneLayout(
      scrollKey: const Key('settings-safety-scroll'),
      header: showHeader
          ? _SettingsPaneHeader(
              icon: Icons.shield_outlined,
              title: copy('settings.safety.title'),
              detail: copy('settings.safety.detail'),
              copy: copy,
            )
          : null,
      children: [
        if (!localMac && connectionSection != null) ...[
          connectionSection,
          const SizedBox(height: 4),
        ],
        if (certificateSection != null) ...[
          certificateSection,
          const SizedBox(height: 4),
        ],
        storageSection,
        if (localMac && connectionSection != null) ...[
          const SizedBox(height: 4),
          connectionSection,
        ],
        const SizedBox(height: 4),
        _DeleteAllRecordedDataSection(copy: copy, controller: controller),
      ],
    );
  }
}

final class _ServerConnectionSettingsPanel extends StatelessWidget {
  const _ServerConnectionSettingsPanel({
    required this.controller,
    required this.copy,
    this.topBorder = true,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool topBorder;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final guide = controller.connectionGuide;
    final access = controller.serverAccess;
    final tls =
        guide.security == ServerConnectionSecurity.https &&
            access?.transport == 'https'
        ? access!.tls
        : null;
    final loopback = guide.security == ServerConnectionSecurity.loopbackHttp;
    final status = switch (guide.security) {
      ServerConnectionSecurity.unavailable => 'unknown',
      ServerConnectionSecurity.loopbackHttp => 'local_http',
      ServerConnectionSecurity.remoteHttp => 'remote_http',
      ServerConnectionSecurity.https => _tlsNotice(tls),
    };
    final connectionError =
        guide.security == ServerConnectionSecurity.remoteHttp ||
        tls?.state == 'renewal_failed';
    final badge = switch (guide.security) {
      ServerConnectionSecurity.https => StatusPill(
        label: copy('server.access.transport.https'),
        color: tls?.state == 'renewal_failed' ? colors.danger : colors.verified,
      ),
      ServerConnectionSecurity.loopbackHttp => StatusPill(
        label: copy('server.access.transport.local_http'),
        color: colors.textMuted,
      ),
      ServerConnectionSecurity.remoteHttp => StatusPill(
        label: copy('server.access.transport.http'),
        color: colors.danger,
      ),
      ServerConnectionSecurity.unavailable => null,
    };
    final isHttp =
        guide.security == ServerConnectionSecurity.loopbackHttp ||
        guide.security == ServerConnectionSecurity.remoteHttp;
    return _SettingsSurface(
      key: const Key('server-connection-settings-panel'),
      topBorder: topBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SettingsSectionHeader(
            icon: Icons.lock_outline,
            title: copy('settings.server_connection.title'),
            help: copy('settings.server_connection.detail'),
            copy: copy,
            status: badge,
          ),
          const SizedBox(height: 8),
          if (guide.serverURL case final url?)
            SelectableText(url, style: monoStyle),
          const SizedBox(height: 5),
          if (loopback) ...[
            Text(
              copy('settings.server_connection.local_http_plain'),
              key: const Key('server-connection-local-http-note'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: 4),
            TextButton(
              key: const Key('server-connection-open-remote'),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () =>
                  controller.openAccessSettings(focus: AccessFocus.remote),
              child: Text(
                copy('settings.server_connection.setup_other_devices'),
              ),
            ),
          ] else
            InlineNotice(
              message: copy('settings.server_connection.$status'),
              error: connectionError,
            ),
          if (tls case final identity?) ...[
            const SizedBox(height: 8),
            Wrap(
              key: const Key('server-tls-summary'),
              spacing: 16,
              runSpacing: 8,
              children: [
                Text(
                  copy('settings.server_connection.tls.mode.${identity.mode}'),
                ),
                if (identity.serverName case final name?)
                  SelectableText(name, style: monoStyle),
                if (identity.notAfter case final expiry?)
                  Text(
                    '${copy('settings.server_connection.tls.expires')}: $expiry',
                  ),
              ],
            ),
          ],
          if (guide.available) ...[
            const SizedBox(height: 6),
            CompactDisclosure(
              toggleKey: const Key('server-connection-details'),
              label: copy('settings.server_connection.advanced'),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy(
                        guide.usesConnectedOrigin
                            ? 'settings.server_connection.source.browser'
                            : 'settings.server_connection.source.server',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      copy(
                        isHttp
                            ? 'settings.server_connection.deployment.http'
                            : tls == null
                            ? 'settings.server_connection.deployment'
                            : 'settings.server_connection.deployment.${tls.mode}',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (tls case final status?) ...[
                      const SizedBox(height: 8),
                      _ServerTLSDetails(status: status, copy: copy),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _tlsNotice(RuntimeServerTLS? tls) {
    if (tls == null) return 'https';
    if (tls.state == 'renewal_failed') return 'automatic_failed';
    if (tls.mode == 'automatic_tls') {
      return switch (tls.state) {
        'pending' => 'automatic_pending',
        'renewing' => 'automatic_renewing',
        'ready' => 'automatic_ready',
        _ => 'https',
      };
    }
    return switch (tls.mode) {
      'private_ca_tls' || 'self_signed_tls' => 'private_ca',
      'tls_files' => 'tls_files',
      _ => 'https',
    };
  }
}

final class _ServerTLSDetails extends StatelessWidget {
  const _ServerTLSDetails({required this.status, required this.copy});

  final RuntimeServerTLS status;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final facts = <(String, String)>[
      (
        copy('settings.server_connection.tls.state'),
        copy('settings.server_connection.tls.state.${status.state}'),
      ),
      if (status.challenge case final value?)
        (
          copy('settings.server_connection.tls.challenge'),
          copy('settings.server_connection.tls.challenge.$value'),
        ),
      if (status.issuer case final value?)
        (copy('settings.server_connection.tls.issuer'), value),
      if (status.fingerprint case final value?)
        (copy('settings.server_connection.tls.fingerprint'), value),
      if (status.lastError case final value?)
        (copy('settings.server_connection.tls.error'), value),
    ];
    return Container(
      key: const Key('server-tls-details'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.viberColors.panel,
        border: Border.all(color: context.viberColors.dividerSoft),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var index = 0; index < facts.length; index++) ...[
            Text(
              facts[index].$1,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: context.viberColors.textMuted,
              ),
            ),
            const SizedBox(height: 1),
            SelectableText(facts[index].$2, style: monoStyle),
            if (index != facts.length - 1) const SizedBox(height: 7),
          ],
        ],
      ),
    );
  }
}

final class _RootCASettingsPanel extends StatefulWidget {
  const _RootCASettingsPanel({
    required this.controller,
    required this.copy,
    this.topBorder = true,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool topBorder;

  @override
  State<_RootCASettingsPanel> createState() => _RootCASettingsPanelState();
}

final class _RootCASettingsPanelState extends State<_RootCASettingsPanel> {
  WorkbenchController get controller => widget.controller;
  AppCopy get copy => widget.copy;

  @override
  Widget build(BuildContext context) {
    final status = controller.rootCAStatus;
    final localDesktop = controller.rootTrustManagement;
    return _SettingsSurface(
      key: const Key('root-ca-settings-panel'),
      topBorder: widget.topBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingsSectionHeader(
            icon: Icons.verified_user_outlined,
            title: copy('settings.root_ca.title'),
            trailing: [
              if (localDesktop && status != null)
                IconButton(
                  key: const Key('root-ca-retry'),
                  onPressed:
                      controller.rootCAMutating || controller.rootCALoading
                      ? null
                      : () => unawaited(controller.refreshRootCA()),
                  tooltip: copy('settings.root_ca.retry'),
                  icon: const Icon(Icons.refresh, size: 16),
                  constraints: const BoxConstraints.tightFor(
                    width: ViberMetrics.controlHeight,
                    height: ViberMetrics.controlHeight,
                  ),
                  padding: EdgeInsets.zero,
                ),
            ],
          ),
          // Everything below lines up with the title, beside the icon.
          Padding(
            padding: const EdgeInsets.only(left: 25),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _body(context, status, localDesktop),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _body(
    BuildContext context,
    RootCAStatus? status,
    bool localDesktop,
  ) => [
    // What the certificate is for, and that Codex needs it, is always
    // on the page rather than behind a help button.
    Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        copy('settings.root_ca.detail'),
        key: const Key('root-ca-purpose'),
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted),
      ),
    ),
    const SizedBox(height: 10),
    if (!localDesktop)
      InlineNotice(message: copy('settings.root_ca.unavailable'), error: false)
    else if (controller.rootCALoading && status == null)
      CompactLoadingMessage(label: copy('common.loading'))
    else if (status == null)
      _RootCAUnavailable(
        message: copy('settings.root_ca.load_failed'),
        recovery: copy('settings.root_ca.load_recovery'),
        retryLabel: copy('settings.root_ca.retry'),
        onRetry: () => unawaited(controller.refreshRootCA()),
      )
    else
      _RootCAStatusBody(
        status: status,
        copy: copy,
        mutating: controller.rootCAMutating || controller.rootCALoading,
        error: controller.rootCAError,
        onInstall: () =>
            unawaited(confirmRootTrustInstall(context, controller, copy)),
        onRemove: () => unawaited(controller.openRootCARemovalGuide()),
        onReplace: _confirmReplace,
        onRestart: () => unawaited(controller.restartForRootReset()),
        restartRequired: controller.rootCARestartRequired,
        guideIntent: controller.rootCAGuideIntent,
        canReplace: controller.runningCaptures.isEmpty,
        onRetry: () => unawaited(controller.refreshRootCA()),
      ),
    if (controller.operationNotice == 'root_ca_updated') ...[
      const SizedBox(height: 8),
      InlineNotice(
        key: const Key('root-ca-updated'),
        message: copy('settings.root_ca.updated'),
        onDismiss: controller.clearNotice,
        dismissLabel: copy('common.dismiss'),
      ),
    ],
  ];

  Future<void> _confirmReplace() async {
    if (controller.rootCAStatus?.certificatePresent != 'absent') {
      await controller.replaceRootCA();
      return;
    }
    await _confirmAction(
      title: copy('settings.root_ca.replace.title'),
      detail: copy('settings.root_ca.replace.detail'),
      actionLabel: copy('settings.root_ca.confirm'),
      action: controller.replaceRootCA,
    );
  }

  Future<void> _confirmAction({
    required String title,
    required String detail,
    required String actionLabel,
    required Future<bool> Function() action,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('root-ca-confirmation'),
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(copy('common.cancel')),
          ),
          FilledButton(
            key: const Key('root-ca-confirm-action'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await action();
  }
}

/// Says what trusting ViberMate's certificate allows, before macOS asks for
/// a password, then trusts it. Every 'Install and trust' button goes
/// through here: Settings, the setup guide and a stopped Codex launch.
Future<bool> confirmRootTrustInstall(
  BuildContext context,
  WorkbenchController controller,
  AppCopy copy,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const Key('root-ca-install-confirmation'),
      title: Text(copy('settings.root_ca.confirm_install.title')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Text(copy('settings.root_ca.confirm_install.detail')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('root-ca-install-continue'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(copy('common.continue')),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  return controller.installAndTrustRootCA();
}

/// The certificate's trust as a pill, in the same idiom as the Terminal
/// command: neutral while it is a next step, the warning tone only for a
/// half-finished authorization, green once trusted.
StatusPill rootCAStatusPill(
  BuildContext context,
  AppCopy copy,
  RootCAStatus status, {
  Key? key,
}) {
  final colors = context.viberColors;
  final (label, color, icon) = status.installed
      ? ('settings.root_ca.status.trusted', colors.verified, Icons.check)
      : !status.available
      ? ('settings.root_ca.status.unknown', colors.danger, Icons.error_outline)
      : status.certificatePresent == 'absent'
      ? (
          'settings.root_ca.status.not_installed',
          colors.textMuted,
          Icons.radio_button_unchecked,
        )
      : (
          'settings.root_ca.status.needs_trust',
          colors.warning,
          Icons.gpp_maybe_outlined,
        );
  return StatusPill(key: key, label: copy(label), color: color, icon: icon);
}

final class _RootCAUnavailable extends StatelessWidget {
  const _RootCAUnavailable({
    required this.message,
    required this.recovery,
    required this.retryLabel,
    required this.onRetry,
  });

  final String message;
  final String recovery;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      InlineNotice(message: message, error: true),
      const SizedBox(height: 6),
      Text(recovery, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const Key('root-ca-retry'),
        onPressed: onRetry,
        icon: const Icon(Icons.refresh, size: 15),
        label: Text(retryLabel),
      ),
    ],
  );
}

final class _RootCAStatusBody extends StatelessWidget {
  const _RootCAStatusBody({
    required this.status,
    required this.copy,
    required this.mutating,
    required this.error,
    required this.onInstall,
    required this.onRemove,
    required this.onReplace,
    required this.onRestart,
    required this.restartRequired,
    required this.guideIntent,
    required this.canReplace,
    required this.onRetry,
  });

  final RootCAStatus status;
  final AppCopy copy;
  final bool mutating;
  final String? error;
  final VoidCallback onInstall;
  final VoidCallback onRemove;
  final VoidCallback onReplace;
  final VoidCallback onRestart;
  final bool restartRequired;
  final RootCAGuideIntent? guideIntent;
  final bool canReplace;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted);
    final replaceLabel = copy(
      status.certificatePresent == 'absent'
          ? 'settings.root_ca.replace_and_restart'
          : 'settings.root_ca.replace',
    );
    // The details open by themselves when a guide refers to them or the
    // trust status cannot be read.
    final openDetails = guideIntent != null || !status.available;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: rootCAStatusPill(
            context,
            copy,
            status,
            key: const Key('root-ca-status'),
          ),
        ),
        if (status.available && !restartRequired) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (status.installed)
                OutlinedButton.icon(
                  key: const Key('root-ca-remove'),
                  onPressed: mutating ? null : onRemove,
                  icon: const Icon(Icons.remove_circle_outline, size: 15),
                  label: Text(copy('settings.root_ca.remove')),
                )
              else
                OutlinedButton.icon(
                  key: const Key('root-ca-install'),
                  onPressed: mutating ? null : onInstall,
                  icon: mutating
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        )
                      : const Icon(Icons.verified_user_outlined, size: 15),
                  label: Text(
                    copy(
                      status.certificatePresent == 'present'
                          ? 'settings.root_ca.trust'
                          : 'settings.root_ca.install',
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (status.available && restartRequired) ...[
          const SizedBox(height: 8),
          InlineNotice(
            message: copy('settings.root_ca.restart_required'),
            error: false,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const Key('root-ca-restart'),
              onPressed: mutating ? null : onRestart,
              icon: const Icon(Icons.restart_alt, size: 15),
              label: Text(copy('settings.root_ca.restart')),
            ),
          ),
        ],
        const SizedBox(height: 6),
        CompactDisclosure(
          key: ValueKey('root-ca-details-$openDetails'),
          toggleKey: const Key('root-ca-details-toggle'),
          label: copy('settings.root_ca.details'),
          initiallyExpanded: openDetails,
          child: Padding(
            key: const Key('root-ca-details'),
            padding: const EdgeInsets.only(left: 18, top: 4, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CommandBlock(
                  label: copy('settings.root_ca.fingerprint'),
                  text: status.fingerprint,
                  fontSize: ViberType.utility,
                  enabled: !mutating,
                  copyKey: const Key('root-ca-copy-fingerprint'),
                  copyTooltip: copy('settings.root_ca.copy_fingerprint'),
                  copiedLabel: copy('common.copied'),
                  copyFailedLabel: copy('common.copy_failed'),
                ),
                const SizedBox(height: 6),
                Text(
                  copy.format('settings.root_ca.validity', {
                    'from': TimeFormat(copy).date(status.notBefore),
                    'to': TimeFormat(copy).date(status.notAfter),
                  }),
                  style: muted,
                ),
                const SizedBox(height: 3),
                Text(copy('settings.root_ca.private_key'), style: muted),
                const SizedBox(height: 3),
                Text(copy('settings.root_ca.proxy_ca'), style: muted),
                if (status.available && !restartRequired) ...[
                  const SizedBox(height: 9),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Tooltip(
                      message: canReplace
                          ? replaceLabel
                          : copy('settings.root_ca.active_captures'),
                      child: OutlinedButton.icon(
                        key: const Key('root-ca-replace'),
                        onPressed: mutating || !canReplace ? null : onReplace,
                        icon: const Icon(Icons.autorenew, size: 15),
                        label: Text(replaceLabel),
                      ),
                    ),
                  ),
                  if (!canReplace) ...[
                    const SizedBox(height: 6),
                    Text(
                      copy('settings.root_ca.active_captures'),
                      style: muted,
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        if (!restartRequired && guideIntent != null) ...[
          const SizedBox(height: 8),
          InlineNotice(
            message: _rootCAGuideMessage(copy, guideIntent!),
            error: false,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('root-ca-guide-check'),
              onPressed: mutating ? null : onRetry,
              icon: const Icon(Icons.refresh, size: 15),
              label: Text(copy('settings.root_ca.guide.check')),
            ),
          ),
        ],
        if (!status.available) ...[
          const SizedBox(height: 6),
          Text(copy('settings.root_ca.recovery'), style: muted),
        ],
        if (error != null) ...[
          const SizedBox(height: 8),
          InlineNotice(message: rootCAErrorMessage(copy, error!), error: true),
        ],
      ],
    );
  }
}

/// The message for a root certificate failure the controller reports.
String rootCAErrorMessage(AppCopy copy, String error) {
  if (error.contains('root_trust_install_not_confirmed')) {
    return copy('settings.root_ca.install.not_confirmed');
  }
  if (error.contains('root_trust_install_userCancelled')) {
    return copy('settings.root_ca.install.cancelled');
  }
  if (error.contains('root_trust_install_permissionDenied')) {
    return copy('settings.root_ca.install.denied');
  }
  if (error.contains('root_trust_install_')) {
    return copy('settings.root_ca.install.failed');
  }
  if (error.contains('root_reset_active_captures')) {
    return copy('settings.root_ca.active_captures');
  }
  if (error.contains('root_reset_requires_removal')) {
    return copy('settings.root_ca.guide.replace');
  }
  if (error.contains('root_trust_conflict')) {
    return copy('settings.root_ca.conflict');
  }
  return copy('settings.root_ca.recovery');
}

String _rootCAGuideMessage(AppCopy copy, RootCAGuideIntent intent) =>
    switch (intent) {
      RootCAGuideIntent.remove => copy('settings.root_ca.guide.remove'),
      RootCAGuideIntent.replace => copy('settings.root_ca.guide.replace'),
    };

final class _ServerAccessPanel extends StatelessWidget {
  const _ServerAccessPanel({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final access = controller.serverAccess;
    final guide = controller.connectionGuide;
    if (!guide.available) {
      return _SettingsSurface(
        key: const Key('server-runtime-access'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy('server.access.title'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            if (controller.serverManagementLoading)
              CompactLoadingMessage(label: copy('server.access.loading'))
            else ...[
              InlineNotice(message: copy('settings.server_connection.unknown')),
              if (controller.serverManagement)
                OutlinedButton.icon(
                  onPressed: () =>
                      unawaited(controller.refreshServerManagement()),
                  icon: const Icon(Icons.refresh, size: 15),
                  label: Text(copy('common.retry')),
                ),
            ],
          ],
        ),
      );
    }
    final encrypted = guide.security == ServerConnectionSecurity.https;
    // The Mac app's Server listens on this Mac only, so its address means
    // nothing on another computer.
    final loopback = guide.security == ServerConnectionSecurity.loopbackHttp;
    final muted = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted);
    final login = 'vibermate login --server ${controller.runtimeServerURL}';
    String numbered(int number, String key) => copy.format(
      'terminal.run.step',
      {'number': number, 'title': copy(key)},
    );
    Widget step(String title, String detail) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 3),
        Text(detail, style: muted),
        const SizedBox(height: 7),
      ],
    );
    final loginCommand = _RunCommand(
      client: copy('server.login.command.client'),
      command: login,
      copyLabel: copy('server.login.command.copy'),
      enabled: guide.available,
      copy: copy,
    );
    final runCommands = Column(
      children: [
        for (final (index, client) in const ['claude', 'codex'].indexed) ...[
          _RunCommand(
            client: client == 'claude' ? 'Claude' : 'Codex',
            command:
                'vibermate run --server ${controller.runtimeServerURL} -- $client',
            copyLabel: copy.format('terminal.run.copy', {
              'client': client == 'claude' ? 'Claude' : 'Codex',
            }),
            enabled: guide.available,
            copy: copy,
          ),
          if (index == 0) const SizedBox(height: 7),
        ],
      ],
    );
    final session = _ServerAccessFact(
      icon: Icons.login,
      title: copy('server.access.session.title'),
      detail: copy('server.access.session.detail'),
    );
    final divider = [
      const SizedBox(height: 10),
      Divider(height: 1, color: context.viberColors.dividerSoft),
      const SizedBox(height: 9),
    ];
    final colors = context.viberColors;
    final transportPill = StatusPill(
      label: copy(
        encrypted
            ? 'server.access.transport.https'
            : loopback
            ? 'server.access.transport.local_http'
            : 'server.access.transport.http',
      ),
      color: encrypted
          ? colors.verified
          : loopback
          ? colors.textMuted
          : colors.danger,
    );
    return _SettingsSurface(
      key: const Key('server-runtime-access'),
      topBorder: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingsSectionHeader(
            icon: Icons.dns_outlined,
            title: copy('server.access.title'),
            help: copy('server.access.description'),
            copy: copy,
            status: transportPill,
          ),
          const SizedBox(height: 3),
          SelectableText(
            controller.runtimeConnectTarget,
            style: monoStyle.copyWith(
              fontSize: ViberType.micro,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 9),
          if (controller.serverManagementLoading && access == null)
            CompactLoadingMessage(label: copy('server.access.loading'))
          else if (!encrypted)
            InlineNotice(
              message: copy(
                loopback
                    ? 'settings.server_connection.local_http'
                    : 'server.access.http_warning',
              ),
              error: !loopback,
            ),
          if (controller.serverManagementError case final error?) ...[
            const SizedBox(height: 8),
            InlineNotice(
              message: copy.format('server.access.error', {'detail': error}),
              error: true,
            ),
          ],
          const SizedBox(height: 9),
          step(copy('server.web.title'), copy('server.web.detail')),
          _RunCommand(
            client: 'Web',
            command: controller.runtimeWebURL,
            copyLabel: copy('server.web.copy'),
            enabled: true,
            copy: copy,
          ),
          ...divider,
          if (loopback) ...[
            // Another computer would reach itself at this
            // address; say what works instead.
            InlineNotice(
              key: const Key('server-access-loopback'),
              message: copy('server.access.loopback'),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('server-access-deployment-guide'),
                onPressed: () => unawaited(
                  launchUrl(
                    Uri.parse(copy('deployment.docs_url')),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                icon: const Icon(Icons.open_in_new, size: 14),
                label: Text(copy('server.access.run_server')),
              ),
            ),
            // Kept for people who reach this Mac through an
            // SSH tunnel.
            CompactDisclosure(
              key: const Key('server-access-technical-details'),
              toggleKey: const Key('server-access-technical-details-toggle'),
              label: copy('common.technical_details'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  session,
                  const SizedBox(height: 9),
                  step(
                    copy('server.login.command.title'),
                    copy('server.login.command.detail'),
                  ),
                  loginCommand,
                  const SizedBox(height: 10),
                  step(copy('server.run.title'), copy('server.run.detail')),
                  runCommands,
                ],
              ),
            ),
          ] else ...[
            step(
              numbered(1, 'server.install.title'),
              copy('server.install.detail'),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('server-access-install-guide'),
                onPressed: () => unawaited(
                  launchUrl(
                    Uri.parse(copy('server.install.url')),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                icon: const Icon(Icons.open_in_new, size: 14),
                label: Text(copy('server.install.guide')),
              ),
            ),
            const SizedBox(height: 10),
            step(
              numbered(2, 'server.login.command.title'),
              copy('server.login.command.detail'),
            ),
            loginCommand,
            const SizedBox(height: 8),
            session,
            const SizedBox(height: 10),
            step(numbered(3, 'server.run.title'), copy('server.run.detail')),
            runCommands,
          ],
        ],
      ),
    );
  }
}

final class _RuntimeUsersPanel extends StatefulWidget {
  const _RuntimeUsersPanel({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  State<_RuntimeUsersPanel> createState() => _RuntimeUsersPanelState();
}

final class _RuntimeUsersPanelState extends State<_RuntimeUsersPanel> {
  String? _feedback;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final copy = widget.copy;
    final users = controller.runtimeUsers;
    final firstOwner = users != null && !users.any((user) => user.owner);
    final useFilledForAdd = firstOwner && !controller.terminalManagement;
    final add = (useFilledForAdd ? FilledButton.icon : OutlinedButton.icon)(
      key: const Key('runtime-user-add'),
      onPressed: controller.runtimeUserMutating || users == null
          ? null
          : () => _showCreateRuntimeUserDialog(firstOwner: firstOwner),
      icon: const Icon(Icons.person_add_alt_1, size: 15),
      label: Text(
        copy(firstOwner ? 'server.users.add_owner' : 'server.users.add'),
      ),
    );
    return _SettingsSurface(
      key: const Key('runtime-users-panel'),
      topBorder: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_feedback case final message?) ...[
            InlineNotice(
              key: const Key('runtime-users-feedback'),
              message: message,
              onDismiss: () => setState(() => _feedback = null),
              dismissLabel: copy('common.dismiss'),
            ),
            const SizedBox(height: 10),
          ],
          if (controller.serverManagementLoading && users == null)
            CompactLoadingMessage(label: copy('server.users.loading'))
          else if (users == null)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () =>
                    unawaited(controller.refreshServerManagement()),
                icon: const Icon(Icons.refresh, size: 15),
                label: Text(copy('common.retry')),
              ),
            )
          else if (users.isEmpty) ...[
            if (controller.terminalManagement)
              Text(
                copy('server.users.empty_local'),
                key: const Key('runtime-users-empty-local'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              )
            else
              InlineNotice(message: copy('server.users.empty')),
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: add),
          ] else ...[
            Align(alignment: Alignment.centerLeft, child: add),
            const SizedBox(height: 10),
            Column(
              children: [
                for (final user in users) ...[
                  _RuntimeUserRow(
                    user: user,
                    copy: copy,
                    disabling: controller.runtimeUserMutating,
                    owner: user.owner,
                    onReset:
                        user.active &&
                            (!user.owner || controller.webPrincipal == null)
                        ? () => _showResetRuntimeUserDialog(user)
                        : null,
                    onDisable: !user.owner
                        ? () => _confirmDisableRuntimeUser(user)
                        : null,
                    onPolicy: () => _showRuntimeUserPolicyDialog(user),
                  ),
                  if (user != users.last) const SizedBox(height: 6),
                ],
              ],
            ),
          ],
          if (controller.serverManagementError case final error?) ...[
            const SizedBox(height: 8),
            InlineNotice(
              message: copy.format('server.users.error', {'detail': error}),
              error: true,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showCreateRuntimeUserDialog({required bool firstOwner}) async {
    final created = await showDialog<RuntimeUser>(
      context: context,
      builder: (_) => _CreateRuntimeUserDialog(
        controller: widget.controller,
        copy: widget.copy,
        firstOwner: firstOwner,
      ),
    );
    if (created == null || !mounted) return;
    setState(() {
      _feedback = widget.copy.format('server.users.notice.added', {
        'username': created.username,
      });
    });
    if (!created.owner) {
      await _showRuntimeUserPolicyDialog(
        created,
        initialTitle: widget.copy.format('server.users.policy.choose_title', {
          'username': created.username,
        }),
      );
    }
  }

  Future<void> _confirmDisableRuntimeUser(RuntimeUser user) async {
    if (!user.active) {
      await widget.controller.setRuntimeUserEnabled(user.id, enabled: true);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(widget.copy('server.users.disable.title')),
        content: Text(
          widget.copy.format('server.users.disable.detail', {
            'username': user.username,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(widget.copy('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(widget.copy('server.users.disable.action')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.setRuntimeUserEnabled(user.id, enabled: false);
    }
  }

  Future<void> _showResetRuntimeUserDialog(RuntimeUser user) async {
    final reset = await showDialog<bool>(
      context: context,
      builder: (_) => _ResetRuntimeUserPasswordDialog(
        controller: widget.controller,
        copy: widget.copy,
        user: user,
      ),
    );
    if (reset == true && mounted) {
      setState(() {
        _feedback = widget.copy.format('server.users.notice.password_reset', {
          'username': user.username,
        });
      });
    }
  }

  Future<void> _showRuntimeUserPolicyDialog(
    RuntimeUser user, {
    String? initialTitle,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _RuntimeUserPolicyDialog(
        controller: widget.controller,
        copy: widget.copy,
        user: user,
        initialTitle: initialTitle,
      ),
    );
    if (saved == true && mounted) {
      setState(() {
        _feedback = widget.copy.format('server.users.notice.access_saved', {
          'username': user.username,
        });
      });
    }
  }
}

final class _RuntimeUserPolicyDialog extends StatefulWidget {
  const _RuntimeUserPolicyDialog({
    required this.controller,
    required this.copy,
    required this.user,
    this.initialTitle,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final RuntimeUser user;
  final String? initialTitle;

  @override
  State<_RuntimeUserPolicyDialog> createState() =>
      _RuntimeUserPolicyDialogState();
}

final class _RuntimeUserPolicyDialogState
    extends State<_RuntimeUserPolicyDialog> {
  late bool _all;
  late final Set<String> _selected;
  late final TextEditingController _calls;
  late final TextEditingController _tokens;
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _all = widget.user.owner || widget.user.allEnvironments;
    _selected = widget.user.allowedEnvironmentIds.toSet();
    _calls = TextEditingController(
      text: widget.user.dailyAgentApiCallWarning == 0
          ? ''
          : '${widget.user.dailyAgentApiCallWarning}',
    );
    _tokens = TextEditingController(
      text: widget.user.dailyTokenWarning == 0
          ? ''
          : '${widget.user.dailyTokenWarning}',
    );
  }

  @override
  void dispose() {
    _calls.dispose();
    _tokens.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final records =
        widget.controller.data?.environments ?? const <EnvironmentRecord>[];
    final labels = {
      for (final value in records)
        value.id: environmentDisplayName(value, widget.copy),
    };
    final ids = {...labels.keys, ..._selected}.toList()..sort();
    final calls = int.tryParse(_calls.text.trim()) ?? 0;
    final tokens = int.tryParse(_tokens.text.trim()) ?? 0;
    final valid =
        !_saving &&
        calls >= 0 &&
        calls <= 1000000000000000 &&
        tokens >= 0 &&
        tokens <= 1000000000000000;
    final callsField = CompactLabeledControl(
      label: widget.copy('server.users.policy.calls'),
      child: TextField(
        key: const Key('runtime-user-policy-calls'),
        controller: _calls,
        enabled: !_saving,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(hintText: '0'),
        onChanged: (_) => setState(() {}),
      ),
    );
    final tokensField = CompactLabeledControl(
      label: widget.copy('server.users.policy.tokens'),
      child: TextField(
        key: const Key('runtime-user-policy-tokens'),
        controller: _tokens,
        enabled: !_saving,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(hintText: '0'),
        onChanged: (_) => setState(() {}),
      ),
    );
    return AlertDialog(
      title: Text(
        widget.initialTitle ??
            widget.copy.format('server.users.policy.title', {
              'username': widget.user.username,
            }),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.user.owner) ...[
                Text(
                  widget.copy('server.users.policy.owner_all'),
                  key: const Key('runtime-user-policy-owner-all'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ] else ...[
                Text(widget.copy('server.users.policy.detail')),
                const SizedBox(height: 12),
                CheckboxListTile(
                  key: const Key('runtime-user-policy-all'),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  dense: true,
                  value: _all,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _all = value ?? false),
                  title: Text(widget.copy('server.users.policy.all')),
                ),
                if (!_all)
                  Container(
                    constraints: const BoxConstraints(maxHeight: 230),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: context.viberColors.dividerSoft,
                      ),
                      borderRadius: ViberMetrics.controlRadius,
                    ),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final id in ids)
                          CheckboxListTile(
                            key: Key('runtime-user-policy-environment-$id'),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                            dense: true,
                            value: _selected.contains(id),
                            onChanged: _saving
                                ? null
                                : (value) => setState(() {
                                    if (value == true) {
                                      _selected.add(id);
                                    } else {
                                      _selected.remove(id);
                                    }
                                  }),
                            title: Tooltip(
                              message: id,
                              child: Text(labels[id] ?? id),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (!_all && _selected.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      widget.copy('server.users.policy.none_detail'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.viberColors.warning,
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 14),
              Text(
                widget.copy('server.users.policy.alerts'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(widget.copy('server.users.policy.alerts_detail')),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) => constraints.maxWidth < 380
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          callsField,
                          const SizedBox(height: 10),
                          tokensField,
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: callsField),
                          const SizedBox(width: 10),
                          Expanded(child: tokensField),
                        ],
                      ),
              ),
              if (_failed) ...[
                const SizedBox(height: 8),
                InlineNotice(
                  message: widget.copy('server.users.policy.failed'),
                  error: true,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(widget.copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('runtime-user-policy-save'),
          onPressed: valid ? () => _save(calls, tokens) : null,
          child: _saving
              ? const CompactProgressIndicator()
              : Text(widget.copy('common.save')),
        ),
      ],
    );
  }

  Future<void> _save(int calls, int tokens) async {
    setState(() {
      _saving = true;
      _failed = false;
    });
    final all = widget.user.owner ? true : _all;
    final ids = all ? <String>[] : (_selected.toList()..sort());
    final saved = await widget.controller.setRuntimeUserPolicy(
      user: widget.user,
      allEnvironments: all,
      allowedEnvironmentIds: ids,
      dailyAgentApiCallWarning: calls,
      dailyTokenWarning: tokens,
    );
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _failed = true;
      });
    }
  }
}

final class _CreateRuntimeUserDialog extends StatefulWidget {
  const _CreateRuntimeUserDialog({
    required this.controller,
    required this.copy,
    required this.firstOwner,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final bool firstOwner;

  @override
  State<_CreateRuntimeUserDialog> createState() =>
      _CreateRuntimeUserDialogState();
}

final class _CreateRuntimeUserDialogState
    extends State<_CreateRuntimeUserDialog> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _complete =>
      validRuntimeUsernameInput(_username.text) &&
      _password.text.length >= 8 &&
      (!widget.firstOwner || _password.text == _confirmPassword.text);

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('runtime-user-dialog'),
      title: Text(
        widget.copy(
          widget.firstOwner
              ? 'server.users.dialog.owner_title'
              : 'server.users.dialog.title',
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.copy(
                widget.firstOwner
                    ? 'server.users.dialog.owner_detail'
                    : 'server.users.dialog.detail',
              ),
            ),
            const SizedBox(height: 12),
            CompactLabeledControl(
              label: widget.copy('server.users.dialog.username'),
              child: TextField(
                key: const Key('runtime-user-username'),
                controller: _username,
                enabled: !_busy,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  helperText: widget.copy('server.login.username_help'),
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
            ),
            const SizedBox(height: 10),
            CompactLabeledControl(
              label: widget.copy('server.users.dialog.password'),
              child: TextField(
                key: const Key('runtime-user-password'),
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: widget.firstOwner
                    ? TextInputAction.next
                    : TextInputAction.done,
                decoration: InputDecoration(
                  helperText: widget.copy('server.users.dialog.password_help'),
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: !widget.firstOwner && _complete && !_busy
                    ? (_) => unawaited(_submit())
                    : null,
              ),
            ),
            if (widget.firstOwner) ...[
              const SizedBox(height: 10),
              CompactLabeledControl(
                label: widget.copy('server.login.confirm_password'),
                child: TextField(
                  key: const Key('runtime-user-confirm-password'),
                  controller: _confirmPassword,
                  enabled: !_busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: _complete && !_busy
                      ? (_) => unawaited(_submit())
                      : null,
                ),
              ),
            ],
            if (_error case final error?) ...[
              const SizedBox(height: 10),
              InlineNotice(message: error, error: true),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(widget.copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('runtime-user-create'),
          onPressed: !_complete || _busy ? null : () => unawaited(_submit()),
          child: _busy
              ? const CompactProgressIndicator()
              : Text(
                  widget.copy(
                    widget.firstOwner
                        ? 'server.users.dialog.create_owner'
                        : 'server.users.dialog.create',
                  ),
                ),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (!_complete || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final created = await widget.controller.createRuntimeUser(
      username: _username.text.trim(),
      password: _password.text,
    );
    if (!mounted) return;
    if (created != null) {
      Navigator.of(context).pop(created);
      return;
    }
    setState(() {
      _busy = false;
      _error = widget.copy.format('server.users.dialog.error', {
        'detail':
            widget.controller.serverManagementError ??
            widget.copy('server.users.dialog.unknown'),
      });
    });
  }
}

final class _ResetRuntimeUserPasswordDialog extends StatefulWidget {
  const _ResetRuntimeUserPasswordDialog({
    required this.controller,
    required this.copy,
    required this.user,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final RuntimeUser user;

  @override
  State<_ResetRuntimeUserPasswordDialog> createState() =>
      _ResetRuntimeUserPasswordDialogState();
}

final class _ResetRuntimeUserPasswordDialogState
    extends State<_ResetRuntimeUserPasswordDialog> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _visible = false;
  bool _busy = false;
  String? _error;

  bool get _complete =>
      _password.text.length >= 8 && _password.text == _confirm.text;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('runtime-user-password-dialog'),
    title: Text(
      widget.copy(
        widget.user.owner
            ? 'server.users.password.owner_title'
            : 'server.users.password.title',
      ),
    ),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.copy.format(
              widget.user.owner
                  ? 'server.users.password.owner_detail'
                  : 'server.users.password.detail',
              {'username': widget.user.username},
            ),
          ),
          const SizedBox(height: 12),
          CompactLabeledControl(
            label: widget.copy('account.password.new'),
            child: TextField(
              key: const Key('runtime-user-new-password'),
              controller: _password,
              autofocus: true,
              enabled: !_busy,
              obscureText: !_visible,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _visible = !_visible),
                  icon: Icon(
                    _visible
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          const SizedBox(height: 10),
          CompactLabeledControl(
            label: widget.copy('account.password.confirm'),
            child: TextField(
              key: const Key('runtime-user-confirm-password'),
              controller: _confirm,
              enabled: !_busy,
              obscureText: !_visible,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: _complete ? (_) => unawaited(_submit()) : null,
            ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: 10),
            InlineNotice(message: error, error: true),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: Text(widget.copy('common.cancel')),
      ),
      ListenableBuilder(
        listenable: Listenable.merge([_password, _confirm]),
        builder: (context, _) => FilledButton(
          key: const Key('runtime-user-password-save'),
          onPressed: _busy || !_complete ? null : () => unawaited(_submit()),
          child: _busy
              ? const CompactProgressIndicator()
              : Text(widget.copy('server.users.password.action')),
        ),
      ),
    ],
  );

  Future<void> _submit() async {
    if (!_complete || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final changed = await widget.controller.replaceRuntimeUserPassword(
      userId: widget.user.id,
      password: _password.text,
    );
    if (!mounted) return;
    if (changed) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = widget.copy('server.users.password.error');
    });
  }
}

final class _ServerAccessFact extends StatelessWidget {
  const _ServerAccessFact({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: context.viberColors.verified),
        const SizedBox(width: 7),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 2),
              Text(
                detail,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

final class _RuntimeUserRow extends StatelessWidget {
  const _RuntimeUserRow({
    required this.user,
    required this.copy,
    required this.disabling,
    required this.owner,
    required this.onReset,
    required this.onDisable,
    required this.onPolicy,
  });

  final RuntimeUser user;
  final AppCopy copy;
  final bool disabling;
  final bool owner;
  final VoidCallback? onReset;
  final VoidCallback? onDisable;
  final VoidCallback onPolicy;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final bodySmall = Theme.of(context).textTheme.bodySmall;
    final muted = bodySmall?.copyWith(color: colors.textMuted);
    final noGrant =
        !user.owner &&
        !user.allEnvironments &&
        user.allowedEnvironmentIds.isEmpty;
    final alertsText =
        user.dailyAgentApiCallWarning == 0 && user.dailyTokenWarning == 0
        ? copy('server.users.policy.alerts_off_long')
        : copy('server.users.policy.alerts_on_long');
    final accessText = user.owner || user.allEnvironments
        ? copy('server.users.policy.can_use_all')
        : user.allowedEnvironmentIds.length == 1
        ? copy('server.users.policy.can_use_count_one')
        : copy.format('server.users.policy.can_use_count', {
            'count': '${user.allowedEnvironmentIds.length}',
          });
    final hasMenuActions = onReset != null || onDisable != null;
    final menuSlot = SizedBox(
      width: ViberMetrics.controlHeight,
      height: ViberMetrics.controlHeight,
      child: hasMenuActions
          ? PopupMenuButton<String>(
              key: Key('runtime-user-more-${user.id}'),
              tooltip: copy('common.more_actions'),
              enabled: !disabling,
              padding: EdgeInsets.zero,
              iconSize: 18,
              icon: const Icon(Icons.more_horiz),
              onSelected: (action) {
                if (action == 'reset') {
                  onReset?.call();
                } else if (action == 'disable') {
                  onDisable?.call();
                }
              },
              itemBuilder: (_) => [
                if (onReset != null)
                  PopupMenuItem<String>(
                    key: Key('runtime-user-reset-${user.id}'),
                    value: 'reset',
                    child: Text(copy('server.users.password.action')),
                  ),
                if (onDisable != null)
                  PopupMenuItem<String>(
                    key: Key('runtime-user-disable-${user.id}'),
                    value: 'disable',
                    child: Text(
                      copy(
                        user.active
                            ? 'server.users.disable.action'
                            : 'server.users.enable_short',
                      ),
                    ),
                  ),
              ],
            )
          : null,
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          key: Key('runtime-user-policy-${user.id}'),
          onPressed: disabling ? null : onPolicy,
          child: Text(copy('server.users.policy.button')),
        ),
        const SizedBox(width: 2),
        menuSlot,
      ],
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              user.username,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
            ),
            StatusPill(
              key: Key('runtime-user-status-${user.id}'),
              label: copy(
                user.active
                    ? 'server.users.state.active'
                    : 'server.users.state.disabled',
              ),
              color: user.active ? colors.verified : colors.textFaint,
            ),
          ],
        ),
        if (owner) ...[
          const SizedBox(height: 2),
          Text(
            copy('server.users.owner'),
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: colors.textMuted),
          ),
        ],
        const SizedBox(height: 3),
        if (noGrant)
          Wrap(
            spacing: 4,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                copy('server.users.policy.cant_start'),
                key: Key('runtime-user-no-grant-${user.id}'),
                style: bodySmall?.copyWith(
                  color: colors.warning,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text('·', style: muted),
              TextButton(
                key: Key('runtime-user-choose-sets-${user.id}'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 24),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: disabling ? null : onPolicy,
                child: Text(copy('server.users.policy.choose_sets')),
              ),
              Text('· $alertsText', style: muted),
            ],
          )
        else
          Text('$accessText · $alertsText', style: muted),
      ],
    );
    return Container(
      key: Key('runtime-user-row-${user.id}'),
      padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
      decoration: BoxDecoration(
        color: colors.rail,
        border: Border.all(color: colors.dividerSoft),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 500;
          final icon = Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              user.active ? Icons.person_outline : Icons.person_off_outlined,
              size: 16,
              color: user.active ? colors.verified : colors.textFaint,
            ),
          );
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    icon,
                    const SizedBox(width: 8),
                    Expanded(child: info),
                  ],
                ),
                const SizedBox(height: 6),
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              icon,
              const SizedBox(width: 8),
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

/// One copyable command, keyed by the client it starts.
final class _RunCommand extends StatelessWidget {
  const _RunCommand({
    required this.client,
    required this.command,
    required this.copyLabel,
    required this.enabled,
    required this.copy,
  });

  final String client;
  final String command;
  final String copyLabel;
  final bool enabled;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) => CommandBlock(
    text: command,
    copyTooltip: copyLabel,
    copiedLabel: copy('common.copied'),
    copyFailedLabel: copy('common.copy_failed'),
    enabled: enabled,
    copyKey: Key('managed-run-copy-${client.toLowerCase()}'),
  );
}

/// _StorageDisclosure satisfies INV-STORE-DISCLOSED. It states where evidence
/// is written, how long it is kept, that credential header values are removed
/// before the write, and that the database is not encrypted at rest. The last
/// one is the point: the product would rather disclose an absence than imply
/// a protection it does not provide.
final class _StorageDisclosure extends StatelessWidget {
  const _StorageDisclosure({
    required this.copy,
    required this.controller,
    this.topBorder = true,
  });

  final AppCopy copy;
  final WorkbenchController controller;
  final bool topBorder;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final body = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: colors.textMuted);
    final location = controller.storageLocation;
    final preview = location?.cleanupPreview;
    final pending = preview == null ? 0 : preview.exchanges + preview.envelopes;
    final cleanupSummary = preview == null
        ? null
        : preview.cleanupPending
        ? copy('settings.storage.cleanup_pending')
        : preview.countsIncomplete
        ? copy.format('settings.storage.cleanup_preview_partial', {
            'exchanges': preview.exchanges,
            'envelopes': preview.envelopes,
          })
        : pending == 0
        ? copy('settings.storage.cleanup_empty')
        : copy.format('settings.storage.cleanup_preview', {
            'exchanges': preview.exchanges,
            'envelopes': preview.envelopes,
          });
    final canCleanup =
        preview != null &&
        (pending > 0 || preview.countsIncomplete || preview.cleanupPending);
    final actions = <Widget>[
      if (controller.moveStorage != null &&
          controller.chooseStorageDirectory != null)
        OutlinedButton.icon(
          key: const Key('storage-change-directory'),
          onPressed: controller.storageMoving || location == null
              ? null
              : () => _chooseStorage(context),
          icon: const Icon(Icons.drive_file_move_outline, size: 15),
          label: Text(copy('settings.storage.change')),
        ),
      if (controller.backupStorage != null &&
          controller.chooseStorageBackupDirectory != null)
        OutlinedButton.icon(
          key: const Key('storage-create-backup'),
          onPressed: controller.storageMoving
              ? null
              : () => _chooseBackup(context),
          icon: const Icon(Icons.archive_outlined, size: 15),
          label: Text(copy('settings.storage.backup')),
        ),
      if (controller.restoreStorage != null &&
          controller.chooseStorageRestore != null)
        OutlinedButton.icon(
          key: const Key('storage-restore-backup'),
          onPressed: controller.storageMoving
              ? null
              : () => _chooseRestore(context),
          icon: const Icon(Icons.restore_page_outlined, size: 15),
          label: Text(copy('settings.storage.restore')),
        ),
      if (canCleanup)
        OutlinedButton.icon(
          key: const Key('storage-cleanup-expired'),
          onPressed: controller.storageCleanupRunning || preview.cleanupPending
              ? null
              : () => showDialog<DeletionOutcome>(
                  context: context,
                  builder: (_) => DeletionConfirmation(
                    copy: copy,
                    destructive: false,
                    title: copy('settings.storage.cleanup_title'),
                    subject: cleanupSummary!,
                    consequence: copy('settings.storage.cleanup_consequence'),
                    confirmLabel: copy('deletion.expired.confirm'),
                    onConfirm: controller.cleanupExpiredEvidence,
                  ),
                ),
          icon: const Icon(Icons.cleaning_services_outlined, size: 15),
          label: Text(copy('settings.storage.cleanup_action')),
        ),
    ];
    return _SettingsSurface(
      key: const Key('storage-disclosure-panel'),
      topBorder: topBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SettingsSectionHeader(
            icon: Icons.storage_outlined,
            title: copy('settings.storage'),
            help: copy('settings.storage.move_hint'),
            copy: copy,
            trailing: [
              IconButton(
                key: const Key('storage-refresh'),
                tooltip: copy('settings.storage.refresh'),
                onPressed: controller.storageLocationLoading
                    ? null
                    : controller.refreshStorageLocation,
                icon: controller.storageLocationLoading
                    ? const CompactProgressIndicator()
                    : const Icon(Icons.refresh, size: 16),
                constraints: const BoxConstraints.tightFor(
                  width: ViberMetrics.controlHeight,
                  height: ViberMetrics.controlHeight,
                ),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (location != null) ...[
            Text(
              copy.format(
                controller.terminalManagement
                    ? 'settings.storage.summary_mac'
                    : 'settings.storage.summary_remote',
                {
                  'size': _storageBytes(location.fileBytes),
                  'free': location.filesystemAvailableBytes == null
                      ? copy('settings.storage.unknown')
                      : _storageBytes(location.filesystemAvailableBytes!),
                },
              ),
              key: const Key('storage-summary-line'),
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
            ),
            if (location.capacityState == 'low') ...[
              const SizedBox(height: 8),
              InlineNotice(
                message: copy('settings.storage.low_space'),
                error: true,
              ),
            ] else if (location.capacityState == 'unavailable') ...[
              const SizedBox(height: 8),
              InlineNotice(
                message: copy('settings.storage.capacity_unavailable'),
              ),
            ],
            const SizedBox(height: 10),
          ] else if (controller.storageLocationFailed) ...[
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(copy('settings.storage.location_failed'), style: body),
                TextButton(
                  onPressed: controller.refreshStorageLocation,
                  child: Text(copy('common.retry')),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ] else ...[
            const CompactProgressIndicator(),
            const SizedBox(height: 8),
          ],
          // Visible four-item list keeps INV-STORE-DISCLOSED always on screen.
          for (final (icon, line) in const [
            (Icons.lock_open_outlined, 'settings.storage.not_encrypted'),
            (Icons.key_off_outlined, 'settings.storage.credentials'),
            (Icons.folder_outlined, 'settings.storage.location'),
            (Icons.schedule_outlined, 'settings.storage.retention'),
          ]) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(icon, size: 16, color: colors.textMuted),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(copy(line), style: body)),
              ],
            ),
            const SizedBox(height: 6),
          ],
          if (cleanupSummary != null) ...[
            const SizedBox(height: 4),
            Text(
              cleanupSummary,
              key: const Key('storage-cleanup-preview'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
          if (controller.storageMoveFailure ?? controller.storageMoveNotice
              case final message?) ...[
            const SizedBox(height: 8),
            InlineNotice(
              message: copy(message),
              error: controller.storageMoveFailure != null,
            ),
          ],
          if (controller.storageCleanupNotice case final notice?) ...[
            const SizedBox(height: 8),
            InlineNotice(message: copy(notice)),
          ],
          if (controller.storageCleanupError case final error?) ...[
            const SizedBox(height: 8),
            InlineNotice(
              message:
                  copy.maybe(error) ?? copy('error.control_result_unknown'),
              error: true,
            ),
          ],
          if (location != null) ...[
            const SizedBox(height: 8),
            CompactDisclosure(
              key: const Key('storage-technical-details'),
              toggleKey: const Key('storage-technical-details-toggle'),
              label: copy('common.technical_details'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in [
                    (
                      copy('settings.storage.directory'),
                      location.dataDirectory,
                    ),
                    (copy('settings.storage.database'), location.databasePath),
                  ]) ...[
                    CommandBlock(
                      label: entry.$1,
                      text: entry.$2,
                      copyTooltip: copy.format('common.copy', {
                        'field': entry.$1,
                      }),
                      copiedLabel: copy('common.copied'),
                      copyFailedLabel: copy('common.copy_failed'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  _StorageCapacity(
                    current: location,
                    previous: controller.previousStorageLocation,
                    copy: copy,
                  ),
                  if (!controller.terminalManagement &&
                      !controller.previewMode) ...[
                    const SizedBox(height: 10),
                    Text(copy('settings.storage.server_path'), style: body),
                    const SizedBox(height: 8),
                    _ServerBackupGuide(location: location, copy: copy),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _chooseStorage(BuildContext context) async {
    final target = await controller.pickStorageDirectory();
    if (target == null || !context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy('settings.storage.change')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy('settings.storage.new_directory'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                SelectableText(target, style: monoStyle),
                const SizedBox(height: 18),
                Text(copy('settings.storage.move_confirmation')),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(copy('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(copy('settings.storage.move_confirm')),
          ),
        ],
      ),
    );
    if (confirmed == true) await controller.relocateStorage(target);
  }

  Future<void> _chooseBackup(BuildContext context) async {
    final target = await controller.pickStorageBackupDirectory();
    if (target == null || !context.mounted) return;
    final confirmed = await _confirmStorageOperation(
      context,
      title: copy('settings.storage.backup_title'),
      paths: [(copy('settings.storage.backup_target'), target)],
      consequence: copy('settings.storage.backup_confirmation'),
      action: copy('settings.storage.backup_confirm'),
    );
    if (confirmed) await controller.createStorageBackup(target);
  }

  Future<void> _chooseRestore(BuildContext context) async {
    final selection = await controller.pickStorageRestore();
    if (selection == null || !context.mounted) return;
    final confirmed = await _confirmStorageOperation(
      context,
      title: copy('settings.storage.restore_title'),
      paths: [
        (copy('settings.storage.restore_source'), selection.backup),
        (copy('settings.storage.restore_target'), selection.target),
      ],
      consequence: copy('settings.storage.restore_confirmation'),
      action: copy('settings.storage.restore_confirm'),
    );
    if (confirmed) await controller.restoreStorageBackup(selection);
  }

  Future<bool> _confirmStorageOperation(
    BuildContext context, {
    required String title,
    required List<(String, String)> paths,
    required String consequence,
    required String action,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (label, value) in paths) ...[
                      Text(
                        label,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 5),
                      SelectableText(value, style: monoStyle),
                      const SizedBox(height: 12),
                    ],
                    Text(consequence),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(copy('common.cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }
}

/// Last block of Safety and data: keeps the irreversible archive clear apart
/// from routine storage cleanup and visually marked as destructive.
final class _DeleteAllRecordedDataSection extends StatelessWidget {
  const _DeleteAllRecordedDataSection({
    required this.copy,
    required this.controller,
  });

  final AppCopy copy;
  final WorkbenchController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return _SettingsSurface(
      key: const Key('storage-delete-all-section'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SettingsSectionHeader(
            icon: Icons.delete_sweep_outlined,
            iconColor: colors.danger,
            title: copy('settings.storage.delete_all_title'),
            detail: copy('settings.storage.delete_all_detail'),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('storage-clear-archive'),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.danger,
                side: BorderSide(color: colors.danger.withValues(alpha: 0.6)),
              ),
              onPressed: controller.storageArchivePreviewLoading
                  ? null
                  : () async {
                      final preview = await controller
                          .loadEvidenceClearPreview();
                      if (preview == null || !context.mounted) return;
                      final outcome = await showDialog<DeletionOutcome>(
                        context: context,
                        builder: (_) => DeletionConfirmation(
                          copy: copy,
                          destructive: true,
                          title: copy('deletion.archive.title'),
                          subject: copy('settings.storage'),
                          consequence: _archiveConsequence(preview),
                          confirmLabel: copy('deletion.archive.confirm'),
                          onConfirm: () async {
                            final result = await controller.clearEvidence();
                            if (result == null) {
                              throw controller.inventoryFailure;
                            }
                            return result;
                          },
                        ),
                      );
                      if (outcome == null) return;
                    },
              icon: controller.storageArchivePreviewLoading
                  ? const CompactProgressIndicator()
                  : const Icon(Icons.delete_sweep_outlined, size: 15),
              label: Text(copy('settings.storage.delete_all_action')),
            ),
          ),
          if (controller.storageArchivePreviewError case final error?) ...[
            const SizedBox(height: 8),
            InlineNotice(
              message:
                  copy.maybe(error) ?? copy('error.control_result_unknown'),
              error: true,
            ),
          ],
        ],
      ),
    );
  }

  String _archiveConsequence(DeletionReleased preview) =>
      '${copy.format('deletion.archive.plain_summary', {'captures': preview.captures})}\n\n'
      '${copy('deletion.archive.consequence')}\n\n'
      '${copy.format(preview.countsIncomplete ? 'settings.storage.archive_preview_partial' : 'settings.storage.archive_preview', {'captures': preview.captures, 'exchanges': preview.exchanges, 'envelopes': preview.envelopes})}';
}

final class _ServerBackupGuide extends StatelessWidget {
  const _ServerBackupGuide({required this.location, required this.copy});

  final RuntimeStorageLocation location;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final backup =
        'vibermated backup-data --source=${_shellQuote(location.dataDirectory)} '
        "--target='/absolute/new-backup-directory'";
    final restore =
        "vibermated restore-data --source='/absolute/backup-directory' "
        "--target='/absolute/new-data-directory'";
    return Column(
      key: const Key('storage-server-backup-guide'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy('settings.storage.server_backup'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 6),
        for (final (index, command) in [backup, restore].indexed) ...[
          if (index > 0) const SizedBox(height: 6),
          CommandBlock(
            text: command,
            copyTooltip: copy('settings.storage.copy_command'),
            copiedLabel: copy('common.copied'),
            copyFailedLabel: copy('common.copy_failed'),
          ),
        ],
      ],
    );
  }
}

String _shellQuote(String value) {
  final escaped = value.replaceAll("'", "'\"'\"'");
  return "'$escaped'";
}

final class _StorageCapacity extends StatelessWidget {
  const _StorageCapacity({
    required this.current,
    required this.previous,
    required this.copy,
  });

  final RuntimeStorageLocation current;
  final RuntimeStorageLocation? previous;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final prior = previous;
    final delta = prior == null ? null : current.fileBytes - prior.fileBytes;
    return Column(
      key: const Key('storage-capacity'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ResponsiveFormGrid(
          children: [
            _StorageMetric(
              label: copy('settings.storage.database_size'),
              value: _storageBytes(current.databaseBytes),
            ),
            _StorageMetric(
              label: copy('settings.storage.wal_size'),
              value: _storageBytes(current.walBytes),
            ),
            _StorageMetric(
              label: copy('settings.storage.evidence_size'),
              value: _storageBytes(current.evidenceBytes),
            ),
            _StorageMetric(
              label: copy('settings.storage.reusable_size'),
              value: _storageBytes(current.reusableBytes),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Text(
          copy.format('settings.storage.capacity_sample', {
            'time': TimeFormat(copy).compact(current.collectedAt),
            'available': current.filesystemAvailableBytes == null
                ? copy('settings.storage.unknown')
                : _storageBytes(current.filesystemAvailableBytes!),
            'threshold': _storageBytes(current.lowSpaceThresholdBytes),
          }),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (delta != null && delta != 0)
          Text(
            copy.format('settings.storage.growth', {
              'change': '${delta > 0 ? '+' : '−'}${_storageBytes(delta.abs())}',
            }),
            key: const Key('storage-growth'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 5),
        Text(
          copy('settings.storage.measurement_scope'),
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: context.viberColors.textMuted),
        ),
      ],
    );
  }
}

final class _StorageMetric extends StatelessWidget {
  const _StorageMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: '$label: $value',
    child: ExcludeSemantics(
      child: CompactLabeledControl(
        label: label,
        child: SelectableText(value, style: monoStyle),
      ),
    ),
  );
}

String _storageBytes(int value) {
  if (value < 1024) return '$value B';
  if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KiB';
  if (value < 1024 * 1024 * 1024) {
    return '${(value / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '${(value / (1024 * 1024 * 1024)).toStringAsFixed(1)} GiB';
}

final class _PreferenceControl extends StatelessWidget {
  const _PreferenceControl({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 5),
          Align(alignment: Alignment.centerLeft, child: child),
        ],
      ),
    );
  }
}

final class _TerminalCommandPanel extends StatelessWidget {
  const _TerminalCommandPanel({required this.controller, required this.copy});

  final WorkbenchController controller;
  final AppCopy copy;

  @override
  Widget build(BuildContext context) {
    final status = controller.terminalCommand;
    final error = controller.terminalCommandError;
    final notice = controller.terminalCommandNotice;
    return Column(
      key: const Key('terminal-command-panel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingsSectionHeader(
          icon: Icons.terminal,
          title: copy('terminal.title'),
          help: copy('terminal.description'),
          copy: copy,
          trailing: [
            IconButton(
              key: const Key('terminal-command-refresh'),
              tooltip: copy('terminal.refresh_status'),
              onPressed:
                  controller.terminalCommandLoading ||
                      controller.terminalCommandMutating ||
                      controller.terminalShellCheckPending
                  ? null
                  : () => unawaited(
                      controller.refreshTerminalCommand(checkShell: true),
                    ),
              icon:
                  controller.terminalCommandLoading ||
                      controller.terminalShellCheckPending
                  ? const SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(strokeWidth: 1.4),
                    )
                  : const Icon(Icons.refresh, size: 15),
              constraints: const BoxConstraints.tightFor(
                width: ViberMetrics.controlHeight,
                height: ViberMetrics.controlHeight,
              ),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
        if (status == null && controller.terminalCommandLoading)
          const SizedBox(
            height: 48,
            child: Center(
              child: SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              ),
            ),
          )
        else if (status != null)
          _TerminalCommandStatusView(
            controller: controller,
            copy: copy,
            status: status,
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              copy('terminal.unavailable'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (error != null) ...[
          const SizedBox(height: 6),
          InlineNotice(
            message: copy(error),
            error: true,
            onDismiss: controller.clearTerminalCommandMessage,
            dismissLabel: copy('common.dismiss'),
          ),
        ],
        if (notice != null) ...[
          const SizedBox(height: 6),
          InlineNotice(
            message: copy(notice),
            onDismiss: controller.clearTerminalCommandMessage,
            dismissLabel: copy('common.dismiss'),
          ),
        ],
      ],
    );
  }
}

final class _TerminalCommandStatusView extends StatelessWidget {
  const _TerminalCommandStatusView({
    required this.controller,
    required this.copy,
    required this.status,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final TerminalCommandStatus status;

  @override
  Widget build(BuildContext context) {
    final lookup = status.ready ? status.shellFindsCommand : null;
    // The guide reads the same rule, so the card and step 1 always agree.
    final reach = controller.terminalReach;
    final current = status.state == TerminalCommandState.current;
    // Set up, but a new Terminal window does not find it: a warning, not
    // 'Ready', until the person's shell looks in ~/.local/bin, or until
    // an agent started with the full path proves the command works.
    final notOnPath = current && reach == TerminalReach.notFound;
    final checking = current && reach == TerminalReach.checking;
    final fullPathOnly = current && reach == TerminalReach.fullPathWorks;
    // The fix for PATH sits right under the sentence that mentions it.
    final hint =
        reach == TerminalReach.notFound || reach == TerminalReach.fullPathWorks;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 560;
              const pillKey = Key('terminal-command-state');
              final pill = notOnPath
                  ? terminalNotOnPathPill(context, copy, key: pillKey)
                  : checking
                  ? terminalCheckingPill(context, copy, key: pillKey)
                  : StatusPill(
                      key: pillKey,
                      label: copy('terminal.state.${status.state.wireName}'),
                      color: _stateColor(context, status.state),
                      icon: _stateIcon(status.state),
                    );
              final detail = Text(
                notOnPath
                    ? copy('terminal.state_detail.not_on_path')
                    : checking
                    ? copy('terminal.state_detail.checking')
                    : fullPathOnly
                    ? copy.format('terminal.state_detail.full_path_works', {
                        'path': vibermateFullPath(status),
                      })
                    : copy('terminal.state_detail.${status.state.wireName}'),
                key: const Key('terminal-command-detail'),
                style: Theme.of(context).textTheme.bodyMedium,
              );
              // The longer warning sits above its explanation, and the PATH
              // line follows it directly.
              final summary = hint
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(alignment: Alignment.centerLeft, child: pill),
                        const SizedBox(height: 6),
                        detail,
                        if (hint) ...[
                          const SizedBox(height: 9),
                          TerminalPathHint(status: status, copy: copy),
                        ],
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        pill,
                        const SizedBox(width: 9),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: detail,
                          ),
                        ),
                      ],
                    );
              final actions = _TerminalCommandActions(
                controller: controller,
                copy: copy,
                status: status,
              );
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [summary, const SizedBox(height: 9), actions],
                );
              }
              return Row(
                // Beside a long summary the button lines up with the pill.
                crossAxisAlignment: hint
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Expanded(child: summary),
                  const SizedBox(width: 16),
                  actions,
                ],
              );
            },
          ),
          if (lookup == ShellCommandLookup.unknown) ...[
            const SizedBox(height: 9),
            TerminalPathFallback(status: status, copy: copy),
          ],
          const SizedBox(height: 3),
          _TerminalCommandDetails(
            key: ValueKey('terminal-command-details-${status.state.wireName}'),
            copy: copy,
            status: status,
          ),
        ],
      ),
    );
  }
}

final class _TerminalCommandDetails extends StatefulWidget {
  const _TerminalCommandDetails({
    required this.copy,
    required this.status,
    super.key,
  });

  final AppCopy copy;
  final TerminalCommandStatus status;

  @override
  State<_TerminalCommandDetails> createState() =>
      _TerminalCommandDetailsState();
}

final class _TerminalCommandDetailsState
    extends State<_TerminalCommandDetails> {
  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final status = widget.status;
    return CompactDisclosure(
      toggleKey: const Key('terminal-command-details-toggle'),
      label: copy('terminal.details'),
      child: Container(
        key: const Key('terminal-command-technical-details'),
        padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
        decoration: BoxDecoration(
          color: context.viberColors.rail,
          border: Border.all(color: context.viberColors.dividerSoft),
          borderRadius: ViberMetrics.surfaceRadius,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CommandPath(
              label: copy('terminal.source_build'),
              value: status.sourceBuild,
            ),
            if (status.installedBuild case final installed?) ...[
              const SizedBox(height: 4),
              _CommandPath(
                label: copy('terminal.installed_build'),
                value: installed,
                muted: installed != status.sourceBuild,
              ),
            ],
            const SizedBox(height: 4),
            _CommandPath(
              label: copy('terminal.target'),
              value: status.targetPath,
            ),
            const SizedBox(height: 4),
            _CommandPath(
              label: copy('terminal.source'),
              value: status.sourcePath,
              muted: true,
            ),
            if (status.detail case final detail?) ...[
              const SizedBox(height: 4),
              _CommandPath(
                label: copy('terminal.diagnosis'),
                value: detail,
                muted: true,
              ),
            ],
            const SizedBox(height: 7),
            Text(
              copy('terminal.boundary'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (status.state == TerminalCommandState.unownedTarget ||
                status.state == TerminalCommandState.conflict) ...[
              const SizedBox(height: 5),
              Text(
                copy('terminal.manual_resolution'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.warning,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _CommandPath extends StatelessWidget {
  const _CommandPath({
    required this.label,
    required this.value,
    this.muted = false,
  });

  final String label;
  final String value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 53,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textFaint,
              fontSize: ViberType.utility,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: monoStyle.copyWith(
              color: muted
                  ? context.viberColors.textMuted
                  : context.viberColors.text,
              fontSize: ViberType.utility,
            ),
          ),
        ),
      ],
    );
  }
}

final class _TerminalCommandActions extends StatelessWidget {
  const _TerminalCommandActions({
    required this.controller,
    required this.copy,
    required this.status,
  });

  final WorkbenchController controller;
  final AppCopy copy;
  final TerminalCommandStatus status;

  @override
  Widget build(BuildContext context) {
    final busy = controller.terminalCommandMutating;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 7,
      runSpacing: 7,
      children: [
        if (status.canInstall)
          FilledButton.icon(
            key: const Key('terminal-command-install'),
            onPressed: busy
                ? null
                : () => confirmTerminalCommandChange(
                    context,
                    controller,
                    copy,
                    status,
                    TerminalCommandOperation.install,
                  ),
            icon: const Icon(Icons.add_link, size: 14),
            label: Text(copy('terminal.action.install')),
          ),
        if (status.canRefresh)
          FilledButton.icon(
            key: const Key('terminal-command-refresh-installation'),
            onPressed: busy
                ? null
                : () => confirmTerminalCommandChange(
                    context,
                    controller,
                    copy,
                    status,
                    TerminalCommandOperation.refresh,
                  ),
            icon: const Icon(Icons.sync, size: 14),
            label: Text(copy('terminal.action.refresh')),
          ),
        if (status.canRepair)
          FilledButton.icon(
            key: const Key('terminal-command-repair'),
            onPressed: busy
                ? null
                : () => confirmTerminalCommandChange(
                    context,
                    controller,
                    copy,
                    status,
                    TerminalCommandOperation.repair,
                  ),
            icon: const Icon(Icons.build_outlined, size: 14),
            label: Text(copy('terminal.action.repair')),
          ),
        if (status.canRemove &&
            status.state != TerminalCommandState.targetMissing)
          OutlinedButton.icon(
            key: const Key('terminal-command-remove'),
            onPressed: busy
                ? null
                : () => confirmTerminalCommandChange(
                    context,
                    controller,
                    copy,
                    status,
                    TerminalCommandOperation.remove,
                  ),
            icon: const Icon(Icons.link_off, size: 14),
            label: Text(copy('terminal.action.remove')),
          ),
      ],
    );
  }
}

/// Asks before setting up, updating, repairing or removing the Terminal
/// command, then runs the operation. Settings and the setup guide share it.
Future<void> confirmTerminalCommandChange(
  BuildContext context,
  WorkbenchController controller,
  AppCopy copy,
  TerminalCommandStatus status,
  TerminalCommandOperation operation,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('terminal-command-confirmation'),
      title: Text(copy('terminal.confirm.${operation.wireName}.title')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy.format('terminal.confirm.${operation.wireName}.detail', {
                'target': status.targetPath,
              }),
            ),
            const SizedBox(height: 10),
            Text(
              copy(
                operation == TerminalCommandOperation.remove
                    ? 'terminal.confirm.remove.boundary'
                    : 'terminal.confirm.boundary',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('terminal-command-confirm-action'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(copy('terminal.action.${operation.wireName}')),
        ),
      ],
    ),
  );
  if (confirmed == true) {
    await controller.changeTerminalCommand(operation);
  }
}

Color _stateColor(BuildContext context, TerminalCommandState state) =>
    switch (state) {
      TerminalCommandState.current => context.viberColors.verified,
      TerminalCommandState.notInstalled => context.viberColors.textFaint,
      TerminalCommandState.sourceUpdated ||
      TerminalCommandState.targetMissing => context.viberColors.warning,
      _ => context.viberColors.danger,
    };

IconData _stateIcon(TerminalCommandState state) => switch (state) {
  TerminalCommandState.current => Icons.check_circle_outline,
  // A state, not a second 'Set up' button: a hollow circle.
  TerminalCommandState.notInstalled => Icons.radio_button_unchecked,
  TerminalCommandState.sourceUpdated => Icons.update,
  TerminalCommandState.targetMissing => Icons.link_off,
  _ => Icons.error_outline,
};

/// Whether an address belongs to the Server machine itself, which is also how
/// every client arrives through a local tunnel such as frp or cloudflared.
bool _loopbackAddress(String address) {
  try {
    if (address.contains(':')) {
      final bytes = Uri.parseIPv6Address(address);
      return bytes.take(15).every((byte) => byte == 0) && bytes[15] == 1;
    }
    return Uri.parseIPv4Address(address)[0] == 127;
  } on FormatException {
    return false;
  }
}

/// Whether an address is private, shared or local, which is what a browser
/// appears to come from behind a load balancer, NAT gateway or Docker Desktop.
bool _sharedAddress(String address) {
  try {
    if (address.contains(':')) {
      final bytes = Uri.parseIPv6Address(address);
      return (bytes[0] & 0xfe) == 0xfc || // fc00::/7 unique local
          (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80); // fe80::/10
    }
    final bytes = Uri.parseIPv4Address(address);
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] < 32) ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] < 128) || // CGNAT
        (bytes[0] == 169 && bytes[1] == 254);
  } on FormatException {
    return false;
  }
}
