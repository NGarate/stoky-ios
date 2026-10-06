# Stoky for iOS — the plan

Written 2026-10-06 against `stoky` at `9213aba`. This document owns *what is
being built, in what order, and what "done" means for each phase*. The
decisions it rests on are argued in §2; the evidence behind them is in
[`RESEARCH.md`](RESEARCH.md) and the server's actual behaviour in
[`API_CONTRACT.md`](API_CONTRACT.md). Where it says "the web does X" the
reference is the Stoky repository, which stays the source of truth for
product behaviour.

---

## 1. What this is

A native iOS app, in Swift, for a household that runs its own Stoky server.
Same product as the web: stock on the shelf, a shopping list used with a
trolley in one hand (Screen A), a kitchen screen read from a metre away
(Screen B), receipt scanning, prices, barcodes. Spanish first, English second,
EUR by default. It talks to the server the household already has, over the API
that server already exposes, and it keeps working with no signal, with the
same offline semantics the web implements, because two clients that disagree
about what happens to a tap made in a basement are a support problem the
owner will not accept twice.

What it is **not**: a second backend, a sync service, a cloud. The app has no
server of its own and never will: a self-hosted product whose mobile client
phones home is not self-hosted.

## 2. Decisions

Each one names the alternatives that were considered and why they lost. The
research that produced the comparisons is in `RESEARCH.md` §1 and §5.

### 2.1 Talk tRPC directly; do not add a REST façade

**Chosen:** a hand-written Swift tRPC 11 client (`Packages/StokyAPI`, ~400
lines with models) that speaks the exact wire format the server speaks today:
GET for queries with `?input=`, POST for mutations, superjson envelope with the
`Date` and `undefined` tags, one request per call like the web's own offline
sender. Built and tested on Linux in this repository.

**Rejected: `trpc-to-openapi` + `swift-openapi-generator`.** It is the
pattern Swiftfin, MoeMemos and Gourmet follow, and it is attractive on paper:
a spec, a generated client, no hand-written models. Against it, for Stoky:

- It is a **second API**. Every one of the 63 procedures needs
  `meta.openapi` annotations, a second route handler, and two wire formats to
  keep in step. Query and path parameters must be primitives, which breaks
  the inputs that are not (`confirmItem`'s discriminated union, the merged
  `replayable` envelope, nested filters).
- It discards superjson, so dates come back as strings the generator types as
  `String`, and the idempotency hash the server computes over the canonical
  superjson input would differ between clients.
- Apple's generator ignores `securitySchemes`, emits deliberately verbose code,
  and slows incremental builds on large specs (`RESEARCH.md` §2).
- The official `@trpc/openapi` (alpha, 2026-03) documents the *native* wire
  format, which is what we speak anyway, but requires Zod 4; Stoky is on Zod
  3.25. Worth revisiting when Stoky upgrades, as documentation, not as a
  transport change.

**Rejected: a Swift tRPC codegen (`trpc-swift`).** 44 stars, tRPC 10 on
`main`, an 11-RC branch untouched since 2025-04. Not a dependency to build a
product on.

**The risk this choice carries** is contract drift: the router's types exist
only in TypeScript, so a server change the Swift models do not know about
fails at runtime, not at compile time. Mitigation, Phase 1: a `contracts/`
directory of real response fixtures captured from a running server, decoded
in `StokyAPITests`, and a script in the Stoky repository that regenerates them
in CI so a changed shape goes red there, where the change is made. Zod 3.25
can emit JSON Schema through `zod-to-json-schema`; a second, cheaper check
compares the input shapes in `Inputs.swift` against that output.

### 2.2 Device tokens, minted by the server; the web session is a fallback

Every well-regarded self-hosted iOS app authenticates with a **token the
server mints for the device** (Jellyfin, Paperless, Memos, Grocy, Mealie,
Linkwarden, Audiobookshelf) or an OIDC flow that ends in one. None reuses
the web session cookie. Auth.js says in its own FAQ that it is "not intended
to be used in native applications", and Stoky's session is a 15-minute sliding
JWE that only `GET /api/auth/session` refreshes: a phone that was in a
basement for an afternoon comes back to a 401 on every queued op.

