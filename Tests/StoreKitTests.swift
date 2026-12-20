import StoreKit
import StoreKitTest
import XCTest
@testable import InKumo

final class StoreKitTests: XCTestCase {
    @MainActor
    func testTrialPurchaseReopenUpgradeAndRefund() async throws {
        let config = try XCTUnwrap(Bundle(for: StoreKitTests.self).url(forResource: "InKumo", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: config)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let store = PurchaseStore()
        await store.refresh()
        await store.loadProducts()
        XCTAssertEqual(store.status, .ready)
        XCTAssertEqual(store.trialProduct?.id, "In.Kumo.Trial")
        XCTAssertEqual(store.fullProduct?.id, "In.Kumo.Full")
        guard store.options.canStart else { return XCTFail("Expected a free trial and a paid unlock in the local catalogue") }
        await store.purchase(trial: true)
        let originalEnd = try XCTUnwrap(store.status.trialEnd, store.message ?? "Trial did not start")
        XCTAssertEqual(originalEnd.timeIntervalSinceNow, 1_209_600, accuracy: 90)
        XCTAssertFalse(store.options.canStart)
        XCTAssertTrue(store.options.canPurchase)

        let reopen = PurchaseStore()
        await reopen.refresh()
        XCTAssertEqual(reopen.status.trialEnd, originalEnd)
        await reopen.loadProducts()
        await reopen.purchase(trial: false)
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
