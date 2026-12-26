import ARKit
import AVFoundation
import Compression
import Flutter
import simd
import UIKit

final class ScannerFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
                arguments args: Any?) -> FlutterPlatformView {
        Scanner(frame, viewId, messenger)
    }
}

// Show ARKit's camera buffer without copying it through the CPU. The sensor
// image is landscape, so turn the layer clockwise for the portrait screen.
private final class CameraView: UIView {
    private let video = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        video.videoGravity = .resizeAspectFill
        layer.addSublayer(video)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.bounds = CGRect(x: 0, y: 0, width: bounds.height, height: bounds.width)
        video.position = CGPoint(x: bounds.midX, y: bounds.midY)
        video.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2))
        CATransaction.commit()
    }

    func show(_ image: CVPixelBuffer, at time: Double) {
        if video.status == .failed { video.flush() }
        guard video.isReadyForMoreMediaData else { return }
        if format.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: image) }) ?? true {
            format = nil
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: image, formatDescriptionOut: &format)
        }
        guard let format = format else { return }
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 1_000_000),
            decodeTimeStamp: .invalid)
        var created: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: image, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &created)
        guard let sample = created else { return }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(list) > 0 {
            let flags = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                flags,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        video.enqueue(sample)
    }

    func clear() { video.flushAndRemoveImage() }
}

// One session per platform view. UI and session callbacks arrive on main.
// Only one ARFrame at a time may be retained by the processing queue.
final class Scanner: NSObject, FlutterPlatformView, ARSessionDelegate {
    private let root: UIView
    private let camera = CameraView()
    private let tint = UIImageView()
    private let markerOverlay = MarkerOverlay()
    private let session = ARSession()
    private let channel: FlutterMethodChannel
    private let worker = DispatchQueue(label: "arhscan.capture", qos: .userInitiated)
    private let capture = Recording()
    private var processing = false
    private var lastPreview = -1.0
    private var lastWork = -1.0
    // Remember tracking trouble on frames that never reach the worker.
    private var lost = false
    private var relocalizing = false
    private var thermal = ProcessInfo.ThermalState.nominal
    private var criticalSince: Double?
    private var denied = false
    private var running = false
    private var closed = false
    private var tracking = false
    private var hint = "Waiting for camera permission…"
    private var lastGood = -1.0
    private var ownsBatteryMonitoring = false
    private var previousIdleTimerDisabled: Bool?

