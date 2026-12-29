import XCTest
import Core

final class DropTests: XCTestCase {
    let area = Rect(-1200,40,1200,800)
    let limit = Limit(width:100,height:80)

    func testZonesAndCorners() {
        XCTAssertEqual(area.dropZone(x:-600,y:440),.center)
        XCTAssertEqual(area.dropZone(x:-900,y:240),.center)
        XCTAssertEqual(area.dropZone(x:-901,y:240),.edge(.left))
        XCTAssertEqual(area.dropZone(x:-600,y:239),.edge(.up))
        XCTAssertEqual(area.dropZone(x:-600,y:640),.edge(.down))
        XCTAssertEqual(area.dropZone(x:-300,y:440),.edge(.right))
        XCTAssertEqual(area.dropZone(x:-1199,y:100),.edge(.left))
        XCTAssertEqual(area.dropZone(x:-1100,y:41),.edge(.up))
        XCTAssertNil(area.dropZone(x:0,y:300))
        XCTAssertNil(area.dropZone(x:-600,y:840))
    }

    func testDropAboveRightTileLeavesBottomRightAlone() throws {
        let cells = [Rect(-1200,40,600,400),Rect(-1200,440,600,400),
                     Rect(-600,40,600,400),Rect(-600,440,600,400)]
        let tree = try XCTUnwrap(SplitTree.read(cells,in:area))
        let result = try XCTUnwrap(tree.inserting(0,beside:2,toward:.up)?.frames(in:area,limits:Array(repeating:limit,count:4)))
        XCTAssertEqual(result,[Rect(-600,40,600,200),Rect(-1200,40,600,800),
                               Rect(-600,240,600,200),cells[3]])
        XCTAssertNil(tree.inserting(0,beside:0,toward:.up))
        XCTAssertNil(tree.inserting(0,beside:7,toward:.up))
    }

    func testAllDirectionsPreserveCoverage() throws {
        for n in 2...8 {
            let limits = Array(repeating:Limit(width:10,height:10),count:n)
            let cells = try XCTUnwrap(area.assignedTiles(limits))
            let tree = try XCTUnwrap(SplitTree.read(cells,in:area))
            for i in cells.indices {
                for j in cells.indices where i != j {
                    for d in [Direction.left,.right,.up,.down] {
                        let f = try XCTUnwrap(tree.inserting(i,beside:j,toward:d)?.frames(in:area,limits:limits))
                        XCTAssertEqual(f.reduce(0){ $0 + $1.width*$1.height },area.width*area.height)
                        for (k,r) in f.enumerated() {
                            XCTAssertTrue(area.containsFrame(r))
                            XCTAssertNil(r.screen(in:Array(f.prefix(k))))
                        }
                        switch d {
                        case .left: XCTAssertEqual(f[i].x+f[i].width,f[j].x)
                        case .right: XCTAssertEqual(f[j].x+f[j].width,f[i].x)
                        case .up: XCTAssertEqual(f[i].y+f[i].height,f[j].y)
                        case .down: XCTAssertEqual(f[j].y+f[j].height,f[i].y)
                        }
                    }
                }
            }
        }
    }

    func testTwoTilesAndImpossibleSplit() throws {
        let tree = try XCTUnwrap(SplitTree.read(area.tiles(2),in:area))
        let changed = try XCTUnwrap(tree.inserting(0,beside:1,toward:.down))
        XCTAssertEqual(changed.frames(in:area,limits:[limit,limit]),
                       [Rect(-1200,440,1200,400),Rect(-1200,40,1200,400)])
        XCTAssertNil(changed.frames(in:area,limits:[Limit(height:500),Limit(height:500)]))
    }
}

extension DropTests {
    func testEightTileRightDropWithClampedBrowserWidth() throws {
        // Reproduce the 2560 x 1607 desktop and tile indices from the trace.
        let screen = Rect(0,57,2560,1607)
        let cells = [Rect(0,57,854,536),Rect(0,593,854,536),Rect(0,1129,854,535),
                     Rect(854,57,853,536),Rect(854,593,853,536),Rect(854,1129,853,535),
                     Rect(1707,57,853,804),Rect(1707,861,853,803)]
        let tree = try XCTUnwrap(SplitTree.read(cells,in:screen)?.inserting(1,beside:4,toward:.right))
        var limits = Array(repeating:Limit(width:160,height:100),count:8)
        let first = try XCTUnwrap(tree.proposed(in:screen,limits:limits))
        XCTAssertEqual(first[4].width,480)
        var actual = first
        actual[4] = Rect(first[4].x,first[4].y,560,first[4].height)
        let next = try XCTUnwrap(tree.refit(in:screen,targets:first,actual:actual,limits:&limits))
        XCTAssertEqual(next[4].width,560)
        XCTAssertEqual(next[4].x+next[4].width,next[1].x)
        XCTAssertEqual(next[1].x+next[1].width,next[6].x)
        XCTAssertEqual(next.reduce(0){ $0+$1.width*$1.height },screen.width*screen.height)
        for (i,r) in next.enumerated() {
            XCTAssertTrue(screen.containsFrame(r))
            XCTAssertNil(r.screen(in:Array(next.prefix(i))))
        }
    }

    func testUpperDropUsesActualMinimumHeight() throws {
        let tree = try XCTUnwrap(SplitTree.read(area.tiles(2),in:area)?.inserting(0,beside:1,toward:.up))
        var limits = [limit,limit]
        let first = try XCTUnwrap(tree.proposed(in:area,limits:limits))
        var actual = first
        actual[0] = Rect(-1200,40,1200,530)
        let next = try XCTUnwrap(tree.refit(in:area,targets:first,actual:actual,limits:&limits))
        XCTAssertEqual(next,[Rect(-1200,40,1200,530),Rect(-1200,570,1200,270)])
        actual[1] = Rect(-1200,570,1200,320)
        XCTAssertNil(tree.refit(in:area,targets:next,actual:actual,limits:&limits))
    }
}
