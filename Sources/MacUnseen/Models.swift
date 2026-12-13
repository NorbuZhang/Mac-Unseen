import Foundation

enum DashboardSection: String, CaseIterable, Identifiable, Sendable {
    case overview
    case performance
    case processes
    case systemInfo
    case ports
    case motion
    case environment
    case trackpad
    case temperature
    case fans
    case battery
    case storage
    case network
    case support
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: tr("总览")
        case .performance: tr("实时性能")
        case .processes: tr("进程")
        case .systemInfo: tr("系统信息")
        case .ports: tr("端口与外设")
        case .motion: tr("运动与震动")
        case .environment: tr("屏幕角度与环境光")
        case .trackpad: tr("触控板")
        case .temperature: tr("温度")
        case .fans: tr("风扇")
        case .battery: tr("电池与电源")
        case .storage: tr("存储")
        case .network: tr("网络")
        case .support: tr("请我喝杯奶茶")
        case .about: tr("说明")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .performance: "chart.xyaxis.line"
        case .processes: "list.bullet.rectangle"
        case .systemInfo: "desktopcomputer"
        case .ports: "cable.connector"
        case .motion: "waveform.path.ecg"
        case .environment: "sun.max"
        case .trackpad: "hand.point.up.left"
        case .temperature: "thermometer.medium"
        case .fans: "fan"
        case .battery: "battery.75percent"
        case .storage: "internaldrive"
        case .network: "network"
        case .support: "cup.and.saucer"
        case .about: "info.circle"
        }
    }
}

struct DashboardGroup: Identifiable {
    let title: String
    let sections: [DashboardSection]
    var id: String { title }
    static let all: [DashboardGroup] = [
        .init(title: "性能与系统", sections: [.overview, .performance, .processes, .systemInfo]),
        .init(title: "硬件与连接", sections: [.battery, .temperature, .fans, .storage, .network, .ports]),
        .init(title: "交互传感器", sections: [.motion, .environment, .trackpad]),
        .init(title: "关于与支持", sections: [.about, .support]),
    ]
}

struct Metric: Identifiable, Hashable {
    let id: String
    let name: String
    let value: String
    let unit: String
    let detail: String?
    let info: String?

    init(
        id: String? = nil,
        name: String,
        value: String,
        unit: String = "",
        detail: String? = nil,
        info: String? = nil
    ) {
        self.id = id ?? name
        self.name = name
        self.value = value
        self.unit = unit
        self.detail = detail
        self.info = info
    }
}

struct VectorReading: Equatable {
    var x = 0.0
    var y = 0.0
    var z = 0.0
    var magnitude: Double?
    var timestamp: Double?
}

struct OrientationReading: Equatable {
    var roll = 0.0
    var pitch = 0.0
    var yaw = 0.0
}

struct MotionReading: Equatable {
    var accelerometer: VectorReading?
    var gyroscope: VectorReading?
    var orientation: OrientationReading?
    var vibrationRMS = 0.0
    var vibrationPeak = 0.0
    var sampleRate = 0.0
}

struct EnvironmentReading: Equatable {
    var lidAngle: Double?
    var alsIntensity: Double?
    var lux: Double?
    var spectralChannels: [Double] = []
}

struct TrackpadTouch: Identifiable, Equatable {
    let id: Int32
    let state: Int32
    let x: Double
    let y: Double
    let velocityX: Double
    let velocityY: Double
    let total: Double
    let pressure: Double
    let angle: Double
    let majorAxis: Double
    let minorAxis: Double
    let density: Double

    var stateName: String {
        switch state {
        case 1: tr("进入感应区")
        case 2: tr("悬停")
        case 3: tr("开始触摸")
        case 4: tr("触摸中")
        case 5: tr("离开表面")
        case 6: tr("仍在感应区")
        case 7: tr("已离开")
        default: tr("未跟踪")
        }
    }
}

struct TrackpadDetails: Equatable {
    var surfaceWidth = 0
    var surfaceHeight = 0
    var sensorRows = 0
    var sensorColumns = 0
    var familyID = 0
    var deviceID: UInt64 = 0
    var builtIn = false
    var running = false
}

