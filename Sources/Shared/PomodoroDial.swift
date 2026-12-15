import SwiftUI

struct PomodoroDial: View {
    let bake: FocusBake?
    let minutes: Int
    let date: Date
    var language: AppLanguage = .current

    var body: some View {
        let done = bake.map { date >= $0.end } ?? false
        let remaining = bake.map { 1 - $0.progress(at: date) } ?? 1
        let tint: Color = done ? .teal : .red
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().stroke(.primary.opacity(0.09), lineWidth: 5)
                Circle().trim(from: 0, to: done ? 1 : remaining)
                    .stroke(tint.gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                ForEach(0..<60, id: \.self) { index in
                    let major = index.isMultiple(of: 5)
                    Capsule().fill(.primary.opacity(major ? 0.44 : 0.17))
                        .frame(width: major ? 1.5 : 1, height: major ? 6 : 3)
                        .offset(y: -side / 2 + (major ? 10 : 8.5))
                        .rotationEffect(.degrees(Double(index) * 6))
                }
                VStack(spacing: side * 0.025) {
                    Image(systemName: done ? "checkmark.circle.fill" : "timer")
                        .font(.system(size: side * 0.125, weight: .medium)).foregroundStyle(tint)
                    Group {
                        if let bake, !done {
                            Text(timerInterval: bake.start...bake.end, countsDown: true, showsHours: false)
                        } else {
                            Text(verbatim: done ? "00:00" : String(format: "%02d:00", minutes))
                        }
                    }
                    .font(.system(size: side * 0.212, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
                    .frame(width: side * 0.73).multilineTextAlignment(.center)
                    Group {
                        if let bake, !done {
                            HStack(spacing: 3) {
                                Image(systemName: "flag.checkered")
                                Text(bake.end, style: .time)
                            }
                        } else {
                            Text(language.text(done ? "Complete" : "Pomodoro"))
                        }
                    }
                    .font(.system(size: side * 0.088, weight: .medium))
                    .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(width: side, height: side)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .padding(4)
    }
}
