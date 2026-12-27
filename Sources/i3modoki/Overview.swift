import AppKit
import ApplicationServices
import Core

// Probe the public AX tree off the main thread. Missing/slow AX replies
// must not be treated as a user selecting a window.
final class Overview {
    private var state = OverviewState()
    private var timer: Timer?
    private var probing = false
    private var generation = 0
    private var hosts = [NSRunningApplication]()
    private var nextRefresh = 0.0
    private let wm: Windows
    private let changed: () -> Void
    var active: Bool { state.active }
    init(_ wm: Windows, changed: @escaping () -> Void) {
        self.wm = wm
        self.changed = changed
        timer = Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { [weak self] _ in self?.poll() }
    }

    deinit { timer?.invalidate() }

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
        guard !probing, !wm.arranging else { return }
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
                if token == self.generation && !self.wm.arranging { self.update(result) }
            }
        }
    }

    func open() {
        guard !active, !wm.arranging else { return }
        generation += 1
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
