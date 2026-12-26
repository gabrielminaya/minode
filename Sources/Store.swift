import AppKit
import SwiftUI

/// The running node projects, rescanned every few seconds.
@MainActor final class NodeStore: ObservableObject {
    @Published var groups: [NodeGroup] = []
    @Published var stopping: Set<pid_t> = []
    var onUpdate: () -> Void = {}

    private var scanning = false
    private let queue = DispatchQueue(label: "com.gminaya.minode.scan", qos: .utility)

    func start() {
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refresh()
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        queue.async {
            let result = NodeScanner.scan()
            DispatchQueue.main.async { [self] in
                scanning = false
                groups = result
                stopping.formIntersection(result.map(\.root.pid))
                onUpdate()
            }
        }
    }

    func stop(_ g: NodeGroup, force: Bool = false) {
        let pid = g.root.pid
        stopping.insert(pid)
        NodeScanner.stop(g, force: force)
        for delay in [0.7, 2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
        }
        // Still alive after a while: it ignored the signal, so offer the buttons again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.stopping.remove(pid) }
    }
}
