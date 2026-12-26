import SwiftUI

struct ChannelEditor: View {
    @ObservedObject var router: RouterStore
    let channel: ChannelID
    @Environment(\.dismiss) private var dismiss
    @State private var original: ChannelSettings?
    @State private var draft = ChannelLabel(name: "", description: "")
    @State private var locked = false
    @State private var loadError: String?
    @State private var attempt = 0
    @State private var confirmUnlock = false

    private var changedOnRouter: Bool {
        guard let state = original?.output else { return false }
        let i = channel.number - 1
        return !router.matrix.routes.indices.contains(i) || router.matrix.routes[i] != state
    }

    private var canSave: Bool {
        guard !changedOnRouter, let original, draft.valid, router.channelProblem == nil, router.enabled else { return false }
        return draft != original.label || locked != (original.output?.locked ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem = loadError ?? router.channelProblem {
                    Section {
                        Text(problem).foregroundStyle(.orange)
                        Button("Reload from router") { attempt += 1 }
                    }
                } else if let original {
                    Section {
                        field("Name", $draft.name)
                        field("Description", $draft.description)
                    } header: {
                        Text(router.current?.displayName ?? router.address)
                            .font(.caption2)
                    } footer: {
                        if !draft.valid { Text("Use one line per field.").font(.caption2) }
                    }
                    if let state = original.output {
                        Section {
                            if changedOnRouter {
                                Text("The source or lock changed on another panel. Reload before saving.")
                                    .foregroundStyle(.orange)
                                Button("Reload from router") { attempt += 1 }
                            }
                            Toggle("Lock", isOn: $locked).disabled(changedOnRouter)
                            LabeledContent(changedOnRouter ? "Previous source" : "Source",
                                           value: router.matrix.input(state.source))
                        } footer: {
                            Text("Lock prevents routing changes to this destination from all panels.")
                                .font(.caption2)
                        }
                    }
                    if router.sending { ProgressView("Verifying changes…") }
                } else {
                    ProgressView("Reading channel…")
                }
            }
            .font(.footnote).listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, 44)
            .disabled(router.sending)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(channel.title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.font(.footnote).disabled(router.sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if original?.output?.locked == true && !locked { confirmUnlock = true }
                        else { save() }
                    }.font(.footnote.weight(.semibold)).disabled(!canSave)
                }
            }
            .alert("Unlock \(channel.title)?", isPresented: $confirmUnlock) {
                Button("Cancel", role: .cancel) {}
                Button("Unlock and Save", role: .destructive) { save() }
            } message: {
                Text("Other panels will be able to change this route.")
            }
        }
        .task(id: attempt) {
            loadError = nil
            original = nil
            do {
                let current = try await router.readChannel(channel)
                draft = current.label
                locked = current.output?.locked ?? false
                original = current
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
        .interactiveDismissDisabled(router.sending)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .preferredColorScheme(.dark).tint(InTheme.green)
    }

    private func field(_ title: String, _ binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            TextField(title, text: binding).font(.footnote).accessibilityLabel(title)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }

    private func save() {
        guard let original, canSave else { return }
        router.saveChannel(channel, original: original, text: draft, locked: locked)
    }
}
