import SwiftUI

enum InTheme {
    static let background = LinearGradient(colors: [Color(red: 0.055, green: 0.062, blue: 0.060), .black], startPoint: .top, endPoint: .bottom)
    static let yellow = Color(red: 0.95, green: 0.76, blue: 0.02)
    static let green = Color(red: 0.15, green: 0.78, blue: 0.32)
    static let accent = LinearGradient(colors: [yellow, green], startPoint: .leading, endPoint: .trailing)
    static let wireHex = [0xff6466,0xff9552,0xffc751,0xe8ed55,0xa8ee52,0x4ee990,0x36deb9,0x4ed8f5,
                          0x589fff,0x817cff,0xb77cff,0xe075f9,0xf36fba,0xff7492,0x8dd0ff,0xf4e2ad]
    static func wire(_ id: Int) -> Color {
        guard id > 0 else { return .gray }
        if id > 16 {
            return Color(hue: (Double(id) * 0.618034).truncatingRemainder(dividingBy: 1),
                         saturation: 0.62, brightness: 0.99)
        }
        let rgb = wireHex[id - 1]
        return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }
}

struct BrandLogo: View {
    var body: some View {
        VStack(spacing: 3) {
            (Text("In") + Text(".").foregroundColor(.yellow) + Text("Kumo"))
                .font(.system(size: 24, weight: .semibold, design: .rounded))
            Capsule()
                .fill(LinearGradient(colors: [.yellow, .green], startPoint: .leading, endPoint: .trailing))
                .frame(width: 74, height: 2)
        }.accessibilityElement(children: .ignore).accessibilityLabel("In.Kumo")
    }
}
