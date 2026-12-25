import XCTest
import simd
@testable import Runner

final class RunnerTests: XCTestCase {
    func testFrameHeaderMatchesDesktop() {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4<Float>(1,2,3,1)
        let header = ScanFormat.header(3, 1, 1, SIMD4<Float>(2,2,1,0), pose)
        XCTAssertEqual(ScanFormat.magic, Data("ARHSCAN1".utf8))
        XCTAssertEqual(header.count, 96)
        // Python struct.pack("<IId4f16f", 3, 1, 1, 2, 2, 1, 0, *pose.T.flat)
        let expected = "0300000001000000000000000000f03f00000040000000400000803f00000000"
            + "0000803f000000000000000000000000000000000000803f0000000000000000"
            + "00000000000000000000803f000000000000803f00000040000040400000803f"
        XCTAssertEqual(header.map { String(format: "%02x", $0) }.joined(), expected)
    }
}
