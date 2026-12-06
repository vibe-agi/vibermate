import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/api/control_api.dart' show ControlProblem;
import '../../core/api/control_models.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/workbench_widgets.dart';
import '../../core/i18n/app_copy.dart';
import 'vless_tls_fields.dart';
import 'vless_uri_parser.dart';

typedef EgressProfileLoader = Future<EgressProfileCatalog> Function();
typedef EgressDefaultLoader = Future<EgressDefaultSetting> Function();
typedef EgressProfileCreator = Future<EgressProfileRevision?> Function();
typedef EgressProfileSaver =
    Future<EgressProfileRevision> Function(
      String id,
      EgressProfileEditIntent intent,
    );
typedef EgressProfileTester =
    Future<EgressTestOutcome> Function({
      TrafficEgressPolicy? policy,
      VlessTestInput? vless,
    });

/// Selects one exact, published network-exit revision for a protocol path.
final class EgressProfileButton extends StatelessWidget {
  const EgressProfileButton({
    required this.plan,
    required this.copy,
    required this.enabled,
    required this.loadProfiles,
    required this.onChanged,
    this.loadDefault,
    this.onCreateExit,
    required this.selectionScope,
    super.key,
  });

  final EnvironmentProtocolPlan plan;
  final AppCopy copy;
  final bool enabled;
  final EgressProfileLoader loadProfiles;
  final EgressDefaultLoader? loadDefault;
  final EgressProfileCreator? onCreateExit;
  final Object selectionScope;
  final ValueChanged<EgressChoice> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    color: context.viberColors.panelRaised.withValues(alpha: 0.34),
    padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
    child: CompactLabeledControl(
      label: copy('environment.egress.label'),
      help: copy('environment.egress.profile.detail'),
      copy: copy,
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: Key('environment-egress-${plan.id}'),
          onPressed: enabled ? () => unawaited(_edit(context)) : null,
          icon: const Icon(Icons.alt_route_rounded, size: 14),
          label: Align(
            alignment: Alignment.centerLeft,
            child: Text(egressProfileSummary(copy, plan.egressProfile)),
          ),
          style: OutlinedButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          ),
        ),
      ),
    ),
  );

  Future<void> _edit(BuildContext context) async {
    final selection = await showEgressProfileSelection(
      context: context,
      selectionId: plan.id,
      initial: plan.egressProfile is EgressProfileRevision
          ? plan.egressProfile as EgressProfileRevision
          : null,
      copy: copy,
      loadProfiles: loadProfiles,
      allowInheritance: true,
      loadDefault: loadDefault,
      flowInheritance: true,
      confirmLabel: copy('common.apply'),
      onCreateExit: onCreateExit,
    );
    if (!context.mounted) return;
    final current = context.widget;
    if (current is! EgressProfileButton ||
        !current.enabled ||
        !identical(current.selectionScope, selectionScope) ||
        current.plan.id != plan.id ||
        current.plan.revision != plan.revision ||
        current.plan.egressProfile != plan.egressProfile) {
      return;
    }
    if (selection != null) {
      current.onChanged(selection.profile ?? EgressChoice.inherit);
    }
  }
}

/// A null result is cancellation; a selected null profile means inheritance.
Future<({EgressProfileRevision? profile})?> showEgressProfileSelection({
  required BuildContext context,
  required String selectionId,
  required EgressProfileRevision? initial,
  required AppCopy copy,
  required EgressProfileLoader loadProfiles,
  bool allowInheritance = false,
  EgressDefaultLoader? loadDefault,
  bool flowInheritance = false,
  String? confirmLabel,
  EgressProfileCreator? onCreateExit,
}) => showDialog<({EgressProfileRevision? profile})>(
  context: context,
  builder: (_) => _EgressProfileSelectionDialog(
    planId: selectionId,
    initial: initial,
    copy: copy,
    loadProfiles: loadProfiles,
    allowInheritance: allowInheritance,
    loadDefault: loadDefault,
    flowInheritance: flowInheritance,
    confirmLabel: confirmLabel,
    onCreateExit: onCreateExit,
  ),
);

/// Plain-language summary of an [EgressChoice] without internal `rN` tokens.
String egressProfileSummary(AppCopy copy, EgressChoice choice) {
  if (choice is EgressInheritance) {
    return copy('environment.egress.use_global');
  }
  final profile = choice as EgressProfileRevision;
  if (profile.id == EgressProfileRevision.direct.id) {
    return egressPolicySummary(copy, profile.policy);
  }
  return profile.policy.proxy.isVless
      ? '${profile.displayName} · VLESS'
      : profile.displayName;
}

/// Plain-language summary of a [TrafficEgressPolicy], shared by the default
/// band, chooser, Routing button, and narrow list (`network-exits-7`,
/// `network-exits-8`).
String egressPolicySummary(AppCopy copy, TrafficEgressPolicy policy) {
  final proxy = switch (policy.proxy.kind) {
    'direct' => copy('environment.egress.proxy.direct'),
    'socks5' => copy.format('environment.egress.summary.socks5', {
      'endpoint': policy.proxy.endpoint ?? '',
    }),
    'vless' => 'VLESS',
    _ => policy.proxy.kind,
  };
  final resolver = switch (policy.resolver.kind) {
    'system' => copy('environment.egress.resolver.system'),
    'doh' => copy(
      policy.resolver.transport == 'proxy'
          ? 'environment.egress.summary.doh_proxy'
          : 'environment.egress.summary.doh_direct',
    ),
    _ => policy.resolver.kind,
  };
  return '$proxy · $resolver';
}

/// Short plain-language summary of a single exit's key address/kind, used in
/// `old → new` diff lines (`network-exits-1`).
String egressShortTargetSummary(AppCopy copy, TrafficEgressPolicy policy) {
  final proxy = switch (policy.proxy.kind) {
    'direct' => copy('environment.egress.proxy.direct'),
    'socks5' => policy.proxy.endpoint ?? 'SOCKS5',
    'vless' => 'VLESS',
    _ => policy.proxy.kind,
  };
  if (policy.resolver.kind == 'doh') {
    return '$proxy · ${copy('environment.egress.resolver.doh')}';
  }
  return proxy;
}

/// Maps an egress or probe error class to plain beginner wording (`network-exits-2`).
String egressErrorReason(AppCopy copy, String? errorClass) {
  final normalized = (errorClass ?? '').toLowerCase();
  if (normalized == 'connection_failed' || normalized == 'transport_failed') {
    return copy('network_exits.reason.connect');
  }
  if (normalized == 'dns_failed') {
    return copy('network_exits.reason.dns');
  }
  if (normalized.startsWith('tls_')) {
    return copy('network_exits.reason.tls');
  }
  if (normalized.endsWith('_timeout')) {
    return copy('network_exits.reason.timeout');
  }
  if (normalized == 'vless_unavailable') {
    return copy('network_exits.reason.vless_unavailable');
  }
  return copy('network_exits.reason.other');
}

