import XCTest
import Core

final class LabTests: XCTestCase {
    func testOnlyBoundedOperations() throws {
        XCTAssertEqual(try LabRequest.parse("swap",100).count,100)
        for (op,n) in [("shell",1),("swap",-1),("switch",101),("swap",0)] {
            XCTAssertThrowsError(try LabRequest.parse(op,n))
        }
    }
    func testCoverageAccountsForOverlapAndClipping() {
        let area = Rect(0,0,100,100)
        let m = Coverage(area,[Rect(-10,0,70,100),Rect(50,0,40,100)])
        XCTAssertEqual(m.gap,1000)
        XCTAssertEqual(m.overlap,1000)
        XCTAssertEqual(m.outside,1000)
        XCTAssertEqual(Coverage(area,area.tiles(3)).gap,0)
    }
    func testDetectIntermediateFrames() {
        let a = Rect(0,0,100,100), b = Rect(100,0,100,100)
        XCTAssertFalse(isIntermediate([a,b],[b,a],[b,a]))
        XCTAssertTrue(isIntermediate([a,b],[b,a],[Rect(30,0,100,100),a]))
    }
}
