import StoreKit

struct StoreKitPromotionalOfferAdapter: PromotionalOfferProtocol {
    let offer: Product.SubscriptionOffer

    var id: String? { offer.id }
    var displayName: String { "Promo: \(offer.paymentMode) for \(offer.period.value) \(offer.period.unit)" }
    var price: Decimal { offer.price }
    var displayPrice: String { offer.displayPrice }
    var paymentMode: Product.SubscriptionOffer.PaymentMode { offer.paymentMode }
    var period: Product.SubscriptionPeriod { offer.period }
    var type: Product.SubscriptionOffer.OfferType { offer.type }
}

struct StoreKitSubscriptionInfoAdapter: SubscriptionInfoProtocol {
    let info: Product.SubscriptionInfo

    var subscriptionGroupID: String { info.subscriptionGroupID }
    var promotionalOffers: [PromotionalOfferProtocol] {
        info.promotionalOffers.map(StoreKitPromotionalOfferAdapter.init)
    }
    var subscriptionPeriod: Product.SubscriptionPeriod { info.subscriptionPeriod }
}

struct StoreKitProductAdapter: ProductProtocol {
    let product: Product

    var id: String { product.id }
    var type: Product.ProductType { product.type }
    var displayName: String { product.displayName }
    var description: String { product.description }
    var displayPrice: String { product.displayPrice }
    var price: Decimal { product.price }
    var isFamilyShareable: Bool { product.isFamilyShareable }
    var subscription: SubscriptionInfoProtocol? {
        product.subscription.map(StoreKitSubscriptionInfoAdapter.init)
    }
}
