// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation

/// An app with two builds: the installed release and a development build (from a repository or Xcode).
public struct ManagedApp: Identifiable, Hashable, Sendable {
    /// The project folder, or the bundle ID for an app added without one.
    public var id: String { folder?.path ?? "bundle:\(releaseBundleID)" }
    public let name: String
    public let releaseBundleID: String
    /// `<id>.dev` for mac-app-kit apps; may equal `releaseBundleID` (e.g. an Xcode debug build), then only the
    /// path tells the two apart.
    public let devBundleID: String
    /// The project (where the build command runs); nil for an app added without one.
    public let folder: URL?
    /// Nil when there is no development build (yet).
    public let devAppURL: URL?
    /// Shell command that builds (and starts) the development build, run in `folder`; nil = no build action.
    public let buildCommand: String?
    /// Ask before quitting it (e.g. an app whose windows hold work in progress); the user can override it per app.
    public let confirmQuitByDefault: Bool
    /// Release and dev build must never run at the same time (`RUN_QUITS_INSTALLED=1`, e.g. two copies of a
    /// menu bar manager would fight): starting one quits the other first.
    public let exclusive: Bool
    /// Privacy permissions (tccutil service names) that "Reset Permissions" resets: app.conf's `TCC_SERVICES`
    /// (space separated, empty = none), Accessibility when it isn't set.
    public let tccServices: [String]

    public init(name: String, releaseBundleID: String, devBundleID: String, folder: URL?, devAppURL: URL?,
                buildCommand: String?, confirmQuitByDefault: Bool = false, exclusive: Bool = false,
                tccServices: [String] = ["Accessibility"]) {
        self.name = name
        self.releaseBundleID = releaseBundleID
        self.devBundleID = devBundleID
        self.folder = folder?.standardizedFileURL
        self.devAppURL = devAppURL?.standardizedFileURL
        self.buildCommand = buildCommand
        self.confirmQuitByDefault = confirmQuitByDefault
        self.exclusive = exclusive
        self.tccServices = tccServices
    }

    /// A mac-app-kit app from its `app.conf` (nil without APP_NAME or BUNDLE_ID). The dev build is where run.sh
    /// starts it (`DEV_APP_PATH` of app-config.sh): `DEV_INSTALL_DIR/<App> Dev.app` when set, else in build/.
    public init?(folder: URL, appConf: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let conf = AppConf.parse(appConf)
        guard let name = conf["APP_NAME"], !name.isEmpty, let id = conf["BUNDLE_ID"], !id.isEmpty else { return nil }
        let devChannel = (conf["DEV_CHANNEL"] ?? "1") == "1"
        let bundle = "\(devChannel ? "\(name) Dev" : name).app"
        var devAppURL = folder.appending(path: "build/\(bundle)")
        if devChannel, var installDir = conf["DEV_INSTALL_DIR"], !installDir.isEmpty {
            for prefix in ["~/", "$HOME/", "${HOME}/"] where installDir.hasPrefix(prefix) {
                installDir = home.path + "/" + installDir.dropFirst(prefix.count)
            }
            if installDir.hasPrefix("/") { devAppURL = URL(fileURLWithPath: installDir).appending(path: bundle) }
        }
        self.init(name: name, releaseBundleID: id, devBundleID: devChannel ? "\(id).dev" : id, folder: folder,
                  devAppURL: devAppURL, buildCommand: "./scripts/run.sh",
                  exclusive: conf["RUN_QUITS_INSTALLED"] == "1",
                  tccServices: conf["TCC_SERVICES"].map { $0.split(separator: " ").map(String.init) } ?? ["Accessibility"])
    }

    /// Whether quitting asks first: the user's choice for this app (`overrides`, by `id`), else the default.
    public func confirmsQuit(overrides: [String: Bool]) -> Bool {
        overrides[id] ?? confirmQuitByDefault
    }

    /// Which of the two a running app is, from its bundle ID and location (nil = neither).
    public func variant(bundleID: String?, bundlePath: String?) -> Variant? {
        if let bundlePath, let devAppURL, Self.samePath(bundlePath, devAppURL.path) { return .dev }
        if devBundleID != releaseBundleID, bundleID == devBundleID { return .dev }
        if bundleID == releaseBundleID { return .release }
        return nil
    }

    /// The installed release among the apps LaunchServices knows for the bundle ID: never one inside the
    /// project (build folders, staging copies) or Xcode's build folders, /Applications first, then
    /// ~/Applications, then anything else.
    public func pickRelease(from candidates: [URL], home: URL) -> URL? {
        let folderPath = folder.map { $0.resolvingSymlinksInPath().path + "/" }
        let usable = candidates.filter {
            let path = $0.resolvingSymlinksInPath().path
            if let folderPath, path.hasPrefix(folderPath) { return false }
            if path.contains("/DerivedData/") || path.contains("/Build/Products/") { return false }
            return devAppURL.map { !Self.samePath(path, $0.path) } ?? true
        }
        func rank(_ url: URL) -> Int {
            let parent = url.resolvingSymlinksInPath().deletingLastPathComponent().path
            if parent == "/Applications" { return 0 }
            if parent == home.appending(path: "Applications").resolvingSymlinksInPath().path { return 1 }
            return 2
        }
        return usable.min { (rank($0), $0.path) < (rank($1), $1.path) }
    }

    static func samePath(_ a: String, _ b: String) -> Bool {
        func normalized(_ path: String) -> String {
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        return a == b || normalized(a) == normalized(b)
    }
}

public enum Variant: String, Sendable, CaseIterable {
    case release, dev
}

/// macOS privacy permissions as tccutil and System Settings name them.
public enum Privacy {
    /// The System Settings pane of a tccutil service (Privacy & Security overview for the less common ones).
    public static func settingsURL(service: String) -> URL {
        let anchors = ["Accessibility": "Privacy_Accessibility", "ScreenCapture": "Privacy_ScreenCapture",
                       "ListenEvent": "Privacy_ListenEvent", "AppleEvents": "Privacy_Automation",
                       "SystemPolicyAllFiles": "Privacy_AllFiles", "Camera": "Privacy_Camera",
                       "Microphone": "Privacy_Microphone"]
        let anchor = anchors[service].map { "?\($0)" } ?? ""
        return URL(string: "x-apple.systempreferences:com.apple.preference.security\(anchor)")!
    }

    /// Arguments for /usr/bin/tccutil that reset `service` for one app.
    public static func resetArguments(service: String, bundleID: String) -> [String] {
        ["reset", service, bundleID]
    }
}

/// What is running of one app.
public enum RunStatus: Sendable, Equatable {
    case none, release, dev, both

    public init(_ variants: Set<Variant>) {
        switch (variants.contains(.release), variants.contains(.dev)) {
        case (true, true): self = .both
        case (true, false): self = .release
        case (false, true): self = .dev
        case (false, false): self = .none
        }
    }

    /// What one click on "switch" starts: the other one. Nil when nothing (or both) runs.
    public var switchTarget: Variant? {
        switch self {
        case .release: .dev
        case .dev: .release
        case .none, .both: nil
        }
    }
}
