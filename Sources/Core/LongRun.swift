import Foundation
import Darwin

/// Preserve fast Mission Control detection after startup, input and activation.
public struct OverviewPollingPolicy {
    private var fastUntil: Double
    public init(at now: Double) { fastUntil = now + 3 }
    public mutating func activity(at now: Double) { fastUntil = max(fastUntil, now + 3) }
    public func delay(at now: Double, active: Bool, sleeping: Bool) -> Double? {
        guard !sleeping else { return nil }
        return active || now < fastUntil ? 0.15 : 0.25
    }
}

/// Low-rate liveness reconciliation must also visit hidden workspaces without
/// turning every visible-window audit into a full application scan.
public struct HiddenAuditCursor {
    private var previous: Int32?
    public init() {}
    public mutating func next(_ pids: Set<Int32>) -> Int32? {
        let result = previous.flatMap { after in pids.filter { $0 > after }.min() } ?? pids.min()
        previous = result
        return result
    }
}

/// Bound trace memory independently of disk throughput. The writer drains the
/// whole batch; if overloaded, new records are counted rather than retained.
public struct BoundedTraceBuffer {
    public let capacity: Int
    private var bytes = Data()
    private var dropped = 0
    public init(capacity: Int) { self.capacity = max(0, capacity) }
    public mutating func append(_ line: Data) {
        guard line.count <= capacity - bytes.count else {
            if dropped < Int.max { dropped += 1 }
            return
        }
        bytes.append(line)
    }
    public mutating func drain() -> (Data, Int) {
        let batch = (bytes, dropped)
        bytes = Data()
        dropped = 0
        return batch
    }
}

/// Single-writer, size-limited trace file with one previous generation.
public enum BoundedTraceFile {
    public static func append(_ data: Data, to url: URL, limit: Int) -> Bool {
        let flags = O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK
        var fd = open(url.path, flags, 0o600)
        guard fd >= 0 else { return false }
        defer { if fd >= 0 { close(fd) } }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { return false }
        guard limit > 0, data.count <= limit else { return false }
        // Stop on rotation failure; do not keep appending an unbounded file.
        if info.st_size > off_t(limit - data.count) {
            let old = url.appendingPathExtension("previous")
            guard rename(url.path,old.path) == 0 else { return false }
            close(fd)
            fd = open(url.path, flags | O_EXCL, 0o600)
            guard fd >= 0 else { return false }
        }
        return data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return data.isEmpty }
            var offset = 0
            while offset < data.count {
                let n = write(fd,base.advanced(by:offset),data.count-offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                offset += n
            }
            return true
        }
    }
}
