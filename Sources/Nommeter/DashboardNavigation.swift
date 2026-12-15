import SwiftUI

enum DashboardPage: String, CaseIterable {
    case daily = "Overview"
    case advanced = "Statistics"
    case reports = "Reports"
    case appearance = "Style & layout"
    case accounts = "Accounts"
    case settings = "Settings"
    case about = "About"
    case panel = "Customize panel"
    case fitting = "Skin fitting room"
    case details = "Usage details"

    var section: Self {
        switch self {
        case .panel, .fitting: .appearance
        case .details: .advanced
        default: self
        }
    }

    var symbol: String {
        switch section {
        case .daily: "square.grid.2x2"
        case .advanced: "chart.bar"
        case .reports: "doc.text"
        case .appearance: "paintbrush"
        case .accounts: "person.2"
        case .settings: "gearshape"
        case .about: "info.circle"
        default: "chevron.right"
        }
    }
}

/// A menu selection is explicit about date and account. A plain reopen has no destination.
enum DashboardDestination {
    case page(DashboardPage)
    case day(Date, UsageScope)
    case report(Date)
    case accounts(Provider)
    case details(CostRange, Date, model: String?)
    case quotaHistory(UsageScope)
    case activity
}

final class UsageWindowChoices: ObservableObject {
    @Published private(set) var page = DashboardPage.daily
    @Published private(set) var day = AppCalendar.current.startOfDay(for: Date())
    @Published private(set) var trendEnd = AppCalendar.current.startOfDay(for: Date())
    @Published var range: CostRange = .month
    @Published var scope = UsageScope.all
    @Published var reportPeriod = ReportPeriod.week
    @Published var reportDate = Date()
    @Published var settings = SettingsPane.general
    @Published var provider = Provider.accountSources.first { $0.rawValue == UserDefaults.standard.string(forKey: "accountProvider") } ?? .codex {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: "accountProvider") }
    }
    @Published var overviewPosition: String?
    @Published var statsPosition: String?
    /// The first-run guide fills the window, sidebar hidden, until it is finished or skipped.
    @Published var showingGuide = false
    @Published var guideStep = Onboarding.Step.welcome
    @Published var guidePlatforms: Set<Provider>? = nil

    struct Breakdown: Equatable {
        let range: CostRange
        let date: Date
        let model: String?
        var start: Date { CostMath.startDate(for: range, now: date) }

        func entries(in all: [UsageEntry]) -> [UsageEntry] {
            let first = start
            let end = AppCalendar.current.dateInterval(of: .day, for: date)?.end ?? date
            return all.filter { $0.date >= first && $0.date < end && (model == nil || $0.model == model) }
        }
    }
    @Published private(set) var breakdown: Breakdown?

    private struct Location: Equatable {
        let page: DashboardPage
        let day, end: Date
        let range: CostRange
        let scope: UsageScope
        let period: ReportPeriod
        let reportDate: Date
        let settings: SettingsPane
        let provider: Provider
        let breakdown: Breakdown?
        let overviewPosition, statsPosition: String?
    }

    private var location: Location {
        Location(page: page, day: day, end: trendEnd, range: range, scope: scope, period: reportPeriod,
                 reportDate: reportDate, settings: settings, provider: provider, breakdown: breakdown,
                 overviewPosition: overviewPosition, statsPosition: statsPosition)
    }
    @Published private var history: [Location] = []
    var canGoBack: Bool { !history.isEmpty }

    func navigate(_ destination: DashboardDestination) {
        let previous = location
        switch destination {
        case .page(let target):
            guard target != page else { return }
            page = target
        case .day(let date, let selected):
            scope = selected
            selectDay(date)
            overviewPosition = nil
            page = .daily
        case .report(let date):
            reportPeriod = .week
            reportDate = date
            page = .reports
        case .accounts(let service):
            provider = Provider.accountSources.contains(service) ? service : .codex
            page = .accounts
        case .details(let range, let date, let model):
            breakdown = Breakdown(range: range, date: AppCalendar.current.startOfDay(for: date), model: model)
            page = .details
        case .activity:
            scope = .all
            range = .month
            statsPosition = "hours"
            page = .advanced
        case .quotaHistory(let account):
            scope = account
            statsPosition = "quota"
            page = .advanced
        }
        if previous != location {
            history.append(previous)
            if history.count > 32 { history.removeFirst() }
        }
    }

    func back() {
        guard let prior = history.popLast() else { return }
        day = prior.day
        trendEnd = prior.end
        scope = prior.scope
        range = prior.range
        reportDate = prior.reportDate
        reportPeriod = prior.period
        settings = prior.settings
        if provider != prior.provider { provider = prior.provider }
        breakdown = prior.breakdown
        overviewPosition = prior.overviewPosition
        statsPosition = prior.statsPosition
        page = prior.page
    }

    /// Keep the bars stationary while the user explores dates in this chart.
    func selectDay(_ date: Date, now: Date = Date()) {
        let calendar = AppCalendar.current
        let next = calendar.startOfDay(for: min(date, now))
        let today = calendar.startOfDay(for: now)
        if next == today || next > trendEnd || next < CostMath.startDate(for: .month, now: trendEnd) {
            trendEnd = min(today, calendar.date(byAdding: .day, value: 14, to: next) ?? next)
        }
        day = next
    }

    func resetDates() {
        selectDay(Date())
        reportDate = Date()
        overviewPosition = nil
        statsPosition = nil
    }

    func startWindow() {
        showingGuide = false
        // A new window starts a fresh Back history; a calendar change (resetDates) keeps it.
        history.removeAll()
        resetDates()
        page = .daily
        scope = .all
        breakdown = nil
    }
}
