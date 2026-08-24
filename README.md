# EntitleHub — Swift SDK

Native in-app purchases and entitlements for Apple platforms. Purchases run through **StoreKit 2**;
EntitleHub verifies the signed transaction server-side and turns it into durable entitlements you
check with one call — `isActive("pro")` — instead of juggling product ids.

- iOS 15+ · macOS 12+ · tvOS 15+ · watchOS 8+ (StoreKit 2)
- Swift concurrency throughout (`async/await`, an `actor` client)
- Publishable key only — no secret ever ships in your app
- Auto-syncs renewals, Ask-to-Buy approvals, and purchases from other devices

## Install (Swift Package Manager)

In Xcode: **File → Add Package Dependencies…** and enter the repository URL, or add to `Package.swift`:

```swift
.package(url: "https://github.com/DanCue44/entitlehub-swift", from: "0.1.0")
```

Then add `EntitleHub` to your target's dependencies.

## Quick start

```swift
import EntitleHub

// At launch, once you know your user's id:
EntitleHub.configure(apiKey: "pk_live_…", appUserId: user.id)

// Gate a feature:
if try await EntitleHub.shared.isEntitled("pro") {
    unlockPro()
}

// Buy something (opens the native sheet, verifies, returns updated entitlements):
do {
    let info = try await EntitleHub.shared.purchase("com.you.pro.monthly")
    if info.isActive("pro") { unlockPro() }
} catch EntitleHubError.purchaseCancelled {
    // user backed out
} catch EntitleHubError.purchasePending {
    // Ask-to-Buy / SCA — not a failure; the entitlement lands later
}

// Restore (new device / reinstall):
let info = try await EntitleHub.shared.restorePurchases()
```

## Building a paywall

```swift
let offerings = try await EntitleHub.shared.offerings()          // your EntitleHub catalog
let products  = try await EntitleHub.shared.products(offerings.products.map(\.storeProductId))
// show product.displayPrice from StoreKit, then call purchase(product)
```

## React to changes

```swift
let token = await EntitleHub.shared.addCustomerInfoUpdateListener { info in
    // fires after purchases, restores, and renewals
    updateUI(pro: info.isActive("pro"))
}
// later: await EntitleHub.shared.removeCustomerInfoUpdateListener(token)
```

## Errors

`EntitleHubError` — switch on the case, never the message: `.notConfigured`, `.productNotFound`,
`.purchaseCancelled`, `.purchasePending` (not a failure), `.purchaseFailed`, `.network`, `.api`, `.decoding`.

## What it reports

Only your publishable key and `swift/<version>` (so the dashboard can flag an out-of-date SDK). No
device identifiers, no PII. The StoreKit signed transaction is verified against Apple's root CA on
EntitleHub's servers — a forged receipt can't grant anything.
