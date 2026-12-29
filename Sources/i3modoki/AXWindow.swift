import AppKit
import ApplicationServices
import Core

func readAX(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}

struct Window: Hashable {
    let ax: AXUIElement
    let pid: pid_t
    static func == (a: Window, b: Window) -> Bool { CFEqual(a.ax, b.ax) }
    func hash(into h: inout Hasher) { h.combine(CFHash(ax)) }

    var position: CGPoint? {
        guard let v = readAX(ax, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &point) ? point : nil
    }

    @discardableResult
    func write<T>(_ key: String, _ type: AXValueType, _ value: T) -> AXError {
        withAnimationSuppressed { _ in rawWrite(key,type,value) }
    }

    func withAnimationSuppressed<T>(_ body: (Bool) -> T) -> T {
        let app = AXUIElementCreateApplication(pid)
        let key = "AXEnhancedUserInterface"
        let initial = readAX(app,key) as? Bool
        return withEnhancedUIOff(initial, set: { enabled in
            let result = AXUIElementSetAttributeValue(app,key as CFString,
                enabled ? kCFBooleanTrue : kCFBooleanFalse)
            Trace.log("enhancedUI pid=\(pid) set=\(enabled) result=\(result.rawValue)")
            return result == .success
        }, restorationFailed: {
            NSLog("AXEnhancedUserInterface restore failed pid=%d",pid)
            Trace.log("enhancedUI restore FAILED pid=\(pid)")
        }) { ready in
            Trace.log("enhancedUI pid=\(pid) initial=\(String(describing:initial)) ready=\(ready)")
            return body(ready)
        }
    }

    func writeFrame(_ r: Rect, steps: [PlacementStep]) {
        for step in steps { _ = rawStep(step, target: r) }
    }

    func writeStep(_ step: PlacementStep, target: Rect) -> AXError {
        withAnimationSuppressed { _ in rawStep(step, target: target) }
    }

    private func rawStep(_ step: PlacementStep, target r: Rect) -> AXError {
        let result: AXError
        switch step {
        case .move: result = rawWrite(kAXPositionAttribute, .cgPoint, CGPoint(x: r.x, y: r.y))
        case .size: result = rawWrite(kAXSizeAttribute, .cgSize, CGSize(width: r.width, height: r.height))
        }
        Trace.log("write id=\(CFHash(ax)) step=\(step) result=\(result.rawValue)")
        return result
    }

    private func rawWrite<T>(_ key: String, _ type: AXValueType, _ value: T) -> AXError {
        var copy = value
        guard let encoded = withUnsafePointer(to: &copy, { AXValueCreate(type, $0) }) else { return .illegalArgument }
        let result = AXUIElementSetAttributeValue(ax, key as CFString, encoded)
        if result != .success { NSLog("AX %@ error %d", key, result.rawValue) }
        return result
    }
}

extension Window {
    var hidden: Bool {
        return NSRunningApplication(processIdentifier: pid)?.isHidden != false
    }

    var canMove: Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(ax,kAXPositionAttribute as CFString,&writable) == .success &&
            writable.boolValue
    }

    var canTile: Bool {
        [kAXPositionAttribute,kAXSizeAttribute].allSatisfy { key in
            var writable = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(ax, key as CFString, &writable) == .success &&
                writable.boolValue
        }
    }

    func place(_ r: Rect) {
        withAnimationSuppressed { _ in writeFrame(r,steps:[.size,.move,.size]) }
    }

    var available: Bool {
        readAX(ax, kAXMinimizedAttribute) as? Bool == false &&
        readAX(ax, "AXFullScreen") as? Bool != true
    }

    var frame: Rect? {
        var values: CFArray?
        let keys = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        if AXUIElementCopyMultipleAttributeValues(ax, keys, [], &values) == .success,
           let pair = values as? [AnyObject], pair.count == 2,
           CFGetTypeID(pair[0]) == AXValueGetTypeID(), CFGetTypeID(pair[1]) == AXValueGetTypeID() {
            var origin = CGPoint.zero
            var dimensions = CGSize.zero
            if AXValueGetValue(pair[0] as! AXValue, .cgPoint, &origin),
               AXValueGetValue(pair[1] as! AXValue, .cgSize, &dimensions),
               dimensions.width > 0, dimensions.height > 0 {
                return Rect(Int(origin.x), Int(origin.y), Int(dimensions.width), Int(dimensions.height))
            }
        }
        // Some applications only implement individual attribute reads.
        guard let p = position, let value = readAX(ax, kAXSizeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return Rect(Int(p.x), Int(p.y), Int(size.width), Int(size.height))
    }

    func focus() {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        let activated = app.activate(options: [.activateIgnoringOtherApps])
        let result = AXUIElementSetAttributeValue(ax, kAXMainAttribute as CFString, kCFBooleanTrue)
        let raised = AXUIElementPerformAction(ax, kAXRaiseAction as CFString)
        if !activated || result != .success || raised != .success {
            NSLog("Focus pid=%d activated=%d main=%d raise=%d", pid, activated, result.rawValue, raised.rawValue)
        }
    }
}