    init(_ bounds: CGRect, _ id: Int64, _ messenger: FlutterBinaryMessenger) {
        root = UIView(frame: bounds)
        channel = FlutterMethodChannel(name: "arhscan/camera/\(id)", binaryMessenger: messenger)
        super.init()
        if !UIDevice.current.isBatteryMonitoringEnabled {
            UIDevice.current.isBatteryMonitoringEnabled = true
            ownsBatteryMonitoring = true
        }
        root.backgroundColor = .black
        for layer in [camera, tint] {
            layer.frame = root.bounds
            layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            layer.clipsToBounds = true
            root.addSubview(layer)
        }
        tint.contentMode = .scaleAspectFill
        markerOverlay.frame = root.bounds
        markerOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        markerOverlay.isOpaque = false
        markerOverlay.isUserInteractionEnabled = false
        markerOverlay.backgroundColor = .clear
        root.addSubview(markerOverlay)
        session.delegate = self
        channel.setMethodCallHandler { [weak self] call, reply in
            guard let self = self else { reply(nil); return }
            self.command(call.method, glass: call.arguments as? Bool == true, reply)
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
                else {
                    self.denied = true
                    self.hint = "Allow Camera in Settings, then reopen LidarScan."
                }
            }
        }
    }

    private func begin() {
        guard !closed, !running else { return }
        let config = ARWorldTrackingConfiguration()
        config.frameSemantics.insert(.sceneDepth)
        config.worldAlignment = .gravity
        // About four frames are stored per second. Prefer 30 fps to 60 for less heat.
        let standard = config.videoFormat
        if let format = ARWorldTrackingConfiguration.supportedVideoFormats.first(where: {
            $0.framesPerSecond == 30 && $0.imageResolution == standard.imageResolution
                && $0.captureDeviceType == standard.captureDeviceType
        }) { config.videoFormat = format }
        // Preview, recording and pause all use the live camera without touch input.
        previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        running = true
        tracking = false
        hint = "Move slowly across a textured surface."
    }

    @objc private func background(_ notification: Notification) {
        endSession()
        interrupt("Scan closed when the app went into the background.")
    }
    private func endSession() {
        guard !closed else { return }
        closed = true
        if let previous = previousIdleTimerDisabled {
            UIApplication.shared.isIdleTimerDisabled = previous
            previousIdleTimerDisabled = nil
        }
        if ownsBatteryMonitoring {
            UIDevice.current.isBatteryMonitoringEnabled = false
            ownsBatteryMonitoring = false
        }
        tracking = false
        running = false
        session.delegate = nil
        session.pause()
        camera.clear()
        tint.image = nil
        markerOverlay.show([], size: .zero)
    }
    private func interrupt(_ message: String) {
        tracking = false
        hint = message
        worker.async { [capture] in
            if capture.active { capture.finish(message) }
        }
    }
    func sessionWasInterrupted(_ session: ARSession) {
        endSession()
        interrupt("Capture interrupted. Close the camera and start a new scan.")
    }
    func session(_ session: ARSession, didFailWithError error: Error) {
        endSession()
        interrupt(error.localizedDescription)
    }
    func view() -> UIView { root }
    deinit {
        NotificationCenter.default.removeObserver(self)
        endSession()
        channel.setMethodCallHandler(nil)
        worker.async { [capture] in if capture.active { capture.finish(nil) } }
    }

    private func command(_ action: String, glass: Bool, _ reply: @escaping FlutterResult) {
        if action == "close" { endSession() }
        let ok = !closed && tracking && CACurrentMediaTime() - lastGood < 1.0
        let guidance = tracking && !ok ? "Waiting for depth…" : hint
        if ok, action == "start" || action == "startLossless",
           let config = session.configuration as? ARWorldTrackingConfiguration {
            let detection: ARWorldTrackingConfiguration.PlaneDetection =
                glass && ARPlaneAnchor.isClassificationSupported ? [.vertical] : []
            if config.planeDetection != detection {
                config.planeDetection = detection
                session.run(config)
            }
        }
        let battery = UIDevice.current.batteryLevel
        let state = UIDevice.current.batteryState
        let charging = state == .charging || state == .full
        let denied = self.denied
        thermal = ProcessInfo.processInfo.thermalState
        let heat: String
        switch thermal {
        case .nominal: heat = "nominal"
        case .fair: heat = "fair"
        case .serious: heat = "serious"
        case .critical: heat = "critical"
        @unknown default: heat = "unknown"
        }
        // Save before iOS stops the camera or the phone shuts down.
        let now = CACurrentMediaTime()
        if thermal != .critical { criticalSince = nil }
        else if criticalSince == nil { criticalSince = now }
        let overheated = criticalSince.map { now - $0 >= 20 } ?? false
        worker.async { [capture] in
            let r = capture
            switch action {
            case "start" where ok && r.mode == "ready": r.start(compact: true, glass: glass)
            case "startLossless" where ok && r.mode == "ready": r.start(compact: false, glass: glass)
            case "glassMark" where ok && r.active && r.glass.enabled: r.glass.mark(now: now)
            case "glassUndo" where r.active && r.glass.enabled: r.glass.undo()
            case "glassAuto" where r.active && r.glass.enabled && ARPlaneAnchor.isClassificationSupported:
                r.glass.automatic.toggle()
            case "pause" where r.mode == "recording": r.mode = "paused"
            case "resume" where ok && r.mode == "paused":
                r.resume()
            case "stop" where r.active: r.finish(nil)
            case "close" where r.active: r.finish(nil)
            default: break
            }
            if overheated && r.active {
                r.finish("Critical heat. Recording stopped. Let the phone cool before scanning again.")
            }
            var status = r.status(ok, guidance)
            if battery >= 0 { status["battery"] = Int((battery * 100).rounded()) }
            status["charging"] = charging
            status["thermal"] = heat
            status["cameraDenied"] = denied
            DispatchQueue.main.async { [status] in reply(status) }
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !closed, running else { return }
        switch frame.camera.trackingState {
        case .normal:
            tracking = frame.sceneDepth?.confidenceMap != nil
            hint = tracking ? "Move slowly. Keep nearby surfaces in view." : "Waiting for LiDAR…"
        case .limited(.excessiveMotion):
            tracking = false
            hint = "Moving too fast. Hold the phone steady."
        case .limited(.relocalizing):
            tracking = false
            relocalizing = true
            hint = "Tracking lost. Return to a familiar corner and hold still."
        case .limited(.insufficientFeatures):
            tracking = false
            hint = "Too little detail. Aim at a textured surface or corner."
        case .limited(.initializing):
            tracking = false
            hint = "Starting tracking. Move slowly across a detailed surface."
        default:
            tracking = false
            hint = "Tracking limited. Return to a detailed area."
        }
        if tracking { lastGood = CACurrentMediaTime() } else { lost = true }
        let t = frame.timestamp
        let hot = thermal == .serious || thermal == .critical
        if t - lastPreview >= (hot ? 1.0/18 : 1.0/35) {
            lastPreview = t
            camera.show(frame.capturedImage, at: t)
        }
        // Keyframes are at least 0.24 s apart. One overlay pass fits between them
        // unless the phone is hot.
        guard !processing, t - lastWork >= (hot ? 0.24 : 0.12) else { return }
        lastWork = t
        let usable = tracking, interrupted = lost, relocalized = relocalizing
        lost = false
        relocalizing = false
        processing = true
        // The worker must not own the view, or UIKit could be released off main.
        worker.async { [weak self, capture] in
            autoreleasepool {
                if interrupted { capture.trackingLost(relocalizing: relocalized) }
                let mask = usable ? capture.consume(frame) : nil
                let hits = capture.mode == "recording" ? capture.markers.visible : []
                let sensor = capture.markers.size
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, !self.closed else { return }
                    self.tint.image = mask.map { UIImage(cgImage: $0, scale: 1, orientation: .right) }
                    self.markerOverlay.show(hits, size: sensor)
                    self.processing = false
                }
            }
        }
    }
}

