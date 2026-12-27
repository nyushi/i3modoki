import XCTest
@testable import Core

final class SettlingTests: XCTestCase {
    let left = Rect(0,57,1280,1607)
    let right = Rect(1280,57,1280,804)

    func testAlternatingCorrectionsWhileMoving() {
        // Actual intermediate frames from the failed swaps, interleaved with
        // the previous slot to exercise the move/resize oscillation.
        let samples = [left, Rect(530,57,1280,804), Rect(0,758,1280,906),
                       Rect(0,268,1280,804), Rect(0,404,1280,1134),
                       Rect(456,332,1280,803)]
        var state = SlotTransition()
        let decisions = samples.enumerated().map {
            state.observe($0.element, target: right, at: Double($0.offset)*0.024)
        }
        XCTAssertEqual(decisions, [.write(.size),.wait,.wait,.wait,.wait,.wait])
        XCTAssertEqual(state.observe(samples.last!, target:right, at:0.26), .write(.move))
        XCTAssertEqual(state.observe(right, target:right, at:0.31), .wait)
        XCTAssertEqual(state.observe(right, target:right, at:0.35), .done)
    }

    func testStationaryRefusalIsBounded() {
        var state = SlotTransition()
        let decisions = (0...10).map { state.observe(right,target:left,at:Double($0)*0.2) }
        XCTAssertEqual(decisions.last,.failed)
        XCTAssertEqual(decisions.filter { $0 == .write(.move) }.count, 3)
    }

    func testClippedHeightRequiresResize() {
        var state = SlotTransition()
        let clipped = Rect(0,57,1280,1004)
        XCTAssertEqual(state.observe(clipped,target:left,at:0),.write(.size))
        XCTAssertEqual(state.observe(left,target:left,at:0.04),.wait)
        XCTAssertEqual(state.observe(clipped,target:left,at:0.06),.wait)
        XCTAssertEqual(state.observe(clipped,target:left,at:0.22),.write(.size))
    }
}

extension SettlingTests {
    func testRepeatedAnimatedSwaps() {
        // Model each AX request as a six-frame transition, with independent
        // position and size. A second write mid-flight would cancel it.
        var frames = [left,right]
        for _ in 0..<100 {
            let targets = [frames[1],frames[0]]
            for i in frames.indices {
                var state = SlotTransition()
                var animation = [Rect]()
                var done = false
                var writes = 0
                for tick in 0..<100 {
                    if !animation.isEmpty { frames[i] = animation.removeFirst() }
                    let f = frames[i], t = targets[i]
                    switch state.observe(f,target:t,at:Double(tick)*0.016) {
                    case .done: done = true
                    case .failed: return XCTFail("transition stalled")
                    case .wait: continue
                    case .write(let step):
                        XCTAssertTrue(animation.isEmpty)
                        writes += 1
                        for j in 1...6 {
                            func lerp(_ a:Int,_ b:Int) -> Int { a+(b-a)*j/6 }
                            animation.append(step == .move
                                ? Rect(lerp(f.x,t.x),lerp(f.y,t.y),f.width,f.height)
                                : Rect(f.x,f.y,lerp(f.width,t.width),lerp(f.height,t.height)))
                        }
                    }
                    if done { break }
                }
                XCTAssertTrue(done)
                XCTAssertEqual(writes,2)
            }
            XCTAssertEqual(frames,targets)
        }
        XCTAssertEqual(frames,[left,right])
    }
}

extension SettlingTests {
    func testConfirmedStepDoesNotWaitForRetryTimer() {
        var state = SlotTransition()
        XCTAssertEqual(state.observe(left,target:right,at:0),.write(.size))
        let sized = Rect(0,57,1280,804)
        XCTAssertEqual(state.observe(sized,target:right,at:0.017),.wait)
        XCTAssertEqual(state.observe(sized,target:right,at:0.035),.write(.move))
        XCTAssertEqual(state.observe(sized,target:right,at:0.052),.wait)
    }
}

