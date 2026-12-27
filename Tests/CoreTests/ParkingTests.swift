import XCTest
import Core

final class ParkingTests: XCTestCase {
    let main = Rect(0,0,2560,1664)
    func testBuiltInScreen() throws {
        let corner = try XCTUnwrap(ParkingCorner([main]))
        XCTAssertEqual(corner.x,2559)
        XCTAssertEqual(corner.y,1663)
        XCTAssertTrue(corner.contains(x:2520,y:1663))
        XCTAssertFalse(corner.contains(x:2520,y:57))
    }
    func testClearSpaceBelow() throws {
        let lower = Rect(-800,1664,1080,1920)
        let right = Rect(280,1664,1200,1920)
        let corner = try XCTUnwrap(ParkingCorner([right,main,lower]))
        XCTAssertEqual(corner.x,1479)
        XCTAssertEqual(corner.y,3583)
        XCTAssertEqual(ParkingCorner([lower,main])?.x,279)
        XCTAssertNil(ParkingCorner([]))
    }
}
