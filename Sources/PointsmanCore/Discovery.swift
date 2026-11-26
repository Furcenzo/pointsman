// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation

/// Finds the apps: `app.conf` of mac-app-kit apps in the project folders plus the apps added by hand.
public enum Discovery {
    /// Each folder is a project (`<folder>/app.conf`) or holds projects (`<folder>/*/app.conf`).
    public static func scan(roots: [URL], extras: [ManagedApp] = [], fileManager: FileManager = .default) -> [ManagedApp] {
        var apps: [ManagedApp] = []
        func add(_ folder: URL) {
            guard let text = try? String(contentsOf: folder.appending(path: "app.conf"), encoding: .utf8),
                  let app = ManagedApp(folder: folder, appConf: text),
                  !apps.contains(where: { $0.id == app.id }) else { return }
            apps.append(app)
        }
        for root in roots {
            if fileManager.fileExists(atPath: root.appending(path: "app.conf").path) {
                add(root)
                continue
            }
            let folders = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                               options: .skipsHiddenFiles)) ?? []
            folders.forEach(add)
        }
        // An added app for the same folder or bundle ID replaces the discovered one.
        apps.removeAll { app in extras.contains { $0.id == app.id || $0.releaseBundleID == app.releaseBundleID } }
        apps += extras
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Development builds made by Xcode: `<DerivedData>/*/Build/Products/*/<App>.app`.
public enum XcodeBuilds {
    public static var derivedData: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Developer/Xcode/DerivedData")
    }

    /// The most recently built app with the bundle ID (Debug, Release or any other configuration; not simulators).
    public static func find(bundleID: String, in derivedData: URL = derivedData,
                            fileManager: FileManager = .default) -> URL? {
        var best: (url: URL, date: Date)?
        let projects = (try? fileManager.contentsOfDirectory(at: derivedData, includingPropertiesForKeys: nil,
                                                            options: .skipsHiddenFiles)) ?? []
        for project in projects {
            let products = project.appending(path: "Build/Products")
            let configurations = (try? fileManager.contentsOfDirectory(at: products, includingPropertiesForKeys: nil,
                                                                      options: .skipsHiddenFiles)) ?? []
            for configuration in configurations where !configuration.lastPathComponent.contains("simulator")
                && !configuration.lastPathComponent.contains("iphoneos") {
                let items = (try? fileManager.contentsOfDirectory(at: configuration, includingPropertiesForKeys: nil,
                                                                 options: .skipsHiddenFiles)) ?? []
                for app in items where app.pathExtension == "app" {
                    let plist = app.appending(path: "Contents/Info.plist")
                    guard let data = try? Data(contentsOf: plist),
                          let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                          info["CFBundleIdentifier"] as? String == bundleID else { continue }
                    let date = (try? fileManager.attributesOfItem(atPath: plist.path)[.modificationDate] as? Date)
                        ?? .distantPast
                    if best == nil || date > best!.date { best = (app, date) }
                }
            }
        }
        return best?.url
    }
}

/// The apps added by hand (JSON): apps that are not mac-app-kit apps, e.g. an Xcode project.
public struct ExtraAppsFile: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var name: String
        public var bundleID: String
        /// Default: the same as `bundleID` (then the location tells release and dev apart).
        public var devBundleID: String?
        /// The project folder (optional); `~` is the home folder.
        public var folder: String?
        /// The development build, relative to `folder` (or absolute). Without it the newest Xcode build with the
        /// dev bundle ID in DerivedData is used.
        public var devApp: String?
        /// Run in `folder` by "Build"; default `./scripts/run.sh` when the folder has it, else no build action.
        public var build: String?
        /// Ask before quitting it (default false; the user can change it in the app's menu).
        public var confirmQuit: Bool?
        /// Permissions for "Reset Permissions" (tccutil names); default none.
        public var tccServices: [String]?

        public init(name: String, bundleID: String, devBundleID: String? = nil, folder: String? = nil,
                    devApp: String? = nil, build: String? = nil, confirmQuit: Bool? = nil,
                    tccServices: [String]? = nil) {
            self.name = name
            self.bundleID = bundleID
            self.devBundleID = devBundleID
            self.folder = folder
            self.devApp = devApp
            self.build = build
            self.confirmQuit = confirmQuit
            self.tccServices = tccServices
        }

        public var effectiveDevBundleID: String { devBundleID.flatMap { $0.isEmpty ? nil : $0 } ?? bundleID }

        /// `findXcodeBuild` looks a dev bundle ID up in DerivedData (when `devApp` isn't set).
        public func managedApp(home: URL, fileManager: FileManager = .default,
                               findXcodeBuild: (String) -> URL? = { _ in nil }) -> ManagedApp {
            let folderURL = folder.flatMap { $0.isEmpty ? nil : Self.expand($0, home: home, relativeTo: nil) }
            let devURL = devApp.flatMap { $0.isEmpty ? nil : Self.expand($0, home: home, relativeTo: folderURL) }
                ?? findXcodeBuild(effectiveDevBundleID)
            var command = build.flatMap { $0.isEmpty ? nil : $0 }
            if command == nil, let folderURL,
               fileManager.isExecutableFile(atPath: folderURL.appending(path: "scripts/run.sh").path) {
                command = "./scripts/run.sh"
            }
            return ManagedApp(name: name, releaseBundleID: bundleID, devBundleID: effectiveDevBundleID,
                              folder: folderURL, devAppURL: devURL, buildCommand: folderURL == nil ? nil : command,
                              confirmQuitByDefault: confirmQuit ?? false, tccServices: tccServices ?? [])
        }

        public static func expand(_ path: String, home: URL, relativeTo base: URL?) -> URL {
            if path == "~" { return home }
            if path.hasPrefix("~/") { return home.appending(path: String(path.dropFirst(2))) }
            if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
            return (base ?? home).appending(path: path)
        }
    }

    public var apps: [Entry]

    public init(apps: [Entry]) {
        self.apps = apps
    }

    public static func decode(_ data: Data) throws -> ExtraAppsFile {
        try JSONDecoder().decode(ExtraAppsFile.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// Shell-quotes a string for zsh (single quotes).
public func shellQuoted(_ string: String) -> String {
    "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
