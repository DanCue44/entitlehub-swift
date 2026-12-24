# Changelog

## 0.1.1 (2026-12-24)

- A transaction from `Transaction.updates` is finished only after EntitleHub has recorded it, so a
  failed report is retried on the next launch instead of being dropped.

## 0.1.0 (2026-08-23)

Initial release: native Apple-platform SDK (StoreKit 2).

- `EntitleHub.configure(apiKey:appUserId:)`, `logIn`, `logOut`.
- `customerInfo(forceRefresh:)` with a TTL cache, `isEntitled`, `check` (authoritative), `offerings`.
- `purchase(_:)` (by id or `Product`) and `restorePurchases()`, reports the StoreKit 2 signed
  transaction to EntitleHub for server-side verification.
- Automatic `Transaction.updates` listener: renewals, Ask-to-Buy approvals, and cross-device
  purchases sync without app code.
- `addCustomerInfoUpdateListener` for reactive UI.
- Reports `swift/<version>` so the dashboard can flag an out-of-date SDK.
