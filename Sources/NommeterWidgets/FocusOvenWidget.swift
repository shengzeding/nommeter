import WidgetKit
import SwiftUI

private struct OvenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UsageEntry

    var body: some View {
        let bake = entry.snapshot?.bake
        let status = bake.map { entry.date >= $0.end ? "Fresh from the oven" : "Baking a focus biscuit" } ?? "Ready to bake"
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                VStack(spacing: 0) {
                    FocusOvenArt(bake: bake, date: entry.date, idleMinutes: entry.snapshot?.ovenMinutes ?? 25)
                    Text(entry.language.text(status)).font(.caption2.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                if family != .systemSmall {
                    Link(destination: WidgetSnapshot.tinURL) {
                        BiscuitWidgetView(account: entry.snapshot?.biscuitAccount, date: entry.date, language: entry.language)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if family == .systemLarge {
                Link(destination: WidgetSnapshot.dailyURL) {
                    HStack(spacing: 12) {
                        ActivityWidgetView(entry: entry, tint: Color(red: 0.62, green: 0.31, blue: 0.11))
                        Divider()
                        totals
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.52), in: RoundedRectangle(cornerRadius: 15))
                }.padding(6)
            }
        }
        .padding(6)
        .environment(\.colorScheme, .light)
        .environment(\.locale, entry.language.locale)
        .foregroundStyle(Color(red: 0.32, green: 0.23, blue: 0.16))
        .widgetURL(FocusBake.url)
        .containerBackground(for: .widget) { Color(red: 0.98, green: 0.95, blue: 0.87) }
    }

    private var totals: some View {
        let calendar = entry.snapshot?.calendar ?? .current
        let today = calendar.startOfDay(for: entry.date)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        let values = days.map { entry.snapshot?.activity[WidgetSnapshot.dayKey($0, calendar: calendar)] ?? 0 }
        return VStack(alignment: .leading, spacing: 4) {
            Label(entry.language.text("Tokens"), systemImage: "sum").font(.headline)
            total("Today", values.first ?? 0)
            total("7 days", values.reduce(0, +))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func total(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.language.text(label)).font(.caption).foregroundStyle(.secondary)
            Text(entry.snapshot == nil ? "—" : value.formatted(.number.notation(.compactName).locale(entry.language.locale)))
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct FocusOvenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FocusBake.kind, provider: UsageTimeline(quota: false, oven: true)) { entry in
            OvenWidgetView(entry: entry)
        }
        .configurationDisplayName("Focus oven")
        .description("Bake a bear biscuit while you focus.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

struct BiscuitShopComboWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FocusBake.comboKind, provider: UsageTimeline(quota: true, oven: true)) { entry in
            OvenWidgetView(entry: entry)
        }
        .configurationDisplayName("Biscuit Shop Combo")
        .description("Oven and biscuit tin. The large widget adds activity and token totals.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct PomodoroWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FocusBake.pomodoroKind, provider: UsageTimeline(quota: false, oven: true)) { entry in
            PomodoroDial(bake: entry.snapshot?.bake, minutes: entry.snapshot?.ovenMinutes ?? 25, date: entry.date, language: entry.language)
                .environment(\.locale, entry.language.locale)
                .widgetURL(FocusBake.url)
                .padding(8)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Pomodoro")
        .description("See your remaining focus time and finish time.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
