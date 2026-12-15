import SwiftUI

struct CrumbSlider: View {
    @Binding var value: Double
    let tint: Color
    var range: ClosedRange<Double> = 0...100
    var label: LocalizedStringKey = "Sample quota left"
    var onEditingChanged: (Bool) -> Void = { _ in }
    @GestureState private var dragging = false

    static let bear: NSImage? = {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="-12 -12 24 24" width="84" height="84">
        <defs>\(BiscuitArtwork.definitions(weekly: false))</defs>
        <path d="\(BiscuitArtwork.bear)" fill="url(#baked)" stroke="\(BiscuitArtwork.crust)" stroke-width=".8"/>
        \(BiscuitArtwork.face(index: 0))</svg>
        """
        return NSImage(data: Data(svg.utf8))
    }()

    var body: some View {
        GeometryReader { geo in
            let length = max(1, geo.size.width - 28)
            let span = range.upperBound - range.lowerBound
            let filled = length * (value - range.lowerBound) / span
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.1)).frame(width: length, height: 4)
                Capsule().fill(tint).frame(width: filled, height: 4)
                ForEach(1...12, id: \.self) { index in
                    let x = length * CGFloat(index) / 12
                    if x > filled + 11 {
                        Circle().fill(Color(red: 0.81, green: 0.53, blue: 0.22))
                            .frame(width: 5, height: 5).offset(x: x - 2.5)
                    }
                }
                if let bear = Self.bear {
                    Image(nsImage: bear).resizable().frame(width: 28, height: 28).offset(x: filled - 14)
                } else {
                    Circle().fill(tint).frame(width: 20, height: 20).offset(x: filled - 10)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { drag in
                    let fraction = min(1, max(0, (drag.location.x - 14) / length))
                    value = (range.lowerBound + fraction * span).rounded()
                })
            .onChange(of: dragging) { _, active in onEditingChanged(active) }
        }
        .frame(height: 30)
        .focusable()
        .onKeyPress(.leftArrow) { value = max(range.lowerBound, value - 1); return .handled }
        .onKeyPress(.rightArrow) { value = min(range.upperBound, value + 1); return .handled }
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: 1) { Text(label) }
        }
    }
}
