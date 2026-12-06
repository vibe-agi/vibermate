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
  void dispose() {
    web.document.title = _baseTitle;
  }
}
