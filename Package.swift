// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ASimplePurchaseKit",
    defaultLocalization: "en",
    platforms: [
        .iOS("16.4"),
        .macOS("13.3"),
    ],
    products: [
        .library(
            name: "ASimplePurchaseKit",
            targets: ["ASimplePurchaseKit"]),
    ],
    targets: [
        .target(
            name: "ASimplePurchaseKit"),
        // Tests that need StoreKit itself are in Example/StoreKitTests: SKTestSession only works inside an app.
        .testTarget(
            name: "ASimplePurchaseKitTests",
            dependencies: ["ASimplePurchaseKit"]),
    ]
)