/// Formats an [EgressTestOutcome] into a plain message for the editor or row.
String formatEgressTestOutcome(AppCopy copy, EgressTestOutcome outcome) {
  if (outcome.ok) {
    return copy.format('network_exits.test.ok', {'ms': outcome.latencyMs ?? 1});
  }
  if (outcome.errorClass == 'connection_failed' &&
      outcome.proxyEndpoint != null &&
      outcome.proxyEndpoint!.isNotEmpty) {
    return copy.format('network_exits.test.proxy_down', {
      'address': outcome.proxyEndpoint!,
    });
  }
  return copy.format('network_exits.test.failed', {
    'reason': egressErrorReason(copy, outcome.errorClass),
  });
}

final class _ChooserEntry {
  const _ChooserEntry({required this.latest, this.pinnedOlder});

  final EgressProfileRevision latest;
  final EgressProfileRevision? pinnedOlder;

  String get id => latest.id;
}

final class _EgressProfileSelectionDialog extends StatefulWidget {
  const _EgressProfileSelectionDialog({
    required this.planId,
    required this.initial,
    required this.copy,
    required this.loadProfiles,
    required this.allowInheritance,
    required this.loadDefault,
    required this.flowInheritance,
    this.confirmLabel,
    this.onCreateExit,
  }) : assert(initial != null || allowInheritance);

  final String planId;
  final EgressProfileRevision? initial;
  final AppCopy copy;
  final EgressProfileLoader loadProfiles;
  final bool allowInheritance;
  final EgressDefaultLoader? loadDefault;
  final bool flowInheritance;
  final String? confirmLabel;
  final EgressProfileCreator? onCreateExit;

  @override
  State<_EgressProfileSelectionDialog> createState() =>
      _EgressProfileSelectionDialogState();
}

