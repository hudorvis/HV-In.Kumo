import Foundation

// A local URLProtocol interceptor keeps every request off the network.
final class FakeKumo: URLProtocol {
    private static let mutex = NSLock()
    static var second = 1
    static var sourceDuringLock: Int?
    static var labels = ["eParamID_XPT_Source4_Line_1":"Fly", "eParamID_XPT_Source4_Line_2":"Cam"]
    static var locked = Set([1])
    static var edits = [String]()
    static var writes = 0
    static var ignoreWrite = false
    static var slots = (1...8).map { Salvo.blank($0) }
    static var salvoWrites = 0
    static var recalls = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        if url.path == "/options" {
            Self.mutex.lock()
            defer { Self.mutex.unlock() }
            precondition(request.httpMethod == "POST")
            var body = request.httpBody ?? Data()
            if body.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 4096)
                while true {
                    let count = stream.read(&bytes, maxLength: 4096)
                    if count <= 0 { break }
                    body.append(contentsOf: bytes.prefix(count))
                }
            }
            let fields = String(decoding: body, as: UTF8.self).components(separatedBy: "&newValue=")
            precondition(fields.count == 2 && fields[0] == "paramName=eParamID_Salvo8")
            let json = fields[1].removingPercentEncoding!
            let item = try! Salvo.parse(Data(json.utf8), slot: 8)
            Self.salvoWrites += 1
            if !Self.ignoreWrite { Self.slots[7] = item }
            respond(url, 1)
            return
        }
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        func item(_ key: String) -> String { params.first { $0.name == key }?.value ?? "" }
        let param = item("paramid")
        precondition(url.path == "/config" && item("configid") == "0")
        Self.mutex.lock()
        defer { Self.mutex.unlock() }
        if param.contains("_Line_") {
            if item("action") == "set" {
                Self.edits.append(param)
                if !Self.ignoreWrite { Self.labels[param] = item("value") }
            }
            respond(url, Self.labels[param] ?? "")
            return
        }
        if param.hasSuffix("_Locked") {
            let n = Int(param.dropFirst("eParamID_XPT_Destination".count).dropLast("_Locked".count))!
            if item("action") == "set" {
                Self.edits.append(param)
                if !Self.ignoreWrite {
                    if let changed = Self.sourceDuringLock, n == 2 { Self.second = changed }
                    if item("value") == "1" { Self.locked.insert(n) }
                    else { precondition(item("value") == "0"); Self.locked.remove(n) }
                }
            }
            respond(url, Self.locked.contains(n) ? 1 : 0)
            return
        }
        if param == "eParamID_TakeSalvo" {
            precondition(item("action") == "set" && item("value") == "8")
            Self.recalls += 1
            Self.second = Self.slots[7].sources[1]
            respond(url, 1)
            return
        }
        if param.hasPrefix("eParamID_Salvo") {
            precondition(item("action") == "get")
            let i = Int(param.suffix(1))!
            let encoded = try! Self.slots[i-1].encoded()
            if i % 2 == 0 { respond(url, try! JSONSerialization.jsonObject(with: Data(encoded.utf8))) }
            else { respond(url, encoded) }
            return
        }
        if item("action") == "set" {
            precondition(param == "eParamID_XPT_Destination2_Status")
            Self.writes += 1
            if !Self.ignoreWrite { Self.second = Int(item("value"))! }
        } else {
            precondition(item("action") == "get")
        }
        let value: Any
        switch param {
        case "eParamID_KumoProductID": value = 2
        case "eParamID_NumberOfSources": value = "16"
        case "eParamID_NumberOfDestinations": value = 4
        case "eParamID_XPT_Destination2_Status": value = Self.second
        default:
            if param.hasSuffix("_Locked") { value = 0 }
            else if param.hasSuffix("_Status") { value = 1 }
            else { precondition(param.contains("_Line_")); value = "" }
        }
        respond(url, value)
    }
    private func respond(_ url: URL, _ value: Any) {
        let body = try! JSONSerialization.data(withJSONObject: ["value": value])
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct Checks {
    @MainActor
    static func checkDisconnected() {
        let store = RouterStore()
        precondition(store.mode == .offline && store.current == nil && !store.enabled)
        precondition(store.matrix == Matrix.numbered() && store.salvos.isEmpty)
        store.pick(4, input: true)
        store.pick(1, input: false)
        store.take()
        store.editChannel(ChannelID(input: false, number: 1))
        store.loadSalvos()
        precondition(!store.hasSelection && store.proposed == nil && !store.sending)
        precondition(store.editingChannel == nil && !store.salvoBusy && store.salvos.isEmpty)
        store.disconnect()
        precondition(store.matrix == Matrix.numbered())
        store.endSession()
        store.connect(to: RouterProfile("studio.local"), password: "")
        precondition(store.mode == .offline && store.current == nil)
    }

    static func main() async throws {
        try AccessChecks.run()
        checkDisconnected()
        for value in ["", "255.0.0.300", "router.local/path", "user@host.local", "1.2.3.4?set"] {
            precondition((try? Endpoint(value)) == nil)
        }
        let suite = "InKumoTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var book = RouterBook()
        book.save(RouterProfile("  Studio.Local ", name: "A"))
        precondition(book.recent.isEmpty && book.saved.first?.id == "studio.local")
        for i in 1...8 { book.connected(RouterProfile("192.168.0.\(i)")) }
        book.connected(RouterProfile("192.168.0.6"))
        precondition(book.recent.map(\.address) == [6,8,7,5,4].map { "192.168.0.\($0)" })
        book.save(RouterProfile("studio.local", name: "Renamed"))
        precondition(book.saved.count == 1 && book.saved.first?.name == "Renamed")
        book.persist(defaults)
        precondition(RouterBook.restore(defaults) == book)
        let history = book.recent
        book.save(RouterProfile("192.168.0.6", name: "Studio B"))
        book.save(RouterProfile("192.168.0.9"), replacing: "192.168.0.6")
        precondition(book.saved.count == 2 && !book.saved.contains { $0.address == "192.168.0.6" })
        precondition(book.saved.contains { $0.address == "192.168.0.9" && $0.name.isEmpty })
        precondition(book.recent.map(\.id) == history.map(\.id))
        let initial = Matrix.numbered()
        precondition(initial.inputs == (1...16).map { "Source \($0)" })
        precondition(initial.outputs == (1...16).map { "Destination \($0)" })
        precondition(initial.routes.allSatisfy { $0.source == 0 && !$0.locked })
        precondition(initial.channelLabels.isEmpty && initial.destinations(for: 1).isEmpty)
        var panel = Matrix.numbered(sources: 32, destinations: 4)
        precondition(panel.inputs.last == "Source 32" && panel.outputs.last == "Destination 4")
        panel.routes[1].source = 4
        panel.routes[3].source = 4
        precondition(panel.destinations(for: 4) == ["Destination 2", "Destination 4"])
        precondition(panel.destinations(for: 10).isEmpty)
        checkTileLabels()
        let endpoint = try Endpoint("192.168.1.42")
        let url = endpoint.config("XPT_Destination2_Status", value: 4)
        precondition(url.absoluteString == "http://192.168.1.42/config?action=set&configid=0&paramid=eParamID_XPT_Destination2_Status&value=4")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeKumo.self]
        let router = try KumoClient(address: "studio.local", configuration: config)
        let identity = try await router.identify()
        precondition(identity.name == "KUMO 1604" && identity.inputs == 16 && identity.outputs == 4)
        precondition(FakeKumo.writes == 0)
        let matrix = try await router.load(password: "")
        precondition(matrix.outputs.count == 4 && matrix.inputs.count == 16 && matrix.input(4) == "Fly Cam")
        precondition(matrix.input(1) == "Source 1" && matrix.outputs.last == "Destination 4")
        precondition(matrix.routes[0].locked && matrix.count(1) == 4)
        var selection = Selection()
        selection.selectSource(4)
        precondition(selection.highlightedSource(on: matrix) == 4)
        selection.selectDestination(1, on: matrix)
        precondition(selection.proposed(on: matrix) == nil)
        precondition(selection.highlightedSource(on: matrix) == 1)
        selection.selectDestination(2, on: matrix)
        precondition(selection.source == nil && selection.proposed(on: matrix) == nil)
        selection.selectSource(4)
        precondition(selection.highlightedSource(on: matrix) == 1 && selection.sourcePickedLast)
        var pending = Selection()
        pending.selectSource(4)
        pending.selectDestination(2, on: matrix)
        precondition(pending.highlightedSource(on: matrix) == 1 && !pending.sourcePickedLast)
        precondition(pending.proposed(on: matrix)?.source == 4)
        precondition(!pending.highlightsCable(source: 4, destination: 3))
        precondition(pending.highlightsCable(source: 1, destination: 2))
        var blank = matrix
        blank.routes[1].source = 0
        precondition(pending.highlightedSource(on: blank) == nil)
        let patch = selection.proposed(on: matrix)!
        do {
            _ = try await router.take(Patch(source: 4, destination: 1, previous: 1))
            fatalError("Accepted a locked destination")
        } catch KumoError.locked {}
        FakeKumo.second = 3
        do {
            _ = try await router.take(patch)
            fatalError("Overwrote a changed route")
        } catch KumoError.stale {}
        precondition(FakeKumo.writes == 0)
        FakeKumo.second = 1
        let state = try await router.take(patch)
        precondition(state.source == 4 && FakeKumo.writes == 1)
        FakeKumo.ignoreWrite = true
        do {
            _ = try await router.take(Patch(source: 8, destination: 2, previous: 4))
            fatalError("Missing verification")
        } catch KumoError.unconfirmed {}
        precondition(FakeKumo.writes == 2 && FakeKumo.second == 4)
        FakeKumo.ignoreWrite = false
        var reviewed = matrix.routes
        reviewed[1].source = 4
        let bank = try await router.salvoBank()
        precondition(bank.count == 8 && bank.allSatisfy { !$0.valid })
        let slot = try await router.editSalvo(bank[7], action: .save, name: "OB & Replay + 2", reviewed: reviewed)
        precondition(slot.valid && slot.sources.count == 64 && slot.sources.prefix(4).elementsEqual([1,4,1,1]))
        precondition(slot.sources.dropFirst(4).allSatisfy { $0 == 0 })
        let renamed = try await router.editSalvo(slot, action: .rename, name: "Replay", reviewed: reviewed)
        precondition(renamed.sources == slot.sources && renamed.name == "Replay")
        do {
            _ = try await router.editSalvo(slot, action: .delete, name: "", reviewed: reviewed)
            fatalError("Allowed a stale delete")
        } catch SalvoProblem.stale {}
        FakeKumo.second = 2
        reviewed[1].source = 2
        var partial = [Int](repeating: 0, count: 64)
        partial[1] = 4
        let subset = Salvo(id: 8, name: "Partial", valid: true, sources: partial)
        precondition(subset.changes(from: reviewed) == [1])
        precondition(subset.expectedSources(from: reviewed) == [1,4,1,1])
        partial[0] = 3
        do {
            try Salvo(id: 8, name: "Conflict", valid: true, sources: partial).validateRecall(reviewed, inputs: 16)
            fatalError("Locked route accepted")
        } catch SalvoProblem.locked(1) {}
        let recalled = try await router.recallSalvo(renamed, reviewed: reviewed)
        precondition(recalled[1].source == 4 && FakeKumo.recalls == 1)
        FakeKumo.ignoreWrite = true
        do {
            _ = try await router.editSalvo(renamed, action: .delete, name: "", reviewed: recalled)
            fatalError("Accepted an unconfirmed delete")
        } catch SalvoProblem.readback {}
        FakeKumo.ignoreWrite = false
        let empty = try await router.editSalvo(renamed, action: .delete, name: "", reviewed: recalled)
        precondition(empty == Salvo.blank(8) && FakeKumo.second == 4 && FakeKumo.salvoWrites == 4)
        precondition(FakeKumo.recalls == 1 && FakeKumo.writes == 2)
        try await checkChannels(router, matrix)
        print("Passed disconnected startup, routing, highlight, salvo, label, lock, stale state and verification checks")
    }

    static func checkTileLabels() {
        var panel = Matrix.numbered()
        let src = ChannelID(input: true, number: 3)
        let dst = ChannelID(input: false, number: 3)
        let camera = ChannelLabel(name: "CAM 3", description: "Stage right")
        let screen = ChannelLabel(name: "IMAG", description: "West wall")
        panel.update(src, with: camera)
        panel.update(dst, with: screen)
        // Equal port numbers, fan-out and a reroute must not mix labels.
        for source in [0, 3, 5, 3] {
            panel.routes[2].source = source
            panel.routes[8].source = source
            precondition(panel.tileLabel(for: src) == camera)
            precondition(panel.tileLabel(for: dst) == screen)
        }
        let blankName = ChannelLabel(name: "", description: "Wide")
        panel.update(src, with: blankName)
        precondition(panel.tileLabel(for: src) == ChannelLabel(name: "Source 3", description: "Wide"))
        precondition(panel.label(for: src) == blankName)
        let blankDescription = ChannelLabel(name: "Wall", description: "")
        panel.update(dst, with: blankDescription)
        precondition(panel.tileLabel(for: dst) == blankDescription)
        precondition(panel.tileLabel(for: src).description == "Wide")
    }

    static func checkChannels(_ router: KumoClient, _ matrix: Matrix) async throws {
        let src = ChannelID(input: true, number: 4)
        let dst = ChannelID(input: false, number: 2)
        let old = try await router.channelSettings(src)
        precondition(old.output == nil && old.label == ChannelLabel(name: "Fly", description: "Cam"))
        precondition(matrix.label(for: src) == old.label)
        precondition(matrix.tileLabel(for: src) == old.label)
        var name = ChannelLabel(name: "A + B & C", description: "50% #1")
        let url = try Endpoint("studio.local").labelURL(src, line: 1, value: name.name)
        precondition(url.absoluteString.hasSuffix("value=A%20%2B%20B%20%26%20C"))
        let updated = try await router.updateChannel(src, original: old, text: name, locked: false)
        precondition(updated.label == name && FakeKumo.edits.count == 2)
        precondition(FakeKumo.edits == ["eParamID_XPT_Source4_Line_1", "eParamID_XPT_Source4_Line_2"])
        let sourceReload = try await router.snapshot()
        precondition(sourceReload.tileLabel(for: src) == name)
        precondition(sourceReload.tileLabel(for: dst) == ChannelLabel(name: "Destination 2", description: ""))
        do {
            _ = try await router.updateChannel(src, original: old, text: name, locked: false)
            fatalError("Overwrote someone else's edit")
        } catch LabelError.changed {}
        do {
            _ = try await router.updateChannel(src, original: updated, text: name, locked: true)
            fatalError("Locked a source")
        } catch KumoError.model {}
        name.description = ""
        let cleared = try await router.updateChannel(src, original: updated, text: name, locked: false)
        precondition(cleared.label.description.isEmpty && FakeKumo.edits.count == 3)
        let output = try await router.channelSettings(dst)
        FakeKumo.second = 3
        do {
            _ = try await router.updateChannel(dst, original: output, text: name, locked: true)
            fatalError("Locked a changed feed")
        } catch KumoError.stale {}
        FakeKumo.second = 4
        precondition(FakeKumo.edits.count == 3)
        let label = ChannelLabel(name: "Stage", description: "Left")
        let protectedFeed = try await router.updateChannel(dst, original: output, text: label, locked: true)
        precondition(protectedFeed.output == OutputState(source: 4, locked: true))
        precondition(FakeKumo.edits.suffix(3).elementsEqual(["eParamID_XPT_Destination2_Line_1",
            "eParamID_XPT_Destination2_Line_2", "eParamID_XPT_Destination2_Locked"]))
        do {
            _ = try await router.take(Patch(source: 3, destination: 2, previous: 4))
            fatalError("Lock bypassed")
        } catch KumoError.locked {}
        FakeKumo.ignoreWrite = true
        do {
            _ = try await router.updateChannel(dst, original: protectedFeed, text: name, locked: false)
            fatalError("Label failure ignored")
        } catch LabelError.unconfirmed {}
        precondition(FakeKumo.edits.count == 7 && FakeKumo.locked.contains(2))
        do {
            _ = try await router.updateChannel(dst, original: protectedFeed, text: label, locked: false)
            fatalError("Ignored lock write accepted")
        } catch LabelError.lockUnconfirmed {}
        FakeKumo.ignoreWrite = false
        let unlocked = try await router.updateChannel(dst, original: protectedFeed, text: label, locked: false)
        precondition(unlocked.output == OutputState(source: 4, locked: false))
        let reloaded = try await router.snapshot()
        precondition(reloaded.routes[1].source == 4)
        precondition(reloaded.tileLabel(for: dst) == label)
        precondition(reloaded.tileLabel(for: src) == name)
        precondition(FakeKumo.edits.count == 9 && FakeKumo.writes == 2 && FakeKumo.recalls == 1)
        // A panel changes source in the gap between preflight and the lock write.
        FakeKumo.sourceDuringLock = 3
        defer { FakeKumo.sourceDuringLock = nil }
        do {
            _ = try await router.updateChannel(dst, original: unlocked, text: label, locked: true)
            fatalError("Confirmed a lock on a different feed")
        } catch LabelError.feedChanged {}
        precondition(FakeKumo.locked.contains(2) && FakeKumo.second == 3)
        precondition(FakeKumo.edits.count == 10 && FakeKumo.writes == 2)
    }
}
