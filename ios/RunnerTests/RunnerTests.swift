import XCTest
import simd
import Compression
@testable import Runner

final class RunnerTests: XCTestCase {
    func testGlassWindowUsesFiniteWorldBoundsAndBothSides() throws {
        let transform = simd_float4x4(columns: (
            SIMD4<Float>(1,0,0,0), SIMD4<Float>(0,0,1,0),
            SIMD4<Float>(0,-1,0,0), SIMD4<Float>(0,0,-1,1)))
        let pane = try XCTUnwrap(GlassPane.boundary([
            SIMD3(-0.6,0,-0.4), SIMD3(0.6,0,-0.4), SIMD3(0.6,0,0.4), SIMD3(-0.6,0,0.4)
        ], transform: transform))
        let eye = SIMD4<Float>(0,0,0,1), far = SIMD4<Float>(0,0,-2,1)
        XCTAssertTrue(pane.inView(matrix_identity_float4x4, lens: SIMD4(2,2,2,1), width: 5, height: 3))
        XCTAssertTrue(pane.blocks(from: eye, point: far))
        XCTAssertTrue(pane.blocks(from: far, point: eye))
        XCTAssertFalse(pane.blocks(from: eye, point: SIMD4(0,0,-1.02,1)))
        XCTAssertFalse(pane.blocks(from: eye, point: SIMD4(0,0,-0.5,1)))
        XCTAssertFalse(pane.blocks(from: eye, point: SIMD4(2,0,-2,1)))
        XCTAssertFalse(pane.blocks(from: eye, point: SIMD4(0,1,-2,1)))
        XCTAssertFalse(pane.blocks(from: eye, point: SIMD4(2,0,0,1)))
        var map = ScanMinimap()
        map.record(eye, newSegment: true)
        map.add(far, index: 0, origin: eye)
        XCTAssertEqual(map.snapshot(excluding: [pane])?["points"]?.data.count, 0)
        XCTAssertEqual(map.snapshot?["points"]?.data.count, 16)
    }

    func testGlassToleranceIsMeasuredFromThePlane() throws {
        let pane = try XCTUnwrap(GlassPane(SIMD4(-1,-1,0,1), SIMD4(1,1,0,1)))
        // From 60 degrees off axis, 2 cm behind the glass is 4 cm along the ray.
        let eye = SIMD4<Float>(2*sin(Float.pi/3), 0, 1, 1)
        XCTAssertFalse(pane.blocks(from: eye, point: SIMD4(0,0,-0.02,1)))
        XCTAssertTrue(pane.blocks(from: eye, point: SIMD4(0,0,-0.04,1)))
        let hit = try XCTUnwrap(pane.hit(from: SIMD4(0,0,1,1), ray: SIMD4(0,0,-1,0)))
        XCTAssertEqual(hit.at, 1, accuracy: 1e-5)
        XCTAssertEqual(hit.slack, 0.03, accuracy: 1e-5)
    }

    func testGlassWindowsSurviveUntilIdentifiedAsSomethingElse() throws {
        func pane(_ left: Float, _ right: Float, z: Float = 0) throws -> GlassPane {
            try XCTUnwrap(GlassPane(SIMD4(left,0,z,1), SIMD4(right,1,z,1)))
        }
        let first = UUID(), second = UUID()
        var filter = GlassFilter()
        filter.track([(id: first, sighting: .unsure)])
        XCTAssertTrue(filter.windows.isEmpty)
        filter.track([(id: first, sighting: .window(try pane(0,1)))])
        filter.track([(id: first, sighting: .window(try pane(0,1.2)))])
        XCTAssertEqual(filter.windows.map { $0.b.x }, [1.2])
        filter.track([(id: first, sighting: .unsure)])
        filter.track([])
        XCTAssertEqual(filter.windows.count, 1)
        // A window elsewhere leaves it alone. A larger one over it replaces it.
        filter.track([(id: second, sighting: .window(try pane(0,2,z: 1)))])
        XCTAssertEqual(filter.windows.count, 2)
        filter.track([(id: second, sighting: .window(try pane(-0.05,2)))])
        XCTAssertEqual(filter.windows.map { $0.b.x }, [2])
        filter.track([(id: second, sighting: .other)])
        XCTAssertTrue(filter.windows.isEmpty)
    }

