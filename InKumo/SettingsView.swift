import SwiftUI

struct SettingsView: View {
    @ObservedObject var router: RouterStore
    @StateObject private var discovery = RouterDiscovery()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("colourRows") private var tinted = false
    @AppStorage("awake") private var awake = true
    @State private var editing = false
    @State private var draft = RouterProfile("")
    @State private var draftAddress = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let failure = discovery.failure {
                        Text(failure).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Looking for Kumo").foregroundStyle(.secondary)
                        }
                    }
                    ForEach(discovery.nearby) { row($0) }
                    Button { edit(RouterProfile("")) } label: {
                        Label("Add Manual", systemImage: "plus.circle")
                    }
                } header: { sectionLabel("Nearby") }
                Section {
                    if router.book.recent.isEmpty {
                        Text("No recent connections").foregroundStyle(.secondary)
                    }
                    ForEach(router.book.recent) { row($0) }
                } header: { sectionLabel("Recent") }
                Section {
                    if router.book.saved.isEmpty {
                        Text("Tap a star to save a router.").foregroundStyle(.secondary)
                    }
                    ForEach(router.book.saved) { row($0) }
                } header: { sectionLabel("Saved") }
                Section {
                    Toggle("Keep Screen Awake", isOn: $awake)
                    Toggle("Colour by Source", isOn: $tinted)
                    if router.mode == .live {
                        LabeledContent(router.matrix.model, value: router.address)
                        Button("Reload labels and routes") { router.refresh(); dismiss() }
                    }
                    if router.mode == .live || router.mode == .loading {
                        Button("Disconnect", role: .destructive) { router.disconnect(); dismiss() }
                    }
                }.disabled(router.sending)
                AccessSection()
                Section { LabeledContent("In.Kumo", value: "v26.12.27.01").font(.caption) }
            }
            .font(.footnote)
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, 44)
            .navigationTitle("Kumo Routers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Kumo Routers").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.font(.footnote.weight(.semibold))
                }
            }
            .navigationDestination(isPresented: $editing) { manualForm }
        }
        .preferredColorScheme(.dark).presentationDetents([.large])
        .onAppear { discovery.start(router.book) }
        .onDisappear { discovery.stop(); password = "" }
        .onChange(of: router.book) { _, book in discovery.update(book) }
        .onChange(of: phase) { _, next in
            if next == .background { discovery.stop() }
            if next == .active { discovery.start(router.book) }
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.caption2.weight(.medium))
    }

    private func saved(_ item: RouterProfile) -> Bool {
        router.book.saved.contains { $0.id == item.id }
    }

    private func edit(_ profile: RouterProfile) {
        draft = profile
        draftAddress = profile.address
        password = ""
        editing = true
    }

    private func connect(_ item: RouterProfile) {
        router.connect(to: item, password: password)
        password = ""
        dismiss()
    }

    private func row(_ item: RouterProfile) -> some View {
        let availability = discovery.status[item.id] ?? .checking
        let active = router.mode == .live && router.current?.id == item.id
        let favourite = saved(item)
        let locked = availability == .protected
        let canVerify = !item.model.isEmpty || discovery.nearby.contains { $0.id == item.id }
        let online = active || (locked && canVerify) || isOnline(availability)
        let checking = !active && availability == .checking
        return HStack(spacing: 0) {
            Button {
                if active { dismiss() }
                else if locked { edit(item) }
                else { password = ""; connect(item) }
            } label: {
                HStack(spacing: 8) {
                    if checking {
                        ProgressView().controlSize(.mini).frame(width: 10)
                    } else {
                        Circle().fill(online ? Color.green : Color.red).frame(width: 8, height: 8)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.displayName).font(.footnote.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                        if item.displayName != item.address {
                            Text(item.address).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 2)
                    if active { Image(systemName: "checkmark").foregroundStyle(.green) }
                    else if locked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(checking ? "Checking" : (online ? "Available" : "Unavailable"))
            Button { edit(item) } label: {
                Image(systemName: "info.circle").font(.body).frame(width: 44, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel("Edit \(item.displayName) or enter a password")
            Button {
                if favourite { router.forget(item) } else { router.save(item) }
            } label: {
                Image(systemName: favourite ? "star.fill" : "star")
                    .foregroundStyle(favourite ? Color.yellow : Color.secondary).font(.body).frame(width: 44, height: 44)
            }.buttonStyle(.borderless)
                .accessibilityLabel((favourite ? "Unsave " : "Save ") + item.displayName)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 6))
        .disabled(router.sending)
    }

    private func isOnline(_ value: RouterDiscovery.Availability) -> Bool {
        if case .online = value { return true }
        return false
    }

    private var duplicateAddress: Bool {
        saved(draft) && draft.id != entry.id && saved(entry)
    }

    private var manualForm: some View {
        Form {
            Section {
                TextField("Name (optional)", text: $draft.name)
                TextField("IPv4 address or router.local", text: $draftAddress)
                    .textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                SecureField("Password (optional)", text: $password)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { sectionLabel("Router") }
            Section {
                Button("Connect") { connect(entry) }
                Button("Save") {
                    router.save(entry, replacing: saved(draft) ? draft.id : nil)
                    password = ""
                    editing = false
                }.disabled(duplicateAddress)
                if duplicateAddress {
                    Text("This address is already saved. Edit that router instead.").foregroundStyle(.orange)
                }
            } footer: {
                Text("Save keeps the name and address on this device. Connect opens the router and adds it to Recent after it responds. Passwords are never saved. Use a trusted local network and single-link mode. The router uses plain HTTP.")
                    .font(.caption2)
            }.disabled((try? Endpoint(draftAddress)) == nil || router.sending)
        }
            .font(.footnote)
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, 44)
            .navigationTitle(draft.address.isEmpty ? "Add Manual" : "Router details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(draft.address.isEmpty ? "Add Manual" : "Router details")
                        .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
            }
            .onDisappear { password = "" }
    }

    private var entry: RouterProfile {
        let new = RouterProfile(draftAddress, name: draft.name)
        let existing = (router.book.saved + router.book.recent + discovery.nearby).first { $0.id == new.id }
        let preserveName = draft.address.isEmpty && new.name.isEmpty
        return RouterProfile(new.address, name: preserveName ? (existing?.name ?? "") : new.name,
                             model: existing?.model ?? "")
    }
}
