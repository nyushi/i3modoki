import AppKit
import ApplicationServices
import Core

final class Windows {
    typealias Mode = WindowMode
    var spaces = Spaces<Window>()
    private var modes = [Window:Mode]()
    private var saved = [Window:CGPoint]()
    private(set) var order = [Window]()
    private let fixturePID: pid_t?
    init(fixturePID: pid_t? = nil) { self.fixturePID = fixturePID }

    private var firstScan = true
    private var emptySelection: Int?
    private var screensInOrder: [NSScreen] {
        let screens = NSScreen.screens
        return Array(screens.prefix(1)) + screens.dropFirst().sorted {
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            return $0.frame.maxY > $1.frame.maxY
        }
    }

    private func displayIDs(_ screens: [NSScreen]) -> [UInt32] {
        screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
    }

    private func configure(_ screens: [NSScreen]) {
        let ids = displayIDs(screens)
        if ids.count == screens.count { spaces.connect(ids) }
    }

    private let indicator = WorkspaceIndicator()

    var displaySummary: String? {
        let screens = screensInOrder
        guard screens.count > 1, displayIDs(screens) == spaces.displays else { return nil }
        return zip(screens, spaces.shown).map { screen, n in
            "\(screen.localizedName)  ·  WS \(n)" + (spaces.current == n ? " ✓" : "")
        }.joined(separator: "\n")
    }

    func indicateSwitch(from previous: Spaces<Window>) {
        indicator.clear()
        let screens = screensInOrder
        guard displayIDs(screens) == spaces.displays, screens.count == spaces.shown.count else { return }
        for i in spaces.indicatorIndices(after: previous) {
            indicator.show(spaces.shown[i], on: screens[i])
        }
    }

    func syncFocus(clicked: Bool = false) {
        guard spaces.shown.count > 1, !overviewActive, !arranging, let w = focused else { return }
        if !clicked && emptySelection == spaces.current && spaces.owner[w] != spaces.current { return }
        emptySelection = nil
        guard !modes[w,default:.tiled].showsEverywhere,
              let n = spaces.owner[w], spaces.visible(n) else { return }
        spaces.select(n)
        history.remember(w,on:n)
    }

    private var lastVisible = Set<Window>()
    private var missing = [Window:Int]()
    private var measuredLimits = [Window:Limit]()

    func visibilityChanged() -> Bool {
        for w in order where spaces.visible(spaces.owner[w]) && !modes[w,default:.tiled].isFloating {
            let wasVisible = lastVisible.contains(w)
            let visible = (missing[w] ?? 0) < 2 && !w.hidden && w.available && (wasVisible || w.canTile)
            if visible != lastVisible.contains(w) { return true }
        }
        return false
    }

    private var slots = [Window:Rect]()
    private var verified = VerifiedLayouts<Window>()
    private var adjusted = VerifiedLayouts<Window>()
    var onIdle: (() -> Void)?
    var launchWorkspaces = LaunchWorkspaces()
    var floatingApps = Set<String>()
    var lastIssue: String?
    private var history = FocusHistory<Window>()
    private var focusGeneration = 0

    private func visibleTiles(in n: Int) -> [Window] {
        order.filter { lastVisible.contains($0) && spaces.owner[$0] == n }
    }

    func counts(_ n: Int) -> Int {
        order.filter { spaces.owner[$0] == n && modes[$0,default:.tiled] == .tiled }.count
    }

    func rememberFocus() {
        guard let w = focused, spaces.owner[w] == spaces.current,
              !modes[w,default:.tiled].isFloating else { return }
        history.remember(w,on:spaces.current)
    }

