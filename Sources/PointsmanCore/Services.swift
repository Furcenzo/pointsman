// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation

/// A development service that costs memory or power while it runs: a VM, a container, a local server, simulators.
/// The shell commands run with `zsh -lc` in `folder` (the login shell puts Homebrew on the PATH).
public struct ServiceDefinition: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Where the commands run; `~` is the home folder. Default: the home folder.
    public var folder: String?
    /// Exit status 0 = it runs. Default from `port` or `container`.
    public var check: String?
    public var start: String?
    /// Default from `port` (SIGTERM to the server) or `container` (`docker stop`).
    public var stop: String?
    /// Start it in a Terminal window (a server that runs in the foreground, e.g. `npm run dev`).
    public var startInTerminal: Bool?
    /// A TCP port it listens on: the check, the memory and the stop (SIGTERM) come from the listening process.
    public var port: Int?
    /// A Docker container: the check, the memory (`docker stats`) and the stop (`docker stop`) come from it.
    public var container: String?
    /// `pgrep -f` pattern of its processes; their memory is added up.
    public var processes: String?
    /// The ID of a service this one needs (e.g. a container needs the Docker VM): it is started first, and stopped
    /// after this one when its `inUse` check says nothing else uses it.
    public var needs: String?
    /// Exit status 0 = something still uses this service (e.g. running containers), so it isn't stopped after
    /// the service that needed it.
    public var inUse: String?
    /// Exit status 0 = the service exists on this Mac (e.g. `command -v colima`); otherwise it isn't listed.
    public var available: String?

    public init(id: String, name: String, folder: String? = nil, check: String? = nil, start: String? = nil,
                stop: String? = nil, startInTerminal: Bool? = nil, port: Int? = nil, container: String? = nil,
                processes: String? = nil, needs: String? = nil, inUse: String? = nil, available: String? = nil) {
        self.id = id
        self.name = name
        self.folder = folder
        self.check = check
        self.start = start
        self.stop = stop
        self.startInTerminal = startInTerminal
        self.port = port
        self.container = container
        self.processes = processes
        self.needs = needs
        self.inUse = inUse
        self.available = available
    }

    /// The command that tells whether it runs (nil = it can't be checked).
    public var checkCommand: String? {
        if let check, !check.isEmpty { return check }
        if let port { return "lsof -nP -tiTCP:\(port) -sTCP:LISTEN >/dev/null" }
        if let container {
            return "docker inspect -f '{{.State.Running}}' \(shellQuoted(container)) 2>/dev/null | grep -qx true"
        }
        return nil
    }

    /// The stop command; nil for a `port` service without one (Pointsman sends SIGTERM itself) or no way to stop.
    public var stopCommand: String? {
        if let stop, !stop.isEmpty { return stop }
        if port == nil, let container { return "docker stop \(shellQuoted(container))" }
        return nil
    }

    public var startCommand: String? {
        guard let start, !start.isEmpty else { return nil }
        return start
    }

    public func folderURL(home: URL) -> URL {
        ExtraAppsFile.Entry.expand(folder ?? "~", home: home, relativeTo: nil)
    }
}

/// The services file (JSON): the services Pointsman watches, and whether it also lists servers and containers
/// that are not in it.
public struct ServicesFile: Codable, Sendable, Equatable {
    public var services: [ServiceDefinition]
    /// Also list other local servers: processes of `serverCommands` listening on a TCP port. Default true.
    public var detectServers: Bool?
    /// Also list other running Docker containers. Default true.
    public var detectContainers: Bool?
    /// Process names that count as development servers (case-insensitive prefix of the name). Default below.
    public var serverCommands: [String]?

    public init(services: [ServiceDefinition], detectServers: Bool? = nil, detectContainers: Bool? = nil,
                serverCommands: [String]? = nil) {
        self.services = services
        self.detectServers = detectServers
        self.detectContainers = detectContainers
        self.serverCommands = serverCommands
    }

    public static let defaultServerCommands = [
        "node", "bun", "deno", "python", "ruby", "php", "java", "beam.smp", "dotnet", "uvicorn", "gunicorn",
        "hugo", "caddy", "nginx", "httpd", "wrangler", "workerd", "postgres", "redis", "mysqld", "mongod",
    ]

    public var effectiveServerCommands: [String] { serverCommands ?? Self.defaultServerCommands }

