import XCTest
@testable import Core

final class LongRunTests: XCTestCase {
    func testOverviewPollingKeepsFastActiveAndStopsDuringSleep() {
        var policy = OverviewPollingPolicy(at: 10)
        XCTAssertEqual(policy.delay(at: 10, active:false, sleeping:false), 0.15)
        XCTAssertEqual(policy.delay(at: 14, active:false, sleeping:false), 0.25)
        XCTAssertEqual(policy.delay(at: 14, active:true, sleeping:false), 0.15)
        policy.activity(at: 14)
        XCTAssertEqual(policy.delay(at: 16, active:false, sleeping:false), 0.15)
        XCTAssertNil(policy.delay(at: 16, active:true, sleeping:true))
        XCTAssertEqual(policy.delay(at: 18, active:false, sleeping:false), 0.25)
    }

    func testHiddenAuditRoundRobinSurvivesPIDChurn() {
        var cursor = HiddenAuditCursor()
        XCTAssertEqual(cursor.next([10,20,30]), 10)
        XCTAssertEqual(cursor.next([10,30,40]), 30)
        XCTAssertEqual(cursor.next([10,30,40]), 40)
        XCTAssertEqual(cursor.next([10,30]), 10)
        XCTAssertNil(cursor.next([]))
        XCTAssertEqual(cursor.next([7]), 7)
    }

    func testTraceBackpressureDropsWithoutUnboundedBuffer() {
        var buffer = BoundedTraceBuffer(capacity: 8)
        buffer.append(Data("one\n".utf8))
        buffer.append(Data("two\n".utf8))
        for _ in 0..<10000 { buffer.append(Data("overflow\n".utf8)) }
        let (batch, dropped) = buffer.drain()
        XCTAssertEqual(String(decoding:batch,as:UTF8.self), "one\ntwo\n")
        XCTAssertEqual(dropped,10000)
        buffer.append(Data("fine\n".utf8))
        let next = buffer.drain()
        XCTAssertEqual(String(decoding:next.0,as:UTF8.self), "fine\n")
        XCTAssertEqual(next.1,0)
        XCTAssertEqual(buffer.drain().0.count,0)
    }

    func testTraceFileRotatesBeforeExceedingLimitAndFailsClosed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let path = dir.appendingPathComponent("trace.log")
        let previous = path.appendingPathExtension("previous")
        XCTAssertTrue(BoundedTraceFile.append(Data("12345678".utf8),to:path,limit:8))
        XCTAssertTrue(BoundedTraceFile.append(Data("ab".utf8),to:path,limit:8))
        XCTAssertEqual(try Data(contentsOf:previous),Data("12345678".utf8))
        XCTAssertEqual(try Data(contentsOf:path),Data("ab".utf8))
        // Make rotation fail (regular file cannot be renamed over a directory).
        try FileManager.default.removeItem(at:previous)
        try FileManager.default.createDirectory(at:previous,withIntermediateDirectories:false)
        XCTAssertTrue(BoundedTraceFile.append(Data("cdefgh".utf8),to:path,limit:8))
        XCTAssertFalse(BoundedTraceFile.append(Data("x".utf8),to:path,limit:8))
        XCTAssertEqual(try Data(contentsOf:path),Data("abcdefgh".utf8))
        XCTAssertFalse(BoundedTraceFile.append(Data(repeating:0,count:9),to:path,limit:8))
        XCTAssertEqual(try Data(contentsOf:path).count,8)
    }

    func testForgottenWindowInvalidatesOnlyItsLayoutAndFocusHistory() {
        var verified = VerifiedLayouts<Int>()
        let area = Rect(0,0,800,600)
        verified.record(1,[area],[1,2],[Rect(0,0,400,600),Rect(400,0,400,600)])
        verified.record(2,[area],[3],[area])
        verified.forget(2)
        XCTAssertNil(verified.frame(1,for:1))
        XCTAssertNil(verified.frame(1,for:2))
        XCTAssertEqual(verified.frame(2,for:3),area)
        var history = FocusHistory<Int>()
        history.remember(1,on:1)
        history.remember(3,on:2)
        history.forget(1)
        XCTAssertEqual(history.pick(on:1,among:[4,1]),4)
        XCTAssertEqual(history.pick(on:2,among:[1,3]),3)
    }
}
