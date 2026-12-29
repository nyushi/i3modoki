import XCTest
import Core

final class SplitTreeTests: XCTestCase {
    let area = Rect(-1200,40,1200,800)
    let small = Limit(width:100,height:80)
    func testTwoWindowsAllDirections() throws {
        let tiles = area.tiles(2)
        let tree = try XCTUnwrap(SplitTree.read(tiles,in:area))
        XCTAssertEqual(area.edgeMove(0,toward:.left,cells:tiles),.stay)
        XCTAssertEqual(area.edgeMove(0,toward:.right,cells:tiles),.swap(1))
        XCTAssertEqual(area.edgeMove(0,toward:.up,cells:tiles),.split)
        XCTAssertEqual(area.edgeMove(0,toward:.down,cells:tiles),.split)
        let top = Rect(-1200,40,1200,400), bottom = Rect(-1200,440,1200,400)
        let up = try XCTUnwrap(tree.movingToEdge(0,.up))
        XCTAssertEqual(up.frames(in:area,limits:[small,small]),[top,bottom])
        XCTAssertEqual(tree.movingToEdge(0,.down)?.frames(in:area,limits:[small,small]),[bottom,top])
        XCTAssertEqual(area.edgeMove(0,toward:.up,cells:[top,bottom]),.stay)
        XCTAssertEqual(area.edgeMove(0,toward:.down,cells:[top,bottom]),.swap(1))
        XCTAssertEqual(up.movingToEdge(0,.left)?.frames(in:area,limits:[small,small]),tiles)
        XCTAssertEqual(up.movingToEdge(0,.right)?.frames(in:area,limits:[small,small]),Array(tiles.reversed()))
    }

    func testUpperRightBecomesTopRow() throws {
        let tiles = area.tiles(3)
        XCTAssertEqual(area.edgeMove(1,toward:.up,cells:tiles),.split)
        XCTAssertEqual(area.edgeMove(1,toward:.left,cells:tiles),.swap(0))
        XCTAssertEqual(area.edgeMove(1,toward:.down,cells:tiles),.swap(2))
        let tree = try XCTUnwrap(SplitTree.read(tiles,in:area)?.movingToEdge(1,.up))
        XCTAssertEqual(tree.frames(in:area,limits:[small,small,small]),
            [Rect(-1200,440,600,400),Rect(-1200,40,1200,400),Rect(-600,440,600,400)])
    }

    func testManualRatioAndMinimums() throws {
        let tiles = resizedTiles(area.tiles(3),source:0,before:area.tiles(3)[0],
                                 after:Rect(-1200,40,700,800),minimums:[small,small,small])
        let tree = try XCTUnwrap(SplitTree.read(tiles,in:area)?.movingToEdge(1,.up))
        let frames = try XCTUnwrap(tree.frames(in:area,limits:[small,Limit(height:500),small]))
        XCTAssertEqual(frames[0],Rect(-1200,540,700,300))
        XCTAssertEqual(frames[2],Rect(-500,540,500,300))
        XCTAssertNil(tree.frames(in:area,limits:[Limit(height:450),Limit(height:450),small]))
    }

    func testWorkspaceAndSwap() throws {
        var state = VerifiedLayouts<Int>(), manual = VerifiedLayouts<Int>()
        let tree = try XCTUnwrap(SplitTree.read(area.tiles(2),in:area)?.movingToEdge(1,.up))
        let frames = try XCTUnwrap(tree.frames(in:area,limits:[small,small]))
        state.record(0,[area],[1,2],frames)
        manual.copyGeometry(0,from:state,frames:frames,tree:tree)
        manual.swapped(0,1,frames[1],2,frames[0])
        let other = Rect(0,0,800,1200)
        XCTAssertEqual(manual.projected(0,area:other,ids:[2,1],limits:[small,small]),
                       [Rect(0,600,800,600),Rect(0,0,800,600)])
        XCTAssertNil(manual.projected(9,area:other,ids:[2,1],limits:[small,small]))
        XCTAssertNil(manual.projected(0,area:other,ids:[1,3],limits:[small,small]))
    }

    func testAutomaticGridsRemainComplete() throws {
        for screen in [Rect(0,57,2561,1607),Rect(-1081,-200,1081,1921)] {
            for n in 2...10 {
                let limits = Array(repeating:small,count:n)
                let cells = try XCTUnwrap(screen.assignedTiles(limits))
                let tree = try XCTUnwrap(SplitTree.read(cells,in:screen))
                XCTAssertEqual(tree.frames(in:screen,limits:limits),cells)
                for i in cells.indices {
                    for d in [Direction.left,.right,.up,.down] where screen.edgeMove(i,toward:d,cells:cells) == .split {
                        let changed = try XCTUnwrap(tree.movingToEdge(i,d)?.frames(in:screen,limits:limits))
                        XCTAssertEqual(screen.edgeMove(i,toward:d,cells:changed),.stay)
                        XCTAssertEqual(changed.reduce(0){ $0+$1.width*$1.height },screen.width*screen.height)
                        for (j,f) in changed.enumerated() {
                            XCTAssertTrue(screen.containsFrame(f))
                            XCTAssertNil(f.screen(in:Array(changed.prefix(j))))
                        }
                    }
                }
            }
        }
    }

    func testInvalidAndSingle() {
        XCTAssertNil(SplitTree.read([area,area],in:area))
        XCTAssertNil(SplitTree.read([area.tiles(2)[0]],in:area))
        XCTAssertNil(SplitTree.read([area],in:area)?.movingToEdge(0,.left))
        XCTAssertEqual(area.edgeMove(0,toward:.up,cells:[area]),.stay)
    }
}

