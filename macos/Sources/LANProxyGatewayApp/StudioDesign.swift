import SwiftUI

struct StudioButtonStyle: ButtonStyle {
    @Environment(\.consolePalette) private var palette
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        ConsoleButton(configuration: configuration, tint: primary ? palette.cyan : nil)
    }
}

struct ConsoleButton: View {
    @Environment(\.consolePalette) private var palette
    let configuration: ButtonStyleConfiguration
    let tint: Color?
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: palette.radiusSmall, style: .continuous)
        configuration.label
            .font(.system(size: 12.5, weight: tint == nil ? .medium : .semibold))
            .foregroundStyle(tint == nil ? palette.text : palette.isDark ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 31)
            .background(tint ?? palette.panelRaised, in: shape)
            .overlay(shape.strokeBorder(hovering && enabled ? palette.cyan :
                        tint == nil ? palette.border : .clear, lineWidth: palette.borderWidth))
            .brightness(hovering && enabled ? (palette.isDark ? 0.05 : -0.04) : 0)
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.7 : 1)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

struct StudioTabs: View {
    @Environment(\.consolePalette) private var palette
    let title: String
    @Binding var selection: String
    let items: [(String, String, String)]
    var compact = false
    var body: some View {
        let containerShape = RoundedRectangle(cornerRadius: compact ? 9 : 12, style: .continuous)
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                let isSelected = selection == item.0
                let tabShape = RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
                Button { selection = item.0 } label: {
                    HStack(spacing: 7) {
                        if !item.2.isEmpty {
                            StudioIcon(item.2)
                                .frame(width: compact ? 14 : 15, height: compact ? 14 : 15)
                                .foregroundStyle(isSelected ? palette.cyan : palette.muted)
                        }
                        Text(item.1)
                            .font(.system(size: compact ? 12 : 12.5, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? palette.text : palette.muted)
                    .padding(.horizontal, compact ? 11 : 14)
                    .padding(.vertical, compact ? 6 : 9)
                    .background(isSelected ? palette.panelRaised : .clear)
                    .overlay(
                        tabShape.stroke(isSelected ? palette.border.opacity(0.9) : .clear, lineWidth: 0.8)
                    )
                    .clipShape(tabShape)
                    .shadow(color: isSelected ? Color.black.opacity(palette.isDark ? 0.25 : 0.06) : .clear, radius: 4, y: 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.1)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(compact ? 3 : 4)
        .background(palette.panel)
        .overlay(containerShape.stroke(palette.border.opacity(0.85), lineWidth: 0.8))
        .clipShape(containerShape)
    }
}

struct StudioTag: View {
    let text: String
    var tint = Theme.cyan
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(tint)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(tint.opacity(0.13)).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct StudioSelect: View {
    @Environment(\.consolePalette) private var palette
    let title: String
    @Binding var selection: String
    let options: [(String, String)]
    var compact = false
    private var value: String { options.first { $0.0 == selection }?.1 ?? selection }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.0) { option in
                    Text(option.1).tag(option.0)
                }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Text(value).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(palette.muted)
            }
            .font(.system(size: compact ? 12 : 13)).foregroundStyle(palette.text)
            .padding(.horizontal, compact ? 9 : 11).frame(height: compact ? 30 : 36)
            .background(palette.panelRaised, in: RoundedRectangle(cornerRadius: palette.radiusSmall))
            .overlay(RoundedRectangle(cornerRadius: palette.radiusSmall).stroke(palette.border))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .accessibilityLabel(title).accessibilityValue(value)
        .help("\(title) · \(value)")
    }
}

/// Bare, consistent outline icons. Active traffic changes the icon's stroke and
/// small signal marks, rather than drawing a rectangular glow around it.
struct StudioIcon: View {
    let name: String
    var active = false
    init(_ name: String, active: Bool = false) { self.name = name; self.active = active }
    func outline(in rect: CGRect) -> Path {
        StudioSymbol(name: name, active: active).path(in: rect)
    }
    var body: some View {
        StudioSymbol(name: name, active: active)
            .stroke(style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round))
            .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

private struct StudioSymbol: Shape {
    let name: String
    let active: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func line(_ points: [(Double,Double)]) {
            guard let first = points.first else { return }
            p.move(to: CGPoint(x:first.0,y:first.1))
            for pt in points.dropFirst() { p.addLine(to:CGPoint(x:pt.0,y:pt.1)) }
        }
        func box(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double = 1.5) {
            p.addRoundedRect(in:CGRect(x:x,y:y,width:w,height:h),cornerSize:CGSize(width:r,height:r))
        }
        func circle(_ x:Double,_ y:Double,_ r:Double) { p.addEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)) }
        switch name {
        case "wifi":
            for (y,w) in [(5.0,10.0),(9.0,7.0),(13.0,4.0)] {
                p.move(to:CGPoint(x:12-w,y:y+3));p.addQuadCurve(to:CGPoint(x:12+w,y:y+3),control:CGPoint(x:12,y:y-3))
            }
            circle(12,20,0.45)
        case "wifi.router", "gateway-wifi":
            box(3,15,18,6); circle(7,18,0.3);circle(11,18,0.3)
            p.move(to:CGPoint(x:7,y:7));p.addQuadCurve(to:CGPoint(x:17,y:7),control:CGPoint(x:12,y:2))
            p.move(to:CGPoint(x:9,y:10));p.addQuadCurve(to:CGPoint(x:15,y:10),control:CGPoint(x:12,y:7))
            circle(12,13,0.3)
        case "cable.connector", "ethernet", "server.rack":
            line([(4,4),(20,4),(20,15),(15,20),(9,20),(4,15),(4,4)])
            for x in [8.0,12.0,16.0] { line([(x,7),(x,10)]) }
        case "iphone", "smartphone": box(6,2,12,20,2);circle(12,18,0.35)
        case "ipad.landscape": box(2,5,20,14,2);circle(19,12,0.35)
        case "gamecontroller.fill", "gamecontroller", "switch":
            p.move(to:CGPoint(x:6,y:6));p.addLine(to:CGPoint(x:18,y:6))
            p.addQuadCurve(to:CGPoint(x:21,y:9),control:CGPoint(x:20,y:6))
            p.addLine(to:CGPoint(x:23,y:18));p.addQuadCurve(to:CGPoint(x:19,y:20),control:CGPoint(x:23,y:22))
            line([(19,20),(15,16),(9,16),(5,20)])
            p.move(to:CGPoint(x:5,y:20));p.addQuadCurve(to:CGPoint(x:1,y:18),control:CGPoint(x:0,y:22))
            p.addLine(to:CGPoint(x:3,y:9));p.addQuadCurve(to:CGPoint(x:6,y:6),control:CGPoint(x:4,y:6))
            line([(6,11),(10,11)]);line([(8,9),(8,13)]);circle(16,10,0.3);circle(19,13,0.3)
        case "appletv.fill", "tv":
            box(1.5, 4, 21, 14, 2)
            line([(7, 18), (5, 21)])
            line([(17, 18), (19, 21)])
        case "laptopcomputer":
            box(3, 4, 18, 13, 1.5)
            line([(1, 19), (3, 20), (21, 20), (23, 19)])
        case "desktopcomputer", "desktopcomputer.and.macbook":
            box(2,3,20,14,1.5);line([(12,17),(12,21)]);line([(8,21),(16,21)])
        case "cloud":
            p.move(to:CGPoint(x:7,y:19));p.addCurve(to:CGPoint(x:5,y:8),control1:CGPoint(x:-1,y:18),control2:CGPoint(x:0,y:9))
            p.addCurve(to:CGPoint(x:17,y:7),control1:CGPoint(x:6,y:0),control2:CGPoint(x:15,y:0))
            p.addCurve(to:CGPoint(x:20,y:19),control1:CGPoint(x:25,y:6),control2:CGPoint(x:26,y:19))
            p.addLine(to:CGPoint(x:7,y:19))
        case "globe", "globe.americas":
            circle(12,12,10);line([(2,12),(22,12)])
            p.move(to:CGPoint(x:12,y:2));p.addCurve(to:CGPoint(x:12,y:22),control1:CGPoint(x:5,y:7),control2:CGPoint(x:5,y:17))
            p.addCurve(to:CGPoint(x:12,y:2),control1:CGPoint(x:19,y:17),control2:CGPoint(x:19,y:7))
        case "nosign", "ban": circle(12,12,10);line([(5,5),(19,19)])
        case "slider.horizontal.3", "settings":
            for (y,x) in [(5.0,9.0),(12.0,16.0),(19.0,8.0)] {
                line([(2,y),(x-2,y)]);line([(x+2,y),(22,y)]);line([(x,y-3),(x,y+3)])
            }
        case "arrow.triangle.branch", "split":
            line([(12,22),(12,13),(5,6),(2,6)]);line([(12,13),(19,6),(22,6)])
            line([(2,11),(2,6),(7,6)]);line([(17,6),(22,6),(22,11)])
        case "sparkles":
            line([(13,3),(15,10),(22,12),(15,14),(13,21),(11,14),(4,12),(11,10),(13,3)])
            line([(4,2),(4,6)]);line([(2,4),(6,4)])
        case "route":
            circle(4,5,2);circle(20,19,2);line([(7,5),(18,5)])
            p.move(to:CGPoint(x:18,y:5));p.addCurve(to:CGPoint(x:18,y:12),control1:CGPoint(x:23,y:5),control2:CGPoint(x:23,y:12))
            p.addLine(to:CGPoint(x:6,y:12));p.addCurve(to:CGPoint(x:6,y:19),control1:CGPoint(x:1,y:12),control2:CGPoint(x:1,y:19));p.addLine(to:CGPoint(x:17,y:19))
        case "activity": line([(1,12),(6,12),(9,3),(14,21),(17,12),(23,12)])
        case "list.bullet.rectangle", "list.bullet.rectangle.portrait": box(4,2,16,20);for y in [7.0,12.0,17.0] {line([(8,y),(16,y)])}
        case "arrow.clockwise":
            p.addArc(center:CGPoint(x:12,y:12),radius:8,startAngle:.degrees(-60),endAngle:.degrees(240),clockwise:false);line([(20,4),(20,10),(14,10)])
        default:
            box(9,2,6,5,1);line([(12,7),(12,12),(4,12),(4,16)]);line([(12,12),(20,12),(20,16)])
            box(1,16,6,6,1);box(17,16,6,6,1)
        }
        if active && name != "wifi" && name != "wifi.router" { circle(21,3,0.8) }
        let side = min(rect.width, rect.height)
        return p.applying(CGAffineTransform(scaleX:side/24,y:side/24)).offsetBy(dx:rect.midX-side/2,dy:rect.midY-side/2)
    }
}

struct StudioFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).font(.system(size:12)).padding(10).background(Theme.panelRaised)
            .overlay(RoundedRectangle(cornerRadius:7).stroke(Theme.border,lineWidth:0.8))
            .clipShape(RoundedRectangle(cornerRadius:7))
    }
}
