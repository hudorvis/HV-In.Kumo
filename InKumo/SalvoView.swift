import SwiftUI

struct SalvoView: View {
    @ObservedObject var router: RouterStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Int?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if router.salvoBusy { ProgressView("Reading router slots…") }
                    if let error = router.salvoError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                        Button("Refresh") { router.loadSalvos() }
                    }
                    if let message = router.salvoMessage {
                        Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(InTheme.green)
                    }
                    ForEach(router.salvos) { slot in
                        Button {
                            router.clearSalvoFeedback()
                            selected = slot.id
                        } label: {
                            HStack(spacing: 12) {
                                Text(String(format: "%02d", slot.id))
                                    .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(slot.valid ? InTheme.yellow : Color.secondary)
                                Text(slot.title).lineLimit(1)
                                    .foregroundStyle(slot.valid ? Color.white : Color.secondary)
                                Spacer(minLength: 4)
                                if slot.valid {
                                    let n = slot.changes(from: router.matrix.routes).count
                                    Text(n == 0 ? "Matches" : "\(n) different")
                                        .font(.caption2).foregroundStyle(n == 0 ? InTheme.green : Color.secondary)
                                } else {
                                    Image(systemName: "plus.circle").foregroundStyle(InTheme.green)
                                }
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                            }.frame(minHeight: 28).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                } header: {
                    Text(router.current?.displayName ?? router.address).font(.caption2)
                } footer: {
                    Text("Select a slot to review its routes or save the current routing. Only Recall changes live outputs.").font(.caption2)
                }
            }
            .compactSalvoList()
            .navigationTitle("Salvos").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Salvos").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { router.loadSalvos() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh salvos").disabled(router.salvoBusy)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(.footnote.weight(.semibold)) }
            }
            .navigationDestination(item: $selected) { id in
                if let slot = router.salvos.first(where: { $0.id == id }) {
                    SalvoEditor(router: router, slot: slot)
                }
            }
        }
        .preferredColorScheme(.dark).tint(InTheme.green)
        .interactiveDismissDisabled(router.sending)
        .onAppear { router.loadSalvos() }
        .onDisappear { router.cancelSalvoRead() }
        .onChange(of: router.sending) { wasSending, sending in
            if wasSending && !sending { selected = nil }
        }
        .onChange(of: router.salvoError) { _, error in
            if error != nil { selected = nil }
        }
        .onChange(of: router.salvoMessage) { _, message in
            if message != nil { selected = nil }
        }
    }
}

private struct SalvoEditor: View {
    @ObservedObject var router: RouterStore
    let slot: Salvo
    @Environment(\.dismiss) private var dismiss
    @State private var pending: SalvoAction?
    @State private var draft = ""
    @State private var reviewed: [OutputState] = []
    @State private var problem: String?
    private var matrix: Matrix { router.matrix }
    private var differences: [Int] { slot.changes(from: matrix.routes) }
    private var blocked: Bool { differences.contains { matrix.routes[$0].locked } }

