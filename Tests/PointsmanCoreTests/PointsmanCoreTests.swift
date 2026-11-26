// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation
import Testing
@testable import PointsmanCore

@Suite struct AppConfTests {
    @Test func readsAssignmentsAndSkipsTheRest() {
        let conf = AppConf.parse("""
        # comment
        APP_NAME="Sample App"                  # name of the .app
        BUNDLE_ID='com.example.sampleapp'
          DEV_CHANNEL=1 # dev
        CASK=""
        [[ -n "$X" ]] && FOO=bar
        QUOTED="say \\"hi\\""
        """)
        #expect(conf["APP_NAME"] == "Sample App")
        #expect(conf["BUNDLE_ID"] == "com.example.sampleapp")
        #expect(conf["DEV_CHANNEL"] == "1")
        #expect(conf["CASK"] == "")
        #expect(conf["QUOTED"] == "say \"hi\"")
        #expect(conf.count == 5)
    }
}

@Suite struct ManagedAppTests {
    let folder = URL(fileURLWithPath: "/Users/x/Developer/Sketchpad")

    @Test func kitAppHasDevChannel() throws {
        let app = try #require(ManagedApp(folder: folder, appConf: "APP_NAME=\"Sketchpad\"\nBUNDLE_ID=\"a.b.sketchpad\""))
        #expect(app.devBundleID == "a.b.sketchpad.dev")
        #expect(app.devAppURL?.path == "/Users/x/Developer/Sketchpad/build/Sketchpad Dev.app")
        #expect(app.buildCommand == "./scripts/run.sh")
    }

    @Test func withoutDevChannelTheDevBuildKeepsTheID() throws {
        let app = try #require(ManagedApp(folder: folder, appConf: "APP_NAME=Sketchpad\nBUNDLE_ID=a.b\nDEV_CHANNEL=0"))
        #expect(app.devBundleID == "a.b")
        #expect(app.devAppURL?.lastPathComponent == "Sketchpad.app")
    }

