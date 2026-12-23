import ASimplePurchaseKit
import StoreKit
import StoreKitTest
import XCTest

@MainActor
final class StoreKitTests: XCTestCase {
    private let monthly = "com.example.pro.monthly"
    private let yearly = "com.example.pro.yearly"
    private let lifetime = "com.example.pro.lifetime"
    private let coins = "com.example.coins.100"

    private var session: SKTestSession!
    private var service: PurchaseService!

    override func setUp() async throws {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        try XCTSkipIf(
            system.majorVersion == 26 && [4, 5].contains(system.minorVersion),
            "On iOS 26.4 and 26.5, SKTestSession fails to save its configuration (SKInternalErrorDomain 3), so no products load."
        )

        session = try SKTestSession(configurationFileNamed: "Store")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        try await waitUntil("the last test's purchases are gone") {
            for await _ in Transaction.currentEntitlements { return false }
            return true
        }

        service = PurchaseService(config: PurchaseConfig(productIDs: [monthly, yearly, lifetime, coins]))
        try await waitUntil("the products load") {
            self.service.availableProducts.count == 4 && self.service.entitlementStatus == .notSubscribed
        }
    }

    override func tearDown() async throws {
        service = nil
        session?.clearTransactions()
        session = nil
    }

    func testSubscriptionPurchaseGivesProAndDetails() async throws {
        try await service.purchaseAndFinish(productID: monthly)

        guard case .subscribed(let expires?, isInGracePeriod: false) = service.entitlementStatus else {
            return XCTFail("\(service.entitlementStatus)")
        }
        XCTAssertGreaterThan(expires, Date())
        let details = await service.getSubscriptionDetails(for: monthly)
        XCTAssertEqual(details?.state, .subscribed)
        XCTAssertNil(service.lastFailure)
    }

    func testLifetimePurchaseIsFoundByANewServiceAndByRestore() async throws {
        try await service.purchaseAndFinish(productID: lifetime)
        XCTAssertEqual(service.entitlementStatus, .subscribed(expires: nil, isInGracePeriod: false))

        let nextLaunch = PurchaseService(config: PurchaseConfig(productIDs: [lifetime]))
        try await waitUntil("the purchase is found") { nextLaunch.entitlementStatus.isActive }

        await service.restorePurchases()
        XCTAssertTrue(service.entitlementStatus.isActive)
        XCTAssertNil(service.lastFailure)
    }

    func testRefundEndsPro() async throws {
        let transaction = try await service.purchase(productID: lifetime)
        await transaction.finish()

        try await refund(transaction)

        try await waitUntil("the refund ends Pro") { self.service.entitlementStatus == .notSubscribed }
    }

    func testRefundOfOnePurchaseKeepsAnother() async throws {
        try await service.purchaseAndFinish(productID: lifetime)
        let transaction = try await service.purchase(productID: monthly)
        await transaction.finish()

        try await refund(transaction)

        try await waitUntil("only the lifetime purchase is left") {
            self.service.entitlementStatus == .subscribed(expires: nil, isInGracePeriod: false)
        }
    }

    func testExpiredSubscriptionEndsPro() async throws {
        try await service.purchaseAndFinish(productID: monthly)

        try session.expireSubscription(productIdentifier: monthly)

        try await waitUntil("the expiry ends Pro") {
            await self.service.updateEntitlementStatus()
            return self.service.entitlementStatus == .notSubscribed
        }
    }

    func testBuyingAConsumableKeepsPro() async throws {
        try await service.purchaseAndFinish(productID: monthly)

        try await service.purchaseAndFinish(productID: coins)

        XCTAssertTrue(service.entitlementStatus.isActive)
    }

    func testConsumableAloneDoesNotGivePro() async throws {
        let transaction = try await service.purchase(productID: coins)

        XCTAssertEqual(service.entitlementStatus, .notSubscribed)
        var unfinished = await unfinishedProductIDs()
        XCTAssertEqual(unfinished, [coins])
        await transaction.finish()
        unfinished = await unfinishedProductIDs()
        XCTAssertEqual(unfinished, [])
    }

    func testConsumableApprovedLaterIsLeftForTheAppToFinish() async throws {
        try await approveLater(coins)

        try await Task.sleep(for: .seconds(2))

        let unfinished = await unfinishedProductIDs()
        XCTAssertEqual(unfinished, [coins])
    }

    func testSubscriptionApprovedLaterGivesProAndIsFinished() async throws {
        try await approveLater(monthly)

        try await waitUntil("the approval gives Pro") { self.service.entitlementStatus.isActive }
        try await waitUntil("the transaction is finished") { await self.unfinishedProductIDs().isEmpty }
    }

    func testRefusedPurchase() async throws {
        try await session.setSimulatedError(.purchase(.purchaseNotAllowed), forAPI: .purchase)

        do {
            _ = try await service.purchase(productID: monthly)
            XCTFail("The purchase went through")
        } catch {
            XCTAssertEqual(service.lastFailure?.error, error as? PurchaseError)
        }
        XCTAssertEqual(service.entitlementStatus, .notSubscribed)
        XCTAssertEqual(service.purchaseState, .idle)
    }

    func testUnverifiedPurchaseGivesNothing() async throws {
        try await session.setSimulatedError(.verification(.invalidSignature), forAPI: .verification)

        await assertPurchase(of: monthly, throws: .verificationFailed(.invalidSignature))
        XCTAssertFalse(service.entitlementStatus.isActive)
    }

    func testPromotionalOffersAreListed() throws {
        let product = try XCTUnwrap(service.availableProducts.first { $0.id == monthly })

        let offer = try XCTUnwrap(service.eligiblePromotionalOffers(for: product).first)

        XCTAssertEqual(offer.id, "come.back")
        XCTAssertEqual(offer.price, 1.99)
        XCTAssertEqual(offer.paymentMode, .payAsYouGo)
    }

    func testStoreKitAppliesAnIntroductoryOfferItself() async throws {
        let transaction = try await service.purchase(productID: yearly)

        XCTAssertEqual(transaction.offerType, .introductory)
        await transaction.finish()
    }

    /// SKTestSession often doesn't announce a refund made within milliseconds of the purchase.
    private func refund(_ transaction: Transaction) async throws {
        try await Task.sleep(for: .seconds(1))
        try session.refundTransaction(identifier: UInt(transaction.id))
    }

    private func approveLater(_ productID: String) async throws {
        session.askToBuyEnabled = true
        await assertPurchase(of: productID, throws: .purchasePending)
        let request = try XCTUnwrap(session.allTransactions().first)
        try session.approveAskToBuyTransaction(identifier: request.identifier)
    }

    private func assertPurchase(of productID: String, throws expected: PurchaseError, line: UInt = #line) async {
        do {
            _ = try await service.purchase(productID: productID)
            XCTFail("The purchase went through", line: line)
        } catch {
            XCTAssertEqual(error as? PurchaseError, expected, line: line)
        }
    }

    private func unfinishedProductIDs() async -> [String] {
        var ids: [String] = []
        for await result in Transaction.unfinished {
            ids.append(result.unsafePayloadValue.productID)
        }
        return ids
    }

    private func waitUntil(_ event: String, line: UInt = #line, _ isTrue: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while await !isTrue() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting until \(event)", line: line)
                throw XCTestError(.timeoutWhileWaiting)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
