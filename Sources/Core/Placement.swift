public enum PlacementStep { case move, size }

extension Rect {
    public func needsGrowth(from f: Rect) -> Bool {
        width - f.width > 1 || height - f.height > 1
    }

    public func placement(from f: Rect) -> [PlacementStep] {
        let move = x != f.x || y != f.y
        let resize = width != f.width || height != f.height
        if !move { return resize ? [.size] : [] }
        if !resize { return [.move] }
        // Growing at the old origin can clip the window against the screen edge.
        return width > f.width || height > f.height ? [.move,.size] : [.size,.move]
    }
}

extension Rect {
    public func filled(by f: Rect) -> Bool { containsFrame(f) && !needsGrowth(from: f) }
    public func nextCorrection(from f: Rect) -> PlacementStep? {
        if filled(by: f) { return nil }
        if f.width > width || f.height > height { return .size }
        if f.x != x || f.y != y { return .move }
        return .size
    }
}

public struct SlotTransition {
    public enum Decision: Equatable { case wait, write(PlacementStep), done, failed }
    private let serialized: Bool
    public init(serialized: Bool = false) { self.serialized = serialized }

    // AX can return success well before the application's animation ends.
    public mutating func didWrite(at time: Double) {
        lastWrite = time
    }
    private var previous: Rect?
    private var stableSince = 0.0
    private var lastWrite: Double?
    private var lastStep: PlacementStep?
    private var moves = 0
    private var resizes = 0

    // Time is monotonic seconds. Movement of either coordinate or dimension
    // resets the quiet period, including when the next correction changes.
    public mutating func observe(_ frame: Rect, target: Rect, at time: Double, allowGrid: Bool = false) -> Decision {
        if frame != previous {
            previous = frame
            stableSince = time
        }
        // iTerm2 can report a provisional destination, then overwrite it.
        // Gate both completion and retries, including rollback writes.
        if serialized, let lastWrite,
           time - lastWrite < 0.28 || time - stableSince < 0.10 { return .wait }
        if allowGrid && resizes >= 2 && target.fitsGrid(frame),
           time - stableSince >= 0.10, time - (lastWrite ?? time) >= 0.12 {
            return .done
        }
        guard let step = target.nextCorrection(from:frame) else {
            return time - stableSince >= 0.032 ? .done : .wait
        }
        if let lastWrite {
            // A completed first operation can advance to the second one.
            // Only retries and in-flight corrections need the longer interval.
            let confirmed = (lastStep == .size && step == .move &&
                             frame.width == target.width && frame.height == target.height) ||
                            (lastStep == .move && step == .size &&
                             frame.x == target.x && frame.y == target.y)
            let advance = confirmed && moves + resizes == 1 && time - stableSince >= 0.016
            if !advance && (time - stableSince < 0.08 || time - lastWrite < 0.12) { return .wait }
        }
        switch step {
        case .move:
            guard moves < 3 else { return .failed }
            moves += 1
        case .size:
            guard resizes < 3 else { return .failed }
            resizes += 1
        }
        lastStep = step
        lastWrite = time
        return .write(step)
    }
}

extension SlotTransition {
    public mutating func followUp(_ frame: Rect, target: Rect, at time: Double) -> PlacementStep? {
        guard !serialized, moves + resizes == 1, let step = target.nextCorrection(from:frame),
              step != lastStep else { return nil }
        switch step {
        case .move:
            guard frame.width == target.width && frame.height == target.height else { return nil }
            moves += 1
        case .size:
            guard frame.x == target.x && frame.y == target.y else { return nil }
            resizes += 1
        }
        previous = frame
        stableSince = time
        lastStep = step
        lastWrite = time
        return step
    }
}

extension Rect {
    // Retain the full tile when a grid-sized application left a gap.
    // Discard stale tiles after a manual move or expansion.
    public func slotForSwap(actual: Rect) -> Rect {
        x == actual.x && y == actual.y && containsFrame(actual) ? self : actual
    }

    public func fitsGrid(_ actual: Rect) -> Bool {
        x == actual.x && y == actual.y && containsFrame(actual) &&
        width - actual.width <= min(16, width / 20) &&
        height - actual.height <= min(24, height / 20)
    }
}

extension SlotTransition {
    // Issue both dimensions in one run-loop turn, like initial placement.
    // Account for both writes so polling won't immediately repeat either.
    public mutating func beginSwap(_ frame: Rect, target: Rect, at time: Double) -> [PlacementStep] {
        guard !serialized, previous == nil, !target.filled(by: frame) else { return [] }
        let steps = target.frameSteps(from: frame)
        previous = frame
        stableSince = time
        lastWrite = time
        lastStep = steps.last
        moves = steps.contains(.move) ? 1 : 0
        resizes = steps.contains(.size) ? 1 : 0
        return steps
    }
}

// Synchronous scope only. Never leave the app modified across a run-loop turn.
public func withEnhancedUIOff<T>(_ initial: Bool?, set: (Bool) -> Bool,
                                 restorationFailed: () -> Void,
                                 body: (Bool) throws -> T) rethrows -> T {
    guard initial == true else { return try body(initial == false) }
    guard set(false) else { return try body(false) }
    defer {
        if !set(true) && !set(true) { restorationFailed() }
    }
    return try body(true)
}

extension Rect {
    public func frameSteps(from old: Rect) -> [PlacementStep] {
        let steps = placement(from:old)
        return steps.count == 2 ? [.size,.move,.size] : steps
    }
}
