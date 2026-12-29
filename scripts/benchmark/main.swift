import Dispatch

// Exercise a skewed tree (successive edge splits) and the automatic grid.
for count in [3, 12, 32] {
    let area = Rect(0, 0, 3840, 2160)
    let limits = Array(repeating: Limit(width: 100, height: 100), count: count)
    let row = (0..<count).map { Rect($0 * (3840 / count), 0, 3840 / count, 2160) }
    let tree = SplitTree.read(row, in: area)!
    func measure(_ name: String, _ operation: (Rect) -> [Rect]?) {
        let iterations = 120000 / count
        var checksum = 0
        let samples = (0..<7).map { _ -> UInt64 in
            let start = DispatchTime.now().uptimeNanoseconds
            for i in 0..<iterations {
                let bounds = Rect(0, 0, 3840 + i % 19, 2160)
                checksum += operation(bounds)![i % count].width
            }
            return (DispatchTime.now().uptimeNanoseconds - start) / UInt64(iterations)
        }
        print(name, count, samples.sorted()[3], "ns/op", checksum)
    }
    measure("frames") { tree.frames(in: $0, limits: limits) }
    measure("grid") { $0.layout(limits) }
}
