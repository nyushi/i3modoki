import AppKit
import Core

// A passive overlay: never take focus or intercept the drag's mouse-up.
final class DropPreview {
    private let panel: NSPanel

    init() {
        panel = NSPanel(contentRect:.zero, styleMask:[.borderless,.nonactivatingPanel],
                        backing:.buffered, defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient,.ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        let color = NSColor.controlAccentColor
        view.layer?.backgroundColor = color.withAlphaComponent(0.17).cgColor
        view.layer?.borderColor = color.withAlphaComponent(0.9).cgColor
        view.layer?.borderWidth = 3
        view.layer?.cornerRadius = 9
        panel.contentView = view
    }

    func show(_ rect: Rect) {
        guard let top = NSScreen.screens.first?.frame.maxY else { return }
        let frame = NSRect(x:CGFloat(rect.x), y:top-CGFloat(rect.y+rect.height),
                           width:CGFloat(rect.width),height:CGFloat(rect.height))
        panel.setFrame(frame.insetBy(dx:4,dy:4),display:true,animate:false)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}
