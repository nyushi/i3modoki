import XCTest
import Core

final class DisplayTests: XCTestCase {
    func testSwitchAndSwap() {
        var s = Spaces<Int>()
        s.connect([10,20])
        XCTAssertEqual(s.shown,[1,9])
        s.register(100)
        s.cycleDisplay()
        XCTAssertEqual(s.shown,[9,1])
        XCTAssertEqual(s.current,1)
        XCTAssertEqual(s.owner[100],1)
        s.select(2)
        XCTAssertEqual(s.shown,[2,1])
        XCTAssertEqual(s.focusedIndex,0)
        s.select(3)
        XCTAssertEqual(s.shown,[3,1])
        s.select(1)
        XCTAssertEqual(s.shown,[3,1])
        XCTAssertEqual(s.focusedIndex,1)
        s.select(9)
        XCTAssertEqual(s.shown,[9,1])
        XCTAssertEqual(s.focusedIndex,0)
        XCTAssertEqual(s.owner[100],1)
    }

    func testCycleThreeDisplaysAndHotplug() {
        var s = Spaces<Int>()
        s.connect([1])
        s.connect([1,2,3])
        XCTAssertEqual(s.shown,[1,9,8])
        s.cycleDisplay()
        s.cycleDisplay()
        XCTAssertEqual(s.shown,[9,8,1])
        s.connect([3,1,2])
        XCTAssertEqual(s.shown,[1,9,8])
        s.connect([3,1])
        s.connect([3,1,2])
        XCTAssertEqual(s.shown,[1,9,8])
        s.connect([2])
        XCTAssertEqual(s.shown,[1])
        s.cycleDisplay()
        XCTAssertEqual(s.shown,[1])
    }

    func testNoDuplicateWhenNineAlreadyVisible() {
        var s = Spaces<Int>()
        s.select(9)
        s.connect([10,11])
        XCTAssertEqual(s.shown,[9,8])
        for n in 0...9 {
            s.select(n)
            s.cycleDisplay()
            XCTAssertEqual(s.current,n)
            XCTAssertEqual(Set(s.shown).count,2)
        }
    }
}

extension DisplayTests {
    func testFloatingWindowOnPortraitMonitor() {
        let wide = Rect(0,57,2560,1607)
        let tall = Rect(-1080,-200,1080,1920)
        let bottomRight = Rect(1820,864,740,800)
        let moved = bottomRight.transferred(from:wide,to:tall)
        XCTAssertEqual(moved,Rect(-740,920,740,800))
        XCTAssertEqual(moved.transferred(from:tall,to:wide),bottomRight)
        XCTAssertTrue(tall.containsFrame(wide.transferred(from:wide,to:tall)))
    }

    func testAssignmentsSurviveTopologyChanges() {
        var s = Spaces<Int>()
        for n in 0...9 { s.register(n); s.move(n,to:n) }
        let owner = s.owner
        for i in 0..<500 {
            s.connect(Array(1...UInt32(1+i%4)))
            s.select((i*7)%10)
            s.cycleDisplay()
            XCTAssertEqual(s.owner,owner)
            XCTAssertEqual(s.shown.count,s.displays.count)
            XCTAssertEqual(Set(s.shown).count,s.displays.count)
            XCTAssertEqual(s.shown[s.focusedIndex],s.current)
        }
    }
}

extension DisplayTests {
    func testZeroIsNotAnUnassignedDisplay() {
        var s = Spaces<Int>()
        s.register(42)
        s.move(42,to:0)
        XCTAssertEqual(s.current,1)
        XCTAssertEqual(s.owner[42],0)
        s.select(0)
        s.connect([1,2])
        XCTAssertEqual(s.shown,[0,9])
        s.cycleDisplay()
        XCTAssertEqual(s.shown,[9,0])
        s.select(9)
        s.connect([1])
        s.connect([1,2])
        XCTAssertEqual(s.shown,[9,0])
        s.select(0)
        XCTAssertEqual(s.focusedIndex,1)
        XCTAssertTrue(s.visible(s.owner[42]))
        XCTAssertFalse(s.visible(nil))
    }

