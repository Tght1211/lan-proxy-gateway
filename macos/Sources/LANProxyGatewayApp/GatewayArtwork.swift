import SwiftUI

/// Scales from an inline access guide to the first-run illustration.
struct GatewayArtwork: View {
    @Environment(\.consolePalette) private var palette
    var body: some View {
        Canvas { ctx, size in
            let scale = min(size.width / 220, size.height / 150)
            ctx.translateBy(x: (size.width - scale * 220) / 2, y: (size.height - scale * 150) / 2)
            ctx.scaleBy(x: scale, y: scale)

            func polygon(_ coordinates: [(Double, Double)]) -> Path {
                Path { path in
                    path.addLines(coordinates.map { CGPoint(x: $0.0, y: $0.1) })
                    path.closeSubpath()
                }
            }
            for i in 0...2 {
                let rect = CGRect(x: 7 + 14 * i, y: 53 + 7 * i, width: 206 - 28 * i, height: 91 - 14 * i)
                ctx.stroke(Path(ellipseIn: rect), with: .color(palette.blue.opacity(0.28)), lineWidth: 1)
            }
            for index in 0...2 {
                let y = 86.0 - Double(index) * 19
                let face = polygon([(48,y), (110,y+28), (110,y+43), (48,y+15)])
                let side = polygon([(110,y+28), (172,y), (172,y+15), (110,y+43)])
                let lid = polygon([(48,y), (110,y-28), (172,y), (110,y+28)])
                let shade = [palette.upload, palette.blue, palette.cyan][index]
                ctx.fill(face, with: .color(Color(red: 0.10, green: 0.21, blue: 0.34)))
                ctx.fill(side, with: .color(Color(red: 0.08, green: 0.13, blue: 0.23)))
                ctx.fill(lid, with: .linearGradient(Gradient(colors: [shade, palette.blue]),
                                                    startPoint: CGPoint(x: 85, y: y-20), endPoint: CGPoint(x: 140, y: y+20)))
                ctx.stroke(lid, with: .color(.white.opacity(0.55)), lineWidth: 1)
                for i in 0...2 {
                    let dot = CGRect(x: 55 + Double(i)*8, y: y+10+Double(i)*3.6, width: 4, height: 4)
                    ctx.fill(Path(ellipseIn: dot), with: .color(i == 0 ? .white : shade))
                }
                for i in 0..<6 {
                    let x = Double(i) * 4
                    ctx.fill(Path(CGRect(x: 142+x, y: y+17-x*0.45, width: 2, height: 6)), with: .color(.black.opacity(0.6)))
                }
            }
            for i in 0...2 {
                let y = 37.0 + Double(i) * 7
                var path = Path()
                path.addLines([CGPoint(x: 94, y: y+7), CGPoint(x: 110, y: y), CGPoint(x: 126, y: y+7)])
                ctx.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
        .background { Ellipse().fill(palette.blue.opacity(0.10)).blur(radius: 14) }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
