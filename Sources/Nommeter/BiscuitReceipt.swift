import SwiftUI

struct BiscuitReceipt: View {
    let summary: CostSummary
    let date: Date
    let range: CostRange
    let period: String
    var earliest: Date? = nil
    var animatePrint = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var printed = true
    @State private var stamped = true
    @Environment(\.colorScheme) private var scheme
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false

    @Environment(\.bakeryCloth) private var cloth
    private var ink: Color {
        scheme == .dark ? Color(red: 0.98, green: 0.87, blue: 0.70) : Color(red: 0.32, green: 0.21, blue: 0.13)
    }

    private func printedDate(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.calendar = AppCalendar.current
        formatter.timeZone = formatter.calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: day)
    }

    private var dateLine: String {
        let start = range == .all ? earliest : CostMath.startDate(for: range, now: date)
        if let start, !AppCalendar.current.isDate(start, inSameDayAs: date) {
            return printedDate(start) + " – " + printedDate(date)
        }
        return printedDate(date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("Usage receipt").font(.system(.headline, design: .serif))
                Spacer()
                Text(dateLine).font(.caption.monospacedDigit())
            }
            rule
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow {
                    Text(period).gridColumnAlignment(.leading)
                    Text("Tokens")
                    if !hideCosts { Text("Cost") }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                row("Codex", summary.byProvider[.codex])
                if summary.byCodexAccount.count > 1 {
                    ForEach(AccountNames.sorted(Array(summary.byCodexAccount.keys)) { $0 }, id: \.self) { key in
                        row(AccountNames.codex(key), summary.byCodexAccount[key], account: true)
                    }
                }
                row("Claude Code", summary.byProvider[.claude])
                if ClaudeAccounts.hasSeveral || summary.byClaudeAccount.count > 1 {
                    ForEach(summary.byClaudeAccount.keys.sorted(by: ClaudeAccounts.order), id: \.self) { key in
                        row(AccountNames.claude(key), summary.byClaudeAccount[key], account: true)
                    }
                }
                if let bucket = summary.byProvider[.workBuddy] { row("WorkBuddy", bucket) }
                if let bucket = summary.byProvider[.antigravity] { row("Antigravity", bucket) }
                if let bucket = summary.byProvider[.opencode] { row("OpenCode", bucket) }
                if let bucket = summary.byProvider[.copilot] { row("Copilot CLI", bucket) }
                if let bucket = summary.byProvider[.qwen] { row("Qwen Code", bucket) }
                if let bucket = summary.byProvider[.kimi] { row("Kimi CLI", bucket) }
                if let bucket = summary.byProvider[.deepSeek] { row("DeepSeek Harness", bucket) }
                if let bucket = summary.byProvider[.gemini] { row("Gemini CLI", bucket) }
                if let bucket = summary.byProvider[.cline] { row("Cline", bucket) }
                rule.gridCellColumns(hideCosts ? 2 : 3).gridCellUnsizedAxes(.horizontal)
                row(AppLanguage.current.text("Total"), Bucket(cost: summary.total, tokens: summary.byProvider.values.reduce(0) { $0 + $1.tokens }))
                    .fontWeight(.bold)
            }
            HStack {
                Spacer()
                VStack(spacing: 2) {
                    Text(printedDate(date)).font(.system(size: 9, weight: .semibold, design: .monospaced))
                    BearImprint().frame(width: 24, height: 18)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(ink.opacity(0.7), lineWidth: 1))
                .rotationEffect(.degrees(-5))
                .scaleEffect(stamped ? 1 : 1.35)
                .opacity(stamped ? 1 : 0)
                .accessibilityHidden(true)
            }
        }
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(ink)
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 13)
        .background(cloth.paper(scheme), in: ReceiptPaper())
        .mask(alignment: .top) {
            Rectangle().scaleEffect(x: 1, y: printed ? 1 : 0.04, anchor: .top)
        }
        .task(id: reduceMotion ? nil : period) {
            guard animatePrint, !reduceMotion else {
                printed = true
                stamped = true
                return
            }
            printed = false
            stamped = false
            do {
                try await Task.sleep(for: .milliseconds(20))
                withAnimation(.easeOut(duration: 0.26)) { printed = true }
                try await Task.sleep(for: .milliseconds(260))
                withAnimation(.spring(duration: 0.24, bounce: 0.22)) { stamped = true }
            } catch { return }
        }
    }

    private var rule: some View {
        Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 1000, y: 0)) }
            .stroke(ink.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(height: 1).clipped().accessibilityHidden(true)
    }

    private func row(_ name: String, _ bucket: Bucket?, account: Bool = false) -> some View {
        GridRow {
            Text(verbatim: name).lineLimit(2)
                .padding(.leading, account ? 8 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: Fmt.tokens(bucket?.tokens ?? 0))
            if !hideCosts { Text(verbatim: Fmt.usd(bucket?.cost ?? 0)) }
        }
        .foregroundStyle(ink.opacity(account ? 0.78 : 1))
        .accessibilityElement(children: .combine)
    }
}

struct ReceiptPaper: Shape {
    func path(in rect: CGRect) -> Path {
        let n = max(1, Int(rect.width / 9))
        var p = Path()
        p.move(to: rect.origin)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        for i in (0..<n).reversed() {
            let x = rect.minX + CGFloat(i) * rect.width / CGFloat(n)
            p.addLine(to: CGPoint(x: x + rect.width/CGFloat(n), y: rect.maxY-3))
            p.addLine(to: CGPoint(x: x + rect.width/CGFloat(n)/2, y: rect.maxY))
        }
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY-3))
        p.closeSubpath()
        return p
    }
}

// Outline traced in the butter biscuit sprite's frontal proportions.
// Mirror one side so the two round ears print alike even at receipt size.
struct BearImprint: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 75)
            var side = Path()
            side.move(to: CGPoint(x: 50, y: 9))
            side.addQuadCurve(to: CGPoint(x: 34, y: 11), control: CGPoint(x: 42, y: 9))
            side.addCurve(to: CGPoint(x: 6, y: 29), control1: CGPoint(x: 22, y: -10),
                          control2: CGPoint(x: -6, y: 7))
            side.addCurve(to: CGPoint(x: 4, y: 56), control1: CGPoint(x: 2, y: 37),
                          control2: CGPoint(x: 1, y: 47))
            side.addCurve(to: CGPoint(x: 50, y: 72), control1: CGPoint(x: 9, y: 69),
                          control2: CGPoint(x: 29, y: 72))
            var outline = side
            outline.addPath(side, transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 100, ty: 0))
            context.stroke(outline, with: .foreground, style: StrokeStyle(lineWidth: 4.6, lineCap: .round, lineJoin: .round))
            for x in [32.0, 68.0] {
                context.fill(Path(ellipseIn: CGRect(x: x-3.3, y: 36, width: 6.6, height: 6.6)), with: .foreground)
            }
            var nose = Path()
            nose.move(to: CGPoint(x: 45.5, y: 43))
            nose.addQuadCurve(to: CGPoint(x: 54.5, y: 43), control: CGPoint(x: 50, y: 42))
            nose.addQuadCurve(to: CGPoint(x: 50, y: 50), control: CGPoint(x: 55, y: 45))
            nose.addQuadCurve(to: CGPoint(x: 45.5, y: 43), control: CGPoint(x: 45, y: 45))
            context.fill(nose, with: .foreground)
        }
    }
}
