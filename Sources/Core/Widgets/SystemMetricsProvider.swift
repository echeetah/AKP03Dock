// <module id="Core.SystemMetricsProvider" version="1.0.0" domain="DOM-WIDGETS" layer="LAY-IO">
//   <purpose>CPU, RAM, disk, network throughput, battery and the primary network interface for widgets.</purpose>
//   <context>Network rate is the delta between samples across all non-loopback interfaces; the interface label is cached for 10 s.</context>
//   <map>
//     <symbol name="SystemMetricsProvider">Queries macOS Darwin kernel for CPU, RAM, network, disk, and battery statistics</symbol>
//     <symbol name="SystemMetricsProvider.getCPUUsage">Returns the current total CPU utilization as a percentage (0.0 to 100.0)</symbol>
//     <symbol name="SystemMetricsProvider.getRAMUsage">Returns the current RAM usage percentage (0.0 to 100.0) and used gigabytes</symbol>
//     <symbol name="SystemMetricsProvider.primaryInterfaceLabel">Returns the current network throughput in bytes/sec, sampled as a delta since the</symbol>
//     <symbol name="SystemMetricsProvider.getNetworkThroughput">public static func getNetworkThroughput() -&gt; (downloadRateBytesPerSec: Double, uploadRateB</symbol>
//     <symbol name="SystemMetricsProvider.getDiskUsage">Returns disk usage percentage (0.0 to 100.0) and used/total gigabytes for the boot volume</symbol>
//     <symbol name="SystemMetricsProvider.getBatteryInfo">Returns the current battery charge percentage (0.0 to 100.0), charging state, and</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import SystemConfiguration
import Darwin
import IOKit.ps

/// Queries macOS Darwin kernel for CPU, RAM, network, disk, and battery statistics.
public struct SystemMetricsProvider {

    private static var previousCPULoad: host_cpu_load_info?
    private static var previousNetSample: (bytesIn: UInt64, bytesOut: UInt64, timestamp: Date)?
    
    /// Returns the current total CPU utilization as a percentage (0.0 to 100.0).
    public static func getCPUUsage() -> Double {
        var cpuLoadInfo = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        
        let result = withUnsafeMutablePointer(to: &cpuLoadInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        
        guard result == KERN_SUCCESS else { return 0.0 }
        
        guard let prev = previousCPULoad else {
            previousCPULoad = cpuLoadInfo
            return 0.0
        }
        
        let userDiff = Double(cpuLoadInfo.cpu_ticks.0 - prev.cpu_ticks.0)
        let sysDiff = Double(cpuLoadInfo.cpu_ticks.1 - prev.cpu_ticks.1)
        let idleDiff = Double(cpuLoadInfo.cpu_ticks.2 - prev.cpu_ticks.2)
        let niceDiff = Double(cpuLoadInfo.cpu_ticks.3 - prev.cpu_ticks.3)
        
        previousCPULoad = cpuLoadInfo
        
        let totalTicks = userDiff + sysDiff + idleDiff + niceDiff
        if totalTicks <= 0 { return 0.0 }
        
        let usage = ((userDiff + sysDiff + niceDiff) / totalTicks) * 100.0
        return max(0.0, min(100.0, usage))
    }
    
    /// Returns the current RAM usage percentage (0.0 to 100.0) and used gigabytes.
    public static func getRAMUsage() -> (percentage: Double, usedGB: Double, totalGB: Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        
        let totalMemory = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
        guard result == KERN_SUCCESS else { return (0.0, 0.0, totalMemory) }
        
        let pageSize = Double(vm_kernel_page_size)
        let activeBytes = Double(stats.active_count) * pageSize
        let wiredBytes = Double(stats.wire_count) * pageSize
        let compressedBytes = Double(stats.compressor_page_count) * pageSize
        
        let usedBytes = activeBytes + wiredBytes + compressedBytes
        let usedGB = usedBytes / (1024.0 * 1024.0 * 1024.0)
        let percentage = min(100.0, max(0.0, (usedGB / totalMemory) * 100.0))
        
        return (percentage, usedGB, totalMemory)
    }

    /// Returns the current network throughput in bytes/sec, sampled as a delta since the
    /// previous call. Sums cumulative byte counters across all non-loopback interfaces
    /// (e.g. `en0`) reported via `getifaddrs`/`AF_LINK`. The first call after launch (or
    /// after a counter reset) returns zero while a baseline sample is established.
    /// The interface the Mac's default route goes through, as "EN0 WI-FI" / "EN7 ETHERNET",
    /// or "OFFLINE" with none. Shown under the network widget so the rates have a source.
    ///
    /// Cached for 10 s: the primary interface changes on the scale of plugging in a cable,
    /// and the lookup is a SystemConfiguration round trip, not something for a 1 Hz tick.
    public static func primaryInterfaceLabel() -> String {
        interfaceLock.lock(); defer { interfaceLock.unlock() }
        if let cached = cachedInterface, Date().timeIntervalSince(cached.at) < 10 { return cached.label }
        let label = readPrimaryInterface()
        cachedInterface = (label, Date())
        return label
    }

    private static let interfaceLock = NSLock()
    private static var cachedInterface: (label: String, at: Date)?

    private static func readPrimaryInterface() -> String {
        guard let store = SCDynamicStoreCreate(nil, "AKP03Dock" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let bsdName = global["PrimaryInterface"] as? String else { return "OFFLINE" }
        let interfaces = (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? []
        let match = interfaces.first { SCNetworkInterfaceGetBSDName($0) as String? == bsdName }
        let type = match.flatMap { SCNetworkInterfaceGetInterfaceType($0) as String? }
        let kind: String
        if type == kSCNetworkInterfaceTypeIEEE80211 as String { kind = "WI-FI" }
        else if type == kSCNetworkInterfaceTypeEthernet as String { kind = "ETHERNET" }
        else { kind = (match.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? } ?? "").uppercased() }
        return kind.isEmpty ? bsdName.uppercased() : "\(bsdName.uppercased()) \(kind)"
    }

    public static func getNetworkThroughput() -> (downloadRateBytesPerSec: Double, uploadRateBytesPerSec: Double) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return (0.0, 0.0)
        }
        defer { freeifaddrs(ifaddrPtr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let addr = current.pointee

            guard let sa = addr.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK) else { continue }

            let name = String(cString: addr.ifa_name)
            guard !name.hasPrefix("lo") else { continue }

            guard let dataPtr = addr.ifa_data else { continue }
            let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee

            totalIn += UInt64(ifData.ifi_ibytes)
            totalOut += UInt64(ifData.ifi_obytes)
        }

        let now = Date()
        defer { previousNetSample = (totalIn, totalOut, now) }

        guard let prev = previousNetSample else { return (0.0, 0.0) }

        let elapsed = now.timeIntervalSince(prev.timestamp)
        guard elapsed > 0 else { return (0.0, 0.0) }

        // Counters can reset (e.g. interface reconnect); guard against negative deltas.
        let inDelta = totalIn >= prev.bytesIn ? Double(totalIn - prev.bytesIn) : 0.0
        let outDelta = totalOut >= prev.bytesOut ? Double(totalOut - prev.bytesOut) : 0.0

        return (inDelta / elapsed, outDelta / elapsed)
    }

