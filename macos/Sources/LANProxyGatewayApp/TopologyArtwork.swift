import SwiftUI

// Paths and flight markers use the same ports and cubic control points.
struct TopologyWire {
    let start: CGPoint
    let end: CGPoint
    let first: CGPoint
    let second: CGPoint

    init?(_ link: TopologyLink, positions: [String: CGPoint]) {
        guard let a = positions[link.source], let b = positions[link.target] else { return nil }
        if link.source == "learning" {
            start = CGPoint(x: a.x, y: a.y - 22)
            end = CGPoint(x: b.x, y: b.y + 70)
        } else {
            start = CGPoint(x: a.x + Self.radius(link.source), y: a.y)
            end = CGPoint(x: b.x - Self.radius(link.target), y: b.y)
        }
        let mid = (start.x + end.x) / 2
        first = CGPoint(x: mid, y: start.y)
        second = CGPoint(x: mid, y: end.y)
    }

    private static func radius(_ id: String) -> CGFloat {
        switch id {
        case "rules": return 34
        case "internet": return 26
        case "policy": return 24
        default: return 21
        }
    }

    var path: Path {
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: first, control2: second)
        return path
    }

    func point(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        func interpolate(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
            u*u*u*a + 3*u*u*t*b + 3*u*t*t*c + t*t*t*d
        }
        return CGPoint(x: interpolate(start.x, first.x, second.x, end.x),
                       y: interpolate(start.y, first.y, second.y, end.y))
    }
}

struct TopologyBackdrop: View {
    let positions: [String: CGPoint]
    let routes: TopologyRoutes
    let focus: String?
    let proxyDown: Bool
    @Environment(\.consolePalette) private var theme

    private func tint(_ link: TopologyLink) -> Color {
        if link.target == "reject" { return theme.coral }
        if link.source == "proxy" || link.target == "proxy" { return proxyDown ? theme.coral : .blue }
        if link.source == "direct" || link.target == "direct" { return theme.lime }
        return theme.cyan
    }

    var body: some View {
        Canvas { context, size in
            var dots = Path()
            for x in stride(from: 10.0, to: size.width, by: 20) {
                for y in stride(from: 44.0, to: size.height, by: 20) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.45, height: 1.45))
                }
            }
            context.fill(dots, with: .color(theme.muted.opacity(0.14)))

            for link in routes.wiring {
                guard let wire = TopologyWire(link, positions: positions) else { continue }
                let traced = routes.focused.links.contains(link)
                let related = focus == link.source || focus == link.target
                let color = traced ? tint(link) : theme.muted
                let alpha = traced ? (focus == nil ? 0.77 : 1.0) : related ? 0.55 : focus == nil ? 0.27 : 0.13
                let path = wire.path
                if traced {
                    context.stroke(path, with: .color(color.opacity(focus == nil ? 0.075 : 0.16)), lineWidth: 7)
                }
                context.stroke(path, with: .color(color.opacity(alpha)),
                               style: StrokeStyle(lineWidth: traced ? 1.9 : 1.1, lineCap: .round,
                                                  dash: traced ? [] : [3, 4]))
                if traced {
                    // Point the arrow along the local tangent, including on steep branches.
                    let p = wire.point(0.56)
                    let before = wire.point(0.54)
                    let angle = atan2(p.y - before.y, p.x - before.x)
                    var marker = Path()
                    let tip = CGPoint(x: p.x + 2 * cos(angle), y: p.y + 2 * sin(angle))
                    func wing(_ delta: CGFloat) -> CGPoint {
                        CGPoint(x: tip.x - 5.8 * cos(angle + delta), y: tip.y - 5.8 * sin(angle + delta))
                    }
                    marker.move(to: wing(0.6))
                    marker.addLine(to: tip)
                    marker.addLine(to: wing(-0.6))
                    context.stroke(marker, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    for port in [wire.start, wire.end] {
                        context.fill(Path(ellipseIn: CGRect(x: port.x - 2.6, y: port.y - 2.6, width: 5.2, height: 5.2)),
                                     with: .color(color))
                    }
                }
            }
        }
        .background {
            if let hub = positions["rules"] {
                RadialGradient(colors: [theme.cyan.opacity(theme.isDark ? 0.14 : 0.09), .clear],
                               center: .center, startRadius: 16, endRadius: 125)
                    .frame(width: 250, height: 250).position(hub)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A stacked routing switch. The upper plate and two lower rims share a bevel.
private struct RoutingPlate: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: 0.42*w, y: 0.04*h))
        p.addQuadCurve(to: CGPoint(x: 0.58*w, y: 0.04*h), control: CGPoint(x: w/2, y: -0.02*h))
        p.addLine(to: CGPoint(x: 0.96*w, y: 0.41*h))
        p.addQuadCurve(to: CGPoint(x: 0.96*w, y: 0.59*h), control: CGPoint(x: 1.04*w, y: h/2))
        p.addLine(to: CGPoint(x: 0.58*w, y: 0.96*h))
        p.addQuadCurve(to: CGPoint(x: 0.42*w, y: 0.96*h), control: CGPoint(x: w/2, y: 1.02*h))
        p.addLine(to: CGPoint(x: 0.04*w, y: 0.59*h))
        p.addQuadCurve(to: CGPoint(x: 0.04*w, y: 0.41*h), control: CGPoint(x: -0.04*w, y: h/2))
        p.closeSubpath()
        return p
    }
}

