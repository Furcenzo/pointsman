// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import PointsmanCore
import ServiceManagement
import SwiftUI

enum SettingsTab: Hashable {
    case general, apps, services
}

/// The Settings window (an agent app has no app menu, so Pointsman opens its own window).
@MainActor final class SettingsWindow {
    private var window: NSWindow?
    private let store: SettingsStore
    private let selection = SettingsSelection()

    init(store: SettingsStore) {
        self.store = store
    }

    func show(_ tab: SettingsTab? = nil, addApp: Bool = false) {
        if let tab { selection.tab = tab }
        if addApp { selection.addAppRequest += 1 }
        store.reloadFiles()
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(store: store, selection: selection))
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "Pointsman Settings")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 640, height: 460))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor final class SettingsSelection: ObservableObject {
    @Published var tab: SettingsTab = .general
    /// Increased to open the editor of a new app.
    @Published var addAppRequest = 0
}

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var selection: SettingsSelection

    var body: some View {
        TabView(selection: $selection.tab) {
            GeneralSettings(store: store)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            AppsSettings(store: store, selection: selection)
                .tabItem { Label("Apps", systemImage: "app.badge") }
                .tag(SettingsTab.apps)
            ServicesSettings(store: store)
                .tabItem { Label("Services", systemImage: "server.rack") }
                .tag(SettingsTab.services)
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 400)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @ObservedObject var store: SettingsStore
    @State private var selected: Set<String> = []
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Open at Login", isOn: Binding(get: { openAtLogin }, set: { setLogin($0) }))
            Divider()
            Text("Project folders")
                .font(.headline)
            Text("Pointsman lists the apps of the mac-app-kit projects in these folders: a folder with an app.conf, or a folder whose subfolders have one. Other apps can be added in Apps.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(store.projectFolders, id: \.self, selection: $selected) { path in
                Label { Text(verbatim: path) } icon: { Image(systemName: "folder") }
            }
            .listStyle(.bordered)
            .onDeleteCommand { remove() }
            HStack {
                Button { store.chooseProjectFolders() } label: { Image(systemName: "plus") }
                    .help("Add a project folder")
                Button { remove() } label: { Image(systemName: "minus") }
                    .disabled(selected.isEmpty)
                    .help("Remove the selected folders")
                Spacer()
            }
        }
    }

    private func remove() {
        store.removeProjectFolders(selected)
        selected = []
    }

    private func setLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = String(localized: "Can't change Open at Login.")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Apps

private struct EditedApp: Identifiable {
    let id = UUID()
    var index: Int?
    var entry: ExtraAppsFile.Entry
}

private struct AppsSettings: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var selection: SettingsSelection
    @State private var selected: Int?
    @State private var editing: EditedApp?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apps added by hand: any app with a release and a development build, e.g. an Xcode project. Without a dev build path Pointsman uses the newest Xcode build in DerivedData.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(selection: $selected) {
                ForEach(Array(store.extras.apps.enumerated()), id: \.offset) { index, entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: entry.name)
                        Text(verbatim: entry.bundleID).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(index)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { editing = EditedApp(index: index, entry: entry) }
                }
            }
            .listStyle(.bordered)
            .onDeleteCommand { remove() }
            if let error = store.extrasError {
                Text(verbatim: error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button { editing = EditedApp(entry: .init(name: "", bundleID: "")) } label: { Image(systemName: "plus") }
                    .help("Add an app")
                Button { remove() } label: { Image(systemName: "minus") }
                    .disabled(selected == nil)
                    .help("Remove the selected app")
                Button("Edit…") {
                    if let selected, store.extras.apps.indices.contains(selected) {
                        editing = EditedApp(index: selected, entry: store.extras.apps[selected])
                    }
                }
                .disabled(selected == nil)
                Spacer()
                Button("Open the File") { store.openInEditor(store.extrasURL) }
                    .help("extra-apps.json in Application Support")
            }
        }
        .sheet(item: $editing) { edited in
            AppEditor(store: store, index: edited.index, entry: edited.entry) { editing = nil }
        }
        .onChange(of: selection.addAppRequest, initial: true) { _, request in
            if request > 0 { editing = EditedApp(entry: .init(name: "", bundleID: "")) }
        }
    }

    private func remove() {
        guard let selected else { return }
        store.removeApps(at: [selected])
        self.selected = nil
    }
}

