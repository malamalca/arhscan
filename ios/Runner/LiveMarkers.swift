import UIKit
import simd

struct LiveMarker {
    let id: Int
    let corners: [CGPoint]
    let center: SIMD4<Float>?
    var count = 0
    var issue: String?

    static func detect(luma: UnsafeRawPointer, imageWidth: Int, imageHeight: Int, stride: Int,
                       width: Int, height: Int, depth: UnsafeMutableRawPointer, depthStride: Int,
                       confidence: UnsafeMutableRawPointer, confidenceStride: Int,
                       intrinsics: SIMD4<Float>, pose: simd_float4x4) -> [LiveMarker] {
        var buffer = [LSMarker](repeating: LSMarker(), count: 16)
        let found = LSDetectMarkers(luma.assumingMemoryBound(to: UInt8.self), Int32(imageWidth),
                                    Int32(imageHeight), Int32(stride), Int32(width), Int32(height),
                                    &buffer, 16)
        return buffer.prefix(Int(found)).map { hit in
            let q = hit.corners
            let corners = [q.0, q.1, q.2, q.3].map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            let u = (q.0.x + q.1.x + q.2.x + q.3.x) / 4
            let v = (q.0.y + q.1.y + q.2.y + q.3.y) / 4
            // Sample an inset patch. Reject weak or mixed depth before crediting a frame.
            let side = (0..<4).map { i -> CGFloat in
                let a = corners[i], b = corners[(i+1)%4]
                return hypot(a.x-b.x, a.y-b.y)
            }.min() ?? 0
            let r = min(12, Int(side / 4))
            var samples = [Float]()
            for y in max(0, Int(v)-r)...min(height-1, Int(v)+r) {
                let d = depth.advanced(by: y*depthStride).assumingMemoryBound(to: Float.self)
                let c = confidence.advanced(by: y*confidenceStride).assumingMemoryBound(to: UInt8.self)
                for x in max(0, Int(u)-r)...min(width-1, Int(u)+r) {
                    if c[x] >= 1 && c[x] <= 2 && d[x] >= 0.25 && d[x] <= 4 {
                        samples.append(d[x])
                    }
                }
            }
            var center: SIMD4<Float>?
            if samples.count >= 40 {
                samples.sort()
                let z = samples[samples.count/2]
                if samples.filter({ abs($0 - z) < 0.04 }).count * 4 >= samples.count * 3 {
                    center = pose * SIMD4<Float>((u-intrinsics.z)*z/intrinsics.x,
                                                 (intrinsics.w-v)*z/intrinsics.y, -z, 1)
                }
            }
            return LiveMarker(id: Int(hit.markerID), corners: corners, center: center)
        }
    }

    // Keep the black border and a white margin even when Compact would drop
    // repeated or low confidence pixels. The desktop detector needs the RGB.
    static func keepMask(_ hits: [LiveMarker], width: Int, height: Int) -> [Bool] {
        guard !hits.isEmpty else { return [] }
        var mask = [Bool](repeating: false, count: width*height)
        for hit in hits {
            let xs = hit.corners.map { Int($0.x) }, ys = hit.corners.map { Int($0.y) }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { continue }
            let margin = max(4, max(x1-x0, y1-y0)/6)
            for y in max(0, y0-margin)...min(height-1, y1+margin) {
                for x in max(0, x0-margin)...min(width-1, x1+margin) { mask[y*width+x] = true }
            }
        }
        return mask
    }
}

struct MarkerHistory {
    private var anchors: [Int: SIMD4<Float>] = [:]
    private var rivals: [Int: (center: SIMD4<Float>, count: Int)] = [:]
    private(set) var counts: [Int: Int] = [:]
    private(set) var visible: [LiveMarker] = []
    private(set) var size = CGSize.zero

    mutating func clearView() { visible = [] }

    // Called exactly once after a successful frame write. A repeated ID in
    // the same image cannot identify a unique physical target.
    mutating func record(_ hits: [LiveMarker], width: Int, height: Int) {
        size = CGSize(width: width, height: height)
        let groups = Dictionary(grouping: hits, by: { $0.id })
        visible = []
        for var hit in hits {
            let id = hit.id
            if groups[id]?.count != 1 {
                hit.issue = "Duplicate ID"
            } else if let center = hit.center {
                if let anchor = anchors[id], simd_distance(anchor, center) > 0.05 {
                    // One bad first reading must not block an ID for the whole scan.
                    // Move to another position once more observations support it.
                    var rival = rivals[id] ?? (center: center, count: 0)
                    if simd_distance(rival.center, center) > 0.05 { rival = (center: center, count: 0) }
                    rival.count += 1
                    if rival.count > counts[id] ?? 0 {
                        anchors[id] = rival.center
                        counts[id] = rival.count
                        rivals[id] = nil
                    } else {
                        rivals[id] = rival
                        hit.issue = "Check position"
                    }
                } else {
                    anchors[id] = anchors[id] ?? center
                    counts[id, default: 0] += 1
                }
            } else {
                hit.issue = "Check depth"
            }
            hit.count = counts[id] ?? 0
            visible.append(hit)
        }
    }
}

// Draw with the same clockwise rotation and aspect-fill crop as the camera.
final class MarkerOverlay: UIView {
    var markers: [LiveMarker] = []
    var sensor = CGSize.zero

    func show(_ hits: [LiveMarker], size: CGSize) {
        guard !hits.isEmpty || !markers.isEmpty else { return }
        markers = hits
        sensor = size
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard sensor.width > 0, sensor.height > 0 else { return }
        let scale = max(bounds.width/sensor.height, bounds.height/sensor.width)
        for marker in markers {
            let path = UIBezierPath()
            for (i,p) in marker.corners.enumerated() {
                let screen = CGPoint(x: bounds.midX + (sensor.height/2-p.y-0.5)*scale,
                                     y: bounds.midY + (p.x+0.5-sensor.width/2)*scale)
                if i == 0 { path.move(to: screen) } else { path.addLine(to: screen) }
            }
            path.close()
            guard path.bounds.intersects(bounds) else { continue }
            let color: UIColor = marker.issue != nil ? .systemOrange : (marker.count >= 2 ? .systemMint : .systemYellow)
            UIColor.black.setStroke()
            path.lineWidth = 5
            path.stroke()
            color.setStroke()
            path.lineWidth = 2.5
            path.stroke()
            let status = marker.issue ?? (marker.count == 1 ? "1 frame" : "\(marker.count) frames")
            let text = "ID \(marker.id) · \(status)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 13), .foregroundColor: color
            ]
            let size = text.size(withAttributes: attributes)
            let x = max(8, min(bounds.width-size.width-8, path.bounds.midX-size.width/2))
            let y = max(6, min(bounds.height-size.height-6, path.bounds.minY-size.height-10))
            let label = CGRect(origin: CGPoint(x: x, y: y), size: size)
            UIColor.black.withAlphaComponent(0.86).setFill()
            UIBezierPath(roundedRect: label.insetBy(dx: -6, dy: -4), cornerRadius: 5).fill()
            text.draw(in: label, withAttributes: attributes)
        }
    }
}
