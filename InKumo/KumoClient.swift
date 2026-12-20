import Foundation

// Each connection owns its own in-memory cookie jar. Do not forward control requests.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

actor KumoClient {
    private let endpoint: Endpoint
    private let session: URLSession
    private var size: (inputs: Int, outputs: Int)?

    init(address: String, configuration: URLSessionConfiguration = .ephemeral, quickCheck: Bool = false) throws {
        endpoint = try Endpoint(address)
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = quickCheck ? 2 : 4
        configuration.timeoutIntervalForResource = quickCheck ? 3 : 7
        configuration.httpMaximumConnectionsPerHost = 3
        configuration.allowsCellularAccess = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    private func send(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw KumoError.malformed }
        if [401,403].contains(http.statusCode) { throw KumoError.authentication }
        guard (200..<300).contains(http.statusCode) else { throw KumoError.http(http.statusCode) }
        return data
    }

    private func read(_ parameter: String) async throws -> String {
        let data = try await send(URLRequest(url: endpoint.config(parameter)))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw KumoError.malformed
        }
        if let s = json["value"] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = json["value"] as? NSNumber { return n.stringValue }
        throw KumoError.malformed
    }

    private func number(_ parameter: String) async throws -> Int {
        let value = try await read(parameter)
        guard let n = Int(value) else { throw KumoError.malformed }
        return n
    }

    private func login(_ password: String) async throws {
        guard !password.isEmpty else { return }
        var req = URLRequest(url: endpoint.base.appendingPathComponent("authenticator/login"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let escaped = password.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        req.httpBody = Data("password_provided=\(escaped)".utf8)
        let data = try await send(req)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              result["login"] as? String == "success" else { throw KumoError.authentication }
    }

    private func label(_ port: String, fallback: String) async throws -> String {
        async let first = read("XPT_\(port)_Line_1")
        async let second = read("XPT_\(port)_Line_2")
        let lines = try await [first, second]
        let name = lines.filter { !$0.isEmpty }.joined(separator: " ")
        return name.isEmpty ? fallback : name
    }

    func load(password: String) async throws -> Matrix {
        try await login(password)
        return try await snapshot()
    }

    func identify() async throws -> (name: String, inputs: Int, outputs: Int) {
        let product = try await number("KumoProductID")
        guard [1, 2, 3, 4, 5, 10, 11, 12].contains(product) else { throw KumoError.model }
        let ins = try await number("NumberOfSources")
        let outs = try await number("NumberOfDestinations")
        let models: [Int: (Int,Int)] = [1:(16,16), 2:(16,4), 3:(32,32), 4:(32,4), 5:(64,64),
                                      10:(16,16), 11:(32,32), 12:(64,64)]
        guard let expected = models[product], expected == (ins, outs) else { throw KumoError.model }
        let name = String(format: "KUMO %02d%02d", ins, outs) + (product >= 10 ? "-12G" : "")
        return (name, ins, outs)
    }

    func snapshot() async throws -> Matrix {
        let (name, ins, outs) = try await identify()
        size = (ins, outs)
        var m = Matrix(model: name, inputs: [], outputs: [], routes: [])
        for i in 1...ins {
            let text = try await label("Source\(i)", fallback: "Source \(i)")
            m.inputs.append(text)
        }
        for d in 1...outs {
            let text = try await label("Destination\(d)", fallback: "Destination \(d)")
            m.outputs.append(text)
        }
        for d in 1...outs {
            let state = try await output(d)
            m.routes.append(state)
        }
        return m
    }

    func output(_ d: Int) async throws -> OutputState {
        guard let size, (1...size.outputs).contains(d) else { throw KumoError.model }
        async let source = number("XPT_Destination\(d)_Status")
        async let locked = number("XPT_Destination\(d)_Locked")
        let (s, l) = try await (source, locked)
        guard (0...size.inputs).contains(s), (0...1).contains(l) else { throw KumoError.malformed }
        return OutputState(source: s, locked: l == 1)
    }

    func take(_ patch: Patch) async throws -> OutputState {
        guard let size, (1...size.inputs).contains(patch.source) else { throw KumoError.model }
        let d = patch.destination
        let before = try await output(d)
        try patch.check(before)
        let url = endpoint.config("XPT_Destination\(d)_Status", value: patch.source)
        // Never replay a write when the result is uncertain.
        _ = try await send(URLRequest(url: url))
        let after = try await output(d)
        guard after.source == patch.source else { throw KumoError.unconfirmed }
        return after
    }
}


extension KumoClient {
    func readSalvo(_ slot: Int) async throws -> Salvo {
        guard (1...8).contains(slot) else { throw SalvoProblem.invalidData }
        let data = try await send(URLRequest(url: endpoint.config("Salvo\(slot)")))
        return try Salvo.parse(data, slot: slot)
    }

    func salvoBank() async throws -> [Salvo] {
        var bank = [Salvo]()
        for id in 1...8 {
            let item = try await readSalvo(id)
            bank.append(item)
        }
        return bank
    }

    private func readOutputs() async throws -> [OutputState] {
        guard let size else { throw KumoError.model }
        var rows = [OutputState]()
        for d in 1...size.outputs {
            let row = try await output(d)
            rows.append(row)
        }
        return rows
    }

    // Only a confirmed recall submits TakeSalvo. Editing a slot uses the
    // KUMO options form and never replays individual crosspoints.
    func editSalvo(_ old: Salvo, action: SalvoAction, name: String, reviewed: [OutputState]) async throws -> Salvo {
        guard let size, reviewed.count == size.outputs, action != .recall else { throw SalvoProblem.invalidData }
        let bank = try await salvoBank()
        let updated = try old.revision(action, name: name, routes: reviewed, bank: bank)
        if action == .save {
            let live = try await readOutputs()
            guard live == reviewed else { throw SalvoProblem.stale }
        }
        let current = try await readSalvo(old.id)
        guard current == old else { throw SalvoProblem.stale }
        let json = try updated.encoded()
        guard let value = json.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw SalvoProblem.invalidData
        }
        var request = URLRequest(url: endpoint.base.appendingPathComponent("options"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("paramName=eParamID_Salvo\(old.id)&newValue=\(value)".utf8)
        _ = try await send(request)
        let result = try await readSalvo(old.id)
        guard result == updated else { throw SalvoProblem.readback }
        return result
    }

    func recallSalvo(_ item: Salvo, reviewed: [OutputState]) async throws -> [OutputState] {
        guard let size, reviewed.count == size.outputs else { throw SalvoProblem.invalidData }
        let before = try await readOutputs()
        try item.validateRecall(before, inputs: size.inputs)
        guard before == reviewed else { throw SalvoProblem.stale }
        let current = try await readSalvo(item.id)
        guard current == item else { throw SalvoProblem.stale }
        let url = endpoint.config("TakeSalvo", value: item.id)
        _ = try await send(URLRequest(url: url))
        // Allow a short settling period. Only readback can be retried.
        for pass in 0..<3 {
            if pass > 0 { try await Task.sleep(for: .milliseconds(180)) }
            let actual = try await readOutputs()
            if actual.map(\.source) == item.expectedSources(from: before) { return actual }
        }
        throw SalvoProblem.recallMismatch
    }
}