    func testGlassHeaderMatchesWindowsFixture() throws {
        let pane = try XCTUnwrap(GlassPane(SIMD4(-0.6,-0.4,-1,1), SIMD4(0.6,0.4,-1,1)))
        let header = ScanFormat.glassHeader([pane])
        XCTAssertEqual(header.count, 3088)
        XCTAssertEqual(Data(header.prefix(8)), Data("ARHSCAN3".utf8))
        // Adler-32 of struct.pack("<I6f", 1, -.6, -1, .6, -1, -.4, .4) + bytes(127*24).
        XCTAssertEqual(Array(header[8..<16]), [220,11,81,190,1,0,0,0])
    }

    func testGlassManualCornersNeedFreshDepthAndUndo() {
        var filter = GlassFilter()
        let depth = [Float](repeating: 1, count: 25)
        func aim(_ x: Float, _ y: Float, quality: UInt8 = 2) {
            var pose = matrix_identity_float4x4
            pose.columns.3 = SIMD4(x,y,0,1)
            let confidence = [UInt8](repeating: quality, count: 25)
            depth.withUnsafeBytes { d in
                confidence.withUnsafeBytes { q in
                    filter.aim(depth: d.baseAddress!, stride: 20, confidence: q.baseAddress!,
                               confidenceStride: 5, width: 5, height: 5, lens: SIMD4(4,4,2,2),
                               pose: pose, time: 10)
                }
            }
        }
        aim(0,0,quality: 0)
        filter.mark(now: 10)
        XCTAssertNil(filter.first)
        aim(0,0)
        filter.mark(now: 11)
        XCTAssertNil(filter.first)
        filter.mark(now: 10.1)
        XCTAssertEqual(filter.first, SIMD4(0,0,-1,1))
        aim(1,0)
        filter.mark(now: 10.1)
        XCTAssertTrue(filter.manual.isEmpty)
        aim(1,1)
        filter.mark(now: 10.1)
        XCTAssertNil(filter.first)
        filter.automatic = false
        XCTAssertEqual(filter.panes.count, 1)
        filter.undo()
        XCTAssertTrue(filter.panes.isEmpty)
        filter.mark(now: 10.1)
        filter.undo()
        XCTAssertNil(filter.first)
    }

    func testLiveSheetDetectionAndCompactMargin() throws {
        let w = 128, h = 96
        let luma = UnsafeMutablePointer<UInt8>.allocate(capacity: w*h)
        let depth = UnsafeMutablePointer<Float>.allocate(capacity: w*h)
        let confidence = UnsafeMutablePointer<UInt8>.allocate(capacity: w*h)
        defer { luma.deallocate(); depth.deallocate(); confidence.deallocate() }
        luma.initialize(repeating: 230, count: w*h)
        depth.initialize(repeating: 1, count: w*h)
        confidence.initialize(repeating: 2, count: w*h)
        let rows = ["000000", "000000", "011110", "010010", "010100", "000000"]
        for (y, row) in rows.enumerated() {
            for (x, bit) in row.enumerated() where bit == "0" {
                for v in 0..<8 { for u in 0..<8 {
                    luma[(24+8*y+v)*w+40+8*x+u] = 15
                } }
            }
        }
        func detect() -> [LiveMarker] {
            LiveMarker.detect(luma: UnsafeRawPointer(luma), imageWidth: w, imageHeight: h,
                              stride: w, width: w, height: h,
                              depth: UnsafeMutableRawPointer(depth), depthStride: w*4,
                              confidence: UnsafeMutableRawPointer(confidence), confidenceStride: w,
                              intrinsics: SIMD4<Float>(240,240,64,48), pose: matrix_identity_float4x4)
        }
        let hits = detect()
        XCTAssertEqual(hits.map { $0.id }, [1])
        XCTAssertEqual(try XCTUnwrap(hits.first?.center).z, -1)
        let keep = LiveMarker.keepMask(hits, width: w, height: h)
        XCTAssertTrue(keep[25*w+36])
        XCTAssertTrue(keep[48*w+64])
        XCTAssertFalse(keep[0])
        for i in 0..<(w*h) { confidence[i] = 0 }
        let weak = detect()
        XCTAssertEqual(weak.count, 1)
        XCTAssertNil(weak.first?.center)
    }

