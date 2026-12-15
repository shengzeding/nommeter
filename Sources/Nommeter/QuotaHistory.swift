import Foundation

struct QuotaSample: Codable, Equatable {
    let plan: String
    let observedAt: Date
    let resetsAt: Date
    let used: Double

    init?(plan: String, observedAt: Date, window: LimitWindow?) {
        guard let window, let resetsAt = window.resetsAt, window.windowMinutes == 300,
              window.usedPercent.isFinite, (0...100).contains(window.usedPercent),
              resetsAt.timeIntervalSince(observedAt) > 0,
              resetsAt.timeIntervalSince(observedAt) <= 5 * 3600 else { return nil }
        self.plan = plan
        self.observedAt = observedAt
        self.resetsAt = resetsAt
        used = window.usedPercent
    }

    var minutes: Double { 300 - resetsAt.timeIntervalSince(observedAt) / 60 }
    var bucket: Int { Int(minutes / 5) }

    struct Key: Hashable, Codable {
        let plan: String
        let reset: Date
        let bucket: Int
    }

    var key: Key { Key(plan: plan, reset: resetsAt, bucket: bucket) }

    static func insert(_ sample: Self, into samples: inout [Key: Self]) {
        if let old = samples[sample.key], old.observedAt >= sample.observedAt { return }
        samples[sample.key] = sample
    }
}

extension QuotaSample {
    init(plan: String, observedAt: Date, resetsAt: Date, used: Double) {
        self.plan = plan
        self.observedAt = observedAt
        self.resetsAt = resetsAt
        self.used = used
    }

    func relabelled(_ plan: String) -> QuotaSample {
        QuotaSample(plan: plan, observedAt: observedAt, resetsAt: resetsAt, used: used)
    }
}

enum QuotaHistory {
    static func cutoff(_ now: Date) -> Date { now.addingTimeInterval(-90 * 86_400) }

    static var url: URL {
        Ledger.url.deletingLastPathComponent().appendingPathComponent("quota-history.json")
    }

    static func load(_ file: HistoryFile) -> [QuotaSample.Key: QuotaSample] {
        let saved: [QuotaSample] = file.load { data in
            let saved = try JSONDecoder().decode([Lenient<QuotaSample>].self, from: data)
            let samples = saved.compactMap(\.value)
            return (samples, saved.count - samples.count)
        } ?? []
        var samples: [QuotaSample.Key: QuotaSample] = [:]
        // Same rules as a new sample, so a damaged file can't feed out-of-range values to the charts.
        for sample in saved where sample.used.isFinite && (0...100).contains(sample.used)
            && sample.resetsAt.timeIntervalSince(sample.observedAt) > 0 && sample.resetsAt.timeIntervalSince(sample.observedAt) <= 5 * 3600 {
            QuotaSample.insert(sample, into: &samples)
        }
        return samples
    }

    static func save(_ samples: [QuotaSample.Key: QuotaSample], to file: HistoryFile) throws {
        try file.save(try JSONEncoder().encode(Array(samples.values)))
    }
}
