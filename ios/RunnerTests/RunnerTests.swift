import XCTest
import simd
import Compression
@testable import Runner

final class RunnerTests: XCTestCase {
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
