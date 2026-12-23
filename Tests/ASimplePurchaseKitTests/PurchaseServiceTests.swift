import Combine
import XCTest
@testable import ASimplePurchaseKit

@MainActor
final class PurchaseServiceTests: XCTestCase {
    private let lifetime = EntitlementStatus.subscribed(expires: nil, isInGracePeriod: false)
    private let store = FakeStore()
    private let delegate = RecordingDelegate()

    private func makeService(listener: FakeTransactionListener = FakeTransactionListener(), enableLogging: Bool = false) -> PurchaseService {
        let service = PurchaseService(
            productIDs: ["pro"],
            productProvider: store,
            purchaser: store,
            receiptValidator: store,
            transactionListenerProvider: listener,
            appStoreSyncer: store,
            enableLogging: enableLogging
        )
        service.delegate = delegate
        return service
    }

    private func makeLaunchedService(enableLogging: Bool = false) async -> PurchaseService {
        let service = makeService(enableLogging: enableLogging)
        while service.availableProducts.isEmpty || service.purchaseState != .idle { await Task.yield() }
        store.forgetCalls()
        return service
    }

    // MARK: - Launch

    func testLaunchChecksTheEntitlementBeforeFetchingProducts() async {
        store.entitlement = .success(lifetime)
        let service = makeService()
        XCTAssertEqual(service.entitlementStatus, .unknown)

        while service.availableProducts.isEmpty { await Task.yield() }

        XCTAssertEqual(store.calls, ["checkCurrentEntitlements", "fetchProducts"])
        XCTAssertEqual(service.entitlementStatus, lifetime)
    }

    func testReleasedServiceStopsListeningForTransactions() async throws {
        let listener = FakeTransactionListener()
        var service: PurchaseService? = makeService(listener: listener)
        while service?.availableProducts.isEmpty == true { await Task.yield() }
        weak let released = service
        XCTAssertEqual(listener.task?.isCancelled, false)

        service = nil
        for _ in 0..<100 where released != nil { try await Task.sleep(for: .milliseconds(10)) }

        XCTAssertNil(released)
        XCTAssertEqual(listener.task?.isCancelled, true)
    }

    // MARK: - Products

    func testFetchProductsPassesThroughFetchingState() async {
        let service = await makeLaunchedService()
        var states: [PurchaseState] = []
        let observation = service.$purchaseState.dropFirst().sink { states.append($0) }
        store.products = .success([FakeProduct(id: "a"), FakeProduct(id: "b")])

        await service.fetchProducts()

        observation.cancel()
        XCTAssertEqual(states, [.fetchingProducts, .idle])
        XCTAssertEqual(service.availableProducts.map(\.id), ["a", "b"])
        XCTAssertNil(service.lastFailure)
    }

    func testFetchProductsRetriesAfterAFailure() async throws {
        let service = await makeLaunchedService()
        store.products = .failure(URLError(.notConnectedToInternet))

        let fetch = Task { await service.fetchProducts() }
        while store.calls.isEmpty { await Task.yield() }
        store.products = .success([FakeProduct(id: "second try")])
        await fetch.value

        XCTAssertEqual(store.calls, ["fetchProducts", "fetchProducts"])
        XCTAssertEqual(service.availableProducts.map(\.id), ["second try"])
        XCTAssertNil(service.lastFailure)
    }

    func testFetchProductsGivesUpAfterThreeTries() async {
        let service = await makeLaunchedService()
        store.products = .failure(PurchaseError.productsNotFound)

        await service.fetchProducts()

        XCTAssertEqual(store.calls, ["fetchProducts", "fetchProducts", "fetchProducts"])
        XCTAssertTrue(service.availableProducts.isEmpty)
        XCTAssertEqual(service.lastFailure?.error, .productsNotFound)
        XCTAssertEqual(service.lastFailure?.operation, "fetchProducts")
        XCTAssertEqual(service.purchaseState, .idle)
    }

    func testNoProductsIsAFailure() async {
        let service = await makeLaunchedService()
        store.products = .success([])

        await service.fetchProducts()

        XCTAssertEqual(service.lastFailure?.error, .productsNotFound)
    }

    func testOnlySubscriptionsHaveOffers() {
        let service = makeService()
        let subscription = FakeSubscription(promotionalOffers: [FakeOffer(id: "a"), FakeOffer(id: "b")])

        let withOffers = FakeProduct(id: "monthly", type: .autoRenewable, subscription: subscription)
        XCTAssertEqual(service.eligiblePromotionalOffers(for: withOffers).map(\.id), ["a", "b"])

        let withoutOffers = FakeProduct(id: "monthly", type: .autoRenewable, subscription: FakeSubscription())
        XCTAssertTrue(service.eligiblePromotionalOffers(for: withoutOffers).isEmpty)
        XCTAssertTrue(service.eligiblePromotionalOffers(for: FakeProduct(id: "lifetime")).isEmpty)
    }

    // MARK: - Purchases

    func testPurchaseOfAnUnknownProductFails() async {
        let service = await makeLaunchedService()

        await assertPurchase(of: "other", from: service, throws: .productNotAvailableForPurchase(productID: "other"))

        XCTAssertEqual(service.lastFailure?.productID, "other")
        XCTAssertEqual(service.lastFailure?.operation, "purchase")
        XCTAssertEqual(store.calls, [])
    }

    func testPurchaseOfAProductThatIsNotFromStoreKitFails() async {
        let service = await makeLaunchedService()

        await assertPurchase(of: "pro", from: service, throws: .productNotAvailableForPurchase(productID: "pro"))

        XCTAssertEqual(service.purchaseState, .idle)
        XCTAssertEqual(store.calls, [])
    }