    func testMarkerCountsRequireSeparateConsistentFrames() {
        var history = MarkerHistory()
        let hit = LiveMarker(id: 7, corners: [], center: SIMD4<Float>(0, 0, -1, 1))
        history.record([hit, hit], width: 256, height: 192)
        XCTAssertEqual(history.visible.first?.issue, "Duplicate ID")
        XCTAssertNil(history.counts[7])
        history.record([hit], width: 256, height: 192)
        history.record([LiveMarker(id: 7, corners: [], center: nil)], width: 256, height: 192)
        XCTAssertEqual(history.visible.first?.issue, "Check depth")
        let moved = LiveMarker(id: 7, corners: [], center: SIMD4<Float>(0.2, 0, -1, 1))
        history.record([moved], width: 256, height: 192)
        XCTAssertEqual(history.visible.first?.issue, "Check position")
        XCTAssertEqual(history.counts[7], 1)
        history.record([hit], width: 256, height: 192)
        XCTAssertEqual(history.counts[7], 2)
        history.clearView()
        XCTAssertTrue(history.visible.isEmpty)
        XCTAssertEqual(history.counts[7], 2)
    }

    func testMarkerRecoversFromABadFirstPosition() {
        func hit(_ x: Float) -> LiveMarker {
            LiveMarker(id: 4, corners: [], center: SIMD4<Float>(x, 0, -1, 1))
        }
        var history = MarkerHistory()
        history.record([hit(0.5)], width: 256, height: 192)
        history.record([hit(0)], width: 256, height: 192)
        XCTAssertEqual(history.visible.first?.issue, "Check position")
        XCTAssertEqual(history.counts[4], 1)
        history.record([hit(0.01)], width: 256, height: 192)
        XCTAssertNil(history.visible.first?.issue)
        XCTAssertEqual(history.counts[4], 2)
        // Two outliers cannot replace a position with as many observations.
        history.record([hit(0.5)], width: 256, height: 192)
        history.record([hit(0.5)], width: 256, height: 192)
        XCTAssertEqual(history.visible.first?.issue, "Check position")
        XCTAssertEqual(history.counts[4], 2)
    }

    func testDepthIntrinsicsPointAtPixelCenters() {
        let k = simd_float3x3(columns: (
            SIMD3<Float>(1500, 0, 0), SIMD3<Float>(0, 1500, 0), SIMD3<Float>(960, 720, 1)))
        let lens = ScanFormat.intrinsics(k, imageWidth: 1920, imageHeight: 1440, width: 256, height: 192)
        XCTAssertLessThan(simd_distance(lens, SIMD4<Float>(200, 200, 127.5, 95.5)), 1e-3)
        // Depth column 10 covers image columns 75 to 82.5.
        XCTAssertEqual((10 - lens.z) / lens.x, (78.75 - 960) / 1500, accuracy: 1e-6)
    }