    public static func decode(_ data: Data) throws -> ServicesFile {
        try JSONDecoder().decode(ServicesFile.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// The services before the user changes them: only what is common on a developer's Mac, and only listed
    /// when it is installed. Project services (a database container, a local server) are added by the user.
    public static let defaults = ServicesFile(services: [
        ServiceDefinition(
            id: "colima", name: "Colima (Docker VM)", check: "colima status >/dev/null 2>&1",
            start: "colima start", stop: "colima stop",
            processes: "Virtualization.VirtualMachine", inUse: "docker ps -q | grep -q .",
            available: "command -v colima >/dev/null"),
        ServiceDefinition(
            id: "orbstack", name: "OrbStack", check: "orb status 2>/dev/null | grep -qi running",
            start: "orb start", stop: "orb stop", processes: "OrbStack", inUse: "docker ps -q | grep -q .",
            available: "command -v orb >/dev/null"),
        ServiceDefinition(
            id: "simulators", name: "iOS Simulators",
            check: "xcrun simctl list devices booted | grep -q '(Booted)'", start: "open -a Simulator",
            stop: "xcrun simctl shutdown all", processes: "launchd_sim|/RuntimeRoot/|Simulator.app/",
            available: "xcrun --find simctl >/dev/null 2>&1"),
    ])

    /// The order in which `id` and the services it needs start: the needed ones first.
    public func startOrder(of id: String) -> [ServiceDefinition] {
        var chain: [ServiceDefinition] = []
        var next: String? = id
        while let current = next, let service = services.first(where: { $0.id == current }),
              !chain.contains(where: { $0.id == current }) {
            chain.insert(service, at: 0)
            next = service.needs
        }
        return chain
    }

    /// The services that need `id`, directly or not, in the order they stop (the outermost first).
    public func dependents(of id: String) -> [ServiceDefinition] {
        var result: [ServiceDefinition] = []
        var frontier = [id]
        while let current = frontier.first {
            frontier.removeFirst()
            for service in services where service.needs == current && !result.contains(service) && service.id != id {
                result.append(service)
                frontier.append(service.id)
            }
        }
        return result.reversed()
    }
}

/// A process listening on a TCP port.
public struct Listener: Sendable, Equatable {
    public var pid: Int32
    public var command: String
    public var ports: [Int]

    public init(pid: Int32, command: String, ports: [Int]) {
        self.pid = pid
        self.command = command
        self.ports = ports
    }
}

/// Parsers of command line tool output.
public enum ServiceParsing {
    /// `lsof -nP -iTCP -sTCP:LISTEN -Fpcn` → one listener per process, ports sorted and unique.
    public static func listeners(lsofFields text: String) -> [Listener] {
        var result: [Listener] = []
        var current: Listener?
        func flush() {
            if let current, !current.ports.isEmpty { result.append(current) }
        }
        for line in text.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p":
                flush()
                current = Int32(value).map { Listener(pid: $0, command: "", ports: []) }
            case "c":
                current?.command = value
            case "n":
                if let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]),
                   current?.ports.contains(port) == false {
                    current?.ports.append(port)
                    current?.ports.sort()
                }
            default:
                break
            }
        }
        flush()
        return result
    }

    /// Whether a process name is one of the development server commands (case-insensitive prefix; lsof cuts names).
    public static func isServer(command: String, serverCommands: [String]) -> Bool {
        let name = command.lowercased()
        return serverCommands.contains { name.hasPrefix($0.lowercased()) }
    }

    /// Process IDs, one per line (other lines are skipped).
    public static func pids(_ text: String) -> [Int32] {
        text.split(whereSeparator: \.isNewline).compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Docker's size, e.g. `328.6MiB` or the `docker stats` usage `328.6MiB / 3.814GiB` (the first part), in bytes.
    public static func dockerBytes(_ text: String) -> UInt64? {
        let first = text.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let units: [(String, Double)] = [
            ("KiB", 1024), ("MiB", 1024 * 1024), ("GiB", 1024 * 1024 * 1024), ("TiB", 1024 * 1024 * 1024 * 1024),
            ("kB", 1000), ("KB", 1000), ("MB", 1e6), ("GB", 1e9), ("TB", 1e12), ("B", 1),
        ]
        for (unit, factor) in units where first.hasSuffix(unit) {
            guard let number = Double(first.dropLast(unit.count)) else { return nil }
            return UInt64(number * factor)
        }
        return nil
    }

    /// `docker ps --format '{{.Names}}\t{{.Image}}'` → (name, image).
    public static func containers(_ text: String) -> [(name: String, image: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard let name = parts.first, !name.isEmpty else { return nil }
            return (name, parts.count > 1 ? parts[1] : "")
        }
    }

    /// `docker stats --no-stream --format '{{.Name}}\t{{.MemUsage}}'` → bytes by container name.
    public static func containerMemory(_ text: String) -> [String: UInt64] {
        var result: [String: UInt64] = [:]
        for (name, usage) in containers(text) {
            if let bytes = dockerBytes(usage) { result[name] = bytes }
        }
        return result
    }

    /// The process to send SIGTERM to so that a server stops for good: the topmost ancestor with the same name
    /// (`npm run dev` → `node --watch` → `node`: stopping only the last one would let `--watch` start it again).
    /// `parents` maps a PID to (parent PID, name). Never goes up to launchd or a different program (a shell).
    public static func stopTarget(of pid: Int32, parents: [Int32: (ppid: Int32, name: String)]) -> Int32 {
        guard let name = parents[pid]?.name else { return pid }
        var target = pid
        var visited: Set<Int32> = [pid]
        while let parent = parents[target]?.ppid, parent > 1, !visited.contains(parent),
              parents[parent]?.name == name {
            visited.insert(parent)
            target = parent
        }
        return target
    }
}
