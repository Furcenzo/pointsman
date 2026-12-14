// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import SwiftUI
import PointsmanCore

/// The popover: every app with what runs, and one button that switches between release and development build.
struct AppsView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var services: ServicesController
    @ObservedObject var store: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if controller.rows.isEmpty {
                EmptyAppsView(controller: controller, hasFolders: !store.projectFolders.isEmpty)
            }
            ForEach(controller.rows) { row in
                RowView(row: row, controller: controller, busy: controller.busy.contains(row.id))
                if row.id != controller.rows.last?.id { Divider().padding(.leading, 30) }
            }
            if let error = store.extrasError {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
            }
            ServicesSection(services: services, store: store, controller: controller)
            Divider().padding(.top, 4)
            HStack {
                Button("Settings…") { controller.showSettings() }
                Spacer()
                Menu {
                    Button("Add App…") { controller.showSettings(.apps, addApp: true) }
                    Button("Add Project Folder…") { controller.chooseProjectFolders() }
                    Button("Reload") {
                        controller.reload()
                        services.refresh()
                    }
                    Divider()
                    Button("Quit Pointsman") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .padding(.top, 6)
        .frame(width: 400)
    }
}

private struct RowView: View {
    let row: AppRow
    @ObservedObject var controller: Controller
    let busy: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            mainLine
            ForEach(Variant.allCases.filter { row.quarantined.contains($0) }, id: \.self) { variant in
                quarantineLine(variant)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// Gatekeeper refuses it: the warning with the one-click fix.
    private func quarantineLine(_ variant: Variant) -> some View {
        HStack(spacing: 6) {
            Label(variant == .release ? "Release is quarantined" : "Dev is quarantined",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .help("macOS won't open it: it was downloaded and isn't notarized.")
            Spacer(minLength: 8)
            Button("Remove Quarantine and Open") { controller.removeQuarantine(row, variant) }
                .controlSize(.small)
                .disabled(busy)
                .help(quarantineHelp(variant))
        }
        .padding(.leading, 18)
    }

    private func quarantineHelp(_ variant: Variant) -> String {
        let action = String(localized: "Checks the code signature, removes the quarantine (xattr -dr com.apple.quarantine) and opens it.")
        guard let path = row.url(of: variant)?.path, let signature = controller.signatures[path] else { return action }
        let signer = signature.signer.map { String(localized: "Signed by: \($0)") }
            ?? String(localized: "Signed ad hoc (no certificate)")
        return action + "\n" + signer
    }

    private var mainLine: some View {
        HStack(alignment: .center, spacing: 8) {
            StatusDot(status: row.status)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: row.app.name).font(.body.weight(.medium))
                    StatusLabel(status: row.status)
                    if controller.confirmsQuit(row) {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("Asks before quitting")
                    }
                }
                Text(verbatim: details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if busy {
                ProgressView().controlSize(.small)
            } else {
                primaryButtons
            }
            actionsMenu
        }
    }

    /// "Release 1.4.0 · Dev Nov 25, 14:03 @abc1234"
    private var details: String {
        var parts: [String] = []
        if let version = row.releaseVersion {
            parts.append(String(localized: "Release \(version)"))
        } else if row.releaseURL == nil {
            parts.append(String(localized: "Release not installed"))
        }
        if let built = row.devBuilt {
            var dev = String(localized: "Dev \(built.formatted(.dateTime.day().month(.abbreviated).hour().minute()))")
            if let hash = row.gitHash { dev += " @\(hash)" }
            parts.append(dev)
        } else if !row.devExists {
            parts.append(String(localized: "no Dev build"))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var primaryButtons: some View {
        switch row.status {
        case .release:
            if row.devExists {
                Button("→ Dev") { controller.switchApp(row) }
                    .help("Quit the release and start the development build")
            } else if row.canBuild {
                Button("Build") { controller.build(row) }
                    .help("Open the Terminal and build the development build")
            }
        case .dev:
            Button("→ Release") { controller.switchApp(row) }
                .disabled(row.releaseURL == nil)
                .help("Quit the development build and start the release")
        case .both:
            Button("Quit Dev") { controller.quit(row, .dev) }
        case .none:
            HStack(spacing: 4) {
                Button("Release") { controller.launch(row, .release) }
                    .disabled(row.releaseURL == nil)
                if row.devExists {
                    Button("Dev") { controller.launch(row, .dev) }
                } else if row.canBuild {
                    Button("Build") { controller.build(row) }
                        .help("Open the Terminal and build the development build")
                }
            }
        }
    }

    private var actionsMenu: some View {
        Menu {
            Button("Start Release") { controller.launch(row, .release) }
                .disabled(row.releaseURL == nil || row.isRunning(.release))
            Button("Start Dev") { controller.launch(row, .dev) }
                .disabled(!row.devExists || row.isRunning(.dev))
            Button("Quit") { controller.quit(row) }
                .disabled(row.status == .none)
            if !row.app.tccServices.isEmpty {
                Button("Reset Release Permissions") { controller.resetPermissions(row, .release) }
                    .disabled(row.releaseURL == nil)
                Button("Reset Dev Permissions") { controller.resetPermissions(row, .dev) }
                    .disabled(!row.devExists)
            }
            if !row.quarantined.isEmpty {
                ForEach(Variant.allCases.filter { row.quarantined.contains($0) }, id: \.self) { variant in
                    Button(variant == .release ? "Remove Release Quarantine and Open" : "Remove Dev Quarantine and Open") {
                        controller.removeQuarantine(row, variant)
                    }
                }
            }
            if !row.app.tccServices.isEmpty || !row.quarantined.isEmpty { Divider() }
            Toggle("Confirm Before Quitting", isOn: Binding(
                get: { controller.confirmsQuit(row) },
                set: { _ in controller.toggleQuitGuard(row) }))
            Divider()
            Button("Build and Run Dev") { controller.build(row) }
                .disabled(!row.canBuild)
            Divider()
            Button("Show Release in Finder") { controller.showInFinder(row, .release) }
                .disabled(row.releaseURL == nil)
            Button("Show Dev in Finder") { controller.showInFinder(row, .dev) }
                .disabled(!row.devExists)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(busy)
    }
}

private struct StatusDot: View {
    let status: RunStatus

    var body: some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(.secondary.opacity(status == .none ? 0.6 : 0), lineWidth: 1))
            .frame(width: 10, height: 10)
    }

    private var color: Color {
        switch status {
        case .none: .clear
        case .release: .green
        case .dev: .orange
        case .both: .purple
        }
    }
}

private struct StatusLabel: View {
    let status: RunStatus

    var body: some View {
        switch status {
        case .none: EmptyView()
        case .release: tag("Release", .green)
        case .dev: tag("Dev", .orange)
        case .both: tag("Both", .purple)
        }
    }

    private func tag(_ title: LocalizedStringKey, _ color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

/// First launch: no project folders yet, or nothing found in them.
private struct EmptyAppsView: View {
    let controller: Controller
    let hasFolders: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(hasFolders ? "No apps found in the project folders." : "Which apps should Pointsman switch?")
                .font(.body.weight(.medium))
            Text("Choose the folder with your projects (mac-app-kit projects have an app.conf), or add any app with a development build, e.g. an Xcode project.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose Project Folder…") { controller.chooseProjectFolders() }
                Button("Add App…") { controller.showSettings(.apps, addApp: true) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Development services: VM, containers, local servers, simulators – what runs and how much memory it takes.
private struct ServicesSection: View {
    @ObservedObject var services: ServicesController
    @ObservedObject var store: SettingsStore
    let controller: Controller

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.top, 4)
            HStack(spacing: 6) {
                Text("Dev Services")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let total = totalMemory {
                    Text(verbatim: "· " + formatted(total))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Memory of the running services (containers are part of the Docker VM)")
                }
                Spacer()
                if !services.loaded { ProgressView().controlSize(.mini) }
                Button { controller.showSettings(.services) } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
                    .help("Edit Services…")
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 2)
            ForEach(services.rows) { row in
                ServiceRowView(row: row, services: services, busy: services.busy.contains(row.id))
            }
            if let error = store.servicesError {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
            }
        }
    }

    /// Without containers: their memory is already in the VM's.
    private var totalMemory: UInt64? {
        let values = services.rows.filter { $0.running == true && !$0.memoryInVM }.compactMap(\.memory)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
}

private struct ServiceRowView: View {
    let row: ServiceRow
    let services: ServicesController
    let busy: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(row.running == true ? Color.blue : .clear)
                .overlay(Circle().strokeBorder(.secondary.opacity(row.running == true ? 0 : 0.6), lineWidth: 1))
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: row.name).font(.callout.weight(.medium))
                    if case .configured = row.kind {} else {
                        Text("found")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("Not in the services file: found running")
                    }
                }
                Text(verbatim: details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if busy {
                ProgressView().controlSize(.small)
            } else if row.running == true {
                Button("Stop") { services.stop(row) }
                    .disabled(!row.canStop)
                    .help(stopHelp)
            } else if row.running == false, row.canStart {
                Button("Start") { services.start(row) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var details: String {
        var parts: [String] = []
        switch row.running {
        case true?:
            if let memory = row.memory {
                parts.append(row.memoryInVM
                    ? String(localized: "\(formatted(memory)) in the VM")
                    : formatted(memory))
            } else {
                parts.append(String(localized: "Running"))
            }
        case false?: parts.append(String(localized: "Not running"))
        case nil: parts.append(String(localized: "Can't be checked"))
        }
        if let detail = row.detail, !detail.isEmpty { parts.append(detail) }
        return parts.joined(separator: " · ")
    }

    private var stopHelp: LocalizedStringKey {
        switch row.kind {
        case .configured: "Stop it with its stop command (what needs it stops first)"
        case .server: "Send it SIGTERM (asks before force quitting)"
        case .container: "docker stop"
        }
    }
}

private func formatted(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
}
