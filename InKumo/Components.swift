import SwiftUI

struct TakeBar: View {
    @ObservedObject var router: RouterStore

    @State private var showingRoutes = false
    private var line: String {
        let m = router.matrix
        let s = router.selection
        if router.sending { return "Checking route…" }
        if let text = router.notice { return text }
        if let d = s.destination {
            let r = m.routes[d - 1]
            if r.locked { return "\(m.outputs[d - 1]) is locked" }
            if s.source == r.source { return "Already routed to \(m.outputs[d - 1])" }
            if let src = s.source { return "Pending • \(m.input(src)) → \(m.outputs[d - 1])" }
            return "\(m.input(r.source)) → \(m.outputs[d - 1])"
        }
        if let src = s.source { return "\(m.input(src)) → Choose destination" }
        return "Select a source and destination"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { router.clear() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                    .frame(width: 44, height: 44).background(.white.opacity(0.09), in: Circle())
            }.disabled((!router.hasSelection && router.notice == nil) || router.sending).accessibilityLabel("Clear selection")
            Text(line).font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.87)).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.73).frame(maxWidth: .infinity)
                .accessibilityAddTraits(.updatesFrequently)
            if let source = router.selection.highlightedSource(on: router.matrix), !router.sending {
                Button { showingRoutes = true } label: {
                    Image(systemName: "list.bullet").frame(width: 38, height: 44)
                        .foregroundStyle(InTheme.wire(source))
                }.accessibilityLabel("Show all destinations for \(router.matrix.input(source))")
            }
            Button { router.take() } label: {
                Text("Take").font(.system(size: 17, weight: .bold, design: .rounded))
                    .frame(minWidth: 76, minHeight: 44)
                    .foregroundStyle(router.proposed == nil ? Color.white.opacity(0.45) : Color.black)
                    .background {
                        if router.proposed == nil { Capsule().fill(.white.opacity(0.09)) }
                        else { Capsule().fill(InTheme.accent) }
                    }
            }.disabled(router.proposed == nil).accessibilityHint("Apply selected route")
        }.buttonStyle(.plain).padding(.vertical, 6)
        .sheet(isPresented: $showingRoutes) {
            NavigationStack {
                if let source = router.selection.highlightedSource(on: router.matrix) {
                    let m = router.matrix
                    List {
                        if m.count(source) == 0 { Text("Unrouted").foregroundStyle(.secondary) }
                        ForEach(m.routes.indices, id: \.self) { i in
                            if m.routes[i].source == source {
                                HStack {
                                    Text(String(format: "%02d", i + 1)).monospacedDigit().foregroundStyle(.secondary)
                                    Text(m.outputs[i])
                                    Spacer()
                                    if m.routes[i].locked { Image(systemName: "lock.fill").foregroundStyle(.yellow) }
                                }
                            }
                        }
                    }.navigationTitle(m.input(source)).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showingRoutes = false }
                            }
                        }
                }
            }.presentationDetents([.medium, .large])
        }
        .onChange(of: router.selection.highlightedSource(on: router.matrix)) { _, src in if src == nil { showingRoutes = false } }
    }
}
