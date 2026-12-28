// Move a connected shared edge. Two rows of a 2x2 grid can resize
// independently, while a spanning neighbour joins both rows.
public func resizedTiles(_ tiles: [Rect], source: Int, before: Rect, after: Rect,
                         minimums: [Limit]) -> [Rect] {
    guard tiles.indices.contains(source), minimums.count == tiles.count else { return tiles }
    var result = tiles
    func move(horizontal: Bool, trailing: Bool, delta: Int) {
        guard delta != 0 else { return }
        func start(_ r: Rect) -> Int { horizontal ? r.x : r.y }
        func size(_ r: Rect) -> Int { horizontal ? r.width : r.height }
        func end(_ r: Rect) -> Int { start(r) + size(r) }
        func span(_ r: Rect) -> Range<Int> {
            horizontal ? r.y..<(r.y+r.height) : r.x..<(r.x+r.width)
        }
        let edge = trailing ? end(tiles[source]) : start(tiles[source])
        let adjacent = tiles.indices.filter { start(tiles[$0]) == edge || end(tiles[$0]) == edge }
        var members: Set<Int> = [source]
        var queue = [source]
        while let i = queue.popLast() {
            for j in adjacent where !members.contains(j) &&
                span(tiles[i]).overlaps(span(tiles[j])) {
                members.insert(j)
                queue.append(j)
            }
        }
        let left = members.filter { end(tiles[$0]) == edge }
        let right = members.filter { start(tiles[$0]) == edge }
        guard !left.isEmpty, !right.isEmpty else { return }
        func slack(_ i: Int) -> Int {
            max(0,size(result[i]) - (horizontal ? minimums[i].width : minimums[i].height))
        }
        let d = min(right.map(slack).min()!,max(-left.map(slack).min()!,delta))
        for i in members {
            let r = result[i]
            let offset = right.contains(i) ? d : 0
            let growth = right.contains(i) ? -d : d
            result[i] = horizontal ? Rect(r.x+offset,r.y,r.width+growth,r.height)
                                   : Rect(r.x,r.y+offset,r.width,r.height+growth)
        }
    }
    if before.width != after.width {
        move(horizontal:true,trailing:false,delta:after.x-before.x)
        move(horizontal:true,trailing:true,delta:after.x+after.width-before.x-before.width)
    }
    if before.height != after.height {
        move(horizontal:false,trailing:false,delta:after.y-before.y)
        move(horizontal:false,trailing:true,delta:after.y+after.height-before.y-before.height)
    }
    // A corner drag can cross independently aligned seams.
    for (i,r) in result.enumerated() where r.screen(in:Array(result.prefix(i))) != nil { return tiles }
    func area(_ group: [Rect]) -> Int { group.reduce(0) { $0 + $1.width * $1.height } }
    return area(result) == area(tiles) ? result : tiles
}
