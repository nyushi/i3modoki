import XCTest
@testable import Core

final class CoreTests: XCTestCase {
    let area = Rect(-3, 4, 9, 5)
    func testExternalWindowGeometry() {
        XCTAssertEqual(validatedWindowRect(-10.5, 20.4, 1024.8, 768.9), Rect(-10,20,1024,768))
        for invalid in [Double.nan, .infinity, -.infinity, Double(Int.max), 1_000_001] {
            XCTAssertFalse(validWindowCoordinate(invalid))
            XCTAssertNil(validatedWindowRect(invalid,0,10,10))
            XCTAssertNil(validatedWindowRect(0,invalid,10,10))
            XCTAssertNil(validatedWindowRect(0,0,invalid,10))
            XCTAssertNil(validatedWindowRect(0,0,10,invalid))
        }
        XCTAssertNil(validatedWindowRect(0,0,0,10))
        XCTAssertNil(validatedWindowRect(0,0,10,-1))
        XCTAssertNil(validatedWindowRect(0,0,0.5,10))
    }
    func testEmptyAndSingle() {
        XCTAssertEqual(area.tiles(0), [])
        XCTAssertEqual(area.tiles(-1), [])
        XCTAssertEqual(area.tiles(1), [area])
    }
    func testRemainder() {
        XCTAssertEqual(area.tiles(4), [Rect(-3,4,5,5), Rect(2,4,4,2),
                                      Rect(2,6,4,2), Rect(2,8,4,1)])
    }
    func testTiny() {
        XCTAssertEqual(Rect(0,0,1,1).tiles(3), [Rect(0,0,1,1), Rect(1,0,0,1), Rect(1,1,0,0)])
        XCTAssertEqual(Rect(0,0,0,0).tiles(2).count, 2)
    }
    func testBounds() {
        var w = Spaces<Int>()
        w.select(-1)
        XCTAssertEqual(w.current, 1)
        w.select(9)
        w.select(10)
        XCTAssertEqual(w.current, 9)
    }
    func testMoveAndRediscover() {
        var w = Spaces<Int>()
        w.register(4)
        w.register(5)
        w.move(4, to: 9)
        w.register(4)
        XCTAssertEqual(w.current, 1)
        XCTAssertEqual(w.owner[4], 9)
        XCTAssertEqual(w.owner[5], 1)
        w.select(2)
        w.register(6)
        XCTAssertEqual(w.owner[6], 2)
    }
    func testInvalidMove() {
        var w = Spaces<Int>()
        w.register(1)
        w.move(nil, to: 3)
        w.move(2, to: 3)
        w.move(1, to: -1)
        XCTAssertEqual(w.owner, [1:1])
    }
}
