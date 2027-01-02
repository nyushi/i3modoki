import AppKit
import Carbon
import Core

enum Command {
    case select(Int), send(Int), focus(Direction), move(Direction), toggleFloating, toggleGlobal, overview, cycleDisplay
}

struct Bindings {
    let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                  kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    var directions: [(Int, Direction)] = [
        (kVK_ANSI_H, .left), (kVK_ANSI_J, .down), (kVK_ANSI_K, .up), (kVK_ANSI_L, .right)
    ]
    var primary = cmdKey
    var modified = cmdKey | shiftKey
}

final class Delegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    let windows = Windows()
    private var overview: Overview?
    lazy var events = WindowEvents(windows)
    private var pending = SwitchQueue()
    private var pendingDirection: Int?
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var commands = [Int: Command]()
    var keys = [EventHotKeyRef]()

    private let bundled = Bundle.main.bundleURL.pathExtension == "app"
    private var active = false
    private var restoring = false
    private var readyToQuit = false
    private var accessibilityStart = AccessibilityStartState()
    @MainActor private lazy var accessibilityPermission = AccessibilityPermissionWindow(
        appName:"i3modoki",
        purpose:"Required to tile windows and switch workspaces.")
    private var monitor: Timer?
    private var handler: EventHandlerRef?
    private var registrationFailures = 0
    private var displayKey: EventHotKeyRef?
    private var displayKeyFailed = false

    private func updateDisplayKey() {
        let needed = active && handler != nil && windows.spaces.shown.count > 1
        if !needed {
            if let displayKey { UnregisterEventHotKey(displayKey) }
            displayKey = nil
            displayKeyFailed = false
            commands[500] = nil
        } else if displayKey == nil && !displayKeyFailed {
            let id = EventHotKeyID(signature:0x49334D31,id:500)
            let code = RegisterEventHotKey(UInt32(kVK_Tab),UInt32(optionKey),id,
                                            GetApplicationEventTarget(),0,&displayKey)
            displayKeyFailed = code != noErr || displayKey == nil
            if !displayKeyFailed { commands[500] = .cycleDisplay }
            Trace.log("register option-tab result=\(code)")
        }
    }
    private var message: String?
    private var settingsURL: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("i3modoki.json")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        status.button?.image = MenuBarAppearance.icon()
        status.button?.imagePosition = .imageLeading
        windows.onIdle = { [weak self] in self?.idle() }
        monitor = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in
            guard let self else { return }
            let trusted = AXIsProcessTrusted()
            switch self.accessibilityStart.permissionChanged(trusted:trusted,active:self.active) {
            case .suspendAndRequest:
                self.suspend()
                if self.bundled { self.showAccessibilityPermission() }
            case .start: self.start()
            case .none, .request: break
            }
            self.updateTitle(trusted: trusted)
        }
        updateTitle()
        if !bundled { start(); return }
        let options = try? Settings.load(Data(contentsOf:settingsURL))
        switch accessibilityStart.launch(autoStart:options?.startOnLaunch ?? true,trusted:AXIsProcessTrusted()) {
        case .start: start()
        case .request: showAccessibilityPermission()
        case .none, .suspendAndRequest: break
        }
    }

    private func idle() {
        updateTitle()
        guard active, !events.recovering else { return }
        events.requestRaise()
        events.flushSoon()
        if let n = pending.take() { selectWorkspace(n) }
        else if let key = pendingDirection {
            pendingDirection = nil
            handle(key)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector? = nil) -> NSMenuItem {
            let entry = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            entry.target = self
            return entry
        }
        let version = versionLabel(Bundle.main.infoDictionary)
        let name = Bundle.main.object(forInfoDictionaryKey:"CFBundleName") as? String ?? "i3modoki"
        _ = item("\(name) \(version) · " + (restoring ? "Restoring" : active ? "Running" : "Stopped"))
        if let issue = message ?? windows.lastIssue { _ = item(issue) }
        if displayKeyFailed { _ = item("Could not register ⌥Tab") }
        if registrationFailures > 0 { _ = item("Shortcuts unavailable · \(registrationFailures)") }
        menu.addItem(.separator())
        _ = item("Accessibility…",#selector(requestPermission))
        let trusted = AXIsProcessTrusted()
        if trusted && !active {
            _ = item("Start Tiling",#selector(start))
        } else if trusted {
            let ws = NSMenu()
            let send = NSMenu()
            for n in Array(workspaceNumbers.dropFirst()) + [0] {
                for (sub,action) in [(ws,#selector(selectItem(_:))),(send,#selector(sendItem(_:)))] {
                    let entry = sub.addItem(withTitle:"\(n) · \(windows.counts(n)) \(windows.counts(n) == 1 ? "window" : "windows")",action:action,keyEquivalent:"")
                    entry.target = self
                    entry.tag = n
                    if windows.spaces.current == n { entry.state = .on }
                }
            }
            _ = item("Show All Windows",#selector(showOverview))
            item("Workspaces").submenu = ws
            item("Move Window to Workspace").submenu = send
            menu.addItem(.separator())
            _ = item("Rescan and Tile",#selector(refresh))
            if windows.spaces.shown.count > 1 {
                _ = item("Swap with Next Display    ⌥Tab",#selector(cycleDisplay))
            }
            let mode = windows.focusedMode
            item("Floating",#selector(floating)).state = mode.isFloating ? .on : .off
            item("Global when Floating",#selector(globalMode)).state = mode.isGlobal ? .on : .off
            menu.addItem(.separator())
            _ = item("Pause and Show All Windows",#selector(pause))
        }
        if bundled {
            menu.addItem(.separator())
            addLoginItem(to: menu)
            _ = item("Reveal Settings in Finder", #selector(showSettings))
        }
        _ = item("Restore Original Layout and Quit",#selector(undo))
        _ = item("Show All Windows and Quit",#selector(quit))
    }

    @objc func showSettings() { NSWorkspace.shared.activateFileViewerSelecting([settingsURL]) }
    @objc func selectItem(_ sender:NSMenuItem) { selectWorkspace(sender.tag) }
    @objc func sendItem(_ sender:NSMenuItem) { sendWindow(sender.tag) }
    @objc func requestPermission() { showAccessibilityPermission() }
    private func showAccessibilityPermission() {
        // All current call sites are AppKit delegate/menu callbacks or the main
        // run-loop monitor. Keep the common window isolated from the AX engine.
        MainActor.assumeIsolated { accessibilityPermission.show() }
    }

    private let restartKey = "restartSession.v1"
    private var startedOnce = false

    private func resumeOnce() -> Bool {
        guard bundled, !startedOnce else { return false }
        startedOnce = true
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: restartKey) else { return false }
        defaults.removeObject(forKey: restartKey)
        guard let session = try? PropertyListDecoder().decode(RestartSession.self, from: data) else { return false }
        return windows.resumeAfterRestart(session)
    }

    @objc func start() {
        guard !active, !restoring, AXIsProcessTrusted() else { updateTitle(); return }
        message = nil
        if NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == "AeroSpace" }) {
            message = "Quit AeroSpace before starting"
            updateTitle()
            return
        }
        var options = Settings()
        if bundled && FileManager.default.fileExists(atPath:settingsURL.path) {
            do { options = try Settings.load(Data(contentsOf:settingsURL)) }
            catch { message = "Check i3modoki.json for errors"; updateTitle(); return }
        }
        if bundled { windows.hideApps = options.hideApps }
        windows.launchWorkspaces.rules = options.appWorkspaces
        windows.floatingApps = Set(options.floatingApps)
        var bindings = Bindings()
        switch options.modifier {
        case .command: bindings.primary = cmdKey
        case .option: bindings.primary = optionKey
        case .control: bindings.primary = controlKey
        case .commandOption: bindings.primary = cmdKey | optionKey
        }
        bindings.modified = bindings.primary | shiftKey
        windows.scan()
        let resumed = resumeOnce()
        if !resumed { windows.syncFocus() }
        windows.recoverTrial()
        active = true
        overview = Overview(windows) { [weak self] in
            self?.updateTitle()
            self?.events.flushSoon()
        }
        events.onActivity = { [weak self] in self?.overview?.noteActivity() }
        events.onDisplaySleep = { [weak self] sleeping in self?.overview?.setSleeping(sleeping) }
        events.start()
        install(bindings)
        if bundled || CommandLine.arguments.contains("--balance") {
            windows.apply()
            if resumed { windows.returnFocus() }
        }
        updateTitle()
    }

    private func suspend() {
        windows.cancelConcealChecks()
        windows.cancelStackChecks()
        windows.cancelPreview()
        active = false
        updateDisplayKey()
        overview = nil
        windows.overviewActive = false
        pendingDirection = nil
        _ = pending.take()
        keys.forEach { UnregisterEventHotKey($0) }
        keys.removeAll()
        commands.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        registrationFailures = 0
        events = WindowEvents(windows)
    }

    private var restoreOnExit = false
    @objc func pause() {
        accessibilityStart.stop()
        suspend()
        restoring = true
        updateTitle()
        windows.restoreSession(original:false) { ok in
            self.restoring = false
            if !ok { self.message = "Some windows could not be restored" }
            self.updateTitle()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if readyToQuit { return .terminateNow }
        if restoring { return .terminateCancel }
        let original = restoreOnExit
        restoreOnExit = false
        accessibilityStart.stop()
        suspend()
        restoring = true
        updateTitle()
        func restore() {
            if windows.arranging {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.05,execute:restore)
                return
            }
            let snapshot = bundled && startedOnce && !original ? windows.restartSnapshot() : nil
            windows.restoreSession(original:original) { ok in
                if !ok {
                    let alert = NSAlert()
                    alert.messageText = "Some windows could not be restored"
                    alert.informativeText = "Reopen the windows from the Dock or cancel to stay paused."
                    alert.addButton(withTitle:"Cancel")
                    alert.addButton(withTitle:"Quit Anyway")
                    if alert.runModal() != .alertSecondButtonReturn {
                        self.restoring = false
                        self.updateTitle()
                        sender.reply(toApplicationShouldTerminate:false)
                        return
                    }
                }
                // Commit only after shutdown is confirmed. Cancelling must not
                // leave a stale session for a subsequent launch.
                if self.bundled && (self.startedOnce || original) {
                    let data = snapshot.flatMap { try? PropertyListEncoder().encode($0) }
                    UserDefaults.standard.set(data, forKey: self.restartKey)
                }
                self.readyToQuit = true
                sender.reply(toApplicationShouldTerminate:true)
            }
        }
        restore()
        return .terminateLater
    }

    func updateTitle(trusted: Bool = AXIsProcessTrusted()) {
        updateDisplayKey()
        let issue = message ?? windows.lastIssue
        let presentation = MenuBarStatus(trusted: trusted, restoring: restoring,
            overview: windows.overviewActive, active: active, workspaceNumbers: windows.spaces.menuNumbers,
            warning: issue != nil || displayKeyFailed || registrationFailures > 0)
        let tip = issue ?? (!trusted ? "Accessibility access required" : nil) ?? (active && trusted ? windows.displaySummary : nil) ?? (Bundle.main.infoDictionary?["CFBundleName"] as? String)
        if let button = status.button {
            let title = MenuBarAppearance.title(presentation, current: windows.spaces.current,
                                                 hasIcon: button.image != nil)
            if button.attributedTitle != title { button.attributedTitle = title }
            if button.toolTip != tip { button.toolTip = tip }
            if button.accessibilityLabel() != presentation.accessibilityLabel {
                button.setAccessibilityLabel(presentation.accessibilityLabel)
            }
            if button.accessibilityHelp() != tip { button.setAccessibilityHelp(tip) }
        }
    }
    @objc func showOverview() { overview?.open() }
    @objc func cycleDisplay() {
        guard windows.spaces.shown.count > 1 else { return }
        windows.syncFocus()
        windows.rememberFocus()
        events.beforeSwitch()
        windows.cycleDisplay()
        updateTitle()
    }
    @objc func undo() { restoreOnExit = true; NSApp.terminate(nil) }
    @objc func refresh() { windows.scan(); windows.apply(); updateTitle() }
    @objc func floating() { windows.toggleMode(windows.focused,global:false) }
    @objc func globalMode() { windows.toggleMode(windows.focused,global:true) }
    @objc func quit() { restoreOnExit = false; NSApp.terminate(nil) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        !restoring && !windows.arranging &&
            ((!events.recovering && !windows.overviewActive) || menuItem.action == #selector(quit))
    }

    private func selectWorkspace(_ n: Int) {
        windows.syncFocus()
        if n == windows.spaces.current {
            windows.indicateSwitch(from: windows.spaces)
            return
        }
        windows.rememberFocus()
        let start = ProcessInfo.processInfo.systemUptime
        events.beforeSwitch()
        let scanned = ProcessInfo.processInfo.systemUptime
        let alreadyShown = windows.spaces.visible(n)
        let previous = windows.spaces
        windows.spaces.select(n)
        Trace.log("select ws=\(n) displays=\(windows.spaces.displays) before=\(previous.shown) after=\(windows.spaces.shown) index=\(windows.spaces.focusedIndex)")
        updateTitle()
        if !alreadyShown { windows.apply(switching: true) }
        windows.returnFocus()
        windows.indicateSwitch(from: previous)
        NSLog("switch workspace=%d scan_ms=%.1f dispatch_ms=%.1f pendingLayout=%d", n,
              (scanned-start)*1000, (ProcessInfo.processInfo.systemUptime-start)*1000,
              windows.arranging ? 1 : 0)
    }

    private func sendWindow(_ n: Int) {
        windows.syncFocus()
        guard let focus = windows.focused, n != windows.spaces.current else { return }
        windows.discoverFocus(focus)
        events.beforeSwitch()
        guard windows.spaces.owner[focus] == windows.spaces.current else { return }
        Trace.log("assign id=\(CFHash(focus.ax)) from=\(windows.spaces.current) to=\(n)")
        windows.spaces.move(focus,to:n)
        windows.apply()
        windows.returnFocus()
    }

    func handle(_ id: Int) {
        guard active else { return }
        events.noteActivity()
        guard AXIsProcessTrusted() else { updateTitle(); return }
        guard !windows.overviewActive, let command = commands[id] else { return }
        if events.recovering {
            _ = pending.take()
            pendingDirection = id
            return
        }
        windows.cancelPreview()
        windows.syncFocus()
        Trace.log("command=\(command) ws=\(windows.spaces.current) busy=\(windows.arranging)")
        if windows.arranging {
            switch command {
            case .select(let n):
                pendingDirection = nil
                pending.request(n)
            case .focus, .move, .toggleFloating, .toggleGlobal, .cycleDisplay:
                _ = pending.take()
                pendingDirection = id
            case .send, .overview: break
            }
            return
        }
        if case .select(let n) = command { selectWorkspace(n); return }
        let start = ProcessInfo.processInfo.systemUptime
        let focus = windows.focused
        windows.discoverFocus(focus)
        switch command {
        case .cycleDisplay: cycleDisplay()
        case .overview: showOverview()
        case .toggleFloating: windows.toggleMode(focus,global:false)
        case .toggleGlobal: windows.toggleMode(focus,global:true)
        case .select: return
        case .send(let n):
            sendWindow(n)
        case .focus(let d): windows.navigate(from: focus, toward: d, moving: false)
        case .move(let d): windows.navigate(from: focus, toward: d, moving: true)
        }
        events.requestRaise()
        NSLog("command %@ dispatch_ms=%.1f", String(describing:command),
              (ProcessInfo.processInfo.systemUptime-start)*1000)
        updateTitle()
    }

    func install(_ bindings: Bindings) {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var key = EventHotKeyID()
            let code = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                         EventParamType(typeEventHotKeyID), nil,
                                         MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard code == noErr, key.signature == 0x49334D31, let context else {
                return OSStatus(eventNotHandledErr)
            }
            Unmanaged<Delegate>.fromOpaque(context).takeUnretainedValue().handle(Int(key.id))
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { message = "Could not register keyboard shortcuts"; NSLog("Handler error %d", result); return }
        func register(_ key: Int, _ modifiers: Int, _ command: Command) {
            let number = commands.count + 1
            let id = EventHotKeyID(signature: 0x49334D31, id: UInt32(number))
            var ref: EventHotKeyRef?
            let err = RegisterEventHotKey(UInt32(key), UInt32(modifiers), id,
                                          GetApplicationEventTarget(), 0, &ref)
            guard let ref, err == noErr else {
                registrationFailures += 1
                NSLog("Hotkey %@ key=%d modifiers=%d registration error %d",
                      String(describing: command), key, modifiers, err)
                return
            }
            commands[number] = command
            keys.append(ref)
        }

        register(kVK_ANSI_E, bindings.modified, .overview)
        register(kVK_Space, bindings.modified, .toggleFloating)
        register(kVK_ANSI_G, bindings.primary, .toggleGlobal)
        for (number, key) in zip(workspaceNumbers, bindings.digits) {
            register(key, bindings.primary, .select(number))
            register(key, bindings.modified, .send(number))
        }
        for (key, direction) in bindings.directions {
            register(key, bindings.primary, .focus(direction))
            register(key, bindings.modified, .move(direction))
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let displayKey { UnregisterEventHotKey(displayKey) }
        keys.forEach { UnregisterEventHotKey($0) }
        windows.restoreAll()
    }
}

#if DEBUG
labEntry()
#endif
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if Bundle.main.bundleURL.pathExtension == "app",
   let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier:id).contains(where: {
       $0.processIdentifier != getpid() && !$0.isTerminated
   }) {
    exit(0)
}
let delegate = Delegate()
app.delegate = delegate
app.run()
