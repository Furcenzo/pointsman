// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Darwin
import Foundation
import Testing
@testable import PointsmanCore

@Suite struct QuarantineTests {
    private func setQuarantine(_ url: URL) {
        let value = Array("0081;00000000;Test;".utf8)
        let result = setxattr(url.path, Quarantine.attribute, value, value.count, 0, 0)
        #expect(result == 0)
    }

    @Test func detectsAndRemovesQuarantine() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "QuarantineTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appending(path: "Sample.app")
        let inner = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let binary = inner.appending(path: "Sample")
        try Data("x".utf8).write(to: binary)

        #expect(!Quarantine.isQuarantined(app))
        setQuarantine(app)
        setQuarantine(binary)
        #expect(Quarantine.isQuarantined(app))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = Quarantine.removeArguments(appURL: app)
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(!Quarantine.isQuarantined(app))
        #expect(!Quarantine.isQuarantined(binary))
    }

    @Test func missingAppIsNotQuarantined() {
        #expect(!Quarantine.isQuarantined(URL(fileURLWithPath: "/nonexistent/Nothing.app")))
    }

    @Test func parsesCodesignOutput() {
        let output = """
        Executable=/Applications/Sample.app/Contents/MacOS/Sample
        Identifier=com.example.sample
        Format=app bundle with Mach-O universal (x86_64 arm64)
        Signature size=1655
        Authority=Example Release
        Authority=Example Root
        TeamIdentifier=not set
        """
        let signature = CodeSignature(codesignOutput: output)
        #expect(signature == CodeSignature(identifier: "com.example.sample",
                                           authorities: ["Example Release", "Example Root"]))
        #expect(signature.signer == "Example Release")
    }

    @Test func parsesAdhocSignature() {
        let signature = CodeSignature(codesignOutput: "Identifier=com.example.sample\nSignature=adhoc\nTeamIdentifier=not set\n")
        #expect(signature.adhoc)
        #expect(signature.signer == nil)
        #expect(signature.teamID == nil)
    }
}
