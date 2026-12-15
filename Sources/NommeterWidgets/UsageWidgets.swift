import SwiftUI
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    var language: AppLanguage { AppLanguage(rawValue: snapshot?.language ?? "") }
}

struct UsageTimeline: TimelineProvider {
    let quota: Bool
    var oven = false

    func placeholder(in context: Context) -> UsageEntry {
        sample(language: WidgetSnapshot.load()?.language)
    }

    // The widget extension has its own defaults. Use the same language as the
    // live timeline even when the gallery shows a simulated focus session.
    func sample(language: String?, now: Date = Date()) -> UsageEntry {
        let accounts = ["Codex · Pro", "Codex · Plus", "Claude"].enumerated().map { index, name in
            WidgetSnapshot.Account(id: index == 2 ? "claude" : "sample-\(index)", name: name, observedAt: now,
                session: .init(used: Double(30 + index * 15), resetsAt: nil, projectedExhaustion: nil),
                weekly: .init(used: Double(15 + index * 25), resetsAt: nil, projectedExhaustion: nil))
        }
        let calendar = Calendar.current
        var activity = [String: Int]()
        for offset in 0..<84 where offset % 7 != 2 && offset % 11 != 3 {
            if let day = calendar.date(byAdding: .day, value: -offset, to: now) {
                activity[WidgetSnapshot.dayKey(day, calendar: calendar)] = ((offset * 17) % 63 + 1) * 24_000
            }
        }
        let bake = oven ? FocusBake(start: now.addingTimeInterval(-750)) : nil
        return UsageEntry(date: now, snapshot: WidgetSnapshot(bake: bake, language: language,
                                                              accounts: accounts, activity: activity))
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        let snapshot = WidgetSnapshot.load()
        if context.isPreview && (oven || snapshot == nil) {
            completion(sample(language: snapshot?.language))
        } else {
            completion(UsageEntry(date: Date(), snapshot: snapshot))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.load()
        var dates: Set<Date> = [now]
        if oven, let bake = snapshot?.bake {
            dates.formUnion(bake.timeline(from: now))
        }
        if quota, let snapshot {
            for account in snapshot.accounts {
                for window in [account.session, account.weekly] {
                    if let reset = window?.resetsAt, reset > now { dates.insert(reset) }
                }
            }
        }
        if (!quota || oven), let tomorrow = (snapshot?.calendar ?? Calendar.current).dateInterval(of: .day, for: now)?.end {
            dates.insert(tomorrow)
        }
        let entries = dates.sorted().map { UsageEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

private struct QuotaWidgetView: View {
    let entry: UsageEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(entry.language.text("Quota"), systemImage: "gauge.with.dots.needle.50percent").font(.headline)
            if let visibleAccounts = entry.snapshot?.quotaAccounts, !visibleAccounts.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Color.clear.frame(height: 1)
                        Text(entry.language.text("5h")).frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.language.text("Weekly")).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    ForEach(visibleAccounts) { account in
                        GridRow {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 3) {
                                    Text(account.name).font(.caption.weight(.semibold)).lineLimit(1)
                                    if account.stale == true {
                                        Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
                                            .accessibilityLabel(entry.language.text("May be out of date"))
                                    }
                                }
                                Text(account.observedAt, style: .relative)
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    .accessibilityLabel(entry.language.format("Updated %@", account.observedAt.formatted(
                                        Date.FormatStyle(date: .abbreviated, time: .shortened).locale(entry.language.locale))))
                            }.frame(minWidth: 88, alignment: .leading)
                            quota(account.session, tint: account.isClaude ? .orange : .teal, label: entry.language.text("5 hours"))
                            quota(account.weekly, tint: account.isClaude ? .orange : .teal, label: entry.language.text("Weekly"))
                        }
                    }
                }
                if let stale = visibleAccounts.first(where: { $0.stale == true }) {
                    Label(entry.language.format("%@ may be out of date", stale.name), systemImage: "exclamationmark.triangle")
                        .font(.caption2).foregroundStyle(.orange).lineLimit(1)
                } else if let warning = firstWarning(visibleAccounts) {
                    Label(warning, systemImage: "clock")
                        .font(.caption2).foregroundStyle(.orange).lineLimit(1)
                }
            } else {
                Spacer()
                Text(entry.language.text("No quota observations yet")).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func quota(_ window: WidgetSnapshot.Quota?, tint: Color, label: String) -> some View {
        if let window {
            if let reset = window.resetsAt, reset <= entry.date {
                Text(entry.language.text("Reset due")).font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel(entry.language.format("%@: Scheduled reset passed, awaiting a new observation", label))
            } else {
                let left = 1 - window.used / 100
                VStack(alignment: .leading, spacing: 2) {
                    let amount = left.formatted(.percent.precision(.fractionLength(0)).locale(entry.language.locale))
                    Text(entry.language.format("%@ left", amount))
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(left <= 0.10 ? Color.red : Color.primary)
                    Capsule().fill(.primary.opacity(0.10)).overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(tint).frame(width: proxy.size.width * left)
                        }
                    }.frame(height: 3)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(entry.language.format("%@: %@ remaining", label, left.formatted(.percent.locale(entry.language.locale))))
            }
        } else {
            Text("—").font(.caption).foregroundStyle(.secondary)
                .accessibilityLabel(entry.language.format("%@: No observation", label))
        }
    }

    private func firstWarning(_ accounts: [WidgetSnapshot.Account]) -> String? {
        var warning: (date: Date, name: String, window: String)?
        for account in accounts {
            for (label, window) in [("5h", account.session), ("Weekly", account.weekly)] {
                if let date = window?.projectedExhaustion, date > entry.date, let reset = window?.resetsAt, reset > entry.date,
                   warning.map({ date < $0.date }) ?? true {
                    warning = (date, account.name, label)
                }
            }
        }
        return warning.map {
            let time = $0.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(entry.language.locale))
            let name = $0.name
            let window = entry.language.text($0.window)
            return entry.language.format("%@ · %@ may run out by %@", name, window, time)
        }
    }
}

