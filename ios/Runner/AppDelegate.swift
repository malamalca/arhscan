import Darwin
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var library: FlutterMethodChannel?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    ScanLibrary.discardAbandonedExports()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ArhScanner") {
      registrar.register(ScannerFactory(registrar.messenger()), withId: "arhscan/camera")
      let channel = FlutterMethodChannel(name: "arhscan/library", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        ScanLibrary.handle(call, reply: result)
      }
      library = channel
    }
  }
}

enum DeviceStorage {
  // Never fill the volume completely. Other apps and iOS need room to work.
  static let reserve = 100_000_000

  // The plain reading leaves out space that iOS can clear. Asking for that too
  // is slower, so do it only if the plain reading is below `enough`.
  static func available(at folder: URL, enough: Int = 500_000_000) -> Int? {
    let plain = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity
    if let plain = plain, plain >= enough { return plain }
    let wide = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
      .volumeAvailableCapacityForImportantUsage
    return [plain, wide.map { Int($0) }].compactMap { $0 }.max()
  }
}

// The library is independent of ARKit and can be used without camera permission.
enum ScanLibrary {
  private static let queue = DispatchQueue(label: "arhscan.library", qos: .userInitiated)

  static func list(in directory: URL) throws -> [[String: Any]] {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey,
                                     .contentModificationDateKey, .fileSizeKey]
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
    var entries: [[String: Any]] = []
    for url in urls where url.pathExtension.lowercased() == "arhscan" {
      guard let values = try? url.resourceValues(forKeys: keys),
            values.isRegularFile == true, values.isSymbolicLink != true,
            let size = values.fileSize, size > 104 else { continue }
      let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
      entries.append(["name": url.lastPathComponent, "bytes": size,
                      "modified": Int(modified * 1000)])
    }
    return entries.sorted { ($0["modified"] as? Int ?? 0) > ($1["modified"] as? Int ?? 0) }
  }

  static func recording(_ scan: [String: Any], in directory: URL) throws -> URL? {
    // Files can rename or replace a recording while the library is open.
    guard let name = scan["name"] as? String,
          let bytes = scan["bytes"] as? Int,
          let modified = scan["modified"] as? Int,
          try list(in: directory).contains(where: {
            ($0["name"] as? String) == name && ($0["bytes"] as? Int) == bytes &&
              ($0["modified"] as? Int) == modified
          }) else { return nil }
    return directory.appendingPathComponent(name, isDirectory: false)
  }

  static func delete(_ scan: [String: Any], in directory: URL) throws -> Bool {
    guard let url = try recording(scan, in: directory) else { return false }
    // Never recursively delete a directory, even if it replaced the file.
    if unlink(url.path) != 0 {
      let code = errno
      if code == ENOENT { return false }
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
    return true
  }

  static func exportFile(_ path: String, for source: URL, in temporary: URL) throws -> URL? {
    let file = URL(fileURLWithPath: path).standardizedFileURL
    let folder = file.deletingLastPathComponent()
    let ext = file.pathExtension
    guard ["las", "e57"].contains(ext),
          file.lastPathComponent == source.deletingPathExtension().appendingPathExtension(ext).lastPathComponent,
          folder.lastPathComponent.hasPrefix("arhscan-export-"),
          folder.resolvingSymlinksInPath().deletingLastPathComponent().path == temporary.resolvingSymlinksInPath().path
    else { return nil }
    let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) > 0 else { return nil }
    return file
  }

  // If iOS ends the app during an export, its temporary folder stays behind.
  // No export can be running this early in a launch.
  static func discardAbandonedExports() {
    queue.async { removeExports(in: FileManager.default.temporaryDirectory) }
  }

  static func removeExports(in temporary: URL) {
    let folders = (try? FileManager.default.contentsOfDirectory(
      at: temporary, includingPropertiesForKeys: nil)) ?? []
    for folder in folders where folder.lastPathComponent.hasPrefix("arhscan-export-") {
      try? FileManager.default.removeItem(at: folder)
    }
  }

  static func handle(_ call: FlutterMethodCall, reply: @escaping FlutterResult) {
    let method = call.method
    let scan = call.arguments as? [String: Any]
    if method == "keepAwake" || method == "openSettings" {
      let awake = call.arguments as? Bool ?? false
      DispatchQueue.main.async {
        if method == "keepAwake" {
          UIApplication.shared.isIdleTimerDisabled = awake
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
        reply(nil)
      }
      return
    }
    if method == "freeSpace" {
      queue.async {
        let free = DeviceStorage.available(at: FileManager.default.temporaryDirectory, enough: .max)
        DispatchQueue.main.async { reply(free) }
      }
      return
    }
    guard ["list", "share", "delete", "previewPath"].contains(method) else {
      reply(FlutterMethodNotImplemented)
      return
    }
    queue.async {
      do {
        let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
        if method == "previewPath" || method == "delete" {
          let path: String?
          let success: Bool
          if method == "previewPath" {
            path = try recording(scan ?? [:], in: docs)?.path
            success = path != nil
          } else {
            path = nil
            success = try delete(scan ?? [:], in: docs)
          }
          DispatchQueue.main.async {
            if success { reply(path); return }
            reply(FlutterError(code: "missing", message: "This recording changed or is no longer available.", details: nil))
          }
          return
        }
        if method == "list" {
          let files = try list(in: docs)
          DispatchQueue.main.async { reply(files) }
          return
        }
        guard let scan = scan, let source = try recording(scan, in: docs) else {
          DispatchQueue.main.async {
            reply(FlutterError(code: "missing", message: "This recording changed or is no longer available.", details: nil))
          }
          return
        }
        let item: URL
        if let path = scan["exportPath"] as? String {
          guard let file = try exportFile(path, for: source, in: FileManager.default.temporaryDirectory) else {
            DispatchQueue.main.async {
              reply(FlutterError(code: "export", message: "The exported file is unavailable.", details: nil))
            }
            return
          }
          item = file
        } else {
          item = source
        }
        DispatchQueue.main.async {
          let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
          guard let root = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController,
                root.presentedViewController == nil, root.view.window != nil else {
            reply(FlutterError(code: "busy", message: "Close other dialogs and try again.", details: nil))
            return
          }
          let share = UIActivityViewController(activityItems: [item], applicationActivities: nil)
          share.popoverPresentationController?.sourceView = root.view
          share.popoverPresentationController?.sourceRect = CGRect(
            x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
          // Keep the temporary file available until the receiving app finishes.
          share.completionWithItemsHandler = { _, completed, _, error in
            if let error = error {
              reply(FlutterError(code: "share", message: error.localizedDescription, details: nil))
            } else {
              reply(completed)
            }
          }
          root.present(share, animated: true)
        }
      } catch {
        DispatchQueue.main.async {
          reply(FlutterError(code: "library", message: error.localizedDescription, details: nil))
        }
      }
    }
  }
}