struct SystemSnapshot: Equatable, Sendable {
    var modelName = "Mac"
    var modelIdentifier = ""
    var chipName = ""
    var serialNumber: String?
    var memoryTotal = 0.0
    var memoryUsed = 0.0
    var diskTotal = 0.0
    var diskUsed = 0.0
    var loadAverages: [Double] = [0, 0, 0]
    var processorCount = 0
    var uptime = 0.0
    var thermalState = "正常"
}

struct PDProfile: Equatable {
    // Fixed-supply PDOs use 50 mV and 10 mA units. The RDO selects a 1-based slot.
    static func activeContract(ports: [[String: Any]]) -> (profiles: [PDProfile], selected: PDProfile, current: Double)? {
        let active = ports.filter {
            (($0["PortControllerActiveContractRdo"] as? NSNumber)?.uint32Value ?? 0) != 0
                && ($0["PortControllerLoserReason"] as? NSNumber)?.intValue == 0
        }
        guard active.count == 1, let port = active.first,
              let rdo = (port["PortControllerActiveContractRdo"] as? NSNumber)?.uint32Value,
              let words = port["PortControllerPortPDO"] as? [NSNumber] else { return nil }
        func decode(_ number: NSNumber) -> PDProfile? {
            let word = number.uint32Value
            let volts = Double((word >> 10) & 1023) / 20
            let amps = Double(word & 1023) / 100
            guard word >> 30 == 0, volts > 0, amps > 0 else { return nil }
            return PDProfile(volts: volts, amps: amps)
        }
        let slot = Int((rdo >> 28) & 15) - 1
        guard words.indices.contains(slot), let selected = decode(words[slot]) else { return nil }
        let current = Double((rdo >> 10) & 1023) / 100
        guard current > 0, current <= selected.amps else { return nil }
        return (words.compactMap(decode), selected, current)
    }

    let volts: Double
    let amps: Double

    var label: String {
        String(format: "%gV × %.2fA (%.0fW)", volts, amps, volts * amps)
    }
}

struct BatterySnapshot: Equatable {
    var percentage: Double?
    var cycleCount: Int?
    var temperature: Double?
    var voltage: Double?
    var amperage: Double?
    var designCapacity: Double?
    var nominalCapacity: Double?
    var qmaxCapacity: Double?
    var healthPercentage: Double?
    var fullChargeCapacity: Double?
    var rawCurrentCapacity: Double?
    var charging = false
    var externalConnected = false
    var cellVoltages: [Double] = []
    var cellResistance: [Double] = []
    var historicalMinTemperature: Double?
    var historicalMaxTemperature: Double?
    var historicalMaxChargeCurrent: Double?
    var historicalMaxDischargeCurrent: Double?
    var adapterName: String?
    var adapterRatedWatts: Double?
    var magSafe: MagSafeSnapshot?
    var negotiatedVoltage: Double?
    var negotiatedCurrent: Double?
    var liveInputPower: Double?
    var liveInputVoltage: Double?
    var liveInputCurrent: Double?
    func matchesInput(voltage: Double?, power: Double?) -> Bool {
        guard externalConnected, let v = negotiatedVoltage, let a = negotiatedCurrent,
              v > 0, a > 0 else { return false }
        if let voltage, voltage > 1, abs(voltage - v) > v * 0.10 { return false }
        if let power, power > v * a * 1.10 { return false }
        if activeProfile == nil, let watts = adapterRatedWatts, watts + 2 < v * a { return false }
        return true
    }

    var activeProfile: PDProfile?
    var pdProfiles: [PDProfile] = []

    /// Same pack-level mAh units; deliberately independent of Qmax and system health.
    /// Values above 100% are meaningful relative to the manufacturer's design rating.
    var fullChargeCapacityRatio: Double? {
        guard let fullChargeCapacity, fullChargeCapacity.isFinite, fullChargeCapacity > 0,
              let designCapacity, designCapacity.isFinite, designCapacity > 0 else { return nil }
        let ratio = fullChargeCapacity / designCapacity * 100
        return ratio.isFinite ? ratio : nil
    }
}