enum ScanFormat {
    static let magic = Data("ARHSCAN2".utf8)

    // Reserve fixed space before the first block so a late detection or undo
    // can affect every keyframe without rewriting the recording.
    static func glassHeader(_ panes: [GlassPane]) -> Data {
        precondition(panes.count <= GlassFilter.limit)
        var table = Data()
        table.add(UInt32(panes.count))
        for pane in panes {
            for value in [pane.a.x, pane.a.y, pane.b.x, pane.b.y, pane.bottom, pane.top] {
                table.add(value)
            }
        }
        table.append(Data(count: (GlassFilter.limit - panes.count) * 24))
        var header = Data("ARHSCAN3".utf8)
        header.add(adler32(table))
        header.append(table)
        return header
    }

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

    // Depth pixel u covers image columns u*s to (u+1)*s, so its center lies at
    // (u+0.5)*s. Shift the principal point to let readers use integer u and v.
    static func intrinsics(_ k: simd_float3x3, imageWidth: Int, imageHeight: Int,
                           width: Int, height: Int) -> SIMD4<Float> {
        let sx = Float(width)/Float(imageWidth), sy = Float(height)/Float(imageHeight)
        return SIMD4<Float>(k[0][0]*sx, k[1][1]*sy, k[2][0]*sx - 0.5, k[2][1]*sy - 0.5)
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
        let behindGlass: Bool
    }
    private var seen: [Cell: Observation] = [:]
    private var frame = 0

    mutating func begin(_ index: Int) {
        if index % 48 == 0 || seen.count >= 500_000 {
            seen.removeAll(keepingCapacity: true)
        }
        frame = index
    }
    mutating func keep(_ world: SIMD4<Float>, _ quality: UInt8, _ u: Int, _ v: Int,
                       behindGlass: Bool = false) -> Bool {
        let key = Cell(world, scale: 100)
        // A ray through glass must never exhaust the repeat budget for a
        // subsequent clear view of that cell from the other side.
        if var previous = seen[key], previous.behindGlass == behindGlass {
            let another = previous.frame != frame && previous.repeats < 2
            guard another || quality > previous.best else {
                return u % 4 == 0 && v % 4 == 0
            }
            if another { previous.repeats += 1 }
            previous.frame = frame
            previous.best = max(previous.best, quality)
            seen[key] = previous
        } else {
            seen[key] = Observation(frame: frame, repeats: 1, best: quality, behindGlass: behindGlass)
        }
        return true
    }
}

