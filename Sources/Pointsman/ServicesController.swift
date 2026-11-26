// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import Darwin
import PointsmanCore

/// The "Dev Services" section: what runs, how much memory it takes, start and a clean stop.
@MainActor final class ServicesController: ObservableObject {
    @Published private(set) var rows: [ServiceRow] = []
    /// Rows being started or stopped right now.
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var loaded = false

    /// Closes the popover and brings Pointsman forward before an alert.
    var prepareAlert: () -> Void = {}

    private let store: SettingsStore
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private var file: ServicesFile { store.services }
    private var refreshing = false
    private var refreshAgain = false

    init(store: SettingsStore) {
        self.store = store
    }

    /// Sample rows for the README screenshots (no checks run).
    func showSample(_ rows: [ServiceRow]) {
        self.rows = rows
        loaded = true
    }

    // MARK: - State

    func refresh() {
        guard !refreshing else {
            refreshAgain = true
            return
        }
        refreshing = true
        let file = file, home = home, pid = getpid()
        Task {
            let rows = await Task.detached(priority: .userInitiated) {
                await ServiceProbe.snapshot(file, home: home, ownPID: pid)
            }.value
            self.rows = rows
            loaded = true
            refreshing = false
            if refreshAgain {
                refreshAgain = false
                refresh()
            }
        }
    }

    private func isRunning(_ service: ServiceDefinition) async -> Bool {
        guard let command = service.checkCommand else { return false }
        return await ServiceProbe.shell(command, in: service.folderURL(home: home), timeout: 15).succeeded
    }

    // MARK: - Actions

    func start(_ row: ServiceRow) {
        guard case .configured(let service) = row.kind else { return }
        perform(row) { [self] in
            for needed in file.startOrder(of: service.id) {
                if await isRunning(needed) { continue }
                guard let command = needed.startCommand else {
                    alert(String(localized: "\(needed.name) is not running and Pointsman can't start it."), nil)
                    return
                }
                if needed.startInTerminal == true {
                    openInTerminal(command, name: needed.name, folder: needed.folderURL(home: home))
                    return
                }
                let result = await ServiceProbe.shell(command, in: needed.folderURL(home: home), timeout: 300)
                guard result.succeeded else {
                    alert(String(localized: "Can't start \(needed.name)."), result.tail)
                    return
                }
            }
        }
    }

    func stop(_ row: ServiceRow) {
        switch row.kind {
        case .configured(let service):
            stopConfigured(row, service)
        case .server(let pid):
            perform(row) { [self] in await terminate([pid], name: row.name) }
        case .container(let name):
            perform(row) { [self] in
                let result = await ServiceProbe.shell("docker stop \(shellQuoted(name))", in: home, timeout: 60)
                if !result.succeeded { alert(String(localized: "Can't stop \(row.name)."), result.tail) }
            }
        }
    }

    /// Stops what needs the service first (asks when something runs), then the service, then what it needed
    /// when nothing else uses that any more (e.g. a database container, then the Docker VM).
    private func stopConfigured(_ row: ServiceRow, _ service: ServiceDefinition) {
        let runningDependents = file.dependents(of: service.id).filter { dependent in
            rows.contains { $0.id == "service:\(dependent.id)" && $0.running == true }
        }
        if !runningDependents.isEmpty {
            prepareAlert()
            let names = runningDependents.map(\.name).joined(separator: ", ")
            let alert = NSAlert()
            alert.messageText = String(localized: "Stop \(service.name)?")
            alert.informativeText = String(localized: "These need it and stop first: \(names).")
            alert.addButton(withTitle: String(localized: "Stop All"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        perform(row) { [self] in
            for dependent in runningDependents where await isRunning(dependent) {
                guard await stopOne(dependent) else { return }
            }
            guard await stopOne(service) else { return }
            var current = service
            while let neededID = current.needs, let needed = file.services.first(where: { $0.id == neededID }),
                  let inUse = needed.inUse, await isRunning(needed) {
                let used = await ServiceProbe.shell(inUse, in: needed.folderURL(home: home), timeout: 15).succeeded
                if used { return }
                guard await stopOne(needed) else { return }
                current = needed
            }
        }
    }

    /// The stop command (or SIGTERM to the server on its port); true when it doesn't run any more.
    private func stopOne(_ service: ServiceDefinition) async -> Bool {
        if let command = service.stopCommand {
            let result = await ServiceProbe.shell(command, in: service.folderURL(home: home), timeout: 180)
            if !result.succeeded {
                alert(String(localized: "Can't stop \(service.name)."), result.tail)
                return false
            }
        } else if let port = service.port {
            let table = await ServiceProbe.processTable()
            let pids = await ServiceProbe.listeners().filter { $0.ports.contains(port) }.map(\.pid)
            let targets = Array(Set(pids.map { ServiceParsing.stopTarget(of: $0, parents: table) }))
            guard await terminate(targets, name: service.name) else { return false }
        } else {
            return false
        }
        if service.checkCommand != nil, await isRunning(service) {
            alert(String(localized: "\(service.name) is still running."), nil)
            return false
        }
        return true
    }

    /// SIGTERM; after a timeout asks whether to send SIGKILL. True when none of them runs any more.
    @discardableResult
    private func terminate(_ pids: [Int32], name: String) async -> Bool {
        let pids = pids.filter { $0 > 1 && $0 != getpid() }
        guard !pids.isEmpty else { return true }
        pids.forEach { kill($0, SIGTERM) }
        if await waitUntilGone(pids, seconds: 10) { return true }
        prepareAlert()
        let alert = NSAlert()
        alert.messageText = String(localized: "\(name) is not stopping.")
        alert.informativeText = String(localized: "Force quit it (SIGKILL)? It can't clean up after itself.")
        alert.addButton(withTitle: String(localized: "Force Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        pids.forEach { kill($0, SIGKILL) }
        return await waitUntilGone(pids, seconds: 3)
    }

    private func waitUntilGone(_ pids: [Int32], seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if !pids.contains(where: ServiceProbe.isAlive) { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return !pids.contains(where: ServiceProbe.isAlive)
    }

    private func perform(_ row: ServiceRow, _ work: @escaping @MainActor () async -> Void) {
        guard !busy.contains(row.id) else { return }
        busy.insert(row.id)
        Task {
            await work()
            busy.remove(row.id)
            refresh()
        }
    }

    /// A foreground server: a .command file in the Terminal (no Automation permission needed).
    private func openInTerminal(_ command: String, name: String, folder: URL) {
        prepareAlert()
        let scripts = URL.cachesDirectory.appending(path: "Pointsman")
        let script = scripts.appending(path: "Start \(name.replacingOccurrences(of: "/", with: "-")).command")
        let text = """
        #!/bin/zsh -l
        # Written by Pointsman: starts \(name).
        cd \(shellQuoted(folder.path)) || exit 1
        print -r -- \(shellQuoted("▶ " + command))
        \(command)

        """
        do {
            try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
            try text.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch {
            alert(String(localized: "Can't start \(name)."), error.localizedDescription)
            return
        }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    private func alert(_ message: String, _ details: String?) {
        prepareAlert()
        let alert = NSAlert()
        alert.messageText = message
        if let details, !details.isEmpty { alert.informativeText = details }
        alert.runModal()
    }
}
