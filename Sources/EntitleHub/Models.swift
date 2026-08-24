import Foundation

// Parse an RFC3339 timestamp, tolerating Go's optional fractional seconds
// (e.g. "2026-01-01T00:00:00Z" and "2026-01-01T00:00:00.123456789Z").
private func parseRFC3339(_ s: String?) -> Date? {
    guard let s, !s.isEmpty else { return nil }
    let withFractional = ISO8601DateFormatter()
    withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = withFractional.date(from: s) { return d }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: s)
}

/// One active entitlement the subscriber currently holds.
public struct ActiveEntitlement: Codable, Sendable, Hashable {
    public let entitlement: String
    public let status: String
    public let store: String
    public let product: String
    public let willRenew: Bool
    public let isSandbox: Bool
    /// Raw RFC3339 strings from the API; use `expirationDate` / `purchaseDate` for parsed values.
    public let expiresAtRaw: String?
    public let sinceRaw: String?

    public var expirationDate: Date? { parseRFC3339(expiresAtRaw) }
    public var purchaseDate: Date? { parseRFC3339(sinceRaw) }
    /// True for a non-expiring (lifetime) entitlement.
    public var isLifetime: Bool { (expiresAtRaw ?? "").isEmpty }

    enum CodingKeys: String, CodingKey {
        case entitlement, status, store, product
        case willRenew = "will_renew"
        case isSandbox = "is_sandbox"
        case expiresAtRaw = "expires_at"
        case sinceRaw = "since"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entitlement = try c.decode(String.self, forKey: .entitlement)
        status = (try? c.decode(String.self, forKey: .status)) ?? ""
        store = (try? c.decode(String.self, forKey: .store)) ?? ""
        product = (try? c.decode(String.self, forKey: .product)) ?? ""
        willRenew = (try? c.decode(Bool.self, forKey: .willRenew)) ?? false
        isSandbox = (try? c.decode(Bool.self, forKey: .isSandbox)) ?? false
        expiresAtRaw = try? c.decodeIfPresent(String.self, forKey: .expiresAtRaw)
        sinceRaw = try? c.decodeIfPresent(String.self, forKey: .sinceRaw)
    }
}

struct CustomerInfoResponse: Codable, Sendable {
    let appUserId: String
    let activeEntitlements: [ActiveEntitlement]?
    enum CodingKeys: String, CodingKey {
        case appUserId = "app_user_id"
        case activeEntitlements = "active_entitlements"
    }
}

/// A subscriber's entitlement state — the object your UI reads (RC-style CustomerInfo).
///
///     let info = try await EntitleHub.shared.customerInfo()
///     if info.isActive("pro") { unlockPro() }
public struct CustomerInfo: Sendable, Equatable {
    public let appUserId: String
    /// All active entitlements, in the order the API returned them.
    public let entitlements: [ActiveEntitlement]
    /// Active entitlements keyed by identifier.
    public let active: [String: ActiveEntitlement]

    init(_ resp: CustomerInfoResponse) {
        appUserId = resp.appUserId
        let list = resp.activeEntitlements ?? []
        entitlements = list
        active = Dictionary(list.map { ($0.entitlement, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// True if the subscriber currently holds this entitlement.
    public func isActive(_ entitlementID: String) -> Bool { active[entitlementID] != nil }
    /// All active entitlement identifiers.
    public var activeEntitlementIDs: [String] { Array(active.keys) }
    /// Expiry for an entitlement — nil means lifetime *or* not held; check `isActive` first.
    public func expirationDate(_ entitlementID: String) -> Date? { active[entitlementID]?.expirationDate }
}

/// Authoritative single-entitlement check (`POST /v1/check`) — always server-side, includes the reason.
public struct CheckResult: Codable, Sendable {
    public let appUserId: String
    public let entitlement: String
    public let active: Bool
    public let status: String?
    public let store: String?
    public let product: String?
    public let willRenew: Bool
    /// When inactive: unknown_entitlement | unknown_subscriber | no_active_grant.
    public let reason: String?
    enum CodingKeys: String, CodingKey {
        case appUserId = "app_user_id"
        case entitlement, active, status, store, product, reason
        case willRenew = "will_renew"
    }
}

/// The project's catalog for building a paywall (`GET /v1/offerings`).
public struct Offerings: Codable, Sendable {
    public let entitlements: [OfferingEntitlement]
    public let products: [OfferingProduct]
}
public struct OfferingEntitlement: Codable, Sendable {
    public let id: String
    public let key: String
    public let name: String
    public let description: String
}
public struct OfferingProduct: Codable, Sendable {
    public let id: String
    public let store: String
    public let storeProductId: String
    public let type: String
    public let displayName: String
    public let priceMicros: Int
    public let currency: String
    public let entitlements: [String]
    enum CodingKeys: String, CodingKey {
        case id, store, type, currency, entitlements
        case storeProductId = "store_product_id"
        case displayName = "display_name"
        case priceMicros = "price_micros"
    }
}

/// Errors surfaced by the SDK. Switch on the case — never match on the message.
public enum EntitleHubError: Error, Sendable {
    case notConfigured
    case productNotFound(String)
    case purchaseCancelled
    /// The store took the payment but hasn't confirmed (Ask to Buy / SCA). Not a failure — the
    /// entitlement lands later and your CustomerInfo listener fires when it does.
    case purchasePending
    case purchaseFailed(String)
    case network(String)
    case api(status: Int, message: String)
    case decoding(String)
}

extension EntitleHubError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "EntitleHub.configure(apiKey:appUserId:) hasn't been called."
        case .productNotFound(let id): return "No StoreKit product found for id \"\(id)\"."
        case .purchaseCancelled: return "The user cancelled the purchase."
        case .purchasePending: return "The purchase is pending store confirmation."
        case .purchaseFailed(let m): return "Purchase failed: \(m)"
        case .network(let m): return "Network error: \(m)"
        case .api(let status, let message): return "EntitleHub API error (\(status)): \(message)"
        case .decoding(let m): return "Couldn't decode the response: \(m)"
        }
    }
}
