import AppKit

// A fresh panel per flash keeps a previous fade from affecting a rapid switch.
final class WorkspaceIndicator {
    private var panels = [NSPanel]()
    private var dismissal: DispatchWorkItem?

    func clear() {
        dismissal?.cancel()
        dismissal = nil
        panels.forEach { $0.close() }
        panels.removeAll()
    }

    func show(_ number: Int, on screen: NSScreen) {
        let frame = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle]
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        view.layer?.borderWidth = 3
        view.layer?.cornerRadius = 12
        let badge = NSView(frame: NSRect(x: view.bounds.midX - 48, y: view.bounds.midY - 48,
                                         width: 96, height: 96))
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.76).cgColor
        badge.layer?.cornerRadius = 22
        let label = NSTextField(labelWithString: String(number))
        label.font = .monospacedDigitSystemFont(ofSize: 54, weight: .semibold)
        label.textColor = .white
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: 48 - label.frame.width / 2, y: 48 - label.frame.height / 2))
        badge.addSubview(label)
        view.addSubview(badge)
        panel.contentView = view
        panel.orderFrontRegardless()
        panels.append(panel)
        guard dismissal == nil else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let fading = self.panels
            self.panels.removeAll()
            self.dismissal = nil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
                fading.forEach { $0.animator().alphaValue = 0 }
            } completionHandler: {
                fading.forEach { $0.close() }
            }
        }
        dismissal = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: task)
    }
}
