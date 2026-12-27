import XCTest
import Core

final class PlacementTests: XCTestCase {
    func testTrialGaps() {
        let cells = Rect(0,57,2560,1607).tiles(3)
        XCTAssertTrue(cells[0].needsGrowth(from: Rect(0,57,1280,1205)))
        XCTAssertTrue(cells[2].needsGrowth(from: Rect(1280,861,1280,600)))
        XCTAssertFalse(cells[1].needsGrowth(from: Rect(1280,57,1280,803)))
        XCTAssertFalse(cells[0].needsGrowth(from: cells[0]))
    }

    func testMoveBeforeExpanding() {
        let left = Rect(0,57,1280,1607)
        let right = Rect(1280,57,1280,804)
        XCTAssertEqual(left.placement(from:right), [.move,.size])
        XCTAssertEqual(right.placement(from:left), [.size,.move])
        XCTAssertEqual(left.placement(from:left), [])
        XCTAssertEqual(left.placement(from:Rect(0,57,1280,1205)), [.size])
        XCTAssertEqual(right.placement(from:Rect(0,57,1280,804)), [.move])
    }
}

extension PlacementTests {
    func testEnhancedUIRestoredOnThrow() {
        enum Failure: Error { case write }
        var events = [Bool]()
        XCTAssertThrowsError(try withEnhancedUIOff(true, set: { events.append($0); return true },
            restorationFailed: { XCTFail() }) { ready -> Void in
                XCTAssertTrue(ready)
                XCTAssertEqual(events,[false])
                throw Failure.write
            })
        XCTAssertEqual(events,[false,true])
    }

    func testNoMutationWhenDisabledOrUnavailable() {
        for value: Bool? in [false,nil] {
            withEnhancedUIOff(value,set:{ _ in XCTFail(); return false },restorationFailed:{ XCTFail() }) {
                XCTAssertEqual($0,value == false)
            }
        }
        withEnhancedUIOff(true,set:{ XCTAssertFalse($0); return false },restorationFailed:{ XCTFail() }) {
            XCTAssertFalse($0)
        }
    }

    func testRestoreRetry() {
        var events = [Bool]()
        withEnhancedUIOff(true,set:{ events.append($0); return events.count != 2 },
                          restorationFailed:{ XCTFail() }) { XCTAssertTrue($0) }
        XCTAssertEqual(events,[false,true,true])
    }

    func testFrameWriteOrder() {
        let a = Rect(0,57,1280,1607), b = Rect(1280,57,1280,804)
        XCTAssertEqual(a.frameSteps(from:b), [.size,.move,.size])
        XCTAssertEqual(b.frameSteps(from:a), [.size,.move,.size])
        XCTAssertEqual(a.frameSteps(from:a), [])
        XCTAssertEqual(a.frameSteps(from:Rect(1280,57,1280,1607)), [.move])
    }
}
