import AppKit
import ServiceManagement
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, AppActions {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let store = NodeStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(togglePopover)
        }
        popover.behavior = .transient
        let host = NSHostingController(rootView: ContentView(store: store, actions: self))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host

        store.onUpdate = { [weak self] in self?.updateButton() }
        updateButton()
        enableLaunchAtLoginOnFirstRun()
        store.start()
    }

    /// Opening MiNode again (Spotlight, Finder) shows the popover.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return false
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let n = store.groups.count
        let image = NSImage(systemSymbolName: n > 0 ? "hexagon.fill" : "hexagon", accessibilityDescription: "MiNode")
        image?.isTemplate = true
        button.image = image
        button.title = n > 0 ? " \(n)" : ""
    }

    @objc private func togglePopover() {
        popover.isShown ? popover.performClose(nil) : showPopover()
    }

    private func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        store.refresh()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: - Actions from the popover

    func closePopover() { popover.performClose(nil) }

    func stopAll() {
        closePopover()
        // The list can change while the alert is open: stop exactly what it showed.
        let groups = store.groups
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "¿Detener todos los procesos de node?"
        alert.informativeText = groups.map { "• \($0.project) — \(truncate($0.command, 40))" }.joined(separator: "\n")
        alert.addButton(withTitle: "Detener todos")
        alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        groups.forEach { store.stop($0) }
    }

    private func truncate(_ s: String, _ max: Int) -> String {
        s.count > max ? s.prefix(max - 1) + "…" : s
    }

    private func enableLaunchAtLoginOnFirstRun() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "didSetUpLaunchAtLogin") else { return }
        d.set(true, forKey: "didSetUpLaunchAtLogin")
        try? SMAppService.mainApp.register()
    }
}