extension SettlingTests {
    func testSynchronousReadBackOnlyAdvancesOnExactResult() {
        var state = SlotTransition()
        XCTAssertEqual(state.observe(left,target:right,at:0),.write(.size))
        XCTAssertNil(state.followUp(left,target:right,at:0.001))
        XCTAssertNil(state.followUp(Rect(0,57,1280,906),target:right,at:0.002))
        let small = Rect(0,57,1280,804)
        XCTAssertEqual(state.followUp(small,target:right,at:0.003),.move)
        XCTAssertNil(state.followUp(small,target:right,at:0.004))
        XCTAssertEqual(state.observe(small,target:right,at:0.02),.wait)
    }
}

extension SettlingTests {
    func testSwapUsesWholeSlotWithoutPropagatingGap() {
        let short = Rect(0,57,1280,1205)
        XCTAssertEqual(left.slotForSwap(actual: short), left)
        XCTAssertEqual(left.slotForSwap(actual: right), right)
        XCTAssertFalse(left.fitsGrid(short))
        XCTAssertFalse(left.fitsGrid(Rect(0,57,1280,1608)))
    }

    func testGridRoundingOnlyAfterStableRetry() {
        var state = SlotTransition()
        let short = Rect(0,57,1280,1593)
        XCTAssertEqual(state.beginSwap(right,target:left,at:0), [.size,.move,.size])
        XCTAssertEqual(state.observe(short,target:left,at:0.02,allowGrid:true),.wait)
        XCTAssertEqual(state.observe(short,target:left,at:0.15,allowGrid:true),.write(.size))
        XCTAssertEqual(state.observe(short,target:left,at:0.16,allowGrid:true),.wait)
        XCTAssertEqual(state.observe(short,target:left,at:0.30,allowGrid:true),.done)
        XCTAssertEqual(state.observe(short,target:left,at:0.30),.write(.size))
    }
}

extension SettlingTests {
    func testITermDelayedResizeAndRestore() {
        var state = SlotTransition(serialized:true)
        XCTAssertEqual(state.beginSwap(left,target:right,at:0), [])
        XCTAssertEqual(state.observe(left,target:right,at:0),.write(.size))
        state.didWrite(at:0.012)
        let sized = Rect(0,57,1280,804)
        XCTAssertNil(state.followUp(sized,target:right,at:0.02))
        XCTAssertEqual(state.observe(sized,target:right,at:0.04),.wait)
        XCTAssertEqual(state.observe(sized,target:right,at:0.16),.wait)
        XCTAssertEqual(state.observe(Rect(0,57,1280,948),target:right,at:0.21),.wait)
        XCTAssertEqual(state.observe(sized,target:right,at:0.27),.wait)
        XCTAssertEqual(state.observe(sized,target:right,at:0.30),.wait)
        XCTAssertEqual(state.observe(sized,target:right,at:0.38),.write(.move))
        XCTAssertEqual(state.observe(right,target:right,at:0.40),.wait)
        XCTAssertEqual(state.observe(Rect(1238,57,1280,804),target:right,at:0.52),.wait)
        XCTAssertEqual(state.observe(right,target:right,at:0.60),.wait)
        XCTAssertEqual(state.observe(right,target:right,at:0.72),.done)
    }

    func testITermGrowthAfterMove() {
        var state = SlotTransition(serialized:true)
        XCTAssertEqual(state.observe(right,target:left,at:0),.write(.move))
        let moved = Rect(0,57,1280,804)
        XCTAssertEqual(state.observe(moved,target:left,at:0.03),.wait)
        XCTAssertEqual(state.observe(moved,target:left,at:0.16),.wait)
        XCTAssertEqual(state.observe(moved,target:left,at:0.30),.write(.size))
        XCTAssertEqual(state.observe(Rect(41,87,1280,1577),target:left,at:0.44),.wait)
        XCTAssertEqual(state.observe(left,target:left,at:0.52),.wait)
        XCTAssertEqual(state.observe(left,target:left,at:0.64),.done)
    }
}
