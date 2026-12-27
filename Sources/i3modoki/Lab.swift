#if DEBUG
import AppKit
import ApplicationServices
import Core

private let directory = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
    .appendingPathComponent(".lab")
private func path(_ name: String) -> URL { directory.appendingPathComponent(name) }
private func save<T:Encodable>(_ value:T, _ name:String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys,.prettyPrinted]
    try encoder.encode(value).write(to:path(name),options:.atomic)
}

private struct Job: Codable {
    let id: UUID
    let request: LabRequest
}
private struct Sample: Codable {
    let ms: Double
    let frames: [Rect]
    let hidden: Bool
}
private struct Measurement: Codable {
    let index: Int
    let durationMS: Double
    let confirmedMS: Double
    let intermediateSamples: Int
    let coverage: Coverage?
    let samples: [Sample]
}
private struct Report: Encodable {
    let job: Job
    let started = Date().timeIntervalSince1970
    var area: Rect
    var initial: [Rect] = []
    var steps: [Measurement] = []
    var error: String?
    var restored = false
}

// This process owns only disposable AppKit windows. It has no hotkeys.
private final class Fixture: NSObject, NSApplicationDelegate {
    var windows = [NSWindow]()
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else { exit(2) }
        let f = screen.visibleFrame
        for i in 0..<3 {
            let w = NSWindow(contentRect:NSRect(x:f.minX+CGFloat(60*i),y:f.minY+60,
                width:480,height:320),styleMask:[.titled,.closable,.resizable,.miniaturizable],
                backing:.buffered,defer:false)
            w.title = "i3modoki Test \(i+1)"
            w.isReleasedWhenClosed = false
            w.backgroundColor = [NSColor.systemBlue,.systemOrange,.systemGreen][i]
            w.orderFrontRegardless()
            windows.append(w)
        }
        FileHandle.standardInput.readabilityHandler = { [weak self] input in
            let data = input.availableData
            if data.isEmpty { input.readabilityHandler = nil; return }
            DispatchQueue.main.async {
                guard let self else { return }
                for byte in data {
                    if byte == 1 && self.windows.count == 3 {
                        let extra = NSWindow(contentRect:NSRect(x:60,y:60,width:480,height:320),
                            styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
                        extra.title = "i3modoki Test 4"
                        extra.isReleasedWhenClosed = false
                        self.windows.append(extra)
                        extra.orderFrontRegardless()
                    } else if byte == 0 && self.windows.count == 4 {
                        self.windows.removeLast().close()
                    }
                }
            }
        }
        let parent = getppid()
        Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { _ in
            if parent == 1 || getppid() != parent { exit(0) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}

private final class Lab: NSObject, NSApplicationDelegate {
    let child = Process()
    let input = Pipe()
    var events: WindowEvents!
    var wm: Windows!
    var report: Report!
    var windows = [Window]()
    var expected = [Rect]()
    var finishing = false
    var started: Double = 0
    var now: Double { ProcessInfo.processInfo.systemUptime }
    var frames: [Rect] { windows.compactMap { $0.frame } }
    var hidden: Bool { NSRunningApplication(processIdentifier:child.processIdentifier)?.isHidden == true }
    var cancelled: Bool { FileManager.default.fileExists(atPath:path("stop").path) }

    func later(_ delay: Double, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let job = try JSONDecoder().decode(Job.self,from:Data(contentsOf:path("running.json")))
            _ = try LabRequest.parse(job.request.operation.rawValue,job.request.count)
            report = Report(job:job,area:Rect(0,0,0,0))
            guard AXIsProcessTrusted(), let screen = NSScreen.screens.first else {
                finish("AX permission or GUI unavailable"); return
            }
            let f = screen.visibleFrame
            report.area = Rect(Int(f.minX),Int(screen.frame.maxY-f.maxY),Int(f.width),Int(f.height))
            child.executableURL = Bundle.main.executableURL
            child.arguments = ["--fixture"]
            child.standardInput = input
            try child.run()
            wm = Windows(fixturePID:child.processIdentifier)
            started = now
            later(0.3, discover)
        } catch {
            NSLog("lab startup %@",String(describing:error))
            if report == nil { exit(2) }
            finish("fixture startup failed")
        }
    }
    func discover() {
        guard child.isRunning, !cancelled, now-started < 8 else { finish("fixture unavailable"); return }
        wm.scan(quick:true)
        windows = wm.order
        guard windows.count == 3, frames.count == 3 else { later(0.2,discover); return }
        events = WindowEvents(wm,fixture:child.processIdentifier)
        events.start()
        report.initial = frames
        expected = report.area.tiles(3)
        wm.apply()
        func ready() {
            if wm.arranging && now-started < 10 { later(0.05,ready); return }
            guard frames.count == 3, zip(expected,frames).allSatisfy({ $0.filled(by:$1) }) else {
                finish("initial placement failed")
                return
            }
            next()
        }
        later(0.1,ready)
    }

    func next() {
        guard !finishing else { return }
        if cancelled || !child.isRunning { finish("stopped"); return }
        let i = report.steps.count
        if i == report.job.request.count { finish(nil); return }
        if report.job.request.operation == .split {
            split(i)
            return
        }
        if report.job.request.operation == .lifecycle {
            lifecycle(i)
            return
        }
        let before = frames
        guard before.count == 3 else { finish("missing fixture"); return }
        let swap = report.job.request.operation == .swap
        let hide = !swap && i % 2 == 0
        let t = now
        if swap {
            expected.swapAt(0,1)
            let index = i % 2
            let direction: Direction = i % 2 == 0 ? .right : .left
            // Always move the same window. A different neighbor is a test failure.
            let source = windows[0]
            if wm.order.count != 3 || wm.order[index] != source { finish("unexpected order"); return }
            wm.navigate(from:source,toward:direction,moving:true)
        } else {
            events.beforeSwitch()
            wm.spaces.select(hide ? 2 : 1)
            wm.apply(switching:true)
        }
        var samples = [Sample]()
        var settled: Double?
        func poll() {
            let elapsed = now-t
            let f = frames
            let h = hidden
            samples.append(Sample(ms:elapsed*1000,frames:f,hidden:h))
            let correct = h == hide && (hide || (f.count == 3 &&
                zip(expected,f).allSatisfy { $0.filled(by:$1) }))
            if !correct || wm.arranging { settled = nil }
            else if settled == nil { settled = now }
            let stable = settled.map { now-$0 >= 0.08 } ?? false
            let thirdMoved = swap && f.count == 3 && f[2] != before[2]
            let stop = cancelled || !child.isRunning || thirdMoved
            if !stable && elapsed < 5 && !stop {
                later(0.016,poll)
                return
            }
            let coverage = h ? nil : Coverage(report.area,f)
            let count = samples.filter { isIntermediate(before,expected,$0.frames) }.count
            report.steps.append(Measurement(index:i+1,durationMS:((settled ?? now)-t)*1000, confirmedMS:elapsed*1000,
                intermediateSamples:count,coverage:coverage,samples:samples))
            NSLog("lab step=%d ms=%.1f intermediate=%d stable=%d",i+1,elapsed*1000,count,stable ? 1 : 0)
            if stop || !stable || (coverage?.overlap ?? 0) > 0 || (coverage?.outside ?? 0) > 0 {
                finish(thirdMoved ? "third window moved" : (stop ? "stopped" : "geometry or visibility mismatch at step \(i+1)"))
            } else { later(0.01,next) }
        }
        poll()
    }

    // A single app spans two workspaces. Hiding the app would hide
    // the active window as well, so validate off-screen parking separately.
    func split(_ i: Int) {
        let t = now
        events.beforeSwitch()
        switch i % 4 {
        case 0: wm.spaces.move(windows[2],to:2)
        case 1: wm.spaces.select(2)
        case 2: wm.spaces.select(1)
        default: wm.spaces.move(windows[2],to:1)
        }
        wm.apply(switching:true)
        var samples = [Sample]()
        let active = windows.filter { wm.spaces.owner[$0] == wm.spaces.current }
        func poll() {
            let elapsed = (now-t)*1000
            let f = frames
            let visible = active.compactMap { $0.frame }
            let c = Coverage(report.area,visible)
            let parked = windows.filter { !active.contains($0) }.compactMap { $0.frame }
            let hiddenArea = report.area.width * report.area.height - Coverage(report.area,parked).gap
            let h = hidden
            samples.append(Sample(ms:elapsed,frames:f,hidden:h))
            let ok = !wm.arranging && !h && f.count == 3 && visible.count == active.count &&
                c.overlap == 0 && c.gap == 0 && c.outside == 0 && hiddenArea <= 64
            if !ok && elapsed < 3500 && !cancelled && child.isRunning {
                later(0.04,poll)
                return
            }
            report.steps.append(Measurement(index:i+1,durationMS:elapsed,confirmedMS:elapsed,
                intermediateSamples:0,coverage:c,samples:samples))
            NSLog("split step=%d visible=%d parkedArea=%d ok=%d",i+1,visible.count,hiddenArea,ok ? 1 : 0)
            if ok { later(0.1,next) } else { finish("split mismatch at step \(i+1)") }
        }
        later(0.12,poll)
    }

    func lifecycle(_ i: Int) {
        let count = i % 2 == 0 ? 4 : 3
        let t = now
        do { try input.fileHandleForWriting.write(contentsOf:Data([count == 4 ? 1 : 0])) }
        catch { finish("fixture pipe failed"); return }
        var samples = [Sample]()
        func poll() {
            let f = wm.order.compactMap { $0.frame }
            let elapsed = (now-t)*1000
            let c = Coverage(report.area,f)
            samples.append(Sample(ms:elapsed,frames:f,hidden:false))
            let ok = !wm.arranging && wm.order.count == count && f.count == count &&
                c.overlap == 0 && c.gap == 0 && c.outside == 0
            if !ok && elapsed < 4000 && !cancelled && child.isRunning {
                later(0.04,poll)
                return
            }
            report.steps.append(Measurement(index:i+1,durationMS:elapsed,confirmedMS:elapsed,
                intermediateSamples:0,coverage:c,samples:samples))
            NSLog("lifecycle count=%d observed=%d ok=%d ms=%.1f",count,wm.order.count,ok ? 1 : 0,elapsed)
            if ok { later(0.1,next) } else { finish("lifecycle mismatch") }
        }
        later(0.04,poll)
    }

    func finish(_ error:String?) {
        if finishing { return }
        finishing = true
        events = nil
        report.error = error
        guard child.isRunning, report.initial.count == 3 else { publish(); return }
        func restore() {
            if wm.arranging { later(0.05,restore); return }
            wm.restoreSession(original:true) { ok in
                self.report.restored = ok && !self.hidden && self.frames == self.report.initial
                if !self.report.restored && self.report.error == nil { self.report.error = "restore failed" }
                self.publish()
            }
        }
        restore()
    }
    func publish() {
        if child.isRunning { child.terminate() }
        do {
            try save(report!,report.job.id.uuidString+".json")
            try save(report!,"results.json")
            exit(report.error == nil ? 0 : 1)
        } catch { NSLog("lab save %@",String(describing:error)); exit(2) }
    }
}

func labEntry() {
    let args = CommandLine.arguments
    guard args.count > 1 else { return }
    switch args[1] {
    case "--submit":
        do {
            guard args.count == 4, let n = Int(args[3]) else { throw LabRequest.Invalid.request }
            let job = Job(id:UUID(),request:try LabRequest.parse(args[2],n))
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let temp = job.id.uuidString+".tmp"
            try save(job,temp)
            defer { try? FileManager.default.removeItem(at:path(temp)) }
            try FileManager.default.moveItem(at:path(temp),to:path("commands.json"))
            print(job.id.uuidString)
            exit(0)
        } catch { print("Invalid request or queue occupied: \(error)"); exit(2) }
    case "--fixture", "--lab":
        let app = NSApplication.shared
        let fixture = args[1] == "--fixture"
        app.setActivationPolicy(fixture ? .regular : .accessory)
        let delegate: NSApplicationDelegate = fixture ? Fixture() : Lab()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        exit(2)
    default: return
    }
}

#endif
