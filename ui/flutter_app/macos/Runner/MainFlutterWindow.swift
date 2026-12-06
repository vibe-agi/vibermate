import Cocoa
import CryptoKit
import Darwin
import FlutterMacOS
import Security
import UniformTypeIdentifiers
import UserNotifications

enum WorkbenchWindowTheme: String {
  case system
  case light
  case dark

  static func fromPreferences(_ encoded: String?) -> WorkbenchWindowTheme {
    guard let encoded,
          let data = encoded.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data),
          let payload = object as? [String: Any],
          let value = payload["theme"] as? String,
          let theme = WorkbenchWindowTheme(rawValue: value) else {
      return .system
    }
    return theme
  }

  var appearance: NSAppearance? {
    switch self {
    case .system:
      return nil
    case .light:
      return NSAppearance(named: .aqua)
    case .dark:
      return NSAppearance(named: .darkAqua)
    }
  }

  func apply(to window: NSWindow) {
    window.appearance = appearance
    window.backgroundColor = .windowBackgroundColor
  }
}

class MainFlutterWindow: NSWindow {
  private static let preferencesChannelName = "io.vibermate.desktop/preferences"
  private static let rootTrustInstallerChannelName =
    "io.vibermate.desktop/root-trust-installer"
  private static let shellChannelName = "io.vibermate.desktop/shell"
  private static let frameAutosaveName = "ViberMateMainWindow"

  private var preferencesChannel: FlutterMethodChannel?
  private var preferencesBridge: WorkbenchPreferencesBridge?
  private var rootTrustInstallerChannel: FlutterMethodChannel?
  private var rootTrustInstaller: RootTrustInstaller?
  private var publicCertificateChannel: FlutterMethodChannel?
  private var transparentCaptureChannel: FlutterMethodChannel?
  private var transparentProxyController: TransparentProxyController?
  private var shellChannel: FlutterMethodChannel?
  private var restoreSizeAfterFullScreen = false

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    self.title = Bundle.main.bundleIdentifier == "io.vibermate.preview"
      ? "ViberMate Preview" : "ViberMate"
    self.titleVisibility = .hidden
    self.minSize = WorkbenchWindowGeometry.minimumFrameSize
    if self.setFrameUsingName(Self.frameAutosaveName) {
      fitWindowToScreens()
    } else {
      restoreRecommendedWindowSize(nil)
    }
    self.setFrameAutosaveName(Self.frameAutosaveName)
    NotificationCenter.default.addObserver(
      self, selector: #selector(screenGeometryChanged(_:)),
      name: NSApplication.didChangeScreenParametersNotification, object: nil
    )
    NotificationCenter.default.addObserver(
      self, selector: #selector(didExitFullScreen(_:)),
      name: NSWindow.didExitFullScreenNotification, object: self
    )

    RegisterGeneratedPlugins(registry: flutterViewController)
    preferencesBridge = try? WorkbenchPreferencesBridge()
    applyWindowTheme(
      WorkbenchWindowTheme.fromPreferences(try? preferencesBridge?.read())
    )
    let channel = FlutterMethodChannel(
      name: Self.preferencesChannelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handlePreferences(call: call, result: result)
    }
    self.preferencesChannel = channel

    rootTrustInstaller = RootTrustInstaller()
    let rootInstallerChannel = FlutterMethodChannel(
      name: Self.rootTrustInstallerChannelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    rootInstallerChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleRootTrustInstaller(call: call, result: result)
    }
    self.rootTrustInstallerChannel = rootInstallerChannel

