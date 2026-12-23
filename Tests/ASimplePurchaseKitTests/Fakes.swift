import StoreKit
@testable import ASimplePurchaseKit

struct FakeOffer: PromotionalOfferProtocol {
    var id: String?
    var displayName = "Free week"
    var price: Decimal = 0
    var displayPrice = "$0.00"
    var paymentMode = Product.SubscriptionOffer.PaymentMode.freeTrial
    var period = Product.SubscriptionPeriod.weekly
    var type = Product.SubscriptionOffer.OfferType.promotional
}

struct FakeSubscription: SubscriptionInfoProtocol {
    var subscriptionGroupID = "group"
    var promotionalOffers: [PromotionalOfferProtocol] = []
    var subscriptionPeriod = Product.SubscriptionPeriod.monthly
}

struct FakeProduct: ProductProtocol {
    var id: String
    var type = Product.ProductType.nonConsumable
    var displayName = "Pro"
    var description = "Everything"
    var displayPrice = "$0.99"
    var price: Decimal = 0.99
    var isFamilyShareable = false
    var subscription: SubscriptionInfoProtocol?
}

/// A `Transaction` can't be created outside StoreKit, so purchases that succeed are tested in Example/StoreKitTests.
@MainActor
final class FakeStore: ProductProvider, Purchaser, ReceiptValidator, AppStoreSyncer {
    var products: Result<[any ProductProtocol], Error> = .success([FakeProduct(id: "pro")])
    var entitlement: Result<EntitlementStatus, Error> = .success(.notSubscribed)
    var transactions: Result<[Transaction], Error> = .success([])
    var syncError: Error?
    var duringEntitlementCheck: () -> Void = {}

    private(set) var calls: [String] = []

    func forgetCalls() { calls = [] }

    func fetchProducts(for ids: [String]) async throws -> [any ProductProtocol] {
        calls.append("fetchProducts")
        return try products.get()
    }

    func purchase(_ product: Product, offerIdentifier: String?) async throws -> Transaction {
        calls.append("purchase")
        throw PurchaseError.unknown
    }

    func getAllTransactions() async throws -> [Transaction] {
        try transactions.get()
    }

    func validate(transaction: Transaction) async throws -> EntitlementStatus {
        try entitlement.get()
    }

    func checkCurrentEntitlements() async throws -> EntitlementStatus {
        calls.append("checkCurrentEntitlements")
        duringEntitlementCheck()
        return try entitlement.get()
    }

    func sync() async throws {
        calls.append("sync")
        if let syncError { throw syncError }
    }
}

@MainActor
final class FakeTransactionListener: TransactionListenerProvider {
    private(set) var task: Task<Void, Error>?

    func listenForTransactions(updateHandler: @escaping @Sendable (VerificationResult<Transaction>) async -> Void) -> Task<Void, Error> {
        let task = Task<Void, Error> { try await Task.sleep(for: .seconds(60)) }
        self.task = task
        return task
    }
}

final class RecordingDelegate: PurchaseServiceDelegate, @unchecked Sendable {
    struct Event {
        let level: LogLevel
        let context: [String: String]?
    }

    private(set) var events: [Event] = []

    func purchaseService(didLog event: String, level: LogLevel, context: [String: String]?) {
        events.append(Event(level: level, context: context))
    }
}
