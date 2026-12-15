import Foundation

struct Bucket {
    var cost: Double = 0
    var tokens: Int = 0
}

struct CostSummary {
    var byProvider: [Provider: Bucket] = [:]
    var byCodexAccount: [String: Bucket] = [:]
    var byClaudeAccount: [String: Bucket] = [:]
    var byModel: [CostLine] = []
    var unpriced: [String: Int] = [:]          // model -> tokens with no known price
    /// A known model can still have incomplete cache or historical billing data.
    var missingPrices: [String: Int] = [:]
    var pricedModels: Set<String> = []

    func amount(for line: CostLine) -> String? {
        guard pricedModels.contains(line.key) else { return nil }
        return Fmt.usd(line.cost) + (unpriced[line.key] == nil ? "" : "+")
    }

    var total: Double { byProvider.values.reduce(0) { $0 + $1.cost } }
    /// Every entry's tokens, unpriced models included.
    var totalTokens: Int { byProvider.values.reduce(0) { $0 + $1.tokens } }
    /// Most expensive first, or most tokens first when costs are hidden.
    func models(hidingCosts: Bool) -> [CostLine] {
        hidingCosts ? byModel.sorted { ($0.tokens, $1.key) > ($1.tokens, $0.key) } : byModel
    }
}

enum CostMath {
    static func startDate(for range: CostRange, now: Date = Date()) -> Date {
        guard let days = range.days else { return .distantPast }
        let cal = AppCalendar.current
        // Snapped to the start of the day: where DST starts at midnight, a day can begin at 01:00.
        return cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: now)).map(cal.startOfDay) ?? now
    }

    static func summarize(_ entries: [UsageEntry], since: Date, before end: Date = .distantFuture, prices: [String: Price]) -> CostSummary {
        var s = CostSummary()
        var models: [String: Bucket] = [:]
        for e in entries where e.date >= since && e.date < end {
            let c = Pricing.cost(e, table: prices)
            let hiddenModel = ModelBreakdown.hides(e)
            if !hiddenModel, c == nil, !ModelBreakdown.neverPriced(e) {
                s.unpriced[e.model, default: 0] += e.totalTokens
            }
            let cost = c ?? 0
            s.byProvider[e.provider, default: Bucket()].cost += cost
            s.byProvider[e.provider, default: Bucket()].tokens += e.totalTokens
            if e.provider == .codex {
                s.byCodexAccount[e.account, default: Bucket()].cost += cost
                s.byCodexAccount[e.account, default: Bucket()].tokens += e.totalTokens
            } else if e.provider == .claude {
                s.byClaudeAccount[e.account, default: Bucket()].cost += cost
                s.byClaudeAccount[e.account, default: Bucket()].tokens += e.totalTokens
            }
            if !hiddenModel {
                if c != nil { s.pricedModels.insert(e.model) }
                models[e.model, default: Bucket()].cost += cost
                models[e.model, default: Bucket()].tokens += e.totalTokens
            }
        }
        s.missingPrices = s.unpriced.filter { Pricing.price(for: $0.key, in: prices) == nil }
        s.byModel = models.map { CostLine(key: $0.key, cost: $0.value.cost, tokens: $0.value.tokens) }
            .sorted { ($0.cost, $0.tokens) > ($1.cost, $1.tokens) }
        return s
    }

    static func chart(_ entries: [UsageEntry], range: CostRange, prices: [String: Price], now: Date = Date()) -> [PeriodCost] {
        let cal = AppCalendar.current
        let first = range == .all
            ? cal.startOfDay(for: entries.lazy.map(\.date).min() ?? now)
            : startDate(for: range, now: now)
        guard let end = cal.dateInterval(of: .day, for: now)?.end else { return [] }
        let unit = range.chartUnit
        var sums: [Date: [Provider: Double]] = [:]
        var tokens: [Date: [Provider: Int]] = [:]
        for e in entries where e.date >= first && e.date < end {
            guard let start = cal.dateInterval(of: unit, for: e.date)?.start else { continue }
            sums[start, default: [:]][e.provider, default: 0] += Pricing.cost(e, table: prices) ?? 0
            tokens[start, default: [:]][e.provider, default: 0] += e.totalTokens
        }
        let providers = Provider.allCases.filter { provider in provider.isPrimary || entries.contains { $0.provider == provider } }
        var out: [PeriodCost] = []
        var start = first
        while start < end {
            for provider in providers {
                out.append(PeriodCost(start: start, provider: provider, cost: sums[start]?[provider] ?? 0,
                                      tokens: tokens[start]?[provider] ?? 0))
            }
            // Use the boundary of the actual interval. Adding a day to a 01:00
            // start would otherwise leave every following bucket an hour late.
            guard let next = cal.dateInterval(of: unit, for: start)?.end, next > start else { break }
            start = next
        }
        return out
    }
}

enum Fmt {
    static func usd(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = AppLanguage.current.locale
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = v >= 1000 ? 0 : 2
        return f.string(from: NSNumber(value: v)) ?? String(format: "$%.2f", v)
    }

    static func credits(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...4)).locale(AppLanguage.current.locale))
    }

    static func tokenCount(_ n: Int) -> String {
        AppLanguage.current.format("%@ tokens", tokens(n))
    }

    static func tokens(_ n: Int) -> String {
        if n < 0 { return "−" + tokens(-n) }
        let d = Double(n)
        switch d {
        case 1e9...: return String(format: "%.2fB", d / 1e9)
        case 1e6...: return String(format: "%.1fM", d / 1e6)
        case 1e3...: return String(format: "%.0fK", d / 1e3)
        default: return "\(n)"
        }
    }

    /// A token change with its sign, as "+1.2M" or "−340K" (zero shows as "+0").
    static func signedTokens(_ n: Int) -> String {
        n < 0 ? tokens(n) : "+" + tokens(n)
    }

    static func countdown(to date: Date?, now: Date = Date()) -> String {
        guard let date else { return AppLanguage.current.text("Reset time unavailable") }
        let s = Int(date.timeIntervalSince(now))
        // Past the reset the window is full again; Codex and Claude start the next one at the next use.
        if s <= 0 { return AppLanguage.current.text("Not started") }
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return AppLanguage.current.format("Resets in %ldd %ldh", d, h) }
        if h > 0 { return AppLanguage.current.format("Resets in %ldh %02ldm", h, m) }
        return AppLanguage.current.format("Resets in %ldm", max(m, 1))
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = max(Int(t), 60)
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return AppLanguage.current.format("%ldd %ldh", d, h) }
        if h > 0 { return AppLanguage.current.format("%ldh %02ldm", h, m) }
        return AppLanguage.current.format("%ldm", m)
    }

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 60 { return AppLanguage.current.text("just now") }
        if s < 3600 { return AppLanguage.current.format("%ldm ago", s / 60) }
        if s < 86400 { return AppLanguage.current.format("%ldh ago", s / 3600) }
        return AppLanguage.current.format("%ldd ago", s / 86400)
    }

    static func windowName(_ minutes: Int) -> String {
        switch minutes {
        case 300: return AppLanguage.current.text("Session")
        case 10080: return AppLanguage.current.text("Weekly")
        case let m where m % 1440 == 0: return AppLanguage.current.format("%ld-day", m / 1440)
        case let m where m % 60 == 0: return AppLanguage.current.format("%ld-hour", m / 60)
        default: return AppLanguage.current.format("%ld-min", minutes)
        }
    }
}
