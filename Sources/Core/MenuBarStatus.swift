/// Pure menu-bar presentation. Window-management behavior is not affected.
public struct MenuBarStatus {
    public let title: String
    public let accessibilityLabel: String

    public init(trusted: Bool, restoring: Bool, overview: Bool, active: Bool,
                workspaceNumbers: String, warning: Bool) {
        let state = !trusted ? "Setup" : restoring ? "Restoring…" :
            overview ? "Overview" : active ? workspaceNumbers : "Stopped"
        title = state + (warning ? " !" : "")
        let spoken = active && trusted && !restoring && !overview
            ? "Workspaces \(workspaceNumbers)" : state
        accessibilityLabel = "i3modoki · \(spoken)" + (warning ? " · Warning" : "")
    }
}
