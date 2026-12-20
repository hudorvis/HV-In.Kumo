import Foundation

// A local URLProtocol interceptor keeps every request off the network.
final class FakeKumo: URLProtocol {
    private static let mutex = NSLock()
    static var second = 1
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
        case "eParamID_XPT_Source4_Line_1": value = "Fly"
        case "eParamID_XPT_Source4_Line_2": value = "Cam"
        case "eParamID_XPT_Destination1_Locked": value = "1"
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
    static func main() async throws {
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
        var demo = Matrix.demo
        precondition(demo.destinations(for: 9) == ["Program", "Recorder 1", "Stream"])
        precondition(demo.destinations(for: 13).isEmpty)
        demo.routes[1].source = 4
        precondition(demo.destinations(for: 4) == ["Preview", "Vision Mixer"])
        precondition(demo.destinations(for: 10).isEmpty)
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
        precondition(matrix.routes[0].locked && matrix.count(1) == 4)
        var selection = Selection()
        selection.source = 4
        selection.selectDestination(1, on: matrix)
        precondition(selection.proposed(on: matrix) == nil)
        selection.selectDestination(2, on: matrix)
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
        print("Passed KUMO routing, salvo, lock, stale state and verification checks")
    }
}