struct TopologySymbol: View {
    let id: String
    let icon: String
    let highlighted: Bool
    let hovered: Bool
    let alarm: Bool
    @Environment(\.consolePalette) private var theme

    private var tint: Color {
        if alarm || id == "reject" { return theme.coral }
        switch id {
        case "proxy": return theme.isDark ? Color(hex: 0x78afff) : .blue
        case "learning": return theme.isDark ? Color(hex: 0xc3a1ff) : .purple
        case "direct": return theme.lime
        case "policy", "rules", "internet": return theme.cyan
        default: return highlighted || hovered ? theme.cyan : theme.muted
        }
    }

    var body: some View {
        ZStack {
            if id == "rules" {
                ForEach([2, 1, 0], id: \.self) { layer in
                    let base = layer == 0 ? tint : theme.panelRaised
                    RoutingPlate()
                        .fill(LinearGradient(colors: [base, layer == 0 ? tint.opacity(0.73) : theme.canvas],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(RoutingPlate().stroke(layer == 0 ? Color.white.opacity(0.55) : tint.opacity(0.78),
                                                        lineWidth: 1.25))
                        .frame(width: 68, height: 40)
                        .offset(y: CGFloat(layer - 1) * 9)
                }
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 19, weight: .bold)).rotationEffect(.degrees(90))
                    .foregroundStyle(theme.isDark ? theme.canvas : .white)
                    .offset(y: -9)
            } else if id == "internet" {
                Circle().fill(theme.panel).frame(width: 52, height: 52)
                    .overlay(Circle().stroke(tint.opacity(0.46)))
                Circle().stroke(tint.opacity(0.36), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .frame(width: 62, height: 62)
                Image(systemName: "globe").font(.system(size: 32, weight: .light)).foregroundStyle(tint)
            } else {
                let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                let size: CGFloat = id == "policy" ? 48 : 42
                shape.fill(theme.panel)
                    .overlay(shape.fill(LinearGradient(colors: [tint.opacity(hovered ? 0.29 : highlighted ? 0.17 : 0.08),
                                                               tint.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .overlay(shape.strokeBorder(tint.opacity(hovered || alarm ? 0.95 : highlighted ? 0.54 : 0.29), lineWidth: 1))
                    .frame(width: size, height: size)
                Image(systemName: icon).font(.system(size: id == "policy" ? 22 : 19, weight: .medium))
                    .foregroundStyle(tint)
            }
        }
        .frame(height: 60)
        .shadow(color: tint.opacity(hovered ? 0.36 : id == "rules" ? 0.18 : 0), radius: hovered ? 9 : 14)
        .accessibilityHidden(true)
    }
}
