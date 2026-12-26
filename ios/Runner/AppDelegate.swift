import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var library: FlutterMethodChannel?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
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

  static func handle(_ call: FlutterMethodCall, reply: @escaping FlutterResult) {
    let method = call.method
    let name = call.arguments as? String
    guard method == "list" || method == "share" else {
      reply(FlutterMethodNotImplemented)
      return
    }
    queue.async {
      do {
        let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
        let files = try list(in: docs)
        DispatchQueue.main.async {
          if method == "list" { reply(files); return }
          guard let name = name, files.contains(where: { ($0["name"] as? String) == name }) else {
            reply(FlutterError(code: "missing", message: "This recording is no longer available.", details: nil))
            return
          }
          let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
          guard let root = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController,
                root.presentedViewController == nil, root.view.window != nil else {
            reply(FlutterError(code: "busy", message: "Close other dialogs and try again.", details: nil))
            return
          }
          let share = UIActivityViewController(activityItems: [docs.appendingPathComponent(name)], applicationActivities: nil)
          share.popoverPresentationController?.sourceView = root.view
          share.popoverPresentationController?.sourceRect = CGRect(
            x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
          root.present(share, animated: true) { reply(nil) }
        }
      } catch {
        DispatchQueue.main.async {
          reply(FlutterError(code: "library", message: error.localizedDescription, details: nil))
        }
      }
    }
  }
}
