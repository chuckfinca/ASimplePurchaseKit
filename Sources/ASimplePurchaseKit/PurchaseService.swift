import Combine
import OSLog
import StoreKit

public enum PurchaseState: Equatable, Sendable {
    case idle
    case fetchingProducts
    case purchasing(productID: String)
    case restoring
    case checkingEntitlement
}

/// Loads products, sells them, and says whether the person has paid.
///
/// Create one when the app launches and keep it: it listens for renewals, refunds and purchases made elsewhere for as
/// long as it lives.
@MainActor
public class PurchaseService: ObservableObject {

    @Published public internal(set) var availableProducts: [any ProductProtocol] = []

    /// Follows renewals, refunds and purchases made elsewhere. A subscription that runs out while the app is open isn't
    /// noticed until the next check, so call `updateEntitlementStatus()` when the app comes to the front.
    @Published public internal(set) var entitlementStatus: EntitlementStatus = .unknown

    @Published public internal(set) var purchaseState: PurchaseState = .idle

    /// True whenever `purchaseState` isn't `.idle`.
    @Published public var isProcessing: Bool = false

    /// Cleared when the next operation starts.
    @Published public private(set) var lastFailure: PurchaseFailure?

    public var hasPendingPurchases: Bool {
        if case .purchasing = purchaseState {
            return true
        }
        return false
    }

    public weak var delegate: PurchaseServiceDelegate?

    private let productIDs: [String]
    private let productProvider: ProductProvider
    private let purchaser: Purchaser
    private let receiptValidator: ReceiptValidator
    private let appStoreSyncer: AppStoreSyncer
    private let enableLogging: Bool
    private let systemLog = Logger(subsystem: "ASimplePurchaseKit", category: "PurchaseService")
    private var transactionListener: Task<Void, Error>?

    public convenience init(config: PurchaseConfig) {
        let provider = LivePurchaseProvider()
        self.init(
            productIDs: config.productIDs,
            productProvider: provider,
            purchaser: provider,
            receiptValidator: provider,
            transactionListenerProvider: LiveTransactionListenerProvider(),
            appStoreSyncer: LiveAppStoreSyncer(),
            enableLogging: config.enableLogging
        )
    }

    init(
        productIDs: [String],
        productProvider: ProductProvider,
        purchaser: Purchaser,
        receiptValidator: ReceiptValidator,
        transactionListenerProvider: TransactionListenerProvider,
        appStoreSyncer: AppStoreSyncer,
        enableLogging: Bool = true
    ) {
        self.productIDs = productIDs
        self.productProvider = productProvider
        self.purchaser = purchaser
        self.receiptValidator = receiptValidator
        self.appStoreSyncer = appStoreSyncer
        self.enableLogging = enableLogging

        transactionListener = transactionListenerProvider.listenForTransactions { [weak self] result in
            await self?.handle(result)
        }

        Task { [weak self] in
            // First, because fetching products retries for several seconds when offline.
            await self?.refreshEntitlement(operation: "init_updateEntitlement")
            await self?.fetchProducts()
        }
    }

    deinit {
        transactionListener?.cancel()
    }

    // MARK: - Products

    /// Loads `availableProducts`, trying three times. The service does this itself when created.
    public func fetchProducts() async {
        let operation = "fetchProducts"
        guard purchaseState != .fetchingProducts else {
            log(.warning, "Already fetching products.", operation: operation)
            return
        }
        setPurchaseState(.fetchingProducts, operation: operation)
        defer { setPurchaseState(.idle, operation: operation) }
        lastFailure = nil

        do {
            availableProducts = try await fetchProductsWithRetry(operation: operation)
            log(.info, "Fetched \(availableProducts.count) products.", operation: operation)
            if availableProducts.isEmpty && !productIDs.isEmpty {
                setFailure(.productsNotFound, operation: operation)
            }
        } catch {
            availableProducts = []
            setFailure(PurchaseError(wrapping: error), operation: operation)
        }
    }

