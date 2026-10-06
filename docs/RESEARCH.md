# How self-hosted projects ship native iOS apps — survey, 2026-10-06

The evidence behind `PLAN.md` §2. Compiled from primary sources (repository
files, official docs, App Store listings, registries) on 2026-10-06. Every row
has a source in §6; "not verified" means no primary source confirmed it.
Nothing here is a recommendation by itself; the recommendations are in the
plan.

## 1. The apps

Legend: SwUI SwiftUI · HW hand-written URLSession · ATS-open
`NSAllowsArbitraryLoads=true` · CA relies on the iOS trust store ·
PAT personal access token / API key.

### 1a. Stack, auth, connectivity

| App (server) | UI stack | License | Auth to server | URL entry | Self-signed / HTTP LAN | Multi-server |
|---|---|---|---|---|---|---|
| **Immich mobile** | Flutter 3.47 + Riverpod, Pigeon bridges | AGPL-3.0 | email/password → session; or OAuth2 via server OIDC, scheme `app.immich:///oauth-callback` | URL field; no QR/mDNS | HTTP default; "import your certificate" (bypass toggle removed 2026); SSID-keyed internal/external URL | No |
| **Home Assistant Companion** | Swift; WKWebView frontend + SwiftUI onboarding | Apache-2.0 | HA OAuth2/IndieAuth code flow → `mobile_app` registration | **mDNS discovery first**, then manual | OS trust store; internal/external URL + SSID; mTLS | **Yes** |
| **Swift-Paperless** (Paperless-ngx) | SwUI, Swift 6.0, strict concurrency | MIT | user/pass → API token; direct token; **OIDC+PKCE**; mTLS | URL field | CA in trust store, documented | **Yes** |
| **Swiftfin** (Jellyfin) | SwUI | MPL-2.0 | user/pass → access token; **Quick Connect** code pairing; Keychain | URL field + **UDP LAN discovery** | Self-signed fails (#379, #1140); HTTP default; several URLs per server | **Yes** |
| **Nextcloud iOS** | Swift, mostly UIKit | GPL-3.0 + App Store exception | **Login Flow v2** (poll) + **QR login** → per-device app password | URL field + QR | Untrusted-cert sheet with "trust"; HTTP→HTTPS upgrade | **Yes** |
| **Bitwarden iOS** (Vaultwarden) | SwUI; Rust SDK via UniFFI | GPL-3.0 | master password → `POST /identity/connect/token` | "Self-hosted → Server URL" | Not trusted by default; install root CA; mTLS since 2026.4 | Yes |
| **MoeMemos** (Memos) | SwUI + SwiftData, 8 local SPM packages | MPL-2.0 | **Access token only**; Keychain | URL field, auto `https://`, version probe | **ATS-open**; CA for self-signed | **Yes** |
| **Actuali** (Actual Budget) | SwUI, actors; GRDB | MIT | password → token; OpenID via `ASWebAuthenticationSession` | URL field + **fallback URL** | Release strict ATS, CA documented; Debug allows local HTTP | One server + fallback |
| **Grocy Mobile** (Grocy) | SwUI, iOS 26 | GPL-3.0 | **API key** header | URL field, custom headers | None | not verified |
| **Linkwarden mobile** | **React Native / Expo 54**, TanStack Query, expo-sqlite | AGPL-3.0 | user/pass → session token; or paste token | server sheet, probes `/api/v1/config` | **ATS-open**; no trust override | No |
| **Audiobookshelf app** | **Nuxt 2 + Capacitor 7** + Swift plugins | GPL-3.0 | user/pass → access+refresh tokens; OIDC PKCE | URL field | **ATS-open**; self-signed "not planned" (#1152) | **Yes** |
| **NetNewsWire** (Miniflux via Google Reader API) | Swift, UIKit/AppKit | MIT | ClientLogin; native Miniflux in open PR #5405 | URL field | **ATS-open** | **Yes** |
| **kitshn** (Tandoor) | **Kotlin / Compose Multiplatform** | GPL-3.0 | user/pass via allauth headless; OIDC in WebView | URL field | mTLS Android-only; iOS local-network issues (#228) | not verified |
| **Mealie clients** (no official app) | Flutter rewrite; SwUI closed; **Gourmet**: SwUI + SwiftData + swift-openapi-generator | mixed | password → token → mint long-lived PAT; or paste PAT | URL field | none handle self-signed | No |
| **Vikunja clients** | Kuna SwUI; Viku SwUI; official Flutter app not on App Store | mixed | **API token** | URL field | not verified | partial |
| **Homebox** | **No native app**; PWA; `hb_` API keys since v0.26.0 | AGPL-3.0 | — | — | — | — |
| **Firefly III** | Abacus: React Native (OAuth2 public client or PAT); Waterfly III: Flutter, **no iOS build** (no dev account) | mixed | OAuth2 or PAT | URL field + client id | not verified | not verified |
| **Komga/Kavita readers** | Panels (closed, OPDS, per-server trust); Aidoku (Swift GPL-3, AltStore/TestFlight only) | mixed | OPDS Basic; Kavita `x-api-key` → JWT | URL field | Panels: per-server trust | Panels: yes |

### 1b. Client code, storage, background, push, shipping

| App | HTTP client | Local store | Background | Push | Distribution | Min iOS | CI | Project |
|---|---|---|---|---|---|---|---|---|
| Immich | **openapi-generator → Dart SDK** | **Drift/SQLite** (Isar removed 2025) | native worker + `background_downloader` | None | App Store + TestFlight | 15.0 | GHA `macos-26`, fastlane | Flutter Runner + Pods |
| HA iOS | HW (HAKit WS+REST, Alamofire) | Realm **and** GRDB 7.8 | webhook sensors; Local Push over WS | **APNs via Nabu Casa relay**, 500/day | App Store + TestFlight | 16.4 | GHA `xcode-27`, fastlane | checked-in `.xcodeproj` + xcconfig |
| Swift-Paperless | **HW URLSession**, no deps | **GRDB ≥7** | not verified | None | App Store + TestFlight from CI | 17.0 | GHA `xcode-27`, `xcodegen generate`, `swift test` per package | **XcodeGen** + xcconfig |
| Swiftfin | **CreateAPI-generated** SDK | CoreData via CoreStore | WebSocket | None | App Store + TestFlight (monthly cron) | 18.6 | GHA `macos-26`, Xcode 26.6, fastlane | checked-in `.xcodeproj` |
| Nextcloud iOS | HW NextcloudKit (Alamofire) | Realm + GRDB | upload extension | **APNs via Nextcloud push proxy** | App Store + TestFlight | 17.0 | GHA `xcode-27`, tests vs real server | checked-in `.xcodeproj` |
| Bitwarden iOS | HW URLSession + Rust SDK | Core Data + Keychain | push-triggered sync | **APNs via Bitwarden relay** | App Store | 15.0 | GHA, fastlane | **XcodeGen via Mint** |
| MoeMemos | **swift-openapi-generator** 1.10 | **SwiftData**, local-first op queue | None | None | App Store + TestFlight | 18.0 | none | checked-in `.xcodeproj` + local SPM |
| Actuali | HW URLSession actors + SwiftProtobuf | **GRDB** (CRDT) | `BGAppRefreshTask`, local notifications | None | App Store + TestFlight | 18.0 | GHA `macos-26`: lint, tests on iOS 26+18, **TestFlight on every merge** | checked-in `.xcodeproj` |
| Grocy Mobile | HW `URLSession.shared` | CoreData (README) | None | None | App Store + Mac App Store | 26.0 | none | checked-in `.xcodeproj` |
| Linkwarden mobile | `fetch` + TanStack Query | expo-sqlite persister | foreground only | None | App Store + Play, EAS | 15.1 | EAS | Expo managed |
| Audiobookshelf | CapacitorHttp + axios; Alamofire | Realm | background URLSession downloads | None | **Not on App Store**: TestFlight (full) or AltStore IPA | 14.0 | GHA unsigned sim build | Capacitor + Pods |
| NetNewsWire | HW (RSWeb) | SQLite (FMDB) | `BGTaskScheduler` | None | App Store | 17.0 | GHA `macos-26`, SwiftLint strict | checked-in `.xcodeproj` + xcconfig + local SPM |
| Gourmet (Mealie) | **swift-openapi-generator** plugin | SwiftData | — | None | App Store | 18.5 | **Xcode Cloud** | checked-in `.xcodeproj` |
| Kuna (Vikunja) | not verified | local cache | EventKit | None | App Store | 18.4 | GHA + fastlane | checked-in `.xcodeproj` |
| kitshn | Kotlin | shopping list offline | — | None | App Store + Play + F-Droid | 15.6 | GHA Linux; iOS via fastlane off-CI | checked-in `iosApp.xcodeproj` |

## 2. tRPC from Swift

- **No maintained Swift tRPC client exists.** Swift Package Index returns only
  Connect-RPC for "trpc". `mndhvn/trpc-swift` (44 stars) targets tRPC 10 on
  `main`; its tRPC 11 RC branch last moved 2025-04-02. tRPC maintainers never
  answered the request for Swift/Java clients (discussion #5313).
- **tRPC** `@trpc/server` 11.19.0 (2026-09-16); no v12 announced.
- **Wire format (v11):** query `GET /trpc/<path>?input=<urlencoded JSON>`;
  mutation `POST` JSON body; `content-type` must start with
  `application/json`. **Input passes through `transformer.input.deserialize`**,
  so with superjson the input itself is `{"json":…,"meta":…}`. Batch
  `/trpc/a,b?batch=1&input={"0":…}` → array; 207 when mixed. With superjson,
  `result.data` **and the whole `error` object** are serialized
  (`{"error":{"json":{…},"meta":…}}`); `meta` may be absent, decode it as
  optional. superjson 2.2.6 tags: `Date`, `undefined`, `bigint`, `map`, `set`,
  `regexp`, `number` (NaN/Inf), plus `referentialEqualities`.
- **Error codes:** JSON-RPC negative ints map to HTTP (UNAUTHORIZED -32001→401,
  FORBIDDEN -32003→403, NOT_FOUND -32004→404, TIMEOUT -32008→408, CONFLICT
  -32009→409, PRECONDITION_FAILED -32012→412, PAYLOAD_TOO_LARGE -32013→413,
  TOO_MANY_REQUESTS -32029→429); all 5xx share -32603, so read
  `data.code`/`data.httpStatus`.
- `httpBatchStreamLink` (Stoky's web link) uses a tRPC-specific JSONL stream
  (`trpc-accept: application/jsonl`); do not implement it natively. SSE
  subscriptions are on by default (`text/event-stream`, `Last-Event-Id`).
- **OpenAPI from tRPC, 2026:** official `@trpc/openapi` 11.19-alpha
  (2026-03) documents the *native* wire format, **requires Zod ≥ 4**, excludes
  subscriptions; `trpc-to-openapi` 3.3.0 (2026-05, maintained) adds real REST
  paths via `meta.openapi`, Zod 3.25 or 4, **ignores transformers**, query and
  path params must be primitives; `trpc-openapi` archived 2024-11 (tRPC 10);
  oRPC `@orpc/trpc` adapter exists but does not honour `errorFormatter`.
- **Apple swift-openapi-generator** 1.13.1 (2026-09): OpenAPI 3.0/3.1, Swift 6
  language mode since 1.13.0, generated code iOS 13+; no `securitySchemes`
  (auth via middleware), no `default`/validation keywords, verbose output,
  slow incremental builds on large specs. OpenAPITools `swift6` generator
  needs Java and lacks oneOf/anyOf; CreateAPI dormant since 2023.

## 3. Platform state, late 2026

- Xcode 27.0 (2026-09-14, iOS 27 SDK); Swift 6.4 (2026-09-15). Swift 6.2
  introduced approachable concurrency and default MainActor isolation. App
  Store uploads require Xcode 26 / iOS 26 SDK since 2026-04-28. Xcode
  templates still default to Swift 5 language mode.
- Adoption (Apple, 2026-06-07): iOS 26 on 79 % of all iPhones, 86 % of those
  from the last four years. Peer floors: 15 (Immich, Bitwarden), 16.4 (HA),
  17 (Paperless, Nextcloud, NNW), 18–18.6 (MoeMemos, Actuali, Swiftfin,
  Gourmet, Kuna), 26 (Grocy Mobile and the newest closed clients).
- Persistence: GRDB 7.11.1 (MIT, Swift 6.1–6.4); SQLiteData on GRDB;
  SwiftData gained inheritance in iOS 26 but background-context regressions
  and no faulting remain documented; Realm EOL 2025-09-30.
- Background: `BGAppRefreshTask` ≈ 30 s with no guaranteed cadence;
  background `URLSession` uploads must be file-based; iOS 26
  `BGContinuedProcessingTask` for user-initiated work with progress.
- Push: APNs needs the publisher's `.p8`, so every self-hosted app with push
  runs a relay (HA 500/day, Nextcloud proxy, Bitwarden). Gotify has no iOS
  app; UnifiedPush has no iOS distributor; ntfy's iOS app is upstream-relayed.
  The relay-free path is Web Push from a Home-Screen PWA with own VAPID keys
  (iOS 16.4+).
- Distribution: Developer Program $99/yr; TestFlight 10 000 external testers,
  90-day builds (Audiobookshelf's is full); App Review 2.1(a) requires a demo
  account or mode for login-gated apps; GitHub macOS runners free for public
  repos; Xcode Cloud 25 h/month included; fastlane 2.240 active.

## 4. Auth.js (next-auth v5) from a native client

- v5 is **still beta** (5.0.0-beta.32, the version Stoky runs, July 2026
  security release). Auth.js joined Better Auth in 2025-09 and is in
  maintenance; Better Auth joined Vercel 2026-07.
- The FAQ: "not intended to be used in native applications on desktop or
  mobile applications". The Expo PR has been an open draft since 2022.
- The Credentials REST flow works (`/api/auth/csrf` → form POST to
  `/api/auth/callback/credentials` → cookie) but returns a redirect, not a
  token. `getToken()` reads `Authorization` undocumented; the token is an
  encrypted JWE never handed to clients; a July 2026 CVE was in that header
  path.
- Patterns with precedent: hashed API-token table + Bearer (HA, Memos,
  Vikunja, Tandoor, Mealie, Homebox, Linkwarden); OIDC + PKCE via AppAuth
  (Paperless, Immich, Audiobookshelf, Actuali); device-code/QR pairing
  (Nextcloud Login Flow v2, Jellyfin Quick Connect, Better Auth's RFC 8628
  plugin). Better Auth ships a Bearer plugin and a next-auth migration guide.

## 5. Synthesis

**What "modern" means for a self-hosted iOS client in 2026**, the patterns
common to Swift-Paperless, Swiftfin, MoeMemos, Actuali, HA, Nextcloud and
Bitwarden:

1. SwiftUI + async/await + actors, split into local SPM packages. Flutter,
   Capacitor and Expo are what projects choose when one team must ship
   Android too, and community Swift rewrites then appear beside them.
2. **Token-first auth, never the web session.** Paste a PAT or let the server
   mint a device token stored in the Keychain; OIDC+PKCE as the add-on;
   pairing flows (QR, Quick Connect) as the high-water mark.
3. URL text field with `https://` auto-prefixed and a capability probe.
   Discovery is rare (HA, Swiftfin). Dual URL (internal/external) is what
   LAN/Tailscale users ask for.
4. **TLS: trust the OS, don't bypass.** "Install your CA" is the consensus;
   Immich removed its bypass in 2026. Plain HTTP on LAN via
   `NSAllowsArbitraryLoads` is near-universal; Actuali is the strict
   exception.
5. Multi-server/multi-account from day one.
6. Local SQLite cache + outbox; **GRDB is the default**; SwiftData only in the
   two newest small apps; Realm being migrated away from.
7. Client codegen when the server publishes a spec; hand-written URLSession
   otherwise (Paperless, HA, Nextcloud, Bitwarden, Actuali).
8. App Store + public TestFlight link; GitHub Actions on `macos-26`/`xcode-27`
   with fastlane or `asc`; checked-in `.xcodeproj` + xcconfig in the majority,
   **XcodeGen** in Paperless and Bitwarden, Tuist nowhere.
9. No remote push without a relay; `BGAppRefreshTask` + local notifications.

**Known pain points:** self-signed/LAN TLS is the top support topic
everywhere, with iOS Local Network permission as a second layer; TestFlight
caps fill; App Review demands a demo; projects without a developer account
never ship iOS; SwiftData background-context regressions; Apple's generator
ignores `securitySchemes` and conflicts with default MainActor isolation;
Auth.js has no native-client story.

## 6. Sources

Immich: `immich-app/immich` `mobile/pubspec.yaml`; discussions #9788 (why
Flutter), #21919 and PR #27666 (Isar→Drift), #27233 (cert toggle removed),
#4718 (no multi-account); PR #14437 (URL switching), #17701 (no push);
docs.immich.app (oauth, mobile-app, FAQ, open-api); `.github/workflows/build-mobile.yml`.
Home Assistant: `home-assistant/iOS` (`Configuration/HomeAssistant.xcconfig`,
`Package.resolved`, `.github/workflows/ci.yml`); developers.home-assistant.io
(auth_api, native-app-integration); companion.home-assistant.io (networking,
notifications); `home-assistant/HAKit`, `mobile-apps-fcm-push`.
Swift-Paperless: `paulgessinger/swift-paperless` (`project.yml`,
`Config/Shared/Base.xcconfig`, `Networking/Package.swift`,
`Persistence/Package.swift`, `.github/workflows/{build,beta}.yml`);
swift-paperless.gessinger.dev (oidc, certificates).
Swiftfin: `jellyfin/Swiftfin` (`ConnectToServerViewModel.swift`,
`.github/workflows/{ci,testflight}.yml`, pbxproj); `jellyfin-sdk-swift`;
issues #379, #1140.
Nextcloud: `nextcloud/ios` (`NCLogin.swift`, `NCLoginQRCode.swift`, PR #4350,
`.github/workflows/xcode.yml`); LoginFlow docs; `notifications/docs/push-v2.md`.
Bitwarden: `bitwarden/ios` (`project-common.yml`, `Scripts/bootstrap.sh`, PR
#1720); contributing.bitwarden.com; bitwarden.com/help (environment,
certificates); `dani-garcia/vaultwarden` (`identity.rs`, push wiki).
MoeMemos: `mudkipme/MoeMemos` (`AddMemosAccountView.swift`,
`Packages/Services/Package.swift`, `openapi.yaml`, `Info.plist`,
`SyncingRemoteService.swift`); usememos.com access-tokens.
Actuali: `MattFaz/actuali` (`ActualServerClient.swift`,
`OpenIDAuthenticator.swift`, `Info-Release.plist`, `BackgroundRefresh.swift`,
workflows); actualbudget.org FAQ; `actual/packages/sync-server/src/app-account.js`.
Grocy Mobile: `supergeorg/Grocy-SwiftUI` (`GrocyAPI.swift`, pbxproj);
`grocy/grocy/grocy.openapi.json`; App Store id1567803209.
Linkwarden: `linkwarden/linkwarden` `apps/mobile/` (`package.json`,
`app.config.ts`, `store/auth.ts`, `lib/queryPersister.ts`, `eas.json`), PR
#1737; `JGeek00/my-links` `SSLIgnoringDelegate.swift`.
Audiobookshelf: `advplyr/audiobookshelf-app` (`package.json`,
`ServerConnectForm.vue`, `ApiClient.swift`, `Info.plist`, issue #1152);
audiobookshelf.org app-beta FAQ; discussion #4460; `LeoKlaus/plappa`.
Miniflux: miniflux.app/docs (api, google_reader); NetNewsWire PR #5405,
`iOS/Resources/Info.plist`, `.github/workflows/ci.yml`; Unread 5.0 post.
Mealie: discussion #6244; mealie.io api-usage; `Walfrosch92/Mealie-Recipes-APP`;
`sravankaruturi/mealie-ios` (`ci_scripts`); App Store id6745277962, id6762080217.
Tandoor: docs.tandoor.dev FAQ; `TandoorRecipes/recipes/cookbook/urls.py`;
`kitshn-app/kitshn` (release v2.1.4, `fastlane/Fastfile`).
Homebox: `sysadminsmedia/homebox` (`nuxt.config.ts`, `v1_ctrl_auth.go`,
releases v0.26.0, discussion #539).
Vikunja: vikunja.io api docs; `go-vikunja/app` releases; community thread
"iOS TestFlight"; `trykuna/app`; `seergs/vikuapp`; App Store id6751271029.
Firefly III: docs.firefly-iii.org (third-party apps, api); `victorbalssa/abacus`
`.github/HELP.md`; `dreautall/waterfly-iii` issue #595.
Komga/Kavita: komga.org (opds, openapi, panels); wiki.kavitareader.com api;
panels.app; `Paperback-iOS`; `Aidoku/Aidoku` README.
tRPC: trpc.io/docs (rpc, httpLink, httpBatchStreamLink, httpSubscriptionLink,
openapi, server-side-calls); `trpc/trpc` `packages/server/src/unstable-core-do-not-import/{http,rpc,stream}/*`,
`transformer.ts`, discussions #3421, #5313, #7239, issue #7083, #3496,
releases; `flightcontrolhq/superjson`; `mndhvn/trpc-swift` (`package.json`,
npm `trpc-swift`); `wosherco/trpc-client-dart`; `mcampa/trpc-to-openapi` (npm
3.3.0); `trpc/trpc-openapi` (archived); `better-auth/better-call`;
orpc.dev trpc integration; `@orpc/trpc` on npm; `asteasolutions/zod-to-openapi`;
zod.dev/json-schema; quicktype.io.
swift-openapi-generator: releases API, README, `Manually-invoking-the-generator-CLI.md`,
`Supported-OpenAPI-features.md`, issue #569; openapi-generator.tech swift6;
`CreateAPI/CreateAPI`.
Platform: en.wikipedia.org/wiki/Xcode; swift.org blog (6.2, 6.4 released);
9to5mac iOS 27 release; developer.apple.com (upcoming requirements, App Store
support measurements, programs, TestFlight overview, review guidelines,
backgroundtasks strategies, downloading files in the background, Web Push,
APNs token-based connection); WWDC25 sessions 256, 227, 291; massicotte.org
WWDC26 Q&A; forums.swift.org Xcode 26 language mode; OpenAPITools issue
#24903; swiftpackageindex GRDB; `pointfreeco/sharing-grdb`; Apple forums
767081, 763487; fatbobman SwiftData modelling; mjtsai SwiftData WWDC25;
MongoDB Realm deprecation; ntfy docs config; `androidseb25/iGotify-Notification-Assistent`;
`gotify/server` issue #87; unifiedpush.org FAQ; webkit.org blog 16535; GitHub
Actions billing; Xcode Cloud news; fastlane releases; Apple alternative
marketplaces (support 118110, newsroom Japan 2025-12); `marco308/podcast-manager`
issue #264 (2.1(a) rejection precedent).
Auth.js: npm next-auth versions; better-auth.com blog (authjs joins, joins
Vercel, security update July 2026); authjs.dev migrate-to-better-auth, jwt
reference; next-auth.js.org FAQ and rest-api; `nextauthjs/next-auth` PR
#5240, discussions #12707, #1290; Apple forums 750904; appauth.io; Better
Auth plugins (bearer, device-authorization), next-auth migration guide.
