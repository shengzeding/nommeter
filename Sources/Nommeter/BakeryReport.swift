import SwiftUI

struct BakeryReportHeader: View {
    private static let nom = Bundle.main.url(forResource: "ShopkeeperTray", withExtension: "webp")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        if let nom = Self.nom {
            Image(nsImage: nom).resizable().scaledToFit()
                .frame(width: 94, height: 84).accessibilityHidden(true)
        }
    }

    static func heading(_ period: ReportPeriod) -> String {
        switch period {
        case .week: AppLanguage.current.text("The Weekly Bakery")
        case .month: AppLanguage.current.text("The Monthly Bakery")
        case .year: AppLanguage.current.text("The Yearly Bakery")
        }
    }
}

struct BakeryReportFooter: View {
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Thanks for baking!").font(.system(.headline, design: .serif))
                Text(verbatim: "nom nom nom").font(.system(.caption, design: .monospaced)).opacity(0.7)
            }
            Spacer()
            BearImprint().frame(width: 34, height: 26)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .overlay(Capsule().strokeBorder(lineWidth: 1.2))
                .rotationEffect(.degrees(-6)).accessibilityHidden(true)
        }
    }
}
