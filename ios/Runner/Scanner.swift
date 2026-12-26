import ARKit
import AVFoundation
import Compression
import CoreImage
import Flutter
import UIKit

final class ScannerFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
                arguments args: Any?) -> FlutterPlatformView {
        Scanner(frame, viewId, messenger)
    }
}

// One session per platform view. UI and session callbacks arrive on main.
// Only one ARFrame at a time may be retained by the processing queue.
final class Scanner: NSObject, FlutterPlatformView, ARSessionDelegate {
    private let root: UIView
    private let photo = UIImageView()
    private let tint = UIImageView()
    private let session = ARSession()
    private let channel: FlutterMethodChannel
    private let worker = DispatchQueue(label: "arhscan.capture", qos: .userInitiated)
    private let capture = Recording()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var processing = false
    private var lastPreview = -1.0
    private var running = false
    private var tracking = false
    private var hint = "Waiting for camera permission…"
    private var lastGood = -1.0

    init(_ bounds: CGRect, _ id: Int64, _ messenger: FlutterBinaryMessenger) {
        root = UIView(frame: bounds)
        channel = FlutterMethodChannel(name: "arhscan/camera/\(id)", binaryMessenger: messenger)
        super.init()
        root.backgroundColor = .black
        for layer in [photo, tint] {
            layer.frame = root.bounds
            layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            layer.contentMode = .scaleAspectFill
            layer.clipsToBounds = true
            root.addSubview(layer)
        }
        session.delegate = self
        channel.setMethodCallHandler { [weak self] call, reply in
            self?.command(call.method, reply)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(background(_:)),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        guard ARWorldTrackingConfiguration.isSupported,
              ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
            hint = "A physical iPhone with rear LiDAR is required."
            return
        }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if granted { self.begin() }
                else { self.hint = "Allow Camera in Settings, then reopen Arhscan." }
            }
        }
    }

    private func begin() {
        let config = ARWorldTrackingConfiguration()
        config.frameSemantics.insert(.sceneDepth)
        config.worldAlignment = .gravity
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        running = true
        tracking = false
        hint = "Move slowly across a textured surface."
    }

    @objc private func background(_ notification: Notification) {
        interrupt("Scan closed when the app went into the background.")
    }
    private func interrupt(_ message: String) {
        tracking = false
        hint = message
        worker.async { [capture] in
            if capture.active { capture.finish(message) }
        }
    }
    func sessionWasInterrupted(_ session: ARSession) { interrupt("Capture interrupted. Start a new scan.") }
    func sessionInterruptionEnded(_ session: ARSession) { begin() }
    func session(_ session: ARSession, didFailWithError error: Error) {
        running = false
        interrupt(error.localizedDescription)
    }
    func view() -> UIView { root }
    deinit {
        NotificationCenter.default.removeObserver(self)
        session.pause()
        channel.setMethodCallHandler(nil)
        worker.async { [capture] in if capture.active { capture.finish(nil) } }
    }

    private func command(_ action: String, _ reply: @escaping FlutterResult) {
        let ok = tracking && CACurrentMediaTime() - lastGood < 1.0
        let guidance = tracking && !ok ? "Waiting for depth…" : hint
        worker.async { [weak self] in
            guard let self = self else { return }
            let r = self.capture
            switch action {
            case "start" where ok && r.mode == "ready": r.start(compact: true)
            case "startLossless" where ok && r.mode == "ready": r.start(compact: false)
            case "pause" where r.mode == "recording": r.mode = "paused"
            case "resume" where ok && r.mode == "paused":
                r.mode = "recording"
                r.lastKey = -1
            case "stop" where r.active: r.finish(nil)
            case "new" where r.mode == "saved": r.reset()
            default: break
            }
            let file = r.mode == "saved" ? r.file : nil
            let status = r.status(ok, guidance)
            DispatchQueue.main.async {
                if action == "new" {
                    self.tint.image = nil
                    if !self.running { self.begin() }
                }
                if action == "share", let url = file,
                   var presenter = self.root.window?.rootViewController {
                    while let top = presenter.presentedViewController { presenter = top }
                    let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    share.popoverPresentationController?.sourceView = self.root
                    share.popoverPresentationController?.sourceRect = CGRect(
                        x: self.root.bounds.midX, y: self.root.bounds.maxY-80, width: 1, height: 1)
                    presenter.present(share, animated: true)
                }
                reply(status)
            }
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !processing, frame.timestamp - lastPreview >= 1.0/20 else { return }
        lastPreview = frame.timestamp
        switch frame.camera.trackingState {
        case .normal:
            tracking = frame.sceneDepth?.confidenceMap != nil
            hint = tracking ? "Move slowly. Keep nearby surfaces in view." : "Waiting for LiDAR…"
        case .limited(.excessiveMotion):
            tracking = false
            hint = "Moving too fast. Hold the phone steady."
        default:
            tracking = false
            hint = "Tracking limited. Return to a detailed area."
        }
        if tracking { lastGood = CACurrentMediaTime() }
        let usable = tracking
        processing = true
        worker.async { [weak self] in
            guard let self = self else { return }
            autoreleasepool {
                let input = CIImage(cvPixelBuffer: frame.capturedImage)
                let s = min(1.0, 1152.0/input.extent.width)
                let preview = input.transformed(by: CGAffineTransform(scaleX: s, y: s))
                let image = self.context.createCGImage(preview, from: preview.extent)
                let mask = usable ? self.capture.consume(frame) : nil
                DispatchQueue.main.async {
                    if let image = image { self.photo.image = UIImage(cgImage: image, scale: 1, orientation: .right) }
                    self.tint.image = mask.map { UIImage(cgImage: $0, scale: 1, orientation: .right) }
                    self.processing = false
                }
            }
        }
    }
}