    func testSecondPurchaseIsRefusedWhileOneIsInProgress() async {
        let service = await makeLaunchedService()
        service.setPurchaseState(.purchasing(productID: "pro"), operation: "test")

        await assertPurchase(of: "other", from: service, throws: .purchasePending)

        XCTAssertEqual(service.lastFailure?.productID, "other")
        XCTAssertEqual(service.purchaseState, .purchasing(productID: "pro"))
    }

    func testProcessingFollowsThePurchaseState() async {
        let service = await makeLaunchedService()
        XCTAssertFalse(service.isProcessing)
        XCTAssertFalse(service.hasPendingPurchases)

        service.setPurchaseState(.purchasing(productID: "pro"), operation: "test")
        XCTAssertTrue(service.isProcessing)
        XCTAssertTrue(service.hasPendingPurchases)

        service.cancelPendingPurchases()
        XCTAssertFalse(service.isProcessing)
        XCTAssertFalse(service.hasPendingPurchases)
    }

    // MARK: - Restore

    func testRestoreSyncsAndThenChecksTheEntitlement() async {
        let service = await makeLaunchedService()
        store.entitlement = .success(lifetime)

        await service.restorePurchases()

        XCTAssertEqual(store.calls, ["sync", "checkCurrentEntitlements"])
        XCTAssertEqual(service.entitlementStatus, lifetime)
        XCTAssertNil(service.lastFailure)
        XCTAssertEqual(service.purchaseState, .idle)
    }

    func testRestoreChecksTheEntitlementEvenWhenSyncFails() async {
        let service = await makeLaunchedService()
        store.syncError = URLError(.notConnectedToInternet)
        store.entitlement = .success(lifetime)

        await service.restorePurchases()

        XCTAssertEqual(service.entitlementStatus, lifetime)
        XCTAssertEqual(service.lastFailure?.error, .underlyingError(URLError(.notConnectedToInternet)))
        XCTAssertEqual(service.lastFailure?.operation, "restorePurchases_sync")
    }

    // MARK: - Entitlement

    func testUpdateEntitlementStatus() async {
        let service = await makeLaunchedService()
        store.entitlement = .success(lifetime)

        await service.updateEntitlementStatus()

        XCTAssertEqual(service.entitlementStatus, lifetime)
        XCTAssertNil(service.lastFailure)
        XCTAssertEqual(service.purchaseState, .idle)
    }

    func testFailedEntitlementCheckKeepsTheLastStatus() async {
        let service = await makeLaunchedService()
        store.entitlement = .failure(PurchaseError.missingEntitlement)

        await service.updateEntitlementStatus()

        XCTAssertEqual(service.entitlementStatus, .notSubscribed)
        XCTAssertEqual(service.lastFailure?.error, .missingEntitlement)
        XCTAssertEqual(service.purchaseState, .idle)
    }

    func testEntitlementCheckDoesNotReviveAPurchaseThatEndedMeanwhile() async {
        let service = await makeLaunchedService()
        service.setPurchaseState(.purchasing(productID: "pro"), operation: "test")
        store.duringEntitlementCheck = { service.setPurchaseState(.idle, operation: "test") }

        await service.updateEntitlementStatus()

        XCTAssertEqual(service.purchaseState, .idle)
        store.duringEntitlementCheck = {}
    }

    // MARK: - Transactions

    func testTransactionsThatCannotBeRead() async {
        let service = await makeLaunchedService()
        store.transactions = .failure(PurchaseError.unknown)

        let transactions = await service.getAllTransactions()
        XCTAssertTrue(transactions.isEmpty)
        XCTAssertEqual(service.lastFailure?.operation, "getAllTransactions")

        let details = await service.getSubscriptionDetails(for: "pro")
        XCTAssertNil(details)
        XCTAssertEqual(service.lastFailure?.error, .unknown)
        XCTAssertEqual(service.lastFailure?.operation, "getSubscriptionDetails")
    }

    func testSubscriptionNeverBoughtHasNoDetailsAndNoFailure() async {
        let service = await makeLaunchedService()

        let details = await service.getSubscriptionDetails(for: "pro")

        XCTAssertNil(details)
        XCTAssertNil(service.lastFailure)
    }

    // MARK: - Delegate

    func testDelegateHearsOfFailures() async {
        let service = await makeLaunchedService()

        await assertPurchase(of: "other", from: service, throws: .productNotAvailableForPurchase(productID: "other"))

        let event = delegate.events.last { $0.level == .error }
        XCTAssertEqual(event?.context?["operation"], "purchase")
        XCTAssertEqual(event?.context?["productID"], "other")
        XCTAssertEqual(event?.context?["errorDescription"], service.lastFailure?.error.localizedDescription)
    }

    func testDebugEventsNeedLoggingEnabled() async {
        _ = await makeLaunchedService(enableLogging: false)
        XCTAssertFalse(delegate.events.contains { $0.level == .debug })

        _ = await makeLaunchedService(enableLogging: true)
        XCTAssertTrue(delegate.events.contains { $0.level == .debug })
    }

    private func assertPurchase(of productID: String, from service: PurchaseService, throws expected: PurchaseError, line: UInt = #line) async {
        do {
            _ = try await service.purchase(productID: productID)
            XCTFail("The purchase went through", line: line)
        } catch {
            XCTAssertEqual(error as? PurchaseError, expected, line: line)
        }
        XCTAssertEqual(service.lastFailure?.error, expected, line: line)
    }
}
