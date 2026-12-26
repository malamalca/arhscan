import ARKit
import simd

// An upright rectangle in the gravity-aligned AR session. Restrict each
// observation independently so walking around the glass still works.
struct GlassPane {
    // Keep samples up to 3 cm beyond the plane for the frame and depth noise.
    static let tolerance: Float = 0.03
    let a, b: SIMD2<Float> // X,Z endpoints
    let bottom, top, length: Float

    init?(_ first: SIMD4<Float>, _ opposite: SIMD4<Float>) {
        guard [first.x, first.y, first.z, opposite.x, opposite.y, opposite.z]
            .allSatisfy({ abs($0) <= 2000 }) else { return nil }
        a = SIMD2(first.x, first.z)
        b = SIMD2(opposite.x, opposite.z)
        bottom = min(first.y, opposite.y)
        top = max(first.y, opposite.y)
        length = simd_distance(a, b)
        guard top - bottom >= 0.1, length >= 0.1 else { return nil }
    }

    static func boundary(_ vertices: [SIMD3<Float>], transform m: simd_float4x4) -> GlassPane? {
        // Use the boundary in world space, independent of ARKit's extent rotation.
        let n = m.columns.1
        guard vertices.count >= 3, abs(n.y) < 0.1 else { return nil }
        let right = simd_normalize(SIMD4<Float>(-n.z, 0, n.x, 0))
        var left = Float.infinity, end = -Float.infinity
        var low = Float.infinity, high = -Float.infinity
        for vertex in vertices {
            let delta = m * SIMD4<Float>(vertex, 0)
            let horizontal = simd_dot(delta, right)
            left = min(left, horizontal)
            end = max(end, horizontal)
            low = min(low, delta.y)
            high = max(high, delta.y)
        }
        let up = SIMD4<Float>(0, 1, 0, 0)
        return GlassPane(m.columns.3 + left * right + low * up,
                         m.columns.3 + end * right + high * up)
    }

    // Intersect origin + t * ray with a + s * (b-a) in plan, then check height.
    // A unit-depth camera ray yields optical depth, a full displacement yields
    // a fraction of the distance to the sample. Slack is how much farther along
    // the ray the sample may lie before it is 3 cm from the plane. It grows at
    // oblique angles, where a small plane error is a long way along the ray.
    func hit(from origin: SIMD4<Float>, ray: SIMD4<Float>) -> (at: Float, slack: Float)? {
        let edge = b - a, offset = a - SIMD2(origin.x, origin.z)
        let det = ray.x * edge.y - ray.z * edge.x
        guard abs(det) > 1e-7 else { return nil }
        let t = (offset.x * edge.y - offset.y * edge.x) / det
        guard t > 0 else { return nil }
        let y = origin.y + t * ray.y
        guard y >= bottom, y <= top else { return nil }
        let s = (offset.x * ray.z - offset.y * ray.x) / det
        guard s >= 0, s <= 1 else { return nil }
        return (t, Self.tolerance * length / abs(det))
    }

    func blocks(from origin: SIMD4<Float>, point: SIMD4<Float>) -> Bool {
        guard let hit = self.hit(from: origin, ray: point - origin) else { return false }
        return 1 - hit.at > hit.slack
    }

    // Whether this rectangle takes in another one, to within 10 cm.
    func covers(_ other: GlassPane) -> Bool {
        let along = (b - a) / length
        return bottom <= other.bottom + 0.1 && top >= other.top - 0.1
            && [other.a, other.b].allSatisfy { point in
                let offset = point - a
                let position = simd_dot(offset, along)
                return position >= -0.1 && position <= length + 0.1
                    && abs(offset.x * along.y - offset.y * along.x) <= 0.1
            }
    }

    func inView(_ pose: simd_float4x4, lens: SIMD4<Float>, width: Int, height: Int) -> Bool {
        // Exclude only panes wholly outside one frustum plane.
        let inverse = pose.inverse
        let corners = [a, b].flatMap { xz in
            [bottom, top].map { y in inverse * SIMD4<Float>(xz.x, y, xz.y, 1) }
        }
        return !corners.allSatisfy { $0.z >= 0 }
            && !corners.allSatisfy { $0.z < -5 }
            && !corners.allSatisfy { $0.x * lens.x < lens.z * $0.z }
            && !corners.allSatisfy { $0.x * lens.x > (lens.z - Float(width)) * $0.z }
            && !corners.allSatisfy { $0.y * lens.y > -lens.w * $0.z }
            && !corners.allSatisfy { $0.y * lens.y < (Float(height) - lens.w) * $0.z }
    }
}