// Bounded overview. Retain every nth newly occupied cell, doubling the stride
// as the scan grows. Never traverse the full coverage dictionary during a poll.
struct ScanMinimap {
    static let pointLimit = 4096
    static let pathLimit = 1024
    private(set) var points: [SIMD4<Float>] = []
    private var sources: [(origin: SIMD4<Float>, depth: Float)] = []
    private(set) var path: [SIMD4<Float>] = []
    private var spacing = 1
    private var camera: [SIMD4<Float>] = []

    mutating func add(_ point: SIMD4<Float>, index: Int, origin: SIMD4<Float> = .zero, depth: Float = 0) {
        guard index % spacing == 0 else { return }
        if points.count == Self.pointLimit {
            sources = stride(from: 0, to: sources.count, by: 2).map { sources[$0] }
            points = stride(from: 0, to: points.count, by: 2).map { points[$0] }
            spacing *= 2
        }
        points.append(point)
        sources.append((origin, depth))
    }

    mutating func locate(_ pose: simd_float4x4) {
        camera = [pose.columns.3, -pose.columns.2]
    }

    mutating func record(_ position: SIMD4<Float>, newSegment: Bool) {
        // w marks a segment start. Never interpolate across tracking loss or a pause.
        if !newSegment, var last = path.last {
            last.w = 1
            if simd_distance_squared(last, position) < 0.0025 { return }
        }
        if path.count == Self.pathLimit {
            var reduced = [path[0]]
            for i in stride(from: 2, to: path.count, by: 2) {
                var vertex = path[i]
                vertex.w = max(path[i-1].w, vertex.w)
                reduced.append(vertex)
            }
            reduced.append(path[path.count-1])
            path = reduced
        }
        var vertex = position
        vertex.w = newSegment || path.isEmpty ? 1 : 0
        path.append(vertex)
    }

    var snapshot: [String: FlutterStandardTypedData]? { snapshot(excluding: []) }

    func snapshot(excluding panes: [GlassPane]) -> [String: FlutterStandardTypedData]? {
        guard !path.isEmpty else { return nil }
        func pack(_ vertices: [SIMD4<Float>]) -> FlutterStandardTypedData {
            vertices.withUnsafeBytes { FlutterStandardTypedData(float32: Data($0)) }
        }
        let visible = panes.isEmpty ? points : points.indices.compactMap { i -> SIMD4<Float>? in
            let source = sources[i]
            return panes.contains { $0.blocks(from: source.origin, point: points[i], depth: source.depth) }
                ? nil : points[i]
        }
        return ["points": pack(visible), "path": pack(path), "camera": pack(camera)]
    }
}

// One camera position per keyframe, shared by every 5 cm cell it introduced.
// Preview frames can read the map but never add evidence to it.
struct ScanCoverage {
    enum Level { case unseen, first, repeated, multiAngle }
    private struct Observation {
        let anchor: Int
        var high: Bool
        var level: Level = .first
    }
    static let limit = 600_000
    private static let maxCosine = cos(Float.pi / 30) // 6 degrees
    private var cameras: [SIMD4<Float>] = []
    private var cells: [Cell: Observation] = [:]
    var minimap = ScanMinimap()
    private(set) var overlapping = 0
    private(set) var multiAngle = 0
    var count: Int { cells.count }

    mutating func begin(_ camera: SIMD4<Float>) {
        cameras.append(camera)
        overlapping = 0
    }

