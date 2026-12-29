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
            entry.title = "Launch at Login — Retry…"
            entry.state = .mixed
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
            case .notRegistered, .notFound:
                // A failed status lookup need not prevent an explicit registration.
                try service.register()
                let status = service.status
                if status == .requiresApproval || status == .notFound || status == .notRegistered {
                    SMAppService.openSystemSettingsLoginItems()
                }
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            @unknown default:
                return
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change Launch at Login"
            let nsError = error as NSError
            alert.informativeText = """
            \(nsError.localizedDescription) (\(nsError.domain) \(nsError.code))

            To add i3modoki manually, open Login Items and add this app under Open at Login.
            \(Bundle.main.bundlePath)
            """
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open Login Items…")
            if alert.runModal() == .alertSecondButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }
}