extension SplitTreeTests {
    func testToggleLeftEdgeRestoresCustomWidthsInVisualOrder() throws {
        let ids = [30,10,20]
        let cells = [Rect(-300,40,300,800),Rect(-1200,40,350,800),Rect(-850,40,550,800)]
        let limits = Array(repeating:small,count:3)
        var layouts = VerifiedLayouts<Int>()
        let (tree,next) = try XCTUnwrap(layouts.edgeToggle(0,ids:ids,area:area,cells:cells,
                                                         index:1,direction:.left,limits:limits))
        XCTAssertEqual(next,[Rect(-600,440,600,400),Rect(-1200,40,600,800),Rect(-600,40,600,400)])
        var verified = VerifiedLayouts<Int>()
        verified.record(0,[area],ids,next)
        layouts.copyGeometry(0,from:verified,frames:next,tree:tree)
        layouts.rememberEdge(0,index:1,direction:.left,frames:cells)
        XCTAssertEqual(layouts.edgeToggle(0,ids:ids,area:area,cells:next,index:1,direction:.left,limits:limits)?.1,cells)
        XCTAssertNotEqual(layouts.edgeToggle(1,ids:ids,area:area,cells:next,index:1,direction:.left,limits:limits)?.1,cells)
        layouts.swapped(0,30,next[2],20,next[0])
        XCTAssertNotEqual(layouts.edgeToggle(0,ids:[20,10,30],area:area,cells:next,index:1,direction:.left,limits:limits)?.1,cells)
    }

    func testRightEdgeAndBothVerticalEdges() throws {
        let limits = Array(repeating:small,count:3)
        let columns = (0..<3).map { Rect(-1200+$0*400,40,400,800) }
        let right = try XCTUnwrap(SplitTree.toggledEdge(2,toward:.right,cells:columns,area:area))
        XCTAssertEqual(right.frames(in:area,limits:limits),
                       [Rect(-1200,40,600,400),Rect(-1200,440,600,400),Rect(-600,40,600,800)])
        let rows = [Rect(-1200,40,1200,300),Rect(-1200,340,1200,250),Rect(-1200,590,1200,250)]
        let top = try XCTUnwrap(SplitTree.toggledEdge(0,toward:.up,cells:rows,area:area))
        XCTAssertEqual(top.frames(in:area,limits:limits),
                       [Rect(-1200,40,1200,400),Rect(-1200,440,600,400),Rect(-600,440,600,400)])
        let bottom = try XCTUnwrap(SplitTree.toggledEdge(2,toward:.down,cells:rows,area:area))
        XCTAssertEqual(bottom.frames(in:area,limits:limits),
                       [Rect(-1200,40,600,400),Rect(-600,40,600,400),Rect(-1200,440,1200,400)])
        XCTAssertNil(SplitTree.toggledEdge(1,toward:.left,cells:columns,area:area))
        XCTAssertNil(SplitTree.toggledEdge(0,toward:.left,cells:area.tiles(2),area:area))
    }

    func testDefaultMasterCanBecomeThreeColumns() throws {
        let tree = try XCTUnwrap(SplitTree.toggledEdge(0,toward:.left,cells:area.tiles(3),area:area))
        XCTAssertEqual(tree.frames(in:area,limits:[small,small,small]),
                       [Rect(-1200,40,400,800),Rect(-800,40,400,800),Rect(-400,40,400,800)])
    }
}

extension SplitTreeTests {
    func testBothSubtreesClampIndependently() {
        let tree = SplitTree.split(sideBySide: true, fraction: 0.5,
            .split(sideBySide: false, fraction: 0.5, .tile(2), .tile(0)),
            .split(sideBySide: false, fraction: 0.5, .tile(1), .tile(3)))
        let limits = [small, small, Limit(width: 700, height: 510), Limit(width: 400, height: 610)]
        XCTAssertEqual(tree.frames(in: area, limits: limits), [
            Rect(-1200, 550, 700, 290), Rect(-500, 40, 500, 190),
            Rect(-1200, 40, 700, 510), Rect(-500, 230, 500, 610)
        ])
    }

    func testInvalidTreeNeverReturnsPartialGeometry() {
        let limits = [small, small]
        for tree in [SplitTree.tile(0),
                     .split(sideBySide: true, fraction: 0.5, .tile(1), .tile(1)),
                     .split(sideBySide: true, fraction: 0.5, .tile(-1), .tile(0)),
                     .split(sideBySide: false, fraction: .nan, .tile(1), .tile(0))] {
            XCTAssertNil(tree.frames(in: area, limits: limits))
        }
    }

    func testRecordingNewGeometryInvalidatesOnlyThatWorkspace() throws {
        let ids = [1, 2, 3]
        let frames = area.tiles(3)
        var verified = VerifiedLayouts<Int>()
        var adjusted = VerifiedLayouts<Int>()
        for n in [0, 9] {
            verified.record(n, [area], ids, frames)
            adjusted.copyGeometry(n, from: verified, frames: frames)
            XCTAssertNotNil(adjusted.tree(n, ids: ids))
        }
        XCTAssertTrue(adjusted.recordResize(0, ids: ids, frames: frames))
        XCTAssertNil(adjusted.tree(0, ids: ids))
        XCTAssertNotNil(adjusted.tree(9, ids: ids))
    }
}
