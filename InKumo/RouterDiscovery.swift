import Foundation
import Combine
import Darwin

// Browse advertised web services only while the chooser is visible.
// A matching HTTP port or a successful TCP handshake alone is insufficient.
@MainActor
final class RouterDiscovery: NSObject, ObservableObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    enum Availability: Equatable {
        case checking, online(String), protected, offline
    }
    @Published private(set) var status = [String: Availability]()
    @Published private(set) var nearby = [RouterProfile]()
    @Published private(set) var failure: String?

    private var browser: NetServiceBrowser?
    private var resolving = [String: NetService]()
    private var advertised = [String: RouterProfile]()
    private var candidates = Set<String>()
    private var known = [String: RouterProfile]()
    private var pending = [String]()
    private var jobs = [String: Task<Void, Never>]()
    private var timer: Task<Void, Never>?
    private var generation = 0

    func start(_ book: RouterBook) {
        stop()
        failure = nil
        let browser = NetServiceBrowser()
        self.browser = browser
        browser.delegate = self
        browser.searchForServices(ofType: "_http._tcp.", inDomain: "local.")
        update(book)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                self?.refresh()
            }
        }
    }

    func update(_ book: RouterBook) {
        known = [:]
        for item in book.recent + book.saved { known[item.id] = item }
        refresh()
    }

    func stop() {
        generation += 1
        timer?.cancel()
        timer = nil
        browser?.delegate = nil
        browser?.stop()
        browser = nil
        for service in resolving.values { service.delegate = nil; service.stop() }
        for task in jobs.values { task.cancel() }
        resolving.removeAll()
        pending.removeAll()
        jobs.removeAll()
        advertised.removeAll()
        candidates.removeAll()
        known.removeAll()
        status.removeAll()
        nearby.removeAll()
    }

    private func refresh() {
        guard browser != nil else { return }
        for key in known.keys { enqueue(key) }
        for p in advertised.values where candidates.contains(p.id) { enqueue(p.id) }
        rebuild()
    }

    private func enqueue(_ key: String) {
        guard jobs[key] == nil, !pending.contains(key) else { return }
        pending.append(key)
        if status[key] == nil { status[key] = .checking }
        pump()
    }

    private func pump() {
        while jobs.count < 4, !pending.isEmpty {
            let key = pending.removeFirst()
            guard known[key] != nil || advertised.values.contains(where: { $0.id == key }) else { continue }
            let run = generation
            jobs[key] = Task { [weak self] in
                let result = await Self.check(key)
                guard let self, !Task.isCancelled, self.generation == run else { return }
                self.jobs[key] = nil
                if case .online = result { self.candidates.insert(key) }
                self.status[key] = result
                self.rebuild()
                self.pump()
            }
        }
    }

    private static func check(_ host: String) async -> Availability {
        do {
            let client = try KumoClient(address: host, quickCheck: true)
            let identity = try await client.identify()
            return .online(identity.name)
        } catch KumoError.authentication {
            return .protected
        } catch { return .offline }
    }

    private func rebuild() {
        var results = [String: RouterProfile]()
        for var profile in advertised.values {
            let key = profile.id
            switch status[key] ?? .checking {
            case .online(let model): profile.model = model
            case .protected where candidates.contains(key) || known[key]?.model.isEmpty == false:
                profile.model = known[key]?.model ?? ""
            default: continue
            }
            if let label = known[key]?.name, !label.isEmpty { profile.name = label }
            results[key] = profile
        }
        nearby = results.values.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard self.browser === browser else { return }
        resolving[service.name]?.stop()
        resolving[service.name] = service
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard self.browser === browser else { return }
        resolving.removeValue(forKey: service.name)?.stop()
        advertised[service.name] = nil
        rebuild()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard self.browser === browser else { return }
        failure = "Discovery unavailable. Check Local Network access or use Add Manual."
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard resolving[sender.name] === sender, sender.port == 80 else { return }
        let hostname = (sender.hostName ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let ipv4 = (sender.addresses ?? []).compactMap { data -> String? in
            guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
            var address = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            guard Int32(address.sin_family) == AF_INET else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &address.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
            return String(cString: buffer)
        }.first
        let host = ipv4 ?? hostname
        guard (try? Endpoint(host)) != nil else { return }
        let item = RouterProfile(host, name: sender.name)
        advertised[sender.name] = item
        let identity = (sender.name + " " + hostname).lowercased()
        if identity.contains("kumo") { candidates.insert(item.id) }
        // Custom system names may omit KUMO. Read the product ID once on
        // the advertised web service. Never enumerate a subnet or send login data.
        enqueue(item.id)
    }
}