    func testTenDisplaysAndPendingZero() {
        var s = Spaces<Int>()
        s.connect(Array(1...10))
        XCTAssertEqual(s.shown,[1,9,8,7,6,5,4,3,2,0])
        var q = SwitchQueue()
        q.request(0)
        XCTAssertEqual(q.take(),0)
        XCTAssertNil(q.take())
    }
}

extension DisplayTests {
    func testBorrowedWorkspaceReturnsToReconnectedDisplay() {
        var s = Spaces<Int>()
        s.connect([10,20])
        s.cycleDisplay()
        s.select(2)
        s.select(1)
        s.connect([10])
        XCTAssertEqual(s.shown,[1])
        s.connect([10,20])
        XCTAssertEqual(s.shown,[2,1])
        XCTAssertEqual(s.focusedIndex,1)
        s.connect([10])
        s.select(0)
        s.connect([10,20])
        XCTAssertEqual(s.shown,[0,1])
    }

    func testThreeDisplaysOnlySwapTwoHomes() {
        var s = Spaces<Int>()
        s.connect([10,20,30])
        s.cycleDisplay()
        s.cycleDisplay()
        XCTAssertEqual(s.shown,[9,8,1])
        s.select(0)
        XCTAssertEqual(s.shown,[0,8,1])
        s.select(8)
        s.select(2)
        XCTAssertEqual(s.shown,[2,8,1])
        s.select(1)
        s.cycleDisplay()
        XCTAssertEqual(s.shown,[1,8,2])
        s.select(9)
        XCTAssertEqual(s.shown,[9,8,2])
    }
}

extension DisplayTests {
    func testCrossDisplaySelectionKeepsLayoutAndHighlightsDestination() {
        var s = Spaces<Int>()
        s.connect([10,20,30])
        s.select(2)
        s.cycleDisplay()
        s.cycleDisplay()
        s.select(7)
        let previous = s
        XCTAssertEqual(s.menuNumbers, "[7] 8 2")
        s.select(2)
        XCTAssertEqual(s.menuNumbers, "7 8 [2]")
        XCTAssertEqual(s.shown, previous.shown)
        XCTAssertEqual(s.indicatorIndices(after: previous), [2])
        s.select(7)
        s.select(3)
        XCTAssertEqual(s.menuNumbers, "[3] 8 2")
        XCTAssertEqual(s.indicatorIndices(after: previous), [0])
    }

    func testSwapHighlightsOnlyExchangedScreens() {
        var s = Spaces<Int>()
        XCTAssertEqual(s.menuNumbers, "1")
        s.connect([10,20,30])
        s.select(8)
        let previous = s
        s.cycleDisplay()
        XCTAssertEqual(s.menuNumbers, "[8] 9 1")
        XCTAssertEqual(s.indicatorIndices(after: previous), [0,2])
    }

    func testFirstSelectionOfOccupiedWorkspaceOnSameScreen() {
        var s = Spaces<Int>()
        s.connect([3,1])
        s.register(100, initialWorkspace: 7)
        s.select(6)
        let previous = s
        s.select(7)
        XCTAssertEqual(s.shown, [7,9])
        XCTAssertEqual(s.indicatorIndices(after: previous), [0])
    }

    func testReselectShowsOnlyCurrentScreenEvenWithWindows() {
        var s = Spaces<Int>()
        s.connect([10])
        XCTAssertEqual(s.indicatorIndices(after: s), [0])
        s.connect([10,20,30])
        s.select(8)
        s.register(100)
        let previous = s
        for _ in 0..<3 {
            s.select(8)
            XCTAssertEqual(s.indicatorIndices(after: previous), [2])
            XCTAssertEqual(s.shown, previous.shown)
        }
    }
}
