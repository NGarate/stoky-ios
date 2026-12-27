# Stoky for iOS

A native iOS app for [Stoky](https://github.com/NGarate/stoky), the
privacy-first, self-hosted household inventory: stock on the shelf, a shopping
list for one hand and a trolley, a kitchen screen readable from a metre away,
receipt scanning, prices, barcodes. It talks to **your** Stoky server over the
API it already exposes, keeps working with no signal, and has no server of its
own.

It is being built. [`docs/PLAN.md`](docs/PLAN.md) says what and why;
[`docs/STATUS.md`](docs/STATUS.md) says what has been measured and what nobody has
seen work yet.

## What is here

| Path | What | Builds on |
|---|---|---|
| `Packages/StokyAPI` | the wire: tRPC 11 and superjson, bearer sign-in, the server probe, the router as types | Linux, macOS, iOS |
| `Packages/StokyCore` | the rules: the offline write queue, the read cache, accounts, stock, prices, text formatting | Linux, macOS, iOS |
| `App/` | the SwiftUI app: design system, navigation, Keychain, screens | iOS 26+ |
| `contracts/` | what a real Stoky server answered, read by the package tests | — |
| `scripts/` | what is generated from the `stoky` repository: strings, colours, contracts | Bun |
| `docs/` | plan, API contract, status | — |

## Working on it without a Mac

The packages hold everything that decides something, and they build and test on
Linux with Docker. From the root of the repository:

```sh
docker run --rm -v "$PWD":/work -w /work/Packages/StokyAPI  swift:6.4 swift test
docker run --rm -v "$PWD":/work -w /work/Packages/StokyCore swift:6.4 swift test
```

The app itself needs Xcode. Without it, this finds syntax errors and nothing
more; the pull request's macOS job is what compiles it:

```sh
docker run --rm -v "$PWD":/work -w /work swift:6.4 \
  sh -c "find App -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse"
```

## Building the app

Xcode 27.2 and XcodeGen 2.49 or later. The project file is generated and not
committed; build settings are in `Config/Stoky.xcconfig`.

```sh
brew install xcodegen
xcodegen generate
open Stoky.xcodeproj
```

To run it on a device, put your team in an untracked `Config/Local.xcconfig`
(`DEVELOPMENT_TEAM = XXXXXXXXXX`). The simulator needs none:

```sh
xcodebuild test -project Stoky.xcodeproj -scheme Stoky \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.2' CODE_SIGNING_ALLOWED=NO
```

## Keeping level with the web

With the `stoky` repository checked out beside this one:

```sh
bun scripts/sync-messages.ts              # App/Resources/Localizable.xcstrings
bun scripts/sync-tokens.ts                # the colours; --check only compares
bun scripts/capture-contracts.ts          # contracts/; --check only compares
```

The last one runs the server's own code against a throwaway PostgreSQL and
Valkey, so it needs Docker and `stoky`'s `node_modules`. It never writes to that
checkout.

## Connecting

Enter the address you use in the browser. HTTPS with a certificate the phone
trusts, or plain HTTP for an address on your local network (a development server
on `:3000`). A private certificate authority must be installed on the device; the
app says so when that is the problem. An account with two-step verification is
asked for its code if the server is recent enough to take it from the app
([`docs/PLAN.md`](docs/PLAN.md) §7); otherwise it signs in on the web only.

## Licence

None has been chosen for this repository; see [`docs/PLAN.md`](docs/PLAN.md) §8.
