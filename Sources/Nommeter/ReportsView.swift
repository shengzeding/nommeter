import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ReportsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices
    @State private var fit = false
    @State private var posterHeight: CGFloat = 1
    @State private var exportError: String?
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    /// "classic" or "bakery"; empty follows the menu skin (Biscuit Shop Journal shows the bakery receipt).
    @AppStorage("reportStyle") private var style = ""
    private var bakery: Bool { style.isEmpty ? skin == .biscuitJournal : style == "bakery" }

    var body: some View {
        let report = PeriodReport(all: model.result?.entries ?? [], period: choices.reportPeriod, date: choices.reportDate, prices: model.prices)
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Picker("Period", selection: $choices.reportPeriod) {
                    ForEach(ReportPeriod.allCases, id: \.self) { Text(AppLanguage.current.text($0.rawValue)).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                DatePicker("Containing", selection: $choices.reportDate, in: ...Date(), displayedComponents: .date)
                    .labelsHidden().fixedSize()
                Spacer(minLength: 0)
                Picker("Report style", selection: Binding(get: { bakery }, set: { style = $0 ? "bakery" : "classic" })) {
                    Text("Biscuit Shop").tag(true)
                    Text("Classic").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { fit.toggle() } label: {
                    Image(systemName: fit ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                }
                .help(AppLanguage.current.text(fit ? "Fit width" : "Fit entire report"))
                .accessibilityLabel(AppLanguage.current.text(fit ? "Fit width" : "Fit entire report"))
                .disabled(report.entries.isEmpty)
                Button { export(report) } label: {
                    Label("Save PNG…", systemImage: "square.and.arrow.down").labelStyle(.iconOnly)
                }
                .help("Save PNG…").disabled(report.entries.isEmpty)
            }
            .controlSize(.small)
            .frame(maxWidth: ReportPoster.width)
            if report.entries.isEmpty {
                ContentUnavailableView("No recorded usage in this period", systemImage: "calendar",
                                       description: Text("Choose another period or check your data folders in Accounts."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let width = ReportPoster.width
                    let scale = min(1, (proxy.size.width - 12) / width, fit ? (proxy.size.height - 24) / posterHeight : 1)
                    ScrollView {
                        sheet(report)
                            .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                            .fixedSize()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { posterHeight = max(1, $0) }
                            .scaleEffect(scale, anchor: .top)
                            .frame(width: width * scale, height: posterHeight * scale, alignment: .top)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .id(choices.reportPeriod.rawValue + String(bakery) + String(fit))
                }
            }
        }
        .padding(.vertical, 12)
        .alert("Could not save report", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func sheet(_ report: PeriodReport) -> some View {
        ReportPoster(report: report, bakery: bakery)
    }

    @MainActor private func export(_ report: PeriodReport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Nommeter-\(report.interval.start.formatted(Date.ISO8601FormatStyle(timeZone: AppCalendar.current.timeZone).year().month().day()))-\(AppLanguage.current.text(choices.reportPeriod.rawValue)).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let renderer = ImageRenderer(content: sheet(report)
                            .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            .environment(\.colorScheme, .light).environment(\.locale, AppLanguage.current.locale))
        renderer.scale = 2
        do {
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: url, options: .atomic)
        } catch { exportError = error.localizedDescription }
    }
}
