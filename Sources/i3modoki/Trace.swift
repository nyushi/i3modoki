import Foundation

// Only the packaged app records diagnostics. Never collect titles or typed text.
enum Trace {
    private static let queue = DispatchQueue(label: "i3modoki.trace")
    private static let logURL: URL? = {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return nil }
        return bundle.deletingLastPathComponent().appendingPathComponent("placement.log")
    }()

    static func log(_ message: @autoclosure () -> String) {
        guard let url = logURL else { return }
        let line = Data("\(Date().timeIntervalSince1970) \(message())\n".utf8)
        queue.async {
            let flags = O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK
            var fd = open(url.path, flags, 0o600)
            guard fd >= 0 else { NSLog("placement.log unavailable"); return }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { return }
            if info.st_size >= 4_000_000 {
                let old = url.appendingPathExtension("previous")
                if rename(url.path,old.path) == 0 {
                    close(fd)
                    fd = open(url.path, flags | O_EXCL, 0o600)
                    guard fd >= 0 else { return }
                }
            }
            _ = line.withUnsafeBytes { write(fd,$0.baseAddress,line.count) }
        }
    }
}
