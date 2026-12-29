import AppKit
import ServiceManagement

extension Delegate {
    func addLoginItem(to menu: NSMenu) {
        let status = SMAppService.mainApp.status
        let entry = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLoginItem), keyEquivalent: "")
        entry.target = self
        switch status {
        case .enabled:
            entry.state = .on
        case .notRegistered:
            entry.state = .off
        case .requiresApproval:
            entry.title = "Launch at Login — Approval Required…"
            entry.state = .mixed
        case .notFound:
            entry.title = "Launch at Login — Unavailable"
            entry.action = nil
        @unknown default:
            entry.action = nil
        }
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            // Read again in case the user changed Login Items while the menu was open.
            switch service.status {
            case .enabled:
                try service.unregister()
            case .notRegistered:
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            case .notFound:
                return
            @unknown default:
                return
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open Login Items…")
            if alert.runModal() == .alertSecondButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }
}
