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

extension ParkingTests {
    func testConcealRetryAndFallback() {
        func decision(_ owner: Int?, global: Bool = false, hidden: Bool = false,
                      owned: Bool = true, allAway: Bool = true, first: Bool = true) -> ConcealRepair {
            concealRepair(owner:owner,shown:[0,9],global:global,hidden:hidden,
                          ownedApp:owned,allOffscreen:allAway,firstCheck:first)
        }
        XCTAssertEqual(decision(1),.hideApp)
        XCTAssertEqual(decision(1,first:false),.parkWindow)
        XCTAssertEqual(decision(1,owned:false),.parkWindow)
        XCTAssertEqual(decision(1,allAway:false),.parkWindow)
        XCTAssertEqual(decision(1,hidden:true),.none)
        XCTAssertEqual(decision(1,global:true),.none)
        XCTAssertEqual(decision(0),.none)
        XCTAssertEqual(decision(9),.none)
        XCTAssertEqual(decision(nil),.none)
    }
}
