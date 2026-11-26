// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import PointsmanCore

/// The user's settings: project folders (UserDefaults), apps added by hand and services (JSON files in
/// Application Support, also editable by hand).
@MainActor final class SettingsStore: ObservableObject {
    @Published private(set) var projectFolders: [String] =
        UserDefaults.standard.stringArray(forKey: SettingsStore.foldersKey) ?? []
    @Published private(set) var extras = ExtraAppsFile(apps: [])
    @Published private(set) var services = ServicesFile.defaults
    @Published private(set) var extrasError: String?
    @Published private(set) var servicesError: String?

    /// Called after every change (the controller reloads the list).
    var onChange: () -> Void = {}

    private static let foldersKey = "projectFolders"
    let home = FileManager.default.homeDirectoryForCurrentUser
    let folder = URL.applicationSupportDirectory.appending(path: "Pointsman")
    var extrasURL: URL { folder.appending(path: "extra-apps.json") }
    var servicesURL: URL { folder.appending(path: "services.json") }

    init() {
        reloadFiles()
    }

    /// Reads both files again (they may have been edited by hand).
    func reloadFiles() {
        extrasError = nil
        if let data = try? Data(contentsOf: extrasURL) {
            do {
                extras = try ExtraAppsFile.decode(data)
            } catch {
                extrasError = String(localized: "The added apps file can't be read: \(error.localizedDescription)")
            }
        } else {
            extras = ExtraAppsFile(apps: [])
        }
        servicesError = nil
        if let data = try? Data(contentsOf: servicesURL) {
            do {
                services = try ServicesFile.decode(data)
            } catch {
                servicesError = String(localized: "The services file can't be read: \(error.localizedDescription)")
            }
        } else {
            services = .defaults
        }
    }

    // MARK: - Project folders

    var projectFolderURLs: [URL] {
        projectFolders.map { ExtraAppsFile.Entry.expand($0, home: home, relativeTo: nil) }
    }

    /// Asks for folders (a project or a folder with projects) and adds them.
    func chooseProjectFolders() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose a project with an app.conf, or a folder with such projects.")
        guard panel.runModal() == .OK else { return }
        var folders = projectFolders
        for url in panel.urls {
            let path = displayPath(url)
            if !folders.contains(path) { folders.append(path) }
        }
        setProjectFolders(folders)
    }

    func removeProjectFolders(_ paths: Set<String>) {
        setProjectFolders(projectFolders.filter { !paths.contains($0) })
    }

    private func setProjectFolders(_ folders: [String]) {
        projectFolders = folders
        UserDefaults.standard.set(folders, forKey: Self.foldersKey)
        onChange()
    }

    /// `~/…` for paths in the home folder.
    func displayPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        if path == homePath { return "~" }
        return path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
    }

    // MARK: - Added apps

    func saveApp(_ entry: ExtraAppsFile.Entry, replacing index: Int?) {
        var file = extras
        if let index, file.apps.indices.contains(index) { file.apps[index] = entry } else { file.apps.append(entry) }
        file.apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        write({ try file.encoded() }, to: extrasURL) { extras = file }
    }

    func removeApps(at offsets: IndexSet) {
        var file = extras
        file.apps.remove(atOffsets: offsets)
        write({ try file.encoded() }, to: extrasURL) { extras = file }
    }

    // MARK: - Services

    func saveService(_ service: ServiceDefinition, replacing index: Int?) {
        var file = services
        if let index, file.services.indices.contains(index) {
            file.services[index] = service
        } else {
            file.services.append(service)
        }
        saveServices(file)
    }

    func removeServices(at offsets: IndexSet) {
        var file = services
        file.services.remove(atOffsets: offsets)
        saveServices(file)
    }

    func setDetection(servers: Bool? = nil, containers: Bool? = nil) {
        var file = services
        if let servers { file.detectServers = servers }
        if let containers { file.detectContainers = containers }
        saveServices(file)
    }

    func restoreDefaultServices() {
        saveServices(.defaults)
    }

    private func saveServices(_ file: ServicesFile) {
        write({ try file.encoded() }, to: servicesURL) { services = file }
    }

    // MARK: - Files

    private func write(_ encode: () throws -> Data, to url: URL, then apply: () -> Void) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try encode().write(to: url, options: .atomic)
            apply()
            extrasError = nil
            servicesError = nil
            onChange()
        } catch {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = String(localized: "Can't save the settings.")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    /// Opens a settings file in the text editor (written with the current settings first).
    func openInEditor(_ url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) {
            let services = services, extras = extras
            let isServices = url == servicesURL
            write({ try isServices ? services.encoded() : extras.encoded() }, to: url) {}
        }
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let editor = NSWorkspace.shared.urlForApplication(toOpen: url) ?? textEdit
        NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }
}