struct DiskSnapshot: Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var name = "存储设备"
    var bsdName = ""
    var connection = "未知"
    var location = "未知"
    var firmware = ""
    var capacity = 0.0
    var solidState = false
    var mediumType = ""
    var removable = false
    var smartCapable = false
    var trimEnabled: Bool?
    var encrypted = false
    var thermalThrottlingSupported = false
    var bytesRead = 0.0
    var bytesWritten = 0.0
    var readOperations: UInt64 = 0
    var writeOperations: UInt64 = 0
    var readErrors: UInt64 = 0
    var writeErrors: UInt64 = 0

    var isInternal: Bool {
        location.localizedCaseInsensitiveContains("internal")
    }

    var mediaKind: String {
        let medium = mediumType.lowercased()
        if solidState || medium.contains("solid") || medium.contains("non-rotational") || medium.contains("non-rotating") { return "SSD" }
        if medium.contains("rotational") || medium.contains("rotating") || medium.contains("hard disk") { return "HDD" }
        return "未知"
    }

    var healthText: String {
        if readErrors + writeErrors > 0 {
            return tr("发现 I/O 错误")
        }
        if smartCapable {
            return tr("正常")
        }
        return tr("未提供 SMART")
    }
}

struct StorageSnapshot: Equatable, Sendable {
    var disks: [DiskSnapshot] = []
    var updatedAt: Date?
}

struct StorageSMARTSnapshot: Equatable {
    var available = false
    var healthPercentage: Double?
    var percentageUsed: Double?
    var totalBytesRead: Double?
    var totalBytesWritten: Double?
    var powerOnHours: UInt64?
    var powerCycles: UInt64?
    var unsafeShutdowns: UInt64?
    var mediaErrors: UInt64?
    var availableSpare: Double?
    var temperature: Double?
    var passed: Bool?
}

struct NetworkInterfaceSnapshot: Identifiable, Equatable, Sendable {
    var id: String { name }
    var name = ""
    var displayName = "网络接口"
    var ipv4: [String] = []
    var ipv6: [String] = []
    var receivedBytes = 0.0
    var sentBytes = 0.0
}

struct WiFiSnapshot: Equatable, Sendable {
    var interfaceName = ""
    var connected = false
    var networkName = ""
    var protocolName = ""
    var channel = ""
    var transmitRate = ""
    var signalNoise = ""
    var security = ""
}

struct PortSnapshot: Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var cableRating: USBCable.Rating?
    var name = "接口"
    var connected = false
    var protocolName = ""
    var speed = ""
    var deviceName = ""
}

struct PeripheralSnapshot: Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var name = "外接设备"
    var protocolName = ""
    var speed = ""
    var vendor = ""
    var power = ""
}

struct NetworkSnapshot: Equatable, Sendable {
    var interfaces: [NetworkInterfaceSnapshot] = []
    var wifi = WiFiSnapshot()
    var ports: [PortSnapshot] = []
    var cables: [Int: USBCable] = [:]
    var peripherals: [PeripheralSnapshot] = []
    var vpnInterfaceCount = 0
    var updatedAt: Date?

    var connected: Bool {
        interfaces.contains { !$0.ipv4.isEmpty || !$0.ipv6.isEmpty }
    }
}

struct LivePowerSnapshot: Equatable {
    var inputPower: Double?
    var inputVoltage: Double?
    var inputCurrent: Double?
    var batteryPower: Double?
    var systemPower: Double?
    var timestamp: Date?
}

struct AdvancedSnapshot: Equatable {
    var status = "未启动"
    var timestamp: Date?
    var collectorTimestamps: [String: Date] = [:]
    var capabilities: [String: String] = [:]
    var motion = MotionReading()
    var environment = EnvironmentReading()
    var storageSMART = StorageSMARTSnapshot()
    var livePower = LivePowerSnapshot()
    var telemetry: [String: [Metric]] = [:]
    var collectorErrors: [String: String] = [:]
    var errors: [String] = []
}