// What ARKit currently says about a vertical plane.
enum WindowSighting {
    case window(GlassPane)
    case unsure
    case other

    init(_ anchor: ARPlaneAnchor) {
        switch anchor.classification {
        case .window:
            if let pane = GlassPane.boundary(anchor.geometry.boundaryVertices, transform: anchor.transform) {
                self = .window(pane)
            } else { self = .unsure }
        case .none: self = .unsure
        default: self = .other
        }
    }
}

struct GlassFilter {
    static let limit = 128
    var enabled = false
    var automatic = true
    private var tracked: [(id: UUID, pane: GlassPane)] = []
    var windows: [GlassPane] { tracked.map { $0.pane } }
    private(set) var manual: [GlassPane] = []
    private(set) var first: SIMD4<Float>?
    private(set) var target: SIMD4<Float>?
    private(set) var distance: Float?
    private var timestamp = -Double.infinity
    var message: String?

    var panes: [GlassPane] {
        automatic ? manual + Array(windows.prefix(Self.limit - manual.count)) : manual
    }

    mutating func updateWindows(_ anchors: [ARAnchor]) {
        guard ARPlaneAnchor.isClassificationSupported else { return }
        track(anchors.compactMap { anchor -> (id: UUID, sighting: WindowSighting)? in
            guard let plane = anchor as? ARPlaneAnchor, plane.alignment == .vertical else { return nil }
            return (id: plane.identifier, sighting: WindowSighting(plane))
        })
    }

    // The final panes filter every earlier frame. Keep a window's last bounds
    // when ARKit becomes unsure or stops reporting it. Drop it only when the
    // same plane is identified as something else.
    mutating func track(_ planes: [(id: UUID, sighting: WindowSighting)]) {
        for plane in planes {
            let index = tracked.firstIndex { $0.id == plane.id }
            switch plane.sighting {
            case .window(let pane):
                if let i = index { tracked[i].pane = pane }
                else { tracked.append((id: plane.id, pane: pane)) }
            case .unsure: break
            case .other: if let i = index { tracked.remove(at: i) }
            }
        }
        // Merged planes disappear into a larger one. Do not count both.
        let reported = Set(planes.map { $0.id })
        let current = tracked.filter { reported.contains($0.id) }
        tracked.removeAll { old in
            !reported.contains(old.id) && current.contains { $0.pane.covers(old.pane) }
        }
    }

    mutating func clearTarget() {
        target = nil
        distance = nil
    }

    // Sample the solid frame at the portrait crosshair, never the assumed
    // depth of the pane. Reject noisy edges and stale tracking.
    mutating func aim(depth: UnsafeRawPointer, stride: Int, confidence: UnsafeRawPointer,
                      confidenceStride: Int, width: Int, height: Int, lens: SIMD4<Float>,
                      pose: simd_float4x4, time: Double) {
        clearTarget()
        guard width >= 5, height >= 5 else { return }
        var samples = [Float]()
        for y in (height/2-2)...(height/2+2) {
            let d = depth.advanced(by: y*stride).assumingMemoryBound(to: Float.self)
            let q = confidence.advanced(by: y*confidenceStride).assumingMemoryBound(to: UInt8.self)
            for x in (width/2-2)...(width/2+2) {
                if q[x] >= 1 && q[x] <= 2 && d[x] >= 0.25 && d[x] <= 5 { samples.append(d[x]) }
            }
        }
        guard samples.count >= 10 else { return }
        samples.sort()
        let z = samples[samples.count/2]
        guard samples.filter({ abs($0 - z) <= 0.04 }).count * 3 >= samples.count * 2 else { return }
        let u = (Float(width)-1)/2, v = (Float(height)-1)/2
        target = pose * SIMD4<Float>((u-lens.z)*z/lens.x, (lens.w-v)*z/lens.y, -z, 1)
        timestamp = time
        distance = z
    }

    mutating func mark(now: Double) {
        message = nil
        guard let point = target, now - timestamp < 0.4 else {
            message = "Hold the crosshair on a solid frame corner."
            return
        }
        guard panes.count < Self.limit else {
            message = "Glass limit reached. Start another scan."
            return
        }
        guard let start = first else { first = point; return }
        guard let pane = GlassPane(start, point) else {
            message = "Aim at the diagonally opposite corner."
            return
        }
        manual.append(pane)
        first = nil
    }

    mutating func undo() {
        message = nil
        if first != nil { first = nil }
        else { _ = manual.popLast() }
    }
}
