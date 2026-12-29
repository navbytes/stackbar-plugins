import StackbarKit
import Foundation

extension SystemMonitor {
    // MARK: Look

    /// Green while there is room, amber when it's getting full, red when it's not.
    /// `calm` replaces green for a resource that keeps its own colour.
    func tone(_ fraction: Double?, calm: Theme? = nil) -> Theme {
        guard let fraction else { return calm ?? theme }
        return fraction >= 0.9 ? .critical : fraction >= 0.75 ? .warning : calm ?? theme
    }

    /// Each resource keeps its own ring color until it needs a look.
    func rings(_ sample: Sample) -> [RingCluster.Ring] {
        var rings = [
            RingCluster.Ring("CPU", value: (sample.cpu ?? 0) / 100, theme: tone(sample.cpu.map { $0 / 100 })),
            RingCluster.Ring("Memory", value: sample.memoryFraction ?? 0, theme: tone(sample.memoryFraction, calm: .cyan)),
        ]
        if let disk { rings.append(RingCluster.Ring("Disk", value: disk.fraction, theme: tone(disk.fraction, calm: .violet))) }
        return rings
    }

    /// `34%`, or a dash while the number can't be read.
    static func percent(_ fraction: Double?) -> String {
        guard let fraction else { return "–" }
        return "\(Int((fraction * 100).rounded()))%"
    }

    /// What a glance should take away: the reading in trouble, or the two readings.
    func headline(_ sample: Sample) -> String {
        if let cpu = sample.cpu, cpu >= 75 { return "CPU busy: \(Self.percent(cpu / 100))" }
        if let pressure = sample.pressure, pressure != .normal { return "Memory pressure: \(pressure.name)" }
        if let disk, disk.fraction >= 0.9 { return "Disk nearly full: \(Self.diskSize(disk.total - disk.used)) free" }
        return "CPU \(Self.percent(sample.cpu.map { $0 / 100 })) · Memory \(Self.percent(sample.memoryFraction))"
    }

    var cpuTemperature: Double? { sensors.first { $0.id == "cpu" }?.value }