private struct AppEditor: View {
    let store: SettingsStore
    let index: Int?
    @State var entry: ExtraAppsFile.Entry
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(index == nil ? "Add App" : "Edit App").font(.headline)
            Form {
                HStack {
                    TextField("Name", text: $entry.name)
                    Button("Choose App…") { chooseRelease() }
                        .help("Fills in the name and bundle ID from an installed app")
                }
                TextField("Bundle ID", text: $entry.bundleID, prompt: Text(verbatim: "com.example.app"))
                TextField("Dev bundle ID", text: optional(\.devBundleID), prompt: Text("Same as the release"))
                HStack {
                    TextField("Dev build", text: optional(\.devApp), prompt: Text("Newest Xcode build"))
                    Button("Choose…") { chooseDevApp() }
                }
                HStack {
                    TextField("Project folder", text: optional(\.folder), prompt: Text("Optional"))
                    Button("Choose…") { chooseFolder() }
                }
                TextField("Build command", text: optional(\.build), prompt: Text(verbatim: "./scripts/run.sh"))
                    .help("Runs in the project folder in a Terminal window")
                Toggle("Confirm Before Quitting", isOn: Binding(
                    get: { entry.confirmQuit ?? false }, set: { entry.confirmQuit = $0 ? true : nil }))
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    store.saveApp(entry, replacing: index)
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(entry.name.trimmingCharacters(in: .whitespaces).isEmpty
                          || entry.bundleID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private func optional(_ keyPath: WritableKeyPath<ExtraAppsFile.Entry, String?>) -> Binding<String> {
        Binding(get: { entry[keyPath: keyPath] ?? "" },
                set: { entry[keyPath: keyPath] = $0.isEmpty ? nil : $0 })
    }

    private func pickApp(in directory: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = directory
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func chooseRelease() {
        guard let url = pickApp(in: URL(fileURLWithPath: "/Applications")), let bundle = Bundle(url: url) else { return }
        entry.bundleID = bundle.bundleIdentifier ?? entry.bundleID
        if entry.name.isEmpty {
            entry.name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
        }
    }

    private func chooseDevApp() {
        let start = entry.folder.map { ExtraAppsFile.Entry.expand($0, home: store.home, relativeTo: nil) }
        guard let url = pickApp(in: start) else { return }
        entry.devApp = store.displayPath(url)
        if let id = Bundle(url: url)?.bundleIdentifier, id != entry.bundleID { entry.devBundleID = id }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        entry.folder = store.displayPath(url)
    }
}

// MARK: - Services

private struct EditedService: Identifiable {
    let id = UUID()
    var index: Int?
    var service: ServiceDefinition
}

private struct ServicesSettings: View {
    @ObservedObject var store: SettingsStore
    @State private var selected: Int?
    @State private var editing: EditedService?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Development services that cost memory or power while they run. Commands run in zsh as you, in the service's folder.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(selection: $selected) {
                ForEach(Array(store.services.services.enumerated()), id: \.offset) { index, service in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: service.name)
                        Text(verbatim: summary(service)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .tag(index)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { editing = EditedService(index: index, service: service) }
                }
            }
            .listStyle(.bordered)
            .onDeleteCommand { remove() }
            if let error = store.servicesError {
                Text(verbatim: error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button { editing = EditedService(service: .init(id: "", name: "")) } label: { Image(systemName: "plus") }
                    .help("Add a service")
                Button { remove() } label: { Image(systemName: "minus") }
                    .disabled(selected == nil)
                    .help("Remove the selected service")
                Button("Edit…") {
                    if let selected, store.services.services.indices.contains(selected) {
                        editing = EditedService(index: selected, service: store.services.services[selected])
                    }
                }
                .disabled(selected == nil)
                Spacer()
                Button("Restore Defaults") { restoreDefaults() }
                Button("Open the File") { store.openInEditor(store.servicesURL) }
                    .help("services.json in Application Support")
            }
            Toggle("Also list other local servers (node, python… listening on a port)", isOn: Binding(
                get: { store.services.detectServers ?? true }, set: { store.setDetection(servers: $0) }))
            Toggle("Also list other running Docker containers", isOn: Binding(
                get: { store.services.detectContainers ?? true }, set: { store.setDetection(containers: $0) }))
        }
        .sheet(item: $editing) { edited in
            ServiceEditor(store: store, index: edited.index, service: edited.service) { editing = nil }
        }
    }

    private func summary(_ service: ServiceDefinition) -> String {
        if let port = service.port { return ":\(port)" + (service.startCommand.map { " · \($0)" } ?? "") }
        if let container = service.container { return container }
        return service.checkCommand ?? ""
    }

    private func remove() {
        guard let selected else { return }
        store.removeServices(at: [selected])
        self.selected = nil
    }

    private func restoreDefaults() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Restore the default services?")
        alert.informativeText = String(localized: "The services you added are removed.")
        alert.addButton(withTitle: String(localized: "Restore Defaults"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn { store.restoreDefaultServices() }
    }
}

private struct ServiceEditor: View {
    let store: SettingsStore
    let index: Int?
    @State var service: ServiceDefinition
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(index == nil ? "Add Service" : "Edit Service").font(.headline)
            Form {
                Section {
                    TextField("Name", text: $service.name)
                    HStack {
                        TextField("Folder", text: optional(\.folder), prompt: Text(verbatim: "~"))
                        Button("Choose…") { chooseFolder() }
                    }
                    Picker("Needs", selection: optional(\.needs)) {
                        Text("Nothing").tag("")
                        ForEach(store.services.services.filter { $0.id != service.id && !$0.id.isEmpty }) { other in
                            Text(verbatim: other.name).tag(other.id)
                        }
                    }
                    .help("Started before this one; stopped after it when nothing else uses it")
                }
                Section {
                    TextField("Port", text: Binding(
                        get: { service.port.map(String.init) ?? "" },
                        set: { service.port = Int($0.filter(\.isNumber)) }), prompt: Text("A server listening on it"))
                    TextField("Container", text: optional(\.container), prompt: Text("A Docker container name"))
                } footer: {
                    Text("With a port or a container the check, memory and stop need no commands.")
                }
                Section {
                    TextField("Check", text: optional(\.check), prompt: Text("Exit status 0 = running"))
                    TextField("Start", text: optional(\.start))
                    Toggle("Start in Terminal (runs in the foreground)", isOn: Binding(
                        get: { service.startInTerminal ?? false }, set: { service.startInTerminal = $0 ? true : nil }))
                    TextField("Stop", text: optional(\.stop))
                    TextField("Processes", text: optional(\.processes), prompt: Text("pgrep -f pattern, for the memory"))
                    TextField("In use", text: optional(\.inUse), prompt: Text("Exit status 0 = something still uses it"))
                    TextField("Available", text: optional(\.available), prompt: Text("Exit status 0 = installed"))
                }
            }
            .formStyle(.grouped)
            .font(.callout)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(service.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 560, height: 600)
    }

    private func optional(_ keyPath: WritableKeyPath<ServiceDefinition, String?>) -> Binding<String> {
        Binding(get: { service[keyPath: keyPath] ?? "" },
                set: { service[keyPath: keyPath] = $0.isEmpty ? nil : $0 })
    }

    private func save() {
        if service.id.isEmpty {
            let base = service.name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            var id = base
            var number = 2
            while store.services.services.contains(where: { $0.id == id }) {
                id = "\(base)-\(number)"
                number += 1
            }
            service.id = id
        }
        store.saveService(service, replacing: index)
        close()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        service.folder = store.displayPath(url)
    }
}
