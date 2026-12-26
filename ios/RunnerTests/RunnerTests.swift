import XCTest
import simd
import Compression
@testable import Runner

final class RunnerTests: XCTestCase {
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
        for invalid in ["../Room.arhscan", "Link.arhscan", "Other.txt"] {
            entry["name"] = invalid
            XCTAssertFalse(try ScanLibrary.delete(entry, in: folder))
        }
        entry["name"] = "Room.arhscan"
        try Data(repeating: 2, count: 160).write(to: scan)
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