enum ScanFormat {
    static let magic = Data("ARHSCAN2".utf8)

    // One raw DEFLATE block per frame. An equal-length payload is uncompressed.
    // A canceled write can only truncate the last block.
    static func block(_ pixels: Data) -> Data {
        precondition(!pixels.isEmpty)
        var buffer = Data(count: pixels.count)
        let length = pixels.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            buffer.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                compression_encode_buffer(
                    dst.baseAddress!.assumingMemoryBound(to: UInt8.self), dst.count,
                    src.baseAddress!.assumingMemoryBound(to: UInt8.self), src.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        let compressed = length > 0 && length < pixels.count
        let storedLength = compressed ? length : pixels.count
        var block = Data(capacity: 8 + storedLength)
        block.add(UInt32(storedLength))
        block.add(adler32(pixels))
        if compressed { block.append(buffer.prefix(length)) }
        else { block.append(pixels) }
        return block
    }

    static func adler32(_ bytes: Data) -> UInt32 {
        var a: UInt64 = 1, b: UInt64 = 0
        bytes.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            for byte in src { a += UInt64(byte); b += a }
        }
        return UInt32((b % 65521) << 16 | (a % 65521))
    }

    static func header(_ width: Int, _ height: Int, _ timestamp: Double,
                       _ intrinsics: SIMD4<Float>, _ pose: simd_float4x4) -> Data {
        var record = Data(capacity: 96)
        record.add(UInt32(width)); record.add(UInt32(height)); record.add(timestamp)
        for i in 0..<4 { record.add(intrinsics[i]) }
        for col in 0..<4 { for row in 0..<4 { record.add(pose[col][row]) } }
        return record
    }
}

private struct Cell: Hashable {
    let x, y, z: Int32
    init(_ p: SIMD4<Float>, scale: Float = 20) {
        x = Int32(floor(p.x * scale))
        y = Int32(floor(p.y * scale))
        z = Int32(floor(p.z * scale))
    }
}

// Keep two independent observations per 1 cm cell and the first high-confidence
// return. A sparse image grid survives even on repeated passes for color fitting.
struct RepeatFilter {
    private struct Observation {
        var frame: Int
        var repeats: Int
        var best: UInt8
    }
    private var seen: [Cell: Observation] = [:]
    private var frame = 0

