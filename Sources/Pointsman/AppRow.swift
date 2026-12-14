// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import PointsmanCore

/// One app in the list: what is on disk and what is running.
struct AppRow: Identifiable {
    let app: ManagedApp
    var releaseURL: URL?
    var releaseVersion: String?
    var devExists = false
    var devBuilt: Date?
    var gitHash: String?
    /// Builds with the macOS quarantine flag (Gatekeeper won't open them if they aren't notarized).
    var quarantined: Set<Variant> = []
    var running: [Variant: [NSRunningApplication]] = [:]

    var id: String { app.id }
    var status: RunStatus { RunStatus(Set(running.filter { !$0.value.isEmpty }.keys)) }
    var allRunning: [NSRunningApplication] { running.values.flatMap { $0 } }

    func url(of variant: Variant) -> URL? {
        switch variant {
        case .release: releaseURL
        case .dev: devExists ? app.devAppURL : nil
        }
    }

    var canBuild: Bool { app.buildCommand != nil && app.folder != nil }

    func isRunning(_ variant: Variant) -> Bool { !(running[variant] ?? []).isEmpty }

    /// A sample app for the README screenshots (nothing read from disk; "running" uses Pointsman's own process).
    init(sample app: ManagedApp, release: String?, devBuilt: Date?, gitHash: String?, running: Set<Variant>) {
        self.app = app
        releaseURL = release.map { _ in URL(fileURLWithPath: "/Applications/\(app.name).app") }
        releaseVersion = release
        devExists = devBuilt != nil
        self.devBuilt = devBuilt
        self.gitHash = gitHash
        for variant in running { self.running[variant] = [NSRunningApplication.current] }
    }

    /// Reads the bundles on disk (the running part stays empty).
    init(app: ManagedApp, home: URL) {
        self.app = app
        let candidates = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.releaseBundleID)
        releaseURL = app.pickRelease(from: candidates, home: home)
        if releaseURL == nil {
            // LaunchServices may not know it yet (copied a moment ago).
            let guess = URL(fileURLWithPath: "/Applications/\(app.name).app")
            if BundleInfo(appURL: guess)?.bundleID == app.releaseBundleID { releaseURL = guess }
        }
        if let releaseURL {
            releaseVersion = BundleInfo(appURL: releaseURL)?.version
        }
        if let plist = app.devAppURL?.appending(path: "Contents/Info.plist"),
           let attributes = try? FileManager.default.attributesOfItem(atPath: plist.path) {
            devExists = true
            devBuilt = attributes[.modificationDate] as? Date
        }
        for variant in Variant.allCases {
            if let url = url(of: variant), Quarantine.isQuarantined(url) { quarantined.insert(variant) }
        }
    }
}

/// Short hash of the repository's HEAD (nil when it isn't a git repository). Runs git, so call it off the main actor.
func gitHead(of folder: URL) -> String? {
    guard FileManager.default.fileExists(atPath: folder.appending(path: ".git").path)
            || FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().appending(path: ".git").path)
    else { return nil }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-C", folder.path, "rev-parse", "--short", "HEAD"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    let hash = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    return hash.isEmpty ? nil : hash
}
