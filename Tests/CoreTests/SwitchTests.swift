import XCTest
import Core

final class SwitchTests: XCTestCase {
    func testReuseOnlyMatchingLayout() {
        var cache = VerifiedLayouts<Int>()
        let area = [Rect(0,57,2560,1607)]
        let frames = area[0].tiles(2)
        cache.record(1, area, [1,2], frames)
        XCTAssertTrue(cache.matches(1, area, [1,2], frames))
        XCTAssertFalse(cache.matches(2, area, [1,2], frames))
        XCTAssertFalse(cache.matches(1, area, [2,1], frames))
        XCTAssertFalse(cache.matches(1, area, [1], [frames[0]]))
        XCTAssertFalse(cache.matches(1, frames, [1,2], frames))
        XCTAssertFalse(cache.matches(1, area, [1,2], frames.reversed()))
    }

    func testLatestSwitchWins() {
        var queue = SwitchQueue()
        queue.request(3)
        queue.request(7)
        XCTAssertEqual(queue.take(), 7)
        XCTAssertNil(queue.take())
    }
}

extension SwitchTests {
    func testAppVisibility() {
        XCTAssertTrue(canHideTogether([2,3], current: 1))
        XCTAssertFalse(canHideTogether([1,2], current: 1))
        XCTAssertFalse(canHideTogether([nil,2], current: 1))
        XCTAssertFalse(canHideTogether([], current: 1))
    }
}

extension SwitchTests {
    func testPairOnlyAndCache() {
        let area = [Rect(0,57,2560,1607)]
        let frames = area[0].tiles(3)
        let ids = [1,2,3]
        var cache = VerifiedLayouts<Int>()
        cache.record(1,area,ids,frames)
        let plan = pairPlan(1,frames[0],3,frames[2])
        XCTAssertEqual(plan.map { $0.0 }, [1,3])
        XCTAssertEqual(plan.map { $0.1 }, [frames[2],frames[0]])
        cache.swapped(1, 1, frames[2], 3, frames[0])
        XCTAssertTrue(cache.matches(1,area,[3,2,1],frames))
        XCTAssertFalse(cache.matches(1,area,ids,frames))
    }
    func testClampedParking() throws {
        let corner = try XCTUnwrap(ParkingCorner([Rect(0,0,2560,1664)]))
        XCTAssertTrue(corner.contains(x:2559,y:1612))
        XCTAssertTrue(corner.contains(x:2559,y:1632))
        XCTAssertFalse(corner.contains(x:2520,y:1612))
    }
}

extension SwitchTests {
    func testVisibilityOwnership() {
        XCTAssertEqual(hideDecision(hidden: true, owned: false), .leaveHidden)
        XCTAssertEqual(hideDecision(hidden: false, owned: false), .claimBeforeRequest)
        XCTAssertEqual(hideDecision(hidden: true, owned: true), .leaveHidden)
        XCTAssertEqual(hideDecision(hidden: nil, owned: false), .park)
        XCTAssertEqual(hideDecision(hidden: nil, owned: true), .leaveHidden)
    }
}

extension SwitchTests {
    func testRejectTruncatedSwap() {
        let slot = Rect(0,57,1280,1607)
        XCTAssertFalse(slot.filled(by: Rect(0,57,1280,1004)))
        XCTAssertTrue(slot.filled(by: slot))
        XCTAssertTrue(slot.filled(by: Rect(0,57,1280,1606)))
        XCTAssertFalse(slot.filled(by: Rect(0,58,1280,1607)))
    }
    func testSwapCorrections() {
        let slot = Rect(0,57,1280,1607)
        XCTAssertNil(slot.nextCorrection(from:slot))
        XCTAssertEqual(slot.nextCorrection(from:Rect(1280,57,1280,804)), .move)
        XCTAssertEqual(slot.nextCorrection(from:Rect(0,57,1280,1004)), .size)
        XCTAssertEqual(Rect(1280,57,1280,804).nextCorrection(from:slot), .size)
        XCTAssertEqual(slot.nextCorrection(from:Rect(10,57,1280,1606)), .move)
    }
}