    func testAbandonedExportsAreRemovedAlone() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        for name in ["arhscan-export-AbC", "other"] {
            let folder = root.appendingPathComponent(name)
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data([1]).write(to: folder.appendingPathComponent("Room.las"))
        }
        ScanLibrary.removeExports(in: root)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path), ["other"])
    }

    func testMinimapSamplesOnlyNewCellsAndKeepsStartAndBreaks() {
        var coverage = ScanCoverage()
        let origin = SIMD4<Float>(0, 0, 0, 1)
        coverage.begin(origin)
        let point = SIMD4<Float>(0, 0, -2, 1)
        _ = coverage.sample(point, quality: 2, write: false)
        XCTAssertTrue(coverage.minimap.points.isEmpty)
        _ = coverage.sample(point, quality: 2, write: true)
        _ = coverage.sample(point, quality: 2, write: true)
        XCTAssertEqual(coverage.minimap.points, [point])

        var map = ScanMinimap()
        XCTAssertNil(map.snapshot)
        map.locate(matrix_identity_float4x4)
        for i in 0..<(ScanMinimap.pointLimit * 3) {
            map.add(SIMD4<Float>(Float(i), 0, 0, 1), index: i)
        }
        XCTAssertLessThanOrEqual(map.points.count, ScanMinimap.pointLimit)
        XCTAssertEqual(map.points.first, origin)
        XCTAssertEqual(map.points.last?.x, Float(ScanMinimap.pointLimit * 3 - 4))
        map.record(origin, newSegment: true)
        map.record(origin, newSegment: false)
        XCTAssertEqual(map.path.count, 1)
        for i in 1...ScanMinimap.pathLimit {
            map.record(SIMD4<Float>(Float(i), 0, 0, 1), newSegment: i == 3)
        }
        XCTAssertLessThanOrEqual(map.path.count, ScanMinimap.pathLimit)
        XCTAssertEqual(map.path.first, origin)
        XCTAssertEqual(map.path[2].w, 1)
        XCTAssertEqual(map.path.last?.x, Float(ScanMinimap.pathLimit))
        XCTAssertEqual(map.snapshot?["camera"]?.data.count, 32)
        XCTAssertEqual(map.snapshot?["path"]?.data.count, map.path.count * 16)
    }

    func testShortTrackingLossBreaksPathAndRelocalizationWarns() {
        var quality = ScanQuality()
        func frame(_ time: Double) {
            quality.update(time: time, pose: matrix_identity_float4x4,
                           valid: 80, pixels: 100, shared: 70)
        }
        frame(0)
        XCTAssertTrue(quality.newSegment)
        frame(0.25)
        XCTAssertFalse(quality.newSegment)
        quality.trackingLost(relocalizing: false)
        frame(0.5)
        XCTAssertTrue(quality.newSegment)
        XCTAssertNil(quality.speed)
        XCTAssertNil(quality.warning)
        quality.trackingLost(relocalizing: true)
        quality.trackingLost(relocalizing: false)
        frame(0.75)
        XCTAssertTrue(quality.newSegment)
        XCTAssertEqual(quality.warning, .drift)
        frame(1)
        XCTAssertFalse(quality.newSegment)
        XCTAssertEqual(quality.speed, 0)
    }

    func testCoverageIgnoresPreviewAndStationaryRepeats() {
        var map = ScanCoverage()
        let camera = SIMD4<Float>(0, 0, 0, 1)
        let wall = SIMD4<Float>(0, 0, -2, 1)
        XCTAssertEqual(map.sample(wall, quality: 2, write: false), .unseen)
        XCTAssertEqual(map.count, 0)
        map.begin(camera)
        XCTAssertEqual(map.sample(wall, quality: 1, write: true), .first)
        XCTAssertEqual(map.sample(wall, quality: 2, write: true), .first)
        XCTAssertEqual(map.overlapping, 0)
        map.begin(camera)
        XCTAssertEqual(map.sample(wall, quality: 2, write: false), .first)
        XCTAssertEqual(map.sample(wall, quality: 2, write: true), .repeated)
        XCTAssertEqual(map.overlapping, 1)
        map.begin(SIMD4<Float>(0, 0, -0.5, 1))
        XCTAssertEqual(map.sample(wall, quality: 2, write: true), .repeated)
        map.begin(SIMD4<Float>(0.15, 0, 0, 1)) // only 4.3 degrees
        XCTAssertEqual(map.sample(wall, quality: 2, write: true), .repeated)
        map.begin(SIMD4<Float>(0.3, 0, 0, 1))
        XCTAssertEqual(map.sample(wall, quality: 1, write: true), .multiAngle)
        XCTAssertEqual(map.sample(wall, quality: 1, write: true), .multiAngle)
        XCTAssertEqual(map.multiAngle, 1)
        XCTAssertEqual(map.count, 1)
    }

    func testCoverageNeedsBaselineAndHighConfidence() {
        var map = ScanCoverage()
        let near = SIMD4<Float>(0, 0, -0.4, 1)
        map.begin(SIMD4<Float>(0, 0, 0, 1))
        XCTAssertEqual(map.sample(near, quality: 1, write: true), .first)
        map.begin(SIMD4<Float>(0.08, 0, 0, 1))
        XCTAssertEqual(map.sample(near, quality: 2, write: true), .repeated)
        map.begin(SIMD4<Float>(0.2, 0, 0, 1))
        XCTAssertEqual(map.sample(near, quality: 1, write: true), .repeated)
        XCTAssertEqual(map.sample(near, quality: 2, write: false), .repeated)
        XCTAssertEqual(map.sample(near, quality: 2, write: true), .multiAngle)
    }

    func testQualityDebounceAndPriority() {
        var quality = ScanQuality()
        var pose = matrix_identity_float4x4
        func frame(_ t: Double, _ x: Float, valid: Int = 80, shared: Int = 10) {
            pose.columns.3.x = x
            quality.update(time: t, pose: pose, valid: valid, pixels: 100, shared: shared)
        }
        frame(0, 0)
        XCTAssertNil(quality.overlap)
        XCTAssertNil(quality.speed)
        frame(0.25, 0)
        XCTAssertNil(quality.warning)
        frame(0.5, 0)
        XCTAssertEqual(quality.overlap, 12)
        XCTAssertEqual(quality.warning, .overlap)
        frame(0.75, 0.25)
        frame(1, 0.5)
        XCTAssertEqual(quality.speed, 1)
        XCTAssertEqual(quality.warning, .motion)
        frame(1.25, 0.75, valid: 0, shared: 0)
        frame(1.5, 1, valid: 0, shared: 0)
        XCTAssertNil(quality.overlap)
        XCTAssertEqual(quality.warning, .depth)
        frame(1.75, 1, shared: 60)
        frame(2, 1, shared: 10) // a different one-frame issue must not pin the depth warning
        XCTAssertNil(quality.warning)
    }

    func testQualityRotationGapsAndPoseJumps() {
        var quality = ScanQuality()
        for i in 0...2 {
            let rotation = simd_quatf(angle: Float(i) * .pi / 8, axis: SIMD3<Float>(0, 1, 0))
            quality.update(time: Double(i) / 4, pose: simd_float4x4(rotation),
                           valid: 100, pixels: 100, shared: 90)
        }
        XCTAssertEqual(quality.warning, .motion)
        var pose = matrix_identity_float4x4
        for i in 0...18 {
            quality.update(time: 2 + Double(i) / 4, pose: pose, valid: 80, pixels: 100, shared: 70)
            if i == 0 {
                XCTAssertEqual(quality.warning, .drift)
                XCTAssertNil(quality.speed)
            }
        }
        XCTAssertNil(quality.warning)
        pose.columns.3.x = 1
        quality.update(time: 6.75, pose: pose, valid: 80, pixels: 100, shared: 70)
        XCTAssertEqual(quality.warning, .drift)
    }

    func testExportOnlySharesMatchingTemporaryPointClouds() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory
        let folder = root.appendingPathComponent("arhscan-export-" + UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let source = root.appendingPathComponent("My room.arhscan")
        for name in ["My room.e57", "My room.las", "My room.txt", "Other.las"] {
            let file = folder.appendingPathComponent(name)
            try Data([1]).write(to: file)
            let result = try ScanLibrary.exportFile(file.path, for: source, in: root)
            XCTAssertEqual(result != nil, name == "My room.e57" || name == "My room.las")
            XCTAssertNil(try ScanLibrary.exportFile(file.path, for: source, in: folder))
        }
    }

    func testLibraryDeletesOnlyTheListedRecording() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let scan = folder.appendingPathComponent("Room.arhscan")
        let other = folder.appendingPathComponent("Other.arhscan")
        let link = folder.appendingPathComponent("Link.arhscan")
        let data = Data(repeating: 1, count: 150)
        try data.write(to: scan)
        try data.write(to: other)
        try files.createSymbolicLink(at: link, withDestinationURL: other)
        let rows = try ScanLibrary.list(in: folder)
        XCTAssertEqual(rows.count, 2)
        var entry = try XCTUnwrap(rows.first { ($0["name"] as? String) == "Room.arhscan" })
        XCTAssertEqual(try ScanLibrary.recording(entry, in: folder), scan)
        for invalid in ["../Room.arhscan", "Link.arhscan", "Other.txt"] {
            entry["name"] = invalid
            XCTAssertNil(try ScanLibrary.recording(entry, in: folder))
            XCTAssertFalse(try ScanLibrary.delete(entry, in: folder))
        }
        entry["name"] = "Room.arhscan"
        try Data(repeating: 2, count: 160).write(to: scan)
        XCTAssertNil(try ScanLibrary.recording(entry, in: folder))
        XCTAssertFalse(try ScanLibrary.delete(entry, in: folder))
        let updated = try ScanLibrary.list(in: folder)
        let current = try XCTUnwrap(updated.first { ($0["name"] as? String) == "Room.arhscan" })
        XCTAssertTrue(try ScanLibrary.delete(current, in: folder))
        XCTAssertFalse(files.fileExists(atPath: scan.path))
        XCTAssertFalse(try ScanLibrary.delete(current, in: folder))
        XCTAssertEqual(try Data(contentsOf: other), data)
    }

    func testLibraryListsRecordingsWithoutCamera() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let old = folder.appendingPathComponent("Earlier.arhscan")
        try Data(repeating: 1, count: 124).write(to: old)
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1600000000)], ofItemAtPath: old.path)
        try Data(repeating: 2, count: 206).write(to: folder.appendingPathComponent("Recent.arhscan"))
        try ScanFormat.magic.write(to: folder.appendingPathComponent("Empty.arhscan"))
        try Data(repeating: 3, count: 190).write(to: folder.appendingPathComponent("Other.txt"))
        let rows = try ScanLibrary.list(in: folder)
        XCTAssertEqual(rows.compactMap { $0["name"] as? String }, ["Recent.arhscan", "Earlier.arhscan"])
        XCTAssertEqual(rows.first?["bytes"] as? Int, 206)
    }

    func testFrameHeaderMatchesDesktop() {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4<Float>(1,2,3,1)
        let header = ScanFormat.header(3, 1, 1, SIMD4<Float>(2,2,1,0), pose)
        XCTAssertEqual(ScanFormat.magic, Data("ARHSCAN2".utf8))
        XCTAssertEqual(header.count, 96)
        // Python struct.pack("<IId4f16f", 3, 1, 1, 2, 2, 1, 0, *pose.T.flat)
        let expected = "0300000001000000000000000000f03f00000040000000400000803f00000000"
            + "0000803f000000000000000000000000000000000000803f0000000000000000"
            + "00000000000000000000803f000000000000803f00000040000040400000803f"
        XCTAssertEqual(header.map { String(format: "%02x", $0) }.joined(), expected)
    }

    func testCompactRepeatsAndConfidenceUpgrades() {
        var filter = RepeatFilter()
        let p = SIMD4<Float>(1.002, 2, 3, 1)
        filter.begin(0)
        XCTAssertTrue(filter.keep(p, 1, 1, 1))
        XCTAssertFalse(filter.keep(p, 1, 2, 1))
        filter.begin(1)
        XCTAssertTrue(filter.keep(p, 1, 1, 1))
        filter.begin(2)
        XCTAssertFalse(filter.keep(p, 1, 1, 1))
        XCTAssertTrue(filter.keep(p, 2, 1, 1))
        XCTAssertFalse(filter.keep(p, 2, 2, 1))
        XCTAssertTrue(filter.keep(p, 2, 4, 4))
        filter.begin(48)
        XCTAssertTrue(filter.keep(p, 2, 1, 1))
        filter.begin(49)
        XCTAssertTrue(filter.keep(p, 2, 1, 1, behindGlass: true))
        filter.begin(50)
        XCTAssertTrue(filter.keep(p, 2, 1, 1, behindGlass: true))
        filter.begin(51)
        XCTAssertTrue(filter.keep(p, 2, 1, 1))
    }

    func testIndependentCompressedBlock() {
        XCTAssertEqual(ScanFormat.adler32(Data("Wikipedia".utf8)), 0x11e60398)
        let pixels = Data(repeating: 42, count: 4096)
        let block = ScanFormat.block(pixels)
        XCTAssertLessThan(block.count, pixels.count)
        func number(_ offset: Int) -> UInt32 {
            var n: UInt32 = 0
            for i in 0..<4 { n |= UInt32(block[offset+i]) << (8*i) }
            return n
        }
        XCTAssertEqual(Int(number(0)),block.count-8)
        XCTAssertEqual(number(4),ScanFormat.adler32(pixels))
        var restored = Data(count: pixels.count)
        let size = restored.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            block.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dst.baseAddress!.assumingMemoryBound(to: UInt8.self), dst.count,
                    src.baseAddress!.advanced(by: 8).assumingMemoryBound(to: UInt8.self),
                    src.count - 8, nil, COMPRESSION_ZLIB)
            }
        }
        XCTAssertEqual(size,pixels.count)
        XCTAssertEqual(restored,pixels)
    }
}
