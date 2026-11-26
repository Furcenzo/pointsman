// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import Darwin
import os
import PointsmanCore

/// One line of the "Dev Services" section.
struct ServiceRow: Identifiable, Sendable {
    enum Kind: Sendable {
        case configured(ServiceDefinition)
        /// A local server found by its listening port; `pid` is the process that gets SIGTERM.
        case server(pid: Int32)
        case container(name: String)
    }

    let id: String
    let kind: Kind
    let name: String
    /// Port, folder, image… (not translated).
    var detail: String?
    /// Nil when it can't be checked.
    var running: Bool?
    var memory: UInt64?
    /// The memory is part of the Docker VM's (containers).
    var memoryInVM = false

    var canStart: Bool {
        if case .configured(let service) = kind { return service.startCommand != nil }
        return false
    }

    var canStop: Bool {
        switch kind {
        case .configured(let service): service.stopCommand != nil || service.port != nil
        case .server, .container: true
        }
    }
}

/// The result of a shell command.
struct ShellResult: Sendable {
    var status: Int32
    var output: String
    var succeeded: Bool { status == 0 }

    /// The last lines, for an error message.
    var tail: String {
        output.split(whereSeparator: \.isNewline).suffix(8).joined(separator: "\n")
    }
}

/// Runs commands and reads the state of processes (all off the main thread).
enum ServiceProbe {
    private static let log = Logger(subsystem: "io.github.furcenzo.pointsman", category: "services")

    /// `zsh -lc command` in `folder`; the output goes to a temporary file, not a pipe (a daemon started by the
    /// command, e.g. Colima's, would keep a pipe open forever). After `timeout` the shell gets SIGTERM.
    static func shell(_ command: String, in folder: URL, timeout: Double) async -> ShellResult {
        await run("/bin/zsh", ["-lc", command], in: folder, timeout: timeout)
    }

