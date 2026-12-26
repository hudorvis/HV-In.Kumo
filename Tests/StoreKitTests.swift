import StoreKit
import StoreKitTest
import XCTest
@testable import InKumo

final class StoreKitTests: XCTestCase {
    @MainActor
    func testPurchaseWithoutTrialAndRestoreWithoutPrices() async throws {
        let config = try XCTUnwrap(Bundle(for: StoreKitTests.self).url(forResource: "InKumo", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: config)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        let store = PurchaseStore()
        await store.retry()
        guard store.fullProduct?.price == Decimal(string: "9.99"), store.trialProduct?.price == 0 else {
            return XCTFail("The simulator did not load the local test prices. Check the StoreKit test runtime.")
        }
        let paid = try XCTUnwrap(store.fullProduct)
        let delayed = PurchaseStore { id in
            if id == "In.Kumo.Full" { return [paid] }
            try await Task.sleep(for: .seconds(30))
            return []
        }
        await delayed.refresh()
        let loading = Task { await delayed.loadProducts() }
        defer { loading.cancel() }
        for _ in 0..<100 {
            if delayed.fullProduct != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(delayed.loadingPrices)
        XCTAssertTrue(delayed.options.canPurchase)
        XCTAssertFalse(delayed.options.canStart)
        await delayed.purchase(trial: false, displayedPrice: "old price")
        XCTAssertTrue(session.allTransactions().isEmpty)
        print("Starting full purchase during a delayed trial lookup")
        await delayed.purchase(trial: false, displayedPrice: paid.displayPrice)
        loading.cancel()
        await loading.value
        XCTAssertEqual(delayed.status, .unlocked, delayed.message ?? "")
        let reopened = PurchaseStore()
        await reopened.refresh()
        XCTAssertEqual(reopened.status, .unlocked)
        XCTAssertNil(reopened.fullProduct)
        print("Restoring full purchase without catalogue")
        await reopened.restore()
        XCTAssertEqual(reopened.message, "Full access restored.")
    }

    @MainActor
    func testTrialPurchaseReopenUpgradeAndRefund() async throws {
        let config = try XCTUnwrap(Bundle(for: StoreKitTests.self).url(forResource: "InKumo", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: config)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let raw = try await Product.products(for: ["In.Kumo.Trial", "In.Kumo.Full"])
        let catalogue = raw.map { "\($0.id) \($0.type) \($0.price) \($0.displayPrice)" }.joined(separator: ", ")
        print("Local StoreKit products: \(catalogue)")
        let store = PurchaseStore()
        await store.refresh()
        // A missing catalogue must never start a paid transaction on retry.
        XCTAssertNil(store.fullProduct)
        await store.retry()
        XCTAssertTrue(session.allTransactions().isEmpty)
        XCTAssertEqual(store.status, .ready)
        XCTAssertEqual(store.trialProduct?.id, "In.Kumo.Trial", catalogue)
        XCTAssertEqual(store.fullProduct?.id, "In.Kumo.Full")
        guard store.options.canStart else { return XCTFail("Expected a free trial and a paid unlock in the local catalogue") }
        print("Starting 14-day trial")
        await store.purchase(trial: true, displayedPrice: try XCTUnwrap(store.fullProduct?.displayPrice))
        let originalEnd = try XCTUnwrap(store.status.trialEnd, store.message ?? "Trial did not start")
        XCTAssertEqual(originalEnd.timeIntervalSinceNow, 1_209_600, accuracy: 90)
        XCTAssertFalse(store.options.canStart)
        XCTAssertTrue(store.options.canPurchase)

        // The app's preferences are empty, as on an install on a new device.
        let suite = "InKumoFreshPreferences-" + UUID().uuidString
        let clean = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { clean.removePersistentDomain(forName: suite) }
        let reopen = PurchaseStore(defaults: clean)
        await reopen.refresh()
        XCTAssertEqual(reopen.status.trialEnd, originalEnd)
        XCTAssertNil(reopen.fullProduct)
        await reopen.loadProducts()
        print("Purchasing full access during trial")
        await reopen.purchase(trial: false, displayedPrice: try XCTUnwrap(reopen.fullProduct?.displayPrice))
        XCTAssertEqual(reopen.status, .unlocked, reopen.message ?? "")
        let restored = PurchaseStore()
        await restored.restore()
        XCTAssertEqual(restored.status, .unlocked)
        XCTAssertFalse(restored.options.canPurchase)
        let paid = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == "In.Kumo.Full" })
        try session.refundTransaction(identifier: paid.identifier)
        for _ in 0..<25 {
            await restored.refresh()
            if restored.status.trialEnd == originalEnd { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(restored.status.trialEnd, originalEnd)
    }
}
