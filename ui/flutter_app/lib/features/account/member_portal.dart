import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api/control_models.dart';
import '../../core/bootstrap/desktop_shell_bridge.dart';
import '../../core/bootstrap/runtime_connection.dart';
import '../../core/design/viber_theme.dart';
import '../../core/design/vibermate_mark.dart';
import '../../core/i18n/app_copy.dart';
import '../workbench/usage_dashboard_view.dart';
import 'web_account_controls.dart';

final class MemberPortal extends StatefulWidget {
  const MemberPortal({
    required this.runtime,
    required this.copy,
    required this.onSignOut,
    this.shellBridge,
    this.localTimeZone,
    super.key,
  });

  final RuntimeConnection runtime;
  final AppCopy copy;
  final Future<void> Function() onSignOut;
  final DesktopShellBridge? shellBridge;
  final String? localTimeZone;

  @override
  State<MemberPortal> createState() => _MemberPortalState();
}

final class _MemberPortalState extends State<MemberPortal>
    with WidgetsBindingObserver {
  RuntimeUsageReport? _report;
  bool _loading = true;
  String? _error;
  int _rangeDays = 7;
  int _previousRangeDays = 7;
  Timer? _poller;
  bool _visible = true;
  int? _requestRange;
  int _generation = 0;
  String _timeZone = 'UTC';
  bool _timeZoneFallback = false;
  bool _timeZoneResolved = false;
  DesktopShellBridge? _ownedBridge;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poller = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_visible) unawaited(_load());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _poller?.cancel();
    _ownedBridge?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _visible = false;
    } else if (state == AppLifecycleState.resumed && !_visible) {
      _visible = true;
      unawaited(_load());
    }
  }

  static String? _sanitizeTimeZone(String? raw) {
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

  Future<void> _ensureTimeZone() async {
    if (_timeZoneResolved) return;
    final override = _sanitizeTimeZone(widget.localTimeZone);
    if (override != null) {
      _timeZone = override;
      _timeZoneFallback = false;
      _timeZoneResolved = true;
      return;
    }
    final bridge =
        widget.shellBridge ?? (_ownedBridge ??= PlatformDesktopShellBridge());
    final resolved = _sanitizeTimeZone(await bridge.localTimeZone());
    if (!mounted) return;
    if (resolved != null) {
      _timeZone = resolved;
      _timeZoneFallback = false;
    } else {
      _timeZone = 'UTC';
      _timeZoneFallback = true;
    }
    _timeZoneResolved = true;
  }

  Future<void> _load() async {
    if (!mounted || _requestRange == _rangeDays) return;
    _requestRange = _rangeDays;
    final requestedDays = _rangeDays;
    final generation = ++_generation;
    if (!_loading) setState(() => _loading = true);
    try {
      await _ensureTimeZone();
      if (!mounted || generation != _generation) return;
      final now = _timeZoneFallback ? DateTime.now().toUtc() : DateTime.now();
      final until = DateTime.utc(
        now.year,
        now.month,
        now.day,
      ).add(const Duration(days: 1));
      final from = until.subtract(Duration(days: requestedDays));
      String date(DateTime value) =>
          '${value.year.toString().padLeft(4, '0')}-'
          '${value.month.toString().padLeft(2, '0')}-'
          '${value.day.toString().padLeft(2, '0')}';
      final report = await widget.runtime.api.runtimeUsage(
        RuntimeUsageQuery(
          from: date(from),
          until: date(until),
          timeZone: _timeZone,
        ),
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _report = report;
        _previousRangeDays = requestedDays;
        _loading = false;
        _error = null;
      });
    } on Object {
      if (!mounted || generation != _generation) return;
      setState(() {
        _rangeDays = _previousRangeDays;
        _loading = false;
        _error = widget.copy('usage.unavailable');
      });
    } finally {
      if (generation == _generation) _requestRange = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final principal = widget.runtime.webPrincipal!;
    return Scaffold(
      body: Column(
        children: [
          Container(
            height: ViberMetrics.toolbarHeight,
            color: context.viberColors.panel,
            padding: const EdgeInsets.symmetric(horizontal: ViberSpacing.lg),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 500;
                return Row(
                  children: [
                    const ViberMateMark(size: 23, framed: true),
                    const SizedBox(width: ViberSpacing.md),
                    Text(
                      widget.copy('app.name'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (!compact) ...[
                      const SizedBox(width: ViberSpacing.md),
                      Text(
                        widget.copy('usage.personal.nav'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.viberColors.textMuted,
                        ),
                      ),
                    ],
                    const Spacer(),
                    WebAccountButton(
                      principal: principal,
                      copy: widget.copy,
                      compact: compact,
                      onChangePassword: widget.runtime.changePassword,
                      onSignOut: widget.onSignOut,
                    ),
                  ],
                );
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: PersonalUsageDashboard(
              rangeDays: _rangeDays,
              onRangeChanged: (days) {
                if (days == _rangeDays) return;
                setState(() {
                  _previousRangeDays = _rangeDays;
                  _rangeDays = days;
                });
                unawaited(_load());
              },
              loadPage: widget.runtime.api.runtimeUsage,
              report: _report,
              loading: _loading,
              error: _error,
              timeZoneFallback: _timeZoneFallback,
              onRefresh: () => unawaited(_load()),
              copy: widget.copy,
            ),
          ),
          const Divider(height: 1),
          Container(
            height: 25,
            color: context.viberColors.panel,
            padding: const EdgeInsets.symmetric(horizontal: ViberSpacing.md),
            child: Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 7,
                  color: context.viberColors.verified,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.runtime.targetLabel,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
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
