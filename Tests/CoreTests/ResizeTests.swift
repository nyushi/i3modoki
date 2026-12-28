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