    mutating func sample(_ world: SIMD4<Float>, quality: UInt8, write: Bool, depth: Float = 0) -> Level {
        let key = Cell(world)
        let frame = cameras.count - 1
        guard var seen = cells[key] else {
            guard write, cells.count < Self.limit else { return .unseen }
            minimap.add(world, index: cells.count, origin: cameras[frame], depth: depth)
            cells[key] = Observation(anchor: frame, high: quality == 2)
            return .first
        }
        guard write else { return seen.level }
        // Adjacent pixels in a single frame often hit the same cell.
        if seen.anchor == frame {
            if !seen.high && quality == 2 {
                seen.high = true
                cells[key] = seen
            }
            return .first
        }
        overlapping += 1
        if seen.level == .multiAngle { return .multiAngle }
        let origin = cameras[seen.anchor], current = cameras[frame]
        var level = Level.repeated
        if (seen.high || quality == 2) && simd_distance_squared(origin, current) >= 0.01 {
            // Use one target for both rays. Rotating in place is not parallax.
            let a = world - origin, b = world - current
            let cosine = simd_dot(a, b) / sqrt(simd_length_squared(a) * simd_length_squared(b))
            if cosine <= Self.maxCosine {
                level = .multiAngle
                multiAngle += 1
            }
        }
        if seen.level != level {
            seen.level = level
            cells[key] = seen
        }
        return level
    }
}

// Evaluate each stored frame once, independent of Flutter's polling frequency.
struct ScanQuality {
    enum Warning: String { case depth, motion, overlap, drift }
    private var previous: (time: Double, pose: simd_float4x4)?
    private var candidate: Warning?
    private var driftUntil = -1.0
    private(set) var awaitingRecovery = false
    private var relocalized = false
    private(set) var newSegment = true
    private(set) var warning: Warning?
    private(set) var speed: Float?
    private(set) var overlap: Int?
    private(set) var depth = 0

    mutating func trackingLost(relocalizing: Bool) {
        awaitingRecovery = true
        warning = nil
        candidate = nil
        relocalized = relocalized || relocalizing
    }

    mutating func update(time: Double, pose: simd_float4x4, valid: Int, pixels: Int, shared: Int) {
        depth = 100 * valid / pixels
        let old = previous
        previous = (time, pose)
        newSegment = old == nil || awaitingRecovery
        defer { awaitingRecovery = false; relocalized = false }
        speed = nil
        overlap = nil
        var fast = false
        if let old = old {
            let dt = time - old.time
            let distance = simd_distance(pose.columns.3, old.pose.columns.3)
            // Trace of the relative rotation includes roll as well as pan and tilt.
            let trace = simd_dot(pose[0], old.pose[0]) + simd_dot(pose[1], old.pose[1])
                + simd_dot(pose[2], old.pose[2])
            let angle = acos(max(-1, min(1, (trace - 1) / 2))) * 180 / Float.pi
            if relocalized || dt >= 1 || (dt > 0 && distance > 0.5 && distance / Float(dt) > 2.5) {
                // A missing interval or abrupt pose jump suggests risk, not measured drift.
                newSegment = true
                driftUntil = time + 4
            } else if dt > 0 && !awaitingRecovery {
                let rate = distance / Float(dt)
                speed = rate
                fast = rate > 0.65 || angle / Float(dt) > 50
                if valid > 0 { overlap = 100 * shared / valid }
            }
        }
        let next: Warning?
        if depth < 15 { next = .depth }
        else if time < driftUntil { next = .drift }
        else if fast { next = .motion }
        else if let overlap = overlap, overlap < 25 { next = .overlap }
        else { next = nil }
        // Require two samples for routine changes. Retire a stale warning even
        // if two different conditions alternate after its cause disappears.
        if next == .drift || candidate == next {
            warning = next
        } else if warning != next && warning != candidate {
            warning = nil
        }
        candidate = next
    }
}

// All recording state is confined to the serial worker queue.
private final class Recording {
    private static let byteLimit = 1_000_000_000
    private var diskCheck = -Double.infinity
    private var freeAtCheck: Int?
    private var bytesAtCheck = 0
    var mode = "ready"
    var active: Bool { mode == "recording" || mode == "paused" }
    var file: URL?
    private var lastKey = -1.0
    private var stream: FileHandle?
    private var count = 0
    private var bytes = 0
    private var seconds = 0.0
    private var problem: String?
    private var coverage = ScanCoverage()
    private var quality = ScanQuality()
    private(set) var markers = MarkerHistory()
    private var compact = true
    private var filter = RepeatFilter()
    private var lastPaneCount = 0
    var glass = GlassFilter()

