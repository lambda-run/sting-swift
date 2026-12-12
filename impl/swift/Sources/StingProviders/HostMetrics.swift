import Foundation
import StingProtocol

#if os(macOS)
    public typealias HostMetrics = MacMetrics
#elseif os(Linux)
    /// Linux host counters are sampled off the actor executor, just like filesystem I/O.
    public actor HostMetrics {
        private let io = FileIO(label: "sting.linux.metrics")
        private var previous: LinuxHostCounters?
        public init() {}
        public func sample() async -> Metrics {
            guard let current = try? await io.run({ LinuxHostCounters.read() }) else {
                return Metrics()
            }
            let metrics = current.metrics(since: previous)
            previous = current
            return metrics
        }
    }
#endif

/// Parsing is independent of the running OS so recorded /proc data can be tested on macOS.
struct LinuxHostCounters: Sendable {
    var ticks: [UInt64]?
    var memoryBytes: Int64?
    var received: UInt64?
    var sent: UInt64?
    var processCount: Int?
    var portCount: Int?
    var time: TimeInterval

    init(
        stat: String?, meminfo: String?, netdev: String?, tcp: [String], processCount: Int?,
        time: TimeInterval
    ) {
        ticks = stat?.split(separator: "\n").first(where: { $0.hasPrefix("cpu ") })?
            .split(whereSeparator: { $0.isWhitespace }).dropFirst().prefix(8).compactMap {
                UInt64($0)
            }
        if let values = ticks, values.count < 4 { ticks = nil }
        var memory: [String: Int64] = [:]
        for line in meminfo?.split(separator: "\n") ?? [] {
            let fields = line.split(whereSeparator: { $0.isWhitespace })
            if fields.count >= 2, let value = Int64(fields[1]), value >= 0,
                value <= Int64.max / 1024
            {
                memory[String(fields[0])] = value * 1024
            }
        }
        if let total = memory["MemTotal:"], let available = memory["MemAvailable:"],
            available <= total
        {
            memoryBytes = total - available
        }
        if let netdev {
            var rx: UInt64 = 0, tx: UInt64 = 0
            for line in netdev.split(separator: "\n") {
                let pair = line.split(separator: ":", maxSplits: 1)
                guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces) != "lo" else {
                    continue
                }
                let fields = pair[1].split(whereSeparator: { $0.isWhitespace })
                guard fields.count >= 9, let received = UInt64(fields[0]),
                    let sent = UInt64(fields[8]),
                    received <= UInt64.max - rx, sent <= UInt64.max - tx
                else { continue }
                rx += received
                tx += sent
            }
            received = rx
            sent = tx
        }
        // Count distinct TCP listeners across IPv4/IPv6, not UDP sockets or active connections.
        if !tcp.isEmpty {
            let listeners = tcp.flatMap { table in
                table.split(separator: "\n").compactMap { line -> String? in
                    let fields = line.split(whereSeparator: { $0.isWhitespace })
                    guard fields.count > 3, fields[3] == "0A" else { return nil }
                    return String(fields[1])
                }
            }
            portCount = Set(listeners).count
        }
        self.processCount = processCount
        self.time = time
    }

    func metrics(since previous: Self?) -> Metrics {
        var result = Metrics(
            memoryBytes: memoryBytes, processCount: processCount, portCount: portCount)
        if let ticks, let old = previous?.ticks, ticks.count == old.count,
            zip(ticks, old).allSatisfy({ $0 >= $1 })
        {
            let delta = zip(ticks, old).map { Double($0 - $1) }
            let total = delta.reduce(0, +)
            if total > 0 {
                let idle = delta[3] + (delta.count > 4 ? delta[4] : 0)
                result.cpuPercent = 100 * (total - idle) / total
                result.cpuUserPercent = 100 * (delta[0] + delta[1]) / total
                result.cpuSystemPercent =
                    100 * (delta[2] + delta.dropFirst(5).prefix(2).reduce(0, +)) / total
            }
        }
        if let previous, time > previous.time,
            let received, let oldRX = previous.received, received >= oldRX,
            let sent, let oldTX = previous.sent, sent >= oldTX
        {
            result.receiveBytesPerSecond = Double(received - oldRX) / (time - previous.time)
            result.sendBytesPerSecond = Double(sent - oldTX) / (time - previous.time)
            result.networkBytesPerSecond =
                result.receiveBytesPerSecond! + result.sendBytesPerSecond!
        }
        return result
    }

    #if os(Linux)
        static func read() -> Self {
            func text(_ path: String) -> String? {
                try? String(contentsOfFile: path, encoding: .utf8)
            }
            let processes = try? FileManager.default.contentsOfDirectory(atPath: "/proc")
                .filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }.count
            return Self(
                stat: text("/proc/stat"), meminfo: text("/proc/meminfo"),
                netdev: text("/proc/net/dev"),
                tcp: [text("/proc/net/tcp"), text("/proc/net/tcp6")].compactMap { $0 },
                processCount: processes, time: ProcessInfo.processInfo.systemUptime)
        }
    #endif
}