extension SwitchTests {
    func testOverviewSelectionAndUnavailableDetector() {
        var s = OverviewState()
        XCTAssertEqual(s.update(true,at:0),.reveal)
        XCTAssertEqual(s.update(nil,at:0.1),.none)
        XCTAssertEqual(s.update(false,at:0.2),.none)
        XCTAssertEqual(s.update(true,at:0.3),.none)
        XCTAssertEqual(s.update(false,at:0.4),.none)
        XCTAssertEqual(s.update(false,at:0.6),.finish)
        XCTAssertEqual(s.update(nil,at:1,requested:true),.reveal)
        XCTAssertEqual(s.update(false,at:4.1),.cancel)
        XCTAssertFalse(s.active)
    }

    func testDragUsesLastCommittedSwap() {
        var cache = VerifiedLayouts<Int>()
        let slots = Rect(0,57,2560,1607).tiles(2)
        cache.record(1,[],[1,2],slots)
        cache.swapped(1,1,slots[1],2,slots[0])
        XCTAssertEqual(cache.frame(1,for:1),slots[1])
        XCTAssertNil(cache.frame(2,for:1))
    }
}

extension SwitchTests {
    func testWakeIgnoresTransientDisconnectAndGeometry() {
        var recovery = DisplayRecovery<[Int]>()
        recovery.sleep()
        recovery.change(at:0)
        XCTAssertFalse(recovery.ready([1],at:6,missingDisplay:false))
        recovery.change(at:7,wake:true)
        XCTAssertFalse(recovery.ready([1],at:7,missingDisplay:true))
        XCTAssertFalse(recovery.ready([1],at:9,missingDisplay:true))
        XCTAssertFalse(recovery.ready([1,2],at:9.1,missingDisplay:false))
        XCTAssertFalse(recovery.ready(nil,at:10,missingDisplay:false))
        XCTAssertFalse(recovery.ready([1,2],at:10.1,missingDisplay:false))
        XCTAssertTrue(recovery.ready([1,2],at:11.5,missingDisplay:false))
        XCTAssertFalse(recovery.ready([1,2],at:12,missingDisplay:false))
    }

    func testWakeWithoutExternalDisplayEventuallySettles() {
        var recovery = DisplayRecovery<Int>()
        recovery.change(at:0,wake:true)
        XCTAssertFalse(recovery.ready(1,at:0,missingDisplay:true))
        recovery.change(at:2)
        XCTAssertFalse(recovery.ready(1,at:2,missingDisplay:true))
        XCTAssertFalse(recovery.ready(1,at:4,missingDisplay:true))
        XCTAssertTrue(recovery.ready(1,at:5,missingDisplay:true))
        recovery.change(at:6)
        XCTAssertFalse(recovery.ready(2,at:6,missingDisplay:false))
        XCTAssertTrue(recovery.ready(2,at:6.5,missingDisplay:false))
    }

    func testWakeRestoresOnlySameGroupAndScreen() {
        var cache = VerifiedLayouts<Int>()
        let area = Rect(0,0,1800,1000)
        let frames = area.tiles(2)
        cache.record(1,[area],[1,2],frames)
        cache.swapped(1,1,frames[1],2,frames[0])
        XCTAssertEqual(cache.restored(1,[area],[2,1]),frames)
        XCTAssertNil(cache.restored(1,[area],[1,2]))
        XCTAssertNil(cache.restored(1,[area],[2]))
        XCTAssertNil(cache.restored(1,[Rect(0,0,900,1800)],[2,1]))
    }
}

extension SwitchTests {
    func testWakeRepairOnlyTouchesDriftedWindows() {
        var cache = VerifiedLayouts<Int>()
        let area = Rect(-1800,30,1800,1000)
        let frames = area.tiles(3)
        cache.record(1,[area],[1,2,3],frames)
        let drift = Rect(-1798,30,898,997)
        let actual: [Rect?] = [drift,frames[1],nil]
        let changes = cache.repairs(1,area:area,ids:[1,2,3],actual:actual)
        XCTAssertEqual(changes.map { $0.0 },[1])
        XCTAssertEqual(changes.first?.2,frames[0])
        XCTAssertTrue(cache.repairs(1,area:area,ids:[1,2,3],actual:frames).isEmpty)
        XCTAssertTrue(cache.repairs(1,area:area,ids:[2,1,3],actual:actual).isEmpty)
        XCTAssertTrue(cache.repairs(1,area:frames[0],ids:[1,2,3],actual:actual).isEmpty)
        cache.swapped(1,1,frames[1],2,frames[0])
        XCTAssertTrue(cache.repairs(1,area:area,ids:[1,2,3],actual:actual).isEmpty)
        XCTAssertTrue(cache.repairs(1,area:area,ids:[2,1,3],actual:frames).isEmpty)
    }
}
