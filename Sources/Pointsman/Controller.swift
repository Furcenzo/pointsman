// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import os
import ServiceManagement
import SwiftUI
import PointsmanCore

/// The Pointsman icon: left click opens the list of apps, right click the menu.
@MainActor final class Controller: NSObject, ObservableObject {
    @Published private(set) var rows: [AppRow] = []
    /// Apps being switched, quit or started right now (their buttons are disabled).
    @Published private(set) var busy: Set<String> = []
    /// The user's "Confirm Before Quitting" choices by app ID (apps not in it use their default).
    @Published private(set) var quitGuards: [String: Bool] =
        UserDefaults.standard.dictionary(forKey: Controller.quitGuardsKey) as? [String: Bool] ?? [:]

    /// Signatures of the quarantined builds by path, shown before removing the quarantine.
    @Published private(set) var signatures: [String: CodeSignature] = [:]

    let store = SettingsStore()
    lazy var services = ServicesController(store: store)
    private lazy var settingsWindow = SettingsWindow(store: store)
    private var statusItem: NSStatusItem!
    private var servicesWatch: Task<Void, Never>?
    private let popover = NSPopover()
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private var gitHashes: [String: String] = [:]
    private static let log = Logger(subsystem: "io.github.furcenzo.pointsman", category: "controller")
    private static let quitGuardsKey = "confirmQuit"

    var anyDevRunning: Bool { rows.contains { $0.isRunning(.dev) } }

