import Foundation

enum SalvoProblem: LocalizedError {
    case invalidData, empty, invalidName, duplicate, stale, locked(Int), readback, recallMismatch
    var errorDescription: String? {
        switch self {
        case .invalidData: return "Unrecognised salvo data. Check this router’s firmware and salvo settings."
        case .empty: return "Select a configured salvo to use this action."
        case .invalidName: return "Enter a name without control characters."
        case .duplicate: return "That name is already in use. Choose a different name."
        case .stale: return "The router changed while you were reviewing it. Refresh and check the slot again."
        case .locked(let n): return "Output \(n) is locked. Recall cancelled."
        case .readback: return "The saved slot did not match. Check it on the KUMO before trying again."
        case .recallMismatch: return "The router did not confirm every route. Check the live outputs before trying again."
        }
    }
}

enum SalvoAction: String, Sendable, Identifiable {
    case recall = "Recall", save = "Save", rename = "Rename", delete = "Delete"
    var id: String { rawValue }
    var needsName: Bool { self == .save || self == .rename }
}

// AJA KUMO REST Automation 4.7.1 uses 1-based slots and a fixed 64-value
// source vector indexed by destination, including on smaller frames.
struct Salvo: Identifiable, Equatable, Sendable {
    let id: Int
    var name: String
    let valid: Bool
    let sources: [Int]
    var title: String { valid ? (name.isEmpty ? "Salvo \(id)" : name) : "Empty" }

    static func blank(_ id: Int) -> Self {
        Salvo(id: id, name: "Salvo \(id)", valid: false, sources: Array(repeating: 0, count: 64))
    }

    static func demoBank() -> [Salvo] {
        let studio = Matrix.demo.routes.map(\.source)
        var rehearsal = studio
        rehearsal[1] = 4
        rehearsal[2] = 2
        rehearsal[10] = 12
        var replay = studio
        replay[1] = 6
        replay[8] = 7
        return [("Studio", studio), ("Rehearsal", rehearsal), ("Replay", replay)].enumerated().map {
            Salvo(id: $0.offset + 1, name: $0.element.0, valid: true,
                  sources: $0.element.1 + Array(repeating: 0, count: 64 - studio.count))
        } + (4...8).map { blank($0) }
    }

    static func parse(_ data: Data, slot: Int) throws -> Salvo {
        var obj = try JSONSerialization.jsonObject(with: data)
        if let wrapper = obj as? [String: Any], let value = wrapper["value"] { obj = value }
        if let s = obj as? String { obj = try JSONSerialization.jsonObject(with: Data(s.utf8)) }
        guard (1...8).contains(slot), let dict = obj as? [String: Any],
              let index = dict["index"], String(describing: index) == String(slot),
              let name = dict["name"] as? String, let flag = dict["valid"],
              let entries = dict["salvodata"] as? [Any], entries.count == 64 else { throw SalvoProblem.invalidData }
        let valid: Bool
        switch String(describing: flag).lowercased() {
        case "1", "true": valid = true
        case "0", "false": valid = false
        default: throw SalvoProblem.invalidData
        }
        let sources = try entries.map { entry -> Int in
            guard let n = Int(String(describing: entry)), (0...64).contains(n) else { throw SalvoProblem.invalidData }
            return n
        }
        return Salvo(id: slot, name: name, valid: valid, sources: sources)
    }

    func encoded() throws -> String {
        guard (1...8).contains(id), sources.count == 64,
              sources.allSatisfy({ (0...64).contains($0) }) else { throw SalvoProblem.invalidData }
        let payload: [String: Any] = ["index": String(id), "name": name, "valid": valid ? "true" : "false",
                                      "salvodata": sources]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    func changes(from routes: [OutputState]) -> [Int] {
        routes.indices.filter { sources.indices.contains($0) && sources[$0] != 0 && sources[$0] != routes[$0].source }
    }

    func expectedSources(from routes: [OutputState]) -> [Int] {
        routes.indices.map { sources[$0] == 0 ? routes[$0].source : sources[$0] }
    }

    func validateRecall(_ routes: [OutputState], inputs: Int) throws {
        guard valid else { throw SalvoProblem.empty }
        guard sources.count == 64, !routes.isEmpty, routes.count <= 64,
              sources.prefix(routes.count).allSatisfy({ (0...inputs).contains($0) }) else {
            throw SalvoProblem.invalidData
        }
        if let i = changes(from: routes).first(where: { routes[$0].locked }) { throw SalvoProblem.locked(i + 1) }
    }

    func revision(_ action: SalvoAction, name draft: String, routes: [OutputState], bank: [Salvo]) throws -> Salvo {
        guard bank.first(where: { $0.id == id }) == self else { throw SalvoProblem.stale }
        guard action == .save || valid else { throw SalvoProblem.empty }
        if action == .delete { return .blank(id) }
        guard action.needsName else { throw SalvoProblem.invalidData }
        let label = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label.rangeOfCharacter(from: .controlCharacters) == nil else { throw SalvoProblem.invalidName }
        guard !bank.contains(where: { $0.id != id && $0.valid && $0.name.caseInsensitiveCompare(label) == .orderedSame })
            else { throw SalvoProblem.duplicate }
        if action == .rename {
            var updated = self
            updated.name = label
            return updated
        }
        guard (1...64).contains(routes.count) else { throw SalvoProblem.invalidData }
        let snapshot = routes.map(\.source) + Array(repeating: 0, count: 64 - routes.count)
        return Salvo(id: id, name: label, valid: true, sources: snapshot)
    }
}
