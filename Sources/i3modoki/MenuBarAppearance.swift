import AppKit
import Core

/// Keep the status item visually consistent with other Modoki menu-bar tools.
enum MenuBarAppearance {
    static func icon() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let symbol = NSImage(systemSymbolName: "rectangle.split.2x1",
                             accessibilityDescription: "i3modoki")
            ?? NSImage(systemSymbolName: "rectangle.split.2x2",
                       accessibilityDescription: "i3modoki")
        let image = symbol?.withSymbolConfiguration(config) ?? symbol
        image?.isTemplate = true
        return image
    }

    static func title(_ presentation: MenuBarStatus, current: Int, hasIcon: Bool) -> NSAttributedString {
        let label = (hasIcon ? "" : "i3modoki · ") + presentation.title
        let font = NSFont.menuBarFont(ofSize: 0)
        let text = NSMutableAttributedString(string: label, attributes: [.font: font])
        let selected = (label as NSString).range(of: "[\(current)]")
        if selected.location != NSNotFound {
            text.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: font.pointSize), range: selected)
        }
        return text
    }
}