    @Test func devInstallDirMovesTheDevBuild() throws {
        let home = URL(fileURLWithPath: "/Users/x")
        let conf = "APP_NAME=Hideaway\nBUNDLE_ID=a.s\nDEV_INSTALL_DIR=\"/Applications\"\nRUN_QUITS_INSTALLED=1"
        let app = try #require(ManagedApp(folder: folder, appConf: conf, home: home))
        #expect(app.devAppURL?.path == "/Applications/Hideaway Dev.app")
        #expect(app.exclusive)
        let tilde = try #require(ManagedApp(folder: folder, appConf: "APP_NAME=S\nBUNDLE_ID=a\nDEV_INSTALL_DIR=~/Apps",
                                            home: home))
        #expect(tilde.devAppURL?.path == "/Users/x/Apps/S Dev.app")
        #expect(!tilde.exclusive)
        // Without the dev channel run.sh refuses DEV_INSTALL_DIR; the build stays in build/.
        let noChannel = try #require(ManagedApp(folder: folder,
                                                appConf: "APP_NAME=S\nBUNDLE_ID=a\nDEV_CHANNEL=0\nDEV_INSTALL_DIR=/Applications"))
        #expect(noChannel.devAppURL?.path == folder.path + "/build/S.app")
        #expect(app.pickRelease(from: [URL(fileURLWithPath: "/Applications/Hideaway.app")], home: home)?.path
                == "/Applications/Hideaway.app")
    }

    @Test func tccServices() throws {
        let plain = try #require(ManagedApp(folder: folder, appConf: "APP_NAME=L\nBUNDLE_ID=a"))
        #expect(plain.tccServices == ["Accessibility"])
        let two = try #require(ManagedApp(folder: folder,
                                          appConf: "APP_NAME=L\nBUNDLE_ID=a\nTCC_SERVICES=\"Accessibility ScreenCapture\""))
        #expect(two.tccServices == ["Accessibility", "ScreenCapture"])
        let none = try #require(ManagedApp(folder: folder, appConf: "APP_NAME=L\nBUNDLE_ID=a\nTCC_SERVICES=\"\""))
        #expect(none.tccServices.isEmpty)
        #expect(Privacy.settingsURL(service: "ScreenCapture").absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        #expect(Privacy.resetArguments(service: "Accessibility", bundleID: "a.dev") == ["reset", "Accessibility", "a.dev"])
    }

    @Test func needsNameAndBundleID() {
        #expect(ManagedApp(folder: folder, appConf: "APP_NAME=Sketchpad") == nil)
    }

    @Test func variantByIDAndPath() throws {
        let app = try #require(ManagedApp(folder: folder, appConf: "APP_NAME=Sketchpad\nBUNDLE_ID=a.b"))
        #expect(app.variant(bundleID: "a.b", bundlePath: "/Applications/Sketchpad.app") == .release)
        #expect(app.variant(bundleID: "a.b.dev", bundlePath: "/tmp/Sketchpad Dev.app") == .dev)
        #expect(app.variant(bundleID: "other", bundlePath: "/Applications/Other.app") == nil)
    }

    @Test func sameIDIsToldApartByPath() {
        let app = ManagedApp(name: "Ledger", releaseBundleID: "a.ledger", devBundleID: "a.ledger", folder: folder,
                             devAppURL: folder.appending(path: "Debug/Ledger.app"), buildCommand: "make")
        #expect(app.variant(bundleID: "a.ledger", bundlePath: folder.path + "/Debug/Ledger.app") == .dev)
        #expect(app.variant(bundleID: "a.ledger", bundlePath: "/Users/x/Applications/Ledger.app") == .release)
    }

    @Test func releaseIsNeverInsideTheRepository() throws {
        let app = try #require(ManagedApp(folder: folder, appConf: "APP_NAME=Sketchpad\nBUNDLE_ID=a.b"))
        let home = URL(fileURLWithPath: "/Users/x")
        let pick = app.pickRelease(from: [
            folder.appending(path: "build/release/Sketchpad.app"),
            URL(fileURLWithPath: "/Users/x/Downloads/Sketchpad.app"),
            URL(fileURLWithPath: "/Applications/Sketchpad.app"),
        ], home: home)
        #expect(pick?.path == "/Applications/Sketchpad.app")
        #expect(app.pickRelease(from: [folder.appending(path: "build/Sketchpad.app")], home: home) == nil)
    }

    @Test func runStatus() {
        #expect(RunStatus([]) == .none)
        #expect(RunStatus([.release]).switchTarget == .dev)
        #expect(RunStatus([.dev]).switchTarget == .release)
        #expect(RunStatus([.dev, .release]) == .both)
        #expect(RunStatus([.dev, .release]).switchTarget == nil)
    }
}

@Suite struct DiscoveryTests {
    func writeConf(_ name: String, _ id: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "APP_NAME=\"\(name)\"\nBUNDLE_ID=\"\(id)\"\n".write(to: folder.appending(path: "app.conf"),
                                                               atomically: true, encoding: .utf8)
    }

