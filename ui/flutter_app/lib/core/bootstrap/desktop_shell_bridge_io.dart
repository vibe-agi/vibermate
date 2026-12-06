import 'dart:async';
import 'dart:io' show Link, Platform;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import 'desktop_shell_bridge_contract.dart';

final class PlatformDesktopShellBridge implements DesktopShellBridge {
  PlatformDesktopShellBridge({MethodChannel? channel})
    : _customChannel = channel != null,
      _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'io.vibermate.desktop/shell';

  final bool _customChannel;
  final MethodChannel _channel;
  ShellNavigationHandler? _navigationHandler;

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  bool get _inFlutterTest =>
      !_customChannel && Platform.environment['FLUTTER_TEST'] == 'true';

  @override
  void setNavigationHandler(ShellNavigationHandler? handler) {
    _navigationHandler = handler;
    if (!_supported) return;
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'navigate' && call.arguments is String) {
        _navigationHandler?.call(call.arguments as String);
      }
      return null;
    });
  }

  @override
  Future<void> setApprovalBadge(int count) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setApprovalBadge', {'count': count});
    } on MissingPluginException {
      // Headless widget tests and non-packaged runs have no native channel.
    } on PlatformException {
      // Best-effort shell hint.
    }
  }

  @override
  Future<void> notifyApproval({
    required String id,
    required String title,
    required String body,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('notifyApproval', {
        'id': id,
        'title': title,
        'body': body,
      });
    } on MissingPluginException {
      // Headless widget tests and non-packaged runs have no native channel.
    } on PlatformException {
      // Best-effort background notification.
    }
  }

  @override
  Future<void> setActiveRuns({
    required int count,
    required String quitTitle,
    required String quitBody,
    required String cancelLabel,
    required String quitLabel,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setActiveRuns', {
        'count': count,
        'quitTitle': quitTitle,
        'quitBody': quitBody,
        'cancelLabel': cancelLabel,
        'quitLabel': quitLabel,
      });
    } on MissingPluginException {
      // Headless widget tests and non-packaged runs have no native channel.
    } on PlatformException {
      // Best-effort native termination guard.
    }
  }

  @override
  Future<String?> localTimeZone() async {
    if (_inFlutterTest) return null;
    if (_supported) {
      try {
        final zone = await _channel
            .invokeMethod<String>('getLocalTimeZone')
            .timeout(const Duration(milliseconds: 500));
        final trimmed = zone?.trim();
        if (trimmed != null && trimmed.isNotEmpty) return trimmed;
      } on MissingPluginException {
        // Fall through to localtime symlink lookup.
      } on PlatformException {
        // Fall through to localtime symlink lookup.
      } on TimeoutException {
        // Fall through to localtime symlink lookup.
      }
    }
    return _readPosixLocalTimeZone();
  }

  static String? _readPosixLocalTimeZone() {
    try {
      final resolved = Link('/etc/localtime').resolveSymbolicLinksSync();
      const marker = 'zoneinfo/';
      final idx = resolved.indexOf(marker);
      if (idx >= 0) {
        final zone = resolved.substring(idx + marker.length).trim();
        if (zone.isNotEmpty) return zone;
      }
    } catch (_) {
      // Unreadable or non-POSIX host; caller falls back to UTC with notice.
    }
    return null;
  }

  @override
  void dispose() {
    _navigationHandler = null;
    if (_supported) {
      _channel.setMethodCallHandler(null);
    }
  }
}
