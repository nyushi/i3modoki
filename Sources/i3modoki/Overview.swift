import AppKit
import ApplicationServices
import Core

// Probe the public AX tree off the main thread. Missing/slow AX replies
// must not be treated as a user selecting a window.
final class Overview {
    private var state = OverviewState()
    private var timer: Timer?
    private var probing = false
    private var sleeping = false
    private var polling = OverviewPollingPolicy(at: ProcessInfo.processInfo.systemUptime)
    private var generation = 0
    private var hosts = [NSRunningApplication]()
    private var nextRefresh = 0.0
    private let wm: Windows
    private let changed: () -> Void
    var active: Bool { state.active }
    init(_ wm: Windows, changed: @escaping () -> Void) {
        self.wm = wm
        self.changed = changed
        schedulePoll()
    }

    deinit { timer?.invalidate() }

    private func schedulePoll() {
        timer?.invalidate()
        timer = nil
        guard let delay = polling.delay(at:ProcessInfo.processInfo.systemUptime,active:active,sleeping:sleeping) else { return }
        timer = Timer.scheduledTimer(withTimeInterval:delay,repeats:false) { [weak self] _ in
            guard let self else { return }
            self.poll()
            self.schedulePoll()
        }
        timer?.tolerance = delay == 0.15 ? 0.01 : 0.03
    }

    func noteActivity() {
        polling.activity(at:ProcessInfo.processInfo.systemUptime)
        // A burst must move the next probe earlier, not postpone it on every event.
        if !sleeping, let timer, timer.fireDate.timeIntervalSinceNow > 0.15 {
            timer.fireDate = Date(timeIntervalSinceNow:0.15)
        }
    }

    func setSleeping(_ value: Bool) {
        guard sleeping != value else { return }
        sleeping = value
        generation += 1 // Ignore any probe started before display sleep/wake.
        if !value { noteActivity() }
        schedulePoll()
    }

    private static func detect(_ ids: [pid_t]) -> Bool? {
        var readAny = false
        for pid in ids {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app,0.08)
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app,kAXChildrenAttribute as CFString,&children) == .success,
                  let items = children as? [AXUIElement] else { continue }
            readAny = true
            for item in items {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item,kAXIdentifierAttribute as CFString,&value) == .success,
                      let id = value as? String else { continue }
                if id == "mc.display" { return true }
                if id == "mc" {
                    var nested: CFTypeRef?
                    if AXUIElementCopyAttributeValue(item,kAXChildrenAttribute as CFString,&nested) == .success,
                       let group = nested as? [AXUIElement], !group.isEmpty { return true }
                }
            }
        }
        return readAny ? false : nil
    }

    private func poll() {
        guard !sleeping, !probing, !wm.arranging else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextRefresh || hosts.contains(where: { $0.isTerminated }) {
            nextRefresh = now + 10
            hosts = NSWorkspace.shared.runningApplications.filter {
                $0.bundleIdentifier == "com.apple.dock" || $0.bundleIdentifier == "com.apple.WindowManager" ||
                $0.executableURL?.lastPathComponent == "WindowManager"
            }
        }
        let ids = hosts.map(\.processIdentifier)
        probing = true
        let token = generation
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let result = Self.detect(ids)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.probing = false
                if token == self.generation && !self.sleeping && !self.wm.arranging { self.update(result) }
            }
        }
    }

    func open() {
        guard !active, !wm.arranging else { return }
        generation += 1
        noteActivity()
        update(nil,requested:true)
        let url = URL(fileURLWithPath:"/System/Applications/Mission Control.app")
        NSWorkspace.shared.openApplication(at:url,configuration:.init()) { _,error in
            if let error { Trace.log("overview launch failed code=\((error as NSError).code)") }
        }
    }

    private func update(_ detected: Bool?, requested: Bool = false) {
        let action = state.update(detected,at:ProcessInfo.processInfo.systemUptime,requested:requested)
        switch action {
        case .none: return
        case .reveal:
            wm.overviewActive = true
            wm.rememberFocus()
            wm.restoreAll()
            Trace.log("overview begin ws=\(wm.spaces.current) requested=\(requested)")
        case .finish, .cancel:
            wm.overviewActive = false
            wm.finishOverview(selected:action == .finish ? wm.focused : nil)
        }
        changed()
    }
}
