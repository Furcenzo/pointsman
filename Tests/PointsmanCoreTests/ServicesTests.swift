// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation
import Testing
@testable import PointsmanCore

@Suite struct ServicesTests {
    @Test func parsesListenersPerProcess() {
        let text = """
        p25848
        cclaude
        f16
        n127.0.0.1:53722
        p501
        cnode
        f20
        n*:8787
        f21
        n[::1]:8787
        f22
        n127.0.0.1:9229
        p600
        cControlCe
        """
        let listeners = ServiceParsing.listeners(lsofFields: text)
        #expect(listeners == [
            Listener(pid: 25848, command: "claude", ports: [53722]),
            Listener(pid: 501, command: "node", ports: [8787, 9229]),
        ])
    }

    @Test func recognizesServerCommands() {
        let commands = ServicesFile.defaultServerCommands
        #expect(ServiceParsing.isServer(command: "node", serverCommands: commands))
        #expect(ServiceParsing.isServer(command: "Python", serverCommands: commands))
        #expect(!ServiceParsing.isServer(command: "ControlCe", serverCommands: commands))
        #expect(!ServiceParsing.isServer(command: "limactl", serverCommands: commands))
    }

    @Test func parsesDockerSizes() {
        #expect(ServiceParsing.dockerBytes("328.6MiB / 3.814GiB") == UInt64(328.6 * 1024 * 1024))
        #expect(ServiceParsing.dockerBytes("1.5GiB") == UInt64(1.5 * 1024 * 1024 * 1024))
        #expect(ServiceParsing.dockerBytes("512kB") == 512_000)
        #expect(ServiceParsing.dockerBytes("0B") == 0)
        #expect(ServiceParsing.dockerBytes("--") == nil)
        #expect(ServiceParsing.containerMemory("shop-postgres\t328.6MiB / 3.814GiB\nother\t--")
            == ["shop-postgres": UInt64(328.6 * 1024 * 1024)])
    }

    @Test func stopsTheTopmostProcessOfTheSameProgram() {
        // npm (node) → sh → node --watch → node (listening); launchd 1, Terminal's zsh 90.
        let table: [Int32: (ppid: Int32, name: String)] = [
            90: (1, "zsh"), 100: (90, "node"), 101: (100, "sh"), 102: (101, "node"), 103: (102, "node"),
        ]
        #expect(ServiceParsing.stopTarget(of: 103, parents: table) == 102)
        #expect(ServiceParsing.stopTarget(of: 100, parents: table) == 100)
        #expect(ServiceParsing.stopTarget(of: 999, parents: table) == 999)
    }

    @Test func startsWhatIsNeededFirstAndStopsDependentsFirst() {
        let file = ServicesFile(services: ServicesFile.defaults.services + [
            ServiceDefinition(id: "db", name: "Database", container: "shop-postgres", needs: "colima"),
            ServiceDefinition(id: "api", name: "API", port: 3000, needs: "db"),
        ])
        #expect(file.startOrder(of: "api").map(\.id) == ["colima", "db", "api"])
        #expect(file.startOrder(of: "colima").map(\.id) == ["colima"])
        #expect(file.dependents(of: "colima").map(\.id) == ["api", "db"])
        #expect(file.dependents(of: "simulators").isEmpty)
    }

    @Test func derivesCommandsFromPortAndContainer() {
        let server = ServiceDefinition(id: "s", name: "S", port: 8787)
        #expect(server.checkCommand == "lsof -nP -tiTCP:8787 -sTCP:LISTEN >/dev/null")
        #expect(server.stopCommand == nil)
        let db = ServiceDefinition(id: "d", name: "D", container: "shop-postgres")
        #expect(db.checkCommand?.contains("docker inspect") == true)
        #expect(db.stopCommand == "docker stop 'shop-postgres'")
        let custom = ServiceDefinition(id: "d", name: "D", stop: "npm run db:down", container: "x")
        #expect(custom.stopCommand == "npm run db:down")
    }

    @Test func roundTripsTheDefaults() throws {
        let data = try ServicesFile.defaults.encoded()
        #expect(try ServicesFile.decode(data) == ServicesFile.defaults)
        let minimal = try ServicesFile.decode(Data(#"{"services":[{"id":"a","name":"A"}]}"#.utf8))
        #expect(minimal.detectServers == nil)
        #expect(minimal.effectiveServerCommands == ServicesFile.defaultServerCommands)
    }
}
