// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine
@preconcurrency import CoreLocation
import Foundation
import TrackpadBridge

@MainActor
final class SensorStore:
    NSObject,
    ObservableObject,
    @preconcurrency CLLocationManagerDelegate
{
    let navigation = DashboardNavigation()
    @Published var selectedSection: DashboardSection? = .overview {
        didSet {
            guard !stopped, oldValue != selectedSection else { return }
            navigation.selectedSection = selectedSection
            magicAngleCandidateStartedAt = nil
            if oldValue == .processes {
                processMode = .overview
                processSnapshot = ProcessSnapshot()
            }
            // A disappearing ScrollView may never deliver its final idle phase.
            // Do not let that stale state suspend refreshes on the next page.
            pageIsScrolling = false
            if selectedSection == .ports || selectedSection == .network { forceNetworkPortRefresh = true }
            if selectedSection == .network { requestNetworkLocationAccessIfNeeded() }
            restartMonitoring()
            configureTrackpadForSelectedSection()
            if selectedSection == .temperature {
                temperatureDiscoveryStartedAt = Date()
            } else {
                expandedTemperatureGroups.removeAll()
            }
            writeAdvancedConfiguration()
            restartHardwareStatusRefreshing()
            if pageIsLive {
                refreshSelectedSection(force: true)
            }
            startRefreshing()
        }
    }
    @Published var performance = PerformanceReading()
    @Published var processSnapshot = ProcessSnapshot()
    private var processMode: ProcessMode = .overview
    private var processReader: PerformanceReader?

    func setProcessMode(_ mode: ProcessMode) {
        guard !stopped, selectedSection == .processes, processMode != mode else { return }
        processMode = mode
        guard pageIsLive, let reader = processReader else { return }
        // Keep CPU baselines when changing tabs. Only restart this sampler,
        // leaving chart jobs, hardware reports and the selected row alone.
        monitoringTask?.cancel()
        startActivitySampling(.processes, reader: reader, interval: MonitoringRefreshPolicy.processes)
    }
    @Published private(set) var swapHistory = SwapHistory(window: .saved())

    func selectSwapWindow(_ window: SwapWindow) {
        swapHistory.select(window, at: Date())
        window.save(in: chartPreferences.defaults)
    }

    @Published var memoryPressureHistory = MemoryPressureHistory()
    @Published var systemIdentity = SystemIdentity()
    @Published private(set) var systemRuntime = SystemRuntime()
    let systemReports = SystemReportStore()
    private var reportSubscription: AnyCancellable?
    @Published private(set) var systemDetails = SystemDetails()
    @Published private(set) var systemDetailsLoading = false
    private var systemDetailsTask: Task<Void, Never>?
    private var systemDetailsJob: SystemCommand?
    @Published private(set) var monitoringActive = false
    private var monitoringTask: Task<Void, Never>?
    @Published var system = SystemSnapshot()
    @Published var battery = BatterySnapshot()
    @Published var menuPower: LivePowerSnapshot?
    @Published private(set) var sampledPower: LivePowerSnapshot?
    var freshHelperPower: LivePowerSnapshot? {
        advancedSensorsActive ? advanced.livePower.fresh() : nil
    }
    @Published var storage = StorageSnapshot()
    @Published var network = NetworkSnapshot()
    @Published var advanced = AdvancedSnapshot()
    @Published private(set) var ambientLight = AmbientLightReading()
    @Published var trackpadTouches: [TrackpadTouch] = []
    @Published var trackpadDetails = TrackpadDetails()
    @Published var trackpadAvailable = false {
        didSet { if oldValue != trackpadAvailable { startRefreshing() } }
    }
    @Published private(set) var expandedTemperatureGroups = Set<String>()
    private var lastMotionTimestamp: Double?
    @Published var targetIMUSampleRate = 100 {
        didSet {
            writeAdvancedConfiguration()
        }
    }
    @Published var isAuthorizing = false {
        didSet { if oldValue != isAuthorizing { startRefreshing() } }
    }
    @Published private(set) var isConnectingAdvancedSensors = false {
        didSet { if oldValue != isConnectingAdvancedSensors { startRefreshing() } }
    }
    @Published var authorizationMessage: String?
    @Published var isMagicAnglePresented = false {
        didSet {
            if oldValue != isMagicAnglePresented { navigation.isMagicAnglePresented = isMagicAnglePresented }
        }
    }
    @Published private(set) var advancedSensorsActive = false {
        didSet {
            if oldValue != advancedSensorsActive {
                startRefreshing()
                if chartPreferences[.vibration].enabled { refreshChartJobs() }
            }
        }
    }
    let launchMottoIndex = ComputerMottos.randomIndex()

    var launchMotto: String {
        ComputerMottos.motto(
            at: launchMottoIndex,
            language: AppLocalization.language
        )
    }

    var advancedAccessPending: Bool {
        isAuthorizing || isConnectingAdvancedSensors
    }

    var advancedAccessButtonTitle: String {
        if isAuthorizing {
            return "等待系统授权…"
        }
        if isConnectingAdvancedSensors {
            return "正在连接传感器…"
        }
        return "启用隐藏传感器 🤫"
    }

    var displayedTrackpadTouches: [TrackpadTouch] {
        trackpadTouches
    }

    private var refreshTask: Task<Void, Never>?
    private var stopped = false
    private var hardwareStatusTask: Task<Void, Never>?
    private var hardwareStatusJob: SystemCommand?
    private var magicAngleCandidateStartedAt: Date?
    private var magicAngleArmed = true
    private var applicationIsActive = true
    @Published private(set) var windowIsVisible = true
    // The user can watch a dashboard while working in another app.
    // Keep touch and motion capture opt-in when the app loses focus.
    private var pageIsLive: Bool {
        guard windowIsVisible else { return false }
        if applicationIsActive { return true }
        switch selectedSection {
        case .trackpad: return chartPreferences[.trackpad].enabled
        case .motion: return chartPreferences[.vibration].enabled
        default: return true
        }
    }
    private let locationManager = CLLocationManager()
    private var pageIsScrolling = false
    private var temperatureDiscoveryStartedAt: Date?
    private var advancedSnapshotStaleSince: Date?
    private var advancedConnectionStartedAt: Date?
    private var lastAdvancedSnapshotModificationDate: Date?
    private var lastAdvancedSnapshot: AdvancedSnapshot?
    private var hasUnpublishedSnapshot = false
    private var lastSystemRefresh = Date.distantPast
    private var lastDiskUsageRefresh = Date.distantPast
    private var lastBatteryRefresh = Date.distantPast
    private var lastBatteryMediumRefresh = Date.distantPast
    private var lastBatterySlowRefresh = Date.distantPast
    private var magSafeFirmwareTask: Task<Void, Never>?
    private var magSafeFirmwareJob: MagSafeFirmwareJob?
    private var magSafeFirmwareRequest: MagSafeFirmwareRequest?
    private var lastMagSafeFirmwareAttempt = Date.distantPast
    private var lastAdvancedStatusRefresh = Date.distantPast
    private var storageMetadataLoaded = false
    private var lastNetworkPortRefresh = Date.distantPast
    private var forceNetworkPortRefresh = false
    private let batteryLiveRefreshInterval: TimeInterval = 0.5
    private let batteryMediumRefreshInterval: TimeInterval = 2
    private let batterySlowRefreshInterval: TimeInterval = 300
    private let advancedDirectory: URL
    private let advancedOutputURL: URL
    private let advancedStopURL: URL
    private let advancedLogURL: URL
    private let advancedConfigURL: URL

    private let probeDirectory: URL?
    let powerProbe: PowerProbeSampler
    init(defaults: UserDefaults = .standard, sensorDirectory: URL? = nil, probeDirectory: URL? = Bundle.main.resourceURL) {
        self.probeDirectory = probeDirectory
        let probe = probeDirectory?.appendingPathComponent("LivePowerProbe")
        powerProbe = PowerProbeSampler { LivePowerSnapshot.probe(at: probe) }
        chartPreferences = ChartPreferences(defaults: defaults)
        chartSeries = Dictionary(uniqueKeysWithValues: ChartID.allCases.map { ($0, TrendSeries($0, defaults: defaults)) })
        let directory = sensorDirectory ?? URL(
            fileURLWithPath: "/tmp/MacUnseenForma-\(getuid())",
            isDirectory: true
        )
        advancedDirectory = directory
        advancedOutputURL = directory.appendingPathComponent("advanced.json")
        advancedStopURL = directory.appendingPathComponent("stop")
        advancedLogURL = directory.appendingPathComponent("helper.log")
        advancedConfigURL = directory.appendingPathComponent("config.json")
        super.init()
        locationManager.delegate = self
        swapHistory = SwapHistory(window: .saved(in: defaults))
        swapHistory.setLimit(chartPreferences.pointLimit, at: Date())
        memoryPressureHistory.configure(window: chartPreferences.lastWindow, pointLimit: chartPreferences.pointLimit, at: Date())
        chartPreferences.onRetention = { [weak self] window, limit in
            guard let self else { return }
            let now = Date()
            for history in self.chartSeries.values {
                if let window { history.select(window, at: now) }
                history.setLimit(limit, at: now)
            }
            if let window { self.swapHistory.select(window, at: now) }
            self.swapHistory.setLimit(limit, at: now)
            self.memoryPressureHistory.configure(window: window, pointLimit: limit, at: now)
        }
        chartPreferences.onChange = { [weak self] in
            guard let self, !stopped else { return }
            if !applicationIsActive && windowIsVisible && (selectedSection == .trackpad || selectedSection == .motion) {
                updateActivity()
                return
            }
            configureTrackpadForSelectedSection()
            writeAdvancedConfiguration()
            refreshChartJobs()
        }
        configureTrackpadForSelectedSection()

        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        writeAdvancedConfiguration()
        systemIdentity = SystemIdentityReader.read()
        system = SystemReader.readSystem()
        lastSystemRefresh = Date()
        lastDiskUsageRefresh = Date()
        battery = SystemReader.readBattery()
        reportSubscription = systemReports.$reports.sink { [weak self] reports in
            guard let self else { return }
            let health = reports["SPPowerDataType"]?.batteryHealthPercentage
            if self.battery.healthPercentage != health { self.battery.healthPercentage = health }
        }
        lastBatteryMediumRefresh = Date()
        lastBatterySlowRefresh = Date()
        readAdvancedSnapshot(publishData: true)
        startRefreshing()
        restartMonitoring()
    }

    func startAdvancedSensors() {
        guard !advancedAccessPending else {
            return
        }
        guard let helper = Bundle.main.url(
            forResource: "advanced_sensor_helper",
            withExtension: "py"
        ),
        let ismc = Bundle.main.url(forResource: "iSMC", withExtension: nil),
        let fanProbe = Bundle.main.url(
            forResource: "FanSpeedProbe",
            withExtension: nil
        ),
        let powerProbe = Bundle.main.url(
            forResource: "LivePowerProbe",
            withExtension: nil
        ),
        let smartctl = Bundle.main.url(forResource: "smartctl", withExtension: nil)
        else {
            authorizationMessage = "应用资源不完整，请重新构建应用。"
            return
        }

        try? FileManager.default.removeItem(at: advancedStopURL)
        if !advancedSensorsActive {
            try? FileManager.default.removeItem(at: advancedOutputURL)
        }
        lastAdvancedSnapshotModificationDate = nil
        lastAdvancedSnapshot = nil
        hasUnpublishedSnapshot = false
        isAuthorizing = true
        isConnectingAdvancedSensors = false
        advancedConnectionStartedAt = nil
        authorizationMessage = "等待管理员授权…"

        let outputPath = advancedOutputURL.path
        let stopPath = advancedStopURL.path
        let logPath = advancedLogURL.path
        let configPath = advancedConfigURL.path
        let helperPath = helper.path
        let ismcPath = ismc.path
        let fanProbePath = fanProbe.path
        let powerProbePath = powerProbe.path
        let smartctlPath = smartctl.path
        guard let pythonPath = Self.resolvePythonInterpreter() else {
            isAuthorizing = false
            authorizationMessage = "未找到可运行的 Python 3。请安装 python.org 或 Homebrew Python；系统 /usr/bin/python3 在未安装开发工具时不能运行高级传感器。"
            return
        }

        Task {
            let launchResult = await Task.detached(priority: .userInitiated) {
                Self.launchPrivilegedHelper(
                    pythonPath: pythonPath,
                    helperPath: helperPath,
                    ismcPath: ismcPath,
                    fanProbePath: fanProbePath,
                    powerProbePath: powerProbePath,
                    smartctlPath: smartctlPath,
                    outputPath: outputPath,
                    stopPath: stopPath,
                    logPath: logPath,
                    configPath: configPath
                )
            }.value
            isAuthorizing = false
            authorizationMessage = launchResult.message
            if launchResult.success {
                isConnectingAdvancedSensors = true
                advancedConnectionStartedAt = Date()
                advanced.status = "正在连接"
                readAdvancedSnapshot(publishData: true)
            } else {
                isConnectingAdvancedSensors = false
                advancedConnectionStartedAt = nil
            }
        }
    }

    private func stopAdvancedSensors() {
        let data = Data("stop".utf8)
        FileManager.default.createFile(
            atPath: advancedStopURL.path,
            contents: data
        )
        isAuthorizing = false
        isConnectingAdvancedSensors = false
        advancedConnectionStartedAt = nil
        advancedSensorsActive = false
    }

    func dismissMagicAngle() {
        isMagicAnglePresented = false
    }

    func setAppActive(_ active: Bool) {
        setDashboardState(visible: windowIsVisible, active: active)
    }

    func setWindowVisible(_ visible: Bool) {
        setDashboardState(visible: visible, active: applicationIsActive)
    }

    // Apply both flags before deciding whether to start any high-rate input.
    func setDashboardState(visible: Bool, active: Bool) {
        guard !stopped, windowIsVisible != visible || applicationIsActive != active else { return }
        let wasLive = pageIsLive
        applicationIsActive = active
        if windowIsVisible != visible { windowIsVisible = visible }
        if !active || !visible {
            // A scroll may lose its final idle event when another app gets focus.
            pageIsScrolling = false
            magicAngleCandidateStartedAt = nil
        }
        if wasLive != pageIsLive { updateActivity() }
    }

    private func updateActivity() {
        guard !stopped else { return }
        pageIsScrolling = false
        restartMonitoring()
        advancedSnapshotStaleSince = nil
        writeAdvancedConfiguration()
        configureTrackpadForSelectedSection()
        restartHardwareStatusRefreshing()
        if pageIsLive { refreshSelectedSection(force: true) }
        startRefreshing()
    }

    func setTemperatureGroup(_ id: String, expanded: Bool) {
        if expanded {
            expandedTemperatureGroups.insert(id)
        } else {
            expandedTemperatureGroups.remove(id)
        }
    }

    func isTemperatureGroupExpanded(_ id: String) -> Bool {
        expandedTemperatureGroups.contains(id)
    }

    func setPageScrolling(_ scrolling: Bool) {
        guard pageIsScrolling != scrolling else {
            return
        }
        pageIsScrolling = scrolling
        if scrolling, selectedSection == .trackpad {
            trackpadTouches = []
        }
    }

    private func requestNetworkLocationAccessIfNeeded() {
        guard CLLocationManager.locationServicesEnabled(),
              locationManager.authorizationStatus == .notDetermined else {
            return
        }
        locationManager.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(
        _ manager: CLLocationManager
    ) {
        guard selectedSection == .network else {
            return
        }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            restartHardwareStatusRefreshing()
        default:
            break
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        for task in chartTasks.values { task.cancel() }
        chartTasks.removeAll()
        for stream in streams.values { stream.task?.cancel() }
        streams.removeAll()
        setBackgroundActivity(false)
        cancelMagSafeFirmware()
        systemReports.setActive(false)
        cancelSystemDetails()
        monitoringTask?.cancel()
        monitoringTask = nil
        processReader = nil
        refreshTask?.cancel()
        refreshTask = nil
        cancelHardwareStatus()
        stopTrackpad()
        stopAdvancedSensors()
    }

    private func configureTrackpadForSelectedSection() {
        let foreground = pageIsLive && selectedSection == .trackpad
        if !foreground && !trackpadTouches.isEmpty { trackpadTouches = [] }
        guard !stopped, foreground || chartPreferences[.trackpad].enabled else {
            stopTrackpad()
            return
        }
        if !trackpadDetails.running { startTrackpad() }
    }

    private func startTrackpad() {
        trackpadAvailable = SLTrackpadIsAvailable() != 0
        if trackpadAvailable {
            _ = SLTrackpadStart()
            updateTrackpadInfo()
        }
    }

    private func stopTrackpad() {
        guard trackpadDetails.running || !trackpadTouches.isEmpty else {
            return
        }
        SLTrackpadStop()
        trackpadTouches = []
        trackpadDetails.running = false
    }

    func refreshSystemInformation() {
        systemIdentity = SystemIdentityReader.read()
        system = SystemReader.readSystem()
        lastSystemRefresh = Date()
        lastDiskUsageRefresh = Date()
        if selectedSection == .battery {
            battery = SystemReader.readBattery(preserving: battery)
            refreshMagSafeFirmware(force: true)
            let refreshedAt = Date()
            lastBatteryRefresh = refreshedAt
            lastBatteryMediumRefresh = refreshedAt
            lastBatterySlowRefresh = refreshedAt
        }
        if selectedSection == .ports {
            forceNetworkPortRefresh = true
            restartHardwareStatusRefreshing()
        }
        if selectedSection == .storage { restartHardwareStatusRefreshing(forceStorage: true) }
        if selectedSection == .systemInfo { loadSystemDetails(force: true) }
        systemReports.refreshRequested()
    }

    private func cancelMagSafeFirmware() {
        // An interrupted attempt can be retried when the page becomes active.
        if magSafeFirmwareJob != nil { lastMagSafeFirmwareAttempt = .distantPast }
        magSafeFirmwareJob?.cancel()
        magSafeFirmwareJob = nil
        magSafeFirmwareTask?.cancel()
        magSafeFirmwareTask = nil
    }

    private func refreshMagSafeFirmware(force: Bool = false) {
        guard pageIsLive, selectedSection == .battery,
              let request = battery.magSafe?.firmwareRequest else {
            cancelMagSafeFirmware()
            magSafeFirmwareRequest = nil
            return
        }
        if force || request != magSafeFirmwareRequest {
            cancelMagSafeFirmware()
            magSafeFirmwareRequest = request
            lastMagSafeFirmwareAttempt = .distantPast
        }
        guard magSafeFirmwareJob == nil,
              Date().timeIntervalSince(lastMagSafeFirmwareAttempt) >= batterySlowRefreshInterval else { return }
        lastMagSafeFirmwareAttempt = Date()
        let job = MagSafeFirmwareJob()
        magSafeFirmwareJob = job
        magSafeFirmwareTask = Task { [weak self] in
            let firmware = await Task.detached(priority: .utility) { job.run(for: request) }.value
            guard let self, !Task.isCancelled, self.magSafeFirmwareJob === job else { return }
            self.magSafeFirmwareJob = nil
            self.magSafeFirmwareTask = nil
            guard self.pageIsLive, self.selectedSection == .battery,
                  self.battery.magSafe?.firmwareRequest == request else { return }
            // Recheck the physical connection after the diagnostic, so a cable
            // swapped while it ran cannot receive the old cable's version.
            var current = MagSafeReader.read(preserving: nil, refreshMetadata: true)
            if current?.firmwareRequest == request { current?.cableFirmware = firmware }
            self.battery.magSafe = current
        }
    }

    private func cancelSystemDetails() {
        systemDetailsJob?.cancel()
        systemDetailsJob = nil
        systemDetailsTask?.cancel()
        systemDetailsTask = nil
        if systemDetailsLoading { systemDetailsLoading = false }
    }

    private func loadSystemDetails(force: Bool = false) {
        guard !systemDetailsLoading, force || systemDetails.sampledAt == nil else { return }
        systemDetailsLoading = true
        let job = SystemCommand()
        systemDetailsJob = job
        systemDetailsTask = Task { [weak self] in
            let details = await Task.detached(priority: .utility) { SystemDetailsReader.read(using: job) }.value
            guard let self, !Task.isCancelled, self.systemDetailsJob === job else { return }
            self.systemDetails = details
            self.systemDetailsLoading = false
            self.systemDetailsTask = nil
            self.systemDetailsJob = nil
            if let name = details.modelName { self.system.modelName = name }
        }
    }

    let chartPreferences: ChartPreferences
    private let chartSeries: [ChartID: TrendSeries]
    private var chartTasks: [ChartJob: Task<Void, Never>] = [:]
    func series(_ chart: ChartID) -> TrendSeries { chartSeries[chart]! }

    private var streams: [PerformanceMetric: PerformanceStream] = [:]
    private var backgroundActivity: NSObjectProtocol?

    private func setBackgroundActivity(_ active: Bool) {
        if active, backgroundActivity == nil {
            backgroundActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Record enabled monitoring charts")
        } else if !active, let token = backgroundActivity {
            ProcessInfo.processInfo.endActivity(token)
            backgroundActivity = nil
        }
    }

    private func configurePerformance(_ plans: [PerformanceMetric: PerformancePlan]) {
        for metric in Set(streams.keys).subtracting(plans.keys) {
            streams.removeValue(forKey: metric)?.task?.cancel()
        }
        for (metric, plan) in plans where streams[metric]?.plan != plan {
            let stream = streams[metric] ?? PerformanceStream()
            streams[metric] = stream
            stream.configure(plan)
            stream.task = Task(priority: .utility) { [weak self, weak stream] in
                while !Task.isCancelled, let stream {
                    do { try await Task.sleep(until: stream.nextRead, clock: .continuous) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    let start = ContinuousClock.now
                    let sample = await stream.reader.sample(including: [metric], cadence: stream.interval)
                    guard !Task.isCancelled, let self else { return }
                    self.performance.merge(sample, for: metric)
                    for (chart, seconds) in stream.received(sample, at: start) {
                        self.recordPerformance(sample, for: chart, cadence: seconds)
                    }
                }
            }
        }
    }

    private func refreshChartJobs() {
        guard !stopped else { return }
        let page = pageIsLive ? (selectedSection ?? .overview) : nil
        var allJobs = ChartJob.plan(page: page, settings: chartPreferences.settings, foregroundSeconds: chartPreferences.foregroundSeconds)
        // An opted-in source with no device or helper cannot produce samples.
        // Don't hold an activity token or wake periodically just to return early.
        if !advancedSensorsActive { allJobs = allJobs.filter { $0.id != .vibration } }
        if !trackpadDetails.running { allJobs = allJobs.filter { $0.id != .trackpad } }
        setBackgroundActivity(!pageIsLive && !allJobs.isEmpty)
        configurePerformance(PerformancePlan.make(page: page, jobs: allJobs, foreground: chartPreferences.foregroundSeconds))
        let plan = allJobs.filter { $0.id.metric == nil }
        for key in Set(chartTasks.keys).subtracting(plan) {
            chartTasks.removeValue(forKey: key)?.cancel()
        }
        let now = Date()
        for history in chartSeries.values { history.trim(at: now) }
        for job in plan where chartTasks[job] == nil {
            chartTasks[job] = Task(priority: .utility) { [weak self] in
                let components = job.id == .power ? await self?.powerProbe.componentReader() : nil
                var deadlines = job.temperatureIntervals.mapValues { _ in ContinuousClock.now }
                while !Task.isCancelled, let self {
                    let start = ContinuousClock.now
                    var next = start + .seconds(job.seconds)
                    if !deadlines.isEmpty {
                        // All seven groups share one sensor sweep, even with different intervals.
                        let due = deadlines.filter { $0.value <= start + .milliseconds(100) }.keys
                        let metrics = await self.readChartTemperatures()
                        guard !Task.isCancelled else { return }
                        let peaks = ChartSensors.temperaturePeaks(metrics)
                        if self.advancedSensorsActive && !(self.pageIsLive && self.selectedSection == .temperature) {
                            let groups = Set(due.compactMap(\.temperatureGroup))
                            let retained = (self.advanced.telemetry["Temperature"] ?? []).filter {
                                !groups.contains(temperatureCategory(for: $0.name))
                            }
                            self.advanced.telemetry["Temperature"] = retained + metrics.filter {
                                groups.contains(temperatureCategory(for: $0.name))
                            }
                        }
                        let date = Date()
                        for key in due {
                            guard let interval = job.temperatureIntervals[key], let group = key.temperatureGroup else { continue }
                            self.series(key).append([peaks[group]], at: date, cadence: interval)
                            deadlines[key] = start + .seconds(interval)
                        }
                        next = deadlines.values.min() ?? next
                    } else {
                        await self.recordSensor(job, components: components)
                    }
                    do { try await Task.sleep(until: max(next, .now + .milliseconds(100)), clock: .continuous) }
                    catch { return }
                }
            }
        }
    }

    private func recordPerformance(_ value: PerformanceReading, for chart: ChartID, cadence: Int = 1) {
        guard let date = value.sampledAt else { return }
        let values: [Double?]
        switch chart {
        case .cpu: values = [value.cpu]
        case .memory: values = [value.memory.used]
        case .gpu:
            let gpu = value.gpus.first
            values = [gpu?.utilization, gpu?.renderer, gpu?.tiler]
        case .disk: values = [value.diskRead, value.diskWrite]
        case .network: values = [value.networkReceive, value.networkSend]
        case .pressure:
            memoryPressureHistory.append(rawLevel: value.memory.pressure, percent: value.memory.pressurePercent,
                                         at: date, cadence: cadence)
            return
        case .swap:
            swapHistory.append(value.memory, at: date, cadence: cadence)
            return
        default: return
        }
        series(chart).append(values, at: date, cadence: cadence)
    }

    private func readChartTemperatures() async -> [Metric] {
        if pageIsLive, selectedSection == .temperature, advancedSensorsActive,
           let date = advanced.collectorTimestamps["temperature"], Date().timeIntervalSince(date) < 2,
           let metrics = advanced.telemetry["Temperature"], !metrics.isEmpty {
            return metrics
        }
        let probe = probeDirectory?.appendingPathComponent("iSMC")
        return await Task.detached(priority: .utility) { ChartSensors.temperatures(probe: probe) }.value
    }

    private func recordSensor(_ job: ChartJob, components: ComponentPowerReader?) async {
        let values: [Double?]
        switch job.id {
        case .power:
            let breakdown = await components?.sample(cadence: job.seconds) ?? []
            guard !Task.isCancelled else { return }
            let power: LivePowerSnapshot?
            if let helper = freshHelperPower, helper.systemPower != nil { power = helper }
            else { power = await powerProbe.sample() }
            guard !Task.isCancelled else { return }
            // Only BatteryView displays a separate live label. The overview
            // observes the chart directly, even when its window loses focus.
            if pageIsLive, selectedSection == .battery, sampledPower != power { sampledPower = power }
            values = ChartSensors.power(power) + breakdown
        case .angle:
            if pageIsLive, selectedSection == .environment, advancedSensorsActive,
               let angle = advanced.environment.lidAngle, let date = advanced.collectorTimestamps["lidAngle"],
               Date().timeIntervalSince(date) < 2 { values = [angle] }
            else {
                let angle = await Task.detached(priority: .utility) { MenuSampler.readLidAngle() }.value
                guard !Task.isCancelled else { return }
                let degrees = angle.map(Double.init)
                if !pageIsLive || selectedSection != .environment {
                    advanced.environment.lidAngle = degrees
                }
                values = [degrees]
            }
        case .trackpad:
            guard trackpadDetails.running else { return }
            var raw = [SLTouchPoint](repeating: SLTouchPoint(), count: Int(SL_MAX_TOUCHES))
            let count = raw.withUnsafeMutableBufferPointer { SLTrackpadCopyTouches($0.baseAddress, Int32($0.count)) }
            guard count >= 0 else { return }
            values = [raw.prefix(Int(count)).lazy.map { Double($0.pressure) }.max() ?? 0]
        case .vibration:
            guard advancedSensorsActive else { return }
            let url = advancedOutputURL
            let motion = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url), let snapshot = AdvancedSnapshotParser.parse(data),
                      snapshot.status == "running", let date = snapshot.timestamp, Date().timeIntervalSince(date) < 4
                else { return MotionReading() }
                return snapshot.motion
            }.value
            if !Task.isCancelled, let timestamp = motion.accelerometer?.timestamp, timestamp != lastMotionTimestamp {
                lastMotionTimestamp = timestamp
                advanced.motion.vibrationRMS = motion.vibrationRMS
                series(.vibration).append([motion.vibrationRMS], at: Date(), cadence: job.seconds)
            }
            return
        default: return
        }
        guard !Task.isCancelled else { return }
        series(job.id).append(values, at: Date(), cadence: job.seconds)
    }

    private func restartMonitoring() {
        refreshChartJobs()
        if !pageIsLive || selectedSection != .battery { cancelMagSafeFirmware() }
        if !pageIsLive || selectedSection != .systemInfo { cancelSystemDetails() }
        monitoringTask?.cancel()
        monitoringTask = nil
        processReader = nil
        monitoringActive = !streams.isEmpty
        if !chartPreferences[.pressure].enabled { memoryPressureHistory.pause() }
        // Drop expired samples before displaying a resumed chart, without a background timer.
        swapHistory.trim(at: Date())
        memoryPressureHistory.trim(at: Date())
        let section = selectedSection ?? .overview
        systemReports.show(section: section, active: pageIsLive)
        if section != .environment, ambientLight != AmbientLightReading() {
            ambientLight = AmbientLightReading()
        }
        if section == .battery, pageIsLive { systemReports.request("SPPowerDataType", persistent: true) }
        if section == .systemInfo, pageIsLive { loadSystemDetails() }
        guard let interval = MonitoringRefreshPolicy.interval(for: section, active: pageIsLive) else { return }
        monitoringActive = true
        if section == .environment {
            monitoringTask = Task(priority: .utility) { [weak self] in
                let reader = AmbientLightReader()
                while !Task.isCancelled {
                    let reading = await reader.sample()
                    guard let self, !Task.isCancelled, self.pageIsLive, self.selectedSection == section else { return }
                    if self.ambientLight != reading { self.ambientLight = reading }
                    do { try await Task.sleep(for: .seconds(interval)) }
                    catch { return }
                }
            }
            return
        }
        // Dashboard readings already flow through the source streams above.
        guard section == .processes || section == .systemInfo else { return }
        let reader = PerformanceReader()
        if section == .processes {
            processSnapshot = ProcessSnapshot()
            processReader = reader
        }
        startActivitySampling(section, reader: reader, interval: interval)
    }

    private func startActivitySampling(_ section: DashboardSection, reader: PerformanceReader, interval: TimeInterval) {
        let mode = processMode
        monitoringTask = Task(priority: .utility) { [weak self] in
            // Even if a short-lived intermediate tab never sampled, a new
            // network session needs a fresh baseline.
            var resetNetwork = mode == .network
            let period = Duration.seconds(interval)
            var next = ContinuousClock.now
            while !Task.isCancelled {
                if section == .systemInfo {
                    let value = await reader.sampleSystemRuntime()
                    guard let self, !Task.isCancelled, self.pageIsLive,
                          self.selectedSection == section else { return }
                    self.systemRuntime = value
                } else {
                    let value = await reader.sampleProcesses(mode: mode, resetNetwork: resetNetwork)
                    resetNetwork = false
                    guard let self, !Task.isCancelled, self.pageIsLive,
                          self.selectedSection == section else { return }
                    self.processSnapshot = value
                }
                // Anchor ticks to their deadlines, not the end of each read.
                // Skip missed intervals after sleep instead of polling in bursts.
                next += period
                let now = ContinuousClock.now
                if next <= now { next = now + period }
                do { try await Task.sleep(until: next, clock: .continuous) }
                catch { return }
            }
        }
    }

    private func startRefreshing() {
        refreshTask?.cancel()
        refreshTask = nil
        guard !stopped,
              let interval = MonitoringRefreshPolicy.sensorInterval(
                for: selectedSection ?? .overview, active: pageIsLive,
                advancedActive: advancedSensorsActive, advancedPending: advancedAccessPending,
                trackpadAvailable: trackpadAvailable
              ) else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                // Page and activity changes already perform an immediate read.
                // Sleep first so status transitions can safely reschedule this loop.
                do { try await Task.sleep(for: .seconds(interval)) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                if pageIsLive {
                    refreshSelectedSection()
                } else if Date().timeIntervalSince(lastAdvancedStatusRefresh) >= 2 {
                    readAdvancedSnapshot(publishData: false)
                }
            }
        }
    }

    private func cancelHardwareStatus() {
        hardwareStatusJob?.cancel()
        hardwareStatusJob = nil
        hardwareStatusTask?.cancel()
        hardwareStatusTask = nil
    }

    private func restartHardwareStatusRefreshing(forceStorage: Bool = false) {
        cancelHardwareStatus()
        guard !stopped, pageIsLive,
              selectedSection == .storage || selectedSection == .network || selectedSection == .ports else {
            return
        }
        let section = selectedSection
        let includeStorageMetadata = forceStorage || !storageMetadataLoaded
        hardwareStatusTask = Task { [weak self] in
            var shouldIncludeStorageMetadata = includeStorageMetadata
            while !Task.isCancelled {
                guard let self else { return }
                let job = SystemCommand()
                self.hardwareStatusJob = job
                if section == .storage {
                    let includeMetadata = shouldIncludeStorageMetadata
                    let previous = includeMetadata ? StorageSnapshot() : storage
                    let smartctl = probeDirectory?.appendingPathComponent("smartctl")
                    let value = await Task.detached(priority: .utility) {
                        HardwareStatusReader.readStorage(
                            includeDeviceMetadata: includeMetadata, previous: previous,
                            smartctl: smartctl, command: job
                        )
                    }.value
                    guard !Task.isCancelled, self.hardwareStatusJob === job,
                          self.selectedSection == .storage else {
                        return
                    }
                    let neededFallback = storage.needsSMARTFallback
                    storage = value
                    if neededFallback != storage.needsSMARTFallback {
                        writeAdvancedConfiguration()
                    }
                    storageMetadataLoaded = true
                    shouldIncludeStorageMetadata = false
                } else {
                    let includePorts = section == .ports && (forceNetworkPortRefresh
                        || Date().timeIntervalSince(lastNetworkPortRefresh) >= 30)
                    let previous = network
                    let value = await Task.detached(priority: .utility) {
                        HardwareStatusReader.readNetwork(
                            preserving: previous,
                            includePorts: includePorts, command: job
                        )
                    }.value
                    guard !Task.isCancelled, self.hardwareStatusJob === job,
                          selectedSection == section else {
                        return
                    }
                    network = value
                    if includePorts {
                        lastNetworkPortRefresh = Date()
                        forceNetworkPortRefresh = false
                    }
                }
                guard !Task.isCancelled else {
                    return
                }
                self.hardwareStatusJob = nil
                if section == .ports {
                    // Poll the USB-C registry only. Run system_profiler on changes
                    // or at the normal 30 s interval, never for each poll.
                    let previous = network.cables
                    for _ in 0..<15 {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled else { return }
                        let current = await Task.detached(priority: .utility) { HardwareStatusReader.connectedCables() }.value
                        guard !Task.isCancelled else { return }
                        if current != previous {
                            forceNetworkPortRefresh = true
                            break
                        }
                    }
                } else {
                    try? await Task.sleep(for: .seconds(section == .network ? 5 : 60))
                }
            }
        }
    }

    private func refreshSelectedSection(force: Bool = false) {
        let section = selectedSection ?? .overview
        let now = Date()
        if pageIsScrolling && section != .battery {
            if now.timeIntervalSince(lastAdvancedStatusRefresh) >= 2 {
                readAdvancedSnapshot(publishData: false)
            }
            return
        }
        var readAdvanced = false
        switch section {
        case .overview, .performance:
            if force || now.timeIntervalSince(lastSystemRefresh) >= MonitoringRefreshPolicy.systemSummary {
                let includeDiskUsage = now.timeIntervalSince(
                    lastDiskUsageRefresh
                ) >= MonitoringRefreshPolicy.systemSummary
                system = SystemReader.readSystem(
                    preserving: system,
                    includeStatic: false,
                    includeDiskUsage: includeDiskUsage
                )
                lastSystemRefresh = now
                if includeDiskUsage {
                    lastDiskUsageRefresh = now
                }
            }
            readAdvancedSnapshot(publishData: true)
            readAdvanced = true
        case .motion:
            readAdvancedSnapshot(publishData: true)
            readAdvanced = true
            if advancedSensorsActive, let timestamp = advanced.motion.accelerometer?.timestamp,
               timestamp != lastMotionTimestamp {
                lastMotionTimestamp = timestamp
                recordFastSensor(.vibration, value: advanced.motion.vibrationRMS, at: now)
            }
        case .environment:
            readAdvancedSnapshot(publishData: true)
            readAdvanced = true
        case .trackpad:
            if trackpadDetails.running, readTrackpadTouches() {
                recordFastSensor(.trackpad, value: trackpadTouches.map(\.pressure).max() ?? 0, at: now)
            }
        case .temperature, .fans, .storage:
            readAdvancedSnapshot(publishData: true)
            readAdvanced = true
        case .battery:
            if let report = systemReports.reports["SPPowerDataType"],
               now.timeIntervalSince(report.sampledAt) >= batterySlowRefreshInterval {
                systemReports.refresh("SPPowerDataType")
            }
            if force
                || now.timeIntervalSince(lastBatteryRefresh)
                    >= batteryLiveRefreshInterval {
                let includeSlow = now.timeIntervalSince(
                    lastBatterySlowRefresh
                ) >= batterySlowRefreshInterval
                let includeMedium = includeSlow || now.timeIntervalSince(
                    lastBatteryMediumRefresh
                ) >= batteryMediumRefreshInterval
                battery = SystemReader.readBattery(
                    preserving: battery,
                    includeStatic: false,
                    includeMedium: includeMedium,
                    includeSlow: includeSlow
                )
                lastBatteryRefresh = now
                if includeMedium {
                    lastBatteryMediumRefresh = now
                }
                if includeSlow {
                    lastBatterySlowRefresh = now
                }
            }
            refreshMagSafeFirmware()
            readAdvancedSnapshot(publishData: true)
            readAdvanced = true
        case .power, .network, .ports, .processes, .systemInfo, .about, .support:
            break
        }
        if !readAdvanced,
           now.timeIntervalSince(lastAdvancedStatusRefresh) >= 2 {
            readAdvancedSnapshot(publishData: false)
        }
    }

    private func recordFastSensor(_ chart: ChartID, value: Double, at date: Date) {
        let cadence = chartPreferences.foregroundSeconds
        let history = series(chart)
        if cadence > 0, let last = history.points.last?.date, date >= last,
           date.timeIntervalSince(last) < Double(cadence) - 0.03 { return }
        history.append([value], at: date, cadence: cadence)
    }

    private func readAdvancedSnapshot(publishData: Bool) {
        let modificationDate = try? advancedOutputURL.resourceValues(
            forKeys: [.contentModificationDateKey]
        ).contentModificationDate
        lastAdvancedStatusRefresh = Date()
        if modificationDate != lastAdvancedSnapshotModificationDate,
           let data = try? Data(contentsOf: advancedOutputURL),
           let snapshot = AdvancedSnapshotParser.parse(data) {
            lastAdvancedSnapshotModificationDate = modificationDate
            lastAdvancedSnapshot = snapshot
            hasUnpublishedSnapshot = true
        }
        // A status-only check while covered or scrolling must not consume the
        // newest data before the dashboard resumes. Decode each file just once.
        updateAdvancedAvailability(timestamp: lastAdvancedSnapshot?.timestamp, status: lastAdvancedSnapshot?.status)
        guard publishData, hasUnpublishedSnapshot, let snapshot = lastAdvancedSnapshot else { return }
        hasUnpublishedSnapshot = false

        var updated = advanced
        updated.status = snapshot.status
        updated.timestamp = snapshot.timestamp
        updated.collectorTimestamps = snapshot.collectorTimestamps
        updated.collectorErrors = snapshot.collectorErrors
        updated.capabilities = snapshot.capabilities
        updated.errors = snapshot.errors
        switch selectedSection ?? .overview {
        case .overview:
            updated.telemetry["Power"] = snapshot.telemetry["Power"]
        case .battery:
            updated.telemetry["Power"] = snapshot.telemetry["Power"]
            updated.livePower = snapshot.livePower
        case .motion:
            updated.motion = snapshot.motion
        case .environment:
            updated.environment = snapshot.environment
            updateMagicAngle(snapshot.environment.lidAngle)
        case .temperature:
            updateTemperatureTelemetry(from: snapshot, in: &updated)
        case .fans:
            updated.telemetry["Fans"] = snapshot.telemetry["Fans"]
        case .storage:
            updated.storageSMART = snapshot.storageSMART
        case .power, .trackpad, .network, .ports, .performance, .processes, .systemInfo, .about, .support:
            break
        }
        if updated != advanced {
            advanced = updated
        }
    }

    private func updateAdvancedAvailability(
        timestamp: Date?,
        status: String?
    ) {
        guard let timestamp, status == "running" else {
            if status == "stopped" || status == "error" {
                if advancedSensorsActive { advancedSensorsActive = false }
                if isConnectingAdvancedSensors { isConnectingAdvancedSensors = false }
                advancedConnectionStartedAt = nil
                advancedSnapshotStaleSince = nil
            }
            updateAdvancedConnectionTimeout()
            return
        }
        let timeout = pageIsLive ? 6.0 : 20.0
        if Date().timeIntervalSince(timestamp) < timeout {
            if !advancedSensorsActive { advancedSensorsActive = true }
            if isConnectingAdvancedSensors { isConnectingAdvancedSensors = false }
            advancedConnectionStartedAt = nil
            if authorizationMessage != nil { authorizationMessage = nil }
            advancedSnapshotStaleSince = nil
            return
        }
        guard advancedSensorsActive else {
            return
        }
        let now = Date()
        guard let staleSince = advancedSnapshotStaleSince else {
            advancedSnapshotStaleSince = now
            return
        }
        if now.timeIntervalSince(staleSince) >= timeout {
            advancedSensorsActive = false
        }
        updateAdvancedConnectionTimeout(now: now)
    }

    private func updateAdvancedConnectionTimeout(now: Date = Date()) {
        guard isConnectingAdvancedSensors,
              let startedAt = advancedConnectionStartedAt,
              now.timeIntervalSince(startedAt) >= 20 else {
            return
        }
        isConnectingAdvancedSensors = false
        advancedConnectionStartedAt = nil
        authorizationMessage = advancedHelperFailureMessage()
            ?? "传感器连接超时，请重试。"
    }

    private func advancedHelperFailureMessage() -> String? {
        guard let data = try? Data(contentsOf: advancedLogURL),
              let log = String(data: data, encoding: .utf8) else {
            return nil
        }
        let lines = log.split(whereSeparator: \.isNewline)
        guard let lastLine = lines.last?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !lastLine.isEmpty else {
            return nil
        }
        if Self.isXcodeSelectPythonFailure(log) {
            return "高级传感器启动失败：系统 /usr/bin/python3 需要 Xcode Command Line Tools。请安装 python.org 或 Homebrew Python 后重试。"
        }
        return "高级传感器启动失败：\(lastLine)"
    }

    private func updateTemperatureTelemetry(
        from snapshot: AdvancedSnapshot,
        in updated: inout AdvancedSnapshot
    ) {
        let metrics = snapshot.telemetry["Temperature"] ?? []
        if let discoveryStartedAt = temperatureDiscoveryStartedAt {
            guard snapshot.collectorTimestamps["temperature"].map({
                $0 >= discoveryStartedAt
            }) == true else {
                return
            }
        }
        guard !metrics.isEmpty else {
            return
        }
        updated.telemetry["Temperature"] = metrics
        temperatureDiscoveryStartedAt = nil
    }

    private func updateMagicAngle(_ angle: Double?, now: Date = Date()) {
        guard applicationIsActive, selectedSection == .environment else {
            magicAngleCandidateStartedAt = nil
            return
        }
        guard let angle else {
            magicAngleCandidateStartedAt = nil
            return
        }

        let isAtMagicAngle = Int(angle.rounded()) == 104
        guard isAtMagicAngle else {
            magicAngleCandidateStartedAt = nil
            magicAngleArmed = true
            return
        }

        guard magicAngleArmed, !isMagicAnglePresented else {
            return
        }
        guard let startedAt = magicAngleCandidateStartedAt else {
            magicAngleCandidateStartedAt = now
            return
        }
        guard now.timeIntervalSince(startedAt) >= 2 else {
            return
        }

        magicAngleCandidateStartedAt = nil
        magicAngleArmed = false
        isMagicAnglePresented = true
    }

    private func readTrackpadTouches() -> Bool {
        guard trackpadAvailable else { return false }
        var rawTouches = [SLTouchPoint](
            repeating: SLTouchPoint(),
            count: Int(SL_MAX_TOUCHES)
        )
        let count = rawTouches.withUnsafeMutableBufferPointer { buffer in
            SLTrackpadCopyTouches(buffer.baseAddress, Int32(buffer.count))
        }
        guard count >= 0 else { return false }
        let touches = rawTouches.prefix(Int(count)).map { touch in
            TrackpadTouch(
                id: touch.identifier,
                state: touch.state,
                x: Double(touch.x),
                y: Double(touch.y),
                velocityX: Double(touch.velocity_x),
                velocityY: Double(touch.velocity_y),
                total: Double(touch.total),
                pressure: Double(touch.pressure),
                angle: Double(touch.angle),
                majorAxis: Double(touch.major_axis),
                minorAxis: Double(touch.minor_axis),
                density: Double(touch.density)
            )
        }
        if trackpadTouches != touches { trackpadTouches = touches }
        return true
    }

    private func updateTrackpadInfo() {
        let info = SLTrackpadGetInfo()
        trackpadDetails = TrackpadDetails(
            surfaceWidth: Int(info.surface_width),
            surfaceHeight: Int(info.surface_height),
            sensorRows: Int(info.sensor_rows),
            sensorColumns: Int(info.sensor_columns),
            familyID: Int(info.family_id),
            deviceID: info.device_id,
            builtIn: info.built_in != 0,
            running: info.running != 0
        )
    }

    private struct LaunchResult: Sendable {
        let success: Bool
        let message: String
    }

    nonisolated private static func launchPrivilegedHelper(
        pythonPath: String,
        helperPath: String,
        ismcPath: String,
        fanProbePath: String,
        powerProbePath: String,
        smartctlPath: String,
        outputPath: String,
        stopPath: String,
        logPath: String,
        configPath: String
    ) -> LaunchResult {
        let command = [
            shellQuote(pythonPath), "-u",
            shellQuote(helperPath),
            "--output", shellQuote(outputPath),
            "--stop", shellQuote(stopPath),
            "--ismc", shellQuote(ismcPath),
            "--fan-probe", shellQuote(fanProbePath),
            "--power-probe", shellQuote(powerProbePath),
            "--smartctl", shellQuote(smartctlPath),
            "--config", shellQuote(configPath),
            ">", shellQuote(logPath),
            "2>&1",
            "< /dev/null",
            "&",
        ].joined(separator: " ")

        let script = "do shell script \(appleScriptLiteral(command)) with administrator privileges"
        let process = Process()
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return LaunchResult(
                success: false,
                message: "无法启动授权流程：\(error.localizedDescription)"
            )
        }

        if process.terminationStatus == 0 {
            return LaunchResult(
                success: true,
                message: "高级传感器正在启动，通常需要 1–3 秒。"
            )
        }
        let errorData = error.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: errorData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return LaunchResult(
            success: false,
            message: text?.isEmpty == false ? text! : "管理员授权已取消。"
        )
    }

    private func writeAdvancedConfiguration() {
        let allowedRates = [25, 50, 100, 200]
        let sampleRate = allowedRates.contains(targetIMUSampleRate)
            ? targetIMUSampleRate
            : 100
        let payload: [String: Any] = [
            "imuSampleRate": sampleRate,
            "backgroundVibrationSeconds": chartPreferences[.vibration].enabled ? chartPreferences[.vibration].seconds : 0,
            "appActive": pageIsLive,
            "highRateActive": pageIsLive
                && (selectedSection == .motion || selectedSection == .environment),
            // SMART normally works without a helper. Avoid a second probe
            // unless the ordinary query failed and a helper is already authorized.
            "activeSection": pageIsLive && (selectedSection != .storage || storage.needsSMARTFallback)
                ? (selectedSection ?? .overview).rawValue
                : "inactive",
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
            return
        }
        try? data.write(to: advancedConfigURL, options: .atomic)
    }

    nonisolated private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    nonisolated private static func appleScriptLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    nonisolated private static func resolvePythonInterpreter() -> String? {
        var candidates: [String] = []
        if let bundled = Bundle.main.url(
            forResource: "python3",
            withExtension: nil
        )?.path {
            candidates.append(bundled)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/3.14/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/3.13/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/3.11/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/3.10/bin/python3",
            "/Library/Developer/CommandLineTools/usr/bin/python3",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/python3",
        ])
        if developerToolsAvailable() {
            candidates.append("/usr/bin/python3")
        }

        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate).inserted {
            if isUsablePython(candidate) {
                return candidate
            }
        }
        return nil
    }

    nonisolated private static func developerToolsAvailable() -> Bool {
        let process = Process()
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    nonisolated private static func isUsablePython(_ path: String) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return false
        }
        let process = Process()
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [
            "-c",
            "import ctypes,json,subprocess,sys,threading; raise SystemExit(0 if sys.version_info[0] == 3 else 1)",
        ]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    nonisolated private static func isXcodeSelectPythonFailure(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("xcode-select")
            || text.localizedCaseInsensitiveContains("man xcode-select")
            || text.localizedCaseInsensitiveContains("command line developer tools")
    }
}