    mutating func begin(_ index: Int) {
        if index % 48 == 0 || seen.count >= 500_000 {
            seen.removeAll(keepingCapacity: true)
        }
        frame = index
    }
    mutating func keep(_ world: SIMD4<Float>, _ quality: UInt8, _ u: Int, _ v: Int) -> Bool {
        let key = Cell(world, scale: 100)
        if var previous = seen[key] {
            let another = previous.frame != frame && previous.repeats < 2
            guard another || quality > previous.best else {
                return u % 4 == 0 && v % 4 == 0
            }
            if another { previous.repeats += 1 }
            previous.frame = frame
            previous.best = max(previous.best, quality)
            seen[key] = previous
        } else {
            seen[key] = Observation(frame: frame, repeats: 1, best: quality)
        }
        return true
    }
}

// All recording state is confined to the serial worker queue.
private final class Recording {
    var mode = "ready"
    var active: Bool { mode == "recording" || mode == "paused" }
    var file: URL?
    var lastKey = -1.0
    private var stream: FileHandle?
    private var count = 0
    private var bytes = 0
    private var seconds = 0.0
    private var problem: String?
    private var cells: [Cell: Int] = [:]
    private var valid = 0
    private var compact = true
    private var filter = RepeatFilter()

    func status(_ ok: Bool, _ guidance: String) -> [String: Any] {
        var hint = guidance
        if mode == "saved" { hint = "Saved in Files → On My iPhone → Arhscan." }
        else if mode == "paused" && ok { hint = "Paused. Stay near the scanned area." }
        else if mode == "recording" && ok && valid < 50 { hint = "Too little usable depth. Move closer." }
        var values: [String: Any] = ["mode": mode, "tracking": ok, "hint": hint, "frames": count,
            "seconds": Int(seconds), "mb": String(format: "%.1f", Double(bytes)/1_000_000),
            "cells": cells.count,
            "name": file?.lastPathComponent ?? ""]
        if let message = problem { values["error"] = message }
        return values
    }

    func reset() {
        mode = "ready"
        problem = nil
        filter = RepeatFilter()
        cells.removeAll(keepingCapacity: false)
        count = 0; bytes = 0; seconds = 0; lastKey = -1; valid = 0
        file = nil
    }
    func start(compact: Bool) {
        reset()
        self.compact = compact
        do {
            let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            let date = DateFormatter()
            date.locale = Locale(identifier: "en_US_POSIX")
            date.dateFormat = "yyyyMMdd-HHmmss"
            let name = "Scan-\(date.string(from: Date()))-\(UUID().uuidString.prefix(6)).arhscan"
            let url = docs.appendingPathComponent(name)
            try ScanFormat.magic.write(to: url, options: .withoutOverwriting)
            file = url
            let handle = try FileHandle(forWritingTo: url)
            stream = handle
            try handle.seekToEnd()
            bytes = 8
            mode = "recording"
        } catch { finish(error.localizedDescription) }
    }
    func finish(_ message: String?) {
        problem = message
        do {
            try stream?.synchronize()
            try stream?.close()
        } catch { problem = error.localizedDescription }
        stream = nil
        filter = RepeatFilter()
        if count > 0 { mode = "saved" }
        else {
            if let url = file { try? FileManager.default.removeItem(at: url) }
            file = nil
            mode = "ready"
            problem = problem ?? "No frames recorded. Start again near a surface."
        }
    }

