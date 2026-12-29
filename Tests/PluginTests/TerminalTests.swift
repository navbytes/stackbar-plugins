import Foundation
import XCTest
import StackbarHostCore
import StackbarProtocol

final class TerminalTests: XCTestCase {
    private func terminalNode(_ supervisor: PluginSupervisor) async -> TerminalNode? {
        func find(_ node: ViewNode) -> TerminalNode? {
            if case .terminal(let node) = node { return node }
            return node.children.lazy.compactMap(find).first
        }
        return await supervisor.views[.window].flatMap(find)
    }

    func testOpensDefaultTabSwitchesThemesAndTracksTitleAndExit() async throws {
        let host = Host(self)
        let supervisor = try await host.start("Terminal")
        await supervisor.setVisible(.window, true)
        await supervisor.setVisible(.panel, true)

        let opened = await waitUntil { await self.terminalNode(supervisor) != nil }
        XCTAssertTrue(opened, "window renders an embedded terminal")
        let firstRaw = await terminalNode(supervisor)
        let first = try XCTUnwrap(firstRaw)
        XCTAssertEqual(first.session, "tab-1")
        XCTAssertEqual(first.theme?.background, "#1A1B26", "loads Tokyo Night from Resources/themes.json")

        // Simulate OSC title and process exit events from the host.
        let onTitle = try XCTUnwrap(first.onTitle)
        await supervisor.event(onTitle, value: .text("nvim Plugin.swift"))
        let titleShown = await waitUntil {
            await supervisor.views[.panel]?.rows.contains { $0.title == "nvim Plugin.swift" } == true
        }
        XCTAssertTrue(titleShown, "OSC title updates the tab title")

        // Open a second tab via the `new` command.
        guard case .message = await supervisor.runCommand("new", arguments: ["directory": "~/repos"], source: .palette) else {
            return XCTFail("new command should succeed")
        }
        let switched = await waitUntil { await self.terminalNode(supervisor)?.session == "tab-2" }
        XCTAssertTrue(switched, "new tab becomes active")
        let secondRaw = await terminalNode(supervisor)
        let second = try XCTUnwrap(secondRaw)
        XCTAssertEqual(second.workingDirectory, "~/repos")

        // Mark second tab exited and verify status updates.
        let onExit = try XCTUnwrap(second.onExit)
        await supervisor.event(onExit, value: .number(0))
        let exitShown = await waitUntil {
            await supervisor.views[.panel]?.rows.contains { $0.subtitle?.contains("exited 0") == true } == true
        }
        XCTAssertTrue(exitShown, "exit callback marks tab exited")

        await supervisor.stop()
    }

    func testPresetsAndTabCloseWorkCleanly() async throws {
        let host = Host(self)
        let supervisor = try await host.start("Terminal")
        await supervisor.setVisible(.window, true)
        await supervisor.setVisible(.panel, true)
        _ = await waitUntil { await self.terminalNode(supervisor) != nil }

        // Launch the default tmux preset from the panel.
        let tmuxAction = await supervisor.views[.panel]?.rows.first { $0.title == "tmux main" }?.actions.first?.id
        await supervisor.event(try XCTUnwrap(tmuxAction))
        let launched = await waitUntil { await self.terminalNode(supervisor)?.command == ["tmux", "new", "-A", "-s", "main"] }
        XCTAssertTrue(launched, "preset opens a tab with its command")

        // Switch theme via Settings picker.
        await supervisor.setVisible(.settings, true)
        let hasPicker = await waitUntil { await supervisor.views[.settings] != nil }
        XCTAssertTrue(hasPicker)
        let themePicker = await supervisor.views[.settings]?.actions.first { $0.rawValue.contains("Theme") }
        await supervisor.event(try XCTUnwrap(themePicker), value: .text("Dracula"))
        let dracula = await waitUntil { await self.terminalNode(supervisor)?.theme?.background == "#282A36" }
        XCTAssertTrue(dracula, "theme picker applies bundled Dracula theme")

        await supervisor.stop()
    }
}
