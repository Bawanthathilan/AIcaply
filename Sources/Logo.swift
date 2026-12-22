import SwiftUI

/// AIcaply's own mark: usage bars with the "now" line. Tools/MakeIcon.swift draws the app icon from it.
struct LogoMark: View {
    var size: CGFloat

    var body: some View {
        let unit = size / 24
        ZStack {
            RoundedRectangle(cornerRadius: unit * 5.4, style: .continuous).fill(Color(hex: 0x1565C0))
            HStack(spacing: unit * 1.5) {
                bar(0xFFFFFF, 9)
                bar(0xFFFFFF, 9)
                bar(0xFFFFFF, 15)
                bar(0x7FB2EA, 9)
                bar(0x7FB2EA, 9)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func bar(_ color: UInt32, _ height: CGFloat) -> some View {
        let unit = size / 24
        return RoundedRectangle(cornerRadius: unit * 0.9).fill(Color(hex: color)).frame(width: unit * 2, height: unit * height)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
