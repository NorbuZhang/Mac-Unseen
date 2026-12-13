import Foundation

/// The live labels and charts use a single counter baseline per source. Memory,
/// pressure and swap can still request different chart intervals.
struct PerformancePlan: Equatable {
    var live = false
    var charts: [ChartID: Int] = [:]

    static func make(page: DashboardSection?, jobs: Set<ChartJob>, foreground: Int) -> [PerformanceMetric: Self] {
        var plan: [PerformanceMetric: Self] = [:]
        for job in jobs {
            if let metric = job.id.metric { plan[metric, default: Self()].charts[job.id] = job.seconds }
        }
        let live: Set<PerformanceMetric>
        switch page {
        case .overview, .performance: live = Set(PerformanceMetric.allCases)
        case .storage: live = [.disk, .memory]
        default: live = []
        }
        for metric in live { plan[metric, default: Self()].live = true }
        for id in ChartID.allCases where id.visible(on: page) {
            guard let metric = id.metric, live.contains(metric) else { continue }
            plan[metric, default: Self()].charts[id] = max(1, foreground)
        }
        return plan
    }
}

@MainActor
final class PerformanceStream {
    let reader = PerformanceReader()
    var task: Task<Void, Never>?
    private(set) var plan = PerformancePlan()
    private var lastRead: ContinuousClock.Instant?
    private var deadlines: [ChartID: ContinuousClock.Instant] = [:]
    private var needsBaseline = true

    func configure(_ newPlan: PerformancePlan) {
        task?.cancel()
        let now = ContinuousClock.now
        deadlines = deadlines.filter { newPlan.charts[$0.key] != nil }
        for (chart, interval) in newPlan.charts where plan.charts[chart] != interval {
            // When slowing down, keep the next scheduled sample as the handoff.
            // When speeding up, never wait for the old, slower deadline.
            let next = lastRead.map { $0 + .seconds(interval) } ?? now
            deadlines[chart] = min(deadlines[chart] ?? now, next)
        }
        plan = newPlan
    }

    var interval: Int { plan.live ? 1 : plan.charts.values.min() ?? 1 }

    var nextRead: ContinuousClock.Instant {
        guard let lastRead else { return .now }
        let next = lastRead + .seconds(plan.live || needsBaseline ? 1 : interval)
        return min(next, deadlines.values.min() ?? next)
    }

    func received(_ value: PerformanceReading,
                  at start: ContinuousClock.Instant) -> [ChartID: Int] {
        let initial = lastRead == nil
        lastRead = start
        var due: [ChartID: Int] = [:]
        needsBaseline = false
        for (id, seconds) in plan.charts {
            guard let deadline = deadlines[id], deadline <= start + .milliseconds(25) else { continue }
            if initial && !value.hasRate(for: id) {
                // A cumulative counter's first observation is not a missing point.
                needsBaseline = true
                deadlines[id] = start + .seconds(1)
                continue
            }
            deadlines[id] = start + .seconds(seconds)
            due[id] = seconds
        }
        return due
    }
}

extension PerformanceReading {
    func hasRate(for id: ChartID) -> Bool {
        switch id {
        case .cpu: cpu != nil
        case .disk: diskRead != nil || diskWrite != nil
        case .network: networkReceive != nil || networkSend != nil
        case .swap: memory.swapIn != nil || memory.swapOut != nil
        default: true
        }
    }

    mutating func merge(_ sample: Self, for metric: PerformanceMetric) {
        switch metric {
        case .cpu:
            cpu = sample.cpu
            cores = sample.cores
            loadAverages = sample.loadAverages
        case .gpu: gpus = sample.gpus
        case .memory: memory = sample.memory
        case .disk:
            diskRead = sample.diskRead
            diskWrite = sample.diskWrite
            diskWrittenSinceBoot = sample.diskWrittenSinceBoot
        case .network:
            networkReceive = sample.networkReceive
            networkSend = sample.networkSend
        }
        if let date = sample.sampledAt, date > (sampledAt ?? .distantPast) { sampledAt = date }
    }
}