    static func run(_ executable: String, _ arguments: [String], in folder: URL? = nil,
                    timeout: Double = 10) async -> ShellResult {
        let outputURL = URL.temporaryDirectory.appending(path: "pointsman-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: outputURL.path, contents: nil),
              let output = try? FileHandle(forWritingTo: outputURL) else {
            return ShellResult(status: -1, output: "Can't create \(outputURL.path)")
        }
        defer {
            try? output.close()
            try? FileManager.default.removeItem(at: outputURL)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = folder }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let status: Int32 = await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                log.error("can't run \(executable, privacy: .public): \(error, privacy: .public)")
                continuation.resume(returning: -1)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
        let text = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
        return ShellResult(status: status, output: text)
    }

    /// Physical memory footprint of a process (what Activity Monitor shows as Memory), nil when unknown.
    static func footprint(_ pid: Int32) -> UInt64? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    static func footprint(_ pids: [Int32]) -> UInt64? {
        let values = pids.compactMap(footprint)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Every process: PID → (parent PID, name).
    static func processTable() async -> [Int32: (ppid: Int32, name: String)] {
        let result = await run("/bin/ps", ["-axo", "pid=,ppid=,comm="])
        var table: [Int32: (ppid: Int32, name: String)] = [:]
        for line in result.output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            table[pid] = (ppid, (String(parts[2]) as NSString).lastPathComponent)
        }
        return table
    }

    /// `pid` and all its descendants.
    static func tree(of pid: Int32, in table: [Int32: (ppid: Int32, name: String)]) -> [Int32] {
        var result = [pid]
        var index = 0
        while index < result.count {
            let parent = result[index]
            result += table.filter { $0.value.ppid == parent && !result.contains($0.key) }.map(\.key)
            index += 1
        }
        return result
    }

    static func listeners() async -> [Listener] {
        ServiceParsing.listeners(lsofFields: await run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]).output)
    }

    static func pgrep(_ pattern: String) async -> [Int32] {
        ServiceParsing.pids(await run("/usr/bin/pgrep", ["-f", pattern]).output)
    }

    /// Working folders of processes (lsof).
    static func workingFolders(_ pids: [Int32]) async -> [Int32: String] {
        guard !pids.isEmpty else { return [:] }
        let list = pids.map(String.init).joined(separator: ",")
        let result = await run("/usr/sbin/lsof", ["-a", "-p", list, "-d", "cwd", "-Fpn"])
        var folders: [Int32: String] = [:]
        var current: Int32?
        for line in result.output.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("p") { current = Int32(line.dropFirst()) }
            if line.hasPrefix("n"), let current { folders[current] = String(line.dropFirst()) }
        }
        return folders
    }

    /// Checks every service, measures memory and finds other servers and containers.
    static func snapshot(_ file: ServicesFile, home: URL, ownPID: Int32) async -> [ServiceRow] {
        /// (available, running) by ID.
        let states: [String: (Bool, Bool?)] = await withTaskGroup(of: (String, Bool, Bool?).self) { group in
            for service in file.services {
                group.addTask {
                    let folder = service.folderURL(home: home)
                    if let available = service.available, !available.isEmpty,
                       !(await shell(available, in: folder, timeout: 10).succeeded) {
                        return (service.id, false, nil)
                    }
                    guard let command = service.checkCommand else { return (service.id, true, nil) }
                    return (service.id, true, await shell(command, in: folder, timeout: 15).succeeded)
                }
            }
            var result: [String: (Bool, Bool?)] = [:]
            for await (id, available, running) in group { result[id] = (available, running) }
            return result
        }
        let services = file.services.filter { states[$0.id]?.0 ?? true }
        let checks = states.compactMapValues { $0.1 }
        let table = await processTable()
        let listeners = await listeners()
        let dockerUp = services.contains { $0.container != nil && checks[$0.id] == true }
            || (file.detectContainers ?? true)
        let dockerPS = dockerUp
            ? await shell("docker ps --format '{{.Names}}\t{{.Image}}'", in: home, timeout: 8) : nil
        let containers = dockerPS?.succeeded == true ? ServiceParsing.containers(dockerPS!.output) : []
        let containerMemory = containers.isEmpty ? [:] : ServiceParsing.containerMemory(
            await shell("docker stats --no-stream --format '{{.Name}}\t{{.MemUsage}}'", in: home, timeout: 10).output)

        var rows: [ServiceRow] = []
        var claimedPIDs: Set<Int32> = [ownPID]
        for service in services {
            var row = ServiceRow(id: "service:\(service.id)", kind: .configured(service), name: service.name,
                                 running: checks[service.id])
            if let port = service.port {
                row.detail = ":\(port)"
                let pids = listeners.filter { $0.ports.contains(port) }.map(\.pid)
                let groups = Set(pids.map { ServiceParsing.stopTarget(of: $0, parents: table) })
                let all = groups.flatMap { tree(of: $0, in: table) }
                claimedPIDs.formUnion(all)
                if row.running == true { row.memory = footprint(all) }
            } else if let container = service.container {
                row.detail = container
                row.memory = containerMemory[container]
                row.memoryInVM = true
            }
            if let pattern = service.processes, row.running == true {
                row.memory = footprint(await pgrep(pattern))
            }
            rows.append(row)
        }

        if file.detectServers ?? true {
            var seen: Set<Int32> = []
            var found: [(target: Int32, listener: Listener)] = []
            for listener in listeners
            where ServiceParsing.isServer(command: listener.command, serverCommands: file.effectiveServerCommands) {
                let target = ServiceParsing.stopTarget(of: listener.pid, parents: table)
                let group = tree(of: target, in: table)
                guard claimedPIDs.isDisjoint(with: group), !seen.contains(target) else { continue }
                seen.insert(target)
                found.append((target, listener))
            }
            let folders = await workingFolders(found.map(\.listener.pid))
            for (target, listener) in found {
                let ports = listener.ports.map { ":\($0)" }.joined(separator: " ")
                var detail = ports
                if let folder = folders[listener.pid] {
                    detail += " · " + folder.replacingOccurrences(of: home.path, with: "~", options: .anchored)
                }
                rows.append(ServiceRow(id: "server:\(target)", kind: .server(pid: target),
                                       name: table[target]?.name ?? listener.command, detail: detail, running: true,
                                       memory: footprint(tree(of: target, in: table))))
            }
        }

        if file.detectContainers ?? true {
            let configured = Set(services.compactMap(\.container))
            for container in containers where !configured.contains(container.name) {
                rows.append(ServiceRow(id: "container:\(container.name)", kind: .container(name: container.name),
                                       name: container.name, detail: container.image, running: true,
                                       memory: containerMemory[container.name], memoryInVM: true))
            }
        }
        return rows
    }
}
