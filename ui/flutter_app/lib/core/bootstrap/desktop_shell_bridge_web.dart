import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'desktop_shell_bridge_contract.dart';

final class PlatformDesktopShellBridge implements DesktopShellBridge {
  PlatformDesktopShellBridge();

  static const _baseTitle = 'ViberMate';

  @override
  void setNavigationHandler(ShellNavigationHandler? handler) {}

  @override
  Future<void> setApprovalBadge(int count) async {
    web.document.title = count > 0 ? '($count) $_baseTitle' : _baseTitle;
  }

  @override
  Future<void> notifyApproval({
    required String id,
    required String title,
    required String body,
  }) async {}

  @override
  Future<void> setActiveRuns({
    required int count,
    required String quitTitle,
    required String quitBody,
    required String cancelLabel,
    required String quitLabel,
  }) async {}

  @override
  Future<String?> localTimeZone() async {
    try {
      final intl = globalContext['Intl'];
      if (intl == null || !intl.isA<JSObject>()) return null;
      final ctor = (intl as JSObject)['DateTimeFormat'];
      if (ctor == null || !ctor.isA<JSFunction>()) return null;
      final formatter = (ctor as JSFunction).callAsConstructor<JSObject>();
      final resolved = formatter.callMethod<JSAny?>('resolvedOptions'.toJS);
      if (resolved == null || !resolved.isA<JSObject>()) return null;
      final zone = (resolved as JSObject)['timeZone'];
      if (zone != null && zone.isA<JSString>()) {
        final trimmed = (zone as JSString).toDart.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    } catch (_) {
      // Fall back to UTC with an explicit notice when unreadable.
    }
    return null;
  }

  @override
  void dispose() {
    web.document.title = _baseTitle;
  }
}