final class _EgressProfileSelectionDialogState
    extends State<_EgressProfileSelectionDialog> {
  List<_ChooserEntry> _entries = const [];
  late EgressProfileRevision? _selected = widget.initial;
  bool _loading = true;
  bool _failed = false;
  bool _creating = false;
  EgressDefaultSetting? _default;
  bool _defaultLoading = false;

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadDefault());
  }

  Future<void> _loadDefault() async {
    final loader = widget.loadDefault;
    if (loader == null) return;
    setState(() => _defaultLoading = true);
    EgressDefaultSetting? observed;
    try {
      observed = await loader();
    } on Object {
      observed = null;
    }
    if (!mounted) return;
    setState(() {
      _default = observed;
      _defaultLoading = false;
    });
  }

  Future<void> _load({EgressProfileRevision? selectAfter}) async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final catalog = await widget.loadProfiles();
      if (!mounted) return;
      final byId = <String, EgressProfileRevision>{};
      for (final profile in catalog.items) {
        final existing = byId[profile.id];
        if (existing == null || profile.revision > existing.revision) {
          byId[profile.id] = profile;
        }
      }
      final initial = widget.initial;
      if (initial != null && !byId.containsKey(initial.id)) {
        // Keep archived/deleted pinned profile selectable while still referenced.
        byId[initial.id] = initial;
      }
      final entries = <_ChooserEntry>[];
      for (final latest in byId.values) {
        final older =
            initial != null &&
                initial.id == latest.id &&
                initial.revision < latest.revision
            ? initial
            : null;
        entries.add(_ChooserEntry(latest: latest, pinnedOlder: older));
      }
      entries.sort((left, right) {
        final leftDirect = left.id == EgressProfileRevision.direct.id;
        final rightDirect = right.id == EgressProfileRevision.direct.id;
        if (leftDirect != rightDirect) return leftDirect ? -1 : 1;
        return left.latest.displayName.toLowerCase().compareTo(
          right.latest.displayName.toLowerCase(),
        );
      });
      setState(() {
        _entries = entries;
        if (selectAfter != null) {
          _selected = selectAfter;
        }
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _createNewExit() async {
    final creator = widget.onCreateExit;
    if (creator == null || _creating) return;
    setState(() => _creating = true);
    try {
      final created = await creator();
      if (!mounted) return;
      setState(() => _creating = false);
      if (created != null) {
        await _load(selectAfter: created);
      }
    } on Object {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    return AlertDialog(
      insetPadding: ViberDialogInsets.inset,
      titlePadding: ViberDialogInsets.title,
      contentPadding: ViberDialogInsets.content,
      actionsPadding: ViberDialogInsets.actions,
      constraints: const BoxConstraints(
        maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
      ),
      title: ViberDialogHeader(
        title: copy('environment.egress.profile.title'),
        copy: copy,
      ),
      content: SizedBox(
        key: Key('environment-egress-profile-dialog-${widget.planId}'),
        width: ViberMetrics.dialogStandardWidth,
        child: _loading
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: CompactLoadingMessage(label: copy('common.loading')),
              )
            : _failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InlineNotice(
                    message: copy('environment.egress.profile.load_failed'),
                    error: true,
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh, size: 15),
                    label: Text(copy('common.retry')),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.loadDefault != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        key: Key(
                          _default == null
                              ? 'egress-selection-default-unavailable'
                              : 'egress-selection-default-preview',
                        ),
                        _defaultLoading
                            ? copy('common.loading')
                            : _default == null
                            ? copy('settings.egress.default_unavailable')
                            : '${copy('settings.egress.current')}: ${egressProfileSummary(copy, _default!.effectiveProfile)}',
                        style: theme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 420),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount:
                            _entries.length + (widget.allowInheritance ? 1 : 0),
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          if (widget.allowInheritance && index == 0) {
                            final selected = _selected == null;
                            return ListTile(
                              key: const Key('account-egress-inherit'),
                              onTap: () => setState(() => _selected = null),
                              leading: Icon(
                                selected
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                size: 18,
                                color: selected
                                    ? colors.route
                                    : colors.textFaint,
                              ),
                              title: Text(
                                copy(
                                  widget.flowInheritance
                                      ? 'environment.egress.use_global'
                                      : 'provider_accounts.egress.inherit',
                                ),
                              ),
                              subtitle: Text(
                                copy(
                                  widget.flowInheritance
                                      ? 'settings.egress.default_detail'
                                      : 'provider_accounts.egress.inherit.detail',
                                ),
                              ),
                              contentPadding: EdgeInsets.zero,
                            );
                          }
                          final entry =
                              _entries[index -
                                  (widget.allowInheritance ? 1 : 0)];
                          final pinnedOlder = entry.pinnedOlder;
                          final isSelected = _selected?.id == entry.id;
                          final showingOlder =
                              pinnedOlder != null &&
                              isSelected &&
                              _selected!.revision == pinnedOlder.revision;
                          final displayed = showingOlder
                              ? pinnedOlder
                              : entry.latest;
                          return ListTile(
                            key: Key(
                              'environment-egress-profile-${displayed.id}-${displayed.revision}',
                            ),
                            onTap: () => setState(() {
                              _selected = entry.latest;
                            }),
                            leading: Icon(
                              isSelected
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              size: 18,
                              color: isSelected
                                  ? colors.route
                                  : colors.textFaint,
                            ),
                            title: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(egressProfileSummary(copy, displayed)),
                                if (showingOlder)
                                  StatusPill(
                                    label: copy('network_exits.older_version'),
                                    color: colors.warning,
                                  ),
                              ],
                            ),
                            subtitle:
                                displayed.id == EgressProfileRevision.direct.id
                                ? null
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        egressPolicySummary(
                                          copy,
                                          displayed.policy,
                                        ),
                                      ),
                                      if (showingOlder) ...[
                                        const SizedBox(height: 4),
                                        TextButton(
                                          key: Key(
                                            'environment-egress-update-latest-${entry.id}',
                                          ),
                                          style: TextButton.styleFrom(
                                            padding: EdgeInsets.zero,
                                            minimumSize: const Size(0, 24),
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                          ),
                                          onPressed: () => setState(
                                            () => _selected = entry.latest,
                                          ),
                                          child: Text(
                                            copy(
                                              'environment.egress.update_latest',
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                            contentPadding: EdgeInsets.zero,
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        if (widget.onCreateExit != null)
          TextButton.icon(
            key: const Key('environment-egress-create-inline'),
            onPressed: _creating ? null : () => unawaited(_createNewExit()),
            icon: const Icon(Icons.add, size: 15),
            label: Text(copy('environment.egress.profile.create')),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy('common.cancel')),
        ),
        FilledButton(
          key: const Key('environment-egress-profile-save'),
          onPressed: _loading || _failed || _creating
              ? null
              : () => Navigator.of(context).pop((profile: _selected)),
          child: Text(widget.confirmLabel ?? copy('common.save')),
        ),
      ],
    );
  }
}

sealed class EgressProfileEditIntent {
  const EgressProfileEditIntent();
  String get displayName;
}

final class EgressProfileDraft extends EgressProfileEditIntent {
  const EgressProfileDraft({required this.displayName, required this.policy});

  @override
  final String displayName;
  final TrafficEgressPolicy policy;
}

final class VlessEgressProfileDraft extends EgressProfileEditIntent {
  const VlessEgressProfileDraft({
    required this.displayName,
    required this.import,
  });
  @override
  final String displayName;
  final VlessImportIntent import;
}

/// A dialog-only private mutation intent. It has no public serialization.
final class VlessImportIntent {
  const VlessImportIntent({
    required this.uri,
    required this.resolver,
    required this.directDomains,
    this.tls,
  });
  final String uri;
  final TrafficResolverPolicy resolver;
  final String directDomains;
  final VlessTLSImportOptions? tls;

  @override
  String toString() => 'VlessImportIntent(redacted)';
}

/// Opens the editor returning an unsaved [EgressProfileEditIntent] (used by
/// direct dialog unit tests). Production pages use
/// [showEgressProfileEditorAndSave] so the dialog stays open while saving.
Future<EgressProfileEditIntent?> showEgressProfileEditor({
  required BuildContext context,
  required AppCopy copy,
  EgressProfileRevision? initial,
  Future<VlessProfileDescription> Function()? loadVlessDescription,
  bool? vlessEngineInstalled,
  String? initialProxyKind,
  String? initialResolverKind,
  String? initialDohUrl,
  EgressProfileTester? onTest,
}) => showDialog<EgressProfileEditIntent>(
  context: context,
  barrierDismissible: true,
  builder: (context) => _EgressProfileEditorDialog<EgressProfileEditIntent>(
    copy: copy,
    initial: initial,
    loadVlessDescription: loadVlessDescription,
    vlessEngineInstalled: vlessEngineInstalled,
    initialProxyKind: initialProxyKind,
    initialResolverKind: initialResolverKind,
    initialDohUrl: initialDohUrl,
    onTest: onTest,
  ),
);

/// Opens the editor and executes [onSave] inside the dialog (`network-exits-3`):
/// keeps typed input intact on any rejection/conflict/network failure, mints
/// and reuses one ID on retries, and closes only on success.
Future<EgressProfileRevision?> showEgressProfileEditorAndSave({
  required BuildContext context,
  required AppCopy copy,
  required EgressProfileSaver onSave,
  bool Function()? isCurrent,
  ValueChanged<bool>? onSavingChanged,
  Listenable? dismissSignal,
  EgressProfileRevision? initial,
  String Function()? mintId,
  Future<EgressProfileRevision?> Function()? onReload,
  Future<VlessProfileDescription> Function()? loadVlessDescription,
  bool? vlessEngineInstalled,
  String? initialProxyKind,
  String? initialResolverKind,
  String? initialDohUrl,
  EgressProfileTester? onTest,
}) => showDialog<EgressProfileRevision>(
  context: context,
  barrierDismissible: true,
  builder: (context) => _EgressProfileEditorDialog<EgressProfileRevision>(
    copy: copy,
    initial: initial,
    onSave: onSave,
    isCurrent: isCurrent,
    onSavingChanged: onSavingChanged,
    dismissSignal: dismissSignal,
    mintId: mintId,
    onReload: onReload,
    loadVlessDescription: loadVlessDescription,
    vlessEngineInstalled: vlessEngineInstalled,
    initialProxyKind: initialProxyKind,
    initialResolverKind: initialResolverKind,
    initialDohUrl: initialDohUrl,
    onTest: onTest,
  ),
);

final class _DoHPreset {
  const _DoHPreset(this.id, this.copyKey, this.url);

  final String id;
  final String copyKey;
  final String url;
}

const _customDoH = 'custom';
const _cloudflareDoHUrl = 'https://1.1.1.1/dns-query';
const _doHPresets = [
  _DoHPreset(
    'cloudflare',
    'environment.egress.doh.preset.cloudflare',
    _cloudflareDoHUrl,
  ),
  _DoHPreset(
    'google',
    'environment.egress.doh.preset.google',
    'https://8.8.8.8/dns-query',
  ),
  _DoHPreset(
    'quad9',
    'environment.egress.doh.preset.quad9',
    'https://9.9.9.9/dns-query',
  ),
];

final class _EgressProfileEditorDialog<T> extends StatefulWidget {
  const _EgressProfileEditorDialog({
    required this.copy,
    this.initial,
    this.onSave,
    this.isCurrent,
    this.onSavingChanged,
    this.dismissSignal,
    this.mintId,
    this.onReload,
    this.loadVlessDescription,
    this.vlessEngineInstalled,
    this.initialProxyKind,
    this.initialResolverKind,
    this.initialDohUrl,
    this.onTest,
  });

  final AppCopy copy;
  final EgressProfileRevision? initial;
  final EgressProfileSaver? onSave;
  final bool Function()? isCurrent;
  final ValueChanged<bool>? onSavingChanged;
  final Listenable? dismissSignal;
  final String Function()? mintId;
  final Future<EgressProfileRevision?> Function()? onReload;
  final Future<VlessProfileDescription> Function()? loadVlessDescription;
  final bool? vlessEngineInstalled;
  final String? initialProxyKind;
  final String? initialResolverKind;
  final String? initialDohUrl;
  final EgressProfileTester? onTest;

  @override
  State<_EgressProfileEditorDialog<T>> createState() =>
      _EgressProfileEditorDialogState<T>();
}

final class _EgressProfileEditorDialogState<T>
    extends State<_EgressProfileEditorDialog<T>> {
  final _formKey = GlobalKey<FormState>();
  late EgressProfileRevision? _currentInitial = widget.initial;
  late final String _profileId =
      widget.initial?.id ?? widget.mintId?.call() ?? '';

  late final TextEditingController _displayName;
  late final TextEditingController _proxyEndpoint;
  late final TextEditingController _dohUrl;
  late final TextEditingController _nodeLink;
  late final TextEditingController _directDomains;
  late String _proxyKind;
  late String _resolverKind;
  late String _resolverTransport;
  late String _dohPreset;
  bool _userPickedTransport = false;

  late String _origDisplayName;
  late String _origProxyKind;
  late String _origProxyEndpoint;
  late String _origResolverKind;
  late String _origResolverTransport;
  late String _origDohUrl;
  late String _origDirectDomains;

  bool _obscureNodeLink = true;
  bool _saving = false;
  bool _dismissed = false;
  bool _reloading = false;
  bool _conflict = false;
  bool _alreadySaved = false;
  bool _testing = false;
  EgressTestOutcome? _testOutcome;
  String? _testError;
  String? _error;
  String? _vlessRuntimeError;
  String? _tlsExternalError;

  VlessProfileDescription? _description;
  bool _descriptionLoading = false;
  bool _descriptionFailed = false;
  int _descriptionGeneration = 0;
  int _nodeContext = 0;
  VlessTLSImportOptions? _tls;
  bool _tlsValid = true;
  bool _tlsLoading = false;

  bool get _isEditing => _currentInitial != null;

  bool get _dirty =>
      _displayName.text != _origDisplayName ||
      _proxyKind != _origProxyKind ||
      _proxyEndpoint.text != _origProxyEndpoint ||
      _resolverKind != _origResolverKind ||
      _resolverTransport != _origResolverTransport ||
      _dohUrl.text != _origDohUrl ||
      _directDomains.text != _origDirectDomains ||
      _nodeLink.text.isNotEmpty ||
      _tls != null;

  bool get _usesSavedNode =>
      _nodeLink.text.trim().isEmpty &&
      _currentInitial?.policy.proxy.isVless == true;

  VlessUriParseResult? get _parsedVlessLink {
    final trimmed = _nodeLink.text.trim();
    if (_proxyKind != 'vless' || trimmed.isEmpty) return null;
    return parseVlessUri(trimmed);
  }

  bool get _showsTLS {
    if (_proxyKind != 'vless') return false;
    if (_usesSavedNode) return _description?.security == 'tls';
    final parsed = _parsedVlessLink;
    if (parsed is VlessUriValid) return parsed.security == 'tls';
    try {
      final uri = Uri.tryParse(_nodeLink.text.trim());
      return uri?.scheme == 'vless' &&
          uri?.queryParametersAll['security']?.singleOrNull == 'tls';
    } on FormatException {
      return false;
    }
  }

  bool get _savedStateUnavailable =>
      _currentInitial?.policy.proxy.isVless == true &&
      (_descriptionLoading || _descriptionFailed);

  bool get _showDirectDomains =>
      _proxyKind != 'direct' ||
      _resolverKind != 'system' ||
      _directDomains.text.trim().isNotEmpty;

  bool get _isSocks5h =>
      _proxyKind == 'socks5' &&
      _proxyEndpoint.text.trim().toLowerCase().startsWith('socks5h://');

  AppCopy get copy => widget.copy;

  @override
  void initState() {
    super.initState();
    _displayName = TextEditingController();
    _proxyEndpoint = TextEditingController();
    _dohUrl = TextEditingController();
    _nodeLink = TextEditingController();
    _directDomains = TextEditingController();
    _populateFromInitial(_currentInitial, applyPresets: true);
    for (final ctrl in [
      _displayName,
      _proxyEndpoint,
      _dohUrl,
      _nodeLink,
      _directDomains,
    ]) {
      ctrl.addListener(_onTextChanged);
    }
    widget.dismissSignal?.addListener(_onDismissSignal);
    if (_proxyKind == 'vless' &&
        _currentInitial?.policy.proxy.isVless == true) {
      unawaited(_loadDescription());
    }
  }

  void _onDismissSignal() {
    if (!_saving || _dismissed || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _removeOwnRoute());
  }

  void _removeOwnRoute() {
    if (_dismissed || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    _dismissed = true;
    _nodeLink.clear();
    _tls = null;
    Navigator.of(context).removeRoute(route);
  }

  void _closeDialog([T? result]) {
    if (_dismissed || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    _dismissed = true;
    _nodeLink.clear();
    _tls = null;
    Navigator.of(context).pop(result);
  }

  void _populateFromInitial(
    EgressProfileRevision? initial, {
    required bool applyPresets,
  }) {
    if (initial != null) {
      final policy = initial.policy;
      _displayName.text = initial.displayName;
      _proxyKind = policy.proxy.kind;
      _proxyEndpoint.text = policy.proxy.endpoint ?? '';
      _directDomains.text = policy.directDomains;
      _resolverKind = policy.resolver.kind;
      _resolverTransport = policy.resolver.transport;
      _dohUrl.text = policy.resolver.dohUrl ?? '';
      _dohPreset = _presetFor(_dohUrl.text);
      _userPickedTransport = policy.resolver.kind == 'doh';
    } else {
      _displayName.text = '';
      _proxyKind = applyPresets
          ? (widget.initialProxyKind ?? 'socks5')
          : 'socks5';
      _proxyEndpoint.text = '';
      _directDomains.text = '';
      _resolverKind = applyPresets
          ? (widget.initialResolverKind ?? 'system')
          : 'system';
      _dohUrl.text = applyPresets ? (widget.initialDohUrl ?? '') : '';
      if (_resolverKind == 'doh' && _dohUrl.text.trim().isEmpty) {
        _dohUrl.text = _cloudflareDoHUrl;
      }
      _dohPreset = _presetFor(_dohUrl.text);
      _resolverTransport = _resolverKind == 'doh' && _proxyKind != 'direct'
          ? 'proxy'
          : 'direct';
      _userPickedTransport = false;
    }
    _nodeLink.clear();
    _snapshotOriginals();
  }

  void _snapshotOriginals() {
    _origDisplayName = _displayName.text;
    _origProxyKind = _proxyKind;
    _origProxyEndpoint = _proxyEndpoint.text;
    _origResolverKind = _resolverKind;
    _origResolverTransport = _resolverTransport;
    _origDohUrl = _dohUrl.text;
    _origDirectDomains = _directDomains.text;
  }

  void _onTextChanged() {
    if (!mounted) return;
    setState(() {
      _testOutcome = null;
      _testError = null;
      _vlessRuntimeError = null;
      if (_error != null) _error = null;
    });
  }

  Future<void> _loadDescription() async {
    final generation = ++_descriptionGeneration;
    setState(() {
      _descriptionLoading = true;
      _descriptionFailed = false;
    });
    try {
      final loader = widget.loadVlessDescription;
      if (loader == null) throw UnsupportedError('Saved settings unavailable');
      final description = await loader();
      if (!mounted || generation != _descriptionGeneration) return;
      setState(() {
        _description = description;
        _descriptionLoading = false;
        if (_usesSavedNode) _clearTLS();
      });
    } on Object {
      if (!mounted || generation != _descriptionGeneration) return;
      setState(() {
        _descriptionLoading = false;
        _descriptionFailed = true;
      });
    }
  }

  void _clearTLS() {
    _nodeContext++;
    _tls = null;
    _tlsValid = true;
    _tlsLoading = false;
    _tlsExternalError = null;
  }

  @override
  void dispose() {
    widget.dismissSignal?.removeListener(_onDismissSignal);
    _descriptionGeneration++;
    _tls = null;
    for (final ctrl in [
      _displayName,
      _proxyEndpoint,
      _dohUrl,
      _nodeLink,
      _directDomains,
    ]) {
      ctrl.removeListener(_onTextChanged);
    }
    _displayName.dispose();
    _proxyEndpoint.dispose();
    _dohUrl.dispose();
    _nodeLink.clear();
    _nodeLink.dispose();
    _directDomains.dispose();
    super.dispose();
  }

  Future<void> _handlePopAttempt() async {
    if (_saving) return;
    if (!_dirty) {
      _closeDialog();
      return;
    }
    final title = _isEditing
        ? copy.format('settings.egress.discard.edit_title', {
            'name': _currentInitial!.displayName,
          })
        : copy('settings.egress.discard.title');
    final discard = await confirmDiscardChanges(
      context,
      copy: copy,
      name: _currentInitial?.displayName ?? _displayName.text.trim(),
      title: title,
    );
    if (!mounted || !discard) return;
    _closeDialog();
  }

  Future<void> _reloadInitial() async {
    final reloader = widget.onReload;
    if (reloader == null || _reloading) return;
    setState(() {
      _reloading = true;
      _error = null;
      _conflict = false;
    });
    try {
      final latest = await reloader();
      if (!mounted) return;
      setState(() {
        _reloading = false;
        if (latest != null) {
          _currentInitial = latest;
          _populateFromInitial(latest, applyPresets: false);
          _clearTLS();
        }
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _reloading = false;
        _error = copy('settings.egress.load_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final theme = Theme.of(context).textTheme;
    final muted = theme.bodySmall?.copyWith(color: colors.textMuted);
    final maxHeight = math.min(650.0, MediaQuery.sizeOf(context).height - 48);
    final vlessParsed = _parsedVlessLink;
    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handlePopAttempt());
      },
      child: AlertDialog(
        insetPadding: ViberDialogInsets.inset,
        titlePadding: ViberDialogInsets.title,
        contentPadding: ViberDialogInsets.content,
        actionsPadding: ViberDialogInsets.actions,
        constraints: const BoxConstraints(
          maxWidth: ViberMetrics.dialogStandardWidth + ViberSpacing.xl * 2,
        ),
        title: ViberDialogHeader(
          title: copy(
            _isEditing ? 'settings.egress.edit' : 'settings.egress.create',
          ),
          copy: copy,
          closeEnabled: !_saving,
          onClose: () => unawaited(_handlePopAttempt()),
        ),
        content: SizedBox(
          key: const Key('settings-egress-profile-dialog'),
          width: ViberMetrics.dialogStandardWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Form(
              key: _formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CompactLabeledControl(
                      label: copy('settings.egress.name'),
                      child: TextFormField(
                        key: const Key('egress-profile-display-name'),
                        controller: _displayName,
                        autofocus: true,
                        enabled: !_saving,
                        decoration: InputDecoration(
                          hintText: copy('settings.egress.name_hint'),
                        ),
                        validator: (value) =>
                            value == null ||
                                value.trim().isEmpty ||
                                value.trim().length > 96
                            ? copy('settings.egress.validation.name')
                            : null,
                      ),
                    ),
                    const SizedBox(height: 9),
                    CompactLabeledControl(
                      label: copy('environment.egress.proxy.label'),
                      detail: copy(
                        'environment.egress.proxy.$_proxyKind.detail',
                      ),
                      child: CompactSelectField<String>(
                        key: const Key('egress-profile-proxy-kind'),
                        initialValue: _proxyKind,
                        isExpanded: true,
                        items: [
                          for (final kind in const [
                            'direct',
                            'socks5',
                            'vless',
                          ])
                            DropdownMenuItem(
                              key: Key('egress-profile-proxy-$kind'),
                              value: kind,
                              child: Text(
                                copy('environment.egress.proxy.$kind'),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => _setProxy(value ?? 'direct'),
                      ),
                    ),
                    if (_proxyKind == 'socks5') ...[
                      const SizedBox(height: 9),
                      CompactLabeledControl(
                        label: copy('environment.egress.proxy.endpoint'),
                        detail: _isSocks5h
                            ? copy('environment.egress.proxy.socks5h_note')
                            : null,
                        child: TextFormField(
                          key: const Key('egress-profile-proxy-endpoint'),
                          controller: _proxyEndpoint,
                          enabled: !_saving,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            hintText: copy(
                              'environment.egress.proxy.endpoint_hint',
                            ),
                          ),
                          validator: _validateProxy,
                        ),
                      ),
                    ],
                    if (_proxyKind == 'vless') ...[
                      if (widget.vlessEngineInstalled
                          case final installed?) ...[
                        const SizedBox(height: 6),
                        Text(
                          copy(
                            installed
                                ? 'settings.access.vless.installed'
                                : 'settings.access.vless.absent',
                          ),
                          key: const Key('egress-profile-vless-engine'),
                          style: muted,
                        ),
                      ],
                      const SizedBox(height: 9),
                      CompactLabeledControl(
                        label: copy('environment.egress.vless.link'),
                        detail: copy(
                          _currentInitial?.policy.proxy.isVless == true
                              ? 'environment.egress.vless.saved'
                              : 'environment.egress.vless.supported',
                        ),
                        child: TextFormField(
                          key: const Key('egress-profile-vless-uri'),
                          controller: _nodeLink,
                          enabled: !_saving,
                          obscureText: _obscureNodeLink,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            hintText: copy(
                              'environment.egress.vless.link_hint',
                            ),
                            suffixIcon: IconButton(
                              key: const Key('egress-profile-vless-reveal'),
                              tooltip: copy(
                                _obscureNodeLink
                                    ? 'environment.egress.vless.reveal'
                                    : 'environment.egress.vless.hide',
                              ),
                              icon: Icon(
                                _obscureNodeLink
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 16,
                              ),
                              onPressed: () => setState(
                                () => _obscureNodeLink = !_obscureNodeLink,
                              ),
                            ),
                          ),
                          onChanged: (_) => setState(() {
                            _clearTLS();
                            _vlessRuntimeError = null;
                          }),
                          validator: _validateVlessLink,
                        ),
                      ),
                      if (vlessParsed is VlessUriValid) ...[
                        const SizedBox(height: 4),
                        Text(
                          vlessParsed.summary(copy),
                          key: const Key('egress-profile-vless-readback'),
                          style: theme.bodySmall?.copyWith(
                            color: colors.verified,
                          ),
                        ),
                      ] else if (vlessParsed is VlessUriInvalid) ...[
                        const SizedBox(height: 4),
                        Text(
                          vlessParsed.message(copy),
                          key: const Key('egress-profile-vless-inline-error'),
                          style: theme.bodySmall?.copyWith(
                            color: colors.danger,
                          ),
                        ),
                      ] else if (_vlessRuntimeError case final vlessErr?) ...[
                        const SizedBox(height: 4),
                        Text(
                          vlessErr,
                          key: const Key('egress-profile-vless-inline-error'),
                          style: theme.bodySmall?.copyWith(
                            color: colors.danger,
                          ),
                        ),
                      ],
                      if (_descriptionLoading)
                        CompactLoadingMessage(label: copy('common.loading')),
                      if (_descriptionFailed) ...[
                        InlineNotice(
                          message: copy('environment.egress.tls.load_failed'),
                          error: true,
                        ),
                        OutlinedButton.icon(
                          key: const Key('vless-settings-retry'),
                          onPressed: _loadDescription,
                          icon: const Icon(Icons.refresh, size: 15),
                          label: Text(copy('common.retry')),
                        ),
                      ],
                      if (_showsTLS) ...[
                        const SizedBox(height: 9),
                        VlessTLSFields(
                          key: ValueKey(_nodeContext),
                          copy: copy,
                          savedMode: _usesSavedNode
                              ? _description?.trustMode
                              : null,
                          externalError: _tlsExternalError,
                          onLoadingChanged: (loading) {
                            if (_tlsLoading != loading) {
                              setState(() => _tlsLoading = loading);
                            }
                          },
                          onChanged: (tls, valid) => setState(() {
                            _tls = tls;
                            _tlsValid = valid;
                            if (valid) _tlsExternalError = null;
                          }),
                        ),
                      ],
                    ],
                    if (_showDirectDomains) ...[
                      const SizedBox(height: 9),
                      CompactLabeledControl(
                        label: copy(
                          _proxyKind == 'direct' && _resolverKind == 'doh'
                              ? 'environment.egress.direct_domains.doh_label'
                              : 'environment.egress.direct_domains',
                        ),
                        help: copy('environment.egress.direct_domains.detail'),
                        copy: copy,
                        child: TextFormField(
                          key: const Key('egress-profile-direct-domains'),
                          controller: _directDomains,
                          enabled: !_saving,
                          minLines: 2,
                          maxLines: 4,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            hintText: copy(
                              'environment.egress.direct_domains.hint',
                            ),
                          ),
                          validator: _validateDirectDomains,
                        ),
                      ),
                    ],
                    const SizedBox(height: 9),
                    CompactLabeledControl(
                      label: copy('environment.egress.resolver.label'),
                      detail: _proxyKind != 'direct'
                          ? copy('environment.egress.resolver.proxy_note')
                          : null,
                      child: CompactSelectField<String>(
                        key: const Key('egress-profile-resolver-kind'),
                        initialValue: _resolverKind,
                        isExpanded: true,
                        items: [
                          DropdownMenuItem(
                            key: const Key('egress-profile-resolver-system'),
                            value: 'system',
                            child: Text(
                              copy('environment.egress.resolver.system'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            key: const Key('egress-profile-resolver-doh'),
                            value: 'doh',
                            child: Text(
                              copy('environment.egress.resolver.doh_option'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => _setResolver(value ?? 'system'),
                      ),
                    ),
                    if (_resolverKind == 'doh') ...[
                      const SizedBox(height: 9),
                      CompactLabeledControl(
                        label: copy('environment.egress.doh.service'),
                        child: CompactSelectField<String>(
                          key: const Key('egress-profile-doh-preset'),
                          initialValue: _dohPreset,
                          isExpanded: true,
                          items: [
                            for (final preset in _doHPresets)
                              DropdownMenuItem(
                                key: Key('egress-profile-doh-${preset.id}'),
                                value: preset.id,
                                child: Text(copy(preset.copyKey)),
                              ),
                            DropdownMenuItem(
                              key: const Key('egress-profile-doh-custom'),
                              value: _customDoH,
                              child: Text(
                                copy('environment.egress.doh.preset.custom'),
                              ),
                            ),
                          ],
                          onChanged: _saving
                              ? null
                              : (value) => _setPreset(value ?? _customDoH),
                        ),
                      ),
                      const SizedBox(height: 9),
                      if (_dohPreset == _customDoH)
                        CompactLabeledControl(
                          label: copy('environment.egress.doh.url'),
                          detail: copy('environment.egress.doh.url_detail'),
                          child: TextFormField(
                            key: const Key('egress-profile-doh-url'),
                            controller: _dohUrl,
                            enabled: !_saving,
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: InputDecoration(
                              hintText: copy('environment.egress.doh.url_hint'),
                            ),
                            validator: _validateDoH,
                          ),
                        )
                      else
                        CompactLabeledControl(
                          label: copy('environment.egress.doh.endpoint'),
                          child: _ReadOnlyValue(text: _dohUrl.text),
                        ),
                      if (_proxyKind != 'direct') ...[
                        const SizedBox(height: 9),
                        CompactLabeledControl(
                          label: copy('environment.egress.doh.transport'),
                          child: CompactSelectField<String>(
                            key: const Key('egress-profile-doh-transport'),
                            initialValue: _resolverTransport,
                            isExpanded: true,
                            items: [
                              for (final transport in const ['direct', 'proxy'])
                                DropdownMenuItem(
                                  key: Key(
                                    transport == 'proxy'
                                        ? 'egress-profile-doh-via-proxy'
                                        : 'egress-profile-doh-direct',
                                  ),
                                  value: transport,
                                  child: Text(
                                    copy(
                                      transport == 'proxy' &&
                                              _proxyKind == 'vless'
                                          ? 'environment.egress.doh.transport.vless'
                                          : 'environment.egress.doh.transport.$transport',
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: _saving
                                ? null
                                : (value) => setState(() {
                                    _userPickedTransport = true;
                                    _resolverTransport = value ?? 'direct';
                                  }),
                          ),
                        ),
                      ],
                    ],
                    if (_testOutcome case final outcome?) ...[
                      const SizedBox(height: 10),
                      InlineNotice(
                        key: const Key('egress-profile-test-result'),
                        message: formatEgressTestOutcome(copy, outcome),
                        error: !outcome.ok,
                      ),
                    ] else if (_testError case final testErr?) ...[
                      const SizedBox(height: 10),
                      InlineNotice(
                        key: const Key('egress-profile-test-result'),
                        message: testErr,
                        error: true,
                      ),
                    ],
                    if (_error case final error?) ...[
                      const SizedBox(height: 10),
                      InlineNotice(
                        key: const Key('egress-profile-form-error'),
                        message: error,
                        error: !_alreadySaved,
                        actionLabel: _conflict && widget.onReload != null
                            ? copy('settings.egress.reload')
                            : null,
                        onAction: _conflict && widget.onReload != null
                            ? () => unawaited(_reloadInitial())
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        actions: [
          if (widget.onTest != null)
            OutlinedButton.icon(
              key: const Key('egress-profile-test-connection'),
              onPressed:
                  _saving || _testing || _savedStateUnavailable || _tlsLoading
                  ? null
                  : () => unawaited(_testConnection()),
              icon: _testing
                  ? const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 1.8),
                    )
                  : const Icon(Icons.network_check_rounded, size: 15),
              label: Text(
                copy(
                  _testing
                      ? 'network_exits.testing'
                      : 'network_exits.test_connection',
                ),
              ),
            ),
          TextButton(
            onPressed: _saving ? null : () => unawaited(_handlePopAttempt()),
            child: Text(copy('common.cancel')),
          ),
          FilledButton(
            key: const Key('egress-profile-publish'),
            onPressed: _saving || _savedStateUnavailable || _tlsLoading
                ? null
                : () => unawaited(_save()),
            child: _saving
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      ),
                      const SizedBox(width: 8),
                      Text(copy('settings.egress.saving')),
                    ],
                  )
                : Text(
                    copy(
                      _isEditing
                          ? 'common.save'
                          : 'settings.egress.create_action',
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  void _setProxy(String value) => setState(() {
    _clearTLS();
    _proxyKind = value;
    if (value != 'vless') _nodeLink.clear();
    _error = null;
    _vlessRuntimeError = null;
    _testOutcome = null;
    _testError = null;
    if (value == 'direct') {
      _resolverTransport = 'direct';
    } else if (_resolverKind == 'doh' && !_userPickedTransport) {
      _resolverTransport = 'proxy';
    }
  });

  void _setResolver(String value) => setState(() {
    _resolverKind = value;
    _error = null;
    _testOutcome = null;
    _testError = null;
    if (value == 'system') {
      _resolverTransport = 'direct';
    } else if (value == 'doh') {
      if (_dohUrl.text.trim().isEmpty) {
        _dohPreset = 'cloudflare';
        _dohUrl.text = _cloudflareDoHUrl;
      }
      if (_proxyKind == 'direct') {
        _resolverTransport = 'direct';
      } else if (!_userPickedTransport) {
        _resolverTransport = 'proxy';
      }
    }
  });

  void _setPreset(String value) => setState(() {
    _dohPreset = value;
    _error = null;
    _testOutcome = null;
    _testError = null;
    for (final preset in _doHPresets) {
      if (preset.id == value) _dohUrl.text = preset.url;
    }
  });

  String? _validateProxy(String? value) {
    if (_proxyKind != 'socks5') return null;
    final parsed = parseSocks5ProxyInput(value ?? '');
    return switch (parsed.status) {
      Socks5ProxyInputStatus.valid => null,
      Socks5ProxyInputStatus.httpScheme => copy(
        'environment.egress.validation.proxy_http',
      ),
      Socks5ProxyInputStatus.invalid => copy(
        'environment.egress.validation.proxy',
      ),
    };
  }

  String? _validateVlessLink(String? value) {
    if (_proxyKind != 'vless') return null;
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return _currentInitial?.policy.proxy.isVless == true
          ? null
          : copy('environment.egress.validation.vless');
    }
    final parsed = parseVlessUri(trimmed);
    if (parsed is VlessUriInvalid) {
      // Return empty error text here when inline error widget displays the
      // full formatted message right underneath, or return the message so
      // Form.validate() rejects cleanly.
      return parsed.message(copy);
    }
    return null;
  }

  String? _validateDirectDomains(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return isValidDirectDomainsInput(value)
        ? null
        : copy('environment.egress.validation.direct_domains');
  }

  String? _validateDoH(String? value) {
    if (_resolverKind != 'doh') return null;
    try {
      TrafficResolverPolicy.fromJson({
        'kind': 'doh',
        'dohUrl': value?.trim() ?? '',
        'transport': _proxyKind != 'direct' ? _resolverTransport : 'direct',
      }, 'resolver');
      return null;
    } on ControlContractException {
      return copy('environment.egress.validation.doh');
    }
  }

  TrafficResolverPolicy _buildResolver() => TrafficResolverPolicy.fromJson({
    'kind': _resolverKind,
    'transport': _resolverKind == 'doh' && _proxyKind != 'direct'
        ? _resolverTransport
        : 'direct',
    if (_resolverKind == 'doh') 'dohUrl': _dohUrl.text.trim(),
  }, 'resolver');

  String _normalizedSocks5Endpoint() {
    final parsed = parseSocks5ProxyInput(_proxyEndpoint.text);
    return parsed.status == Socks5ProxyInputStatus.valid
        ? parsed.endpoint
        : _proxyEndpoint.text.trim();
  }

  Future<void> _testConnection() async {
    final tester = widget.onTest;
    if (tester == null || _testing || _saving) return;
    setState(() {
      _testOutcome = null;
      _testError = null;
      _tlsExternalError = null;
    });
    if (_showsTLS && !_tlsValid) {
      setState(
        () => _tlsExternalError = copy('environment.egress.tls.required'),
      );
      return;
    }
    // Validate connection fields without requiring a name yet.
    final proxyErr = _validateProxy(_proxyEndpoint.text);
    final vlessErr = _validateVlessLink(_nodeLink.text);
    final domainsErr = _validateDirectDomains(_directDomains.text);
    final dohErr = _validateDoH(_dohUrl.text);
    if (proxyErr != null ||
        vlessErr != null ||
        domainsErr != null ||
        dohErr != null) {
      _formKey.currentState?.validate();
      return;
    }
    setState(() => _testing = true);
    try {
      final resolver = _buildResolver();
      final EgressTestOutcome outcome;
      if (_proxyKind == 'vless') {
        outcome = await tester(
          vless: VlessTestInput(
            egressId: _currentInitial?.id,
            expectedRevision: _currentInitial?.revision,
            uri: _nodeLink.text.trim(),
            tls: _showsTLS ? _tls : null,
            resolver: resolver,
            directDomains: _directDomains.text,
          ),
        );
      } else {
        final policy = TrafficEgressPolicy.fromJson({
          'proxy': {
            'kind': _proxyKind,
            if (_proxyKind == 'socks5') 'endpoint': _normalizedSocks5Endpoint(),
          },
          'resolver': resolver.toJson(),
          'directDomains': _directDomains.text,
        }, 'egressProfile.policy');
        outcome = await tester(policy: policy);
      }
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOutcome = outcome;
      });
    } on ControlProblem catch (problem) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testError = problem.status == 422
            ? copy('settings.egress.save_rejected')
            : copy('settings.egress.save_unavailable');
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testError = copy('settings.egress.save_unavailable');
      });
    }
  }

  Future<void> _save() async {
    if (_saving || _savedStateUnavailable || _tlsLoading) return;
    setState(() {
      _error = null;
      _conflict = false;
      _alreadySaved = false;
      _vlessRuntimeError = null;
      _tlsExternalError = null;
    });
    if (_showsTLS && !_tlsValid) {
      setState(
        () => _tlsExternalError = copy('environment.egress.tls.required'),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    late final EgressProfileEditIntent intent;
    try {
      final resolver = _buildResolver();
      if (_proxyKind == 'vless' &&
          (_nodeLink.text.trim().isNotEmpty || _tls != null)) {
        intent = VlessEgressProfileDraft(
          displayName: _displayName.text.trim(),
          import: VlessImportIntent(
            uri: _nodeLink.text.trim(),
            resolver: resolver,
            directDomains: _directDomains.text,
            tls: _showsTLS ? _tls : null,
          ),
        );
      } else {
        final policy = TrafficEgressPolicy.fromJson({
          'proxy': _proxyKind == 'vless'
              ? _currentInitial!.policy.proxy.toJson()
              : {
                  'kind': _proxyKind,
                  if (_proxyKind == 'socks5')
                    'endpoint': _normalizedSocks5Endpoint(),
                },
          'resolver': resolver.toJson(),
          'directDomains': _directDomains.text,
        }, 'egressProfile.policy');
        intent = EgressProfileDraft(
          displayName: _displayName.text.trim(),
          policy: policy,
        );
      }
    } on ControlContractException {
      setState(() => _error = copy('environment.egress.validation.policy'));
      return;
    }

    final saver = widget.onSave;
    if (saver == null) {
      _closeDialog(intent as T);
      return;
    }

    if (widget.isCurrent != null && !widget.isCurrent!()) {
      _closeDialog();
      return;
    }

    setState(() => _saving = true);
    widget.onSavingChanged?.call(true);
    try {
      final saved = await saver(_profileId, intent);
      if (!mounted) return;
      widget.onSavingChanged?.call(false);
      if (widget.isCurrent != null && !widget.isCurrent!()) {
        _closeDialog();
        return;
      }
      _closeDialog(saved as T);
    } on UnsupportedError {
      if (!mounted) return;
      widget.onSavingChanged?.call(false);
      if (widget.isCurrent != null && !widget.isCurrent!()) {
        _closeDialog();
        return;
      }
      setState(() {
        _saving = false;
        _error = copy('environment.egress.vless.preview_unsupported');
      });
    } on ControlProblem catch (problem) {
      if (!mounted) return;
      widget.onSavingChanged?.call(false);
      if (widget.isCurrent != null && !widget.isCurrent!()) {
        _closeDialog();
        return;
      }
      setState(() {
        _saving = false;
        if (problem.status == 422) {
          if (_proxyKind == 'vless' &&
              (problem.detail?.toLowerCase().contains('vless') ?? false)) {
            _vlessRuntimeError = copy('environment.egress.validation.vless');
          } else {
            _error = copy('settings.egress.save_rejected');
          }
        } else if (problem.status == 409) {
          if (!_isEditing) {
            _alreadySaved = true;
            _error = copy('settings.egress.already_saved');
          } else {
            _conflict = true;
            _error = copy('settings.egress.save_conflict');
          }
        } else if (problem.status == 503) {
          _error = copy('settings.egress.save_unavailable');
        } else {
          _error = copy('settings.egress.profile_unconfirmed');
        }
      });
    } on Object {
      if (!mounted) return;
      widget.onSavingChanged?.call(false);
      if (widget.isCurrent != null && !widget.isCurrent!()) {
        _closeDialog();
        return;
      }
      setState(() {
        _saving = false;
        _error = copy('settings.egress.profile_unconfirmed');
      });
    }
  }

  String _presetFor(String url) {
    for (final preset in _doHPresets) {
      if (preset.url == url) return preset.id;
    }
    return _customDoH;
  }
}

final class _ReadOnlyValue extends StatelessWidget {
  const _ReadOnlyValue({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    height: ViberMetrics.controlHeight,
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      color: context.viberColors.panelRaised,
      border: Border.all(color: context.viberColors.divider),
      borderRadius: ViberMetrics.controlRadius,
    ),
    child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}
