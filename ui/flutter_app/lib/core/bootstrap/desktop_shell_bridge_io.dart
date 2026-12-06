import 'dart:async';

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
      !_customChannel &&
      ServicesBinding.instance.defaultBinaryMessenger.runtimeType
          .toString()
          .contains('Test');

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
    if (!_supported || _inFlutterTest) return null;
    try {
      final zone = await _channel
          .invokeMethod<String>('getLocalTimeZone')
          .timeout(const Duration(milliseconds: 500));
      final trimmed = zone?.trim();
      return trimmed == null || trimmed.isEmpty ? null : trimmed;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  @override
  void dispose() {
    _navigationHandler = null;
    if (_supported) {
      _channel.setMethodCallHandler(null);
    }
  }
}
