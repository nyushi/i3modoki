import Foundation

public func versionLabel(_ info: [String: Any]?) -> String {
    guard let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty else { return "dev" }
    guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return version }
    return "\(version) (\(build))"
}

// Independent of the permission UI: merely viewing or granting permission
// must not restart tiling if startup was disabled or the user paused it.
public struct AccessibilityStartState {
    public enum Action: Equatable { case none, start, request, suspendAndRequest }
    public private(set) var startWhenTrusted = false
    public init() {}

    public mutating func launch(autoStart: Bool, trusted: Bool) -> Action {
        startWhenTrusted = autoStart && !trusted
        guard autoStart else { return .none }
        return trusted ? .start : .request
    }

    public mutating func permissionChanged(trusted: Bool, active: Bool) -> Action {
        if !trusted && active {
            startWhenTrusted = true
            return .suspendAndRequest
        }
        if trusted && startWhenTrusted {
            startWhenTrusted = false
            return .start
        }
        return .none
    }

    public mutating func stop() { startWhenTrusted = false }
}

public struct Settings: Codable {
    public enum Modifier: String, Codable { case command, option, control, commandOption }
    public var modifier: Modifier = .command
    public var startOnLaunch = true
    public var hideApps = true
    public var appWorkspaces: [String: Int] = [:]
    public var floatingApps: [String] = []
    public init() {}

    public enum Invalid: Error { case unexpectedKey, invalidWorkspace }
    public static func load(_ data: Data) throws -> Settings {
        struct Options: Decodable {
            let modifier: Modifier?
            let startOnLaunch: Bool?
            let hideApps: Bool?
            let appWorkspaces: [String: Int]?
            let floatingApps: [String]?
        }
        guard let fields = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              Set(fields.keys).isSubset(of:["modifier","hideApps","floatingApps","startOnLaunch","appWorkspaces"]),
              !fields.values.contains(where: { $0 is NSNull }) else { throw Invalid.unexpectedKey }
        let options = try JSONDecoder().decode(Options.self,from:data)
        var result = Settings()
        result.modifier = options.modifier ?? .command
        result.startOnLaunch = options.startOnLaunch ?? true
        result.hideApps = options.hideApps ?? true
        result.floatingApps = options.floatingApps ?? []
        result.appWorkspaces = options.appWorkspaces ?? [:]
        guard result.appWorkspaces.allSatisfy({ !$0.key.isEmpty && workspaceNumbers.contains($0.value) })
        else { throw Invalid.invalidWorkspace }
        return result
    }
}

// A process can outlive all of its windows. Only termination resets its rule.
public struct LaunchWorkspaces {
    private var assigned = Set<Int32>()
    public var rules: [String: Int] = [:]
    public init() {}

    public mutating func take(pid: Int32, bundle: String?) -> Int? {
        guard let bundle, let workspace = rules[bundle],
              assigned.insert(pid).inserted else { return nil }
        return workspace
    }

    public mutating func terminated(_ pid: Int32) {
        assigned.remove(pid)
    }
}

public struct FocusHistory<ID:Equatable> {
    private var recent: [Int:ID] = [:]
    public init() {}
    public mutating func remember(_ id: ID,on n: Int) { recent[n] = id }
    public mutating func forget(_ id: ID) { for n in Array(recent.keys) where recent[n] == id { recent[n] = nil } }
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

public struct WindowMode: Equatable, Codable {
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
