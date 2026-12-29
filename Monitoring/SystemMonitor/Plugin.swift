import StackbarKit
import Foundation

/// CPU, memory, disk and network in the menu bar, with the processes using
/// the most, and a notification when one stays high.
///
/// Every 10 seconds it runs `ps` once for every process's CPU and memory,
/// `sysctl` for the load, memory pressure and swap, `vm_stat` for memory the
/// way Activity Monitor counts it (app memory, wired and compressed, not the
/// file cache), `netstat` for the bytes through Wi-Fi and Ethernet, and `df`
/// for the disk, through Stackbar. Each returns at once, so nothing waits a
/// second to sample. Nothing runs in a shell.
@main
final class SystemMonitor: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.plugins.system-monitor",
        name: "System Monitor",
        version: "1.12.1",
        summary: "CPU, memory, disk and network speed in the menu bar, the processes using the most, and alerts when one stays high.",
        surfaces: [.menuBar, .panel, .widget, .settings],
        triggers: [.launch, .every(.seconds(10)), .wake],
        capabilities: [.run(commands: ["ps", "sysctl", "vm_stat", "netstat", "df", "kill"]), .sensors],
        minimumStackbar: "0.90.0",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Monitoring/SystemMonitor",
        accent: .green,
        symbol: "gauge.with.dots.needle.67percent"
    )

    // MARK: Previews

    static let previews: [PreviewScene<SystemMonitor>] = [
        PreviewScene("hero", "CPU, memory and disk at a glance") { plugin in
            plugin.sample = samples
            plugin.disk = sampleDisk
            plugin.cpuHistory = readings([18, 22, 31, 27, 24, 41, 38, 33, 29, 35, 52, 47, 39, 34, 30, 28, 36, 44, 40, 34])
            plugin.network = sampleNetwork
        },
        PreviewScene("memory", "Find what is eating your memory") { plugin in
            plugin.sortBy = "Memory"
            plugin.sample = samples
            plugin.sample?.processes = SystemMonitor.sorted(samples.processes, by: "Memory")
            plugin.disk = sampleDisk
        },
        PreviewScene("sensors", "Temperatures and fans, as the Mac reports them") { plugin in
            plugin.sample = samples
            plugin.disk = sampleDisk
            plugin.sensors = sampleSensors
        },
        PreviewScene("widget", "Your Mac's load on the desktop", surface: .widget) { plugin in
            plugin.sample = samples
            plugin.disk = sampleDisk
            plugin.cpuHistory = readings([18, 22, 31, 27, 24, 41, 38, 33, 29, 35, 52, 47, 39, 34, 30, 28, 36, 44, 40, 34])
            plugin.network = sampleNetwork
        },
    ]

    static let gib = 1_073_741_824.0
    static let mib = 1_048_576.0

    /// A busy afternoon on a 32 GB Mac.
    static let samples = Sample(cpu: 34, memoryUsed: 21.4 * gib, memoryTotal: 32 * gib, pressure: .normal, swapUsed: 3.2 * gib, load: [3.12, 2.87, 2.40], processes: [
        ProcessRow(pid: 812, command: "Xcode", cpu: 48.2, rss: 4.1 * gib),
        ProcessRow(pid: 1204, command: "Safari", cpu: 21.7, rss: 2.6 * gib),
        ProcessRow(pid: 977, command: "Slack", cpu: 9.4, rss: 1.2 * gib),
        ProcessRow(pid: 401, command: "WindowServer", cpu: 7.9, rss: 820 * mib),
        ProcessRow(pid: 1530, command: "Docker", cpu: 6.1, rss: 3.3 * gib),
        ProcessRow(pid: 2210, command: "Music", cpu: 2.3, rss: 410 * mib),
        ProcessRow(pid: 1388, command: "Figma", cpu: 1.8, rss: 1.9 * gib),
        ProcessRow(pid: 166, command: "Stackbar", cpu: 0.6, rss: 96 * mib),
    ])

    static let sampleDisk = Disk(used: 612e9, total: 994e9)

    static let sampleSensors = [
        SensorReading(id: "cpu", name: "CPU", kind: .temperature, value: 53),
        SensorReading(id: "gpu", name: "GPU", kind: .temperature, value: 44),
        SensorReading(id: "ssd", name: "SSD", kind: .temperature, value: 39),
        SensorReading(id: "battery", name: "Battery", kind: .temperature, value: 31),
        SensorReading(id: "fan-0", name: "Left fan", kind: .fan, value: 1850, maximum: 4900),
    ]

    static let sampleNetwork = Network(down: 2_400_000, up: 310_000,
                                       downHistory: [0.4, 0.9, 1.2, 3.1, 2.2, 0.8, 0.6, 1.9, 2.8, 2.4].map { $0 * 1e6 },
                                       upHistory: [0.1, 0.2, 0.2, 0.4, 0.3, 0.2, 0.1, 0.3, 0.4, 0.31].map { $0 * 1e6 })

    /// Readings ten seconds apart, the last one now, for the previews.
    static func readings(_ values: [Double]) -> [Reading] {
        let now = Date()
        return values.enumerated().map { Reading(at: now.addingTimeInterval(-10 * Double(values.count - 1 - $0.offset)), value: $0.element) }
    }

    // MARK: State

    struct Sample: Equatable {
        /// Share of the whole machine, nil until the core count is known.
        var cpu: Double?
        var memoryUsed: Double?
        var memoryTotal: Double?
        /// Memory pressure as macOS reports it, nil when that read failed.
        var pressure: Pressure?
        var swapUsed: Double?
        var load: [Double] = []
        /// Every process, in the order the user sorts by. The panel shows
        /// the first eight.
        var processes: [ProcessRow] = []

        var memoryFraction: Double? {
            guard let used = memoryUsed, let total = memoryTotal, total > 0 else { return nil }
            return used / total
        }
    }

    /// macOS's memory pressure, from `kern.memorystatus_vm_pressure_level`.
    enum Pressure: Int, Equatable {
        case normal = 1
        case warning = 2
        case critical = 4

        var name: String {
            switch self {
            case .normal: return "Normal"
            case .warning: return "Warning"
            case .critical: return "Critical"
            }
        }

        var theme: Theme {
            switch self {
            case .normal: return .success
            case .warning: return .warning
            case .critical: return .critical
            }
        }
    }

    struct ProcessRow: Equatable, Identifiable {
        var pid: Int
        var command: String
        /// Share of one core, as `ps` reports it.
        var cpu: Double
        /// Resident memory in bytes.
        var rss: Double
        var id: Int { pid }
    }

    /// Bytes a second through Wi-Fi and Ethernet, and the last few minutes of them.
    /// A nil speed is one that couldn't be read this time, shown as a dash.
    struct Network: Equatable {
        var down: Double?
        var up: Double?
        var downHistory: [Double] = []
        var upHistory: [Double] = []
    }

    /// The counters netstat reported last, to turn totals into speeds.
    struct Counters: Equatable {
        var received: Double
        var sent: Double
        var at: Date
    }

    struct Disk: Equatable {
        var used: Double
        var total: Double
        var fraction: Double { total > 0 ? used / total : 0 }
    }

    /// One reading and when it was taken. The charts and alerts count real
    /// time with these, not the number of readings.
    struct Reading: Equatable {
        var at: Date
        var value: Double
    }

    var sample: Sample?
    var disk: Disk?
    var network: Network?
    /// Temperatures and fans, as the Mac reports them (none on a Mac that
    /// exposes none).
    var sensors: [SensorReading] = []
    var counters: Counters?
    /// CPU share of the whole machine at each timer, launch or wake reading.
    var cpuHistory: [Reading] = []
    /// Memory pressure level at each of those readings.
    var pressureHistory: [Reading] = []
    /// Why `ps` couldn't be read, while there is no list to show.
    var problem: String?
    /// The Mac's core count and memory size, read until they are known.
    var cores: Double?
    var memoryTotal: Double?
    /// When each alert last fired, so a long busy spell notifies once.
    var alerted: [String: Date] = [:]
    /// When each source last gave a reading, so a failed read can say how
    /// old the numbers on screen are.
    var lastGood: [String: Date] = [:]
    /// The sources whose last read failed, with when each last gave a good reading.
    var stale: [String: Date] = [:]
    /// When the last read started: a palette view reads again only when this
    /// is more than five seconds old.
    var lastAttempt: Date?
    /// Guards against overlapping `measure` calls between the 10-second timer
    /// and a palette view's background refresh.
    var measuring = false
    /// Previous Mach CPU tick counters for delta CPU% on macOS without spawning `ps`.
    var cpuTicks: (active: UInt64, total: UInt64)?
    /// Background `ps` cadence & exponential backoff after timeouts or slow runs.
    var psBackoffUntil: Date?
    var psFailures = 0

    @Stored("menuBarShows") var menuBarShows = "CPU and memory"
    @Stored("sortBy") var sortBy = "CPU"
    @Stored("alerts") var alertsOn = true
    @Stored("cpuThreshold") var cpuThreshold = 85.0
    let theme = Theme.green
    /// A reading started behind the Top Processes view is running.
    var remeasuring = false

    // MARK: Reading

    /// The timer, launch and wake. These are the only readings the charts
    /// and alerts count.
    func refresh() async throws {
        await measure(recording: true)
    }

    /// Reads every source once. A read that fails keeps what was there and
    /// says how old it is, rather than showing zeros. Only `refresh()` records
    /// (`recording`), so looking at Top Processes can't move the charts.
    func measure(recording: Bool, forceProcesses: Bool = false) async {
        guard !measuring else { return }
        measuring = true
        defer { measuring = false }
        let now = Date()
        lastAttempt = now
        var failed: [String] = []

        if cores == nil || memoryTotal == nil {
            if let facts = try? await Stackbar.run("sysctl", ["-n", "hw.logicalcpu", "hw.memsize"], timeout: .seconds(10)), facts.succeeded {
                let numbers = facts.text.split(separator: "\n").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if numbers.count == 2 { cores = numbers[0]; memoryTotal = numbers[1] }
            }
        }

        // Read total CPU% from Mach host_statistics on macOS (~0.01 ms, no subprocess).
        let machCPU = readMachCPU()

        // Run `ps` on launch, wake, manual refresh, Top Processes, or every 30s
        // in the background (backing off up to 120s when `ps` times out or stalls).
        let isUrgent = forceProcesses || sample == nil || Stackbar.refreshReason != .interval
        let psDue = lastGood["ps"].map { now.timeIntervalSince($0) >= 30 } ?? true
        let backedOff = psBackoffUntil.map { now < $0 } ?? false
        var listed: [ProcessRow]?
        if isUrgent || (psDue && !backedOff) {
            #if os(macOS)
            let psArgs = ["-Ac", "-o", "pid=,%cpu=,rss=,comm="]
            #else
            let psArgs = ["-A", "-o", "pid=,%cpu=,rss=,comm="]
            #endif
            let psStart = Date()
            let ps = try? await Stackbar.run("ps", psArgs, timeout: .seconds(10))
            let psElapsed = Date().timeIntervalSince(psStart)
            listed = ps.flatMap { $0.succeeded ? Self.parsePS($0.text, sortBy: sortBy) : nil }
            if listed != nil {
                lastGood["ps"] = now
                problem = nil
                psFailures = 0
                psBackoffUntil = psElapsed >= 2 ? now.addingTimeInterval(60) : nil
            } else {
                psFailures += 1
                let wait = min(120.0, 30.0 * pow(2.0, Double(psFailures - 1)))
                psBackoffUntil = now.addingTimeInterval(wait)
                failed.append("ps")
                problem = ps?.succeeded == true ? "Couldn't read what ps reported. Stackbar will try again shortly." : "Couldn't run ps. Stackbar will try again shortly."
            }
        }

        // Memory as Activity Monitor counts it. Without it the last figure stays.
        var used = sample?.memoryUsed
        if let vm = try? await Stackbar.run("vm_stat", timeout: .seconds(10)), vm.succeeded, let counted = Self.parseVMStat(vm.text) {
            used = memoryTotal.map { min(counted, $0) } ?? counted
            lastGood["vm_stat"] = now
        } else {
            failed.append("vm_stat")
        }

        // Load, memory pressure and swap, in one sysctl call.
        var read: (load: [Double], pressure: Pressure?, swap: Double?)?
        if let result = try? await Stackbar.run("sysctl", ["-n", "vm.loadavg", "kern.memorystatus_vm_pressure_level", "vm.swapusage"], timeout: .seconds(10)), result.succeeded {
            read = Self.parseSysctl(result.text)
        }
        if read != nil { lastGood["sysctl"] = now } else { failed.append("sysctl") }
        let load = read?.load ?? sample?.load ?? []
        let pressure = read != nil ? read?.pressure : sample?.pressure
        let swap = read != nil ? read?.swap : sample?.swapUsed

        let networkRead = await readNetwork(recording: recording, now: now)
        if !networkRead { failed.append("netstat") }

        if let readings = try? await Stackbar.sensors() { sensors = readings; lastGood["sensors"] = now } else { failed.append("sensors") }
        let dfDue = disk == nil || Stackbar.refreshReason != .interval || (lastGood["df"].map { now.timeIntervalSince($0) >= 60 } ?? true)
        if dfDue {
            if let fresh = await Self.readDisk() { disk = fresh; lastGood["df"] = now } else { failed.append("df") }
        }

        var next = sample ?? Sample()
        next.memoryUsed = used
        next.memoryTotal = memoryTotal
        next.pressure = pressure
        next.swapUsed = swap
        next.load = load
        if let listed {
            next.processes = listed
        }
        let freshCPU: Double?
        if let machCPU {
            freshCPU = machCPU
        } else if let listed {
            freshCPU = cores.map { min(100, max(0, listed.reduce(0) { $0 + $1.cpu } / max(1, $0))) }
        } else {
            freshCPU = nil
        }
        if let freshCPU { next.cpu = freshCPU }
        if listed != nil || freshCPU != nil || sample != nil { sample = next }

        if recording {
            if let cpu = freshCPU { Self.append(cpu, at: now, to: &cpuHistory) }
            if read != nil, let pressure { Self.append(Double(pressure.rawValue), at: now, to: &pressureHistory) }
        }

        stale = [:]
        for source in failed { stale[source] = lastGood[source] }
        checkAlerts(now: now)
    }

    /// Reads total system CPU% on macOS from Mach `HOST_CPU_LOAD_INFO` tick deltas.
    func readMachCPU() -> Double? {
        #if os(macOS)
        var load = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let user = UInt64(load.cpu_ticks.0)
        let system = UInt64(load.cpu_ticks.1)
        let idle = UInt64(load.cpu_ticks.2)
        let nice = UInt64(load.cpu_ticks.3)
        let active = user + system + nice
        let total = active + idle
        defer { cpuTicks = (active, total) }
        guard let previous = cpuTicks, total > previous.total, active >= previous.active else { return nil }
        let dActive = Double(active - previous.active)
        let dTotal = Double(total - previous.total)
        return min(100, max(0, (dActive / dTotal) * 100))
        #else
        return nil
        #endif
    }

    /// The bytes through Wi-Fi and Ethernet since the last reading, as speeds.
    /// A dash, not the old speed, when netstat fails or the counters can't be
    /// compared: they went backwards (an interface went away) or the Mac slept.
    func readNetwork(recording: Bool, now: Date) async -> Bool {
        guard let result = try? await Stackbar.run("netstat", ["-ibn"], timeout: .seconds(10)), result.succeeded,
              let totals = Self.parseNetstat(result.text) else {
            network = Network()
            counters = nil
            return false
        }
        let current = Counters(received: totals.received, sent: totals.sent, at: now)
        var next = network ?? Network()
        next.down = nil
        next.up = nil
        if let last = counters {
            let seconds = now.timeIntervalSince(last.at)
            if seconds > 0.5, seconds < 120, current.received >= last.received, current.sent >= last.sent {
                next.down = (current.received - last.received) / seconds
                next.up = (current.sent - last.sent) / seconds
            }
        }
        if recording, let down = next.down, let up = next.up {
            next.downHistory = Array((next.downHistory + [down]).suffix(30))
            next.upHistory = Array((next.upHistory + [up]).suffix(30))
        }
        network = next
        counters = current
        lastGood["netstat"] = now
        return true
    }

    /// Adds a reading and drops the ones older than the chart shows.
    static func append(_ value: Double, at now: Date, to history: inout [Reading]) {
        history.append(Reading(at: now, value: value))
        history.removeAll { now.timeIntervalSince($0.at) > historySpan }
    }

    static func readDisk() async -> Disk? {
        for path in ["/System/Volumes/Data", "/"] {
            guard let result = try? await Stackbar.run("df", ["-k", path], timeout: .seconds(10)), result.succeeded else { continue }
            if let disk = parseDF(result.text) { return disk }
        }
        return nil
    }

    // MARK: Alerts

    /// A minute of real time: the window a sustained reading has to fill.
    static let sustainedFor: TimeInterval = 60
    /// Readings further apart than this (a sleep, a refresh that didn't
    /// happen) don't make one run.
    static let longestGap: TimeInterval = 30
    /// What the CPU chart shows.
    static let historySpan: TimeInterval = 300

    /// Whether every reading from the newest one at least a minute old up to
    /// now is at or above `line`, the newest reading is recent, and no two
    /// readings in that run are more than `longestGap` apart.
    static func sustained(_ readings: [Reading], atLeast line: Double, now: Date) -> Bool {
        guard let newest = readings.last, now.timeIntervalSince(newest.at) <= longestGap,
              let start = readings.lastIndex(where: { now.timeIntervalSince($0.at) >= sustainedFor }) else { return false }
        let run = readings[start...]
        guard run.allSatisfy({ $0.value >= line }) else { return false }
        return zip(run, run.dropFirst()).allSatisfy { $1.at.timeIntervalSince($0.at) <= longestGap }
    }

    static let showProcesses = NotificationAction("Show Processes", command: "top")

    /// Notifies once when CPU stays above the line for a minute, or memory
    /// pressure stays at warning or worse, naming what is behind it, and when
    /// the disk is nearly full. Quiet for 30 minutes after (six hours for the
    /// disk), then the next spell notifies again.
    func checkAlerts(now: Date) {
        guard alertsOn, let sample else { return }
        let busiest = sample.processes.max { $0.cpu < $1.cpu }
        let biggest = sample.processes.max { $0.rss < $1.rss }
        let busy = Self.sustained(cpuHistory, atLeast: cpuThreshold, now: now)
        alert("cpu", when: busy, title: "CPU busy for a minute: \(Self.percent((cpuHistory.last?.value ?? 0) / 100))",
              body: busiest.map { "\($0.command) is using \(String(format: "%.0f%%", $0.cpu)) of a core." }, actions: [Self.showProcesses])
        let pressed = Self.sustained(pressureHistory, atLeast: Double(Pressure.warning.rawValue), now: now)
        alert("memory", when: pressed, title: "Memory pressure high for a minute",
              body: biggest.map { "\($0.command) is using \(Self.memory($0.rss))." }, actions: [Self.showProcesses])
        if let disk {
            alert("disk", when: disk.fraction >= 0.95, title: "Disk nearly full", body: "\(Self.diskSize(disk.total - disk.used)) free of \(Self.diskSize(disk.total)).", cooldown: 6 * 3600)
        }
    }

    func alert(_ name: String, when condition: Bool, title: String, body: String?, actions: [NotificationAction] = [], cooldown: TimeInterval = 1800) {
        // The cooldown counts from the last alert whatever the readings do
        // in between, so a reading that flaps around its threshold can't
        // notify again before it is over.
        guard condition else { return }
        if let last = alerted[name], Date().timeIntervalSince(last) < cooldown { return }
        alerted[name] = Date()
        Stackbar.notify(title, body: body, actions: actions)
    }

}
