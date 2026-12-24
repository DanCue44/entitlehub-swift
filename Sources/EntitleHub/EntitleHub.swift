import Foundation
import StoreKit

/// The native EntitleHub SDK for Apple platforms.
///
/// Configure once at launch with your **publishable** key, then buy products and ask what the user
/// is entitled to. Purchases go through StoreKit 2; EntitleHub verifies the signed transaction
/// server-side and resolves it to durable entitlements.
///
/// ```swift
/// EntitleHub.configure(apiKey: "pk_live_…", appUserId: user.id)
///
/// let info = try await EntitleHub.shared.purchase("com.you.pro.monthly")
/// if info.isActive("pro") { unlockPro() }
/// ```
public actor EntitleHub {
    /// The shared instance. Call ``configure(apiKey:appUserId:baseURL:)`` before using it.
    public static let shared = EntitleHub()

    private var apiKey: String?
    private var appUserId = ""
    private var baseURL = URL(string: "https://entitlehub.com/v1")!
    private var cacheTTL: TimeInterval = 300
    private var cached: (info: CustomerInfo, at: Date)?
    private var listeners: [UUID: @Sendable (CustomerInfo) -> Void] = [:]
    private var updatesTask: Task<Void, Never>?

    private init() {}

    // MARK: - Configuration

    /// Configure the SDK. Call this once, at app launch, after you know your user's id.
    /// Never pass a secret (`sk_`) key to a client app. Use your publishable (`pk_`) key.
    public nonisolated static func configure(apiKey: String, appUserId: String, baseURL: URL? = nil) {
        precondition(
            !apiKey.hasPrefix("sk_"),
            "EntitleHub: never use a secret (sk_) key in a client app. Use your publishable (pk_) key."
        )
        Task { await shared.apply(apiKey: apiKey, appUserId: appUserId, baseURL: baseURL) }
    }

    private func apply(apiKey: String, appUserId: String, baseURL: URL?) {
        self.apiKey = apiKey
        self.appUserId = appUserId
        if let baseURL { self.baseURL = baseURL }
        startTransactionListener()
    }

    /// How long a cached ``CustomerInfo`` is considered fresh (default 5 minutes).
    public func setCacheTTL(_ seconds: TimeInterval) { cacheTTL = seconds }

    /// The user id this device is currently acting as.
    public var currentAppUserId: String { appUserId }

    // MARK: - Identity

    /// Switch the acting user (e.g. after your own login). Clears the cache and fetches fresh.
    @discardableResult
    public func logIn(_ appUserId: String) async throws -> CustomerInfo {
        _ = try config()
        self.appUserId = appUserId
        cached = nil
        return try await fetchCustomerInfo()
    }

    /// Forget the cached user's info. Pair with your own logout.
    public func logOut() { cached = nil }

    // MARK: - Entitlements

    /// The subscriber's active entitlements. Cached for the TTL; pass `forceRefresh` to hit the server.
    public func customerInfo(forceRefresh: Bool = false) async throws -> CustomerInfo {
        if !forceRefresh, let c = cached, Date().timeIntervalSince(c.at) < cacheTTL {
            return c.info
        }
        return try await fetchCustomerInfo()
    }

    /// Convenience: is the user entitled right now? Uses cached ``CustomerInfo``.
    public func isEntitled(_ entitlementID: String) async throws -> Bool {
        try await customerInfo().isActive(entitlementID)
    }

    /// Authoritative single-entitlement check: always hits the server, includes the reason if inactive.
    public func check(_ entitlementID: String, sandbox: Bool = false) async throws -> CheckResult {
        let (key, user) = try config()
        let body = try JSONSerialization.data(withJSONObject: [
            "app_user_id": user, "entitlement": entitlementID, "sandbox": sandbox,
        ])
        return try await HTTP.post(url("/check"), apiKey: key, body: body)
    }

    /// The project's entitlements + products: for building a paywall.
    public func offerings() async throws -> Offerings {
        let (key, _) = try config()
        return try await HTTP.get(url("/offerings"), apiKey: key)
    }

    // MARK: - Purchases (StoreKit 2)

    /// Fetch StoreKit products (prices, localized titles) for the given identifiers.
    public func products(_ productIDs: [String]) async throws -> [Product] {
        try await Product.products(for: productIDs)
    }

    /// Buy a product by id: opens the native purchase sheet, reports the verified transaction to
    /// EntitleHub, and returns the updated entitlements.
    @discardableResult
    public func purchase(_ productID: String) async throws -> CustomerInfo {
        let found = try await Product.products(for: [productID])
        guard let product = found.first else { throw EntitleHubError.productNotFound(productID) }
        return try await purchase(product)
    }

    /// Buy a `Product` you already fetched (e.g. to show price on your paywall first).
    @discardableResult
    public func purchase(_ product: Product) async throws -> CustomerInfo {
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            throw EntitleHubError.purchaseFailed(error.localizedDescription)
        }
        switch result {
        case .success(let verification):
            let info = try await report(verification)
            if case .verified(let transaction) = verification {
                await transaction.finish()
            }
            return info
        case .userCancelled:
            throw EntitleHubError.purchaseCancelled
        case .pending:
            throw EntitleHubError.purchasePending
        @unknown default:
            throw EntitleHubError.purchaseFailed("Unknown StoreKit purchase result.")
        }
    }

    /// Re-report every current entitlement to EntitleHub, then return fresh ``CustomerInfo``.
    /// Survives reinstalls and new devices. Call from a "Restore purchases" button.
    @discardableResult
    public func restorePurchases() async throws -> CustomerInfo {
        _ = try config()
        for await entitlement in Transaction.currentEntitlements {
            _ = try? await report(entitlement)
        }
        return try await customerInfo(forceRefresh: true)
    }

    // MARK: - Listeners

    /// Observe ``CustomerInfo`` refreshes (after a purchase, restore, or renewal). Returns a token;
    /// pass it to ``removeCustomerInfoUpdateListener(_:)`` to stop.
    @discardableResult
    public func addCustomerInfoUpdateListener(_ listener: @escaping @Sendable (CustomerInfo) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = listener
        return id
    }

    public func removeCustomerInfoUpdateListener(_ token: UUID) { listeners[token] = nil }

    // MARK: - Internals

    private func config() throws -> (apiKey: String, appUserId: String) {
        guard let apiKey else { throw EntitleHubError.notConfigured }
        return (apiKey, appUserId)
    }

    private func url(_ path: String) -> URL {
        // baseURL is like https://entitlehub.com/v1 ; path starts with "/".
        URL(string: baseURL.absoluteString + path) ?? baseURL
    }

    private func fetchCustomerInfo() async throws -> CustomerInfo {
        let (key, user) = try config()
        let encoded = user.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? user
        let resp: CustomerInfoResponse = try await HTTP.get(url("/subscribers/\(encoded)"), apiKey: key)
        return store(CustomerInfo(resp))
    }

    // Report a verified StoreKit transaction (its JWS) to EntitleHub; the server re-verifies it.
    @discardableResult
    private func report(_ verification: VerificationResult<Transaction>) async throws -> CustomerInfo {
        let (key, user) = try config()
        let encoded = user.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? user
        let body = try JSONSerialization.data(withJSONObject: [
            "signed_transaction": verification.jwsRepresentation,
        ])
        let resp: CustomerInfoResponse = try await HTTP.post(url("/subscribers/\(encoded)/purchases"), apiKey: key, body: body)
        return store(CustomerInfo(resp))
    }

    @discardableResult
    private func store(_ info: CustomerInfo) -> CustomerInfo {
        cached = (info, Date())
        for listener in listeners.values { listener(info) }
        return info
    }

    // Renewals, Ask-to-Buy approvals, and purchases made on other devices arrive here. Report each
    // so entitlements stay current without the app doing anything.
    private func startTransactionListener() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                guard let self else { return }
                // Finish ONLY once EntitleHub has the transaction. Finishing after a failed report
                // dropped it for good: StoreKit hands an unfinished transaction back on the next
                // launch, which is the retry.
                guard (try? await self.report(update)) != nil else { continue }
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
            }
        }
    }
}
