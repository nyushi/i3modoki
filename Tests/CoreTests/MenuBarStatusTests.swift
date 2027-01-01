import XCTest
import Core

final class MenuBarStatusTests: XCTestCase {
    private func status(trusted: Bool = true, restoring: Bool = false,
                        overview: Bool = false, active: Bool = true,
                        numbers: String = "[7] 8 2", warning: Bool = false) -> MenuBarStatus {
        MenuBarStatus(trusted: trusted, restoring: restoring, overview: overview,
                      active: active, workspaceNumbers: numbers, warning: warning)
    }

    func testWorkspaceNumbersRemainUnchanged() {
        for numbers in ["1", "[7] 8 2", "7 8 [2]", "9 [0] 1 2"] {
            XCTAssertEqual(status(numbers: numbers).title, numbers)
            XCTAssertEqual(status(numbers: numbers).accessibilityLabel, "i3modoki · Workspaces \(numbers)")
        }
    }

    func testStatePriorityAndWarning() {
        XCTAssertEqual(status(trusted: false, restoring: true, overview: true).title, "Setup")
        XCTAssertEqual(status(restoring: true, overview: true).title, "Restoring…")
        XCTAssertEqual(status(overview: true).title, "Overview")
        XCTAssertEqual(status(active: false).title, "Stopped")
        XCTAssertEqual(status(warning: true).title, "[7] 8 2 !")
        XCTAssertEqual(status(active: false, warning: true).accessibilityLabel,
                       "i3modoki · Stopped · Warning")
    }
}