**Chosen, Phase 0, in the Stoky repository:**

- A `DeviceToken` model: `id`, `userId`, `name` ("Noel's iPhone"), `hash`
  (SHA-256 of the secret), `lastUsedAt`, `createdAt`, `revokedAt?`. The
  plaintext is shown once and never stored.
- `auth.createDeviceToken` (public mutation): `{email, password, deviceName}`
  through the **same Argon2 check and the same per-IP/per-account limiter as
  login**, returning `{token: "stk_<id>_<secret>", userId}`. Rate-limited
  refusals carry `Retry-After` like every other tRPC throttle.
- `auth.listDeviceTokens` / `auth.revokeDeviceToken` (protected) so the
  settings page shows and cuts them, and the existing
  `revokeMySessions` / `revokeMemberSessions` revoke device tokens too.
- The tRPC route reads `Authorization: Bearer stk_…` **before** `auth()`,
  looks the token up by id, compares the hash in constant time, and builds the
  same `Session` object the cookie path builds. `householdProcedure` already
  re-reads `householdId` and `role` from the database on every call, so a
  token carries no claims that can go stale.
- `/api/health` grows `version` and `capabilities: ["deviceTokens"]` so the
  setup screen can tell an upgraded server from an alpha one.

This is additive: cookies, CSRF and the web are untouched, and it is the
same shape Home Assistant's long-lived tokens and Memos' access tokens take.
It is also what makes the app usable against a server the household updates
on its own schedule: the app detects the capability and, where it is absent,
falls back to the **cookie flow** already implemented in
`StokyAPI/Auth/CredentialsSignIn.swift` (CSRF, form post, session poll),
re-signing in silently from the Keychain when a call answers 401. The
fallback is deliberately second-class: it works, it is tested, and the
setup screen tells the person their server would be better upgraded.

**Rejected:** sending the session JWE as a bearer (Auth.js reads
`Authorization` undocumented; the July 2026 CVE was in that path), an
`ASWebAuthenticationSession` cookie capture (fragile; Apple recommends
tokens), OIDC (Stoky has no identity provider and a household should not
need one). **Deferred:** QR/device-code pairing from the web settings page
(Nextcloud Login Flow v2, Jellyfin Quick Connect) is the nicest UX; it is a
page on the web and a scanner here, built on the same `DeviceToken` row,
Phase 6.

### 2.3 SwiftUI, Swift 6 language mode, iOS 18