    private func fetchProductsWithRetry(operation: String) async throws -> [any ProductProtocol] {
        for secondsUntilRetry in [2, 4] {
            do {
                return try await productProvider.fetchProducts(for: productIDs)
            } catch {
                log(.warning, "Fetching products failed; trying again in \(secondsUntilRetry) seconds.", error: error, operation: operation)
                try? await Task.sleep(for: .seconds(secondsUntilRetry))
            }
        }
        return try await productProvider.fetchProducts(for: productIDs)
    }

    /// Every promotional offer the subscription has. StoreKit leaves it to the app to decide who is eligible.
    public func eligiblePromotionalOffers(for product: any ProductProtocol) -> [PromotionalOfferProtocol] {
        guard product.type == .autoRenewable else { return [] }
        return product.subscription?.promotionalOffers ?? []
    }

    // MARK: - Purchases

    /// Buys one of the `availableProducts`.
    ///
    /// Call `finish()` on the transaction once the person has what they paid for; until then StoreKit delivers it again
    /// at each launch.
    ///
    /// - Parameter offerID: Not applied yet: the purchase is at the standard price. StoreKit needs a promotional offer
    ///   signed by your server, and this method has no way to take the signature. Introductory offers need no ID;
    ///   StoreKit applies them itself.
    /// - Throws: `PurchaseError`.
    public func purchase(productID: String, offerID: String? = nil) async throws -> Transaction {
        let operation = "purchase"

        if hasPendingPurchases {
            setFailure(.purchasePending, productID: productID, operation: operation)
            throw PurchaseError.purchasePending
        }
        guard let product = availableProducts.first(where: { $0.id == productID }) as? StoreKitProductAdapter else {
            let error = PurchaseError.productNotAvailableForPurchase(productID: productID)
            setFailure(error, productID: productID, operation: operation)
            throw error
        }

        setPurchaseState(.purchasing(productID: productID), operation: operation, productID: productID)
        defer { setPurchaseState(.idle, operation: operation, productID: productID) }
        lastFailure = nil
        if let offerID {
            log(.warning, "Offer '\(offerID)' can't be applied without a signature; buying at the standard price.", productID: productID, operation: operation)
        }

        do {
            let transaction = try await purchaser.purchase(product.product, offerIdentifier: offerID)
            entitlementStatus = try await entitlement(afterBuying: transaction)
            log(.info, "Purchase successful.", productID: productID, operation: operation)
            return transaction
        } catch {
            let error = PurchaseError(thrownByPurchase: error)
            setFailure(error, productID: productID, operation: operation)
            throw error
        }
    }

    /// Buys a product and finishes its transaction. Not for consumables: grant what was bought before finishing those.
    public func purchaseAndFinish(productID: String, offerID: String? = nil) async throws {
        let transaction = try await purchase(productID: productID, offerID: offerID)
        await transaction.finish()
    }

    /// Sets `purchaseState` back to `.idle`. StoreKit can't cancel a purchase already under way.
    public func cancelPendingPurchases() {
        setPurchaseState(.idle, operation: "cancelPendingPurchases")
    }

    /// False when purchases are restricted, for example by Screen Time.
    public func canMakePayments() -> Bool {
        AppStore.canMakePayments
    }

    /// Syncs with the App Store, which may ask the person to sign in, so call it only from a button.
    public func restorePurchases() async {
        let operation = "restorePurchases"
        guard purchaseState != .restoring else {
            log(.warning, "Already restoring purchases.", operation: operation)
            return
        }
        setPurchaseState(.restoring, operation: operation)
        defer { setPurchaseState(.idle, operation: operation) }
        lastFailure = nil

        do {
            try await appStoreSyncer.sync()
        } catch {
            setFailure(.underlyingError(error), operation: "\(operation)_sync")
        }
        await refreshEntitlement(operation: "\(operation)_updateEntitlement")
    }

    // MARK: - Entitlement

