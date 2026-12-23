import Foundation
import StoreKit

public enum PurchaseError: Error, LocalizedError, Equatable {
    case unknown
    case productsNotFound

    /// Another purchase is in progress, or this one waits for approval (Ask to Buy, a bank's check). One approved
    /// later updates `entitlementStatus` by itself.
    case purchasePending

    case purchaseCancelled
    case purchaseFailed(SKError.Code)

    /// StoreKit could not verify that the App Store signed the transaction.
    case verificationFailed(VerificationResult<Transaction>.VerificationError)

    case userNotEntitled
    case missingEntitlement

    /// The product is not among `availableProducts`.
    case productNotAvailableForPurchase(productID: String)

    case underlyingError(Error)

    public var errorDescription: String? {
        switch self {
        case .unknown:
            return "An unknown error occurred."
        case .productsNotFound:
            return "The requested products could not be found."
        case .purchasePending:
            return "A purchase operation is already in progress or requires user action. Please wait."
        case .purchaseCancelled:
            return "You cancelled the purchase."
        case .purchaseFailed(let code):
            return "The purchase failed with StoreKit error: \(code.rawValue)."
        case .verificationFailed:
            return "The purchase could not be verified."
        case .userNotEntitled:
            return "You do not have an active entitlement."
        case .missingEntitlement:
            return "Could not determine entitlement status."
        case .productNotAvailableForPurchase(let productID):
            return "Product with ID '\(productID)' is not available for purchase at this time."
        case .underlyingError(let error):
            return "An underlying error occurred: \(error.localizedDescription)"
        }
    }

    public static func == (lhs: PurchaseError, rhs: PurchaseError) -> Bool {
        switch (lhs, rhs) {
        case (.unknown, .unknown),
             (.productsNotFound, .productsNotFound),
             (.purchasePending, .purchasePending),
             (.purchaseCancelled, .purchaseCancelled),
             (.userNotEntitled, .userNotEntitled),
             (.missingEntitlement, .missingEntitlement):
            return true
        case (.purchaseFailed(let left), .purchaseFailed(let right)):
            return left == right
        case (.verificationFailed(let left), .verificationFailed(let right)):
            return String(describing: left) == String(describing: right)
        case (.productNotAvailableForPurchase(let left), .productNotAvailableForPurchase(let right)):
            return left == right
        case (.underlyingError(let left), .underlyingError(let right)):
            let (left, right) = (left as NSError, right as NSError)
            return left.domain == right.domain && left.code == right.code
        default:
            return false
        }
    }
}

extension PurchaseError {
    init(wrapping error: Error) {
        self = (error as? PurchaseError) ?? .underlyingError(error)
    }

    init(thrownByPurchase error: Error) {
        switch error {
        case StoreKitError.userCancelled, SKError.paymentCancelled:
            self = .purchaseCancelled
        case let error as SKError:
            self = .purchaseFailed(error.code)
        default:
            self.init(wrapping: error)
        }
    }
}

/// An error, with what the service was doing at the time.
public struct PurchaseFailure: Equatable, Sendable {
    public let error: PurchaseError
    public let productID: String?
    public let timestamp: Date

    /// For example "fetchProducts" or "purchase".
    public let operation: String

    public init(error: PurchaseError, productID: String? = nil, operation: String, timestamp: Date = Date()) {
        self.error = error
        self.productID = productID
        self.operation = operation
        self.timestamp = timestamp
    }
}
