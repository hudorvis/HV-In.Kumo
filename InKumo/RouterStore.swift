import SwiftUI

@MainActor
final class RouterStore: ObservableObject {
    enum Mode: Equatable { case demo, loading, live, offline, paused }
    @Published private(set) var mode: Mode = .demo
    @Published private(set) var matrix = Matrix.demo
    @Published private(set) var selection = Selection()
    @Published private(set) var sending = false
    @Published private(set) var notice: String?
    @Published private(set) var address = ""
    @Published private(set) var book = RouterBook.restore()
    @Published private(set) var current: RouterProfile?
    @Published var warning: String?
    @Published private(set) var salvos = Salvo.demoBank()
    @Published private(set) var salvoMessage: String?
    @Published private(set) var salvoBusy = false
    @Published private(set) var salvoError: String?
    @Published var editingChannel: ChannelID?
    @Published private(set) var channelProblem: String?
    private var salvoReader: Task<Void, Never>?
    private var readID = 0
    private var client: KumoClient?
    private var task: Task<Void, Never>?
    private var generation = 0

    var enabled: Bool { (mode == .demo || mode == .live) && !sending }
    var proposed: Patch? { enabled ? selection.proposed(on: matrix) : nil }
    var hasSelection: Bool { selection.source != nil || selection.destination != nil }
    var status: String {
        switch mode {
        case .demo: return "Demo"
        case .live: return "Connected"
        case .loading: return "Syncing"
        case .offline: return "Disconnected"
        case .paused: return "Paused"
        }
    }

    func clear() {
        selection = Selection()
        notice = nil
    }

    func pick(_ id: Int, input: Bool) {
        guard enabled else { return }
        notice = nil
        if input {
            selection.selectSource(id)
        } else {
            selection.selectDestination(id, on: matrix)
        }
    }

    @discardableResult private func stop() -> Int {
        editingChannel = nil
        channelProblem = nil
        cancelSalvoRead()
        salvoBusy = false
        generation += 1
        task?.cancel()
        task = nil
        clear()
        sending = false
        return generation
    }

    func demo() {
        stop()
        client = nil
        mode = .demo
        matrix = .demo
        salvos = Salvo.demoBank()
        address = ""
        current = nil
    }

    func disconnect() {
        stop()
        client = nil
        mode = .offline
    }

    func save(_ profile: RouterProfile) {
        book.save(profile)
        if current?.id == profile.id { current = profile }
        book.persist()
    }

    func forget(_ profile: RouterProfile) {
        book.saved.removeAll { $0.id == profile.id }
        book.persist()
    }

    func connect(to profile: RouterProfile, password: String) {
        guard !sending else { return }
        let address = profile.address
        do {
            let device = try KumoClient(address: address)
            current = profile
            self.address = address
            client = device
            sync(device, password: password)
        } catch { warning = error.localizedDescription }
    }

    func refresh() {
        if let client, !sending { sync(client, password: nil) }
    }

    private func sync(_ device: KumoClient, password: String?) {
        let id = stop()
        salvos = []
        mode = .loading
        task = Task {
            do {
                let snapshot: Matrix
                if let password { snapshot = try await device.load(password: password) }
                else { snapshot = try await device.snapshot() }
                guard id == generation else { return }
                matrix = snapshot
                if var record = current {
                    record.model = snapshot.model
                    current = record
                    book.connected(record)
                    book.persist()
                }
                mode = .live
                monitor(device, id: id)
            } catch { fail(error, id: id) }
        }
    }

    private func fail(_ error: Error, id: Int) {
        guard generation == id else { return }
        let prefix = sending ? "Take unconfirmed. Check the router before trying again.\n" : ""
        disconnect()
        warning = prefix + error.localizedDescription
    }

    // One output at a time, with at most two overlapping reads. A new Take
    // cancels the monitor so delayed poll results cannot overwrite readback.
    private func monitor(_ device: KumoClient, id: Int) {
        task = Task {
            do {
                while id == generation {
                    for i in matrix.routes.indices {
                        try await Task.sleep(for: .milliseconds(55))
                        let state = try await device.output(i + 1)
                        guard generation == id else { return }
                        if matrix.routes[i] != state {
                            matrix.routes[i] = state
                            notice = nil
                            if selection.destination == i + 1 {
                                clear()
                                notice = "Output \(i + 1) changed. Select again."
                            }
                        }
                    }
                }
            } catch { fail(error, id: id) }
        }
    }

    func take() {
        guard let patch = proposed else { return }
        let index = patch.destination - 1
        let summary = "\(matrix.input(patch.source)) → \(matrix.outputs[index])"
        if mode == .demo {
            matrix.routes[index].source = patch.source
            clear()
            notice = "Demo • " + summary
            return
        }
        guard let device = client, mode == .live else { return }
        generation += 1
        let id = generation
        task?.cancel()
        sending = true
        task = Task {
            do {
                let after = try await device.take(patch)
                guard generation == id else { return }
                matrix.routes[index] = after
                clear()
                notice = "Confirmed • " + summary
                sending = false
                monitor(device, id: id)
            } catch { fail(error, id: id) }
        }
    }

