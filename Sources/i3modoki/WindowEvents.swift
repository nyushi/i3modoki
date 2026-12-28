import AppKit
import Core
import ApplicationServices

// All observer callbacks and the window registry live on the main run loop.
final class WindowEvents {
    private let wm: Windows
    private let fixture: pid_t?
    private var observers = [pid_t:AXObserver]()
    private var tokens = [NSObjectProtocol]()
    private var dirty = Set<pid_t>()
    private struct Screen: Equatable {
        let id: UInt32
        let frame, visible: CGRect
    }
    private var recovery = DisplayRecovery<[Screen]>()
    var recovering: Bool { recovery.pending }
    private var wakeUntil = 0.0
    private var earlyRepair: [Screen]?
    private var wakeChecks = [DispatchWorkItem]()
    private var displayWork: DispatchWorkItem?
    private var mouseMonitor: Any?
    private var drag: Windows.Drag?
    private var dragged = false
    private var retry: DispatchWorkItem?
    private var raisePending = false
    private var lastRaise = -Double.infinity

    // Coalesce activation and focus events. Ignore echoes from AXRaise.
    func requestRaise() {
        guard !recovering, fixture == nil, !wm.overviewActive, !raisePending, wm.hasGlobalFloats,
              ProcessInfo.processInfo.systemUptime - lastRaise > 0.035 else { return }
        raisePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.raisePending = false
            guard !self.recovering else { return }
            self.lastRaise = ProcessInfo.processInfo.systemUptime
            self.wm.raiseGlobalFloats()
            self.retry?.cancel()
            let check = DispatchWorkItem { [weak self] in
                guard let self, !self.wm.overviewActive, NSEvent.pressedMouseButtons == 0 else { return }
                self.lastRaise = ProcessInfo.processInfo.systemUptime
                self.wm.raiseGlobalFloats()
            }
            self.retry = check
            DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:check)
        }
    }

    private var stackAudit: Timer?
    private var audit: Timer?
    private var pending: DispatchWorkItem?

    init(_ wm: Windows, fixture: pid_t? = nil) {
        self.wm = wm
        self.fixture = fixture
    }

    func start() {
        guard AXIsProcessTrusted() else { return }
        if let fixture { attach(fixture); return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp]) { [weak self] event in
            guard let self else { return }
            guard !self.recovering, !self.wm.overviewActive else { self.drag = nil; return }
            switch event.type {
            case .leftMouseDown:
                self.dragged = false
                self.drag = event.cgEvent.flatMap { self.wm.beginDrag(at:$0.location) }
            case .leftMouseDragged:
                guard let drag = self.drag, let point = event.cgEvent?.location else { return }
                self.dragged = true
                self.wm.updateDrag(drag,at:point)
            case .leftMouseUp:
                if !self.dragged { self.wm.syncFocus(clicked:true) }
                defer { self.drag = nil; self.dragged = false; self.requestRaise() }
                guard self.dragged, let drag = self.drag, let point = event.cgEvent?.location else {
                    self.wm.cancelPreview()
                    return
                }
                self.wm.updateDrag(drag,at:point,ending:true)
            default: break
            }
        }
        stackAudit = Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { [weak self] _ in
            guard let self, !self.recovering else { return }
            self.wm.checkGlobalStack()
        }
        // Some apps omit AX destroy notifications. Check only managed apps.
        audit = Timer.scheduledTimer(withTimeInterval:1.5,repeats:true) { [weak self] _ in
            guard let self, !self.recovering, !self.wm.arranging, !self.wm.overviewActive, self.pending == nil else { return }
            for w in self.wm.order where self.wm.spaces.visible(self.wm.spaces.owner[w]) {
                var pid: pid_t = 0
                if AXUIElementGetPid(w.ax,&pid) == .success { self.schedule(pid) }
            }
        }
        NotificationCenter.default.addObserver(self,selector:#selector(displayChanged),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            tokens.append(nc.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in
                guard let self else { return }
                Trace.log("display event=\(note.name.rawValue) shown=\(self.wm.spaces.shown)")
                if note.name == NSWorkspace.willSleepNotification || note.name == NSWorkspace.screensDidSleepNotification {
                    self.cancelWakeChecks()
                    self.wakeUntil = 0
                    self.displayWork?.cancel()
                    self.wm.displayTransition = true
                    self.recovery.sleep()
                    self.drag = nil
                    self.dragged = false
                    self.wm.cancelPreview()
                } else {
                    self.wm.displayTransition = true
                    self.cancelWakeChecks()
                    let now = ProcessInfo.processInfo.systemUptime
                    self.wakeUntil = now + 9
                    self.wm.beginWake(until:self.wakeUntil)
                    self.earlyRepair = nil
                    self.recovery.change(at:now,wake:true)
                    self.checkDisplays()
                }
            })
        }
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            tokens.append(nc.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in
                guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier != getpid() else { return }
                let pid = app.processIdentifier
                if note.name == NSWorkspace.didTerminateApplicationNotification {
                    self.detach(pid)
                } else { self.attach(pid) }
                self.schedule(pid)
                self.requestRaise()
            })
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            attach(app.processIdentifier)
        }
    }

    private func cancelWakeChecks() {
        wakeChecks.forEach { $0.cancel() }
        wakeChecks.removeAll()
    }

    private func verifyWake() {
        cancelWakeChecks()
        // Re-read the current verified layout so a subsequent swap or WS
        // switch is never undone by a delayed pre-sleep snapshot.
        for delay in [0.65,1.75,3.5,9.1] {
            let check = DispatchWorkItem { [weak self] in
                guard let self, !self.recovering else { return }
                self.wm.retryWakeTerminals()
                if delay < 9 { self.wm.repairWakeFrames() }
            }
            wakeChecks.append(check)
            DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:check)
        }
    }

    @objc private func displayChanged() {
        wm.displayTransition = true
        recovery.change(at:ProcessInfo.processInfo.systemUptime)
        checkDisplays()
    }

    private func checkDisplays() {
        displayWork?.cancel()
        guard !recovery.sleeping else { return }
        let screens = NSScreen.screens
        let snapshot = screens.compactMap { screen -> Screen? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  !screen.visibleFrame.isEmpty else { return nil }
            return Screen(id:id.uint32Value,frame:screen.frame,visible:screen.visibleFrame)
        }
        let valid = !snapshot.isEmpty && snapshot.count == screens.count &&
            Set(snapshot.map { $0.id }).count == screens.count
        let waking = ProcessInfo.processInfo.systemUptime < wakeUntil
        if waking, valid, !wm.arranging, !wm.overviewActive, snapshot != earlyRepair,
           screens.count == wm.spaces.displays.count {
            earlyRepair = snapshot
            wm.repairWakeFrames()
        }
        if !wm.arranging, !wm.overviewActive,
           recovery.ready(valid ? snapshot : nil, at:ProcessInfo.processInfo.systemUptime,
                          missingDisplay:screens.count < wm.spaces.displays.count) {
            Trace.log("display stable ids=\(snapshot.map { $0.id }) shown=\(wm.spaces.shown)")
            wm.displayTransition = false
            dirty.removeAll()
            wm.scan(quick:true)
            wm.apply(recovering:true)
            if waking { verifyWake() }
            if !wm.arranging { wm.onIdle?() }
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.checkDisplays() }
        displayWork = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:work)
    }

    private func attach(_ pid: pid_t) {
        guard pid > 0, pid != getpid(), observers[pid] == nil else { return }
        var result: AXObserver?
        let code = AXObserverCreate(pid, { observer, element, _, context in
            guard let context else { return }
            let events = Unmanaged<WindowEvents>.fromOpaque(context).takeUnretainedValue()
            events.requestRaise()
            var id: pid_t = 0
            if AXUIElementGetPid(element,&id) == .success { events.schedule(id) }
            else if let owner = events.observers.first(where: { $0.value === observer }) {
                events.schedule(owner.key)
            }
        }, &result)
        guard code == .success, let observer = result else { return }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,0.15)
        var subscribed = false
        for name in [kAXWindowCreatedNotification,kAXUIElementDestroyedNotification,
                     kAXWindowMiniaturizedNotification,kAXWindowDeminiaturizedNotification,
                     kAXFocusedWindowChangedNotification] {
            if AXObserverAddNotification(observer,root,name as CFString,
                                         Unmanaged.passUnretained(self).toOpaque()) == .success {
                subscribed = true
            }
        }
        guard subscribed else { return }
        observers[pid] = observer
        CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
    }

    private func detach(_ pid: pid_t) {
        if let observer = observers.removeValue(forKey:pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
        }
    }

    private func schedule(_ pid: pid_t) {
        guard fixture == nil || fixture == pid else { return }
        dirty.insert(pid)
        if recovering || pending != nil { return }
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.08,execute:work)
    }

    private func flush() {
        pending = nil
        guard !recovering, let first = dirty.first else { return }
        if wm.arranging || wm.overviewActive || (dragged && NSEvent.pressedMouseButtons != 0) { schedule(first); return }
        let pids = dirty
        dirty.removeAll()
        wm.syncFocus()
        let before = wm.order
        wm.scan(quick:true, only:pids)
        if before != wm.order || wm.visibilityChanged() {
            Trace.log("visibility ws=\(wm.spaces.current) before=\(before.count) after=\(wm.order.count)")
            NSLog("window event before=%d after=%d",before.count,wm.order.count)
            wm.apply()
        }
    }

    func beforeSwitch() {
        if let fixture { dirty.insert(fixture) }
        else if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier { dirty.insert(pid) }
        wm.scan(quick:true,only:dirty)
        dirty.removeAll()
    }

    deinit {
        cancelWakeChecks()
        wm.displayTransition = false
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        retry?.cancel()
        stackAudit?.invalidate()
        audit?.invalidate()
        NotificationCenter.default.removeObserver(self)
        displayWork?.cancel()
        pending?.cancel()
        tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        for pid in Array(observers.keys) { detach(pid) }
    }
}
