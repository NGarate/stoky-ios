# Status

Updated: 2026-12-27. Every claim here must be reproducible by running a
command. If a gate could not be run, it says so and why. What is being built is
in [`PLAN.md`](PLAN.md).

## Gates

Commands run from the root of the repository, with `stoky` checked out beside it
where one reads it.

| Gate | Command | Where it runs | Result |
|---|---|---|---|
| `StokyAPI` tests | `docker run --rm -v "$PWD":/work -w /work/Packages/StokyAPI swift:6.4 swift test` | Linux; CI on every push | <!-- FILL: count, pass or fail --> |
| `StokyCore` tests | `docker run --rm -v "$PWD":/work -w /work/Packages/StokyCore swift:6.4 swift test` | Linux; CI on every push | <!-- FILL: count, pass or fail --> |
| `App/` parses | `docker run --rm -v "$PWD":/work -w /work swift:6.4 sh -c "find App -name '*.swift' -print0 \| xargs -0 swiftc -frontend -parse"` | Linux; CI on every push | <!-- FILL: pass or fail --> Syntax only: it finds no type error |
| App builds, simulator tests | `xcodegen generate`, then `xcodebuild test -project Stoky.xcodeproj -scheme Stoky -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.2' CODE_SIGNING_ALLOWED=NO` | macOS runner; CI on pull requests that touch the app | <!-- FILL: count, pass or fail, run id and commit --> |
| Server's shapes | `bun scripts/capture-contracts.ts --check` | Linux with Docker; weekly workflow | 89 fixtures have the shapes of `stoky` `c6bbb235` |
| Colours are the web's | `bun scripts/sync-tokens.ts --check` | by hand | 39 colours match `c6bbb235` |
| Strings are the web's | `bun scripts/sync-messages.ts && git diff --exit-code App/Resources/Localizable.xcstrings` | by hand | 1171 keys, no difference from `c6bbb235` |

CI is `.github/workflows/ci.yml`. A package that runs no tests fails it, and so
does any command in a pipe. The last green run is
<!-- FILL: run id --> (`gh run view <id>`).

Which breakages were seen to turn which tests red is in the commit messages
(`git log`).

## The two contract checks

- **The app against the captures.** `StokyAPI`'s tests decode every file in
  `contracts/` through the real client and compare the inputs Swift writes with
  those in `contracts/requests/`. A capture that no test reads is a failure.
- **The captures against the server.** `scripts/capture-contracts.ts --check`
  runs `stoky`'s own handler on an empty PostgreSQL and Valkey and compares
  shapes, not values. A procedure it does not capture is a failure, except
  `receipt.upload`, `receipt.reframe` and `receipt.readRegion`, which need OCR:
  their shapes are unchecked. `.github/workflows/contracts.yml` runs it every
  Monday against `master`, once it is on this repository's own `master`; it has
  not run on GitHub.

## What the macOS runner has shown

`gh run view 52044953298 --log`, at `bd99e73`: Xcode 27.2 compiled and linked the
app, and its tests ran on an iPhone 17 simulator with iOS 27.2. They resolve real
strings, every colour in both themes and every symbol from the built bundle.

It has not shown:

- **iOS 26.** The app is compiled for a deployment target of 26.0. The runner's
  simulator is iOS 27.2, so nothing has run on iOS 26.
- **What a screen looks like.** There is no screenshot test yet, and nobody has
  seen the app beside the web.
- **The queue on iOS.** Its tests, including a killed writer and a reopened file,
  run on Linux; no simulator test enqueues a change and finds it again.

## What nothing has shown

No test signs the app in to a running server: sign-in is checked against the
captured exchange only. And the app has not run on a device, so these are
unverified:

- the camera: scanning a barcode, photographing a receipt;
- the Keychain's protection class, before and after the first unlock;
- file protection and the exclusion from backup of the queue and the saved reads;
- reachability: sending when the network comes back;
- the background time asked for when the app is left;
- Face ID and the passcode;
- VoiceOver;
- the local network permission, and a private certificate authority.
