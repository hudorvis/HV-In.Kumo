import Foundation

enum AccessChecks {
    static func run() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "InKumo/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        let ids = StoreIDs(info: info)!
        precondition(ids.trial == "In.Kumo.Trial" && ids.full == "In.Kumo.Full")
        precondition(StoreIDs(info: [:]) == nil)
        precondition(StoreIDs(info: ["InKumoTrialProductID": ids.full, "InKumoFullProductID": ids.full]) == nil)
        let file = try Data(contentsOf: URL(fileURLWithPath: "Tests/InKumo.storekit"))
        let config = try JSONSerialization.jsonObject(with: file) as! [String: Any]
        let products = config["products"] as! [[String: Any]]
        precondition(products.count == 2)
        for id in [ids.trial, ids.full] {
            let p = products.first { $0["productID"] as? String == id }!
            let reference = id == ids.trial ? "au.h-v.in.kumo.trial" : "au.h-v.in.kumo.full"
            precondition(p["referenceName"] as? String == reference && p["type"] as? String == "NonConsumable")
        }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(1_209_600)
        var evidence = AccessEvidence()
        precondition(evidence.resolve(now: start) == .ready)
        func add(_ product: String, date: Date? = nil, signed: Date? = nil, verified: Bool = true,
                 nonConsumable: Bool = true, revoked: Bool = false) {
            evidence.record(ids: ids, product: product, originalDate: date ?? start, signedDate: signed ?? start,
                            verified: verified, nonConsumable: nonConsumable, revoked: revoked)
        }
        add("In.Kumo_Trial")
        add("au.h-v.in.kumo.full")
        add(ids.full, revoked: true)
        add(ids.trial, nonConsumable: false)
        precondition(evidence.resolve(now: start) == .ready)
        add(ids.full, verified: false)
        precondition(evidence.resolve(now: start) == .unverified)
        add(ids.trial)
        add(ids.trial, date: start.addingTimeInterval(90_000))
        precondition(evidence.resolve(now: start) == .trial(until: end))
        precondition(evidence.resolve(now: end.addingTimeInterval(-0.1)).hasAccess)
        precondition(evidence.resolve(now: end) == .expired)
        precondition(!evidence.resolve(now: end.addingTimeInterval(1)).hasAccess)
        add(ids.full)
        precondition(evidence.resolve(now: .distantFuture) == .unlocked)
        evidence = AccessEvidence()
        add(ids.trial, signed: end)
        precondition(evidence.resolve(now: start) == .expired)

        let suite = "InKumoTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var clock = TrialClock(defaults: defaults)
        precondition(clock.observe(start: start, signed: start, now: end) == end)
        var restored = TrialClock(defaults: defaults)
        precondition(restored.observe(start: start, signed: start, now: start) == end)
        let other = start.addingTimeInterval(200)
        precondition(restored.observe(start: other, signed: other, now: other) == other)
        for state: AccessStatus in [.ready, .checking, .unlocked, .expired, .trial(until: end), .unverified] {
            let opts = PurchaseOptions(status: state, trialPrice: 0, fullPrice: 1)
            precondition(opts.canStart == (state == .ready))
            precondition(opts.canPurchase == (state != .checking && state != .unlocked))
        }
        let missing = PurchaseOptions(status: .ready, trialPrice: 0, fullPrice: nil)
        precondition(!missing.canStart && !missing.canPurchase && missing.needsRetry)
        let paidTrial = PurchaseOptions(status: .ready, trialPrice: 1, fullPrice: 5)
        precondition(!paidTrial.canStart && paidTrial.canPurchase && paidTrial.needsRetry)
        let noTrial = PurchaseOptions(status: .expired, trialPrice: nil, fullPrice: 5)
        precondition(!noTrial.canStart && noTrial.canPurchase && !noTrial.needsRetry)
        print("Passed product configuration, expiry, clock rollback, restore, verification and purchase availability checks")
    }
}