    public func updateEntitlementStatus() async {
        let operation = "updateEntitlementStatus_explicit"
        guard purchaseState != .checkingEntitlement else { return }
        lastFailure = nil

        if purchaseState == .idle {
            setPurchaseState(.checkingEntitlement, operation: operation)
        }
        await refreshEntitlement(operation: operation)
        if purchaseState == .checkingEntitlement {
            setPurchaseState(.idle, operation: operation)
        }
    }

    private func refreshEntitlement(operation: String) async {
        do {
            entitlementStatus = try await receiptValidator.checkCurrentEntitlements()
            log(.info, "Entitlement status is \(entitlementStatus).", operation: operation)
        } catch {
            setFailure(PurchaseError(wrapping: error), operation: operation)
        }
    }

    /// A consumable entitles the person to nothing lasting, but mustn't end a subscription they already have.
    private func entitlement(afterBuying transaction: Transaction) async throws -> EntitlementStatus {
        let bought = try await receiptValidator.validate(transaction: transaction)
        return bought.isActive ? bought : try await receiptValidator.checkCurrentEntitlements()
    }

    // MARK: - Transactions

    /// Empty if the transactions couldn't be read; see `lastFailure`. Unverified ones are left out.
    public func getAllTransactions() async -> [Transaction] {
        await allTransactions(operation: "getAllTransactions")
    }

    /// The renewal state of a subscription the person has or had; `nil` if they never bought it.
    public func getSubscriptionDetails(for productID: String) async -> Product.SubscriptionInfo.Status? {
        await allTransactions(operation: "getSubscriptionDetails", productID: productID)
            .filter { $0.productID == productID && $0.productType == .autoRenewable && !$0.isUpgraded }
            .max { $0.purchaseDate < $1.purchaseDate }?
            .subscriptionStatus
    }

    private func allTransactions(operation: String, productID: String? = nil) async -> [Transaction] {
        lastFailure = nil
        do {
            return try await purchaser.getAllTransactions()
        } catch {
            setFailure(PurchaseError(wrapping: error), productID: productID, operation: operation)
            return []
        }
    }

    private func handle(_ result: VerificationResult<Transaction>) async {
        let operation = "handleTransactionUpdate"
        switch result {
        case .unverified(_, let error):
            setFailure(.verificationFailed(error), operation: operation)
        case .verified(let transaction):
            log(.info, "Transaction update.", productID: transaction.productID, operation: operation)
            await refreshEntitlement(operation: operation)
            // Only the app can grant a consumable. Finished here, it would be paid for and never delivered.
            if transaction.productType != .consumable {
                await transaction.finish()
            }
        }
    }

    // MARK: - State and events

    func setPurchaseState(_ newState: PurchaseState, operation: String, productID: String? = nil) {
        guard purchaseState != newState else { return }
        log(.debug, "PurchaseState changed: \(purchaseState) -> \(newState)", productID: productID, operation: operation)
        purchaseState = newState
        isProcessing = newState != .idle
    }

    private func setFailure(_ error: PurchaseError, productID: String? = nil, operation: String) {
        lastFailure = PurchaseFailure(error: error, productID: productID, operation: operation)
        log(.error, "Operation '\(operation)' failed.", productID: productID, error: error, operation: operation)
    }

    private func log(_ level: LogLevel, _ message: String, productID: String? = nil, error: Error? = nil, operation: String) {
        if enableLogging {
            let details = [message, error?.localizedDescription].compactMap { $0 }.joined(separator: " ")
            switch level {
            case .debug, .info: break
            case .warning: systemLog.warning("\(details, privacy: .public)")
            case .error: systemLog.error("\(details, privacy: .public)")
            }
        } else if level == .debug {
            return
        }

        var context = ["operation": operation]
        context["productID"] = productID
        if let error {
            context["errorCode"] = String(describing: error)
            context["errorDescription"] = error.localizedDescription
        }
        delegate?.purchaseService(didLog: message, level: level, context: context)
    }
}
