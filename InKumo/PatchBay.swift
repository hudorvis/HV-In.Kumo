import SwiftUI

struct PatchBay: View {
    @ObservedObject var router: RouterStore
    var tinted: Bool
    private var matrix: Matrix { router.matrix }
    private var selection: Selection { router.selection }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 680
            let count = max(matrix.inputs.count, matrix.outputs.count)
            let pitch = max(44, min(68, (geo.size.height - 31) / CGFloat(count)))
            let column = floor(geo.size.width * (wide ? 0.345 : 0.383))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    heading("SOURCES", matrix.inputs.count, InTheme.yellow)
                        .frame(width: column)
                    Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4)).frame(maxWidth: .infinity)
                    heading("DESTINATIONS", matrix.outputs.count, InTheme.green)
                        .frame(width: column)
                }.frame(height: 31)
                ScrollView {
                    ZStack(alignment: .top) {
                        cables(pitch: pitch, wide: wide).padding(.horizontal, column)
                        HStack(alignment: .top, spacing: 0) {
                            ports(true, pitch, wide).frame(width: column)
                            Spacer(minLength: 0)
                            ports(false, pitch, wide).frame(width: column)
                        }
                    }
                    .frame(width: geo.size.width, height: pitch * CGFloat(count), alignment: .top)
                }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func heading(_ title: String, _ n: Int, _ colour: Color) -> some View {
        HStack(spacing: 5) {
            Text(title).tracking(1.1).foregroundStyle(colour)
            Spacer(minLength: 1)
            Text("\(n)").monospacedDigit().foregroundStyle(.white.opacity(0.65))
        }.font(.system(size: 11, weight: .bold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 7)
    }

    private func ports(_ input: Bool, _ pitch: CGFloat, _ wide: Bool) -> some View {
        let names = input ? matrix.inputs : matrix.outputs
        let highlighted = selection.highlightedSource(on: matrix)
        return VStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { index in
                let id = index + 1
                let state = input ? OutputState(source: id, locked: false) : matrix.routes[index]
                let destinations = input ? matrix.destinations(for: id) : []
                let current = input ? destinations.count : state.source
                let all = destinations.isEmpty ? "Unrouted" : destinations.joined(separator: " · ")
                let subtitle = router.mode == .live ? (input ? all : matrix.input(current)) : ""
                let picked = (input ? highlighted : selection.destination) == id
                let linked = !input && selection.destination == nil && selection.source == state.source
                let channel = ChannelID(input: input, number: id)
                PortRow(input: input, number: id, title: names[index],
                        detail: subtitle, first: destinations.first, extra: max(0, destinations.count - 1),
                        colour: InTheme.wire(state.source), connected: current != 0,
                        picked: picked, linked: linked, locked: state.locked,
                        tinted: tinted, wide: wide, height: pitch)
                    .gesture(LongPressGesture(minimumDuration: 2, maximumDistance: 10)
                        .exclusively(before: TapGesture())
                        .onEnded { event in
                            switch event {
                            case .first: router.editChannel(channel)
                            case .second: router.pick(id, input: input)
                            }
                        })
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(router.mode == .live ? "Hold for two seconds to edit channel settings" : "Connect a router to use this channel")
                    .accessibilityAction { router.pick(id, input: input) }
                    .accessibilityAction(named: "Edit channel") { router.editChannel(channel) }
                    .disabled(!router.enabled)
                    .accessibilityLabel("\(input ? "Source" : "Destination") \(id), \(names[index])")
                    .accessibilityValue(subtitle + (state.locked ? ", locked" : ""))
                    .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
    }

    private func cables(pitch: CGFloat, wide: Bool) -> some View {
        let routes = matrix.routes
        let picked = selection
        let patch = router.proposed
        return Canvas { context, size in
            func draw(_ source: Int, _ dest: Int, active: Bool, pending: Bool = false) {
                let y1 = (CGFloat(source) - 0.5) * pitch
                let y2 = (CGFloat(dest) - 0.5) * pitch
                let w = size.width
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y1))
                path.addCurve(to: CGPoint(x: w, y: y2), control1: CGPoint(x: 0.53 * w, y: y1),
                              control2: CGPoint(x: 0.47 * w, y: y2))
                let focused = picked.source != nil || picked.destination != nil
                let alpha = focused && !active ? 0.18 : 0.95
                let width: CGFloat = (wide ? 3 : 2.2) + (active ? 1 : 0)
                let ink = InTheme.wire(source)
                context.stroke(path, with: .color(.black.opacity(0.55)), lineWidth: width + 2)
                context.stroke(path, with: .color(ink.opacity(alpha)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, dash: pending ? [6, 5] : []))
            }
            for pass in [false, true] {
                for (index, state) in routes.enumerated() where state.source > 0 {
                    let active = picked.highlightsCable(source: state.source, destination: index + 1)
                    if active == pass { draw(state.source, index + 1, active: active) }
                }
            }
            if let patch, picked.sourcePickedLast { draw(patch.source, patch.destination, active: true, pending: true) }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct PortRow: View {
    var input: Bool
    var number: Int
    var title: String
    var detail: String
    var first: String?
    var extra: Int
    var colour: Color
    var connected, picked, linked, locked, tinted, wide: Bool
    var height: CGFloat
    var body: some View {
        let panel = RoundedRectangle(cornerRadius: wide ? 10 : 8, style: .continuous)
        HStack(spacing: wide ? 10 : 5) {
            Text(String(format: "%02d", number))
                .font(.system(size: wide ? 13 : 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.62))
            if detail.isEmpty {
                name
                Spacer(minLength: 0)
            } else if wide {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        name.fixedSize()
                        Spacer(minLength: 3)
                        feed.fixedSize()
                    }
                    stacked
                }
            } else {
                stacked
            }
            if locked {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(InTheme.yellow)
            }
        }
        .lineLimit(1).padding(.horizontal, wide ? 16 : 11)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: height - 5)
        .background {
            panel.fill(Color(white: 0.115))
            panel.fill(colour.opacity(picked ? 0.32 : (tinted ? 0.21 : (linked ? 0.1 : 0))))
        }
        .overlay(alignment: input ? .leading : .trailing) {
            Capsule().fill(colour).frame(width: 3).padding(.vertical, 7).padding(.horizontal, 2)
        }
        .overlay(panel.strokeBorder(picked ? colour : (linked ? colour.opacity(0.7) : .white.opacity(0.12)), lineWidth: picked ? 2 : 1))
        .overlay(alignment: input ? .trailing : .leading) {
            Circle().fill(connected ? colour : Color(white: 0.08))
                .overlay(Circle().strokeBorder(connected ? colour : Color(white: 0.4), lineWidth: 2))
                .frame(width: wide ? 13 : 10, height: wide ? 13 : 10)
                .offset(x: input ? (wide ? 6.5 : 5) : (wide ? -6.5 : -5))
        }.frame(height: height).contentShape(Rectangle())
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 1) {
            name
            ViewThatFits(in: .horizontal) {
                feed.fixedSize()
                HStack(spacing: 3) {
                    Text(first ?? detail).lineLimit(1)
                    if extra > 0 {
                        Text("+\(extra)").bold().fixedSize()
                    }
                }
                .font(.system(size: wide ? 12 : 10, design: .rounded))
                .foregroundStyle(connected ? colour : .gray)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var name: some View {
        Text(title).font(.system(size: wide ? 16 : 13, weight: .medium, design: .rounded))
            .foregroundStyle(.white).minimumScaleFactor(0.8)
    }
    private var feed: some View {
        Text(detail).font(.system(size: wide ? 13 : 10, design: .rounded))
            .foregroundStyle(connected ? colour : .gray).minimumScaleFactor(0.8)
    }
}