    func consume(_ frame: ARFrame) -> CGImage? {
        guard active, let depth = frame.sceneDepth, let confidence = depth.confidenceMap else { return nil }
        let map = depth.depthMap, camera = frame.capturedImage
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard w == CVPixelBufferGetWidth(confidence), h == CVPixelBufferGetHeight(confidence),
              CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferGetPlaneCount(camera) == 2 else {
            finish("Unsupported camera or depth format.")
            return nil
        }
        let t = frame.timestamp
        let write = mode == "recording" && (lastKey < 0 || t-lastKey >= 0.24)
        let iw = CVPixelBufferGetWidthOfPlane(camera, 0), ih = CVPixelBufferGetHeightOfPlane(camera, 0)
        let k = frame.camera.intrinsics
        let sx = Float(w)/Float(iw), sy = Float(h)/Float(ih)
        let fx = k[0][0]*sx, fy = k[1][1]*sy, cx = k[2][0]*sx, cy = k[2][1]*sy
        let pose = frame.camera.transform
        for buffer in [map, confidence, camera] { CVPixelBufferLockBaseAddress(buffer, .readOnly) }
        defer {
            for buffer in [map, confidence, camera] { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        }
        guard let dp = CVPixelBufferGetBaseAddress(map), let qp = CVPixelBufferGetBaseAddress(confidence),
              let yp = CVPixelBufferGetBaseAddressOfPlane(camera,0),
              let uvp = CVPixelBufferGetBaseAddressOfPlane(camera,1) else { return nil }
        let ds = CVPixelBufferGetBytesPerRow(map), qs = CVPixelBufferGetBytesPerRow(confidence)
        let ys = CVPixelBufferGetBytesPerRowOfPlane(camera,0), us = CVPixelBufferGetBytesPerRowOfPlane(camera,1)
        var mask = Data(count: w*h*4)
        var pixels = Data(count: write ? w*h*8 : 0)
        if write && compact { filter.begin(count) }
        valid = 0
        mask.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                for v in 0..<h {
                    let depths = dp.advanced(by: v*ds).assumingMemoryBound(to: Float.self)
                    let quality = qp.advanced(by: v*qs).assumingMemoryBound(to: UInt8.self)
                    let iy = (2*v+1)*ih/(2*h)
                    let luma = yp.advanced(by: iy*ys).assumingMemoryBound(to: UInt8.self)
                    let chroma = uvp.advanced(by: (iy/2)*us).assumingMemoryBound(to: UInt8.self)
                    for u in 0..<w {
                        let d = depths[u], q = quality[u], i = v*w+u
                        let usable = q >= 1 && q <= 2 && d >= 0.25 && d <= 5
                        if !usable && (!write || compact) { continue }
                        let local = SIMD4<Float>((Float(u)-cx)*d/fx, (cy-Float(v))*d/fy, -d, 1)
                        let world = pose * local
                        if write && (!compact || filter.keep(world, q, u, v)) {
                            let ix = (2*u+1)*iw/(2*w)
                            let yy = Int(luma[ix]), cb = Int(chroma[ix & ~1])-128
                            let cr = Int(chroma[(ix & ~1)+1])-128
                            let j = i*8
                            raw.storeBytes(of: d, toByteOffset: j, as: Float.self)
                            raw[j+4] = q
                            raw[j+5] = UInt8(clamping: yy + ((359*cr)>>8))
                            raw[j+6] = UInt8(clamping: yy - ((88*cb + 183*cr)>>8))
                            raw[j+7] = UInt8(clamping: yy + ((454*cb)>>8))
                        }
                        guard usable else { continue }
                        valid += 1
                        let key = Cell(world)
                        // A cell becomes green only on another saved keyframe.
                        var first = cells[key]
                        if write {
                            if let previous = first {
                                if previous != count { first = -1; cells[key] = -1 }
                            } else if cells.count < 600_000 {
                                cells[key] = count
                                first = count
                            }
                        }
                        guard let firstSeen = first else { continue }
                        let j = i*4
                        if firstSeen < 0 {
                            out[j] = 9; out[j+1] = 106; out[j+2] = 76; out[j+3] = 110
                        } else {
                            out[j] = 97; out[j+1] = 67; out[j+2] = 9; out[j+3] = 101
                        }
                    }
                }
            }
        }
        if write {
            do {
                var record = ScanFormat.header(w, h, t, SIMD4<Float>(fx,fy,cx,cy), pose)
                record.append(ScanFormat.block(pixels))
                try stream?.write(contentsOf: record)
                if lastKey >= 0 { seconds += min(0.5,t-lastKey) }
                lastKey = t; bytes += record.count; count += 1
                if count % 20 == 0 { try stream?.synchronize() }
                if bytes >= 1_000_000_000 || cells.count >= 600_000 {
                    finish("Segment saved at the prototype limit. Start another scan for the next area.")
                }
            } catch { finish("Write stopped. \(error.localizedDescription)") }
        }
        guard let provider = CGDataProvider(data: mask as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: w*4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

private extension Data {
    // All supported iOS devices use little-endian integer and IEEE-754 layouts.
    mutating func add<T>(_ value: T) {
        Swift.withUnsafeBytes(of: value) { append(contentsOf: $0) }
    }
}