    func returnFocus() {
        focusGeneration += 1
        let ticket = focusGeneration
        let n = spaces.current
        emptySelection = nil
        if spaces.shown.count > 1 && !order.contains(where: { spaces.owner[$0] == n && lastVisible.contains($0) }) {
            emptySelection = n
        }
        func attempt(_ remaining: Int) {
            guard ticket == focusGeneration, n == spaces.current else { return }
            // apply() just validated these tiles. Avoid serial AX queries for
            // every window while restored apps may cover the global floats.
            var candidates = visibleTiles(in: n)
            if candidates.isEmpty {
                candidates = order.filter { spaces.owner[$0] == n && modes[$0,default:.tiled].isFloating &&
                    !modes[$0,default:.tiled].isGlobal && eligible($0,tiledOnly:false) }
            }
            let globals = remaining == 3 && !switchGlobals.isEmpty ? switchGlobals : visibleGlobals()
            if let target = history.pick(on:n,among:candidates) {
                emptySelection = nil
                if focused != target {
                    target.focus()
                    raisePrepared(globals, reason:"focus")
                }
            } else if remaining > 0 && counts(n) > 0 {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.06) { attempt(remaining-1) }
            }
        }
        attempt(3)
        if raiseFloating() { raisePrepared(switchGlobals, reason:"localFloat") }
        switchGlobals.removeAll()
        if hasGlobalFloats {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.16) { [weak self] in
                guard let self, self.focusGeneration == ticket else { return }
                self.checkGlobalStack()
            }
        }
    }

    private struct Terminal {
        let identifier: String?
    }
    private var terminals = [Window:Terminal]()
    private var wakeEnds = 0.0
    private var awaitingTerminals = Set<Window>()

    func beginWake(until deadline: Double) {
        wakeEnds = deadline
        awaitingTerminals = Set(terminals.keys)
    }

    func retryWakeTerminals() {
        let pids = Set(awaitingTerminals.map(\.pid))
        guard !pids.isEmpty, !arranging, !overviewActive, !displayTransition,
              NSEvent.pressedMouseButtons == 0 else { return }
        let before = order
        scan(quick:true,only:pids)
        if before != order || visibilityChanged() { apply(recovering:true) }
    }

    private func reconnectTerminals(pid: pid_t, listed: Set<Window>) {
        guard ProcessInfo.processInfo.systemUptime < wakeEnds else { return }
        awaitingTerminals.subtract(listed)
        let old = order.filter { w in
            guard awaitingTerminals.contains(w), w.pid == pid else { return false }
            var role: CFTypeRef?
            return AXUIElementCopyAttributeValue(w.ax,kAXRoleAttribute as CFString,&role) == .invalidUIElement
        }
        guard !old.isEmpty else { return }
        let new = listed.filter { spaces.owner[$0] == nil &&
            readAX($0.ax,kAXSubroleAttribute) as? String == kAXStandardWindowSubrole }
        let incoming = Array(new)
        let previous = old.map { w in
            WakeIdentity(terminals[w]?.identifier,spaces.owner[w].flatMap { verified.frame($0,for:w) } ?? slots[w])
        }
        let replacements = incoming.map { WakeIdentity(readAX($0.ax,kAXIdentifierAttribute) as? String,$0.frame) }
        for (i,j) in WakeIdentity.matches(old:previous,new:replacements) {
            let w = old[i], next = incoming[j]
            guard let n = spaces.owner[w], let index = order.firstIndex(of:w) else { continue }
            order[index] = next
            spaces.forget(w)
            spaces.register(next)
            spaces.move(next,to:n)
            verified.replace(w,with:next)
            adjusted.replace(w,with:next)
            history.replace(w,with:next)
            modes[next] = modes.removeValue(forKey:w)
            baseline[next] = baseline.removeValue(forKey:w)
            saved[next] = saved.removeValue(forKey:w)
            slots[next] = slots.removeValue(forKey:w)
            measuredLimits[next] = measuredLimits.removeValue(forKey:w)
            missing[w] = nil
            unsafePairs.remove(w)
            if lastVisible.remove(w) != nil { lastVisible.insert(next) }
            awaitingTerminals.remove(w)
            terminals[w] = nil
            terminals[next] = Terminal(identifier: replacements[j].identifier)
            Trace.log("wake rebind iTerm old=\(CFHash(w.ax)) new=\(CFHash(next.ax)) ws=\(n)")
        }
    }

    // Only probe newly discovered Chrome windows. Never inspect a URL,
    // tab name, meeting title or any of the window's content.
    private var chromePanels = Set<Window>()

    func applicationTerminated(_ pid: pid_t) {
        launchWorkspaces.terminated(pid)
        chromePanels = chromePanels.filter { $0.pid != pid }
        // Do not discard an entry for a newer process which reused the PID.
        if let hidden = hiddenByUs[pid], hidden.isTerminated {
            hiddenByUs[pid] = nil
            revealing.remove(pid)
        }
    }

    private func chromePanel(_ w: Window, stack: WindowStack = WindowStack()) -> Bool {
        if chromePanels.contains(w) { return true }
        let layer = stack.layer(of: w)
        func enabled(_ key: String) -> Bool? {
            guard let value = readAX(w.ax,key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return readAX(value as! AXUIElement,kAXEnabledAttribute) as? Bool
        }
        let minimize = enabled(kAXMinimizeButtonAttribute)
        let zoom = enabled(kAXZoomButtonAttribute)
        let close = enabled(kAXCloseButtonAttribute)
        let excluded = ChromePanel.excluded(layer:layer,minimize:minimize,zoom:zoom,close:close)
        Trace.log("chrome id=\(CFHash(w.ax)) layer=\(String(describing:layer)) minimize=\(String(describing:minimize)) zoom=\(String(describing:zoom)) close=\(String(describing:close)) excluded=\(excluded)")
        if excluded { chromePanels.insert(w) }
        return excluded
    }

    private func register(_ w: Window, bundle: String?, initialWorkspace: Int?) {
        guard spaces.owner[w] == nil else { return }
        spaces.register(w, initialWorkspace: initialWorkspace)
        order.append(w)
        if bundle == "com.googlecode.iterm2" {
            terminals[w] = Terminal(identifier: readAX(w.ax, kAXIdentifierAttribute) as? String)
        }
        if let bundle, floatingApps.contains(bundle) { modes[w] = .floating }
        Trace.log("register app=\(bundle ?? "?") id=\(CFHash(w.ax)) initialWS=\(initialWorkspace ?? spaces.current)")
    }

    func discoverFocus(_ focus: Window?) {
        guard let w = focus, spaces.owner[w] == nil,
              readAX(w.ax, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { return }
        let app = NSRunningApplication(processIdentifier: w.pid)
        if let app, app.bundleIdentifier == "com.google.Chrome",
           chromePanel(w) { return }
        if let app, app.bundleIdentifier == "com.googlecode.iterm2",
           ProcessInfo.processInfo.systemUptime < wakeEnds {
            scan(quick:true,only:[app.processIdentifier])
        }
        guard spaces.owner[w] == nil else { return }
        let initial = launchWorkspaces.take(pid: w.pid, bundle: app?.bundleIdentifier)
        register(w, bundle: app?.bundleIdentifier, initialWorkspace: initial)
    }

    func scan(quick: Bool = false, only: Set<pid_t>? = nil) {
        guard AXIsProcessTrusted() else { NSLog("Accessibility permission required"); return }
        let startup = firstScan
        firstScan = false
        var startupAreas = [Rect]()
        if startup {
            let screens = screensInOrder
            configure(screens)
            let top = screens.first?.frame.maxY ?? 0
            startupAreas = screens.map { screen in
                let f = screen.frame
                return Rect(Int(f.minX), Int(top - f.maxY), Int(f.width), Int(f.height))
            }
        }
        if !quick {
            for screen in NSScreen.screens {
                NSLog("display %@ visible=%@", screen.localizedName, NSStringFromRect(screen.visibleFrame))
            }
        }
        let stack = WindowStack()
        var reported = Set<Window>()
        let apps = only.map { $0.compactMap { NSRunningApplication(processIdentifier:$0) } }
            ?? NSWorkspace.shared.runningApplications
        // Reconnection can replace a terminal in place. Keep indices so the
        // missing-window check sees the replacement, not its old AX handle.
        let indicesByPID = Dictionary(grouping: order.indices) { order[$0].pid }
        for app in apps where app.processIdentifier != getpid() {
            if let fixturePID, fixturePID != app.processIdentifier { continue }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.3)
            guard let list = readAX(root, kAXWindowsAttribute) as? [AnyObject] else { continue }
            let windows = list.compactMap { item -> Window? in
                guard CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
                return Window(ax: item as! AXUIElement, app: app)
            }
            let listed = Set(windows)
            reported.formUnion(listed)
            if app.bundleIdentifier == "com.google.Chrome" {
                chromePanels = chromePanels.filter { $0.pid != app.processIdentifier || listed.contains($0) }
            }
            if app.bundleIdentifier == "com.googlecode.iterm2" {
                reconnectTerminals(pid:app.processIdentifier,listed:listed)
            }
            for index in indicesByPID[app.processIdentifier] ?? [] {
                let w = order[index]
                if listed.contains(w) { missing[w] = nil }
                else if !app.isHidden && saved[w] == nil {
                    missing[w] = min(2,(missing[w] ?? 0)+1)
                }
            }
            // Consume once per initial batch, only after a manageable window
            // passes filtering. Empty scans and PiP panels must not count.
            lazy var launch = launchWorkspaces.take(pid: app.processIdentifier, bundle: app.bundleIdentifier)
            for w in windows {
                let ax = w.ax
                if quick && spaces.owner[w] != nil { continue }
                if spaces.owner[w] == nil, app.bundleIdentifier == "com.google.Chrome",
                   chromePanel(w, stack: stack) { continue }
                guard readAX(ax, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { continue }
                if spaces.owner[w] == nil {
                    var initial = launch
                    if initial == nil, startup, spaces.shown.count > 1,
                       let i = w.frame?.screen(in: startupAreas), spaces.shown.indices.contains(i) {
                        initial = spaces.shown[i]
                    }
                    register(w, bundle: app.bundleIdentifier, initialWorkspace: initial)
                }
                if quick { continue }
                NSLog("%@ pid=%d window=%lu workspace=%d frame=%@ writable=%d", app.localizedName ?? "?",
                      app.processIdentifier, CFHash(ax), spaces.owner[w]!, String(describing: w.frame), w.canTile ? 1 : 0)
            }
        }
        // A missing app response alone does not mean a parked window closed.
        order.removeAll { w in
            // A role query during app restoration can disagree with AXWindows.
            // Keep the existing assignment until the window disappears from it.
            if !w.application.isTerminated {
                if reported.contains(w) { return false }
                if awaitingTerminals.contains(w), ProcessInfo.processInfo.systemUptime < wakeEnds { return false }
                if let only, !only.contains(w.pid) { return false }
                var role: CFTypeRef?
                guard AXUIElementCopyAttributeValue(w.ax, kAXRoleAttribute as CFString, &role) == .invalidUIElement else { return false }
            }
            missing[w] = nil
            measuredLimits[w] = nil
            slots[w] = nil
            Trace.log("forget invalidAX id=\(CFHash(w.ax)) owner=\(String(describing:spaces.owner[w])) shown=\(spaces.shown)")
            terminals[w] = nil
            awaitingTerminals.remove(w)
            verified.forget(w)
            adjusted.forget(w)
            history.forget(w)
            lastVisible.remove(w)
            switchGlobals.removeAll { $0 == w }
            spaces.forget(w)
            saved[w] = nil
            modes[w] = nil
            baseline[w] = nil
            unsafePairs.remove(w)
            return true
        }
    }

    var focused: Window? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let ax = readAX(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute),
              CFGetTypeID(ax) == AXUIElementGetTypeID() else { return nil }
        return Window(ax: ax as! AXUIElement, app: app)
    }

    var focusedMode: Mode { focused.flatMap { modes[$0] } ?? .tiled }

    func toggleMode(_ window: Window?, global: Bool) {
        guard let w = window else { return }
        discoverFocus(w)
        guard spaces.owner[w] != nil else { return }
        let old = modes[w,default:.tiled]
        var mode = old
        if global { mode.isGlobal.toggle() } else { mode.isFloating.toggle() }
        if old.showsEverywhere && !mode.showsEverywhere {
            spaces.move(w,to:spaces.current)
        }
        modes[w] = mode
        Trace.log("mode id=\(CFHash(w.ax)) ws=\(spaces.current) old=\(old) new=\(mode)")
        guard old.isFloating != mode.isFloating else { return }
        focusGeneration += 1
        apply(centerFloat:mode.isFloating ? w : nil)
        if mode.isFloating { w.focus() }
    }

    var hasGlobalFloats: Bool { modes.values.contains { $0.showsEverywhere } }

    var overviewActive = false {
        didSet { focusGeneration += 1 }
    }

    func finishOverview(selected: Window?) {
        let previous = spaces.current
        scan(quick:true)
        if let selected, !modes[selected,default:.tiled].showsEverywhere,
           let n = spaces.owner[selected] {
            spaces.select(n)
            history.remember(selected,on:n)
        }
        Trace.log("overview end from=\(previous) to=\(spaces.current) selected=\(selected.map { CFHash($0.ax) } ?? 0)")
        apply(switching:true)
        if let selected, spaces.owner[selected] != nil {
            if focused != selected { selected.focus() }
            raiseGlobalFloats()
        } else { returnFocus() }
    }

    struct Drag {
        let workspace: Int
        let source: Window
        let targets: [Window]
        let layout: HoverTiles
        let nearEdge: Bool
        let startX, startY: Int
    }

    private var resizePreview = [Window:Rect]()
    private var lastResizeRead = -Double.infinity
    private var dropHover: (window: Window, zone: DropZone)?
    private lazy var dropPreview = DropPreview()

    func cancelPreview() {
        if dropHover != nil {
            dropHover = nil
            dropPreview.hide()
        }
        let changed = resizePreview
        resizePreview.removeAll()
        for (w,r) in changed where !displayTransition && w.frame != r { w.place(r) }
    }

    func beginDrag(at point: CGPoint) -> Drag? {
        cancelPreview()
        guard !arranging, !overviewActive else { return nil }
        if spaces.shown.count > 1, let clicked = lastVisible.first(where: { w in
            guard let n = spaces.owner[w] else { return false }
            return verified.frame(n,for:w)?.hit(x:Int(floor(point.x)),y:Int(floor(point.y))) == true
        }), let n = spaces.owner[clicked], spaces.visible(n) {
            emptySelection = nil
            spaces.select(n)
        }
        let n = spaces.current
        var tiles: [(Window,Rect)] = order.compactMap { w in
            guard lastVisible.contains(w), !modes[w,default:.tiled].isFloating,
                  spaces.owner[w] == n, let r = verified.frame(n,for:w) else { return nil }
            return (w,r)
        }
        guard let i = tiles.firstIndex(where: {
            $0.1.hit(x:Int(floor(point.x)),y:Int(floor(point.y)))
        }) else { return nil }
        let (source,origin) = tiles.remove(at:i)
        let x = Int(point.x), y = Int(point.y)
        let edge = min(x-origin.x,origin.x+origin.width-x,y-origin.y,origin.y+origin.height-y) <= 12
        lastResizeRead = -Double.infinity
        return Drag(workspace:n,source:source,targets:tiles.map { $0.0 },
                    layout:HoverTiles(origin:origin,tiles:tiles.map { $0.1 }),nearEdge:edge,startX:x,startY:y)
    }

    private func resizeTiles(source: Window, original: Rect, actual: Rect, ending: Bool) {
        let n = spaces.current
        let group = visibleTiles(in: n)
        let frames = group.compactMap { verified.frame(n,for:$0) }
        guard let index = group.firstIndex(of:source), frames.count == group.count else {
            cancelPreview()
            return
        }
        let cells = group.indices.map { slots[group[$0]] ?? frames[$0] }
        let limits = group.map { measuredLimits[$0] ?? Limit(width:160,height:100) }
        let targets = resizedTiles(cells,source:index,before:original,after:actual,minimums:limits)
        let affected = group.indices.filter { $0 == index || cells[$0] != targets[$0] || resizePreview[group[$0]] != nil }
        if !ending {
            for i in affected where i != index {
                let w = group[i]
                let target = targets[i]
                guard let f = w.frame, f != target else { continue }
                resizePreview[w] = frames[i]
                w.withAnimationSuppressed { ready in
                    w.writeFrame(target,steps:ready ? target.frameSteps(from:f) : target.placement(from:f))
                }
            }
            return
        }
        resizePreview.removeAll()
        commitTiles(n,group:group,frames:frames,targets:targets,affected:affected)
    }

    private func commitTiles(_ n: Int, group: [Window], frames: [Rect], targets: [Rect],
                             affected: [Int], tree: SplitTree? = nil,
                             edge: (Int,Direction,[Rect])? = nil, swap: (Int,Int)? = nil) {
        arranging = true
        let area = verified.area(n,ids:group)
        var limits = group.map { measuredLimits[$0] ?? Limit(width:160,height:100) }
        let initialLimits = limits
        func finish() {
            self.arranging = false
            self.onIdle?()
        }
        func attempt(_ proposed: [Rect], _ indices: [Int], _ pass: Int) {
            let plan = indices.map { (group[$0],proposed[$0]) }
            self.placeTiles(plan) { _ in
                guard !self.displayTransition, !self.overviewActive, self.spaces.current == n else {
                    finish()
                    return
                }
                var settled = frames
                var valid = true
                var readable = true
                for i in indices {
                    let target = proposed[i]
                    guard let f = group[i].frame else {
                        Trace.log("resize unreadable id=\(CFHash(group[i].ax)) pass=\(pass)")
                        readable = false
                        valid = false
                        continue
                    }
                    settled[i] = f
                    if target.filled(by:f) || target.fitsGrid(f) { continue }
                    Trace.log("resize mismatch pass=\(pass) id=\(CFHash(group[i].ax)) target=\(target) actual=\(f)")
                    // After a second write, accept a size-capped app only if it
                    // is anchored inside its slot and cannot cover neighbours.
                    if tree != nil && pass > 1 && target.containsFrame(f) && f.x == target.x && f.y == target.y { continue }
                    valid = false
                }
                if valid, self.verified.recordResize(n,ids:group,frames:settled) {
                    for i in indices {
                        self.slots[group[i]] = proposed[i]
                        if limits[i].width > initialLimits[i].width || limits[i].height > initialLimits[i].height {
                            self.measuredLimits[group[i]] = limits[i]
                        }
                    }
                    if let (i,j) = swap {
                        let a = group[i], b = group[j]
                        _ = exchange(&self.order,a,b)
                        self.verified.swapped(n,a,settled[i],b,settled[j])
                        var ordered = proposed
                        ordered.swapAt(i,j)
                        self.adjusted.copyGeometry(n,from:self.verified,frames:ordered)
                        Trace.log("swap refit committed ws=\(n) changed=\(indices.count)")
                    } else {
                        self.adjusted.copyGeometry(n,from:self.verified,frames:proposed,tree:tree)
                    }
                    if let edge {
                        self.adjusted.rememberEdge(n,index:edge.0,direction:edge.1,frames:edge.2)
                    }
                    Trace.log("resize ws=\(n) pass=\(pass) changed=\(indices.count) slots=\(proposed)")
                    finish()
                    return
                }
                if !valid, readable, pass < 3, let tree, let area,
                   let next = tree.refit(in:area,targets:proposed,actual:settled,limits:&limits) {
                    // Include newly affected neighbours as well as all earlier
                    // writes, so rollback always covers the full transaction.
                    let changed = group.indices.filter { indices.contains($0) || proposed[$0] != next[$0] }
                    if changed.allSatisfy({ self.eligible(group[$0],tiledOnly:true) }) {
                        attempt(next,changed,pass+1)
                        return
                    }
                }
                for i in indices where group[i].frame != frames[i] { group[i].place(frames[i]) }
                self.lastIssue = "Window size limits prevent this layout"
                Trace.log("resize rollback ws=\(n) pass=\(pass)")
                finish()
            }
        }
        attempt(targets,affected,1)
    }

    private func splitDrop(_ drag: Drag, target: Window, direction: Direction, ending: Bool) -> Bool {
        let n = drag.workspace
        let group = visibleTiles(in: n)
        let cells = group.compactMap { slots[$0] }
        guard cells.count == group.count,
              let source = group.firstIndex(of:drag.source), let dest = group.firstIndex(of:target),
              let area = verified.area(n,ids:group), let before = verified.restored(n,[area],group),
              let tree = adjusted.tree(n,ids:group) ?? SplitTree.read(cells,in:area),
              let changed = tree.inserting(source,beside:dest,toward:direction) else { return false }
        let limits = group.map { measuredLimits[$0] ?? Limit(width:160,height:100) }
        guard let targets = changed.proposed(in:area,limits:limits) else { return false }
        if !ending {
            dropHover = (target,.edge(direction))
            dropPreview.show(targets[source])
            return true
        }
        let affected = group.indices.filter { $0 == source || $0 == dest || cells[$0] != targets[$0] }
        guard affected.allSatisfy({ eligible(group[$0],tiledOnly:true) }) else { return false }
        Trace.log("drag split ws=\(n) source=\(source) target=\(dest) direction=\(direction)")
        commitTiles(n,group:group,frames:before,targets:targets,affected:affected,tree:changed)
        return true
    }

    func updateDrag(_ drag: Drag, at point: CGPoint, ending: Bool = false) {
        let w = drag.source, r = drag.layout.origin
        guard !arranging, !overviewActive, drag.workspace == spaces.current,
              lastVisible.contains(w), verified.frame(spaces.current,for:w) == r else {
            cancelPreview()
            return
        }
        let x = Int(floor(point.x)), y = Int(floor(point.y))
        let index = drag.layout.candidate(x:x,y:y)
        let target = index.map { drag.targets[$0] }
        let zone = index.flatMap { drag.layout.tiles[$0].dropZone(x:x,y:y) }
        if !ending, let hover = dropHover, hover.window == target && hover.zone == zone { return }
        let wasHovering = dropHover != nil
        if wasHovering { cancelPreview() }
        // macOS resize handles extend a few points across a shared edge.
        // Resolve the actual source after the first resize event.
        if !wasHovering && (drag.nearEdge || ending || !resizePreview.isEmpty) {
            let now = ProcessInfo.processInfo.systemUptime
            if !ending && now - lastResizeRead < 1.0/30.0 { return }
            lastResizeRead = now
            let windows = [w] + drag.targets
            let originals = [r] + drag.layout.tiles
            for i in windows.indices where i == 0 || drag.nearEdge {
                let candidate = windows[i]
                if resizePreview[candidate] != nil { continue }
                let original = originals[i]
                if i != 0 &&
                    !Rect(original.x-12,original.y-12,original.width+24,original.height+24).hit(x:drag.startX,y:drag.startY) { continue }
                guard let actual = candidate.frame,
                      actual.width != original.width || actual.height != original.height,
                      eligible(candidate,tiledOnly:true) else { continue }
                resizeTiles(source:candidate,original:original,actual:actual,ending:ending)
                return
            }
            if !resizePreview.isEmpty {
                cancelPreview()
                return
            }
        }
        // No AX traffic on repeated mouse events inside the same tile.
        if !ending && target == nil { return }
        guard let f = w.frame, f != r, eligible(w,tiledOnly:true) else {
            cancelPreview()
            return
        }
        if let i = index, let other = target,
           r.dropIndex(after:f,x:x,y:y,tiles:drag.layout.tiles) == i,
           !unsafePairs.contains(w), !unsafePairs.contains(other),
           eligible(other,tiledOnly:true),
           verified.frame(spaces.current,for:other) == drag.layout.tiles[i],
           other.frame == drag.layout.tiles[i] {
            let second = drag.layout.tiles[i]
            if case .edge(let direction) = zone {
                if splitDrop(drag,target:other,direction:direction,ending:ending) { return }
                if ending {
                    lastIssue = "Could not split this tile"
                    w.withAnimationSuppressed { _ in w.writeFrame(r,steps:r.frameSteps(from:f)) }
                }
                return
            } else if ending {
                // swapPair owns verification and rollback from this point.
                Trace.log("drag swap id=\(CFHash(w.ax)) target=\(CFHash(other.ax)) drop=\(x),\(y)")
                swapPair(w,r,other,second)
            } else {
                dropHover = (other,.center)
                dropPreview.show(slots[other]?.slotForSwap(actual:second) ?? second)
            }
            return
        }
        cancelPreview()
        if ending {
            Trace.log("drag restore id=\(CFHash(w.ax)) from=\(f) to=\(r) drop=\(x),\(y)")
            w.withAnimationSuppressed { _ in w.writeFrame(r,steps:r.frameSteps(from:f)) }
        }
    }

    private var switchGlobals = [Window]()
    private var lastGlobalRaise = -Double.infinity

    private func visibleGlobals() -> [Window] {
        order.filter { modes[$0]?.showsEverywhere == true && saved[$0] == nil && !$0.hidden && $0.available }
    }

    private func raisePrepared(_ globals: [Window], reason: String) {
        guard !globals.isEmpty else { return }
        for w in globals where w.liveApplication != nil {
            let result = AXUIElementPerformAction(w.ax,kAXRaiseAction as CFString)
            Trace.log("raise global id=\(CFHash(w.ax)) result=\(result.rawValue) reason=\(reason)")
        }
        lastGlobalRaise = ProcessInfo.processInfo.systemUptime
    }

    func cancelStackChecks() {
        focusGeneration += 1
        previousCoverage = "unchecked"
    }

    private var previousCoverage = "unchecked"
    private var lastCorrection = -Double.infinity

    func checkGlobalStack() {
        guard hasGlobalFloats, !overviewActive, !arranging, NSEvent.pressedMouseButtons == 0,
              ProcessInfo.processInfo.systemUptime - lastCorrection > 0.35 else { return }
        let globals = visibleGlobals()
        guard !globals.isEmpty else { return }
        let pins: [StackEntry] = globals.compactMap { w in
            let pid = w.pid
            guard let frame = w.frame else { return nil }
            return StackEntry(pid,frame)
        }
        guard pins.count == globals.count, let stack = WindowStack().normalWindows() else { return }
        let covered = StackEntry.covered(in:stack,pinned:pins)
        let state = covered.map { $0 ? "covered" : "clear" } ?? "unmatched"
        if previousCoverage != state {
            Trace.log("stack ws=\(spaces.current) covered=\(String(describing:covered)) pins=\(pins.count)")
            previousCoverage = state
        }
        guard covered == true else { return }
        lastCorrection = ProcessInfo.processInfo.systemUptime
        // Raise bottom to top to preserve the relative order of pinned windows.
        let ordered = zip(globals,pins).sorted {
            ($0.1.index(in:stack) ?? 0) > ($1.1.index(in:stack) ?? 0)
        }.map { $0.0 }
        raisePrepared(ordered,reason:"covered")
    }

    func raiseGlobalFloats() {
        guard !overviewActive, hasGlobalFloats, ProcessInfo.processInfo.systemUptime - lastGlobalRaise > 0.015 else { return }
        let current = focused
        let globals = visibleGlobals()
        if let current, globals.contains(current) {
            if globals.count > 1 { raisePrepared(globals.filter { $0 != current } + [current],reason:"group") }
            return
        }
        raisePrepared(globals,reason:"event")
    }

    private func raiseFloating() -> Bool {
        var raised = false
        for w in order {
            let mode = modes[w,default:.tiled]
            guard mode.isFloating, !mode.isGlobal, mode.visible(owner:spaces.owner[w],current:spaces.current),
                  saved[w] == nil, !w.hidden, w.available else { continue }
            AXUIElementPerformAction(w.ax,kAXRaiseAction as CFString)
            raised = true
        }
        return raised
    }

    func restore(_ w: Window) {
        guard let p = saved[w] else { return }
        let result = w.write(kAXPositionAttribute, .cgPoint, p)
        if result == .invalidUIElement || (result == .success && w.position == p) {
            saved[w] = nil
        } else { NSLog("Restore incomplete") }
    }

    private var hiddenByUs = [pid_t:NSRunningApplication]()
    var hideApps = CommandLine.arguments.contains("--hide-apps")

    private func isHidden(_ pid: pid_t) -> Bool? {
        readAX(AXUIElementCreateApplication(pid), kAXHiddenAttribute) as? Bool
    }

    private func setHidden(_ app: NSRunningApplication, _ hidden: Bool) -> AXError {
        let pid = app.processIdentifier
        guard !app.isTerminated,
              let current = NSRunningApplication(processIdentifier: pid),
              !current.isTerminated, current.launchDate == app.launchDate else { return .invalidUIElement }
        let result = AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid),
            kAXHiddenAttribute as CFString, hidden ? kCFBooleanTrue : kCFBooleanFalse)
        NSLog("visibility pid=%d hidden=%d result=%d", pid, hidden ? 1 : 0, result.rawValue)
        return result
    }

    private var revealing = Set<pid_t>()

    private func reveal(_ pid: pid_t, attempt: Int = 0) -> Bool {
        guard let app = hiddenByUs[pid] else { return false }
        if app.isTerminated || NSRunningApplication(processIdentifier: pid)?.launchDate != app.launchDate {
            hiddenByUs[pid] = nil
            revealing.remove(pid)
            return false
        }
        // A request can take effect even when its return value indicates failure.
        // Keep ownership until the application actually reports visible.
        revealing.insert(pid)
        if setHidden(app, false) != .success || attempt > 0 { _ = app.unhide() }
        if isHidden(pid) == false {
            hiddenByUs[pid] = nil
            revealing.remove(pid)
        } else if attempt < 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
                guard self.revealing.contains(pid), self.hiddenByUs[pid] === app else { return }
                _ = self.reveal(pid, attempt: attempt + 1)
            }
        } else {
            NSLog("reveal unconfirmed pid=%d; retained for retry", pid)
        }
        return true
    }

    func recoverTrial() {
        guard let i = CommandLine.arguments.firstIndex(of: "--recover-from"),
              CommandLine.arguments.indices.contains(i+1),
              let old = Int(CommandLine.arguments[i+1]),
              let log = try? String(contentsOfFile: "logs/trial-run.log", encoding: .utf8) else { return }
        var owners = [UInt:pid_t]()
        var parked = Set<UInt>()
        for line in log.split(separator: "\n") where line.contains("i3modoki[\(old):") || line.contains("mini-wm[\(old):") {
            let fields = line.split(separator: " ")
            guard let field = fields.first(where: { $0.hasPrefix("window=") }),
                  let id = UInt(field.dropFirst(7)) else { continue }
            if let pid = fields.first(where: { $0.hasPrefix("pid=") }) {
                owners[id] = pid_t(pid.dropFirst(4))
            }
            if fields.contains("park") { parked.insert(id) }
        }
        for w in order where parked.contains(CFHash(w.ax)) {
            let pid = w.pid
            guard owners[CFHash(w.ax)] == pid,
                  isHidden(pid) == true, let app = NSRunningApplication(processIdentifier: pid) else { continue }
            hiddenByUs[pid] = app
            _ = reveal(pid)
        }
    }

    private var concealChecks = [DispatchWorkItem]()

    func cancelConcealChecks() {
        concealChecks.forEach { $0.cancel() }
        concealChecks.removeAll()
    }

    private func verifyConcealment(_ outgoing: [Window], corner: ParkingCorner) {
        guard !outgoing.isEmpty else { return }
        for (index,delay) in [0.12,0.48,1.0].enumerated() {
            let check = DispatchWorkItem { [weak self] in
                guard let self, !self.displayTransition, !self.overviewActive,
                      AXIsProcessTrusted() else { return }
                var retried = Set<pid_t>()
                for w in outgoing {
                    let pid = w.pid
                    guard let app = w.liveApplication,
                          !app.isHidden, !retried.contains(pid) else { continue }
                    let owned = self.hiddenByUs[pid]?.isTerminated == false &&
                        self.hiddenByUs[pid]?.launchDate == app.launchDate && !self.revealing.contains(pid)
                    let canHide = owned && index == 0 && !self.chromePanels.contains(where: { $0.pid == pid }) && !self.order.contains { other in
                        other.pid == pid &&
                            (self.spaces.visible(self.spaces.owner[other]) || self.modes[other]?.showsEverywhere == true)
                    }
                    let action = concealRepair(owner:self.spaces.owner[w],shown:self.spaces.shown,
                        global:self.modes[w]?.showsEverywhere == true,hidden:app.isHidden,
                        ownedApp:owned,allOffscreen:canHide,firstCheck:index == 0)
                    let bundle = app.bundleIdentifier ?? "?"
                    switch action {
                    case .none: continue
                    case .hideApp:
                        retried.insert(pid)
                        let requested = app.hide()
                        Trace.log("conceal retry app=\(bundle) ws=\(self.spaces.current) requested=\(requested)")
                    case .parkWindow:
                        guard let p = w.position, !corner.contains(x:Int(p.x),y:Int(p.y)),
                              w.available, w.canMove else { continue }
                        if self.saved[w] == nil { self.saved[w] = p }
                        let result = w.write(kAXPositionAttribute,.cgPoint,CGPoint(x:corner.x,y:corner.y))
                        Trace.log("conceal park app=\(bundle) id=\(CFHash(w.ax)) owner=\(String(describing:self.spaces.owner[w])) shown=\(self.spaces.shown) pass=\(index) result=\(result.rawValue)")
                    }
                }
            }
            concealChecks.append(check)
            DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:check)
        }
    }

    func restoreAll() {
        cancelConcealChecks()
        cancelPreview()
        for w in Array(saved.keys) { restore(w) }
        for pid in Array(hiddenByUs.keys) { _ = reveal(pid) }
    }

    // Never claim ownership of an app hidden independently by the user.
    private func updateVisibility() -> (skip: Set<Window>, returning: Set<Window>) {
        guard hideApps else { return ([],[]) }
        let groups = Dictionary(grouping: order, by: \.pid)
        var skip = Set<Window>()
        var returning = Set<Window>()
        var targets = Set<pid_t>()
        for (pid,group) in groups {
            guard group.allSatisfy({ $0.liveApplication != nil }) else { continue }
            // Hiding the entire browser would also hide the unmanaged PiP.
            if chromePanels.contains(where: { $0.pid == pid }) { continue }
            // Decide from local state before asking any other process for AX attributes.
            let owners = group.map { modes[$0]?.showsEverywhere == true ? nil : spaces.owner[$0] }
            guard canHideTogether(owners, shown: spaces.shown),
                  group.allSatisfy({ $0.available && $0.canTile }) else { continue }
            targets.insert(pid)
        }
        for pid in Array(hiddenByUs.keys) where !targets.contains(pid) {
            if reveal(pid) { returning.formUnion(groups[pid] ?? []) }
        }
        for pid in targets {
            guard let group = groups[pid], let app = group.first?.liveApplication,
                  group.allSatisfy({ $0.liveApplication != nil }) else { continue }
            revealing.remove(pid)
            if let old = hiddenByUs[pid], old.isTerminated || old.launchDate != app.launchDate {
                hiddenByUs[pid] = nil
            }
            switch hideDecision(hidden: isHidden(pid), owned: hiddenByUs[pid] != nil) {
            case .leaveHidden:
                skip.formUnion(group)
            case .claimBeforeRequest:
                hiddenByUs[pid] = app
                let result = setHidden(app, true)
                Trace.log("conceal app=\(app.bundleIdentifier ?? "?") shown=\(spaces.shown) result=\(result.rawValue)")
                if result == .attributeUnsupported || result == .notImplemented {
                    hiddenByUs[pid] = nil
                } else {
                    skip.formUnion(group)
                }
            case .park:
                break
            }
        }
        NSLog("visibility hiddenApps=%d skippedWindows=%d returning=%d", hiddenByUs.count, skip.count, returning.count)
        return (skip,returning)
    }

    private var baseline = [Window:Rect]()
    var displayTransition = false {
        didSet { if displayTransition { cancelPreview() } }
    }
    private(set) var arranging = false
    private var unsafePairs = Set<Window>()

    private static func restartKey(_ window: Window) -> RunningWindow? {
        guard let app = window.liveApplication,
              !app.isTerminated, let launch = app.launchDate else { return nil }
        return RunningWindow(window.pid, launch, CFHash(window.ax))
    }

    func restartSnapshot() -> RestartSession {
        RestartSession(spaces: spaces, order: order, modes: modes, adjusted: adjusted, floatingFrame: { w in
            guard let frame = w.frame else { return nil }
            // A parked window's actual position is the concealment corner.
            guard let p = saved[w] else { return frame }
            return Rect(Int(p.x), Int(p.y), frame.width, frame.height)
        }, key: Self.restartKey)
    }

    func resumeAfterRestart(_ session: RestartSession) -> Bool {
        var floats = [Window:Rect]()
        guard session.resume(spaces: &spaces, order: &order, modes: &modes, adjusted: &adjusted,
                             restoreFloat: { floats[$0] = $1 }, key: Self.restartKey) else { return false }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let areas = screensInOrder.map { screen -> Rect in
            let f = screen.visibleFrame
            return Rect(Int(f.minX), Int(top-f.maxY), Int(f.width), Int(f.height))
        }
        for (w, frame) in floats where w.available && w.canMove {
            guard let current = w.frame, current != frame, frame.screen(in: areas) != nil else { continue }
            baseline[w] = current
            if w.canTile { w.place(frame) }
            else { w.write(kAXPositionAttribute, .cgPoint, CGPoint(x: frame.x, y: frame.y)) }
        }
        return true
    }

    func restoreSession(original: Bool, completion: @escaping (Bool) -> Void) {
        focusGeneration += 1
        restoreAll()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
            self.restoreAll()
            let screens = NSScreen.screens
            let top = screens.first?.frame.maxY ?? 0
            let areas = screens.map { screen -> Rect in
                let f = screen.visibleFrame
                return Rect(Int(f.minX),Int(top-f.maxY),Int(f.width),Int(f.height))
            }
            let plan = self.order.compactMap { w -> (Window,Rect)? in
                guard let old = self.baseline[w], w.available, w.canTile, w.frame != nil,
                      original || self.saved[w] != nil else { return nil }
                return (w,old.recover(on:areas))
            }
            func finish(_ ok: Bool) {
                if ok {
                    for (w,_) in plan { self.saved[w] = nil }
                }
                completion(ok && self.saved.isEmpty && self.hiddenByUs.isEmpty)
            }
            if plan.isEmpty { finish(true) }
            else { self.settleFrames(plan,completion:finish) }
        }
    }

    func cycleDisplay() {
        let previous = spaces
        spaces.cycleDisplay()
        Trace.log("cycle ws=\(spaces.current) shown=\(spaces.shown)")
        apply(switching:true,rollback:previous)
        returnFocus()
        indicateSwitch(from: previous)
    }

    // Correct only known windows. Do not scan, change WS ownership or learn
    // minimum sizes from the intermediate frames macOS reports on wake.
    func repairWakeFrames() {
        guard !arranging, !overviewActive, dropHover == nil, resizePreview.isEmpty, AXIsProcessTrusted(),
              NSEvent.pressedMouseButtons == 0 else { return }
        let screens = screensInOrder
        guard let top = screens.first?.frame.maxY, screens.count == spaces.shown.count,
              displayIDs(screens) == spaces.displays else { return }
        let bounds = screens.map { screen -> Rect in
            let f = screen.frame
            return Rect(Int(f.minX),Int(top-f.maxY),Int(f.width),Int(f.height))
        }
        guard let corner = ParkingCorner(bounds) else { return }
        var corrected = 0
        for w in saved.keys where !spaces.visible(spaces.owner[w]) && modes[w]?.showsEverywhere != true {
            guard !w.hidden, let p = w.position, !corner.contains(x:Int(p.x),y:Int(p.y)),
                  w.available else { continue }
            w.write(kAXPositionAttribute,.cgPoint,CGPoint(x:corner.x,y:corner.y))
            corrected += 1
        }
        for (i,n) in spaces.shown.enumerated() {
            let f = screens[i].visibleFrame
            let area = Rect(Int(f.minX),Int(top-f.maxY),Int(f.width),Int(f.height))
            let group = visibleTiles(in: n)
            let frames = group.map { $0.frame }
            for (w,actual,target) in verified.repairs(n,area:area,ids:group,actual:frames) {
                guard saved[w] == nil, modes[w]?.isFloating != true, !w.hidden, w.available else { continue }
                w.withAnimationSuppressed { ready in
                    w.writeFrame(target,steps:ready ? target.frameSteps(from:actual) : target.placement(from:actual))
                }
                corrected += 1
            }
        }
        Trace.log("wake repair shown=\(spaces.shown) corrected=\(corrected)")
    }

    func apply(switching: Bool = false, rollback: Spaces<Window>? = nil, centerFloat: Window? = nil, recovering: Bool = false) {
        cancelPreview()
        guard !displayTransition, AXIsProcessTrusted(), let main = NSScreen.screens.first else {
            if let rollback { spaces = rollback }
            return
        }
        lastIssue = nil
        let screens = screensInOrder
        configure(screens)
        guard spaces.shown.count == screens.count else { lastIssue = "Check your display configuration"; return }
        let areas = screens.map { screen -> Rect in
            let f = screen.visibleFrame
            return Rect(Int(f.minX), Int(main.frame.maxY - f.maxY), Int(f.width), Int(f.height))
        }
        let bounds = screens.map { screen -> Rect in
            let f = screen.frame
            return Rect(Int(f.minX), Int(main.frame.maxY - f.maxY), Int(f.width), Int(f.height))
        }
        guard let corner = ParkingCorner(bounds) else { return }
        let target = CGPoint(x: corner.x, y: corner.y)
        var movedFloats = [Window:Rect]()
        switchGlobals = visibleGlobals()
        cancelConcealChecks()
        let visibility = updateVisibility()
        if !visibility.returning.isEmpty { raisePrepared(switchGlobals,reason:"reveal") }
        var visible = [Window]()
        // Move outgoing windows first, keeping tile order within each group.
        let outgoing = order.filter { !spaces.visible(spaces.owner[$0]) }
        let incoming = order.filter { spaces.visible(spaces.owner[$0]) }
        for w in outgoing + incoming {
            if visibility.skip.contains(w) { continue }
            let mode = modes[w,default:.tiled]
            let active = mode.showsEverywhere || spaces.visible(spaces.owner[w])
            if active && mode.isFloating {
                if !mode.isGlobal, let p = saved[w], let n = spaces.owner[w], let i = spaces.shown.firstIndex(of:n),
                   !areas[i].hit(x:Int(p.x),y:Int(p.y)) {
                    saved[w] = CGPoint(x:areas[i].x,y:areas[i].y)
                }
                restore(w)
                if w == centerFloat, w.available, let original = w.frame {
                    let area = areas[original.screen(in:areas) ?? spaces.focusedIndex]
                    if baseline[w] == nil { baseline[w] = original }
                    let target = area.centeredFloat()
                    w.withAnimationSuppressed { _ in
                        w.writeFrame(target,steps:target.frameSteps(from:original))
                        // Some applications enforce a fixed width or a resize grid.
                        if let actual = w.frame {
                            let centered = area.centeredFloat(actual:actual)
                            if centered != actual { w.writeFrame(centered,steps:[.move]) }
                        }
                    }
                    Trace.log("float center id=\(CFHash(w.ax)) target=\(target) actual=\(String(describing:w.frame))")
                    continue
                }
                if mode.showsEverywhere, let f = w.frame, f.screen(in:areas) == nil, w.available {
                    w.place(f.recover(on:[areas[spaces.focusedIndex]]))
                }
                if !mode.showsEverywhere, let n = spaces.owner[w], let i = spaces.shown.firstIndex(of:n),
                   let f = w.frame, f.screen(in:areas) != i {
                    let dest = f.screen(in:areas).map { f.transferred(from:areas[$0],to:areas[i]) }
                        ?? f.recover(on:[areas[i]])
                    if baseline[w] == nil { baseline[w] = f }
                    movedFloats[w] = f
                    w.place(dest)
                }
                continue
            }
            if !active, saved[w] != nil, let p = w.position,
               corner.contains(x: Int(p.x), y: Int(p.y)) { continue }
            guard w.available, mode.isFloating || (active ? w.canTile : w.canMove) else {
                if active { restore(w) }
                continue
            }
            if baseline[w] == nil && saved[w] == nil { baseline[w] = w.frame }
            if active {
                if let p = saved[w], let n = spaces.owner[w], let i = spaces.shown.firstIndex(of:n),
                   !areas[i].hit(x:Int(p.x),y:Int(p.y)) {
                    saved[w] = CGPoint(x:areas[i].x,y:areas[i].y)
                }
                let wasParked = saved[w] != nil
                restore(w)
                if wasParked { raisePrepared(switchGlobals,reason:"restore") }
                if (missing[w] ?? 0) >= 2 && !visibility.returning.contains(w) { continue }
                if saved[w] == nil && (visibility.returning.contains(w) || !w.hidden) { visible.append(w) }
            } else if let p = w.position {
                if saved[w] == nil { saved[w] = p }
                w.write(kAXPositionAttribute, .cgPoint, target)
            }
        }
        if switching && !visible.contains(where: { spaces.owner[$0] == spaces.current }) {
            for w in order {
                let mode = modes[w,default:.tiled]
                Trace.log("empty check ws=\(spaces.current) id=\(CFHash(w.ax)) owner=\(String(describing:spaces.owner[w])) global=\(mode.showsEverywhere) floating=\(mode.isFloating) hiddenGroup=\(visibility.skip.contains(w)) parked=\(saved[w] != nil)")
            }
        }
        verifyConcealment(outgoing,corner:corner)
        Trace.log("layout ws=\(spaces.current) shown=\(spaces.shown) areas=\(areas) switching=\(switching)")
        let before = Dictionary(uniqueKeysWithValues: visible.compactMap { w in
            w.frame.map { (w, $0) }
        })
        visible = visible.filter { before[$0] != nil }
        Trace.log("visible ids=\(visible.map { CFHash($0.ax) })")
        lastVisible = Set(visible)
        let shown = spaces.shown
        var prior = [Window:Rect]()
        var batches = [(Rect,[Window])]()
        for (i,n) in shown.enumerated() {
            let group = visible.filter { spaces.owner[$0] == n }
            if group.isEmpty { continue }
            if (switching || shown.count > 1) && verified.matches(n,[areas[i]],group,group.compactMap { before[$0] }) { continue }
            if let frames = adjusted.projected(n,area:areas[i],ids:group,
                limits:group.map({ measuredLimits[$0] ?? Limit(width:160,height:100) })) {
                for (w,r) in zip(group,frames) { prior[w] = r }
            } else if recovering, let frames = verified.restored(n,[areas[i]],group) {
                for (w,r) in zip(group,frames) { prior[w] = r }
                Trace.log("display restore ws=\(n) count=\(frames.count)")
            }
            batches.append((areas[i],group))
        }
        guard !batches.isEmpty else { return }
        arranging = true
        let finish: (Bool) -> Void = { success in
            self.arranging = false
            defer { self.onIdle?() }
            guard !self.displayTransition else { return }
            if success {
                for (i,n) in shown.enumerated() {
                    let group = visible.filter { self.spaces.owner[$0] == n }
                    // A late app resize must not replace a verified target during wake.
                    let frames = group.compactMap { recovering ? (prior[$0] ?? $0.frame) : $0.frame }
                    if frames.count == group.count {
                        self.verified.record(n,[areas[i]],group,frames)
                        self.unsafePairs.subtract(group)
                    }
                }
                NSLog("layout verified count=%d", visible.count)
                return
            }
            if let rollback, rollback.displays == self.spaces.displays {
                self.spaces = rollback
                for (w,frame) in movedFloats { w.place(frame) }
                Trace.log("cycle rollback shown=\(rollback.shown)")
            }
            self.lastIssue = "Some windows could not be tiled"
            if recovering && !prior.isEmpty {
                Trace.log("wake layout failed; retaining verified frames")
                self.repairWakeFrames()
                return
            }
            NSLog("layout failed; restoring previous frames")
            for w in visible where w.frame != before[w] { w.place(before[w]!) }
        }
        arrange(batches, limits: measuredLimits, prior: prior, attempt: 1) { success in
            if success || self.displayTransition { finish(success); return }
            if recovering && !prior.isEmpty { finish(false); return }
            var fallback = [(Window,Rect)]()
            for (area,group) in batches {
                guard let slots = area.pack(group.map { before[$0]! }) else {
                    finish(false)
                    return
                }
                fallback.append(contentsOf: zip(group,slots))
            }
            NSLog("layout fallback: preserve original sizes")
            self.placeTiles(fallback) { plan in
                self.verify(plan, done: finish)
            }
        }
    }

    private func placeTiles(_ plan: [(Window,Rect)],
                            completion: @escaping ([(Window,Rect)]) -> Void) {
        var changed = false
        for (w,r) in plan {
            guard let f = w.frame else { continue }
            guard r != f else { continue }
            changed = true
            w.withAnimationSuppressed { ready in
                w.writeFrame(r,steps:ready ? r.frameSteps(from:f) : r.placement(from:f))
            }
        }
        guard changed else { completion(plan); return }
        // Send both requests in the same turn. Some apps coalesce them and
        // ignore one, so repair only the missing change after settling.
        func repair() {
            var resized = false
            for (w,r) in plan {
                guard let f = w.frame, r.needsGrowth(from:f) ||
                    f.width > r.width || f.height > r.height else { continue }
                w.write(kAXSizeAttribute, .cgSize, CGSize(width:r.width,height:r.height))
                resized = true
            }
            let align = {
                var moved = false
                for (w,r) in plan {
                    let target = CGPoint(x:r.x,y:r.y)
                    if w.position != target {
                        w.write(kAXPositionAttribute, .cgPoint, target)
                        moved = true
                    }
                }
                if moved {
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { completion(plan) }
                } else { completion(plan) }
            }
            if resized {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: align)
            } else { align() }
        }
        // A synchronous resize needs no 250ms repair delay. Require two
        // readings to avoid committing a transient animation frame.
        func completeFrames() -> Bool {
            plan.allSatisfy { w,r in w.frame.map(r.filled(by:)) ?? false }
        }
        let early = completeFrames()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) {
            if early && completeFrames() { completion(plan) }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(210), execute: repair) }
        }
    }

    private func verify(_ plan: [(Window,Rect)], done: (Bool) -> Void) {
        var valid = true
        for (w,r) in plan {
            guard let f = w.frame, r.containsFrame(f) else {
                NSLog("outside slot window=%lu actual=%@ slot=%@", CFHash(w.ax),
                      String(describing:w.frame), String(describing:r))
                valid = false
                continue
            }
            Trace.log("layout id=\(CFHash(w.ax)) slot=\(r) actual=\(f)")
            if r.needsGrowth(from:f) {
                NSLog("unfilled window=%lu widthGap=%d heightGap=%d", CFHash(w.ax),
                      r.width-f.width, r.height-f.height)
            }
        }
        if valid {
            slots = slots.filter { order.contains($0.key) }
            for (w,r) in plan { slots[w] = r }
        }
        done(valid)
    }

    private func arrange(_ batches: [(Rect,[Window])], limits: [Window:Limit],
                         prior: [Window:Rect] = [:], attempt: Int, done: @escaping (Bool) -> Void) {
        var plan = [(Window,Rect)]()
        for (area,group) in batches {
            let restored = group.compactMap { prior[$0] }
            if restored.count == group.count {
                plan.append(contentsOf:zip(group,restored))
                continue
            }
            guard let cells = area.assignedTiles(group.map { limits[$0] ?? Limit() }) else {
                NSLog("layout infeasible area=%@ count=%d", String(describing: area), group.count)
                done(false)
                return
            }
            plan.append(contentsOf: zip(group,cells))
        }
        placeTiles(plan) { plan in
            guard !self.displayTransition else { done(false); return }
            var measured = [Window:Limit]()
            var retry = false
            var corrected = false
            for (w,r) in plan {
                guard let f = w.frame else { done(false); return }
                NSLog("pass=%d window=%lu requested=%@ settled=%@", attempt, CFHash(w.ax),
                      String(describing:r), String(describing:f))
                if prior[w] != nil {
                    // A restored window may be mid-resize. Don't infer a new
                    // minimum from it or switch layouts on the next attempt.
                    if f != r { retry = true }
                    continue
                }
                var limit = limits[w] ?? Limit()
                if f.width > r.width { limit.width = f.width }
                if f.height > r.height { limit.height = f.height }
                measured[w] = limit
                if f.width > r.width || f.height > r.height { self.measuredLimits[w] = limit }
                if f.x != r.x || f.y != r.y {
                    corrected = true
                    w.write(kAXPositionAttribute, .cgPoint, CGPoint(x:r.x,y:r.y))
                }
                if f.width > r.width || f.height > r.height { retry = true }
            }
            if retry && attempt < 3 {
                self.arrange(batches, limits: measured, prior: prior, attempt: attempt + 1, done: done)
                return
            }
            if !corrected { self.verify(plan, done: done); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
                self.verify(plan, done: done)
            }
        }
    }
}

