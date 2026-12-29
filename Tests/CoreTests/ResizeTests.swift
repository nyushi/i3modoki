import XCTest
import Core

final class ResizeTests: XCTestCase {
    let area = Rect(-1200,40,1200,800)
    func resized(_ tiles:[Rect], _ i:Int, _ f:Rect) -> [Rect] {
        resizedTiles(tiles,source:i,before:tiles[i],after:f,
                     minimums:Array(repeating:Limit(width:200,height:100),count:tiles.count))
    }
    func testMasterAndTwoNeighbours() {
        let cells = area.tiles(3)
        let expected = [Rect(-1200,40,720,800),Rect(-480,40,480,400),Rect(-480,440,480,400)]
        XCTAssertEqual(resized(cells,0,expected[0]),expected)
        XCTAssertEqual(resized(cells,2,expected[2]),expected)
    }
    func testCornerAndOuterEdges() {
        let cells = area.tiles(3)
        let target = Rect(-500,40,500,500)
        XCTAssertEqual(resized(cells,1,target),[Rect(-1200,40,700,800),target,Rect(-500,540,500,300)])
        XCTAssertEqual(resized(cells,0,Rect(-1150,40,550,800)),cells)
        XCTAssertEqual(resized([area],0,Rect(-1200,40,900,650)),[area])
    }
    func testGridRowsAreIndependent() {
        let grid = [Rect(0,0,600,400),Rect(600,0,600,400),Rect(0,400,600,400),Rect(600,400,600,400)]
        let result = resized(grid,0,Rect(0,0,1150,400))
        XCTAssertEqual(result,[Rect(0,0,1000,400),Rect(1000,0,200,400),grid[2],grid[3]])
    }
    func testNoChangeOnMove() {
        let cells = area.tiles(2)
        XCTAssertEqual(resized(cells,0,Rect(-700,50,600,800)),cells)
    }
    func testResizedCacheIsScopedToScreenAndOrder() {
        var cache = VerifiedLayouts<Int>()
        let frames = area.tiles(2)
        cache.record(0,[area],[1,2],frames)
        let updated = resized(frames,0,Rect(-1200,40,700,800))
        XCTAssertFalse(cache.recordResize(0,ids:[2,1],frames:updated))
        XCTAssertTrue(cache.recordResize(0,ids:[1,2],frames:updated))
        var manual = VerifiedLayouts<Int>()
        manual.copyGeometry(0,from:cache,frames:updated)
        manual.replace(1,with:3)
        XCTAssertEqual(manual.restored(0,[area],[3,2]),updated)
        XCTAssertNil(manual.restored(0,[area],[1,2]))
        XCTAssertNil(manual.restored(0,[frames[0]],[3,2]))
    }
    func testWakeIdentifierBeforeGeometry() {
        let a = WakeIdentity("a",area), b = WakeIdentity("b",area)
        let matches = WakeIdentity.matches(old:[a,b],new:[b,a])
        XCTAssertEqual(matches.map { $0.1 },[1,0])
        XCTAssertTrue(WakeIdentity.matches(old:[a],new:[b]).isEmpty)
        let unknown = WakeIdentity(nil,area)
        XCTAssertTrue(WakeIdentity.matches(old:[unknown,unknown],new:[unknown,unknown]).isEmpty)
        XCTAssertEqual(WakeIdentity.matches(old:[unknown],new:[WakeIdentity(nil,nil)]).count,1)
        let f = area.tiles(2).map { WakeIdentity(nil,$0) }
        XCTAssertEqual(WakeIdentity.matches(old:f,new:Array(f.reversed())).map { $0.1 },[1,0])
    }
}

extension ResizeTests {
    func testLoggedITermChromeSwap() throws {
        let screen = Rect(0,57,2560,1607)
        let cells = [Rect(0,57,1080,1607),Rect(1080,57,480,804),Rect(1080,861,480,803),
                     Rect(1560,57,500,536),Rect(1560,593,500,536),Rect(1560,1129,500,535),
                     Rect(2060,57,500,804),Rect(2060,861,500,803)]
        var limits = Array(repeating:Limit(),count:8)
        for i in 3...6 { limits[i].width = 500 }
        let next = try XCTUnwrap(fittedSwap(cells,1,3,limits:limits,area:screen))
        XCTAssertEqual(next[1],cells[3])
        XCTAssertEqual(next[3],Rect(1060,57,500,804))
        XCTAssertEqual(next[0],Rect(0,57,1060,1607))
        XCTAssertEqual(next[2],Rect(1060,861,500,803))
        XCTAssertEqual(next[4...],cells[4...])
        XCTAssertEqual(next.reduce(0){ $0+$1.width*$1.height },screen.width*screen.height)
        for (i,r) in next.enumerated() {
            XCTAssertNil(r.screen(in:Array(next.prefix(i))))
        }
        var ordered = next
        ordered.swapAt(1,3)
        let tree = try XCTUnwrap(SplitTree.read(ordered,in:screen))
        limits.swapAt(1,3)
        XCTAssertEqual(tree.frames(in:screen,limits:limits),ordered)
    }

    func testSwapNeedsNoExtraChangesWhenItFits() {
        let cells = area.tiles(3)
        XCTAssertEqual(fittedSwap(cells,0,2,limits:Array(repeating:Limit(),count:3),area:area),
                       [cells[2],cells[1],cells[0]])
    }

    func testSwapAdjustsHeightOrRejectsImpossibleLayout() throws {
        let cells = [Rect(-1200,40,1200,300),Rect(-1200,340,1200,500)]
        let next = try XCTUnwrap(fittedSwap(cells,0,1,limits:[Limit(height:300),Limit(height:320)],area:area))
        XCTAssertEqual(next,[Rect(-1200,360,1200,480),Rect(-1200,40,1200,320)])
        XCTAssertNil(fittedSwap(cells,0,1,limits:[Limit(height:400),Limit(height:450)],area:area))
    }
}
