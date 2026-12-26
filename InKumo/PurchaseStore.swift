import StoreKit
import SwiftUI

@MainActor
final class PurchaseStore: ObservableObject {
    @Published private(set) var status: AccessStatus = .checking
    @Published private(set) var trialProduct: Product?
    @Published private(set) var fullProduct: Product?
    @Published private(set) var busy = false
    @Published private(set) var loadingPrices = false
    @Published private(set) var message: String?
    private let ids: StoreIDs?
    typealias ProductLookup = @Sendable (String) async throws -> [Product]
    private let lookup: ProductLookup
    private var refreshID = 0
    private var priceID = 0
    private var restoreID = 0
    #if DEBUG && targetEnvironment(simulator)
    private var emptyStoreTest: AccessStatus? {
        switch ProcessInfo.processInfo.environment["INKUMO_EMPTY_STORE"] {
        case "checking": return .checking
        case "fresh": return .ready
        case "expired": return .expired
        default: return nil
        }
    }
    #endif
    private var clock: TrialClock
    private var evidence = AccessEvidence()

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard,
         lookup: @escaping ProductLookup = { try await Product.products(for: [$0]) }) {
        self.lookup = lookup
        ids = StoreIDs(info: bundle.infoDictionary ?? [:])
        clock = TrialClock(defaults: defaults)
    }

    var options: PurchaseOptions {
        PurchaseOptions(status: status, trialPrice: trialProduct?.price, fullPrice: fullProduct?.price)
    }

    private func evaluate() {
        var now = Date()
        if let start = evidence.trialStart, !evidence.full {
            now = clock.observe(start: start, signed: evidence.lastSigned, now: now)
        }
        let next = evidence.resolve(now: now)
        if next != status {
            status = next
            message = nil
        }
    }

    func checkDeadline() {
        if status.trialEnd != nil { evaluate() }
    }

    // This deadline belongs to the launch screen. An overlapping foreground
    // refresh can supersede start() before the entitlement check completes.
    func monitorLaunch() async {
        guard status == .checking else { return }
        do { try await Task.sleep(for: .seconds(10)) } catch { return }
        guard status == .checking else { return }
        status = .unverified
        message = "Apple hasn’t confirmed your access yet. Retry or restore your purchase."
    }

    func monitorExpiry() async {
        while !Task.isCancelled, let end = status.trialEnd {
            checkDeadline()
            if status.trialEnd == nil { return }
            do { try await Task.sleep(for: .seconds(max(0.1, min(10, end.timeIntervalSinceNow)))) }
            catch { return }
        }
    }

    func refresh() async {
        #if DEBUG && targetEnvironment(simulator)
        if let emptyStoreTest { status = emptyStoreTest; return }
        #endif
        guard let ids else { status = .unverified; message = "Missing App Store product identifiers."; return }
        refreshID += 1
        let request = refreshID
        var next = AccessEvidence()
        for await result in StoreKit.Transaction.currentEntitlements {
            let tx: StoreKit.Transaction
            let verified: Bool
            switch result {
            case .verified(let value): tx = value; verified = true
            case .unverified(let value, _): tx = value; verified = false
            }
            next.record(ids: ids, product: tx.productID, originalDate: tx.originalPurchaseDate,
                        signedDate: tx.signedDate, verified: verified,
                        nonConsumable: tx.productType == .nonConsumable, revoked: tx.revocationDate != nil)
        }
        guard request == refreshID, !Task.isCancelled else { return }
        evidence = next
        evaluate()
    }

    func loadProducts() async {
        guard let ids else { return }
        #if DEBUG && targetEnvironment(simulator)
        if emptyStoreTest != nil { return }
        #endif
        priceID += 1
        let request = priceID
        loadingPrices = true
        trialProduct = nil
        fullProduct = nil
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard request == priceID else { return }
            priceID += 1
            loadingPrices = false
            if fullProduct == nil { message = "The App Store is taking too long. Please retry." }
        }
        defer {
            timeout.cancel()
            if priceID == request { loadingPrices = false }
        }
        // Publish each validated product as soon as it arrives. A missing or
        // slow free product must never prevent buying the paid one.
        async let full: Void = fetchProduct(ids.full, trial: false, request: request)
        if status != .expired && status.trialEnd == nil {
            await fetchProduct(ids.trial, trial: true, request: request)
        }
        await full
    }

    private func fetchProduct(_ id: String, trial: Bool, request: Int) async {
        for attempt in 0...1 {
            guard request == priceID, !Task.isCancelled else { return }
            do {
                if attempt > 0 { try await Task.sleep(for: .milliseconds(450)) }
                guard request == priceID else { return }
                let products = try await lookup(id)
                guard request == priceID, !Task.isCancelled else { return }
                guard let product = products.first(where: { $0.id == id }) else { continue }
                guard product.type == .nonConsumable else { return }
                if trial {
                    if product.price == 0 { trialProduct = product }
                } else if product.price > 0 {
                    fullProduct = product
                }
                return
            } catch {
                if Task.isCancelled { return }
            }
        }
    }

    func observe() async {
        for await result in StoreKit.Transaction.updates {
            guard !Task.isCancelled else { return }
            await process(result)
        }
    }

    func start() async {
        await refresh()
        for await result in StoreKit.Transaction.unfinished {
            guard !Task.isCancelled else { return }
            await process(result)
        }
    }

    private func process(_ result: VerificationResult<StoreKit.Transaction>, expected: String? = nil) async {
        guard case .verified(let tx) = result else {
            if expected != nil { message = "Apple could not verify the purchase. Try Restore Purchases." }
            return
        }
        guard ids?.contains(tx.productID) == true, tx.productType == .nonConsumable,
              expected == nil || expected == tx.productID else {
            if expected != nil { message = "The App Store returned an unexpected product." }
            return
        }
        await refresh()
        // Keep an undelivered transaction unfinished so StoreKit can redeliver it.
        let delivered = tx.revocationDate != nil || status == .unlocked ||
            (tx.productID == ids?.trial && (status.trialEnd != nil || status == .expired))
        guard delivered else {
            message = "Purchase received. Restore Purchases to verify access."
            return
        }
        await tx.finish()
    }

    func purchase(trial: Bool, displayedPrice: String) async {
        guard !busy, let ids else { return }
        guard fullProduct?.displayPrice == displayedPrice else {
            message = "The price changed. Review the current offer and tap again."
            return
        }
        checkDeadline()
        guard trial ? options.canStart : options.canPurchase,
              let product = trial ? trialProduct : fullProduct,
              product.id == (trial ? ids.trial : ids.full), AppStore.canMakePayments else {
            message = "Purchases are unavailable. Check your App Store account and purchase restrictions."
            return
        }
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result): await process(result, expected: product.id)
            case .pending: message = "Waiting for App Store approval. Access updates automatically when approved."
            case .userCancelled: break
            @unknown default: message = "Purchase not confirmed. Try Restore Purchases."
            }
        } catch {
            message = "The App Store could not complete the purchase. Please try again."
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        message = nil
        restoreID += 1
        let request = restoreID
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard request == restoreID else { return }
            restoreID += 1
            busy = false
            message = "Apple hasn’t confirmed the restore yet. You can retry while we wait."
        }
        defer {
            timeout.cancel()
            if request == restoreID { busy = false }
        }
        do {
            // Recover a verified local purchase even on an isolated router LAN.
            await refresh()
            guard request == restoreID else { return }
            if status != .unlocked {
                try await AppStore.sync()
                await refresh()
            }
            guard request == restoreID else { return }
            switch status {
            case .unlocked: message = "Full access restored."
            case .trial: message = "Trial restored with its original end date."
            case .expired: message = "Your trial has ended. No full purchase was found."
            case .ready: message = "No purchase or trial was found for this Apple Account."
            default: message = "Apple could not verify access. Please retry."
            }
        } catch {
            guard request == restoreID else { return }
            message = "Restore failed. Check your connection and Apple Account."
        }
    }

    func retry() async {
        guard !busy else { return }
        message = nil
        async let entitlement: Void = refresh()
        if status != .unlocked { await loadProducts() }
        await entitlement
        #if DEBUG && targetEnvironment(simulator)
        if emptyStoreTest != nil { message = "The App Store is unavailable." }
        #endif
    }
}
