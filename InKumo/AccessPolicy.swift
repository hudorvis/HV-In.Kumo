import Foundation

struct StoreIDs: Equatable, Sendable {
    let trial: String
    let full: String

    init?(info: [String: Any]) {
        guard let trial = info["InKumoTrialProductID"] as? String,
              let full = info["InKumoFullProductID"] as? String,
              !trial.isEmpty, !full.isEmpty, trial != full else { return nil }
        self.trial = trial
        self.full = full
    }

    func contains(_ id: String) -> Bool { id == trial || id == full }
}

enum AccessStatus: Equatable, Sendable {
    case checking, ready, trial(until: Date), expired, unlocked, unverified

    var hasAccess: Bool {
        switch self {
        case .trial, .unlocked: return true
        default: return false
        }
    }

    var trialEnd: Date? {
        if case .trial(let end) = self { return end }
        return nil
    }
}

struct AccessEvidence {
    static let duration: TimeInterval = 14 * 24 * 60 * 60
    private(set) var trialStart: Date?
    private(set) var lastSigned = Date.distantPast
    private(set) var full = false
    private(set) var verificationFailed = false

    mutating func record(ids: StoreIDs, product: String, originalDate: Date, signedDate: Date,
                         verified: Bool, nonConsumable: Bool, revoked: Bool) {
        guard ids.contains(product) else { return }
        guard verified else { verificationFailed = true; return }
        guard nonConsumable, !revoked else { return }
        if product == ids.full {
            full = true
        } else {
            trialStart = min(trialStart ?? .distantFuture, originalDate)
            lastSigned = max(lastSigned, signedDate)
        }
    }

    func resolve(now: Date) -> AccessStatus {
        if full { return .unlocked }
        if let start = trialStart {
            let end = start.addingTimeInterval(Self.duration)
            return max(now, lastSigned) < end ? .trial(until: end) : .expired
        }
        return verificationFailed ? .unverified : .ready
    }
}

// A clock observation can only shorten the remaining time. It never grants
// access. Every launch needs a verified Apple non-consumable entitlement.
struct TrialClock {
    private var key: String?
    private var floorDate = Date.distantPast
    private var anchor = ContinuousClock.now
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    mutating func observe(start: Date, signed: Date, now: Date = Date()) -> Date {
        let next = "InKumo.trial.observed.\(start.timeIntervalSince1970)"
        let instant = ContinuousClock.now
        if next != key {
            key = next
            floorDate = defaults.object(forKey: next) as? Date ?? .distantPast
            anchor = instant
        }
        let elapsed = anchor.duration(to: instant).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let end = start.addingTimeInterval(AccessEvidence.duration)
        floorDate = min(end, max(now, signed, floorDate.addingTimeInterval(seconds)))
        anchor = instant
        let stored = defaults.object(forKey: next) as? Date ?? .distantPast
        if floorDate > stored && (floorDate == end || floorDate.timeIntervalSince(stored) >= 30) {
            defaults.set(floorDate, forKey: next)
        }
        return floorDate
    }
}

struct PurchaseOptions {
    let status: AccessStatus
    let trialPrice: Decimal?
    let fullPrice: Decimal?

    var canPurchase: Bool { status != .checking && status != .unlocked && (fullPrice ?? 0) > 0 }
    var canStart: Bool { status == .ready && trialPrice == .zero && canPurchase }
    var needsRetry: Bool {
        status != .checking && status != .unlocked &&
            (status == .unverified || !canPurchase || (status == .ready && !canStart))
    }
}
