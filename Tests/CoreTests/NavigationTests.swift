import XCTest
@testable import Core

final class NavigationTests: XCTestCase {
    let origin = Rect(0, 0, 100, 100)
    func testDirections() {
        let cells = [Rect(-100,0,100,100), Rect(0,100,100,100),
                     Rect(0,-100,100,100), Rect(100,0,100,100)]
        for (i, d) in [Direction.left, .down, .up, .right].enumerated() {
            XCTAssertEqual(origin.nearest(d, in: cells), i)
        }
    }
    func testDistanceAndTie() {
        let cells = [Rect(60,300,10,10), Rect(95,35,10,10), Rect(95,55,10,10)]
        XCTAssertEqual(origin.nearest(.right, in: cells), 1)
    }
    func testStackNavigation() {
        let tiles = Rect(0,0,900,900).tiles(4)
        XCTAssertEqual(tiles[0].nearest(.right, in: tiles), 2)
        XCTAssertNil(tiles[0].nearest(.down, in: tiles))
        XCTAssertNil(tiles[1].nearest(.up, in: tiles))
        XCTAssertNil(origin.nearest(.left, in: []))
    }
    func testSwapPreservesOtherSlots() {
        var ids = [4,7,3,1]
        XCTAssertTrue(exchange(&ids, 4, 3))
        XCTAssertEqual(ids, [3,7,4,1])
        XCTAssertFalse(exchange(&ids, 1, 9))
        XCTAssertFalse(exchange(&ids, 1, 1))
        XCTAssertEqual(ids, [3,7,4,1])
    }
}

extension NavigationTests {
    func testMouseDropUsesReleasePointAndOriginalTiles() {
        let source = Rect(0,861,854,803)
        let moved = Rect(865,939,854,803)
        let tiles = [Rect(854,57,853,804), Rect(854,861,853,803), Rect(1707,57,740,1607)]
        XCTAssertEqual(source.dropIndex(after:moved,x:910,y:950,tiles:tiles),1)
        XCTAssertEqual(source.dropIndex(after:moved,x:1707,y:950,tiles:tiles),2)
        XCTAssertNil(source.dropIndex(after:moved,x:2500,y:950,tiles:tiles))
        XCTAssertNil(source.dropIndex(after:moved,x:850,y:900,tiles:tiles))
        XCTAssertNil(source.dropIndex(after:source,x:910,y:950,tiles:tiles))
        XCTAssertNil(source.dropIndex(after:Rect(0,861,910,803),x:910,y:950,tiles:tiles))
    }

    func testMouseDropOnLeftDisplay() {
        let original = Rect(0,57,900,800)
        XCTAssertEqual(original.dropIndex(after:Rect(-720,57,900,800),x:-1,y:80,
            tiles:[Rect(-900,57,900,800)]),0)
    }
}

extension NavigationTests {
    func testHoverUsesOriginalTilesUntilRelease() {
        let tiles = Rect(0,57,2560,1607).tiles(3)
        let layout = HoverTiles(origin:tiles[0],tiles:Array(tiles.dropFirst()))
        XCTAssertEqual(layout.candidate(x:1280,y:57),0)
        XCTAssertEqual(layout.candidate(x:1290,y:860),0)
        XCTAssertEqual(layout.candidate(x:1290,y:861),1)
        XCTAssertNil(layout.candidate(x:1279,y:861))
        XCTAssertNil(layout.candidate(x:2560,y:861))
        XCTAssertEqual(layout.candidate(x:1280,y:57),0)
    }
}

extension NavigationTests {
    func testEntryWithoutFocus() {
        let tiles = [Rect(-900,40,450,900),Rect(-450,40,450,450),Rect(-450,490,450,450)]
        XCTAssertEqual(Direction.left.entryIndex(in:tiles),0)
        XCTAssertEqual(Direction.right.entryIndex(in:tiles),1)
        XCTAssertEqual(Direction.up.entryIndex(in:tiles),0)
        XCTAssertEqual(Direction.down.entryIndex(in:tiles),0)
        XCTAssertEqual(Direction.down.entryIndex(in:Array(tiles.dropFirst())),1)
        XCTAssertNil(Direction.left.entryIndex(in:[]))
        XCTAssertEqual(Direction.up.entryIndex(in:[origin]),0)
    }
}
