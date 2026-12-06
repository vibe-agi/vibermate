import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  var activeManagedRunCount: Int = 0
  var quitAlertTitle: String = "Quit ViberMate?"
  var quitAlertBody: String =
    "Agents are connected through ViberMate. They keep running, but can't reach their service until you open ViberMate again."
  var quitCancelLabel: String = "Cancel"
  var quitConfirmLabel: String = "Quit"
  private var systemPoweringOff = false

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(handleSystemPowerOff(_:)),
      name: NSWorkspace.willPowerOffNotification,
      object: nil
    )
  }

  deinit {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
  }

  @objc private func handleSystemPowerOff(_ notification: Notification) {
    systemPoweringOff = true
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return activeManagedRunCount == 0
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldTerminate(
    _ sender: NSApplication
  ) -> NSApplication.TerminateReply {
    if activeManagedRunCount > 0 && !systemPoweringOff {
      let alert = NSAlert()
      alert.messageText = quitAlertTitle
      alert.informativeText = quitAlertBody
      alert.alertStyle = .warning
      alert.addButton(withTitle: quitCancelLabel)
      alert.addButton(withTitle: quitConfirmLabel)
      if alert.runModal() != .alertSecondButtonReturn {
        return .terminateCancel
      }
    }
    do {
      for case let window as MainFlutterWindow in sender.windows {
        try window.prepareForApplicationTermination()
      }
      return .terminateNow
    } catch {
      // Preference persistence is part of a graceful Desktop shutdown. Refuse
      // the termination request if the last validated workbench state could
      // not be atomically committed; packaged acceptance treats this as a
      // bounded, visible failure instead of silently claiming a clean exit.
      return .terminateCancel
    }
  }
}
