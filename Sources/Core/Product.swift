import Foundation

public struct Settings: Codable {
    public enum Modifier: String, Codable { case command, option, control, commandOption }
    public var modifier: Modifier = .command
    public var startOnLaunch = true
    public var hideApps = true
    public var floatingApps: [String] = []
    public init() {}

    public enum Invalid: Error { case unexpectedKey }
    public static func load(_ data: Data) throws -> Settings {
        struct Options: Decodable {
            let modifier: Modifier?
            let startOnLaunch: Bool?
            let hideApps: Bool?
            let floatingApps: [String]?
        }
        guard let fields = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              Set(fields.keys).isSubset(of:["modifier","hideApps","floatingApps","startOnLaunch"]),
              !fields.values.contains(where: { $0 is NSNull }) else { throw Invalid.unexpectedKey }
        let options = try JSONDecoder().decode(Options.self,from:data)
        var result = Settings()
        result.modifier = options.modifier ?? .command
        result.startOnLaunch = options.startOnLaunch ?? true
        result.hideApps = options.hideApps ?? true
        result.floatingApps = options.floatingApps ?? []
        return result
    }
}

public struct FocusHistory<ID:Equatable> {
    private var recent: [Int:ID] = [:]
    public init() {}
    public mutating func remember(_ id: ID,on n: Int) { recent[n] = id }
    public func pick(on n: Int,among ids: [ID]) -> ID? {
        if let id = recent[n], ids.contains(id) { return id }
        return ids.first
    }
}

extension Rect {
    public func recover(on areas: [Rect]) -> Rect {
        guard !areas.isEmpty else { return self }
        let a = areas[screen(in:areas) ?? 0]
        let w = min(width,a.width), h = min(height,a.height)
        return Rect(max(a.x,min(x,a.x+a.width-w)),max(a.y,min(y,a.y+a.height-h)),w,h)
    }
}

public struct WindowMode: Equatable {
    public var isFloating = false
    public var isGlobal = false
    public static let tiled = Self()
    public static let floating = Self(isFloating:true)
    public var showsEverywhere: Bool { isFloating && isGlobal }

    public func visible(owner: Int?, current: Int) -> Bool {
        showsEverywhere || owner == current
    }
}

extension FocusHistory {
    public mutating func replace(_ old: ID, with new: ID) {
        for n in Array(recent.keys) where recent[n] == old { recent[n] = new }
    }
}