    // Read volume metadata off the UI thread, not once per camera frame.
    // Between checks account only for data written since that reading.
    private func availableBytes() -> Int? {
        let now = CACurrentMediaTime()
        if now - diskCheck >= 5 {
            diskCheck = now
            bytesAtCheck = bytes
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            freeAtCheck = folder.flatMap { DeviceStorage.available(at: $0) }
        }
        guard let free = freeAtCheck, free >= 0 else { return nil }
        return max(0, free - (bytes - bytesAtCheck))
    }

    func status(_ ok: Bool, _ guidance: String) -> [String: Any] {
        var hint = guidance
        if mode == "saved" { hint = "Saved in Files → On My iPhone → LidarScan." }
        else if mode == "paused" && ok { hint = "Paused. Stay near the scanned area." }
        var values: [String: Any] = ["mode": mode, "tracking": ok, "hint": hint, "frames": count,
            "seconds": Int(seconds), "mb": String(format: "%.1f", Double(bytes)/1_000_000),
            "cells": coverage.count, "multiAngle": coverage.multiAngle,
            "name": file?.lastPathComponent ?? ""]
        if let free = availableBytes() { values["freeBytes"] = free }
        if active {
            values["recordedSeconds"] = seconds
            values["fileBytesLeft"] = max(0, Self.byteLimit - bytes)
            values["cellsLeft"] = max(0, ScanCoverage.limit - coverage.count)
        }
        if active, let snapshot = coverage.minimap.snapshot(excluding: glass.panes) { values["minimap"] = snapshot }
        if active && glass.enabled {
            values["glassAuto"] = glass.automatic
            values["glassSupported"] = ARPlaneAnchor.isClassificationSupported
            values["glassWindows"] = glass.panes.count - glass.manual.count
            values["glassManual"] = glass.manual.count
            values["glassPending"] = glass.first != nil
            if ok, let distance = glass.distance { values["glassDepth"] = Double(distance) }
            if let message = glass.message { values["glassMessage"] = message }
            if glass.automatic && glass.windows.count + glass.manual.count > GlassFilter.limit {
                values["glassMessage"] = "Glass limit reached. Some windows are unfiltered."
            }
        }
        if !markers.counts.isEmpty {
            values["markers"] = markers.counts.keys.sorted().map {
                ["id": $0, "count": markers.counts[$0] ?? 0]
            }
        }
        if mode == "recording" && ok && lastKey >= 0 && !quality.awaitingRecovery {
            values["depth"] = quality.depth
            if let speed = quality.speed { values["speed"] = Double(speed) }
            if let overlap = quality.overlap { values["overlap"] = overlap }
            if let warning = quality.warning { values["warning"] = warning.rawValue }
        }
        if let message = problem { values["error"] = message }
        return values
    }

    func reset() {
        mode = "ready"
        problem = nil
        filter = RepeatFilter()
        lastPaneCount = 0
        coverage = ScanCoverage()
        quality = ScanQuality()
        markers = MarkerHistory()
        diskCheck = -Double.infinity
        count = 0; bytes = 0; seconds = 0; lastKey = -1
        file = nil
    }
    func resume() {
        mode = "recording"
        lastKey = -1
        quality = ScanQuality()
    }
    func trackingLost(relocalizing: Bool) {
        glass.clearTarget()
        markers.clearView()
        if mode == "recording" { quality.trackingLost(relocalizing: relocalizing) }
    }
    func start(compact: Bool, glass: Bool) {
        reset()
        self.compact = compact
        self.glass = GlassFilter()
        self.glass.enabled = glass
        self.glass.automatic = glass && ARPlaneAnchor.isClassificationSupported
        if let free = availableBytes(), free < 2 * DeviceStorage.reserve {
            problem = "Not enough free storage. Free up space before recording."
            return
        }
        do {
            let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            let date = DateFormatter()
            date.locale = Locale(identifier: "en_US_POSIX")
            date.dateFormat = "yyyyMMdd-HHmmss"
            let name = "Scan-\(date.string(from: Date()))-\(UUID().uuidString.prefix(6)).arhscan"
            let url = docs.appendingPathComponent(name)
            let header = glass ? ScanFormat.glassHeader([]) : ScanFormat.magic
            try header.write(to: url, options: .withoutOverwriting)
            file = url
            let handle = try FileHandle(forWritingTo: url)
            stream = handle
            try handle.seekToEnd()
            bytes = header.count
            mode = "recording"
        } catch { finish(error.localizedDescription) }
    }
    private func checkpoint() throws {
        guard let stream = stream else { return }
        if glass.enabled {
            try stream.seek(toOffset: 8)
            try stream.write(contentsOf: ScanFormat.glassHeader(glass.panes).dropFirst(8))
            try stream.seekToEnd()
        }
        try stream.synchronize()
    }

