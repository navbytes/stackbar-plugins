import Foundation
import XCTest
import StackbarHostCore
import StackbarProtocol

final class TerminalTests: XCTestCase {
    private func terminalNodes(_ supervisor: PluginSupervisor) async -> [TerminalNode] {
        func collect(_ node: ViewNode) -> [TerminalNode] {
            if case .terminal(let node) = node { return [node] }
            return node.children.flatMap(collect)
        }
        return await supervisor.views[.window].map(collect) ?? []
    }

    private func terminalNode(_ supervisor: PluginSupervisor) async -> TerminalNode? {
        await terminalNodes(supervisor).first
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

        // Verify window shortcuts are wired.
        let shortcuts = await supervisor.views[.window]?.shortcuts.map(\.shortcut) ?? []
        XCTAssertTrue(shortcuts.contains("cmd+t"))
        XCTAssertTrue(shortcuts.contains("cmd+1"))
        XCTAssertTrue(shortcuts.contains("cmd+d"))
        XCTAssertTrue(shortcuts.contains("cmd+shift+d"))
        XCTAssertTrue(shortcuts.contains("cmd+="))
        XCTAssertTrue(shortcuts.contains("cmd+-"))
        XCTAssertTrue(shortcuts.contains("cmd+0"))
        XCTAssertFalse(shortcuts.contains("cmd+w"), "single unsplit tab leaves cmd+w to close window")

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

        // With 2 tabs open, cmd+w and cmd+2 are bound.
        let twoTabShortcuts = await supervisor.views[.window]?.shortcuts.map(\.shortcut) ?? []
        XCTAssertTrue(twoTabShortcuts.contains("cmd+w"))
        XCTAssertTrue(twoTabShortcuts.contains("cmd+2"))

        // Mark second tab exited and verify status updates.
        let onExit = try XCTUnwrap(second.onExit)
        await supervisor.event(onExit, value: .number(0))
        let exitShown = await waitUntil {
            await supervisor.views[.panel]?.rows.contains { $0.subtitle?.contains("exited 0") == true } == true
        }
        XCTAssertTrue(exitShown, "exit callback marks tab exited")

        await supervisor.stop()
    }

    func testSplitPanesFocusAndClosingSecondaryPane() async throws {
        let host = Host(self)
        let supervisor = try await host.start("Terminal")
        await supervisor.setVisible(.window, true)
        _ = await waitUntil { await self.terminalNode(supervisor) != nil }

        // Trigger horizontal split (cmd+d).
        let splitAction = await supervisor.views[.window]?.shortcuts.first { $0.shortcut == "cmd+d" }?.action
        await supervisor.event(try XCTUnwrap(splitAction))
        let splitReady = await waitUntil { await self.terminalNodes(supervisor).count == 2 }
        XCTAssertTrue(splitReady, "cmd+d splits tab into two live terminal panes")

        let panes = await terminalNodes(supervisor)
        XCTAssertEqual(panes.count, 2)
        XCTAssertNotEqual(panes[0].focus, true)
        XCTAssertEqual(panes[1].focus, true, "new split pane starts focused")

        // Clicking primary pane fires onFocus and shifts focus back.
        let primaryFocus = try XCTUnwrap(panes[0].onFocus)
        await supervisor.event(primaryFocus)
        let refocused = await waitUntil {
            let current = await self.terminalNodes(supervisor)
            return current.count == 2 && current[0].focus == true && current[1].focus != true
        }
        XCTAssertTrue(refocused, "onFocus updates active split pane")

        // Closing focused primary pane promotes surviving secondary pane (session ID preserved).
        let survivingID = panes[1].session
        let closeAction = await supervisor.views[.window]?.shortcuts.first { $0.shortcut == "cmd+w" }?.action
        // First press arms confirmation on running pane, second closes it (handled by host; supervisor sends directly).
        await supervisor.event(try XCTUnwrap(closeAction))
        let promoted = await waitUntil {
            let current = await self.terminalNodes(supervisor)
            return current.count == 1 && current[0].session == survivingID
        }
        XCTAssertTrue(promoted, "closing primary pane promotes secondary pane without restarting it")

        await supervisor.stop()
    }

    func testCodingAgentPresetsAndThemeSwitching() async throws {
        let host = Host(self)
        let supervisor = try await host.start("Terminal")
        await supervisor.setVisible(.window, true)
        await supervisor.setVisible(.panel, true)
        _ = await waitUntil { await self.terminalNode(supervisor) != nil }

        // Launch built-in Claude Code coding agent preset from panel.
        let claudeAction = await supervisor.views[.panel]?.rows.first { $0.title == "Claude Code" }?.actions.first?.id
        await supervisor.event(try XCTUnwrap(claudeAction))
        let launched = await waitUntil { await self.terminalNode(supervisor)?.command == ["claude"] }
        XCTAssertTrue(launched, "coding agent preset opens tab running claude")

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
