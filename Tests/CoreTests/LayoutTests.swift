import XCTest
import Core

final class LayoutTests: XCTestCase {
    let wide = Rect(0,0,1920,1080)
    let tall = Rect(-1080,-500,1080,1920)
    func testScreen() {
        XCTAssertEqual(Rect(-300,0,400,300).screen(in: [wide,tall]), 1)
        XCTAssertNil(Rect(3000,0,400,300).screen(in: [wide,tall]))
    }
    func testOddGridPreservesEveryPixel() throws {
        let area = Rect(-1003, 29, 1003, 703)
        let limits = Array(repeating: Limit(width: 100, height: 90), count: 4)
        let cells = try XCTUnwrap(area.layout(limits))
        XCTAssertEqual(cells, [Rect(-1003, 29, 502, 352), Rect(-1003, 381, 502, 351),
                               Rect(-501, 29, 501, 352), Rect(-501, 381, 501, 351)])
    }
    func testAdaptive() {
        XCTAssertEqual(wide.layout([Limit(),Limit(),Limit()]), wide.tiles(3))
        XCTAssertEqual(tall.layout([Limit(),Limit()])?.first?.width, 1080)
        XCTAssertNil(wide.layout([Limit(width: 2000)]))
        let sizes = [Limit(height: 700), Limit(), Limit(), Limit()]
        XCTAssertGreaterThanOrEqual(wide.layout(sizes)?.first?.height ?? 0, 700)
    }
    func testCoverage() throws {
        for area in [wide,tall] {
            for n in 1...11 {
                let cells = try XCTUnwrap(area.layout(Array(repeating: Limit(width: 200,height: 150), count:n)))
                XCTAssertEqual(cells.count,n)
                XCTAssertEqual(cells.reduce(0){ $0 + $1.width * $1.height }, area.width * area.height)
                for (i,c) in cells.enumerated() {
                    XCTAssertEqual(c.screen(in: [area]), 0)
                    XCTAssertNil(c.screen(in: Array(cells.prefix(i))))
                }
            }
        }
    }
}

extension LayoutTests {
    func testTrialGeometry() throws {
        let area = Rect(0,57,2560,1607)
        let limits = [Limit(),Limit(),Limit(),Limit(),Limit(height:512),Limit(height:527),
                      Limit(height:610),Limit(width:740,height:470),Limit(height:384)]
        let cells = try XCTUnwrap(area.layout(limits))
        XCTAssertEqual(Set(cells.map(\.x)).count, 3)
        XCTAssertTrue(cells[0].containsFrame(Rect(0,57,850,520)))
        XCTAssertFalse(cells[0].containsFrame(Rect(0,432,1280,161)))
        XCTAssertFalse(cells[0].containsFrame(Rect(-10,57,850,520)))
        for (cell,limit) in zip(cells,limits) {
            XCTAssertGreaterThanOrEqual(cell.height,limit.height)
        }
    }
}

extension LayoutTests {
    func testPackUnchangedTrialWindows() throws {
        let area = Rect(0,57,2560,1607)
        let windows = [(1280,161),(1280,161),(1280,252),(300,221),(1280,512),
                       (1280,527),(1280,610),(740,470),(1280,384)].map { Rect(0,0,$0.0,$0.1) }
        let slots = try XCTUnwrap(area.pack(windows))
        XCTAssertEqual(slots.count, windows.count)
        for (i,r) in slots.enumerated() {
            XCTAssertTrue(area.containsFrame(r))
            XCTAssertEqual(r.width, windows[i].width)
            XCTAssertEqual(r.height, windows[i].height)
            XCTAssertNil(r.screen(in:Array(slots.prefix(i))))
        }
        XCTAssertNil(area.pack([area,area]))
    }
}

extension LayoutTests {
    func testFiveWindowTrial() throws {
        let area = Rect(0,57,2560,1607)
        let cells = try XCTUnwrap(area.assignedTiles([Limit(),Limit(),Limit(height:600),Limit(height:512),Limit()]))
        XCTAssertGreaterThanOrEqual(cells[2].height,600)
        XCTAssertTrue(cells.allSatisfy { $0.height >= 600 && area.containsFrame($0) })
        XCTAssertEqual(cells.map { $0.width*$0.height }.reduce(0,+),2560*1607)
        for (i,a) in cells.enumerated() {
            XCTAssertNil(a.screen(in:Array(cells.dropFirst(i+1))))
        }
    }

    func testCappedWidthSwap() {
        let old = Rect(1280,861,1280,803), actual = Rect(1280,861,740,803)
        let new = Rect(0,561,1280,503)
        XCTAssertEqual(new.swapTarget(previous:old,actual:actual), Rect(0,561,740,503))
        XCTAssertEqual(old.swapTarget(previous:new,actual:new),old)
    }
}

extension LayoutTests {
    func testSystemSettingsSwapAcrossUnevenColumns() {
        let left = Rect(0,57,854,804)
        let middle = Rect(854,57,853,804)
        let settings = Rect(854,57,740,804)
        let moved = left.swapTarget(previous:middle,actual:settings)
        XCTAssertEqual(moved, Rect(0,57,740,804))
        XCTAssertEqual(middle.swapTarget(previous:left,actual:moved),settings)
        XCTAssertEqual(middle.swapTarget(previous:left,actual:left),middle)
        let narrow = Rect(0,57,680,804)
        XCTAssertEqual(narrow.swapTarget(previous:middle,actual:settings),narrow)
    }
}

extension LayoutTests {
    func testFloatingUsesVisibleScreen() {
        XCTAssertEqual(Rect(0,57,2560,1607).centeredFloat(),Rect(128,137,2304,1446))
        XCTAssertEqual(Rect(-1080,-200,1080,1920).centeredFloat(),Rect(-1026,-104,972,1728))
    }

    func testFloatingWithWidthCap() {
        let area = Rect(0,57,2560,1607)
        XCTAssertEqual(area.centeredFloat(actual:Rect(128,137,740,1446)),Rect(910,137,740,1446))
    }
}

extension LayoutTests {
    func testPairPreservesAxisWithUnequalMinimums() {
        XCTAssertEqual(wide.assignedTiles([Limit(width:1100),Limit()]),
                       [Rect(0,0,1100,1080),Rect(1100,0,820,1080)])
        XCTAssertEqual(tall.assignedTiles([Limit(),Limit(height:1100)]),
                       [Rect(-1080,-500,1080,820),Rect(-1080,320,1080,1100)])
        XCTAssertEqual(wide.assignedTiles([Limit(width:1500),Limit()])?.first?.width,1920)
        XCTAssertNil(wide.assignedTiles([Limit(width:2000),Limit()]))
    }
}
