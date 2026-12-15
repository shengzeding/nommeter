import SwiftUI

/// The small mark beside each tool's name: a dot in the tool's meter colour for the current skin (in the
/// System skin Codex teal and Claude orange, as in the charts). No vendor logos.
struct ProviderMark: View {
    enum Tool { case codex, claude }

    let tool: Tool
    var size: CGFloat = 16
    @Environment(\.bakeryCloth) private var cloth
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = skin.palette(skin.forcedScheme ?? scheme, cloth: cloth)
        // The frame keeps the old mark's footprint, so rows line up as before.
        Circle()
            .fill(tool == .codex ? palette.codex : palette.claude)
            .frame(width: size * 0.6, height: size * 0.6)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