    /// Returns disk usage percentage (0.0 to 100.0) and used/total gigabytes for the boot volume.
    public static func getDiskUsage() -> (percentage: Double, usedGB: Double, totalGB: Double) {
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
              let totalSize = attrs[.systemSize] as? NSNumber,
              let freeSize = attrs[.systemFreeSize] as? NSNumber else {
            return (0.0, 0.0, 0.0)
        }

        let totalBytes = totalSize.doubleValue
        let freeBytes = freeSize.doubleValue
        let usedBytes = max(0.0, totalBytes - freeBytes)

        let bytesPerGB = 1024.0 * 1024.0 * 1024.0
        let totalGB = totalBytes / bytesPerGB
        let usedGB = usedBytes / bytesPerGB
        let percentage = totalBytes > 0 ? min(100.0, max(0.0, (usedBytes / totalBytes) * 100.0)) : 0.0

        return (percentage, usedGB, totalGB)
    }

    /// Returns the current battery charge percentage (0.0 to 100.0), charging state, and
    /// whether a battery is present at all. Desktop Macs without a battery return
    /// `isPresent == false` so callers can degrade gracefully (e.g. show "N/A").
    public static func getBatteryInfo() -> (percentage: Double, isCharging: Bool, isPresent: Bool) {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return (0.0, false, false)
        }
        guard let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let powerSource = sources.first else {
            return (0.0, false, false)
        }
        guard let description = IOPSGetPowerSourceDescription(snapshot, powerSource)?.takeUnretainedValue() as? [String: AnyObject] else {
            return (0.0, false, false)
        }

        guard let currentCapacity = description[kIOPSCurrentCapacityKey] as? Int,
              let maxCapacity = description[kIOPSMaxCapacityKey] as? Int, maxCapacity > 0 else {
            return (0.0, false, false)
        }

        let percentage = min(100.0, max(0.0, (Double(currentCapacity) / Double(maxCapacity)) * 100.0))
        let isCharging = (description[kIOPSIsChargingKey] as? Bool) ?? false

        return (percentage, isCharging, true)
    }
}
