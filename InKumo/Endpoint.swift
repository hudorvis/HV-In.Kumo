import Foundation

enum KumoError: LocalizedError, Equatable {
    case address, authentication, malformed, model, stale, locked, unconfirmed
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .address: return "Enter a local IPv4 address or a .local hostname."
        case .authentication: return "Access denied. Check the router password and lock status."
        case .malformed: return "Unexpected KUMO response. Check the address and firmware."
        case .model: return "Unsupported KUMO model or matrix size."
        case .stale: return "The selected output changed. Review its new source before taking."
        case .locked: return "The router has locked this destination."
        case .unconfirmed: return "Take was not confirmed. Check the output on the router."
        case .http(let code): return "Router returned HTTP \(code)."
        }
    }
}

struct Endpoint: Sendable {
    let base: URL
    init(_ address: String) throws {
        let name = address.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        let ip = parts.count == 4 && parts.allSatisfy { part in
            guard let v = UInt8(part) else { return false }
            return String(v) == String(part)
        }
        let bonjour = name.hasSuffix(".local") && name.utf8.count < 254 && parts.allSatisfy { part in
            !part.isEmpty && part.utf8.count <= 63 && part.first != "-" && part.last != "-" &&
            part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        guard ip || bonjour, let url = URL(string: "http://\(name)") else { throw KumoError.address }
        base = url
    }

    func config(_ parameter: String, value: Int? = nil) -> URL {
        var items = [URLQueryItem(name: "action", value: value == nil ? "get" : "set"),
                     URLQueryItem(name: "configid", value: "0"),
                     URLQueryItem(name: "paramid", value: "eParamID_" + parameter)]
        if let value { items.append(URLQueryItem(name: "value", value: String(value))) }
        return base.appendingPathComponent("config").appending(queryItems: items)
    }
}

enum LabelError: LocalizedError {
    case invalid, changed, unconfirmed, lockUnconfirmed, feedChanged
    var errorDescription: String? {
        switch self {
        case .invalid: return "Use a single line in each field."
        case .changed: return "Another panel changed this label."
        case .unconfirmed: return "The KUMO returned different label text."
        case .feedChanged: return "The source changed during the lock update. Check the live feed and lock."
        case .lockUnconfirmed: return "The KUMO did not confirm the destination lock."
        }
    }
}

extension Endpoint {
    func labelURL(_ channel: ChannelID, line: Int, value: String) throws -> URL {
        guard line == 1 || line == 2 else { throw LabelError.invalid }
        // Encode literal plus, ampersand and percent signs as data.
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded = value.addingPercentEncoding(withAllowedCharacters: safe),
              var parts = URLComponents(url: config(channel.parameter(line)), resolvingAgainstBaseURL: false)
            else { throw LabelError.invalid }
        parts.percentEncodedQuery = "action=set&configid=0&paramid=eParamID_\(channel.parameter(line))&value=\(encoded)"
        guard let url = parts.url else { throw LabelError.invalid }
        return url
    }
}