    var body: some View {
        List {
            Section {
                if router.sending {
                    ProgressView("Checking the router…")
                } else {
                    if slot.valid {
                        Button { prepare(.recall) } label: {
                            Label("Recall", systemImage: "arrow.uturn.backward.circle")
                        }.disabled(blocked || differences.isEmpty)
                    }
                    Button { prepare(.save) } label: {
                        Label("Save current routes", systemImage: "square.and.arrow.down")
                    }
                    if slot.valid {
                        Button { prepare(.rename) } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        Button(role: .destructive) { prepare(.delete) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text(slot.title).font(.caption2)
            } footer: {
                if slot.valid && blocked {
                    Text("A destination that would change is locked. Recall is disabled.").font(.caption2)
                } else if slot.valid && differences.isEmpty {
                    Text("Current routing matches this salvo.").font(.caption2)
                } else {
                    Text("Save captures all \(matrix.outputs.count) current outputs, including unchanged and locked routes.").font(.caption2)
                }
            }
            if slot.valid {
                Section {
                    if differences.isEmpty { Text("No differences").foregroundStyle(.secondary) }
                    ForEach(differences, id: \.self) { i in
                        row(i, target: slot.sources[i], compare: true)
                    }
                } header: { Text("Recall changes • \(differences.count)").font(.caption2) }
                if slot.sources.prefix(matrix.outputs.count).contains(0) {
                    Text("This is a partial salvo. Outputs marked “Not assigned” should keep their current source.")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Section {
                ForEach(matrix.outputs.indices, id: \.self) { i in
                    row(i, target: slot.valid ? slot.sources[i] : matrix.routes[i].source, compare: false)
                }
            } header: { Text(slot.valid ? "Stored routes" : "Current routes").font(.caption2) }
        }
        .compactSalvoList()
        .navigationTitle("Salvo \(slot.id)").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button { dismiss() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Salvos")
                    }.font(.footnote)
                }.disabled(router.sending)
            }
            ToolbarItem(placement: .principal) {
                Text("Salvo \(slot.id)").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            }
        }
        .sheet(item: $pending) { action in
            NavigationStack {
                Form {
                    Section {
                        Text(explanation(action))
                        if stale(action) {
                            Text("A route or lock changed. Cancel and review the live outputs again.")
                                .foregroundStyle(.orange)
                        }
                        if action.needsName {
                            TextField("Salvo name", text: $draft).autocorrectionDisabled()
                        }
                        if let problem { Text(problem).foregroundStyle(.orange) }
                    }
                    Section {
                        Button(action.rawValue, role: action == .delete || (action == .save && slot.valid) ? .destructive : nil) {
                            confirm(action)
                        }.disabled(stale(action))
                    }
                }
                .compactSalvoList()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.subheadline.weight(.semibold))
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { pending = nil }.font(.footnote)
                    }
                }
            }.presentationDetents([.medium, .large]).preferredColorScheme(.dark)
        }
    }

    private var title: String {
        let verb = pending == .save && slot.valid ? "Overwrite" : pending?.rawValue ?? "Review"
        return "\(verb) salvo \(slot.id)?"
    }

    private func explanation(_ action: SalvoAction) -> String {
        let target = router.current?.displayName ?? router.address
        switch action {
        case .recall: return "\(target) • \(slot.title)\n\(slot.changes(from: reviewed).count) outputs differ. Recall switches the router now."
        case .save: return "\(target) • Store all \(reviewed.count) current routes in slot \(slot.id)." + (slot.valid ? " This replaces \(slot.title)." : "")
        case .rename: return "\(target) • Change the name only. Stored routes will stay the same."
        case .delete: return "\(target) • Clear \(slot.title) from slot \(slot.id). Live outputs will not change. This cannot be undone."
        }
    }

    private func stale(_ action: SalvoAction) -> Bool {
        (action == .recall || action == .save) && reviewed != matrix.routes
    }

    private func prepare(_ action: SalvoAction) {
        problem = nil
        reviewed = matrix.routes
        draft = slot.valid ? slot.name : "Salvo \(slot.id)"
        pending = action
    }

    private func confirm(_ action: SalvoAction) {
        do {
            if action.needsName {
                _ = try slot.revision(action, name: draft, routes: reviewed, bank: router.salvos)
            }
            pending = nil
            router.performSalvo(action, slot: slot, name: draft, reviewed: reviewed)
        } catch { problem = error.localizedDescription }
    }

    private func row(_ index: Int, target: Int, compare: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(index + 1)  \(matrix.outputs[index])").font(.footnote.weight(.medium))
                HStack(spacing: 6) {
                    if compare {
                        Text(matrix.input(matrix.routes[index].source)).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    }
                    Text(target == 0 ? "Not assigned" : matrix.input(target))
                        .foregroundStyle(InTheme.wire(target))
                }.font(.caption2)
            }
            Spacer()
            if matrix.routes[index].locked { Image(systemName: "lock.fill").foregroundStyle(InTheme.yellow) }
        }
    }
}

private extension View {
    func compactSalvoList() -> some View {
        font(.footnote)
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, 44)
    }
}
