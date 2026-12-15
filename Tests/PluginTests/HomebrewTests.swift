import Foundation
import XCTest
import StackbarHostCore
import StackbarProtocol

final class HomebrewTests: XCTestCase {
    private func stubHost() throws -> (host: Host, log: URL) {
        let bin = FileManager.default.temporaryDirectory.appendingPathComponent("brew-stub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: bin) }
        let log = bin.appendingPathComponent("brew.log")
        let upgraded = bin.appendingPathComponent("upgraded")
        let script = bin.appendingPathComponent("brew")
        try """
        #!/bin/sh
        echo "$@" >> '\(log.path)'
        case "$1" in
          outdated)
            if [ -f '\(upgraded.path)' ]; then
              printf '{"formulae":[],"casks":[]}\\n'
            else
              printf '{"formulae":[{"name":"git","installed_versions":["2.47.0"],"current_version":"2.47.1","pinned":false}],"casks":[{"name":"firefox","installed_versions":["132.0"],"current_version":"133.0"}]}\\n'
            fi
            ;;
          services)
            printf '[{"name":"postgresql@16","status":"started","user":"naveen"}]\\n'
            ;;
          upgrade)
            touch '\(upgraded.path)'
            ;;
        esac
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let gate = CommandRunGate(root: bin.appendingPathComponent("runs", isDirectory: true), resolver: CommandResolver(directories: [bin.path]))
        return (Host(self, runs: gate), log)
    }

    func testListsOutdatedPackagesServicesAndUpgradesAll() async throws {
        let (host, log) = try stubHost()
        let session = try await host.session("Homebrew")
        defer { Task { await session.stop() } }

        let outdated = try await session.openView("outdated")
        let text = outdated.root.map { TreeTextRenderer.render($0) } ?? ""
        XCTAssertTrue(text.contains("git"), text)
        XCTAssertTrue(text.contains("firefox"), text)

        let services = try await session.openView("services")
        let servicesText = services.root.map { TreeTextRenderer.render($0) } ?? ""
        XCTAssertTrue(servicesText.contains("postgresql@16"), servicesText)

        let tool = try await session.callTool("outdated", arguments: [:])
        XCTAssertFalse(tool.isError, tool.text)
        XCTAssertTrue(tool.text.contains("git") && tool.text.contains("2.47.1"), tool.text)

        _ = try await session.runCommand("upgrade-all")
        let commands = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        XCTAssertTrue(commands.contains("upgrade --formula git"), commands)
        XCTAssertTrue(commands.contains("upgrade --cask firefox"), commands)
    }
}