struct ActivityWidgetView: View {
    let entry: UsageEntry
    var tint: Color = .teal

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(entry.language.text("Activity"), systemImage: "calendar").font(.headline)
            if let activity = entry.snapshot?.activity {
                calendar(activity)
            } else {
                Spacer()
                Text(entry.language.text("Open Nommeter to load activity")).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func calendar(_ activity: [String: Int]) -> some View {
        let calendar = entry.snapshot?.calendar ?? Calendar.current
        let today = calendar.startOfDay(for: entry.date)
        let start = calendar.dateInterval(of: .weekOfYear, for: today)!.start
        let days = (0..<84).compactMap { calendar.date(byAdding: .day, value: $0 - 77, to: start) }
        let totals = days.map { activity[WidgetSnapshot.dayKey($0, calendar: calendar), default: 0] }
        let positive = totals.filter { $0 > 0 }.sorted()
        let thresholds = positive.isEmpty ? [] : (1...3).map { positive[(positive.count * $0 - 1) / 4] }
        let activeDays = totals.suffix(7).filter { $0 > 0 }.count
        return VStack(alignment: .leading, spacing: 7) {
            Canvas { context, size in
                let pitch = min(size.width / 12, size.height / 7)
                for (index, day) in days.enumerated() where day <= today {
                    let level = totals[index] == 0 ? 0 : 1 + thresholds.filter { totals[index] > $0 }.count
                    let rect = CGRect(x: CGFloat(index / 7) * pitch, y: CGFloat(index % 7) * pitch,
                                      width: pitch - 2, height: pitch - 2)
                    let cell = Path(roundedRect: rect, cornerRadius: 1.5)
                    let color: Color = level == 0 ? .primary.opacity(0.10) : tint.opacity(0.12 + 0.22 * Double(level))
                    context.fill(cell, with: .color(color))
                    if day == today {
                        context.stroke(cell, with: .color(.primary.opacity(0.65)), lineWidth: 1)
                    }
                }
            }.frame(height: 67)
                .accessibilityLabel(entry.language.text("12 weeks of activity. Brighter squares indicate more tokens."))
            Text(activeDays == 1 ? entry.language.text("1 active day this week") : entry.language.format("%ld active days this week", activeDays))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

@main
struct UsageWidgets: WidgetBundle {
    var body: some Widget {
        BiscuitShopComboWidget()
        FocusOvenWidget()
        PomodoroWidget()
        UsageMeterWidgets().body
    }
}

private struct UsageMeterWidgets: WidgetBundle {
    var body: some Widget {
        QuotaWidget()
        ActivityWidget()
        BiscuitWidget()
    }
}

private struct QuotaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.quotaKind, provider: UsageTimeline(quota: true)) { entry in
            QuotaWidgetView(entry: entry)
                .environment(\.locale, entry.language.locale)
                .widgetURL(WidgetSnapshot.dailyURL)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Quota")
        .description("Compare 5-hour and weekly limits across Codex, Claude and Antigravity.")
        .supportedFamilies([.systemMedium])
    }
}

private struct ActivityWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.activityKind, provider: UsageTimeline(quota: false)) { entry in
            ActivityWidgetView(entry: entry)
                .environment(\.locale, entry.language.locale)
                .widgetURL(WidgetSnapshot.activityURL)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Activity")
        .description("See 12 weeks of local AI coding activity.")
        .supportedFamilies([.systemSmall])
    }
}

private struct BiscuitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.biscuitKind, provider: UsageTimeline(quota: true)) { entry in
            BiscuitWidgetView(account: entry.snapshot?.biscuitAccount, date: entry.date, language: entry.language)
                .environment(\.locale, entry.language.locale)
                .widgetURL(WidgetSnapshot.tinURL)
                .containerBackground(for: .widget) { Color(red: 0.96, green: 0.93, blue: 0.84) }
        }
        .configurationDisplayName("Double-decker Biscuit Tin")
        .description("Your menu bar account’s 5-hour and weekly quota in two layers of bear biscuits.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