- **SwiftUI** throughout, with UIKit only where SwiftUI has no primitive
  (the camera scanner is VisionKit's `DataScannerViewController`).
- **Swift 6 language mode with strict concurrency**, set explicitly
  (`SWIFT_VERSION = 6` in the xcconfig; Xcode's template still defaults to 5).
  Swift-Paperless, the closest peer, ships this way; the packages here
  already compile under it.
- **Minimum iOS 18.** Reach above 95 % of iPhones in use; the floor MoeMemos,
  Actuali and Swiftfin chose. iOS 26 would buy Liquid Glass and
  `BGContinuedProcessingTask` at the cost of the household's older phone,
  which is exactly the device that lives in the kitchen. Revisit for a 2027
  release.
- **Local Swift packages** rather than one app target: `StokyAPI` (wire),
  `StokyCore` (domain rules and the queue), `StokyPersistence` (GRDB), and
  the app. The first two have no Apple dependency and **test on Linux**, which
  is where Stoky's own CI runs; a macOS runner is needed only for the app.

**Rejected: Flutter, React Native, Capacitor.** Immich, Linkwarden and
Audiobookshelf chose them to ship Android from one codebase, and Immich's own
maintainers describe the cost (Pigeon bridges, a storage engine rewrite, a
certificate-handling rewrite). Stoky has a PWA for everyone else; the request
here is a native iOS app, and the thing that makes a native client worth
having (camera, Keychain, background refresh, VoiceOver that works) is the
thing a bridge dilutes.

### 2.4 GRDB for the cache and the queue

The web keeps two things on the device: a persisted TanStack read cache of
seven queries (24 h) and the write queue. Here both go in **one SQLite file
per server account through GRDB 7**. HA, Nextcloud, Swift-Paperless and
Actuali use GRDB; SwiftData appears only in the two smallest peers and still
carries documented background-context regressions. The queue needs to be
written from a background task and read from every screen, and GRDB's
`ValueObservation` gives SwiftUI that for free.

The cached reads are stored as the **raw superjson `json` payload per query
key**, not as a relational mirror of the schema: the server owns the data
model and the app is a client of it, as the web is. A table per entity would
be a second schema to migrate every time `prisma/schema.prisma` changes.

### 2.5 One URL, the OS trust store, local HTTP only on the LAN

- The setup screen takes **one URL**, auto-prefixes `https://`, probes
  `/api/health`, and shows what it found (status, version, capabilities).
  mDNS does not apply: Stoky sits behind Traefik on a hostname.
- **TLS is the operating system's.** No "trust this certificate" toggle:
  Immich removed theirs in 2026 because it bypassed validation entirely. A
  household with a private CA installs it on the phone, and the docs say how
  (Swift-Paperless's page is the model). The one courtesy: when the probe
  fails on trust, the error says so in plain words and links the doc.
- **Plain HTTP only for local-network addresses** (`NSAllowsLocalNetworking`),
  not `NSAllowsArbitraryLoads`: the development server on `:3000` and a LAN
  IP work; a public hostname must be HTTPS. Stricter than most peers,
  consistent with Stoky's deploy where Traefik redirects HTTP anyway.
- **Multiple accounts from day one** (server URL + user), because the owner
  runs a development server beside the real one and because every peer that
  skipped it carries a years-old request. Each account has its own database
  file and Keychain item.
- **Internal/external URL switching** (Immich, HA, Actuali) deferred to Phase
  6: Tailscale and a public hostname cover most households; the data model
  leaves room for a second URL.

### 2.6 Offline is the web's design, ported

`REDESIGN_PLAN.md` §5.5 and §5.7 of the Stoky repository describe the queue;
`StokyCore/Offline` is that design in Swift, function for function:
queueable set of six, UUID op id as idempotency key, server-minted entity
ids, ordered single-op drain persisted before each send, the classify table,
full-jitter backoff, eight server strikes, hold window for undo, "allow and
reconcile, never discard". The tests mirror the web's assertions, so the two
clients can be checked against the same vectors.

### 2.7 No push; background refresh and local notifications

APNs needs the publisher's key, so every self-hosted app with remote push
runs a relay (HA, Nextcloud, Bitwarden). A relay is a server, and §1 says no.
`BGAppRefreshTask` refreshes the cached reads opportunistically and a **local**
notification says what expires this week, computed from the cached
`getExpiringItems`. If a household wants real-time alerts, the web PWA's Web
Push with the owner's own VAPID keys is the relay-free path, on the web side.

### 2.8 Receipts: shrink on the device, poll for OCR

The server takes base64 in JSON, caps the body at 15 MiB, refuses HEIC and
re-encodes to JPEG. So the app converts the camera's HEIC to JPEG, scales to
a 2000 px long edge at quality 0.8 (well under 1 MiB, enough for Tesseract),
and uploads in the foreground with a progress bar; a background `URLSession`
is not worth its file-based ceremony for a sub-megabyte body. There is no
completion signal, so the app polls `getStatus` with backoff until the status
settles, then opens the review. The server never returns the image, so the
review screen shows the photo the device took, from its own cache.

### 2.9 XcodeGen, GitHub Actions, TestFlight from CI

- **XcodeGen** `project.yml` + xcconfig, no checked-in `.pbxproj`:
  Swift-Paperless and Bitwarden do this; diffs stay readable and an agent
  without Xcode can still change the project. Tuist appears in no peer.
- **CI:** Linux job for the packages on every push (free, fast); `macos-26`
  job for the simulator build and tests; a TestFlight lane on tags, with the
  App Store Connect key in secrets (Actuali and Paperless cut betas this way).
- **Distribution:** App Store with a public TestFlight link, plus a
  "build it yourself" page for a free developer account. App Review guideline
  2.1(a) needs a demo for a login-gated app: a **demo mode** that runs the app
  against fixtures (Phase 7), which also gives previews and UI tests their
  data.

### 2.10 Strings come from the web's catalogues

`messages/es.json` and `messages/en.json` in the Stoky repository are the
product's copy, reviewed word by word (the last three commits there were
exactly that). A script generates `Localizable.xcstrings` from them, keeping
the namespace as a dotted key (`inventory.lowStock`). iOS-only strings
(permission prompts, setup) live in a small catalogue of their own. One
source of truth, so "one noun for each thing the household keeps" holds on
both clients.

### 2.11 The design system is the same grammar

`src/components/ui/` has `ItemRow`, `Badge`, `Button`, `BackLink`,
`StockStatus`; the tokens live in `globals.css`. The app ports the grammar,
not the pixels: `ItemRow(title, status, meta, actions)` with the same three
densities, `Badge(tone:)` with `ok`/`warn`/`danger` reserved for state, stock
state derived in **one** place (`StokyCore.Stock`), 48 pt minimum targets
(above HIG's 44, matching the web's floor), colours as asset-catalogue sets
generated from the CSS tokens in both appearances. Where SwiftUI has a native
idiom (navigation, sheets, swipe actions, Dynamic Type), the native idiom
wins; the rule is parity of meaning, not of layout.

## 3. Architecture

```
stoky-ios/
├── App/                      SwiftUI app target (iOS 18+)
│   ├── Sources/
│   │   ├── StokyApp.swift            entry, scene, background task registration
│   │   ├── Accounts/                 server+user accounts, Keychain, setup/sign-in
│   │   ├── Session/                  TRPCClient + authorizer per account, 401 handling
│   │   ├── Sync/                     drain triggers (reachability, foreground, BGTask)
│   │   ├── DesignSystem/             tokens, ItemRow, Badge, StockStatus, BackLink
│   │   ├── Screens/
│   │   │   ├── Dashboard/  Inventory/  Products/  Scan/
│   │   │   ├── Shopping/   Kitchen/    Receipts/  Prices/  Settings/
│   │   └── Localization/             generated .xcstrings + ios-only strings
│   └── Resources/                    assets, Info.plist keys (via project.yml)
├── Packages/
│   ├── StokyAPI/                     wire: JSONValue, SuperJSON, TRPCClient, Procedures, Models, Inputs, CredentialsSignIn
│   ├── StokyCore/                    rules: Units, Stock, Rating, Offline (Classify, Backoff, WriteQueue, Projection)
│   └── StokyPersistence/             GRDB: account databases, read cache, QueueStore          (Phase 2)
├── contracts/                        response fixtures captured from a real server              (Phase 1)
├── scripts/                          sync-messages, sync-tokens, capture-contracts
├── docs/                             PLAN, API_CONTRACT, RESEARCH, STATUS
└── project.yml                       XcodeGen
```

**Dependency direction:** App → Persistence → Core → API. Nothing below the
app imports SwiftUI; nothing below Persistence imports GRDB.

**Data flow for a read:** screen asks `ReadCache.observe(query)` → GRDB
`ValueObservation` emits the cached payload immediately → `Sync` refetches
if stale (30 s, the web's `staleTime`) → the row is replaced → the screen
re-renders. Projections from the queue are applied in the view model, as
`project.ts` does, so a pending consume lowers the number before the server
knows.

**Data flow for a write:** screen builds the typed input → `Composer` mints
the op (UUID, label, household) → `WriteQueue.enqueue` (persisted) →
`drain()` if online → `TRPCClient.mutate(path, json, dateKeys)` with the
`Replayable` envelope → on success invalidate the affected cached reads;
on failure the classify table decides (see `StokyCore/Offline`).

**Auth:** `AccountSession` owns one `TRPCClient` per account with a
`RequestAuthorizer`: `BearerAuthorizer` (device token from Keychain) when the
server has the capability, `CookieAuthorizer` (URLSession cookie jar +
Keychain-stored cookie, silent re-sign-in on 401) otherwise. The queue never
sees which.

## 4. Phases

Each phase ends with its gates green and `docs/STATUS.md` updated with
measured results. Phases are ordered so the app is usable early (reads
before writes, writes before camera) and so the one piece of backend work
lands first, where its review is cheapest.

### Phase 0 — Backend: device tokens and capabilities *(in the Stoky repository)*

A pull request on `stoky` from a branch `feat/device-tokens-<date>`, atomic
commits, as `CLAUDE.md` there prescribes for agent work.

- Migration: `DeviceToken` model (§2.2). Hash, never plaintext.
- `auth.createDeviceToken` through the login limiter and Argon2 check;
  `listDeviceTokens`, `revokeDeviceToken`; revocation wired into the two
  existing revoke procedures and `sessionsValidFrom`.
- Bearer resolution in `src/app/api/trpc/[trpc]/route.ts` before `auth()`;
  constant-time compare; `lastUsedAt` updated at most once a minute;
  security-event log line on a bad token (ASVS V7.1.3, as the middlewares do).
- `/api/health`: `version` from `package.json`, `capabilities`.
- Settings page: list and revoke devices, using `ItemRow` and `Button`.
- Tests: integration (token mints, authenticates a `householdProcedure`,
  revocation 401s, wrong hash 401s, limiter 429 with `Retry-After`), unit
  (token format, hashing), e2e (settings list/revoke). Each proven to fail.
- Docs: `SECURITY.md` threat-model row, `STATUS.md`, `ISSUES.md` if anything
  is found.

**Done means:** `bun run verify:ci` and `bunx playwright test` green on the
branch; a `curl` with a bearer token calls `auth.me` on a local server and a
revoked one gets 401; PR open.

### Phase 1 — Foundations *(this repository; largely done in the first commits)*

- `StokyAPI`: client, envelope, models, inputs, procedures, cookie sign-in
  builders. **Done**, 22 tests on Linux.
- `StokyCore`: units, stock state, rating, classify, backoff, queue,
  projection. **Done**, 27 tests on Linux; mutations proven to go red.
- `docs/API_CONTRACT.md`, `docs/RESEARCH.md`, this plan. **Done.**
- CI: Linux package job; macOS simulator job. **Written, unexercised** until
  the repository has a remote.
- Remaining: `contracts/` fixtures captured from a running server with
  `scripts/capture-contracts.ts` (Bun, signs in with the cookie flow, calls
  each read procedure against the seeded dev database, writes
  `contracts/<path>.json`), decoded in `StokyAPITests`; the twin script in
  Stoky's CI that diffs them. `BearerAuthorizer` once Phase 0's token format
  is final.

**Done means:** both packages green on Linux CI; every typed `Procedure`
output decodes a captured fixture.

### Phase 2 — App shell, accounts, persistence, design system

- XcodeGen project, xcconfigs (Debug/Release, bundle id, `SWIFT_VERSION 6`,
  `IPHONEOS_DEPLOYMENT_TARGET 18.0`), Info.plist keys: camera, local network,
  `NSAllowsLocalNetworking`, background task identifiers.
- `StokyPersistence`: one GRDB database per account under Application
  Support; tables `read_cache(query_key, payload, fetched_at)`,
  `queue_pending`, `queue_failed`; `GRDBQueueStore: QueueStore`.
- Accounts: setup screen (URL → probe → result), sign-in (bearer if
  `capabilities` has `deviceTokens`, else cookie with the upgrade notice),
  Keychain storage (`kSecAttrAccessibleAfterFirstUnlock` so a background
  drain can read it), account switcher, sign-out that **purges** the queue
  and the cache (the web's `purgeAll`).
- Design system: tokens generated from `globals.css` by `scripts/sync-tokens.ts`
  into an asset catalogue (light + dark), `Badge`, `ItemRow` (three
  densities), `StockStatus`, `BackLink`, button roles; a snapshot test per
  primitive and a **target-size test** that fails if any primitive drops
  below 48 pt (the web's `target-size.test.tsx`, same purpose).
- Localisation: `scripts/sync-messages.ts` → `Localizable.xcstrings`;
  Spanish as the development language.
- Role model: `Me.role` drives the tab set (KITCHEN sees Kitchen + Shopping
  only) and hides every W/A action rather than letting it 403.

**Done means:** a fresh install reaches the signed-in root against a local
`bun run dev` server over `http://<lan-ip>:3000` and against an HTTPS
deployment; relaunch restores the account without a prompt; VoiceOver reads
every primitive's name and state; simulator tests green on the macOS runner.

### Phase 3 — Reading the household

Screens, in the order the web's `SMOKE_JOURNEYS.md` lists them, all backed by
the read cache so each one renders offline from its last fetch:

- Dashboard (`getStockOverview` needsRestock + `getExpiringItems`),
- Inventory list with search/filter/sort/paging (offset, as the server does),
- Products list (cursor) and product detail (`getById`, prices, history,
  **rating** from `StokyCore.Rating`),
- Shopping: buy list (Screen A grammar: touch density, big check targets),
  lists and list detail,
- Kitchen (Screen B: touch density, readable at a metre, no chrome),
- Receipts list, Prices, Locations and Stores (read-only), Settings.
- Pull-to-refresh, honest "last updated" line, offline banner, 412 (no
  household) handled with the create-household flow.

**Done means:** every screen renders from cache with the network off in the
simulator; Dynamic Type at the accessibility sizes does not clip; the
smoke journeys that are reads pass as XCUITests against demo-mode fixtures.

### Phase 4 — Writing, with the queue

- Composer: mints ops with labels and the hold window; `WriteQueue` wired to
  `GRDBQueueStore` and `TRPCClient.mutate`; drain on reachability change,
  foreground, after enqueue, and from `BGAppRefreshTask`.
- Writes: add stock, consume (kitchen, with the batch confirmation path),
  adjust (with `expectedStock`), shopping add/check/uncheck/quantity (always
  sending `quantityUnit`)/remove, create list, generate from low stock, create
  product, record price.
- Projections on every read that the web projects; pending badge on rows;
  sync status indicator with the eight states of `status.ts`.
- Failure UX: undo within the hold; **reconcile sheet** for a refused consume
  (becomes an `adjustStock` with `expectedStock`; hidden for KITCHEN);
  **review sheet** for an unknown barcode (prefilled create); retry/discard
  for the rest; "needs sign-in" stops the drain and keeps everything.
- 401 handling: bearer → prompt once, keep queue; cookie → silent re-sign-in
  from Keychain, then prompt.

**Done means:** airplane-mode journey in the simulator: ten mixed ops,
reconnect, server state equals the web's for the same sequence (checked
against a local server by a script); force-quit mid-drain repeats nothing
(the replay row answers); the queue survives relaunch; all queue tests green.

### Phase 5 — Camera: barcodes and receipts

- Barcode scanning with VisionKit `DataScannerViewController` (EAN-8/13,
  UPC, Code 128), torch, the same flow as the web's `/products/scan`: local
  → OFF → create; offline → `resolveScan` queued, deduplicated by barcode.
- Receipt capture: camera or Photos picker, HEIC → JPEG, 2000 px, quality
  0.8, size check against the 10 MiB decoded cap, upload with progress,
  store the local copy keyed by receipt id.
- Status polling with backoff until settled; review screen (candidates,
  MATCH/CREATE/SKIP per line, confirm all), apply, applied summary.
- Rate-limit UX: 429 on upload shows the `Retry-After` as a countdown.

**Done means:** a photo of a real supermarket receipt goes from camera to
APPLIED against a local server with the bundled Spanish OCR model; a scanned
EAN resolves from OFF online and queues offline; both covered by XCUITests
with injected camera frames where the simulator allows and documented manual
steps where it does not.

### Phase 6 — Fit and finish

- Background refresh (`BGAppRefreshTask`) of the seven cached queries and a
  local notification for items expiring within the household's chosen window.
- Internal/external URL per account with automatic fallback.
- QR pairing from the web settings page (needs a small web change in Stoky:
  a page that renders `stoky://pair?url=…&token=…` for a token minted there).
- Home-screen widget for the buy list; Spotlight indexing of products.
- Accessibility pass against the web's `SCREEN_READER_PASS.md`, adapted to
  VoiceOver; Spanish copy review with the owner.
- Performance: cold start under one second to cached content on the oldest
  supported device; inventory list of 2 000 products scrolls at 60 fps.

**Done means:** each item has a measurement in `STATUS.md`.

### Phase 7 — Shipping

- Signing: team, bundle id, App Store Connect API key in CI secrets; fastlane
  or `asc` lane uploading on `v*` tags; a public TestFlight link in the README.
- Demo mode: fixtures from `contracts/` behind a long-press on the setup
  screen's logo, for App Review 2.1(a), previews and UI tests.
- Privacy manifest (`PrivacyInfo.xcprivacy`): no tracking, no third-party
  SDKs; nutrition label "Data Not Collected".
- "Build it yourself" page: free developer account, 7-day signing, XcodeGen
  steps. Release notes drawn from Conventional Commits.
- App Store listing in Spanish and English; screenshots from demo mode.

**Done means:** a build installed from TestFlight on the owner's phone
completes `SMOKE_JOURNEYS.md` against the household's real server.

## 5. Backend wishlist beyond Phase 0

Each is a small, separate PR on Stoky; none blocks the phases above.

| Need | Why | Shape |
|---|---|---|
| `receipt.image` query | the review screen can show the server's copy on another device | authenticated query returning base64, same tenancy checks as `getStatus` |
| `auth.setLocale` | the web sets locale only through a Server Action | protected mutation mirroring `setLocalePreference` |
| clean 413 on oversized upload | today the body is truncated and fails as a JSON parse error | check `Content-Length` before parsing, answer `PAYLOAD_TOO_LARGE` |
| OCR completion signal | polling is fine, a subscription is nicer | tRPC SSE subscription `receipt.onStatus`; the client has the retry logic already |
| Zod 4 + `@trpc/openapi` | documents the wire format we speak | when Stoky upgrades Zod |

## 6. Rules for this repository

They are the Stoky repository's rules, restated where the medium differs
(`AGENTS.md` holds the short, always-true version):

- **Conventional Commits**, scopes `api`, `core`, `persistence`, `app`,
  `ui`, `accounts`, `sync`, `scan`, `receipts`, `shopping`, `kitchen`,
  `inventory`, `i18n`, `ci`, `docs`.
- **Trunk-based** on `master`; unattended agent work on a dated branch with a
  PR; one commit, one change; it builds alone; it reverts alone; the message
  says why.
- **Tests that can fail.** Break the code and watch it go red before
  committing; say so in the message.
- **Measure, then write it down.** `docs/STATUS.md` holds only reproducible
  claims with the command that reproduces them.
- **Spanish first.** Every user-facing string exists in `es` before `en`.
- **Nothing phones home.** No analytics, no crash reporter that leaves the
  device, no third-party SDK. The privacy manifest says "Data Not Collected"
  and stays true.
- **The server owns the data model.** The app caches payloads, it does not
  mirror the schema.
- **Design system first.** Look in `App/Sources/DesignSystem` before drawing
  anything; a second list row or pill is a regression.

## 7. Open questions for the owner

Decisions that change the work and are not mine to make. Defaults are stated
so nothing blocks; a different answer is a small change at this stage.

1. **Bundle identifier and team.** Default `es.accn.stoky`; needed before
   Phase 7, nothing before.
2. **License.** The Stoky repository has no `LICENSE` file; this one
   inherits that until told otherwise. Peers are MIT (Paperless, Actuali) or
   GPL-3 (Nextcloud, Grocy Mobile). App Store distribution of GPL code needs
   the "App Store exception" clause Nextcloud uses.
3. **Minimum iOS 18 or 26.** Default 18 (§2.3).
4. **Phase 0 scope.** Device tokens only (default), or also the QR pairing
   page now, since both touch the same table.
5. **Name in the store.** "Stoky" is the default; availability on the App
   Store is unchecked.