    @Test func scansAppConfsAndMergesExtras() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pointsman-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, id) in [("Zeta", "a.zeta"), ("Alpha", "a.alpha"), ("Replaced", "a.replaced")] {
            try writeConf(name, id, in: root.appending(path: "projects/\(name)"))
        }
        try FileManager.default.createDirectory(at: root.appending(path: "projects/NoConf"), withIntermediateDirectories: true)
        // A folder that is a project itself.
        try writeConf("Solo", "a.solo", in: root.appending(path: "Solo"))
        let home = URL(fileURLWithPath: "/Users/x")
        let ledger = ExtraAppsFile.Entry(name: "Ledger", bundleID: "a.ledger", folder: "/x/Ledger", devApp: "D/B.app")
            .managedApp(home: home)
        let replaced = ExtraAppsFile.Entry(name: "Replaced by hand", bundleID: "a.replaced").managedApp(home: home)
        let apps = Discovery.scan(roots: [root.appending(path: "projects"), root.appending(path: "Solo"),
                                          root.appending(path: "missing")], extras: [ledger, replaced])
        #expect(apps.map(\.name) == ["Alpha", "Ledger", "Replaced by hand", "Solo", "Zeta"])
        #expect(apps[1].devAppURL?.path == "/x/Ledger/D/B.app")
        #expect(apps[1].devBundleID == "a.ledger")
        #expect(apps[2].folder == nil)
        #expect(apps[2].id == "bundle:a.replaced")
        #expect(apps[2].buildCommand == nil)
    }

    @Test func findsTheNewestXcodeBuild() throws {
        let derived = FileManager.default.temporaryDirectory.appending(path: "pointsman-dd-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: derived) }
        func makeApp(_ path: String, id: String, date: Date) throws -> URL {
            let app = derived.appending(path: path)
            let contents = app.appending(path: "Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist = contents.appending(path: "Info.plist")
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
                .write(to: plist)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: plist.path)
            return app
        }
        _ = try makeApp("Ledger-abc/Build/Products/Release/Ledger.app", id: "a.ledger", date: .init(timeIntervalSince1970: 1))
        let newest = try makeApp("Ledger-def/Build/Products/Debug/Ledger.app", id: "a.ledger", date: .init(timeIntervalSince1970: 9))
        _ = try makeApp("Ledger-def/Build/Products/Debug-iphonesimulator/Ledger.app", id: "a.ledger", date: .now)
        _ = try makeApp("Other-x/Build/Products/Debug/Other.app", id: "a.other", date: .now)
        #expect(XcodeBuilds.find(bundleID: "a.ledger", in: derived)?.standardizedFileURL == newest.standardizedFileURL)
        #expect(XcodeBuilds.find(bundleID: "a.none", in: derived) == nil)
        let entry = ExtraAppsFile.Entry(name: "Ledger", bundleID: "a.ledger")
        let app = entry.managedApp(home: URL(fileURLWithPath: "/Users/x")) { XcodeBuilds.find(bundleID: $0, in: derived) }
        #expect(app.devAppURL?.standardizedFileURL == newest.standardizedFileURL)
    }

    @Test func extraPathsExpandHome() {
        let entry = ExtraAppsFile.Entry(name: "B", bundleID: "a.b", folder: "~/P/B", devApp: "/abs/B.app", build: "make")
        let app = entry.managedApp(home: URL(fileURLWithPath: "/Users/x"))
        #expect(app.folder?.path == "/Users/x/P/B")
        #expect(app.devAppURL?.path == "/abs/B.app")
        #expect(app.buildCommand == "make")
    }

    @Test func confirmQuitDefaultAndOverride() throws {
        let home = URL(fileURLWithPath: "/Users/x")
        let guarded = ExtraAppsFile.Entry(name: "C", bundleID: "a.c", folder: "/x/C", devApp: "C.app", confirmQuit: true)
            .managedApp(home: home)
        let plain = ExtraAppsFile.Entry(name: "D", bundleID: "a.d", folder: "/x/D", devApp: "D.app").managedApp(home: home)
        #expect(guarded.confirmsQuit(overrides: [:]))
        #expect(!guarded.confirmsQuit(overrides: [guarded.id: false]))
        #expect(!plain.confirmsQuit(overrides: [:]))
        #expect(plain.confirmsQuit(overrides: [plain.id: true]))
        #expect(try ExtraAppsFile.decode(Data(#"{"apps":[{"name":"C","bundleID":"a","folder":"/c","devApp":"c.app"}]}"#.utf8))
            .apps[0].confirmQuit == nil)
    }

    @Test func extraFileRoundTrips() throws {
        let file = ExtraAppsFile(apps: [ExtraAppsFile.Entry(name: "L", bundleID: "a.l", devBundleID: "a.l.debug",
                                                            folder: "~/L", devApp: "b/L.app", build: "make run")])
        #expect(try ExtraAppsFile.decode(try file.encoded()) == file)
    }

    @Test func shellQuoting() {
        #expect(shellQuoted("it's here") == "'it'\\''s here'")
    }
}