extension Windows {
    private func eligible(_ w: Window, tiledOnly: Bool) -> Bool {
        let tiled = !modes[w, default: .tiled].isFloating
        guard saved[w] == nil, (missing[w] ?? 0) < 2, modes[w,default:.tiled].visible(owner:spaces.owner[w],current:spaces.current),
              tiled || !tiledOnly,
              w.available, !tiled || w.canTile else { return false }
        return !w.hidden
    }

    private func refitSwap(_ a: Window, _ b: Window) -> Bool {
        let n = spaces.current
        let group = visibleTiles(in: n)
        guard let i = group.firstIndex(of:a), let j = group.firstIndex(of:b),
              let area = verified.area(n,ids:group), let before = verified.restored(n,[area],group) else { return false }
        let cells = group.compactMap { slots[$0] }
        guard cells.count == group.count else { return false }
        let limits = group.indices.map { k -> Limit in
            let known = measuredLimits[group[k]] ?? Limit(width:160,height:100)
            return Limit(width:min(known.width,cells[k].width),height:min(known.height,cells[k].height))
        }
        guard let next = fittedSwap(cells,i,j,limits:limits,area:area),
              next[i] != cells[j] || next[j] != cells[i],
              let tree = SplitTree.read(next,in:area) else { return false }
        let changed = group.indices.filter { next[$0] != cells[$0] }
        guard changed.allSatisfy({ eligible(group[$0],tiledOnly:true) }) else { return false }
        Trace.log("swap refit ws=\(n) from=\(i) to=\(j) targets=\(next)")
        commitTiles(n,group:group,frames:before,targets:next,affected:changed,tree:tree,swap:(i,j))
        return true
    }

