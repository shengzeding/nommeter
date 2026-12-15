import Foundation

/// Calendar days, including quiet days. Data also covers the whole weeks of the first and last bars.
struct DashboardPeriod {
    struct Day: Identifiable {
        let id: Date
        var codex = Bucket()
        var claude = Bucket()
        var workBuddy = Bucket()
        var antigravity = Bucket()
        var opencode = Bucket()
        var copilot = Bucket()
        var qwen = Bucket()
        var kimi = Bucket()
        var deepSeek = Bucket()
        var gemini = Bucket()
        var cline = Bucket()
        var workBuddyCredits: Double?
        var replies = 0
        var unpricedTokens = 0
        var total: Bucket {
            let cost = codex.cost + claude.cost + workBuddy.cost + antigravity.cost
                + opencode.cost + copilot.cost + qwen.cost + kimi.cost + deepSeek.cost + gemini.cost + cline.cost
            let tokens = codex.tokens + claude.tokens + workBuddy.tokens + antigravity.tokens
                + opencode.tokens + copilot.tokens + qwen.tokens + kimi.tokens + deepSeek.tokens + gemini.tokens + cline.tokens
            return Bucket(cost: cost, tokens: tokens)
        }

        func bucket(_ provider: Provider) -> Bucket {
            switch provider {
            case .codex: codex
            case .claude: claude
            case .workBuddy: workBuddy
            case .antigravity: antigravity
            case .opencode: opencode
            case .copilot: copilot
            case .qwen: qwen
            case .kimi: kimi
            case .deepSeek: deepSeek
            case .gemini: gemini
            case .cline: cline
            }
        }

        mutating func add(_ entry: UsageEntry, prices: [String: Price]) {
            let amount = Pricing.cost(entry, table: prices)
            if amount == nil, !ModelBreakdown.neverPriced(entry) { unpricedTokens += entry.totalTokens }
            replies += entry.replyCount
            switch entry.provider {
            case .codex:
                codex.tokens += entry.totalTokens
                codex.cost += amount ?? 0
            case .claude:
                claude.tokens += entry.totalTokens
                claude.cost += amount ?? 0
            case .workBuddy:
                workBuddy.tokens += entry.totalTokens
                workBuddy.cost += amount ?? 0
                if let credits = entry.credits { workBuddyCredits = (workBuddyCredits ?? 0) + credits }
            case .antigravity:
                antigravity.tokens += entry.totalTokens
                antigravity.cost += amount ?? 0
            case .opencode:
                opencode.tokens += entry.totalTokens
                opencode.cost += amount ?? 0
            case .copilot:
                copilot.tokens += entry.totalTokens
                copilot.cost += amount ?? 0
            case .qwen:
                qwen.tokens += entry.totalTokens
                qwen.cost += amount ?? 0
            case .kimi:
                kimi.tokens += entry.totalTokens
                kimi.cost += amount ?? 0
            case .deepSeek:
                deepSeek.tokens += entry.totalTokens
                deepSeek.cost += amount ?? 0
            case .gemini:
                gemini.tokens += entry.totalTokens
                gemini.cost += amount ?? 0
            case .cline:
                cline.tokens += entry.totalTokens
                cline.cost += amount ?? 0
            }
        }
    }

    let end: Date
    let scope: UsageScope
    let days: [Day]
    private let entriesByDay: [Date: [UsageEntry]]
    private let totals: [Date: Day]

    init(entries: [UsageEntry], prices: [String: Price], end: Date, scope: UsageScope) {
        self.end = end
        self.scope = scope
        let calendar = AppCalendar.current
        let start = CostMath.startDate(for: .month, now: end)
        let first = calendar.dateInterval(of: .weekOfYear, for: start)?.start ?? start
        let dayEnd = calendar.dateInterval(of: .day, for: end)?.end ?? end
        let until = max(dayEnd, calendar.dateInterval(of: .weekOfYear, for: end)?.end ?? dayEnd)
        var buckets = [Date: Day]()
        var groups = [Date: [UsageEntry]]()
        for entry in entries where entry.date >= first && entry.date < until && scope.includes(entry) {
            let day = calendar.startOfDay(for: entry.date)
            buckets[day, default: Day(id: day)].add(entry, prices: prices)
            if day >= start { groups[day, default: []].append(entry) }
        }
        entriesByDay = groups
        totals = buckets
        days = (0..<30).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .map(calendar.startOfDay).map { buckets[$0] ?? Day(id: $0) }
    }

    func entries(on date: Date) -> [UsageEntry] { entriesByDay[date] ?? [] }
    func day(_ date: Date) -> Day { totals[date] ?? Day(id: date) }

    /// The whole calendar week that contains the date. `end` is the start of the next week.
    func week(containing date: Date) -> (start: Date, end: Date, total: Bucket, replies: Int) {
        let calendar = AppCalendar.current
        let interval = calendar.dateInterval(of: .weekOfYear, for: date)
        let first = interval?.start ?? calendar.startOfDay(for: date)
        let next = interval?.end ?? calendar.date(byAdding: .day, value: 1, to: first) ?? date
        var total = Bucket()
        var replies = 0
        for day in totals.values where first <= day.id && day.id < next {
            total.tokens += day.total.tokens
            total.cost += day.total.cost
            replies += day.replies
        }
        return (first, next, total, replies)
    }
}
