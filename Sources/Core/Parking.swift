public struct ParkingCorner {
    public let x, y: Int

    // AX coordinates grow downwards. No other display can extend below this edge.
    public init?(_ screens: [Rect]) {
        guard let screen = screens.max(by: {
            ($0.y + $0.height, $0.x + $0.width) < ($1.y + $1.height, $1.x + $1.width)
        }) else { return nil }
        x = screen.x + screen.width - 1
        y = screen.y + screen.height - 1
    }

    public func contains(x: Int, y: Int) -> Bool {
        // Some apps keep 40 points of title bar inside the display.
        (x >= self.x - 39 && y >= self.y) || (x >= self.x && y >= self.y - 51)
    }
}
