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
    var channelLabels: [ChannelID: ChannelLabel] = [:]
    func input(_ id: Int) -> String { inputs.indices.contains(id - 1) ? inputs[id - 1] : "Unrouted" }
    func count(_ id: Int) -> Int { routes.filter { $0.source == id }.count }

    func destinations(for source: Int) -> [String] {
        routes.indices.compactMap { routes[$0].source == source ? outputs[$0] : nil }
    }

    // Numbered placeholders describe a panel, never a live route.
    static func numbered(sources: Int = 16, destinations: Int = 16) -> Matrix {
        Matrix(model: "",
               inputs: (0..<sources).map { "Source \($0 + 1)" },
               outputs: (0..<destinations).map { "Destination \($0 + 1)" },
               routes: Array(repeating: OutputState(source: 0, locked: false), count: destinations))
    }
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
    private(set) var sourcePickedLast = false
    mutating func selectSource(_ id: Int) {
        source = source == id ? nil : id
        sourcePickedLast = source != nil
    }
    func highlightedSource(on matrix: Matrix) -> Int? {
        guard let destination else { return source }
        let live = matrix.routes[destination - 1].source
        return live > 0 ? live : nil
    }
    func highlightsCable(source input: Int, destination output: Int) -> Bool {
        if let destination { return destination == output }
        return source == input
    }
    mutating func selectDestination(_ id: Int, on matrix: Matrix) {
        // A proposed switch belongs to one output. Browsing to another
        // destination must not silently arm that output for a Take.
        if destination != nil { source = nil }
        sourcePickedLast = false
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

    mutating func save(_ item: RouterProfile, replacing oldAddress: String? = nil) {
        // Moving a favourite must not rewrite the history of real connections.
        saved.removeAll { $0.id == item.id || $0.id == oldAddress }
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

struct ChannelID: Hashable, Identifiable, Sendable {
    let input: Bool
    let number: Int
    var id: Self { self }
    var title: String { "\(input ? "Source" : "Destination") \(number)" }
    func parameter(_ line: Int) -> String {
        "XPT_\(input ? "Source" : "Destination")\(number)_Line_\(line)"
    }
}

struct ChannelLabel: Equatable, Sendable {
    var name: String
    var description: String

    var valid: Bool {
        [name, description].allSatisfy { $0.rangeOfCharacter(from: .controlCharacters) == nil }
    }

    func display(_ channel: ChannelID) -> String {
        let text = [name, description].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty ? channel.title : text
    }
}

extension Matrix {
    func label(for channel: ChannelID) -> ChannelLabel {
        channelLabels[channel] ?? ChannelLabel(name: (channel.input ? inputs : outputs)[channel.number - 1], description: "")
    }

    // Only the channel's own two label lines supply its tile. A numbered
    // fallback is for display only and must never populate a blank editor.
    func tileLabel(for channel: ChannelID) -> ChannelLabel {
        let raw = label(for: channel)
        let name = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChannelLabel(name: name.isEmpty ? channel.title : name,
                            description: raw.description.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    mutating func update(_ channel: ChannelID, with label: ChannelLabel) {
        channelLabels[channel] = label
        if channel.input { inputs[channel.number - 1] = label.display(channel) }
        else { outputs[channel.number - 1] = label.display(channel) }
    }
}

struct ChannelSettings: Equatable, Sendable {
    var label: ChannelLabel
    var output: OutputState?
}