    func background() {
        guard mode == .live || mode == .loading else { return }
        let wasSending = sending
        let wasEditing = editingChannel != nil
        let wasSalvo = salvoBusy
        stop()
        mode = .paused
        if wasSending {
            if wasEditing {
                warning = "Channel edit interrupted. Check the label and lock after resync."
                return
            }
            warning = wasSalvo ? "Salvo operation interrupted. Check the slot and live outputs after resync." : "Take interrupted. Check the output after resync."
        }
    }
    func foreground() {
        if mode == .paused { refresh() }
    }
}


extension RouterStore {
    func clearSalvoFeedback() {
        salvoMessage = nil
        salvoError = nil
    }

    func cancelSalvoRead() {
        readID += 1
        salvoReader?.cancel()
        salvoReader = nil
        if !sending { salvoBusy = false }
    }

    func loadSalvos() {
        guard enabled else { return }
        cancelSalvoRead()
        clearSalvoFeedback()
        guard mode == .live, let device = client else { return }
        let request = readID
        salvos = []
        salvoBusy = true
        salvoReader = Task {
            do {
                let bank = try await device.salvoBank()
                guard readID == request else { return }
                salvos = bank
            } catch {
                guard readID == request else { return }
                salvoError = "Couldn’t read the KUMO salvos. \(error.localizedDescription)"
            }
            salvoBusy = false
        }
    }

    func performSalvo(_ action: SalvoAction, slot: Salvo, name: String, reviewed: [OutputState]) {
        guard enabled, !salvoBusy, salvos.contains(slot) else { return }
        clearSalvoFeedback()
        if mode == .demo {
            do {
                if action == .recall {
                    try slot.validateRecall(matrix.routes, inputs: matrix.inputs.count)
                    for i in slot.changes(from: matrix.routes) { matrix.routes[i].source = slot.sources[i] }
                } else {
                    let next = try slot.revision(action, name: name, routes: reviewed, bank: salvos)
                    salvos[slot.id - 1] = next
                }
                salvoMessage = "Demo • " + resultText(action, slot.id)
            } catch { salvoError = error.localizedDescription }
            return
        }
        guard let device = client else { return }
        generation += 1
        let id = generation
        task?.cancel()
        sending = true
        salvoBusy = true
        task = Task {
            do {
                if action == .recall {
                    let actual = try await device.recallSalvo(slot, reviewed: reviewed)
                    guard id == generation else { return }
                    matrix.routes = actual
                } else {
                    let updated = try await device.editSalvo(slot, action: action, name: name, reviewed: reviewed)
                    guard id == generation else { return }
                    salvos[slot.id - 1] = updated
                }
                salvoMessage = resultText(action, slot.id)
                notice = salvoMessage
            } catch {
                guard id == generation else { return }
                // Keep loading failures independent from ordinary routing.
                // Discard a potentially stale bank before allowing another write.
                salvoError = "\(action.rawValue) unconfirmed. \(error.localizedDescription) Refresh and check the router."
                salvos = []
            }
            sending = false
            salvoBusy = false
            monitor(device, id: id)
        }
    }

    private func resultText(_ action: SalvoAction, _ number: Int) -> String {
        switch action {
        case .save: return "Salvo \(number) saved."
        case .rename: return "Salvo \(number) renamed."
        case .delete: return "Slot \(number) cleared. Live routing unchanged."
        case .recall: return "Salvo \(number) recalled. Routes verified."
        }
    }
}

extension RouterStore {
    func editChannel(_ channel: ChannelID) {
        guard enabled else { return }
        clear()
        channelProblem = nil
        editingChannel = channel
    }

    private func apply(_ settings: ChannelSettings, to channel: ChannelID) {
        matrix.update(channel, with: settings.label)
        if !channel.input, let state = settings.output { matrix.routes[channel.number - 1] = state }
    }

    func readChannel(_ channel: ChannelID) async throws -> ChannelSettings {
        guard editingChannel == channel, enabled else { throw CancellationError() }
        channelProblem = nil
        if mode == .demo {
            return ChannelSettings(label: matrix.label(for: channel),
                                   output: channel.input ? nil : matrix.routes[channel.number - 1])
        }
        guard let client else { throw CancellationError() }
        let id = generation
        let result = try await client.channelSettings(channel)
        try Task.checkCancellation()
        guard id == generation, editingChannel == channel else { throw CancellationError() }
        matrix.update(channel, with: result.label)
        return result
    }

    func saveChannel(_ channel: ChannelID, original: ChannelSettings, text: ChannelLabel, locked: Bool) {
        guard enabled, editingChannel == channel, text.valid else { return }
        if mode == .demo {
            var state = original.output
            state?.locked = locked
            apply(ChannelSettings(label: text, output: state), to: channel)
            editingChannel = nil
            notice = "Demo • \(channel.title) saved"
            return
        }
        guard let device = client else { return }
        generation += 1
        let id = generation
        task?.cancel()
        sending = true
        task = Task {
            do {
                let result = try await device.updateChannel(channel, original: original, text: text, locked: locked)
                guard id == generation else { return }
                apply(result, to: channel)
                notice = "\(channel.title) saved"
                editingChannel = nil
            } catch {
                guard id == generation else { return }
                // Several independent parameters may have been written. Never
                // retry an unlock or roll back someone else's changes.
                let actual = try? await device.channelSettings(channel)
                guard id == generation else { return }
                if let actual { apply(actual, to: channel) }
                channelProblem = "\(error.localizedDescription) Some changes may have been saved. Reload to review the router."
            }
            sending = false
            monitor(device, id: id)
        }
    }
}
