import SwiftUI

/// The app icon: a profile grid whose nine tiles share one warm palette. Rendered to AppIcon.png by the self-test.
struct AppIconArt: View {
    static let tiles: [UInt32] = [
        0xF1D9C0, 0xE9B48E, 0xC98E6A,
        0xDCC3A8, 0xB7836A, 0x8E5F4C,
        0xA9876F, 0x6F4A3C, 0x3E2A23,
    ]

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            let gap = s * 0.022
            let tileW = (s * 0.62 - gap * 2) / 3
            let tileH = tileW * 4 / 3
            ZStack {
                Color(hex: 0x0B0B0C)
                VStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: gap) {
                            ForEach(0..<3, id: \.self) { col in
                                RoundedRectangle(cornerRadius: s * 0.022, style: .continuous)
                                    .fill(Color(hex: Self.tiles[row * 3 + col]))
                                    .frame(width: tileW, height: tileH)
                            }
                        }
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
