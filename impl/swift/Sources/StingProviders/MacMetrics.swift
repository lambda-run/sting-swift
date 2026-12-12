#if os(macOS)
    import Foundation
    import Darwin
    import StingProtocol

    /// Read-only host measurements. Cumulative counters are converted to rates here.
    public actor MacMetrics {
        private var previousCPU: [UInt32]?
        private var previousReceived: UInt64?
        private var previousSent: UInt64?
        private var previousTime: Double?
        private var iteration = 0
        private var ports: Int?
        public init() {}
        public func sample() async -> Metrics {
            var metrics = Metrics()
            var cpu = host_cpu_load_info()
            var count = mach_msg_type_number_t(
                MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
            let cpuResult = withUnsafeMutablePointer(to: &cpu) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
                }
            }
            if cpuResult == KERN_SUCCESS {
                let ticks = [cpu.cpu_ticks.0, cpu.cpu_ticks.1, cpu.cpu_ticks.2, cpu.cpu_ticks.3]
                if let previousCPU {
                    let deltas = zip(ticks, previousCPU).map { UInt64($0 &- $1) }
                    let total = deltas.reduce(0, +)
                    if total > 0 {
                        metrics.cpuPercent = 100 * Double(total - deltas[2]) / Double(total)
                        metrics.cpuUserPercent = 100 * Double(deltas[0] + deltas[3]) / Double(total)
                        metrics.cpuSystemPercent = 100 * Double(deltas[1]) / Double(total)
                    }
                }
                previousCPU = ticks
            }
            var vm = vm_statistics64_data_t()
            var vmCount = mach_msg_type_number_t(
                MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &vm) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                    host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
                }
            }
            var pageSize: vm_size_t = 0
            if result == KERN_SUCCESS && host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS
            {
                metrics.memoryBytes =
                    Int64(
                        UInt64(vm.active_count) + UInt64(vm.wire_count)
                            + UInt64(vm.compressor_page_count)) * Int64(pageSize)
            }
            var addresses: UnsafeMutablePointer<ifaddrs>?
            var received: UInt64 = 0, sent: UInt64 = 0
            if getifaddrs(&addresses) == 0 {
                var current = addresses
                while let address = current {
                    let item = address.pointee
                    if item.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = item.ifa_data,
                        String(cString: item.ifa_name) != "lo0"
                    {
                        let counters = data.assumingMemoryBound(to: if_data.self).pointee
                        received += UInt64(counters.ifi_ibytes)
                        sent += UInt64(counters.ifi_obytes)
                    }
                    current = item.ifa_next
                }
                freeifaddrs(addresses)
                let now = ProcessInfo.processInfo.systemUptime
                if let previousReceived, let previousSent, let previousTime, now > previousTime,
                    received >= previousReceived, sent >= previousSent
                {
                    metrics.receiveBytesPerSecond =
                        Double(received - previousReceived) / (now - previousTime)
                    metrics.sendBytesPerSecond = Double(sent - previousSent) / (now - previousTime)
                    metrics.networkBytesPerSecond =
                        (metrics.receiveBytesPerSecond ?? 0) + (metrics.sendBytesPerSecond ?? 0)
                }
                previousReceived = received
                previousSent = sent
                previousTime = now
            }
            var frequency: UInt64 = 0, frequencySize = MemoryLayout<UInt64>.size
            if sysctlbyname("hw.cpufrequency", &frequency, &frequencySize, nil, 0) == 0 {
                metrics.cpuFrequencyHz = Double(frequency)
            }
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
            var size = 0
            if sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 {
                let buffer = UnsafeMutableRawPointer.allocate(
                    byteCount: size, alignment: MemoryLayout<kinfo_proc>.alignment)
                defer { buffer.deallocate() }
                if sysctl(&mib, 3, buffer, &size, nil, 0) == 0 {
                    metrics.processCount = size / MemoryLayout<kinfo_proc>.stride
                }
            }
            iteration += 1
            if iteration % 5 == 1 {
                ports = await Task.detached { Self.listeningPortCount() }.value
            }
            metrics.portCount = ports
            return metrics
        }
        private static func listeningPortCount() -> Int? {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            process.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fn"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 || process.terminationStatus == 1 else {
                    return nil
                }
                let endpoints = String(decoding: data, as: UTF8.self).split(separator: "\n").filter
                { $0.hasPrefix("n") }
                return Set(endpoints).count
            } catch { return nil }
        }
    }

#endif
