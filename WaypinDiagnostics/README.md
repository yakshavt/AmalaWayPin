# WaypinDiagnostics

Shared support diagnostics for the native iPhone/iPad apps (ios, ios-aster, ios-rajagiri, ios-arwalk, ios-walkrec).
Test builds only: show the entry points under `#if DEBUG`.

What it keeps: a ring buffer of log lines (2000, also written to OSLog), the last 20 localize summaries
(time, request id, map, status, inliers, latency, error; no image, no key, no position), app/build/iOS/device model, ARKit tracking state.

What it sends or shares: the bundle of `docs/plans/support-tickets.md` §2 — a zip with `waypin-diagnostics.json`
(format `waypin-diagnostics`, version 1, platform `ios-native`) and `app-log-tail.txt`. Every text goes through `Redactor`
(API keys, `wpk_`/`wps_` keys, bearer tokens, passwords, JWTs, e-mail addresses, long key-like strings); the server redacts again.
See `Samples/`.

## Use in an app

1. Add the package (Xcode: Add Local Package, `ios/WaypinDiagnostics`) and `import WaypinDiagnostics`.
2. At launch: `DiagLog.shared.configure(app: "Name", version: v, build: b)`.
3. Log: `DiagLog.shared.log(.info, "category", "text")` (levels debug, info, warning, error). If the app has an event log of its own,
   copy each event into `DiagLog` from one place.
4. After each localize request: `DiagLog.shared.noteLocalize(LocalizeSummary(requestId:, map:, status:, ok:, inliers:, latencyMs:, error:))`.
5. From the ARKit session delegate: `DiagLog.shared.setTracking("limited: excessiveMotion")`.
6. In a debug or settings screen: `ShareLogsButton()`, and `ReportIssueView(baseURL: <ticket API base>, venue: "amala-ims") { dismiss }`.
   The amala app opens it with a long press on the build number (Debug builds only).

## Ticket API

`POST <base>/v1/support/tickets`, multipart: `ticket` (JSON: title, description, platform `ios-native`, sdk_version, device, venue,
map_id, request_ids, contact, include_query_image false) and `diagnostics` (the zip, at most 5 MB). Auth (no anonymous tickets): Bearer token, Basic key pair, or the
per-venue report key from the tester link (`#rk=wpr_...`, kept in the Keychain by `TicketAuthStore.ingest`) sent as
`Authorization: ReportKey wpr_...` (the gateway drops X- headers). Answer: `{"id": "WP-0007"}`. Offline or no sign-in: the report screen falls back to the share sheet.
