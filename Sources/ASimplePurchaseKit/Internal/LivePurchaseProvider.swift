import StoreKit

@MainActor
final class LivePurchaseProvider: ProductProvider, Purchaser, ReceiptValidator {

    func fetchProducts(for ids: [String]) async throws -> [any ProductProtocol] {
        let products = try await Product.products(for: ids)
        guard !products.isEmpty else { throw PurchaseError.productsNotFound }
        return products.map(StoreKitProductAdapter.init)
    }

    func purchase(_ product: Product, offerIdentifier: String?) async throws -> Transaction {
        switch try await product.purchase() {
        case .success(.verified(let transaction)):
            return transaction
        case .success(.unverified(_, let error)):
            throw PurchaseError.verificationFailed(error)
        case .pending:
            throw PurchaseError.purchasePending
        case .userCancelled:
            throw PurchaseError.purchaseCancelled
        @unknown default:
            throw PurchaseError.unknown
        }
    }

    func getAllTransactions() async throws -> [Transaction] {
        await verifiedTransactions(in: Transaction.all)
    }

    func checkCurrentEntitlements() async throws -> EntitlementStatus {
        let entitlements = await verifiedTransactions(in: Transaction.currentEntitlements)
        guard let newest = entitlements.max(by: { $0.purchaseDate < $1.purchaseDate }) else {
            return .notSubscribed
        }
        return try await validate(transaction: newest)
    }

    func validate(transaction: Transaction) async throws -> EntitlementStatus {
        if transaction.revocationDate != nil || transaction.isUpgraded {
            return .notSubscribed
        }

        switch transaction.productType {
        case .autoRenewable:
            guard let expirationDate = transaction.expirationDate else { return .unknown }
            let state = await transaction.subscriptionStatus?.state
            return .subscribed(expires: expirationDate, isInGracePeriod: state == .inGracePeriod)
        case .nonConsumable, .nonRenewable:
            return .subscribed(expires: nil, isInGracePeriod: false)
        default:
            return .notSubscribed
        }
    }

    private func verifiedTransactions(in results: Transaction.Transactions) async -> [Transaction] {
        var transactions: [Transaction] = []
        for await case .verified(let transaction) in results {
            transactions.append(transaction)
        }
        return transactions
    }
}