    func finish(_ message: String?) {
        problem = message
        do {
            try checkpoint()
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
        let lens = ScanFormat.intrinsics(k, imageWidth: iw, imageHeight: ih, width: w, height: h)
        let fx = lens.x, fy = lens.y, cx = lens.z, cy = lens.w
        let pose = frame.camera.transform
        coverage.minimap.locate(pose)
        for buffer in [map, confidence, camera] { CVPixelBufferLockBaseAddress(buffer, .readOnly) }
        defer {
            for buffer in [map, confidence, camera] { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        }
        guard let dp = CVPixelBufferGetBaseAddress(map), let qp = CVPixelBufferGetBaseAddress(confidence),
              let yp = CVPixelBufferGetBaseAddressOfPlane(camera,0),
              let uvp = CVPixelBufferGetBaseAddressOfPlane(camera,1) else { return nil }
        let ds = CVPixelBufferGetBytesPerRow(map), qs = CVPixelBufferGetBytesPerRow(confidence)
        let ys = CVPixelBufferGetBytesPerRowOfPlane(camera,0), us = CVPixelBufferGetBytesPerRowOfPlane(camera,1)
        if glass.enabled {
            glass.updateWindows(frame.anchors)
            glass.aim(depth: dp, stride: ds, confidence: qp, confidenceStride: qs,
                      width: w, height: h, lens: lens, pose: pose, time: t)
        }
        let allPanes = glass.panes
        let panes = allPanes.filter { $0.inView(pose, lens: lens, width: w, height: h) }
        var hits = write ? LiveMarker.detect(
            luma: yp, imageWidth: iw, imageHeight: ih, stride: ys,
            width: w, height: h, depth: dp, depthStride: ds,
            confidence: qp, confidenceStride: qs,
            intrinsics: lens, pose: pose) : []
        let markerPixels = compact ? LiveMarker.keepMask(hits, width: w, height: h) : []
        if !panes.isEmpty {
            hits.removeAll { hit in
                guard let center = hit.center else { return false }
                let z = simd_dot(pose.columns.3 - center, pose.columns.2)
                return panes.contains { $0.blocks(from: pose.columns.3, point: center, depth: z) }
            }
        }
        // The overlay uses every second pixel. Between keyframes skip the others.
        let step = write ? 1 : 2, mw = (w+1)/2, mh = (h+1)/2
        var mask = Data(count: mw*mh*4)
        var pixels = Data(count: write ? w*h*8 : 0)
        if write && compact {
            if allPanes.count != lastPaneCount { filter = RepeatFilter() }
            lastPaneCount = allPanes.count
            filter.begin(count)
        }
        if write { coverage.begin(pose.columns.3) }
        var valid = 0, masked = 0
        mask.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                for v in stride(from: 0, to: h, by: step) {
                    let depths = dp.advanced(by: v*ds).assumingMemoryBound(to: Float.self)
                    let quality = qp.advanced(by: v*qs).assumingMemoryBound(to: UInt8.self)
                    let iy = (2*v+1)*ih/(2*h)
                    let luma = yp.advanced(by: iy*ys).assumingMemoryBound(to: UInt8.self)
                    let chroma = uvp.advanced(by: (iy/2)*us).assumingMemoryBound(to: UInt8.self)
                    for u in stride(from: 0, to: w, by: step) {
                        let d = depths[u], q = quality[u], i = v*w+u
                        let usable = q >= 1 && q <= 2 && d >= 0.25 && d <= 5
                        // Stipple gaps instead of flooding the camera view with red.
                        // Lossless still writes the original invalid samples below.
                        let shown = (u | v) & 1 == 0, j = ((v/2)*mw + u/2)*4
                        var stop = Float.infinity
                        if !panes.isEmpty {
                            let ray = pose * SIMD4<Float>((Float(u)-cx)/fx, (cy-Float(v))/fy, -1, 0)
                            for pane in panes {
                                stop = min(stop, pane.intersection(from: pose.columns.3, ray: ray))
                            }
                        }
                        let purple = stop <= 5 && (!usable || d >= stop - 0.03)
                        let behind = d > stop + 0.03
                        if stop <= 5 && (behind || !usable) { masked += 1 }
                        if shown && purple {
                            out[j] = 90; out[j+1] = 34; out[j+2] = 126; out[j+3] = 128
                        } else if shown && !usable && (u/2 + v/2) % 4 == 0 {
                            out[j] = 100; out[j+1] = 30; out[j+2] = 40; out[j+3] = 106
                        }
                        let keepMarker = !markerPixels.isEmpty && markerPixels[i]
                        if !usable && (!write || (compact && !keepMarker)) { continue }
                        let local = SIMD4<Float>((Float(u)-cx)*d/fx, (cy-Float(v))*d/fy, -d, 1)
                        let world = pose * local
                        if write && (!compact || keepMarker || filter.keep(world, q, u, v, behindGlass: behind)) {
                            let ix = (2*u+1)*iw/(2*w)
                            let yy = Int(luma[ix]), cb = Int(chroma[ix & ~1])-128
                            let cr = Int(chroma[(ix & ~1)+1])-128
                            let p = i*8
                            raw.storeBytes(of: d, toByteOffset: p, as: Float.self)
                            raw[p+4] = q
                            raw[p+5] = UInt8(clamping: yy + ((359*cr)>>8))
                            raw[p+6] = UInt8(clamping: yy - ((88*cb + 183*cr)>>8))
                            raw[p+7] = UInt8(clamping: yy + ((454*cb)>>8))
                        }
                        // Keep the original samples in the file for undo. Final pane
                        // boundaries apply to every observation in both readers.
                        guard usable && !behind else { continue }
                        valid += 1
                        let level = coverage.sample(world, quality: q, write: write, depth: d)
                        guard shown && !purple else { continue }
                        switch level {
                        case .unseen: break
                        case .multiAngle:
                            out[j] = 9; out[j+1] = 106; out[j+2] = 76; out[j+3] = 110
                        case .repeated:
                            out[j] = 26; out[j+1] = 62; out[j+2] = 108; out[j+3] = 110
                        case .first:
                            out[j] = 97; out[j+1] = 67; out[j+2] = 9; out[j+3] = 101
                        }
                    }
                }
            }
        }
        if write {
            do {
                var record = ScanFormat.header(w, h, t, lens, pose)
                record.append(ScanFormat.block(pixels))
                try stream?.write(contentsOf: record)
                markers.record(hits, width: w, height: h)
                quality.update(time: t, pose: pose, valid: valid, pixels: max(1, w*h - masked),
                               shared: coverage.overlapping)
                coverage.minimap.record(pose.columns.3, newSegment: quality.newSegment)
                if lastKey >= 0 { seconds += min(0.5,t-lastKey) }
                lastKey = t; bytes += record.count; count += 1
                if count % 20 == 0 { try checkpoint() }
                if bytes >= Self.byteLimit || coverage.count >= ScanCoverage.limit {
                    finish("Scan saved at the size limit. Start another scan for the next area.")
                } else if let free = availableBytes(), free < DeviceStorage.reserve {
                    finish("Storage is almost full. The scan was saved. Free up space before continuing.")
                }
            } catch { finish("Write stopped. \(error.localizedDescription)") }
        }
        guard let provider = CGDataProvider(data: mask as CFData) else { return nil }
        return CGImage(width: mw, height: mh, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: mw*4, space: CGColorSpaceCreateDeviceRGB(),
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
