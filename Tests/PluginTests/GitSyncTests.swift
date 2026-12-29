import Foundation
import XCTest
import StackbarHostCore
import StackbarProtocol

final class GitSyncTests: XCTestCase {
    private func git(_ args: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git"] + args
        process.currentDirectoryURL = directory
        process.environment = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "HOME": NSHomeDirectory(),
            "GIT_AUTHOR_NAME": "Test",
            "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test",
            "GIT_COMMITTER_EMAIL": "test@example.com",
        ]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(args.joined(separator: " ")) failed")
    }

    func testFindsLocalRepositoryAndReportsStatus() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("gitsync-\(UUID().uuidString)", isDirectory: true)
        let repos = root.appendingPathComponent("repos", isDirectory: true)
        let remote = root.appendingPathComponent("remote.git", isDirectory: true)
        let repo = repos.appendingPathComponent("demo", isDirectory: true)
        let other = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: repos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        try git(["init", "--bare", "-b", "main"], in: remote)
        try git(["clone", remote.path, repo.path], in: root)
        try "hello\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try git(["add", "README.md"], in: repo)
        try git(["commit", "-m", "init"], in: repo)
        try git(["push", "-u", "origin", "main"], in: repo)

        // Push one more commit from a second clone so `demo` is 1 commit behind after fetch,
        // and leave a local edit so uncommitted changes are reported too.
        try git(["clone", remote.path, other.path], in: root)
        try "second\n".write(to: other.appendingPathComponent("two.txt"), atomically: true, encoding: .utf8)
        try git(["add", "two.txt"], in: other)
        try git(["commit", "-m", "second"], in: other)
        try git(["push", "origin", "HEAD:main"], in: other)
        try git(["fetch", "origin"], in: repo)
        try "edited\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let system = SimulatedSystem()
        system.simulate(chosenFolder: repos.path)
        let host = Host(self, system: system)
        let supervisor = try await host.start("GitSync")
        defer { Task { await supervisor.stop() } }

        let initialPanel = await supervisor.views[.panel]
        let panel = try XCTUnwrap(initialPanel)
        let chooseAction = try XCTUnwrap(panel.tree.compactMap { node -> ActionID? in
            switch node {
            case .button(let title, _, _, let action, _, _) where title.contains("Choose"):
                return action
            case .tappable(_, let action, _, _) where TreeTextRenderer.render(node).contains("Choose"):
                return action
            default:
                return nil
            }
        }.first, "expected Choose a Folder button in:\n\(TreeTextRenderer.render(panel))")

        await supervisor.press(chooseAction)

        let listed = await waitUntil(10) {
            guard let view = await supervisor.views[.panel] else { return false }
            let rendered = TreeTextRenderer.render(view)
            return rendered.contains("demo") && rendered.contains("1 Behind") && rendered.contains("1 Changes")
        }
        let finalPanel = await supervisor.views[.panel]
        let tool = await supervisor.callTool("repo_status")
        XCTAssertTrue(listed, "panel:\n\(finalPanel.map { TreeTextRenderer.render($0) } ?? "no panel")\ntool:\n\(tool.text)")
        XCTAssertFalse(tool.isError, tool.text)
        XCTAssertTrue(tool.text.contains("demo"), tool.text)
    }
}
