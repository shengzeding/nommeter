import AppKit
import SwiftUI

/// Replaces the actual AppKit scrollbar, including when macOS always shows scrollbars. With `warm` off (the
/// classic System skin) the panel keeps, or gets back, the native scrollbar.
struct WarmScrollBarInstaller: NSViewRepresentable {
    var warm = true
    var tint: NSColor?

    func makeNSView(context: Context) -> ScrollBarAnchor { ScrollBarAnchor() }
    func updateNSView(_ view: ScrollBarAnchor, context: Context) {
        view.warm = warm
        view.tint = tint
        view.scheduleInstall()
    }

    final class ScrollBarAnchor: NSView {
        var warm = true
        var tint: NSColor?
        /// The scroll view's own scroller, put back when the warm one is turned off.
        private var native: NSScroller?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleInstall()
        }
        func scheduleInstall() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let scroll = self.enclosingScrollView else { return }
                let isWarm = scroll.verticalScroller is WarmScroller
                if self.warm, let existing = scroll.verticalScroller as? WarmScroller {
                    existing.barColor = self.tint
                    existing.needsDisplay = true
                    return
                }
                if self.warm && !isWarm {
                    self.native = scroll.verticalScroller
                    let scroller = WarmScroller()
                    scroller.barColor = self.tint
                    scroller.controlSize = .small
                    scroll.verticalScroller = scroller
                } else if !self.warm && isWarm {
                    let scroller = self.native ?? NSScroller()
                    scroller.scrollerStyle = scroll.scrollerStyle
                    scroll.verticalScroller = scroller
                } else {
                    return
                }
                // A scroller swapped in after layout has no frame or knob size until the scroll view lays it out.
                scroll.tile()
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }
}

final class WarmScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    var barColor: NSColor?
    override func drawKnob() {
        let rect = rect(for: .knob)
        guard rect.height > 0 else { return }
        let width: CGFloat = 6
        let bar = NSRect(x: rect.midX - width / 2, y: rect.minY + 2,
                         width: width, height: max(4, rect.height - 4))
        (barColor ?? NSColor(srgbRed: 0.70, green: 0.48, blue: 0.30, alpha: 1)).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}
