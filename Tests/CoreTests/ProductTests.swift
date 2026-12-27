import XCTest
import Core

final class ProductTests: XCTestCase {
    func testSettings() throws {
        let settings = try Settings.load(Data("{}".utf8))
        XCTAssertTrue(settings.hideApps)
        XCTAssertTrue(settings.startOnLaunch)
        XCTAssertFalse(try Settings.load(Data(#"{"startOnLaunch":false}"#.utf8)).startOnLaunch)
        XCTAssertThrowsError(try Settings.load(Data(#"{"startOnLaunch":0}"#.utf8)))
        XCTAssertEqual(settings.modifier,.command)
        let option = try Settings.load(Data(#"{"modifier":"option","hideApps":false,"floatingApps":["demo"]}"#.utf8))
        XCTAssertEqual(option.modifier,.option)
        XCTAssertFalse(option.hideApps)
        XCTAssertEqual(option.floatingApps,["demo"])
        for text in [#"{"modifier":"unknown"}"#, #"{"hideApp":false}"#, #"{"floatingApps":[2]}"#] {
            XCTAssertThrowsError(try Settings.load(Data(text.utf8)))
        }
    }
    func testRememberFocus() {
        var history = FocusHistory<Int>()
        history.remember(7,on:1)
        history.remember(4,on:2)
        XCTAssertEqual(history.pick(on:1,among:[3,7]),7)
        XCTAssertEqual(history.pick(on:2,among:[9,4]),4)
        XCTAssertEqual(history.pick(on:1,among:[3]),3)
        XCTAssertNil(history.pick(on:3,among:[]))
    }
    func testRecoveryAfterDisplayRemoval() {
        let area = Rect(0,57,1280,800)
        XCTAssertEqual(Rect(-1300,0,1400,1200).recover(on:[area]),area)
        let original = Rect(-1050,80,800,600)
        XCTAssertEqual(original.recover(on:[area,Rect(-1100,0,1100,1200)]),original)
        XCTAssertEqual(original.recover(on:[area]),Rect(0,80,800,600))
    }
}

extension ProductTests {
    func testIndependentGlobalAndFloatingFlags() {
        var mode = WindowMode.tiled
        mode.isGlobal.toggle()
        XCTAssertFalse(mode.isFloating)
        XCTAssertFalse(mode.visible(owner:1,current:2))
        mode.isFloating.toggle()
        XCTAssertTrue(mode.visible(owner:1,current:2))
        mode.isFloating.toggle()
        XCTAssertTrue(mode.isGlobal)
        XCTAssertFalse(mode.visible(owner:1,current:2))
        mode.isFloating.toggle()
        XCTAssertTrue(mode.showsEverywhere)
        mode.isGlobal.toggle()
        XCTAssertEqual(mode,.floating)
        XCTAssertTrue(mode.visible(owner:1,current:1))
        XCTAssertFalse(mode.visible(owner:1,current:2))
    }
}