    func start() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "Pointsman"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        services.prepareAlert = { [weak self] in
            self?.popover.performClose(nil)
            NSApp.activate()
        }
        store.onChange = { [weak self] in
            self?.reload()
            self?.services.refresh()
        }
        let hosting = NSHostingController(rootView: AppsView(controller: self, services: services, store: store))
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            }
        }
        reload()
    }

    // MARK: - State

    /// Sample rows for the README screenshots.
    func showSample(_ rows: [AppRow]) {
        self.rows = rows
    }

    /// Scans the folders, reads the bundles and what is running; git hashes are refreshed in the background.
    func reload() {
        let extras = store.extras.apps.map { entry in
            entry.managedApp(home: home) { XcodeBuilds.find(bundleID: $0) }
        }
        rows = Discovery.scan(roots: store.projectFolderURLs, extras: extras).map {
            var row = AppRow(app: $0, home: home)
            row.gitHash = gitHashes[$0.id]
            return row
        }
        refreshRunning()
        let folders = rows.compactMap(\.app.folder)
        Task.detached(priority: .utility) {
            var hashes: [String: String] = [:]
            for folder in folders { hashes[folder.path] = gitHead(of: folder) }
            await MainActor.run { [weak self] in self?.applyGitHashes(hashes) }
        }
        let quarantined = rows.flatMap { row in row.quarantined.compactMap { row.url(of: $0) } }
        guard !quarantined.isEmpty else { return }
        Task.detached(priority: .utility) {
            var found: [String: CodeSignature] = [:]
            for url in quarantined { found[url.path] = Self.signature(of: url) }
            await MainActor.run { [weak self] in self?.signatures = found }
        }
    }

    private func applyGitHashes(_ hashes: [String: String]) {
        gitHashes = hashes
        for index in rows.indices { rows[index].gitHash = hashes[rows[index].id] }
    }

    func refreshRunning() {
        let running = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        for index in rows.indices {
            var byVariant: [Variant: [NSRunningApplication]] = [:]
            for app in running {
                if let variant = rows[index].app.variant(bundleID: app.bundleIdentifier, bundlePath: app.bundleURL?.path) {
                    byVariant[variant, default: []].append(app)
                }
            }
            rows[index].running = byVariant
        }
        // A dev build that just appeared (built from the Terminal) is on disk now.
        for index in rows.indices where rows[index].isRunning(.dev) && !rows[index].devExists {
            var row = AppRow(app: rows[index].app, home: home)
            row.running = rows[index].running
            row.gitHash = rows[index].gitHash
            rows[index] = row
        }
        updateIcon()
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        button.image = StatusIcon.image(devRunning: anyDevRunning)
        let devNames = rows.filter { $0.isRunning(.dev) }.map(\.app.name)
        button.toolTip = devNames.isEmpty
            ? "Pointsman"
            : String(localized: "Development builds running: \(devNames.joined(separator: ", "))")
    }

    // MARK: - Actions

    func confirmsQuit(_ row: AppRow) -> Bool {
        row.app.confirmsQuit(overrides: quitGuards)
    }

    func toggleQuitGuard(_ row: AppRow) {
        quitGuards[row.id] = !confirmsQuit(row)
        UserDefaults.standard.set(quitGuards, forKey: Self.quitGuardsKey)
    }

    /// The safety catch of protected apps: true when the app may be quit (asked if it is protected).
    private func mayQuit(_ row: AppRow, _ apps: [NSRunningApplication]) -> Bool {
        guard confirmsQuit(row), apps.contains(where: { !$0.isTerminated }) else { return true }
        popover.performClose(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit \(row.app.name)?")
        alert.informativeText = String(localized: "\(row.app.name) asks before quitting. Turn it off in its ⋯ menu: Confirm Before Quitting.")
        alert.addButton(withTitle: String(localized: "Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// One click: quit what runs and start the other one.
    func switchApp(_ row: AppRow) {
        guard let target = row.status.switchTarget, let url = row.url(of: target),
              mayQuit(row, row.allRunning) else { return }
        perform(row) { [self] in
            let (others, includesSelf) = splitOffSelf(row.allRunning)
            guard await quit(others, name: row.app.name) else { return }
            if await launch(url, name: row.app.name), includesSelf { NSApp.terminate(nil) }
        }
    }

    /// Pointsman itself among the apps to quit: it can only quit itself last, after starting the other build.
    private func splitOffSelf(_ apps: [NSRunningApplication]) -> (others: [NSRunningApplication], includesSelf: Bool) {
        let own = NSRunningApplication.current.processIdentifier
        let others = apps.filter { $0.processIdentifier != own }
        return (others, others.count != apps.count)
    }

    /// Starts one of the two; for an exclusive app (both must never run) the other one is quit first.
    func launch(_ row: AppRow, _ variant: Variant) {
        guard let url = row.url(of: variant) else { return }
        let others = row.app.exclusive ? row.allRunning.filter { !(row.running[variant] ?? []).contains($0) } : []
        guard mayQuit(row, others) else { return }
        perform(row) { [self] in
            let (rest, includesSelf) = splitOffSelf(others)
            guard await quit(rest, name: row.app.name) else { return }
            if await launch(url, name: row.app.name), includesSelf { NSApp.terminate(nil) }
        }
    }

    func quit(_ row: AppRow, _ variant: Variant? = nil) {
        let apps = variant.map { row.running[$0] ?? [] } ?? row.allRunning
        guard mayQuit(row, apps) else { return }
        perform(row) { [self] in
            let (others, includesSelf) = splitOffSelf(apps)
            if await quit(others, name: row.app.name), includesSelf { NSApp.terminate(nil) }
        }
    }

    /// Quits the app, resets its privacy permissions (tccutil, own user only), opens the System Settings pane and
    /// starts the app again, so it asks for them anew – the fix when macOS keeps a permission that no longer works.
    func resetPermissions(_ row: AppRow, _ variant: Variant) {
        guard let url = row.url(of: variant), !row.app.tccServices.isEmpty else { return }
        let bundleID = variant == .dev ? row.app.devBundleID : row.app.releaseBundleID
        let apps = row.running[variant] ?? []
        guard mayQuit(row, apps) else { return }
        perform(row) { [self] in
            guard await quit(apps, name: row.app.name) else { return }
            var failed: [String] = []
            for service in row.app.tccServices where !(await Self.tccReset(service: service, bundleID: bundleID)) {
                failed.append(service)
            }
            if !failed.isEmpty {
                showError(String(localized: "Can't reset the permissions of \(row.app.name)."),
                          TCCError(services: failed, bundleID: bundleID))
                return
            }
            if let service = row.app.tccServices.first {
                NSWorkspace.shared.open(Privacy.settingsURL(service: service))
            }
            try? await Task.sleep(for: .seconds(1.5))
            await launch(url, name: row.app.name)
        }
    }

    private nonisolated static func tccReset(service: String, bundleID: String) async -> Bool {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = Privacy.resetArguments(service: service, bundleID: bundleID)
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }.value
    }

    /// One click for an app Gatekeeper refuses (not notarized, e.g. from a Homebrew tap): checks its signature,
    /// removes the quarantine flag (`xattr -dr`, own user only, never with sudo) and starts it.
    func removeQuarantine(_ row: AppRow, _ variant: Variant) {
        guard let url = row.url(of: variant), !busy.contains(row.id) else { return }
        let bundleID = variant == .dev ? row.app.devBundleID : row.app.releaseBundleID
        busy.insert(row.id)
        Task {
            let result = await Task.detached { Self.unquarantine(url, bundleID: bundleID) }.value
            busy.remove(row.id)
            reload()
            switch result {
            case .success:
                // Already running (opened with "Open Anyway"): the quarantine is gone, nothing to start.
                if let fresh = rows.first(where: { $0.id == row.id }), !fresh.isRunning(variant) {
                    launch(fresh, variant)
                }
            case .failure(let error):
                showError(String(localized: "Can't remove the quarantine of \(row.app.name)."), error)
            }
        }
    }

    private nonisolated static func unquarantine(_ url: URL, bundleID: String) -> Result<Void, QuarantineError> {
        guard BundleInfo(appURL: url)?.bundleID == bundleID else { return .failure(.wrongBundle(bundleID)) }
        let verify = run("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path])
        guard verify.status == 0 else { return .failure(.badSignature(verify.output)) }
        let remove = run("/usr/bin/xattr", Quarantine.removeArguments(appURL: url))
        guard remove.status == 0 else { return .failure(.xattrFailed(remove.output)) }
        return Quarantine.isQuarantined(url) ? .failure(.xattrFailed("")) : .success(())
    }

    private nonisolated static func signature(of url: URL) -> CodeSignature? {
        let result = run("/usr/bin/codesign", ["-dvv", url.path])
        return result.status == 0 ? CodeSignature(codesignOutput: result.output) : nil
    }

    /// Runs a tool without a shell; `output` is its standard error and output.
    private nonisolated static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus,
                String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private enum QuarantineError: LocalizedError {
        case wrongBundle(String), badSignature(String), xattrFailed(String)
        var errorDescription: String? {
            switch self {
            case .wrongBundle(let id):
                String(localized: "The app on disk is not \(id). Nothing was changed.")
            case .badSignature(let output):
                String(localized: "Its code signature is not valid, so the quarantine stays. Nothing was changed.")
                    + (output.isEmpty ? "" : "\n\n" + output)
            case .xattrFailed(let output):
                String(localized: "xattr couldn't remove the quarantine, e.g. because the app belongs to another user.")
                    + (output.isEmpty ? "" : "\n\n" + output)
            }
        }
    }

    func showInFinder(_ row: AppRow, _ variant: Variant) {
        guard let url = row.url(of: variant) else { return }
        popover.performClose(nil)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Opens the Terminal with the build command in the repository (a .command file: no Automation permission).
    func build(_ row: AppRow) {
        // run.sh restarts the running dev build.
        guard let command = row.app.buildCommand, let folder = row.app.folder,
              mayQuit(row, row.running[.dev] ?? []) else { return }
        popover.performClose(nil)
        let scripts = URL.cachesDirectory.appending(path: "Pointsman")
        let script = scripts.appending(path: "Build \(row.app.name.replacingOccurrences(of: "/", with: "-")).command")
        let text = """
        #!/bin/zsh
        # Written by Pointsman: builds \(row.app.name).
        cd \(shellQuoted(folder.path)) || exit 1
        print -r -- \(shellQuoted("▶ " + command))
        \(command)

        """
        do {
            try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
            try text.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch {
            showError(String(localized: "Can't prepare the build of \(row.app.name)."), error)
            return
        }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([script], withApplicationAt: terminal,
                                configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in self?.showError(String(localized: "Can't open the Terminal."), error) }
        }
    }

    private func perform(_ row: AppRow, _ work: @escaping @MainActor () async -> Void) {
        guard !busy.contains(row.id) else { return }
        busy.insert(row.id)
        Task {
            await work()
            busy.remove(row.id)
            refreshRunning()
        }
    }

    /// Asks the apps to quit; after a timeout offers to force quit. True when none of them runs any more.
    private func quit(_ apps: [NSRunningApplication], name: String) async -> Bool {
        let apps = apps.filter { !$0.isTerminated }
        guard !apps.isEmpty else { return true }
        apps.forEach { $0.terminate() }
        if await waitUntilTerminated(apps, seconds: 6) { return true }
        popover.performClose(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "\(name) is not quitting.")
        alert.informativeText = String(localized: "Force quit it? Unsaved changes will be lost.")
        alert.addButton(withTitle: String(localized: "Force Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        apps.forEach { $0.forceTerminate() }
        return await waitUntilTerminated(apps, seconds: 3)
    }

    private func waitUntilTerminated(_ apps: [NSRunningApplication], seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if apps.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return apps.allSatisfy(\.isTerminated)
    }

    @discardableResult
    private func launch(_ url: URL, name: String) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // The other build may still run with the same bundle ID (an Xcode debug build): start this one anyway.
        configuration.createsNewApplicationInstance = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return true
        } catch {
            Self.log.error("launch failed: \(error, privacy: .public)")
            showError(String(localized: "Can't start \(name)."), error)
            return false
        }
    }

    private struct TCCError: LocalizedError {
        let services: [String]
        let bundleID: String
        var errorDescription: String? {
            "tccutil reset \(services.joined(separator: ", ")) \(bundleID)"
        }
    }

    private func showError(_ message: String, _ error: Error) {
        popover.performClose(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    // MARK: - Menu

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            reload()
            services.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            watchServicesWhileShown()
        }
    }

    /// Services change without notifications: checked every few seconds while the popover is open.
    private func watchServicesWhileShown() {
        servicesWatch?.cancel()
        servicesWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.popover.isShown else { return }
                self.services.refresh()
            }
        }
    }

    private func showMenu() {
        popover.performClose(nil)
        statusItem.menu = makeMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let login = NSMenuItem(title: String(localized: "Open at Login"), action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        let settings = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings),
                                  keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "Quit Pointsman"), action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            showError(String(localized: "Can't change Open at Login."), error)
        }
    }

    @objc func openSettings() {
        showSettings()
    }

    func showSettings(_ tab: SettingsTab? = nil, addApp: Bool = false) {
        popover.performClose(nil)
        settingsWindow.show(tab, addApp: addApp)
    }

    func chooseProjectFolders() {
        popover.performClose(nil)
        store.chooseProjectFolders()
    }
}