    let certificateChannel = FlutterMethodChannel(
      name: "io.vibermate.desktop/public-certificate",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    certificateChannel.setMethodCallHandler { [weak self] call, result in
      self?.handlePublicCertificate(call: call, result: result)
    }
    self.publicCertificateChannel = certificateChannel

    let transparentController = TransparentProxyController(
      system: MacTransparentProxySystem(),
      enabled: UserDefaults.standard.bool(forKey: MacTransparentProxySystem.enabledPreference),
      saveEnabled: { UserDefaults.standard.set($0, forKey: MacTransparentProxySystem.enabledPreference) }
    )
    let transparentChannel = FlutterMethodChannel(
      name: "io.vibermate.desktop/transparent-capture",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    transparentController.onStatusChanged = { [weak transparentChannel] status in
      transparentChannel?.invokeMethod("statusChanged", arguments: status)
    }
    transparentChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleTransparentCapture(call: call, result: result)
    }
    self.transparentProxyController = transparentController
    self.transparentCaptureChannel = transparentChannel

    let shell = FlutterMethodChannel(
      name: Self.shellChannelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    shell.setMethodCallHandler { [weak self] call, result in
      self?.handleShell(call: call, result: result)
    }
    self.shellChannel = shell

    super.awakeFromNib()
    self.sharingType = .readOnly
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @IBAction func restoreRecommendedWindowSize(_ sender: Any?) {
    if styleMask.contains(.fullScreen) {
      restoreSizeAfterFullScreen = true
      toggleFullScreen(sender)
      return
    }
    guard let visible = (screen ?? NSScreen.main)?.visibleFrame else {
      setContentSize(WorkbenchWindowGeometry.recommendedContentSize)
      center()
      return
    }
    let preferred = recommendedFrame(in: visible)
    updateMinimumSize(for: preferred.size)
    setFrame(preferred, display: true)
    if !frameAutosaveName.isEmpty { saveFrame(usingName: frameAutosaveName) }
  }

  private func recommendedFrame(in visible: NSRect) -> NSRect {
    let content = contentRect(forFrameRect: frame)
    return WorkbenchWindowGeometry.recommendedFrame(
      in: visible,
      chrome: NSSize(width: frame.width - content.width, height: frame.height - content.height)
    )
  }

  private func updateMinimumSize(for available: NSSize) {
    minSize = NSSize(
      width: min(WorkbenchWindowGeometry.minimumFrameSize.width, available.width),
      height: min(WorkbenchWindowGeometry.minimumFrameSize.height, available.height)
    )
  }

  private func fitWindowToScreens() {
    guard !styleMask.contains(.fullScreen),
          let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
    updateMinimumSize(for: recommendedFrame(in: visible).size)
    let fitted = WorkbenchWindowGeometry.fittedFrame(
      frame, visibleFrames: NSScreen.screens.map(\.visibleFrame), fallback: visible
    )
    if fitted != frame { setFrame(fitted, display: true) }
  }

  @objc private func screenGeometryChanged(_ notification: Notification) {
    // Only a display configuration change needs correction. Observing each
    // window's screen change would snap a window mid-drag between displays.
    DispatchQueue.main.async { [weak self] in self?.fitWindowToScreens() }
  }

  @objc private func didExitFullScreen(_ notification: Notification) {
    if restoreSizeAfterFullScreen {
      restoreSizeAfterFullScreen = false
      restoreRecommendedWindowSize(nil)
    } else {
      fitWindowToScreens()
    }
  }

  private func handlePreferences(call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "setWorkbenchTheme" {
      guard let value = call.arguments as? String,
            let theme = WorkbenchWindowTheme(rawValue: value) else {
        result(preferencesError("invalid_arguments", "Theme must be system, light, or dark"))
        return
      }
      applyWindowTheme(theme)
      result(nil)
      return
    }
    guard let preferencesBridge else {
      result(preferencesError("unavailable", "Preferences storage is unavailable"))
      return
    }
    switch call.method {
    case "readWorkbenchPreferences":
      guard call.arguments == nil else {
        result(preferencesError("invalid_arguments", "Preferences read accepts no arguments"))
        return
      }
      do {
        let encoded = try preferencesBridge.read()
        applyWindowTheme(WorkbenchWindowTheme.fromPreferences(encoded))
        result(encoded)
      } catch {
        result(preferencesError("invalid_state", "Stored preferences are invalid"))
      }
    case "writeWorkbenchPreferences":
      do {
        try preferencesBridge.write(call.arguments)
        applyWindowTheme(
          WorkbenchWindowTheme.fromPreferences(call.arguments as? String)
        )
        result(nil)
      } catch WorkbenchPreferencesBridge.Failure.invalidPayload {
        result(preferencesError("invalid_arguments", "Preferences payload is invalid"))
      } catch {
        result(preferencesError("write_failed", "Preferences could not be persisted"))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func preferencesError(_ code: String, _ message: String) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }

  @IBAction func openSettings(_ sender: Any?) {
    sendShellNavigation("settings")
  }

  @IBAction func goSessions(_ sender: Any?) {
    sendShellNavigation("captures")
  }

  @IBAction func goApprovals(_ sender: Any?) {
    sendShellNavigation("network")
  }

  @IBAction func goUsage(_ sender: Any?) {
    sendShellNavigation("usage")
  }

  @IBAction func goRouting(_ sender: Any?) {
    sendShellNavigation("environments")
  }

  @IBAction func goAccounts(_ sender: Any?) {
    sendShellNavigation("provider_accounts")
  }

  @IBAction func goScripts(_ sender: Any?) {
    sendShellNavigation("code_library")
  }

  @IBAction func goNetworkExits(_ sender: Any?) {
    sendShellNavigation("network_exits")
  }

  @IBAction func openSearchRequests(_ sender: Any?) {
    sendShellNavigation("search")
  }

  private func sendShellNavigation(_ target: String) {
    makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    shellChannel?.invokeMethod("navigate", arguments: target)
  }

  private func handleShell(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setApprovalBadge":
      guard let args = call.arguments as? [String: Any],
            let count = args["count"] as? Int else {
        result(preferencesError("invalid_arguments", "Approval badge count must be an integer"))
        return
      }
      DispatchQueue.main.async {
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
      }
      result(nil)
    case "notifyApproval":
      guard let args = call.arguments as? [String: Any],
            let id = args["id"] as? String,
            let title = args["title"] as? String,
            let body = args["body"] as? String else {
        result(preferencesError("invalid_arguments", "Notification requires id, title, and body"))
        return
      }
      postBackgroundApprovalNotification(id: id, title: title, body: body)
      result(nil)
    case "setActiveRuns":
      guard let args = call.arguments as? [String: Any],
            let count = args["count"] as? Int else {
        result(preferencesError("invalid_arguments", "Active runs count must be an integer"))
        return
      }
      if let delegate = NSApp.delegate as? AppDelegate {
        delegate.activeManagedRunCount = max(0, count)
        if let quitTitle = args["quitTitle"] as? String, !quitTitle.isEmpty {
          delegate.quitAlertTitle = quitTitle
        }
        if let quitBody = args["quitBody"] as? String, !quitBody.isEmpty {
          delegate.quitAlertBody = quitBody
        }
        if let cancelLabel = args["cancelLabel"] as? String, !cancelLabel.isEmpty {
          delegate.quitCancelLabel = cancelLabel
        }
        if let quitLabel = args["quitLabel"] as? String, !quitLabel.isEmpty {
          delegate.quitConfirmLabel = quitLabel
        }
      }
      result(nil)
    case "getLocalTimeZone":
      result(TimeZone.current.identifier)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func postBackgroundApprovalNotification(id: String, title: String, body: String) {
    guard !NSApp.isActive,
          Bundle.main.bundleURL.pathExtension == "app" else {
      return
    }
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      guard granted else { return }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default
      let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
      center.add(request, withCompletionHandler: nil)
    }
  }

  private func handleRootTrustInstaller(
    call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard call.method == "installRootCertificate" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let rootTrustInstaller else {
      result(preferencesError("unavailable", "Root trust installer is unavailable"))
      return
    }
    do {
      try rootTrustInstaller.install(call.arguments)
      result(nil)
    } catch RootTrustInstaller.Failure.invalidPayload {
      result(preferencesError("invalid_arguments", "Root certificate material is invalid"))
    } catch RootTrustInstaller.Failure.userCancelled {
      result(preferencesError("user_cancelled", "macOS authorization was cancelled"))
    } catch RootTrustInstaller.Failure.permissionDenied {
      result(preferencesError("permission_denied", "macOS authorization was denied"))
    } catch {
      result(preferencesError("install_failed", "Root certificate trust could not be changed"))
    }
  }

  private func applyWindowTheme(_ theme: WorkbenchWindowTheme) {
    theme.apply(to: self)
  }

  private func handleTransparentCapture(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let controller = transparentProxyController else {
      result(preferencesError("unavailable", "Transparent capture is unavailable"))
      return
    }
    switch call.method {
    case "configure":
      do {
        try controller.configure(call.arguments)
        result(controller.snapshot)
      } catch {
        result(preferencesError("invalid_arguments", "Runtime connection settings are invalid"))
      }
    case "clearConfiguration":
      guard let arguments = call.arguments as? [String: Any],
            let instanceId = arguments["instanceId"] as? String, !instanceId.isEmpty else {
        result(preferencesError("invalid_arguments", "Runtime instance is required"))
        return
      }
      controller.clearConfiguration(instanceId: instanceId)
      result(controller.snapshot)
    case "status":
      controller.refresh()
      result(controller.snapshot)
    case "setEnabled":
      guard let arguments = call.arguments as? [String: Any],
            let value = arguments["enabled"] as? NSNumber,
            CFGetTypeID(value) == CFBooleanGetTypeID() else {
        result(preferencesError("invalid_arguments", "Enabled must be a boolean"))
        return
      }
      controller.setEnabled(value.boolValue)
      result(controller.snapshot)
    case "openSystemSettings":
      if controller.openSettings() {
        result(nil)
      } else {
        result(preferencesError("unavailable", "System Settings could not be opened"))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handlePublicCertificate(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "saveRuntimeRootCA" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let arguments = call.arguments as? [String: Any],
          Set(arguments.keys).isSubset(of: ["certificatePem", "fileName"]),
          let fileName = (arguments["fileName"] ?? "vibermate-proxy-ca.crt") as? String,
          fileName == "vibermate-proxy-ca.crt",
          let pem = arguments["certificatePem"] as? String,
          pem.utf8.count <= 64 * 1024,
          let expression = try? NSRegularExpression(
            pattern: "-----BEGIN CERTIFICATE-----\\r?\\n([A-Za-z0-9+/=\\r\\n]+)-----END CERTIFICATE-----"
          ) else {
      result(preferencesError("invalid_arguments", "Public certificate is invalid"))
      return
    }
    let fullRange = NSRange(pem.startIndex..<pem.endIndex, in: pem)
    let matches = expression.matches(in: pem, range: fullRange)
    let remainder = expression.stringByReplacingMatches(in: pem, range: fullRange, withTemplate: "")
    guard matches.count == 1, remainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          matches.allSatisfy({ match in
            guard let range = Range(match.range(at: 1), in: pem),
                  let data = Data(base64Encoded: String(pem[range]), options: .ignoreUnknownCharacters)
            else { return false }
            return SecCertificateCreateWithData(nil, data as CFData) != nil
          }) else {
      result(preferencesError("invalid_arguments", "Only public X.509 certificates can be exported"))
      return
    }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = fileName
    panel.allowedContentTypes = [UTType(filenameExtension: "crt") ?? .data]
    panel.canCreateDirectories = true
    panel.beginSheetModal(for: self) { response in
      guard response == .OK, let url = panel.url else {
        result(false)
        return
      }
      do {
        try pem.write(to: url, atomically: true, encoding: .utf8)
        result(true)
      } catch {
        result(FlutterError(code: "write_failed", message: "Certificate could not be saved", details: nil))
      }
    }
  }

  func prepareForApplicationTermination() throws {
    try preferencesBridge?.close()
  }
}

final class WorkbenchPreferencesBridge {
  enum Failure: Error {
    case invalidState
    case invalidPayload
    case writeFailed
    case closed
  }

  static let maximumBytes = 4_096
  static let fileName = "workbench-preferences-v2.json"
  private static let applicationID = "io.vibermate.desktop"
  private static let schema = "vibermate-workbench-preferences/v2"
  private static let fields: Set<String> = [
    "schema",
    "language",
    "theme",
    "section",
    "selectedCaptureKey",
    "selectedEnvironmentId",
    "selectedEnvironmentRevision",
    "selectedEndpointId",
  ]
  private static let resourcePattern = #"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$"#

  let stateURL: URL
  private let directoryURL: URL
  private let lock = NSLock()
  private var closing = false
  private var lastValidPayload: String?

  convenience init(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    bundleIdentifier: String? = Bundle.main.bundleIdentifier
  ) throws {
    let selectedHome = environment["CFFIXED_USER_HOME"] ?? environment["HOME"]
    guard let home = selectedHome,
          home.hasPrefix("/"),
          home != "/",
          URL(fileURLWithPath: home, isDirectory: true).standardized.path == home else {
      throw Failure.invalidState
    }
    // Reject lexical traversal above, then resolve macOS filesystem aliases
    // such as /private/tmp -> /tmp once. Requiring the unresolved spelling to
    // equal standardizedFileURL would reject a valid CFFIXED_USER_HOME and
    // disable the entire preferences channel during an isolated launch.
    let canonicalHome = URL(fileURLWithPath: home, isDirectory: true)
      .standardizedFileURL
    guard canonicalHome.path.hasPrefix("/"), canonicalHome.path != "/" else {
      throw Failure.invalidState
    }
    let directory = canonicalHome
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Application Support", isDirectory: true)
      .appendingPathComponent(
        bundleIdentifier == "io.vibermate.preview" ? "io.vibermate.preview" : Self.applicationID,
        isDirectory: true
      )
      .appendingPathComponent("ui-state", isDirectory: true)
    try self.init(directory: directory)
  }

  init(directory: URL) throws {
    let normalized = directory.standardizedFileURL
    guard directory.isFileURL,
          normalized.path.hasPrefix("/"),
          normalized.path == directory.path else {
      throw Failure.invalidState
    }
    directoryURL = normalized
    stateURL = normalized.appendingPathComponent(Self.fileName, isDirectory: false)
  }

  func read() throws -> String? {
    lock.lock()
    defer { lock.unlock() }
    guard !closing else { throw Failure.closed }
    let encoded = try readPayload()
    if let encoded, Self.valid(encoded) {
      lastValidPayload = encoded
    }
    return encoded
  }

  func write(_ value: Any?) throws {
    guard let encoded = value as? String, Self.valid(encoded) else {
      throw Failure.invalidPayload
    }
    lock.lock()
    defer { lock.unlock() }
    guard !closing else { throw Failure.closed }
    try commit(encoded)
    lastValidPayload = encoded
  }

  func close() throws {
    lock.lock()
    defer { lock.unlock() }
    if closing { return }
    closing = true
    guard let lastValidPayload else { return }
    do {
      try commit(lastValidPayload)
    } catch {
      closing = false
      throw error
    }
  }

  private func readPayload() throws -> String? {
    var metadata = stat()
    if lstat(stateURL.path, &metadata) != 0 {
      if errno == ENOENT { return nil }
      throw Failure.invalidState
    }
    guard Self.privateRegularFile(metadata) else { throw Failure.invalidState }
    let descriptor = Darwin.open(stateURL.path, O_RDONLY | O_NOFOLLOW)
    guard descriptor >= 0 else { throw Failure.invalidState }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var opened = stat()
    guard fstat(descriptor, &opened) == 0,
          Self.privateRegularFile(opened),
          opened.st_dev == metadata.st_dev,
          opened.st_ino == metadata.st_ino else {
      try? handle.close()
      throw Failure.invalidState
    }
    // fstat already bounded the exact opened inode, so the deployment-target
    // compatible API cannot turn this into an unbounded read.
    let data = handle.readDataToEndOfFile()
    handle.closeFile()
    guard !data.isEmpty,
          data.count <= Self.maximumBytes,
          let encoded = String(data: data, encoding: .utf8) else {
      throw Failure.invalidState
    }
    return encoded
  }

  private func commit(_ encoded: String) throws {
    guard let data = encoded.data(using: .utf8),
          !data.isEmpty,
          data.count <= Self.maximumBytes else {
      throw Failure.writeFailed
    }
    try prepareDirectory()
    let temporaryURL = directoryURL.appendingPathComponent(
      ".workbench-preferences-\(UUID().uuidString).tmp",
      isDirectory: false
    )
    var descriptor = Darwin.open(
      temporaryURL.path,
      O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
      S_IRUSR | S_IWUSR
    )
    guard descriptor >= 0 else { throw Failure.writeFailed }
    var temporaryExists = true
    defer {
      if descriptor >= 0 { Darwin.close(descriptor) }
      if temporaryExists { Darwin.unlink(temporaryURL.path) }
    }
    let wroteAll = data.withUnsafeBytes { bytes -> Bool in
      guard let base = bytes.baseAddress else { return false }
      var offset = 0
      while offset < bytes.count {
        let count = Darwin.write(
          descriptor,
          base.advanced(by: offset),
          bytes.count - offset
        )
        if count <= 0 { return false }
        offset += count
      }
      return true
    }
    guard wroteAll,
          fchmod(descriptor, S_IRUSR | S_IWUSR) == 0,
          fsync(descriptor) == 0 else { throw Failure.writeFailed }
    guard Darwin.close(descriptor) == 0 else {
      descriptor = -1
      throw Failure.writeFailed
    }
    descriptor = -1
    guard rename(temporaryURL.path, stateURL.path) == 0 else {
      throw Failure.writeFailed
    }
    temporaryExists = false
    let directoryDescriptor = Darwin.open(directoryURL.path, O_RDONLY)
    guard directoryDescriptor >= 0 else { throw Failure.writeFailed }
    defer { Darwin.close(directoryDescriptor) }
    guard fsync(directoryDescriptor) == 0 else { throw Failure.writeFailed }
  }

  private func prepareDirectory() throws {
    do {
      try FileManager.default.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
      )
    } catch {
      throw Failure.writeFailed
    }
    var metadata = stat()
    guard lstat(directoryURL.path, &metadata) == 0,
          (metadata.st_mode & S_IFMT) == S_IFDIR,
          metadata.st_uid == geteuid(),
          chmod(directoryURL.path, S_IRWXU) == 0 else {
      throw Failure.writeFailed
    }
  }

  private static func privateRegularFile(_ metadata: stat) -> Bool {
    (metadata.st_mode & S_IFMT) == S_IFREG &&
      metadata.st_uid == geteuid() &&
      (metadata.st_mode & 0o777) == (S_IRUSR | S_IWUSR) &&
      metadata.st_size >= 1 &&
      metadata.st_size <= maximumBytes
  }

  private static func valid(_ encoded: String) -> Bool {
    guard let data = encoded.data(using: .utf8),
          !data.isEmpty,
          data.count <= maximumBytes,
          let object = try? JSONSerialization.jsonObject(with: data),
          let payload = object as? [String: Any] else {
      return false
    }
    let observedFields = Set(payload.keys)
    let optionalFields: Set<String> = ["notifyApprovals"]
    let activeSections: Set<String> = [
      "captures", "usage", "environments", "routes", "provider_accounts",
      "network", "code_library", "network_exits", "settings",
    ]
    guard fields.isSubset(of: observedFields),
          observedFields.isSubset(of: fields.union(optionalFields)),
          validOptionalBool(payload["notifyApprovals"]),
          payload["schema"] as? String == schema,
          let language = payload["language"] as? String,
          ["en-US", "zh-CN"].contains(language),
          let theme = payload["theme"] as? String,
          ["system", "light", "dark"].contains(theme),
          let section = payload["section"] as? String,
          activeSections.contains(section),
          validSelection(
            payload["selectedCaptureKey"],
            prefixes: ["managed_run:", "manual_capture:"]
          ),
          validResource(payload["selectedEnvironmentId"]),
          validPositiveInteger(payload["selectedEnvironmentRevision"]),
          validResource(payload["selectedEndpointId"]) else {
      return false
    }
    if !(payload["selectedEnvironmentRevision"] is NSNull),
       payload["selectedEnvironmentId"] is NSNull {
      return false
    }
    return true
  }

  private static func validSelection(_ value: Any?, prefixes: [String]) -> Bool {
    if value is NSNull { return true }
    guard let selection = value as? String,
          selection.utf8.count <= 256 else { return false }
    for prefix in prefixes where selection.hasPrefix(prefix) {
      return matchesResource(String(selection.dropFirst(prefix.count)))
    }
    return false
  }

  private static func validResource(_ value: Any?) -> Bool {
    if value is NSNull { return true }
    guard let resource = value as? String else { return false }
    return matchesResource(resource)
  }

  private static func validPositiveInteger(_ value: Any?) -> Bool {
    if value is NSNull { return true }
    guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          number.doubleValue.isFinite,
          number.doubleValue >= 1,
          number.doubleValue.rounded(.towardZero) == number.doubleValue else {
      return false
    }
    return true
  }

  private static func validOptionalBool(_ value: Any?) -> Bool {
    if value == nil { return true }
    guard let number = value as? NSNumber else { return false }
    return CFGetTypeID(number) == CFBooleanGetTypeID()
  }

  private static func matchesResource(_ value: String) -> Bool {
    value.range(of: resourcePattern, options: .regularExpression) != nil
  }
}

final class RootTrustInstaller {
  enum Failure: Error, Equatable {
    case invalidPayload
    case userCancelled
    case permissionDenied
    case installFailed
  }

  private static let schema = "vibermate-root-trust-install/v1"
  private static let fields: Set<String> = [
    "schema", "rootRevision", "fingerprint", "certificateDerBase64",
  ]
  private static let fingerprintPattern = "^[0-9a-f]{64}$"
  private static let maximumCertificateBytes = 64 * 1_024
  private let installOperation: (Data) -> OSStatus

  convenience init() {
    self.init(installOperation: Self.installIntoCurrentUserTrust)
  }

  init(installOperation: @escaping (Data) -> OSStatus) {
    self.installOperation = installOperation
  }

  func install(_ arguments: Any?) throws {
    let certificate = try Self.certificate(arguments)
    switch installOperation(certificate) {
    case errSecSuccess:
      return
    case errSecUserCanceled, errAuthorizationCanceled:
      throw Failure.userCancelled
    case errSecAuthFailed, errSecInteractionNotAllowed, errSecReadOnly,
         errSecWrPerm, errAuthorizationDenied, -25337:
      throw Failure.permissionDenied
    default:
      throw Failure.installFailed
    }
  }

  private static func certificate(
    _ arguments: Any?
  ) throws -> Data {
    guard let payload = arguments as? [String: Any],
          Set(payload.keys) == fields,
          payload["schema"] as? String == schema,
          let revisionValue = payload["rootRevision"] as? NSNumber,
          CFGetTypeID(revisionValue) != CFBooleanGetTypeID(),
          revisionValue.doubleValue.isFinite,
          revisionValue.int64Value >= 1,
          revisionValue.doubleValue == Double(revisionValue.int64Value),
          let fingerprint = payload["fingerprint"] as? String,
          fingerprint.range(
            of: fingerprintPattern,
            options: .regularExpression
          ) != nil,
          let encoded = payload["certificateDerBase64"] as? String,
          encoded.utf8.count <= maximumCertificateBytes * 2,
          let der = Data(base64Encoded: encoded),
          !der.isEmpty,
          der.count <= maximumCertificateBytes,
          der.base64EncodedString() == encoded else {
      throw Failure.invalidPayload
    }
    let digest = SHA256.hash(data: der)
      .map { String(format: "%02x", $0) }
      .joined()
    guard digest == fingerprint else { throw Failure.invalidPayload }
    return der
  }

  private static func installIntoCurrentUserTrust(_ der: Data) -> OSStatus {
    guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
      return errSecDecode
    }
    // SecItemAdd without an explicit keychain writes to this login's default
    // keychain. It deliberately avoids the privileged System.keychain path,
    // which a regular foreground application cannot modify directly.
    let addStatus = SecItemAdd([
      kSecClass: kSecClassCertificate,
      kSecValueRef: certificate,
    ] as CFDictionary, nil)
    guard addStatus == errSecSuccess || addStatus == errSecDuplicateItem else {
      return addStatus
    }
    let serverTLSPolicy = SecPolicyCreateSSL(true, nil)
    let trustSettings = [[
      kSecTrustSettingsPolicy: serverTLSPolicy,
      kSecTrustSettingsResult: NSNumber(
        value: SecTrustSettingsResult.trustRoot.rawValue
      ),
    ]] as CFArray
    // The trust applies only to the current macOS login and only to Server TLS.
    // No helper, shell, administrator credential, or system-wide mutation is
    // needed; the read-side observation verifies this same user trust domain.
    return SecTrustSettingsSetTrustSettings(
      certificate,
      .user,
      trustSettings
    )
  }
}
