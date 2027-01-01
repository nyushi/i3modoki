import XCTest
import Core

final class ProductTests: XCTestCase {
    func testVersionLabel() {
        var info = ["CFBundleShortVersionString": "1.2.3"]
        XCTAssertEqual(versionLabel(info), "1.2.3")
        info["CFBundleVersion"] = "42"
        XCTAssertEqual(versionLabel(info), "1.2.3 (42)")
        XCTAssertEqual(versionLabel(nil), "dev")
    }

    func testAccessibilityStartupAndPermissionTransitions() {
        var state = AccessibilityStartState()
        XCTAssertEqual(state.launch(autoStart:true,trusted:false), .request)
        XCTAssertTrue(state.startWhenTrusted)
        XCTAssertEqual(state.permissionChanged(trusted:false,active:false), .none)
        XCTAssertEqual(state.permissionChanged(trusted:true,active:false), .start)
        XCTAssertFalse(state.startWhenTrusted)
        XCTAssertEqual(state.permissionChanged(trusted:true,active:true), .none)
        XCTAssertEqual(state.permissionChanged(trusted:false,active:true), .suspendAndRequest)
        XCTAssertEqual(state.permissionChanged(trusted:false,active:false), .none)
        XCTAssertEqual(state.permissionChanged(trusted:true,active:false), .start)
        XCTAssertEqual(state.launch(autoStart:true,trusted:true), .start)
    }

    func testAccessibilityDoesNotStartWhenPausedOrDisabled() {
        var state = AccessibilityStartState()
        XCTAssertEqual(state.launch(autoStart:false,trusted:false), .none)
        XCTAssertEqual(state.permissionChanged(trusted:true,active:false), .none)
        XCTAssertEqual(state.permissionChanged(trusted:false,active:false), .none)
        XCTAssertEqual(state.launch(autoStart:true,trusted:false), .request)
        state.stop()
        XCTAssertFalse(state.startWhenTrusted)
        XCTAssertEqual(state.permissionChanged(trusted:true,active:false), .none)
        XCTAssertEqual(state.launch(autoStart:false,trusted:true), .none)
    }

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

extension ProductTests {
    func testAppWorkspaces() throws {
        XCTAssertTrue(try Settings.load(Data("{}".utf8)).appWorkspaces.isEmpty)
        let json = #"{"appWorkspaces":{"demo":0,"other":9},"floatingApps":["demo"]}"#
        let settings = try Settings.load(Data(json.utf8))
        XCTAssertEqual(settings.appWorkspaces, ["demo": 0, "other": 9])
        XCTAssertEqual(settings.floatingApps, ["demo"])
        for bad in ["-1", "10", "true", "1.5", #""7""#] {
            let data = Data("{\"appWorkspaces\":{\"demo\":\(bad)}}".utf8)
            XCTAssertThrowsError(try Settings.load(data))
        }
    }
}

extension ProductTests {
    func testLaunchPlacementExpiresUntilTermination() {
        var launch = LaunchWorkspaces()
        launch.rules = ["browser": 7, "terminal": 6]
        var spaces = Spaces<Int>()
        spaces.connect([1, 2])
        spaces.select(3)
        XCTAssertNil(launch.take(pid: 10, bundle: nil))
        let initial = launch.take(pid: 10, bundle: "browser")
        spaces.register(1, initialWorkspace: initial)
        spaces.register(2, initialWorkspace: initial)
        XCTAssertEqual(spaces.owner, [1: 7, 2: 7])
        XCTAssertEqual(spaces.current, 3)
        spaces.move(1, to: 8)
        spaces.register(1, initialWorkspace: 7)
        XCTAssertEqual(spaces.owner[1], 8)
        spaces.forget(1)
        spaces.forget(2)
        spaces.register(3, initialWorkspace: launch.take(pid: 10, bundle: "browser"))
        XCTAssertEqual(spaces.owner[3], 3)
        XCTAssertEqual(launch.take(pid: 11, bundle: "terminal"), 6)
        launch.terminated(10)
        XCTAssertEqual(launch.take(pid: 10, bundle: "browser"), 7)
    }
}
