public struct LabRequest: Codable {
    public enum Operation: String, Codable { case swap, `switch`, lifecycle, split }
    public let operation: Operation
    public let count: Int
    public enum Invalid: Error { case request }
    public static func parse(_ name: String, _ n: Int) throws -> Self {
        guard let op = Operation(rawValue:name), (1...100).contains(n) else { throw Invalid.request }
        return Self(operation:op,count:n)
    }
}

public struct Coverage: Codable {
    public let gap, overlap, outside: Int

    // Sweep clipped rectangles so overlap cannot cancel a gap of the same size.
    public init(_ area: Rect, _ frames: [Rect]) {
        let clipped = frames.compactMap { f -> Rect? in
            let x = max(f.x,area.x), y = max(f.y,area.y)
            let w = min(f.x+f.width,area.x+area.width)-x
            let h = min(f.y+f.height,area.y+area.height)-y
            return w > 0 && h > 0 ? Rect(x,y,w,h) : nil
        }
        let edges = Set(clipped.flatMap { [$0.x,$0.x+$0.width] }).sorted()
        var covered = 0
        for (l,r) in zip(edges,edges.dropFirst()) {
            var y = area.y
            for f in clipped.sorted(by: { $0.y < $1.y }) where f.x <= l && f.x+f.width >= r {
                let bottom = f.y+f.height
                covered += max(0,bottom-max(y,f.y))*(r-l)
                y = max(y,bottom)
            }
        }
        let inside = clipped.reduce(0) { $0+$1.width*$1.height }
        gap = area.width*area.height-covered
        overlap = inside-covered
        outside = frames.reduce(0) { $0+$1.width*$1.height }-inside
    }
}

public func isIntermediate(_ start: [Rect], _ end: [Rect], _ actual: [Rect]) -> Bool {
    guard start.count == end.count, end.count == actual.count else { return false }
    return actual.indices.contains { actual[$0] != start[$0] && actual[$0] != end[$0] }
}
