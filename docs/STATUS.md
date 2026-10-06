# Status

Updated: 2026-10-06. Every claim here must be reproducible by running a
command. If a gate could not be run, it says so and why.

## Gates

| Gate | Command | Result |
|---|---|---|
| StokyAPI unit tests | `docker run --rm -v "$PWD":/work -w /work/Packages/StokyAPI swift:6.2 swift test` | **22 / 22 pass**, Swift 6.2.4 Linux x86_64 |
| StokyCore unit tests | `… -w /work/Packages/StokyCore swift:6.2 swift test` | **27 / 27 pass** |
| Mutation check, classify | change `status == 401` to `402` in `Classify.swift`, rerun StokyCore | 3 tests fail, as they should; restored |
| Mutation check, date tags | empty `AddStockInput.dateKeys`, rerun StokyAPI | 2 tests fail, as they should; restored |
| ServerProbe URL rules | the `App/Tests/ServerProbeTests.swift` cases, compiled in a scratch Linux package against `ServerProbe.swift` | see the line below |
| App target build | `xcodegen generate && xcodebuild test -scheme Stoky -destination 'platform=iOS Simulator,name=iPhone 17'` | **not run: no macOS in the loop.** The Swift under `App/` is written against the iOS 18 SDK and has not been compiled |
| String Catalog generation | `bun scripts/sync-messages.ts ../stoky App/Resources` | 913 keys, 23 plural variations, 129 keys with arguments; Bun 1.4.2 |
| Linux CI | `.github/workflows/packages.yml` | written, **not exercised**: the repository has no remote yet |

ServerProbe: 4 / 4 pass in the scratch package (same sources, `@testable import` renamed).

## Where the plan is

Phase 1 (foundations) is done except the captured `contracts/` fixtures and
the `BearerAuthorizer` wiring, both waiting on Phase 0 in the Stoky
repository. Phase 0 (device tokens) has not started. Phase 2 (shell,
persistence, design system) has its skeleton in `App/` and nothing measured.

## Known gaps

- **Nothing under `App/` has been compiled.** The design-system primitives,
  the setup and sign-in screens, the account store and the Keychain wrapper
  are written to compile under Swift 6 strict concurrency with default
  MainActor isolation, and they will have mistakes a compiler would catch
  in a minute. The first Mac session should start with `xcodegen generate`
  and a build.
- The models in `StokyAPI/Models.swift` were derived from the resolvers'
  code, not from captured responses. `ReceiptWithItems.items[].candidates`
  and `price.getLatestPrices` in particular are typed loosely until the
  fixtures exist.
- `scripts/sync-messages.ts` maps ICU `=1`/`=2` onto the catalogue's `one`/`two`
  categories, which is right for Spanish and English and would not be for a
  language whose `one` category is not exactly 1.
- `CookieAuthorizer` keeps only the `authjs.session-token` cookie between
  launches; the CSRF cookie is fetched fresh on every sign-in, which is what
  the browser does.
