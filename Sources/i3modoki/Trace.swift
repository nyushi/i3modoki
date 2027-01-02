import Foundation
import Core

// Only the packaged app records diagnostics. Never collect titles or typed text.
enum Trace {
    private static let queue = DispatchQueue(label: "i3modoki.trace")
    private static let lock = NSLock()
    private static var buffer = BoundedTraceBuffer(capacity: 256 * 1024)
    private static var writing = false
    private static let maxFileBytes = 4_000_000
    // Accessed only by the serial writer.
    private static var retryAfter = -Double.infinity
    private static let logURL: URL? = {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return nil }
        return bundle.deletingLastPathComponent().appendingPathComponent("placement.log")
    }()

    static func log(_ message: @autoclosure () -> String) {
        guard let url = logURL else { return }
        let line = Data("\(Date().timeIntervalSince1970) \(message())\n".utf8)
        lock.lock()
        buffer.append(line)
        let launchWriter = !writing
        writing = true
        lock.unlock()
        // At most one pending writer, with one bounded batch in flight.
        if launchWriter { queue.async { drain(to:url) } }
    }

    private static func drain(to url: URL) {
        while true {
            lock.lock()
            let (data, dropped) = buffer.drain()
            if data.isEmpty && dropped == 0 {
                writing = false
                lock.unlock()
                return
            }
            lock.unlock()
            let now = ProcessInfo.processInfo.systemUptime
            // An unwritable directory or failed rotation must not grow the log or flood NSLog.
            guard now >= retryAfter else { continue }
            var batch = data
            if dropped > 0 { batch.append(Data("\(Date().timeIntervalSince1970) trace dropped=\(dropped)\n".utf8)) }
            if !BoundedTraceFile.append(batch,to:url,limit:maxFileBytes) {
                retryAfter = now + 60
                NSLog("placement.log unavailable; retrying after 60 seconds")
            }
        }
    }

}
