import Foundation

struct NodeProcess {
    let pid: pid_t
    let ppid: pid_t
    let elapsed: String
    var args = ""
}

/// A top-level node process (one whose ancestors aren't node) together with everything it spawned,
/// e.g. `pnpm dev` → `tsx watch` → `node src/index.ts`. Stopping it stops the whole tree.
struct NodeGroup {
    let root: NodeProcess
    let members: [NodeProcess]   // node processes in the tree, root first
    let allPids: [pid_t]         // every descendant (node or not), children before parents
    let cwd: String?
    let project: String
    let command: String
    let ports: [Int]
    let cpu: Double
    let rssKB: Int
}

enum NodeScanner {
    static func scan() -> [NodeGroup] {
        var procs: [pid_t: NodeProcess] = [:]
        var children: [pid_t: [pid_t]] = [:]
        var usage: [pid_t: (cpu: Double, rss: Int)] = [:]
        var nodePids = Set<pid_t>()
        // comm goes last because it is a full path that may contain spaces.
        for line in run("/bin/ps", ["-axo", "pid=,ppid=,pcpu=,rss=,etime=,comm="]).split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 5)
            guard f.count == 6, let pid = pid_t(f[0]), let ppid = pid_t(f[1]) else { continue }
            procs[pid] = NodeProcess(pid: pid, ppid: ppid, elapsed: String(f[4]))
            children[ppid, default: []].append(pid)
            usage[pid] = (Double(f[2]) ?? 0, Int(f[3]) ?? 0)
            if f[5].split(separator: "/").last == "node" { nodePids.insert(pid) }
        }
        guard !nodePids.isEmpty else { return [] }

        let list = nodePids.map(String.init).joined(separator: ",")
        for line in run("/bin/ps", ["-o", "pid=,args=", "-p", list]).split(separator: "\n") {
            let t = line.drop(while: { $0 == " " })
            guard let sp = t.firstIndex(of: " "), let pid = pid_t(t[..<sp]) else { continue }
            procs[pid]?.args = String(t[t.index(after: sp)...])
        }
        let cwds = lsof(["-a", "-d", "cwd", "-p", list])
        let listening = lsof(["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-p", list])

        let roots = nodePids.filter { pid in
            var a = procs[pid]?.ppid ?? 0
            while a > 1 {
                if nodePids.contains(a) { return false }
                a = procs[a]?.ppid ?? 0
            }
            return true
        }

        return roots.compactMap { rootPid -> NodeGroup? in
            guard let root = procs[rootPid] else { return nil }
            var order: [pid_t] = []
            func visit(_ pid: pid_t) {
                for c in children[pid] ?? [] { visit(c) }
                order.append(pid)
            }
            visit(rootPid)
            let members = order.reversed().filter(nodePids.contains).compactMap { procs[$0] }
            let ports = Set(order.flatMap { listening[$0] ?? [] }.compactMap { name in
                name.split(separator: ":").last.flatMap { Int($0) }
            }).sorted()
            // pnpm/npm wrappers sometimes sit in a different folder than the real server; take the first useful cwd.
            let cwd = members.lazy.compactMap { cwds[$0.pid]?.first }.first { $0 != "/" }
            let command = describe(root.args)
            return NodeGroup(
                root: root, members: members, allPids: order, cwd: cwd,
                project: cwd.map { packageName(in: $0) ?? ($0 as NSString).lastPathComponent } ?? command,
                command: command, ports: ports,
                cpu: order.reduce(0) { $0 + (usage[$1]?.cpu ?? 0) },
                rssKB: order.reduce(0) { $0 + (usage[$1]?.rss ?? 0) })
        }
        .sorted { ($0.ports.isEmpty ? 1 : 0, $0.project.lowercased()) < ($1.ports.isEmpty ? 1 : 0, $1.project.lowercased()) }
    }

    static func stop(_ group: NodeGroup, force: Bool) {
        for pid in group.allPids { kill(pid, force ? SIGKILL : SIGTERM) }
    }

    /// Turns `node …/node_modules/.bin/../vite/bin/vite.js --port 5174` into `vite --port 5174`.
    static func describe(_ args: String) -> String {
        var tokens = args.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return "node" }
        tokens.removeFirst() // the node binary itself
        var i = 0
        while i < tokens.count, tokens[i].hasPrefix("-") {
            if ["-r", "--require", "--import", "--loader", "--experimental-loader"].contains(tokens[i]) { i += 1 }
            i += 1
        }
        guard i < tokens.count else { return (["node"] + tokens).joined(separator: " ") }
        return ([toolName(tokens[i])] + tokens[(i + 1)...]).joined(separator: " ")
    }

    private static func toolName(_ script: String) -> String {
        guard let r = script.range(of: "node_modules/", options: .backwards) else {
            return (script as NSString).lastPathComponent
        }
        let comps = script[r.upperBound...].split(separator: "/").drop { $0 == ".bin" || $0 == ".." }
        guard let first = comps.first else { return (script as NSString).lastPathComponent }
        return first.hasPrefix("@") && comps.count > 1 ? "\(first)/\(comps.dropFirst().first!)" : String(first)
    }

    private static func packageName(in dir: String) -> String? {
        guard let data = FileManager.default.contents(atPath: dir + "/package.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["name"] as? String
    }

    /// Runs lsof with `-F pn` and returns the `n` fields grouped by pid.
    private static func lsof(_ args: [String]) -> [pid_t: [String]] {
        var result: [pid_t: [String]] = [:]
        var pid: pid_t = 0
        for line in run("/usr/sbin/lsof", args + ["-Fpn"]).split(separator: "\n") {
            switch line.first {
            case "p": pid = pid_t(line.dropFirst()) ?? 0
            case "n": result[pid, default: []].append(String(line.dropFirst()))
            default: break
            }
        }
        return result
    }

    private static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// `ps` etime (`[[dd-]hh:]mm:ss`) → "4d 6h", "23h 40m", "12m".
func formatUptime(_ etime: String) -> String {
    let dayParts = etime.split(separator: "-")
    let days = dayParts.count == 2 ? Int(dayParts[0]) ?? 0 : 0
    let hms = (dayParts.last ?? "").split(separator: ":").compactMap { Int($0) }
    let (h, m) = hms.count == 3 ? (hms[0], hms[1]) : (0, hms.first ?? 0)
    if days > 0 { return "\(days)d \(h)h" }
    if h > 0 { return "\(h)h \(m)m" }
    return m > 0 ? "\(m)m" : "<1m"
}
