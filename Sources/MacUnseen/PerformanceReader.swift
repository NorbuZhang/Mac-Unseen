// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Darwin
import Foundation
import IOKit
import SystemMonitorBridge

enum PerformanceMetric: CaseIterable, Sendable {
    case cpu, gpu, memory, disk, network
}

/// Each continuous source owns its counter baseline, independent of page focus.
actor PerformanceReader {
    private var previousCadence = 1
    private var previousInstant: ContinuousClock.Instant?
    private var previousCPU: [CPUCounters]?
    private var previousDisk: [String: ByteCounters]?
    private var previousNetwork: [String: ByteCounters]?
    private var previousTime: TimeInterval?
    private var previousProcesses: [ProcessIdentity: ProcessCounters] = [:]
    private var previousSwap: SwapCounters?
    private var previousProcessSwap: SwapCounters?
    private var previousProcessTime: TimeInterval?
    private var processInstant: ContinuousClock.Instant?
    private var processNetwork = ProcessNetworkHistory()
    private var appMetadata: [String: ProcessApplication] = [:]

    func sample(including metrics: Set<PerformanceMetric> = Set(PerformanceMetric.allCases),
                cadence: Int = 1) -> PerformanceReading {
        let instant = ContinuousClock.now
        let maxGap = max(10, Double(max(previousCadence, cadence)) * 1.5 + 1)
        // Uptime excludes system sleep. Do not attribute a long suspension to a short active interval.
        if let previousInstant, instant - previousInstant > .seconds(maxGap) { previousTime = nil }
        previousInstant = instant
        previousCadence = cadence
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = previousTime.map { now - $0 } ?? 0
        let counters = metrics.contains(.cpu) ? Self.cpuCounters() : nil
        var value = PerformanceReading()
        if let counters, let old = previousCPU, old.count == counters.count,
           elapsed > 0, elapsed <= maxGap {
            value.cores = zip(counters, old).map { $0.usage(since: $1) }
            func total(_ values: [CPUCounters]) -> CPUCounters {
                values.reduce(CPUCounters(user: 0, system: 0, idle: 0, nice: 0)) {
                    CPUCounters(user: $0.user + $1.user, system: $0.system + $1.system,
                                idle: $0.idle + $1.idle, nice: $0.nice + $1.nice)
                }
            }
            value.cpu = total(counters).usage(since: total(old))
        }
        if metrics.contains(.memory) {
            value.memory = Self.memory()
            value.memory.calculateSwapRates(since: previousSwap, elapsed: elapsed, maxGap: maxGap)
        }
        previousSwap = value.memory.swapCounters
        if metrics.contains(.gpu) { value.gpus = Self.gpus() }
        let disk = metrics.contains(.disk) ? Self.diskCounters() : nil
        value.diskWrittenSinceBoot = disk?.values.reduce(0.0) { $0 + Double($1.output) }
        let network = metrics.contains(.network) ? Self.networkCounters() : nil
        (value.diskRead, value.diskWrite) = SampleDelta.rates(current: disk, previous: previousDisk, elapsed: elapsed, maxGap: maxGap)
        (value.networkReceive, value.networkSend) = SampleDelta.rates(current: network, previous: previousNetwork, elapsed: elapsed, maxGap: maxGap)
        var loads = [Double](repeating: 0, count: 3)
        if metrics.contains(.cpu), getloadavg(&loads, 3) == 3 { value.loadAverages = loads }
        previousCPU = counters; previousDisk = disk; previousNetwork = network; previousTime = now
        value.sampledAt = Date()
        return value
    }

    /// The dashboard always supplies its tab. A nil mode exercises all
    /// native counters together without starting any external tool.
    func sampleProcesses(mode: ProcessMode? = nil, resetNetwork: Bool = false) async -> ProcessSnapshot {
        guard !Task.isCancelled else { return ProcessSnapshot() }
        if let last = processInstant {
            // Coalesce rapid tab switches rather than comparing tiny intervals.
            do { try await Task.sleep(until: last + .milliseconds(150), clock: .continuous) }
            catch { return ProcessSnapshot() }
        }
        guard !Task.isCancelled else { return ProcessSnapshot() }
        if resetNetwork { processNetwork = ProcessNetworkHistory() }
        let network: ProcessNetworkSample?
        if mode == .network, processNetwork.canRead {
            network = await ProcessNetworkSample.read()
        } else { network = nil }
        guard !Task.isCancelled else { return ProcessSnapshot() }

        let instant = ContinuousClock.now
        let now = ProcessInfo.processInfo.systemUptime
        let gap = processInstant.map { instant - $0 > .seconds(10) } ?? true
        let elapsed = gap ? 0 : previousProcessTime.map { now - $0 } ?? 0
        var pointer: UnsafeMutablePointer<MUProcessSample>?
        let details = mode == nil || mode == .cpu || mode == .memory
        let count = MUCopyProcessSamples(&pointer, details ? 1 : 0, mode == nil || mode == .swap ? 1 : 0)
        guard count >= 0, let pointer else {
            previousProcesses = [:]; previousProcessTime = nil; previousProcessSwap = nil
            processNetwork = ProcessNetworkHistory()
            return ProcessSnapshot(sampledAt: Date(), failed: true)
        }
        defer { MUFreeProcessSamples(pointer) }
        var memory = Self.memory()
        memory.calculateSwapRates(since: previousProcessSwap, elapsed: elapsed)
        previousProcessSwap = memory.swapCounters
        let gpuClients = mode == nil || mode == .overview || mode == .gpu ? ProcessGPU.read() : [:]
        var next: [ProcessIdentity: ProcessCounters] = [:]
        next.reserveCapacity(Int(count))
        // The native bridge always terminates the path; reuse one scratch buffer.
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        var liveApplications: Set<String> = []
        var rows = UnsafeBufferPointer(start: pointer, count: Int(count)).map { item in
            let id = ProcessIdentity(pid: item.pid, startSeconds: item.start_seconds, startMicroseconds: item.start_microseconds)
            let counters = ProcessCounters(sample: item, gpu: gpuClients[item.pid])
            let previous = previousProcesses[id]
            next[id] = counters
            var name = item.name
            let label = withUnsafeBytes(of: &name) { raw in
                String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
            }
            let metadata: (String?, ProcessApplication?)
            do {
                let path = MUProcessPath(item.pid, id.startSeconds, id.startMicroseconds, &pathBuffer, UInt32(pathBuffer.count)) > 0
                    ? pathBuffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : nil
                var application: ProcessApplication?
                if let path, let bundlePath = ProcessApplication.bundlePath(for: path) {
                    liveApplications.insert(bundlePath)
                    if let cached = appMetadata[bundlePath] { application = cached }
                    else {
                        // Derive names from the kernel path without opening bundles in user folders.
                        let name = ((bundlePath as NSString).lastPathComponent as NSString).deletingPathExtension
                        let app = ProcessApplication(bundlePath: bundlePath, name: name)
                        appMetadata[bundlePath] = app; application = app
                    }
                }
                metadata = (path, application)
            }
            return ProcessReading(
                id: id, name: label.isEmpty ? "PID \(item.pid)" : label, uid: item.uid,
                cpu: SampleDelta.processCPU(current: counters.cpu, previous: previous?.cpu, elapsed: elapsed),
                memory: counters.memory,
                usesFootprint: item.has_footprint != 0, parentPID: item.parent_pid,
                executablePath: metadata.0, application: metadata.1,
                activity: counters.activity(since: previous, elapsed: elapsed)
            )
        }
        // Resolve parent ownership only against this sample, never a stale/reused PID.
        rows = ProcessApplication.inheritingOwners(rows)
        appMetadata = appMetadata.filter { liveApplications.contains($0.key) }
        previousProcesses = next; previousProcessTime = now
        processInstant = instant
        var networkStatus: ProcessNetworkStatus = .idle
        if mode == .network {
            networkStatus = processNetwork.apply(network, to: &rows)
        } else {
            processNetwork = ProcessNetworkHistory()
        }
        return ProcessSnapshot(rows: rows, memory: memory, sampledAt: Date(), networkStatus: networkStatus)
    }

    func sampleSystemRuntime() -> SystemRuntime {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) != 3 { loads = [] }
        let count = MUProcessCount()
        return SystemRuntime(uptime: SystemReader.timeSinceBoot, loads: loads,
                             processCount: count >= 0 ? Int(count) : nil, sampledAt: Date())
    }

    nonisolated static func cpuCounters() -> [CPUCounters]? {
        var processors: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &processors, &info, &count) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        guard count >= processors * UInt32(CPU_STATE_MAX) else { return nil }
        return (0..<Int(processors)).map { core in
            let offset = core * Int(CPU_STATE_MAX)
            func tick(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[offset + Int(state)])) }
            return CPUCounters(user: tick(CPU_STATE_USER), system: tick(CPU_STATE_SYSTEM), idle: tick(CPU_STATE_IDLE), nice: tick(CPU_STATE_NICE))
        }
    }

    nonisolated static func memory() -> MemoryReading {
        var value = MemoryReading(total: Double(ProcessInfo.processInfo.physicalMemory))
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        if result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS {
            let page = Double(pageSize)
            value.swapCounters = SwapCounters(pagesIn: stats.swapins, pagesOut: stats.swapouts, pageSize: page)
            let wired = Double(stats.wire_count) * page
            let compressed = Double(stats.compressor_page_count) * page
            let cached = (Double(stats.purgeable_count) + Double(stats.external_page_count)) * page
            let pageable = (Double(stats.active_count) + Double(stats.inactive_count) + Double(stats.speculative_count)) * page
            let app = max(0, pageable - cached)
            value.app = app; value.wired = wired; value.compressed = compressed; value.cached = cached
            value.used = min(value.total, app + wired + compressed)
        }
        var swap = xsw_usage()
        var length = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &length, nil, 0) == 0, length == MemoryLayout<xsw_usage>.size {
            value.swapUsed = Double(swap.xsu_used)
            value.swapAllocated = Double(swap.xsu_total)
        }
        value.pressure = SystemIdentityReader.integer("kern.memorystatus_vm_pressure_level")
        // This sysctl and Activity Monitor’s memorystatus_get_level read the same XNU variable.
        if let available = SystemIdentityReader.integer("kern.memorystatus_level"), (0...100).contains(available) {
            value.pressurePercent = 100 - available
        }
        return value
    }

    nonisolated static func gpus() -> [GPUReading] {
        var rows: [GPUReading] = []
        visit("IOAccelerator") { service in
            guard let stats = property("PerformanceStatistics", service) as? [String: Any] else { return }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &id)
            func percentage(_ key: String) -> Double? {
                guard let n = (stats[key] as? NSNumber)?.doubleValue, n.isFinite, (0...100).contains(n) else { return nil }
                return n
            }
            let model = property("model", service)
            let name = (model as? String) ?? (model as? Data).flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) } ?? "GPU"
            rows.append(GPUReading(id: String(id), name: name,
                cores: (property("gpu-core-count", service) as? NSNumber)?.intValue,
                utilization: percentage("Device Utilization %"), renderer: percentage("Renderer Utilization %"),
                tiler: percentage("Tiler Utilization %"), allocatedMemory: (stats["Alloc system memory"] as? NSNumber)?.doubleValue))
        }
        return rows.sorted { $0.id < $1.id }
    }

    nonisolated private static func diskCounters() -> [String: ByteCounters]? {
        var counters: [String: ByteCounters] = [:]
        let success = visit("IOBlockStorageDriver") { service in
            guard let stats = property("Statistics", service) as? [String: Any],
                  let read = stats["Bytes (Read)"] as? NSNumber, let written = stats["Bytes (Write)"] as? NSNumber else { return }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { return }
            counters[String(id)] = ByteCounters(input: read.uint64Value, output: written.uint64Value)
        }
        return success && !counters.isEmpty ? counters : nil
    }

    nonisolated static func networkCounters() -> [String: ByteCounters]? {
        var pointer: UnsafeMutablePointer<MUNetworkSample>?
        let count = MUCopyNetworkSamples(&pointer)
        guard count >= 0, let pointer else { return nil }
        defer { MUFreeNetworkSamples(pointer) }
        var counters: [String: ByteCounters] = [:]
        for item in UnsafeBufferPointer(start: pointer, count: Int(count)) {
            var name = item.name
            let label = withUnsafeBytes(of: &name) { String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
            counters["\(item.index):\(label)"] = ByteCounters(input: item.received_bytes, output: item.sent_bytes)
        }
        return counters
    }

    @discardableResult nonisolated private static func visit(_ className: String, body: (io_service_t) -> Void) -> Bool {
        guard let matching = IOServiceMatching(className) else { return false }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            body(service); IOObjectRelease(service)
        }
        return true
    }
    nonisolated private static func property(_ name: String, _ service: io_service_t) -> Any? {
        IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

enum SystemIdentityReader {
    static func read() -> SystemIdentity {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        let bootTime = sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 ? Date(timeIntervalSince1970: Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000) : nil
        var coreGroups: [CPUCoreGroup] = []
        for index in 0..<(integer("hw.nperflevels") ?? 0) {
            if let name = string("hw.perflevel\(index).name"),
               let count = integer("hw.perflevel\(index).physicalcpu"), count > 0 {
                coreGroups.append(CPUCoreGroup(name: name, count: count,
                    l1InstructionBytes: unsignedInteger("hw.perflevel\(index).l1icachesize"),
                    l1DataBytes: unsignedInteger("hw.perflevel\(index).l1dcachesize"),
                    l2Bytes: unsignedInteger("hw.perflevel\(index).l2cachesize"),
                    coresPerL2: integer("hw.perflevel\(index).cpusperl2")))
            }
        }
        return SystemIdentity(osVersion: string("kern.osproductversion") ?? ProcessInfo.processInfo.operatingSystemVersionString,
            osBuild: string("kern.osversion") ?? "", kernel: string("kern.osrelease") ?? "",
            architecture: string("hw.machine") ?? "", physicalCores: integer("hw.physicalcpu"), logicalCores: integer("hw.logicalcpu"),
            coreGroups: coreGroups, bootTime: bootTime,
            gpuNames: PerformanceReader.gpus().map { gpu in gpu.cores.map { "\(gpu.name) · \($0) cores" } ?? gpu.name },
            hostName: ProcessInfo.processInfo.hostName, packages: integer("hw.packages"),
            pageBytes: unsignedInteger("hw.pagesize"), reportedFrequencyHz: unsignedInteger("hw.cpufrequency"),
            l3Bytes: unsignedInteger("hw.l3cachesize"), virtualization: integer("kern.hv_support").map { $0 != 0 })
    }
    static func integer(_ key: String) -> Int? {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        guard sysctlbyname(key, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
    static func string(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
    static func unsignedInteger(_ key: String) -> UInt64? {
        var value: UInt64 = 0, size = MemoryLayout<UInt64>.size
        guard sysctlbyname(key, &value, &size, nil, 0) == 0, size == 4 || size == 8 else { return nil }
        return value > 0 ? value : nil
    }
}