    static func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }

    /// `40 s` or `3 min`, for how old a reading is.
    static func span(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "\(Int(seconds.rounded())) s" : "\(Int(seconds / 60)) min"
    }

    /// Names the numbers on screen that are old, and how old, while a read has
    /// failed: "Disk and network numbers from 2 min ago".
    var staleNote: String? {
        guard let oldest = stale.values.min() else { return nil }
        let nouns = Self.staleNouns.filter { stale[$0.source] != nil }.enumerated().map { index, item -> String in
            index == 0 ? item.noun : item.noun.prefix(1).lowercased() + item.noun.dropFirst()
        }
        let subject = nouns.count > 1 ? nouns.dropLast().joined(separator: ", ") + " and " + nouns[nouns.count - 1] : nouns.joined()
        return "\(subject) numbers from \(Self.span(Date().timeIntervalSince(oldest))) ago"
    }

    /// What each source's numbers are called in the banner, in the banner's order.
    static let staleNouns: [(source: String, noun: String)] = [
        ("ps", "Processes and CPU"), ("vm_stat", "Memory"), ("sysctl", "Load and swap"),
        ("df", "Disk"), ("netstat", "Network"), ("sensors", "Temperature and fan"),
    ]

    /// How far back the CPU chart reaches, from the time of its oldest reading.
    var cpuHistoryLabel: String {
        guard let oldest = cpuHistory.first else { return "" }
        let seconds = Date().timeIntervalSince(oldest.at)
        return seconds >= Self.historySpan ? "last 5 min" : "since \(Self.span(seconds)) ago"
    }

    /// The memory figure behind the percentage: "21.4 of 32 GB", or nothing until both are known.
    func memoryDetail(_ sample: Sample) -> String {
        guard let used = sample.memoryUsed, let total = sample.memoryTotal else { return "" }
        return "\(Self.number(used)) of \(Self.memorySize(total))"
    }

    // MARK: Surfaces

    @ViewBuilder var menuBar: ViewContent {
        if let sample {
            switch menuBarShows {
            case "CPU": Label(Self.percent(sample.cpu.map { $0 / 100 }), symbol: "cpu").role(Self.role(sample.cpu.map { $0 / 100 }))
            case "Memory": Label(Self.percent(sample.memoryFraction), symbol: "memorychip").role(Self.role(sample.memoryFraction))
            case "Network": Label(network.map { "↓\(Self.speed($0.down))" } ?? "–", symbol: "network").role(.secondary)
            case "Temperature": Label(cpuTemperature.map(Self.degrees) ?? "–", symbol: "thermometer.medium").role(cpuTemperature.map { $0 >= 95 ? .critical : $0 >= 85 ? .warning : .secondary } ?? .secondary)
            default: Label("\(Self.percent(sample.cpu.map { $0 / 100 })) · \(Self.percent(sample.memoryFraction))", symbol: "gauge.with.dots.needle.33percent").role(Self.role([sample.cpu.map { $0 / 100 }, sample.memoryFraction].compactMap { $0 }.max()))
            }
        } else {
            Label("", symbol: "gauge.with.dots.needle.33percent").role(.secondary)
        }
    }

    @ViewBuilder var panel: ViewContent {
        if let problem, sample == nil {
            EmptyState("Can't read the system", symbol: "exclamationmark.triangle", message: problem, theme: .critical) {
                ActionButton("Try Again", symbol: "arrow.clockwise", theme: theme, prominent: true) { await self.measure(recording: false) }
            }
        } else if let sample {
            VStack(spacing: Space.m) {
                if let note = staleNote { Banner(note) }
                PanelHeader(headline(sample), subtitle: sample.load.count == 3 ? "Load " + sample.load.map { String(format: "%.2f", $0) }.joined(separator: "  ") : nil, symbol: "gauge.with.dots.needle.33percent", theme: theme)
                HeroCard(theme: theme, look: .glow) {
                    HStack(spacing: Space.l) {
                        RingCluster(rings(sample), size: 116, lineWidth: 11, gap: 3)
                        VStack(spacing: Space.s) {
                            legend("CPU", value: Self.percent(sample.cpu.map { $0 / 100 }), detail: "busy", theme: tone(sample.cpu.map { $0 / 100 }))
                            legend("Memory", value: Self.percent(sample.memoryFraction), detail: memoryDetail(sample), theme: tone(sample.memoryFraction, calm: .cyan))
                            if let disk { legend("Disk", value: Self.percent(disk.fraction), detail: "\(Self.diskSize(disk.total - disk.used)) free", theme: tone(disk.fraction, calm: .violet)) }
                        }
                        .frame(fillWidth: true)
                    }
                }
                Card("Memory", detail: "Pressure and swap") {
                    HStack(spacing: Space.s) {
                        StatTile("Pressure", value: sample.pressure?.name ?? "–", symbol: "gauge.with.dots.needle.33percent", theme: sample.pressure?.theme ?? theme)
                        StatTile("Swap", value: sample.swapUsed.map { Self.memorySize($0) } ?? "–", caption: "in use", symbol: "arrow.left.arrow.right", theme: .cyan)
                    }
                }
                if cpuHistory.count >= 3 {
                    Card("CPU", detail: cpuHistoryLabel) {
                        Sparkline(cpuHistory.map(\.value), theme: tone(sample.cpu.map { $0 / 100 }), height: 48, label: "CPU over time")
                        HStack {
                            Text("Peak \(Self.percent((cpuHistory.map(\.value).max() ?? 0) / 100))").role(.secondary).typography(.captionNumber)
                            Spacer()
                            Text("Average \(Self.percent(cpuHistory.map(\.value).reduce(0, +) / Double(cpuHistory.count) / 100))").role(.secondary).typography(.captionNumber)
                        }
                    }
                }
                if let network {
                    Card("Network", detail: "Wi-Fi and Ethernet") {
                        HStack(spacing: Space.l) {
                            VStack(spacing: Space.xs) {
                                Label("Down", symbol: "arrow.down.circle.fill").role(.secondary).typography(.caption)
                                Text(Self.speed(network.down)).typography(.stat).numericTransition()
                                if network.downHistory.count >= 3 { Sparkline(network.downHistory, theme: .teal, height: 28, label: "Download over time") }
                            }
                            .frame(fillWidth: true)
                            VStack(spacing: Space.xs) {
                                Label("Up", symbol: "arrow.up.circle.fill").role(.secondary).typography(.caption)
                                Text(Self.speed(network.up)).typography(.stat).numericTransition()
                                if network.upHistory.count >= 3 { Sparkline(network.upHistory, theme: .violet, height: 28, label: "Upload over time") }
                            }
                            .frame(fillWidth: true)
                        }
                    }
                }
                if !sensors.isEmpty {
                    Card("Sensors", detail: sensors.contains { $0.kind == .fan } ? "temperatures and fans" : "temperatures") {
                        HStack(spacing: Space.l) {
                            ForEach(sensors.filter { $0.kind == .temperature }) { reading in
                                VStack(spacing: Space.xs) {
                                    Label(reading.name, symbol: "thermometer.medium").role(.secondary).typography(.caption)
                                    Text(Self.degrees(reading.value)).role(reading.value >= 95 ? .critical : reading.value >= 85 ? .warning : .primary).typography(.stat).numericTransition()
                                }
                                .frame(fillWidth: true)
                            }
                        }
                        ForEach(sensors.filter { $0.kind == .fan }) { fan in
                            Row(fan.name, subtitle: fan.maximum.map { "of \(Int($0)) rpm" }, symbol: "fan", key: fan.id)
                                .badge(fan.value < 1 ? "Off" : "\(Int(fan.value)) rpm", role: .secondary)
                        }
                    }
                }
                VStack(spacing: Space.xs) {
                    HStack(spacing: Space.s) {
                        CardTitle("Top processes")
                        Picker("Sort by", options: ["CPU", "Memory"], selection: sortBy, style: .segmented) { choice in
                            self.sortBy = choice
                            self.resort()
                        }
                        .frame(width: 150)
                    }
                    ForEach(sample.processes.prefix(8)) { process in
                        processRow(process)
                    }
                }
            }
        } else {
            VStack(spacing: Space.m) {
                PanelHeader("Measuring…", subtitle: "The first reading takes a couple of seconds", symbol: "gauge.with.dots.needle.33percent", theme: theme)
                HeroCard(theme: theme, look: .glow, alignment: .center) {
                    RingCluster([.init("CPU", value: 0, theme: theme), .init("Memory", value: 0, theme: .cyan), .init("Disk", value: 0, theme: .violet)], size: 116, lineWidth: 11) {
                        Image(systemName: "gauge.with.dots.needle.33percent").font(size: 20, weight: .semibold).foreground(theme.textPaint).symbolEffect(.pulse)
                    }
                }
            }
        }
    }

    /// One ring's key: its color, the reading large, what it means small.
    @ViewBuilder func legend(_ name: String, value: String, detail: String, theme: Theme) -> ViewContent {
        HStack(spacing: Space.s) {
            Capsule().fill(theme.sweep).frame(width: 4, height: 30)
            VStack(spacing: 0) {
                Text(name).role(.secondary).typography(.caption)
                HStack(alignment: .end, spacing: Space.xs) {
                    Text(value).typography(.stat).numericTransition()
                    if !detail.isEmpty { Text(detail).role(.secondary).typography(.caption) }
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityLabel(detail.isEmpty ? "\(name) \(value)" : "\(name) \(value), \(detail)")
    }

    @ViewBuilder var widget: ViewContent {
        if let sample {
            HStack(spacing: Space.m) {
                RingCluster(rings(sample), size: 96, lineWidth: 9, gap: 2)
                VStack(spacing: Space.xs) {
                    legend("CPU", value: Self.percent(sample.cpu.map { $0 / 100 }), detail: "", theme: tone(sample.cpu.map { $0 / 100 }))
                    if cpuHistory.count >= 3 { Sparkline(cpuHistory.map(\.value), theme: tone(sample.cpu.map { $0 / 100 }), height: 22) }
                    HStack(spacing: Space.m) {
                        Text("Mem \(Self.percent(sample.memoryFraction))").typography(.captionNumber)
                        if let disk { Text("Disk \(Self.percent(disk.fraction))").typography(.captionNumber) }
                        if let network { Text("↓\(Self.speed(network.down))").typography(.captionNumber) }
                    }
                }
                .frame(fillWidth: true)
            }
            .frame(fillWidth: true, fillHeight: true)
        } else {
            Text("Measuring…").style(.caption)
        }
    }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small:
            if let sample {
                VStack(alignment: .center, spacing: Space.s) {
                    RingCluster(rings(sample), size: 80, lineWidth: 8, gap: 2)
                    HStack(spacing: Space.s) {
                        VStack(spacing: 0) {
                            Text("CPU").role(.secondary).typography(.caption)
                            Text(Self.percent(sample.cpu.map { $0 / 100 })).typography(.captionNumber)
                        }
                        VStack(spacing: 0) {
                            Text("Mem").role(.secondary).typography(.caption)
                            Text(Self.percent(sample.memoryFraction)).typography(.captionNumber)
                        }
                        if let disk {
                            VStack(spacing: 0) {
                                Text("Disk").role(.secondary).typography(.caption)
                                Text(Self.percent(disk.fraction)).typography(.captionNumber)
                            }
                        }
                    }
                }
                .frame(fillWidth: true, fillHeight: true)
            } else {
                Text("Measuring…").style(.caption)
            }
        case .medium:
            widget
        case .large:
            if let sample {
                VStack(spacing: Space.s) {
                    HStack(spacing: Space.m) {
                        RingCluster(rings(sample), size: 96, lineWidth: 9, gap: 2)
                        VStack(spacing: Space.xs) {
                            legend("CPU", value: Self.percent(sample.cpu.map { $0 / 100 }), detail: "", theme: tone(sample.cpu.map { $0 / 100 }))
                            legend("Memory", value: Self.percent(sample.memoryFraction), detail: memoryDetail(sample), theme: tone(sample.memoryFraction, calm: .cyan))
                            if let disk { legend("Disk", value: Self.percent(disk.fraction), detail: "\(Self.diskSize(disk.total - disk.used)) free", theme: tone(disk.fraction, calm: .violet)) }
                        }
                        .frame(fillWidth: true)
                    }
                    if cpuHistory.count >= 3 {
                        Sparkline(cpuHistory.map(\.value), theme: tone(sample.cpu.map { $0 / 100 }), height: 28, label: "CPU over time")
                    }
                    HStack(spacing: Space.m) {
                        if let pressure = sample.pressure { Text("Pressure \(pressure.name)").role(.secondary).typography(.caption) }
                        if let network { Text("↓\(Self.speed(network.down))  ↑\(Self.speed(network.up))").role(.secondary).typography(.captionNumber) }
                        Spacer(minLength: 0)
                    }
                    VStack(spacing: Space.xs) {
                        ForEach(sample.processes.prefix(4)) { process in
                            Row(process.command, subtitle: sortBy == "Memory" ? String(format: "%.1f%% CPU", process.cpu) : Self.memory(process.rss), symbol: "gearshape", key: "widget-proc-\(process.pid)")
                                .badge(sortBy == "Memory" ? Self.memory(process.rss) : String(format: "%.1f%%", process.cpu), role: process.cpu > 80 ? .warning : .secondary)
                        }
                    }
                }
                .frame(fillWidth: true, fillHeight: true)
            } else {
                Text("Measuring…").style(.caption)
            }
        }
    }

    /// A row in the panel: its state, Copy PID and, where it may be quit, Quit Process.
    func processRow(_ process: ProcessRow) -> Row {
        // The badge shows the sort; the subtitle shows the other number.
        let other = sortBy == "Memory" ? String(format: "%.1f%% CPU", process.cpu) : Self.memory(process.rss)
        let row = Row(process.command, subtitle: "pid \(process.pid) · \(other)", symbol: "gearshape", key: "\(process.pid)")
            .badge(sortBy == "Memory" ? Self.memory(process.rss) : String(format: "%.1f%%", process.cpu), role: process.cpu > 80 ? .warning : .secondary)
            .action("Copy PID") { Stackbar.copy("\(process.pid)") }
        return quitAction(row, process)
    }

    /// A row in Top Processes, with every process listed.
    func listRow(_ process: ProcessRow) -> Row {
        let row = Row(process.command, subtitle: "pid \(process.pid) · \(String(format: "%.1f%%", process.cpu)) CPU · \(Self.memory(process.rss))", symbol: "gearshape", key: "\(process.pid)")
            .action("Copy PID") { Stackbar.copy("\(process.pid)") }
        return quitAction(row, process, shortcut: "cmd+.")
    }

    // MARK: Quitting

    /// Processes that would log you out or freeze the screen. This plugin's
    /// own process is kept out of the quit actions too.
    static let keepRunning: Set<String> = ["loginwindow", "WindowServer", "Dock", "launchd", "kernel_task", "Stackbar"]

    static func keepsRunning(_ process: ProcessRow) -> Bool {
        keepRunning.contains(process.command) || process.pid == Int(ProcessInfo.processInfo.processIdentifier)
    }

    /// Quit Process on the row, unless the process is one that is kept
    /// running. Stackbar asks for a second press before it runs.
    func quitAction(_ row: Row, _ process: ProcessRow, shortcut: String? = nil) -> Row {
        guard !Self.keepsRunning(process) else { return row }
        return row.action("Quit Process", shortcut: shortcut, role: .critical, confirm: "quit \(process.command) (pid \(process.pid))") { await self.quit(process) }
    }

    func quit(_ process: ProcessRow) async {
        await end([process], force: false)
    }

    /// Ends the processes the shared way. Each pid must still have the name
    /// it was listed under, since pids get reused. The signal goes out, then
    /// the pids are checked for up to two seconds. The list loses the ones
    /// that ended, and the HUD says how many did.
    func end(_ processes: [ProcessRow], force: Bool) async {
        let targets = processes.filter { !Self.keepsRunning($0) }
        guard let first = targets.first else { return }
        guard let names = await Self.commandNames(targets.map(\.pid)) else {
            Stackbar.hud("Couldn't check \(first.command); nothing was quit", isError: true)
            return
        }
        let ours = targets.filter { names[$0.pid] == $0.command }
        guard !ours.isEmpty else {
            forget(Set(targets.map(\.pid)))
            Stackbar.hud("\(first.command) has already ended")
            return
        }
        let pids = ours.map(\.pid)
        let sent = try? await Stackbar.run("kill", [force ? "-KILL" : "-TERM"] + pids.map(String.init), timeout: .seconds(10))
        var alive = Set(pids)
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(250))
            // A check that failed says nothing, so the pids still count as alive.
            guard let listed = await Self.commandNames(Array(alive)) else { continue }
            alive = alive.filter { listed[$0] != nil }
            if alive.isEmpty { break }
        }
        forget(Set(targets.map(\.pid)).subtracting(alive))
        let ended = ours.count - alive.count
        if alive.isEmpty {
            Stackbar.hud(ended == targets.count ? "Ended \(ended) of \(targets.count)" : "Ended \(ended) · \(targets.count - ended) had already ended")
        } else {
            let refused = sent?.errorText.contains("not permitted") == true
            Stackbar.hud("Ended \(ended) of \(targets.count) · \(first.command) is still running" + (refused ? ": it belongs to another user" : ""), isError: true)
        }
    }

    /// The name each of these pids runs as now, in the same columns the list
    /// uses, so the names compare. Pids that are gone are left out. Nil when
    /// the check itself failed (`ps` threw, timed out or wrote an error), which
    /// is not the same as "gone".
    static func commandNames(_ pids: [Int]) async -> [Int: String]? {
        guard !pids.isEmpty else { return [:] }
        guard let result = try? await Stackbar.run("ps", ["-o", "pid=,comm=", "-p", pids.map(String.init).joined(separator: ",")], timeout: .seconds(10)), !result.timedOut else { return nil }
        // `ps -p` exits 1 with no output when none of the pids is running.
        if result.status != 0 && !result.errorText.isEmpty { return nil }
        var names: [Int: String] = [:]
        for line in result.text.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard fields.count == 2, let pid = Int(fields[0]) else { continue }
            names[pid] = lastComponent(String(fields[1]))
        }
        return names
    }

    /// Takes processes that have ended out of the list on screen, in place.
    func forget(_ pids: Set<Int>) {
        sample?.processes.removeAll { pids.contains($0.pid) }
    }

    /// Re-sorts the list already read, so changing the sort costs no reading.
    func resort() {
        guard let processes = sample?.processes else { return }
        sample?.processes = Self.sorted(processes, by: sortBy)
    }

    // MARK: Commands

    @CommandBuilder var commands: [Command] {
        Command("top", title: "Top Processes", subtitle: "What is using your CPU and memory", symbol: "gauge.with.dots.needle.67percent", keywords: ["cpu", "memory", "process", "activity", "kill", "quit", "slow"])
            .argument("by", placeholder: "Sort by", required: false, default: "CPU", options: ["CPU", "Memory"])
            .view(search: { invocation in
                if let by = invocation["by"], by != self.sortBy {
                    self.sortBy = by
                    self.resort()
                }
                // The list filters itself as you type; only an old reading is
                // worth another read, and only the first one keeps the view
                // waiting: after it the view shows the last reading and
                // redraws when the new one lands (stale-while-revalidate).
                if self.sample == nil {
                    await self.measure(recording: false, forceProcesses: true)
                } else if !self.remeasuring, Date().timeIntervalSince(self.lastAttempt ?? .distantPast) > 5 {
                    self.remeasuring = true
                    Task {
                        await Stackbar.updating { await self.measure(recording: false, forceProcesses: true) }
                        self.remeasuring = false
                        Stackbar.redraw()
                    }
                }
            }) { _ in
                if let sample = self.sample {
                    if let note = self.staleNote { Banner(note) }
                    List(sample.processes, searchable: true) { process in
                        self.listRow(process)
                    }
                } else {
                    ContentUnavailableView(self.problem == nil ? "Measuring…" : "Can't read the system", symbol: "gauge.with.dots.needle.33percent", message: self.problem)
                }
            }
    }

    @ToolBuilder var tools: [AgentTool] {
        AgentTool("usage", description: "CPU, memory and disk use now, and the busiest processes") { _ in
            guard let sample = self.sample else { return self.problem ?? "not measured yet" }
            var lines = [
                "cpu: \(sample.cpu.map { "\(Int($0.rounded()))%" } ?? "unknown")",
                "memory: \(sample.memoryUsed.map { Self.memorySize($0) } ?? "unknown") of \(sample.memoryTotal.map { Self.memorySize($0) } ?? "unknown")",
                "memory pressure: \(sample.pressure?.name ?? "unknown")",
            ]
            if let swap = sample.swapUsed { lines.append("swap used: \(Self.memorySize(swap))") }
            if let disk = self.disk { lines.append("disk: \(Self.diskSize(disk.used)) of \(Self.diskSize(disk.total))") }
            if let network = self.network { lines.append("network: \(Self.speed(network.down)) down, \(Self.speed(network.up)) up") }
            lines += self.sensors.map { "\($0.name.lowercased()): \($0.kind == .fan ? "\(Int($0.value)) rpm" : Self.degrees($0.value))" }
            lines += sample.processes.prefix(8).map { "\($0.pid) \($0.command) \($0.cpu)% cpu \(Self.memory($0.rss))" }
            return lines.joined(separator: "\n")
        }
    }

    @ViewBuilder var settings: ViewContent {
        Section("Menu bar") {
            Picker("Show", options: ["CPU and memory", "CPU", "Memory", "Network", "Temperature"], selection: menuBarShows) { self.menuBarShows = $0 }
        }
        Section("Alerts") {
            Toggle("Notify when CPU or memory stays high", isOn: alertsOn) { self.alertsOn = $0 }
            Picker("CPU above", options: ["70%", "85%", "95%"], selection: "\(Int(cpuThreshold))%", style: .segmented) { choice in
                self.cpuThreshold = Double(choice.dropLast()) ?? 85
            }
            Text("After a minute above the line, once, naming the busiest process. Memory alerts when pressure is Warning or Critical for a minute, and the disk at 95%.").style(.caption)
        }
    }
}
