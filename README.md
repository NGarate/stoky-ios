# Stoky for iOS

A native iOS app for [Stoky](https://github.com/NGarate/stoky), the
privacy-first, self-hosted household inventory: stock on the shelf, a shopping
list for one hand and a trolley, a kitchen screen readable from a metre away,
receipt scanning, prices, barcodes. It talks to **your** Stoky server over the
API it already exposes, keeps working with no signal, and has no server of its
own.

**Status: foundations.** The wire layer and the offline rules are written and
tested; the app shell exists and has not yet been built on a Mac. See
[`docs/STATUS.md`](docs/STATUS.md) for what is measured and
[`docs/PLAN.md`](docs/PLAN.md) for what comes next and why
(in Spanish: [`docs/PLAN.es.md`](docs/PLAN.es.md)).

## What is here

| Path | What | Builds on |
|---|---|---|
| `Packages/StokyAPI` | tRPC 11 + superjson client, models, inputs, cookie sign-in | Linux, macOS, iOS |
| `Packages/StokyCore` | units, stock state, product rating, the offline write queue | Linux, macOS, iOS |
| `App/` | SwiftUI app: accounts, Keychain, server probe, design-system primitives, shell | iOS 18+ |
| `scripts/sync-messages.ts` | generates the String Catalog from the web's `messages/*.json` | Bun |
| `docs/` | plan, API contract, research, status | — |

## Running the tests without a Mac

```sh
docker run --rm -v "$PWD":/work -w /work/Packages/StokyAPI  swift:6.2 swift test
docker run --rm -v "$PWD":/work -w /work/Packages/StokyCore swift:6.2 swift test
```

## Building the app

```sh
brew install xcodegen
xcodegen generate
open Stoky.xcodeproj
```

Set your team in an untracked `Config/Local.xcconfig`
(`DEVELOPMENT_TEAM = XXXXXXXXXX`). Minimum iOS 18, Swift 6 language mode,
Xcode 26 or later.

## Regenerating strings

With the Stoky repository checked out beside this one:

```sh
bun scripts/sync-messages.ts ../stoky App/Resources
```

## Connecting

Enter the address you use in the browser. HTTPS with a certificate the phone
trusts, or plain HTTP for an address on your local network (a development
server on `:3000`). A private certificate authority must be installed on the
device; the app will tell you when that is the problem.

## Licence

Not yet chosen; see `docs/PLAN.md` §7.
