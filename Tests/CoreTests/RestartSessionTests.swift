import XCTest
import Core

final class RestartSessionTests: XCTestCase {
    private let area = Rect(0, 0, 1200, 900)
    private let cells = [Rect(0, 0, 800, 900), Rect(800, 0, 400, 900)]
    private func key(_ id: Int) -> RunningWindow {
        RunningWindow(42, Date(timeIntervalSince1970: 1_798_770_123.456), UInt(id))
    }

    private func snapshot() throws -> RestartSession {
        var spaces = Spaces<Int>()
        spaces.connect([10,20])
        spaces.select(7)
        spaces.cycleDisplay()
        spaces.register(1)
        spaces.register(2)
        spaces.register(3, initialWorkspace: 5)
        var mode = WindowMode.floating
        mode.isGlobal = true
        var adjusted = VerifiedLayouts<Int>()
        adjusted.record(7, [area], [2,1], cells)
        let session = RestartSession(spaces: spaces, order: [2,3,1], modes: [3:mode],
                                     adjusted: adjusted, floatingFrame: { _ in self.cells[1] }, key: key)
        let data = try PropertyListEncoder().encode(session)
        return try PropertyListDecoder().decode(RestartSession.self, from: data)
    }

    func testResumeAfterReorderedScanAndChangedLocalHandles() throws {
        var spaces = Spaces<Int>()
        spaces.connect([10,20])
        var order = [11,12,13,14]
        for w in order { spaces.register(w) }
        var modes = [Int:WindowMode]()
        var adjusted = VerifiedLayouts<Int>()
        let session = try snapshot()
        var floats = [Int:Rect]()
        XCTAssertTrue(session.resume(spaces: &spaces, order: &order, modes: &modes,
                                     adjusted: &adjusted, restoreFloat: { floats[$0] = $1 },
                                     key: { self.key($0-10) }))
        XCTAssertEqual(floats, [13:cells[1]])
        XCTAssertEqual(order, [12,13,11,14])
        XCTAssertEqual(spaces.shown, [9,7])
        XCTAssertEqual(spaces.current, 7)
        XCTAssertEqual(spaces.owner, [11:7,12:7,13:5,14:1])
        XCTAssertTrue(modes[13]?.showsEverywhere == true)
        XCTAssertEqual(adjusted.restored(7, [area], [12,11]), cells)
        XCTAssertNotNil(adjusted.tree(7, ids: [12,11]))
        spaces.select(8)
        spaces.select(7)
        XCTAssertEqual(spaces.focusedIndex, 1)
    }

    func testChangedGroupDoesNotInheritSplitAndDetachedDisplayFallsBack() throws {
        var spaces = Spaces<Int>()
        spaces.connect([10])
        var order = [4,1]
        for w in order { spaces.register(w, initialWorkspace: 7) }
        var modes = [Int:WindowMode]()
        var adjusted = VerifiedLayouts<Int>()
        let session = try snapshot()
        XCTAssertTrue(session.resume(spaces: &spaces, order: &order, modes: &modes,
                                     adjusted: &adjusted, key: key))
        XCTAssertEqual(spaces.shown, [7])
        XCTAssertEqual(order, [1,4])
        XCTAssertNil(adjusted.restored(7, [area], order))
    }

    func testReusedPIDAndAmbiguousHandlesLeaveStartupRulesIntact() throws {
        let session = try snapshot()
        let reused = RunningWindow(42, Date(timeIntervalSince1970: 1_798_770_200), 1)
        for keys: [RunningWindow?] in [[reused,nil], [key(1),key(1)], [nil,nil]] {
            var spaces = Spaces<Int>()
            spaces.connect([10,20])
            var order = [0,1]
            for w in order { spaces.register(w, initialWorkspace: 6) }
            var modes = [0:WindowMode.floating]
            var adjusted = VerifiedLayouts<Int>()
            XCTAssertFalse(session.resume(spaces: &spaces, order: &order, modes: &modes,
                                          adjusted: &adjusted, key: { keys[$0] }))
            XCTAssertEqual(spaces.shown, [1,9])
            XCTAssertEqual(spaces.owner, [0:6,1:6])
            XCTAssertEqual(modes, [0:.floating])
        }
    }
}
