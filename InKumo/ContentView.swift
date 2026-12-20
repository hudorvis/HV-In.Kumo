import SwiftUI

struct ContentView: View {
    @StateObject private var router = RouterStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("colourRows") private var tinted = false
    @AppStorage("awake") private var awake = true
    @State private var settings = false
    @State private var showSalvos = false
    @State private var expanded = false

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                header
                Divider()
                if router.mode == .live || router.mode == .offline {
                    PatchBay(router: router, tinted: tinted)
                    Divider()
                    if router.mode == .live {
                        TakeBar(router: router)
                    } else {
                        Button(action: openRouters) {
                            Label("Connect to Kumo", systemImage: "network")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(InTheme.green)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                } else {
                    Spacer()
                    if router.mode == .loading {
                        ProgressView("Reading KUMO labels and routes…")
                        Button("Cancel") { router.disconnect() }.padding()
                    } else {
                        ContentUnavailableView("Router \(router.status.lowercased())", systemImage: "network.slash",
                                               description: Text(router.address))
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Kumo Routers") { settings = true }.buttonStyle(.borderedProminent)
                    }
                    Spacer()
                }
            }.padding(.horizontal, geo.size.width > 760 ? 24 : 10)
        }
        .background(InTheme.background.ignoresSafeArea()).foregroundStyle(.white)
        .tint(InTheme.green).statusBarHidden(expanded)
        .persistentSystemOverlays(expanded ? .hidden : .automatic)
        .sheet(isPresented: $settings) {
            SettingsView(router: router).presentationDragIndicator(.visible)
        }
        .sheet(item: $router.editingChannel) { channel in
            ChannelEditor(router: router, channel: channel)
        }
        .sheet(isPresented: $showSalvos) {
            SalvoView(router: router).presentationDragIndicator(.visible)
        }
        .onChange(of: router.mode) { _, mode in
            if mode != .live { showSalvos = false }
        }
        .alert("In.Kumo", isPresented: Binding(get: { router.warning != nil && !settings && !showSalvos },
                                               set: { if !$0 { router.warning = nil } })) {
            Button("OK") { router.warning = nil }
        } message: { Text(router.warning ?? "") }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background { router.background() }
            if newPhase == .active { router.foreground() }
            updateSleep()
        }
        .onChange(of: awake, initial: true) { _, _ in updateSleep() }
    }

    private func updateSleep() {
        UIApplication.shared.isIdleTimerDisabled = awake && phase == .active
    }

    private var routerName: String {
        return router.current?.displayName ?? "Choose router"
    }

    private func openRouters() {
        guard !router.sending else { return }
        router.clear()
        settings = true
    }

    private var header: some View {
        VStack(spacing: 8) {
            if !expanded {
                BrandLogo()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(alignment: .leading) { salvoButton }
                    .overlay(alignment: .trailing) { expandButton }
            }
            HStack(spacing: expanded ? 6 : 12) {
                if expanded { salvoButton }
                Button(action: openRouters) {
                    HStack(spacing: 6) {
                        Circle().fill(statusColour).frame(width: 7, height: 7)
                        Text(router.status).lineLimit(1)
                    }.frame(minHeight: 34).contentShape(Rectangle())
                }.disabled(router.sending).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                Button(action: openRouters) {
                    HStack(spacing: 5) {
                        Text(routerName).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption2)
                    }.frame(minHeight: 34).contentShape(Rectangle())
                }.disabled(router.sending)
                    .accessibilityLabel("Kumo Routers, \(routerName)")
                if expanded { expandButton }
            }.font(.caption).foregroundStyle(.secondary)
        }.buttonStyle(.plain)
    }

    private var statusColour: Color {
        switch router.mode {
        case .live: return .green
        case .offline: return .red
        default: return InTheme.yellow
        }
    }

    private var salvoButton: some View {
        Button {
            router.clear()
            showSalvos = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.3.layers.3d").font(.system(size: 17, weight: .medium))
                if !expanded { Text("Salvos").font(.system(size: 13, weight: .semibold, design: .rounded)) }
            }
            .foregroundStyle(InTheme.yellow).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.disabled(!router.enabled).accessibilityLabel("Salvos")
    }

    private var expandButton: some View {
        Button { expanded.toggle() } label: {
            Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(expanded ? "Exit full screen" : "Full screen")
    }
}
