import XCTest
import Core

final class StackingTests: XCTestCase {
    let pin = StackEntry(10,Rect(-500,0,500,800))
    let other = StackEntry(11,Rect(-600,100,200,200))
    func testCoveredOnlyByEarlierOverlappingWindows() {
        XCTAssertEqual(StackEntry.covered(in:[other,pin],pinned:[pin]),true)
        XCTAssertEqual(StackEntry.covered(in:[pin,other],pinned:[pin]),false)
        XCTAssertEqual(StackEntry.covered(in:[StackEntry(11,Rect(0,0,500,800)),pin],pinned:[pin]),false)
    }
    func testGlobalWindowsDoNotFightEachOther() {
        XCTAssertEqual(StackEntry.covered(in:[other,pin],pinned:[pin,other]),false)
        XCTAssertEqual(StackEntry.covered(in:[other,pin],pinned:[other]),false)
    }
    func testMissingAndAmbiguousGeometry() {
        XCTAssertNil(StackEntry.covered(in:[other],pinned:[pin]))
        XCTAssertNil(StackEntry.covered(in:[pin,pin],pinned:[pin]))
        XCTAssertEqual(StackEntry.covered(in:[StackEntry(10,Rect(-499,0,500,801))],pinned:[pin]),false)
    }
}