    func swapPair(_ a: Window, _ first: Rect, _ b: Window, _ second: Rect) {
        guard !arranging else { return }
        guard !unsafePairs.contains(a), !unsafePairs.contains(b) else {
            NSLog("swap blocked after incomplete restore; refresh layout")
            return
        }
        if baseline[a] == nil { baseline[a] = first }
        if baseline[b] == nil { baseline[b] = second }
        arranging = true
        let start = ProcessInfo.processInfo.systemUptime
        let finish = {
            self.arranging = false
            NSLog("swap total_ms=%.1f", (ProcessInfo.processInfo.systemUptime-start)*1000)
            self.onIdle?()
        }
        let slotA = slots[a]?.slotForSwap(actual:first) ?? first
        let slotB = slots[b]?.slotForSwap(actual:second) ?? second
        for (w,f) in [(a,first),(b,second)] {
            let pid = w.pid
            let app = NSRunningApplication(processIdentifier:pid)?.bundleIdentifier ?? "?"
            Trace.log("swap ws=\(spaces.current) id=\(CFHash(w.ax)) app=\(app) before=\(f)")
        }
        let targetA = slotB.swapTarget(previous:slotA,actual:first)
        let targetB = slotA.swapTarget(previous:slotB,actual:second)
        func exceeds(_ w: Window, _ target: Rect) -> Bool {
            guard let limit = measuredLimits[w] else { return false }
            return limit.width > target.width || limit.height > target.height
        }
        if (exceeds(a,slotB) || exceeds(b,slotA)) && refitSwap(a,b) { return }
        settleFrames([(a,targetA),(b,targetB)],swapping:true) { ok in
            if ok, let newA = a.frame, let newB = b.frame,
               (targetA.filled(by:newA) || targetA.fitsGrid(newA)),
               (targetB.filled(by:newB) || targetB.fitsGrid(newB)),
               exchange(&self.order,a,b) {
                self.slots[a] = slotB
                self.slots[b] = slotA
                Trace.log("committed a=\(newA) b=\(newB)")
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
                    guard !self.arranging, self.slots[a] == slotB, self.slots[b] == slotA,
                          self.spaces.owner[a] == self.spaces.current else { return }
                    Trace.log("late id=\(CFHash(a.ax)) actual=\(String(describing:a.frame)) id=\(CFHash(b.ax)) actual=\(String(describing:b.frame))")
                }
                self.verified.swapped(self.spaces.current,a,newA,b,newB)
                self.adjusted.swapped(self.spaces.current,a,slotB,b,slotA)
                NSLog("swap verified first=%@ second=%@", String(describing:newA), String(describing:newB))
                finish()
                return
            }
            // A successful AX write may still have been clamped. Only learn
            // dimensions from settled windows at their requested destination.
            var clamped = false
            for (w,target) in [(a,slotB),(b,slotA)] {
                guard let f = w.frame, f.x == target.x, f.y == target.y,
                      f.width > target.width || f.height > target.height else { continue }
                var limit = self.measuredLimits[w] ?? Limit(width:160,height:100)
                if f.width > target.width { limit.width = f.width }
                if f.height > target.height { limit.height = f.height }
                self.measuredLimits[w] = limit
                clamped = true
            }
            if clamped && !self.displayTransition && self.refitSwap(a,b) { return }
            Trace.log("rollback fit=\(ok) a=\(String(describing:a.frame)) b=\(String(describing:b.frame))")
            self.lastIssue = "Window size limits prevent this swap"
            NSLog("swap rejected actual=%@ / %@", String(describing:a.frame), String(describing:b.frame))
            self.settleFrames([(a,first),(b,second)]) { restored in
                Trace.log("restored=\(restored)")
                if !restored {
                    self.lastIssue = "Choose Rescan and Tile to restore the layout"
                    self.unsafePairs.formUnion([a,b])
                    NSLog("swap restore incomplete; refresh layout")
                }
                finish()
            }
        }
    }

    // Use logical tile edges, not app-specific grid rounding or title bars.
    // Return false for incomplete layouts so ordinary navigation still works.
    private func moveTile(_ source: Window, origin: Rect, toward direction: Direction) -> Bool {
        let n = spaces.current
        let group = visibleTiles(in: n)
        guard let index = group.firstIndex(of:source), let area = verified.area(n,ids:group) else { return false }
        let cells = group.compactMap { slots[$0] }
        guard cells.count == group.count else { return false }
        switch area.edgeMove(index,toward:direction,cells:cells) {
        case .stay:
            guard group.count == 3 else { return true }
            let limits = group.map { measuredLimits[$0] ?? Limit(width:160,height:100) }
            guard let (tree,targets) = adjusted.edgeToggle(n,ids:group,area:area,cells:cells,
                      index:index,direction:direction,limits:limits),
                  let before = verified.restored(n,[area],group),
                  group.allSatisfy({ eligible($0,tiledOnly:true) }) else { return true }
            Trace.log("edge toggle ws=\(n) index=\(index) direction=\(direction)")
            commitTiles(n,group:group,frames:before,targets:targets,affected:Array(group.indices),
                        tree:tree,edge:(index,direction,cells))
        case .swap(let j):
            let target = group[j]
            guard eligible(target,tiledOnly:true), let frame = target.frame else { return false }
            swapPair(source,origin,target,frame)
        case .split:
            guard let tree = adjusted.tree(n,ids:group) ?? SplitTree.read(cells,in:area),
                  let changed = tree.movingToEdge(index,direction) else { return false }
            let limits = group.map { measuredLimits[$0] ?? Limit(width:160,height:100) }
            guard let targets = changed.proposed(in:area,limits:limits) else {
                lastIssue = "Window size limits prevent this layout"
                return true
            }
            let affected = group.indices.filter { cells[$0] != targets[$0] }
            guard !affected.isEmpty, affected.allSatisfy({ eligible(group[$0],tiledOnly:true) }),
                  let before = verified.restored(n,[area],group) else { return true }
            Trace.log("edge split ws=\(n) direction=\(direction) index=\(index)")
            commitTiles(n,group:group,frames:before,targets:targets,affected:affected,tree:changed)
        }
        return true
    }

    func navigate(from source: Window?, toward direction: Direction, moving: Bool) {
        focusGeneration += 1
        lastIssue = nil
        guard let source, eligible(source,tiledOnly:false), let origin = source.frame else {
            guard !moving else { return }
            let candidates = order.compactMap { w -> (Window,Rect)? in
                guard eligible(w,tiledOnly:false), let frame = w.frame else { return nil }
                return (w,frame)
            }
            let local = candidates.filter { modes[$0.0]?.showsEverywhere != true }
            let tiles = local.filter { modes[$0.0]?.isFloating != true }
            let pool = !tiles.isEmpty ? tiles : (!local.isEmpty ? local : candidates)
            guard let index = direction.entryIndex(in:pool.map { $0.1 }) else { return }
            let target = pool[index].0
            emptySelection = nil
            let globals = modes[target]?.showsEverywhere == true ? [] : visibleGlobals()
            target.focus()
            raisePrepared(globals,reason:"focusEntry")
            Trace.log("focus entry ws=\(spaces.current) direction=\(direction) id=\(CFHash(target.ax))")
            return
        }
        if moving && modes[source, default: .tiled].isFloating {
            guard var point = source.position else { return }
            point.x += CGFloat(direction.vector.x * 40)
            point.y += CGFloat(direction.vector.y * 40)
            source.write(kAXPositionAttribute, .cgPoint, point)
            return
        }
        if moving && moveTile(source,origin:origin,toward:direction) { return }
        let candidates = order.compactMap { w -> (Window, Rect)? in
            guard w != source, eligible(w, tiledOnly: moving), let rect = w.frame else { return nil }
            return (w, rect)
        }
        guard let index = origin.nearest(direction, in: candidates.map({ $0.1 })) else { return }
        let target = candidates[index].0
        if moving {
            swapPair(source, origin, target, candidates[index].1)
        } else {
            let globals = modes[target]?.showsEverywhere == true ? [] : visibleGlobals()
            target.focus()
            raisePrepared(globals,reason:"navigate")
        }
    }
}
