import Foundation
import XCTest
import StackbarHostCore
import StackbarProtocol

final class DockerTests: XCTestCase {
    private func stubHost() throws -> (host: Host, log: URL) {
        let bin = FileManager.default.temporaryDirectory.appendingPathComponent("docker-stub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: bin) }
        let log = bin.appendingPathComponent("docker.log")
        let stopped = bin.appendingPathComponent("stopped")
        let script = bin.appendingPathComponent("docker")
        try """
        #!/bin/sh
        echo "$@" >> '\(log.path)'
        case "$1" in
          ps)
            if [ -f '\(stopped.path)' ]; then
              printf '{"ID":"c1","Names":"web","Image":"docker.io/library/nginx:latest","State":"exited","Status":"Exited (0) 1 second ago","Ports":"","Labels":"com.docker.compose.project=app"}\\n'
            else
              printf '{"ID":"c1","Names":"web","Image":"docker.io/library/nginx:latest","State":"running","Status":"Up 2 hours","Ports":"0.0.0.0:8080->80/tcp","Labels":"com.docker.compose.project=app"}\\n'
            fi
            printf '{"ID":"c2","Names":"worker","Image":"redis:7","State":"exited","Status":"Exited (1) 5 minutes ago","Ports":"","Labels":"com.docker.compose.project=app"}\\n'
            ;;
          stats)
            printf '{"ID":"c1","CPUPerc":"1.25%%","MemUsage":"24MiB / 8GiB"}\\n'
            ;;
          stop)
            touch '\(stopped.path)'
            echo "c1"
            ;;
          logs)
            echo "2026-12-15T00:00:00Z server started"
            ;;
        esac
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let gate = CommandRunGate(root: bin.appendingPathComponent("runs", isDirectory: true), resolver: CommandResolver(directories: [bin.path]))
        return (Host(self, runs: gate), log)
    }

    func testListsContainersStatsToolAndStopsAll() async throws {
        let (host, log) = try stubHost()
        let session = try await host.session("Docker")
        defer { Task { await session.stop() } }

        let opened = try await session.openView("containers")
        let rendered = opened.root.map { TreeTextRenderer.render($0) } ?? ""
        XCTAssertTrue(rendered.contains("web"), rendered)
        XCTAssertTrue(rendered.contains("worker"), rendered)

        let tool = try await session.callTool("containers", arguments: [:])
        XCTAssertFalse(tool.isError, tool.text)
        XCTAssertTrue(tool.text.contains("web") && tool.text.contains("running"), tool.text)

        let stopView = try await session.openView("stop-all")
        let confirmRow = try XCTUnwrap(stopView.root?.rows.first { $0.key == "confirm" })
        try await session.event(try XCTUnwrap(confirmRow.actions.first).id)
        let commands = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        XCTAssertTrue(commands.contains("stop c1"), commands)
    }
}
