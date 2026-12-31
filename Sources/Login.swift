import AppKit
import ServiceManagement

enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled && (status == .notRegistered || status == .notFound) {
            try SMAppService.mainApp.register()
        } else if !enabled && (status == .enabled || status == .requiresApproval) {
            try SMAppService.mainApp.unregister()
        }
    }

    static func run(_ command: String) -> Never {
        do {
            switch command {
            case "on": try setEnabled(true)
            case "off": try setEnabled(false)
            case "status": break
            default: exit(2)
            }
            let state = status
            print(Bundle.main.bundlePath, "login item:", state == .enabled ? "enabled" :
                  state == .notRegistered ? "disabled" : state == .requiresApproval ? "requires approval" : "unavailable")
            exit(0)
        } catch {
            print(error as NSError)
            exit(1)
        }
    }
}

extension Delegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        let state = LoginItem.status
        loginItem.title = state == .requiresApproval ? "Разрешить запуск при входе в настройках macOS…" : "Запускать при входе в систему"
        loginItem.state = state == .enabled ? .on : .off
    }

    @objc func toggleLogin(_ sender: NSMenuItem) {
        do {
            try LoginItem.setEnabled(LoginItem.status != .enabled)
            switch LoginItem.status {
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            case .notFound: throw CocoaError(.fileNoSuchFile)
            default: break
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Не удалось изменить автозапуск Orbit"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle:"Открыть настройки macOS")
            alert.addButton(withTitle:"Закрыть")
            if alert.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
    }
}
