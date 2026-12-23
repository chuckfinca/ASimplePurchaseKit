import Foundation
import StoreKit

// MARK: - Products

public protocol PromotionalOfferProtocol: Sendable {
    var id: String? { get }
    var displayName: String { get }
    var price: Decimal { get }
    var displayPrice: String { get }
    var paymentMode: Product.SubscriptionOffer.PaymentMode { get }
    var period: Product.SubscriptionPeriod { get }
    var type: Product.SubscriptionOffer.OfferType { get }
}

public protocol SubscriptionInfoProtocol: Sendable {
    var subscriptionGroupID: String { get }
    var promotionalOffers: [PromotionalOfferProtocol] { get }
    var subscriptionPeriod: Product.SubscriptionPeriod { get }
}

/// What a paywall needs of a StoreKit `Product`, which can't be created in a test or a preview.
public protocol ProductProtocol: Identifiable, Sendable where ID == String {
    var id: String { get }
    var type: Product.ProductType { get }
    var displayName: String { get }
    var description: String { get }
    var displayPrice: String { get }
    var price: Decimal { get }
    var isFamilyShareable: Bool { get }

    /// `nil` unless the product is a subscription.
    var subscription: SubscriptionInfoProtocol? { get }
}

// MARK: - Events

public enum LogLevel: Sendable {
    case debug
    case info
    case warning
    case error
}

/// Receives the service's events, for an app's own log or analytics.
public protocol PurchaseServiceDelegate: AnyObject, Sendable {
    /// `context` may have `productID`, `operation`, `errorCode` and `errorDescription`.
    func purchaseService(didLog event: String, level: LogLevel, context: [String: String]?)
}

// MARK: - StoreKit, behind protocols so the service can be tested

@MainActor
public protocol ProductProvider {
    func fetchProducts(for ids: [String]) async throws -> [any ProductProtocol]
}

@MainActor
public protocol Purchaser {
    func purchase(_ product: Product, offerIdentifier: String?) async throws -> Transaction
    func getAllTransactions() async throws -> [Transaction]
}

@MainActor
public protocol ReceiptValidator {
    /// What this one transaction entitles the person to.
    func validate(transaction: Transaction) async throws -> EntitlementStatus

    /// What everything the person has bought entitles them to now.
    func checkCurrentEntitlements() async throws -> EntitlementStatus
}

@MainActor
public protocol TransactionListenerProvider {
    /// Calls the handler with every transaction made outside `Purchaser.purchase`, until the task is cancelled.
    func listenForTransactions(updateHandler: @escaping @Sendable (VerificationResult<Transaction>) async -> Void) -> Task<Void, Error>
}

@MainActor
public protocol AppStoreSyncer {
    func sync() async throws
}
