import Foundation

struct OutputState: Equatable, Sendable {
    var source: Int
    var locked: Bool
}

struct Matrix: Equatable, Sendable {
    let model: String
    var inputs: [String]
    var outputs: [String]
    var routes: [OutputState]  // Array offsets are zero-based. Wire and display IDs are one-based.
    func input(_ id: Int) -> String { inputs.indices.contains(id - 1) ? inputs[id - 1] : "Unrouted" }
    func count(_ id: Int) -> Int { routes.filter { $0.source == id }.count }

    func destinations(for source: Int) -> [String] {
        routes.indices.compactMap { routes[$0].source == source ? outputs[$0] : nil }
    }

    static let demo = Matrix(model: "KUMO 1616",
        inputs: ["Camera 1", "Camera 2", "Camera 3", "FlyCam", "Steadicam", "EVS A", "EVS B", "Media Player",
                 "ATEM PGM", "ATEM PVW", "Clean Feed", "Graphics", "Remote 1", "Remote 2", "Test Bars", "Black"],
        outputs: ["Program", "Preview", "Director", "Vision Mixer", "Replay A", "Replay B", "Multiview 1", "Multiview 2",
                  "Recorder 1", "Recorder 2", "LED Wall", "Commentary", "Stream", "Engineering", "Return 1", "Return 2"],
        routes: [9,10,1,4,2,5,3,6,9,11,8,1,9,15,12,7].enumerated().map {
            OutputState(source: $0.element, locked: $0.offset == 0)
        })
}

struct Patch: Equatable, Sendable {
    let source: Int
    let destination: Int
    let previous: Int
    func check(_ current: OutputState) throws {
        guard !current.locked else { throw KumoError.locked }
        guard current.source == previous, source != previous else { throw KumoError.stale }
    }
}

struct Selection: Equatable {
    var source: Int?
    var destination: Int?
    var previous: Int?
    mutating func selectDestination(_ id: Int, on matrix: Matrix) {
        destination = destination == id ? nil : id
        previous = destination.map { matrix.routes[$0 - 1].source }
    }
    func proposed(on matrix: Matrix) -> Patch? {
        guard let source, let destination, let previous, matrix.inputs.indices.contains(source - 1),
              matrix.routes.indices.contains(destination - 1) else { return nil }
        let patch = Patch(source: source, destination: destination, previous: previous)
        do { try patch.check(matrix.routes[destination - 1]); return patch } catch { return nil }
    }
}


struct RouterProfile: Identifiable, Codable, Equatable, Sendable {
    let address: String
    var name: String
    var model: String
    var id: String { address }
    var displayName: String { !name.isEmpty ? name : (model.isEmpty ? address : model) }
    init(_ address: String, name: String = "", model: String = "") {
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
    }
}

struct RouterBook: Codable, Equatable {
    var recent: [RouterProfile] = []
    var saved: [RouterProfile] = []

    mutating func connected(_ item: RouterProfile) {
        recent.removeAll { $0.id == item.id }
        recent.insert(item, at: 0)
        recent = Array(recent.prefix(5))
        if let index = saved.firstIndex(where: { $0.id == item.id }) { saved[index] = item }
    }

    mutating func save(_ item: RouterProfile) {
        saved.removeAll { $0.id == item.id }
        saved.append(item)
        saved.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if let index = recent.firstIndex(where: { $0.id == item.id }) { recent[index] = item }
    }

    private static let key = "kumo.routerBook.v1"
    func persist(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
    static func restore(_ defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key),
              let book = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return book
    }
}
