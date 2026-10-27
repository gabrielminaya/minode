import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var groups: [NodeGroup] = []
    private var menuIsOpen = false
    private var scanning = false
    private let queue = DispatchQueue(label: "com.gminaya.minode.scan", qos: .utility)

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        menu.delegate = self
        statusItem.menu = menu
        updateButton()
        enableLaunchAtLoginOnFirstRun()

        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        refresh()
    }

    // MARK: - Scanning

    private func refresh() {
        guard !scanning else { return }
        scanning = true
        queue.async {
            let result = NodeScanner.scan()
            // .common so the update also lands while the menu is open (event-tracking run loop mode).
            RunLoop.main.perform(inModes: [.common]) { [self] in
                scanning = false
                groups = result
                updateButton()
                if menuIsOpen { rebuildMenu() }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let n = groups.count
        let image = NSImage(systemSymbolName: n > 0 ? "hexagon.fill" : "hexagon", accessibilityDescription: "MiNode")
        image?.isTemplate = true
        button.image = image
        button.title = n > 0 ? " \(n)" : ""
    }

    // MARK: - Menu

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        refresh()
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let header = switch groups.count {
        case 0: "No hay procesos de node"
        case 1: "1 proceso de node"
        default: "\(groups.count) procesos de node"
        }
        menu.addItem(withTitle: header, action: nil, keyEquivalent: "")

        if !groups.isEmpty { menu.addItem(.separator()) }
        for g in groups {
            let item = NSMenuItem()
            item.attributedTitle = title(for: g)
            item.submenu = submenu(for: g)
            menu.addItem(item)
        }

        menu.addItem(.separator())
        if !groups.isEmpty {
            menu.addItem(withTitle: "Detener todos…", action: #selector(stopAll), keyEquivalent: "").target = self
        }
        let login = menu.addItem(withTitle: "Abrir al iniciar sesión", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Salir de MiNode", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func title(for g: NodeGroup) -> NSAttributedString {
        let s = NSMutableAttributedString(string: g.project, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        if !g.ports.isEmpty {
            s.append(NSAttributedString(string: "  " + g.ports.map { ":\($0)" }.joined(separator: " "), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium),
                .foregroundColor: NSColor.systemGreen,
            ]))
        }
        s.append(NSAttributedString(string: "  " + truncate(g.command, 40), attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        return s
    }

    private func submenu(for g: NodeGroup) -> NSMenu {
        let sub = NSMenu()
        let pid = NSNumber(value: g.root.pid)
        func info(_ text: String) { sub.addItem(withTitle: text, action: nil, keyEquivalent: "") }
        func action(_ title: String, _ selector: Selector, _ object: Any? = nil) {
            let item = sub.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = object ?? pid
        }

        let mem = ByteCountFormatter.string(fromByteCount: Int64(g.rssKB) * 1024, countStyle: .memory)
        info("PID \(g.root.pid) · \(formatUptime(g.root.elapsed)) · \(String(format: "%.1f", g.cpu))% CPU · \(mem)")
        if let cwd = g.cwd { info((cwd as NSString).abbreviatingWithTildeInPath) }
        if g.members.count > 1 {
            sub.addItem(.separator())
            for m in g.members { info("\(m.pid)  \(truncate(NodeScanner.describe(m.args), 60))") }
        }

        sub.addItem(.separator())
        for port in g.ports { action("Abrir http://localhost:\(port)", #selector(openURL), URL(string: "http://localhost:\(port)")) }
        if let cwd = g.cwd {
            action("Mostrar en Finder", #selector(showInFinder), cwd)
            action("Abrir en Terminal", #selector(openInTerminal), cwd)
        }
        action("Copiar PID", #selector(copyText), String(g.root.pid))
        action("Copiar comando", #selector(copyText), g.root.args)

        sub.addItem(.separator())
        action("Detener", #selector(stop))
        action("Forzar cierre", #selector(forceStop))
        return sub
    }

    private func truncate(_ s: String, _ max: Int) -> String {
        s.count > max ? s.prefix(max - 1) + "…" : s
    }

    // MARK: - Actions

    @objc private func openURL(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { NSWorkspace.shared.open(url) }
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func openInTerminal(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)],
                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func copyText(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func stop(_ sender: NSMenuItem) { stopGroup(sender, force: false) }
    @objc private func forceStop(_ sender: NSMenuItem) { stopGroup(sender, force: true) }

    private func stopGroup(_ sender: NSMenuItem, force: Bool) {
        guard let pid = (sender.representedObject as? NSNumber)?.int32Value,
              let g = groups.first(where: { $0.root.pid == pid }) else { return }
        NodeScanner.stop(g, force: force)
        refreshSoon()
    }

    @objc private func stopAll() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "¿Detener todos los procesos de node?"
        alert.informativeText = groups.map { "• \($0.project) — \(truncate($0.command, 40))" }.joined(separator: "\n")
        alert.addButton(withTitle: "Detener todos")
        alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        groups.forEach { NodeScanner.stop($0, force: false) }
        refreshSoon()
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.refresh() }
    }

    // MARK: - Launch at login

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }

    private func enableLaunchAtLoginOnFirstRun() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "didSetUpLaunchAtLogin") else { return }
        d.set(true, forKey: "didSetUpLaunchAtLogin")
        try? SMAppService.mainApp.register()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
