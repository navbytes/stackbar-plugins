import StackbarKit
import Foundation

extension SystemMonitor {
    // MARK: Parsing

    /// Memory Used as Activity Monitor shows it: app memory (anonymous
    /// pages that can't be purged), wired and compressed.
    static func parseVMStat(_ output: String) -> Double? {
        var pageSize = 4096.0
        var pages: [String: Double] = [:]
        for line in output.split(separator: "\n") {
            if let range = line.range(of: "page size of ") {
                pageSize = Double(line[range.upperBound...].prefix { $0.isNumber }) ?? pageSize
                continue
            }
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            pages[parts[0].trimmingCharacters(in: .whitespaces)] = Double(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " .")))
        }
        guard let anonymous = pages["Anonymous pages"], let wired = pages["Pages wired down"] else { return nil }
        let app = max(0, anonymous - (pages["Pages purgeable"] ?? 0))
        return (app + wired + (pages["Pages occupied by compressor"] ?? 0)) * pageSize
    }

    /// `df -k`: the second line's blocks, used and available, in KiB.
    static func parseDF(_ output: String) -> Disk? {
        let lines = output.split(separator: "\n")
        guard lines.count >= 2 else { return nil }
        let fields = lines[1].split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 4, let used = Double(fields[2]), let available = Double(fields[3]) else { return nil }
        // used + available, not the block count, which includes space
        // reserved for other APFS volumes.
        return Disk(used: used * 1024, total: (used + available) * 1024)
    }

    /// `ps -A -o pid=,%cpu=,rss=,comm=`: every process, its share of one
    /// core (a short decaying average), resident KiB and executable path.
    /// Nothing is cut: the panel shows the first few and the palette all.
    static func parsePS(_ output: String, sortBy: String) -> [ProcessRow]? {
        var processes: [ProcessRow] = []
        for raw in output.split(separator: "\n") {
            let fields = raw.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4, let pid = Int(fields[0]), let cpu = Double(fields[1].replacingOccurrences(of: ",", with: ".")), let kib = Double(fields[2]) else { continue }
            processes.append(ProcessRow(pid: pid, command: lastComponent(String(fields[3])), cpu: cpu, rss: kib * 1024))
        }
        guard !processes.isEmpty else { return nil }
        return sorted(processes, by: sortBy)
    }

    /// Heaviest first, by CPU, or by memory in use (resident).
    static func sorted(_ processes: [ProcessRow], by sortBy: String) -> [ProcessRow] {
        processes.sorted { sortBy == "Memory" ? ($0.rss, $0.cpu) > ($1.rss, $1.cpu) : ($0.cpu, $0.rss) > ($1.cpu, $1.rss) }
    }

    /// A process's name: the last part of its path, so `.build/release/x` is `x`.
    static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// `sysctl -n vm.loadavg kern.memorystatus_vm_pressure_level vm.swapusage`:
    /// `{ 3.12 2.87 2.40 }`, the level (1, 2 or 4), and
    /// `total = 4096.00M  used = 3233.19M  free = 862.81M  (encrypted)`.
    /// Each line is recognised by its shape, so the order doesn't matter.
    static func parseSysctl(_ output: String) -> (load: [Double], pressure: Pressure?, swap: Double?) {
        var result: (load: [Double], pressure: Pressure?, swap: Double?) = ([], nil, nil)
        for raw in output.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("{") {
                result.load = parseLoad(line)
            } else if let level = Int(line) {
                result.pressure = Pressure(rawValue: level)
            } else if let range = line.range(of: "used = ") {
                result.swap = bytes(String(line[range.upperBound...].prefix { $0 != " " }))
            }
        }
        return result
    }

    /// `sysctl -n vm.loadavg`: `{ 3.12 2.87 2.40 }`.
    static func parseLoad(_ output: String) -> [Double] {
        output.split { $0 == " " || $0 == "{" || $0 == "}" || $0 == "\n" }.compactMap { Double($0) }.prefix(3).map { $0 }
    }

    /// `netstat -ibn`: bytes in and out of every Wi-Fi and Ethernet interface
    /// (`en0`, `en1`, …), from its link row. Loopback, VPN tunnels and
    /// bridges are left out so traffic isn't counted twice.
    static func parseNetstat(_ output: String) -> (received: Double, sent: Double)? {
        var received = 0.0
        var sent = 0.0
        var found = false
        for raw in output.split(separator: "\n") {
            let fields = raw.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 10, fields[0].hasPrefix("en"), fields[2].hasPrefix("<Link#") else { continue }
            // Address can be empty, so count from the right: Ibytes, Opkts,
            // Oerrs, Obytes, Coll.
            guard let inBytes = Double(fields[fields.count - 5]), let outBytes = Double(fields[fields.count - 2]) else { continue }
            received += inBytes
            sent += outBytes
            found = true
        }
        return found ? (received, sent) : nil
    }

    // MARK: Formatting

    /// `2.4 MB/s`, `310 KB/s`, `0 KB/s`, or a dash while it can't be read.
    static func speed(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond else { return "–" }
        if bytesPerSecond >= 1e9 { return String(format: "%.1f GB/s", bytesPerSecond / 1e9) }
        if bytesPerSecond >= 1e6 { return String(format: bytesPerSecond >= 1e7 ? "%.0f MB/s" : "%.1f MB/s", bytesPerSecond / 1e6) }
        return String(format: "%.0f KB/s", bytesPerSecond / 1e3)
    }

    /// `1.1 GB`, `6 MB`: a process's memory, in powers of 1024 like Activity Monitor.
    static func memory(_ bytes: Double) -> String {
        let megabytes = bytes / mib
        return megabytes >= 1000 ? String(format: "%.1f GB", megabytes / 1024) : String(format: "%.0f MB", max(1, megabytes))
    }

    /// Memory in powers of 1024, as Activity Monitor shows it: `32 GB`, `21.4 GB`.
    static func memorySize(_ bytes: Double) -> String {
        let gigabytes = bytes / gib
        return gigabytes >= 10 || gigabytes == gigabytes.rounded() ? String(format: "%.0f GB", gigabytes) : String(format: "%.1f GB", gigabytes)
    }

    /// Disk space in powers of 1000, as Finder shows it: `994 GB`, `12.5 GB`.
    static func diskSize(_ bytes: Double) -> String {
        let gigabytes = bytes / 1e9
        return gigabytes >= 10 || gigabytes == gigabytes.rounded() ? String(format: "%.0f GB", gigabytes) : String(format: "%.1f GB", gigabytes)
    }

    /// `9.8`: gigabytes without the unit, for "9.8 of 16 GB".
    static func number(_ bytes: Double) -> String {
        let gigabytes = bytes / gib
        return gigabytes >= 100 ? String(format: "%.0f", gigabytes) : String(format: "%.1f", gigabytes)
    }

    /// `15G`, `2101M`, `512K`, `100B` (top's units are binary).
    static func bytes(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "+-.,()"))
        guard let unit = trimmed.last, let value = Double(trimmed.dropLast()) else { return Double(trimmed) }
        switch unit {
        case "T": return value * pow(1024, 4)
        case "G": return value * pow(1024, 3)
        case "M": return value * pow(1024, 2)
        case "K": return value * 1024
        case "B": return value
        default: return Double(trimmed)
        }
    }

    static func percentages(in line: String) -> [Double] {
        line.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { word in
            word.hasSuffix("%") ? Double(word.dropLast()) : nil
        }
    }

    /// The menu bar stays quiet until something needs a look: secondary,
    /// then amber from 75%, red from 90%.
    static func role(_ fraction: Double?) -> Role {
        guard let fraction else { return .secondary }
        return fraction >= 0.9 ? .critical : fraction >= 0.75 ? .warning : .secondary
    }

}
