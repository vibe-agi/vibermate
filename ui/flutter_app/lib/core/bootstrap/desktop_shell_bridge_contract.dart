typedef ShellNavigationHandler = void Function(String target);

/// Platform shell integration for approval attention (Dock badge, macOS
/// background notifications, web tab title), active managed run quit guards,
/// and macOS native menu bar navigation.
abstract interface class DesktopShellBridge {
  void setNavigationHandler(ShellNavigationHandler? handler);

  Future<void> setApprovalBadge(int count);

  Future<void> notifyApproval({
    required String id,
    required String title,
    required String body,
  });

  Future<void> setActiveRuns({
    required int count,
    required String quitTitle,
    required String quitBody,
    required String cancelLabel,
    required String quitLabel,
  });

  /// Returns this computer's IANA time-zone identifier (for example
  /// `Asia/Shanghai` or `America/Los_Angeles`), or null if it cannot be read.
  Future<String?> localTimeZone();

  void dispose();
}

final class NoopDesktopShellBridge implements DesktopShellBridge {
  const NoopDesktopShellBridge();

  @override
  void setNavigationHandler(ShellNavigationHandler? handler) {}

  @override
  Future<void> setApprovalBadge(int count) async {}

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
  Future<String?> localTimeZone() async => null;

  @override
  void dispose() {}
}
