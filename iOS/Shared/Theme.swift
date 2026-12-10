import SwiftUI

/// Dark, rink-inspired palette. Cards float on a near-black background, with team colors as accents
/// and red reserved for live games.
enum Theme {
    static let background = Color(red: 0.047, green: 0.055, blue: 0.071)
    static let card = Color(red: 0.090, green: 0.102, blue: 0.125)
    static let cardRaised = Color(red: 0.125, green: 0.137, blue: 0.165)
    static let separator = Color.white.opacity(0.08)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.38)
    static let ice = Color(red: 0.353, green: 0.784, blue: 1.0)
    static let live = Color(red: 1.0, green: 0.27, blue: 0.23)
    static let win = Color(red: 0.30, green: 0.85, blue: 0.47)
}

extension Color {
    /// "#8A171B" / "8A171B" → Color. Falls back to gray for malformed input.
    init(hex: String?) {
        let s = (hex ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else {
            self = Color(white: 0.3)
            return
        }
        self = Color(
            red: Double((v >> 16) & 0xFF) / 255,
            green: Double((v >> 8) & 0xFF) / 255,
            blue: Double(v & 0xFF) / 255
        )
    }
}

/// Circular badge with a team's abbreviation on its color. Used where remote images can't load
/// (Live Activities) and as the placeholder behind logos.
struct TeamMonogram: View {
    let abbreviation: String
    let colorHex: String?
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: colorHex).gradient)
            Text(abbreviation)
                .font(.system(size: size * (abbreviation.count > 3 ? 0.26 : 0.32), weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(size * 0.1)
        }
        .frame(width: size, height: size)
    }
}
