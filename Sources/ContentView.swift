import AppKit
import ServiceManagement
import SwiftUI

/// Things the popover asks the app delegate to do.
@MainActor protocol AppActions: AnyObject {
    func closePopover()
    func stopAll()
}

struct ContentView: View {
    @ObservedObject var store: NodeStore
    weak var actions: AppActions?
    @State var expanded: pid_t?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.groups.isEmpty { empty } else { list }
        }
        .frame(width: 400)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("MiNode").font(.headline)
            if !store.groups.isEmpty {
                Text(store.groups.count == 1 ? "1 proceso" : "\(store.groups.count) procesos")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if store.groups.count > 1 {
                Button("Detener todos") { actions?.stopAll() }.controlSize(.small)
            }
            settings
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var settings: some View {
        Menu {
            Toggle("Abrir al iniciar sesión", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        actions?.closePopover()
                        NSAlert(error: error).runModal()
                    }
                }
            ))
            Divider()
            Button("Salir de MiNode") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Ajustes")
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "hexagon").font(.system(size: 30)).foregroundStyle(.tertiary)
            Text("No hay procesos de node").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    /// As tall as its rows, up to a limit; then it scrolls.
    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(store.groups, id: \.root.pid) { g in
                    if g.root.pid != store.groups.first?.root.pid { Divider().padding(.horizontal, 14) }
                    GroupRow(g: g, store: store, actions: actions, expanded: Binding(
                        get: { expanded == g.root.pid },
                        set: { expanded = $0 ? g.root.pid : nil }
                    ))
                }
            }
            .padding(.vertical, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct GroupRow: View {
    let g: NodeGroup
    @ObservedObject var store: NodeStore
    weak var actions: AppActions?
    @Binding var expanded: Bool

    private var stopping: Bool { store.stopping.contains(g.root.pid) }
    private var memory: String { ByteCountFormatter.string(fromByteCount: Int64(g.rssKB) * 1024, countStyle: .memory) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                summary
                if stopping {
                    ProgressView().controlSize(.small).frame(width: 24, height: 24)
                } else {
                    iconButton("stop.fill", "Detener") { store.stop(g) }
                }
            }
            if expanded { details }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .opacity(stopping ? 0.5 : 1)
        .contextMenu { menuItems }
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(g.project).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    ForEach(g.ports.prefix(3), id: \.self, content: port)
                }
                Text(g.command).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                Text("\(formatUptime(g.root.elapsed)) · \(String(format: "%.0f", g.cpu)) % CPU · \(memory)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { expanded.toggle() }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { expanded.toggle() }
    }

    private func port(_ port: Int) -> some View {
        Button { open(port) } label: {
            Text(verbatim: ":\(port)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Capsule().fill(Color.green.opacity(0.22)))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .help("Abrir http://localhost:\(String(port))")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let cwd = g.cwd {
                Text((cwd as NSString).abbreviatingWithTildeInPath).lineLimit(2).truncationMode(.middle)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(g.members, id: \.pid) { m in
                    HStack(spacing: 8) {
                        Text(verbatim: "\(m.pid)").monospacedDigit().foregroundStyle(.secondary)
                        Text(NodeScanner.describe(m.args)).lineLimit(1).truncationMode(.tail)
                    }
                }
            }
            HStack(spacing: 6) {
                if let cwd = g.cwd {
                    Button("Finder") { showInFinder(cwd) }
                    Button("Terminal") { openInTerminal(cwd) }
                }
                Menu("Copiar") { copyItems }.fixedSize()
                Spacer()
                Button("Forzar cierre", role: .destructive) { store.stop(g, force: true) }.disabled(stopping)
            }
            .controlSize(.small)
        }
        .font(.caption)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        .padding(.leading, 16)
    }

    @ViewBuilder private var menuItems: some View {
        ForEach(g.ports, id: \.self) { p in Button("Abrir http://localhost:\(String(p))") { open(p) } }
        if let cwd = g.cwd {
            Button("Mostrar en Finder") { showInFinder(cwd) }
            Button("Abrir en Terminal") { openInTerminal(cwd) }
        }
        Divider()
        copyItems
        Divider()
        Button("Detener") { store.stop(g) }
        Button("Forzar cierre") { store.stop(g, force: true) }
    }

    @ViewBuilder private var copyItems: some View {
        Button("Copiar PID") { copy(String(g.root.pid)) }
        Button("Copiar comando") { copy(g.root.args) }
        if let cwd = g.cwd { Button("Copiar ruta") { copy(cwd) } }
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }

    // MARK: Actions

    private func open(_ port: Int) {
        actions?.closePopover()
        if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
    }

    private func showInFinder(_ path: String) {
        actions?.closePopover()
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    private func openInTerminal(_ path: String) {
        actions?.closePopover()
        NSWorkspace.shared.open([URL(fileURLWithPath: path)],
                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
