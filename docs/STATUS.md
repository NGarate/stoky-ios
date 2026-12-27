# Status

Updated: 2026-12-27. Every claim here must be reproducible by running a
command. If a gate could not be run, it says so and why. What is being built is
in [`PLAN.md`](PLAN.md).

## Gates

Commands run from the root of the repository, with `<stoky>` a checkout of
the server at `6683ba8e`, its `master` on 2026-12-27.

| Gate | Command | Where it runs | Result |
|---|---|---|---|
| `StokyAPI` tests | `docker run --rm -v "$PWD":/work -w /work/Packages/StokyAPI swift:6.4 swift test` | Linux; CI on every push | 46 tests in 8 suites pass |
| `StokyCore` tests | `docker run --rm -v "$PWD":/work -w /work/Packages/StokyCore swift:6.4 swift test` | Linux; CI on every push | 483 tests in 54 suites and 12 XCTest pass |
| `App/` parses | `docker run --rm -v "$PWD":/work -w /work swift:6.4 sh -c "find App -name '*.swift' -print0 \| xargs -0 swiftc -frontend -parse"` | Linux; CI on every push | Passes. Syntax only: it finds no type error |
| App builds, simulator tests | `xcodegen generate`, then `xcodebuild test -project Stoky.xcodeproj -scheme Stoky -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.2' CODE_SIGNING_ALLOWED=NO` | macOS runner; CI on pull requests that touch the app | 15 tests in 5 suites pass; run 52151173328 at `29cebc1` |
| Pictures of every screen | `gh run download <run> -n screens -D <folder>`, for a week after the run | drawn by the same job | The 27 screens and seven more views in light, in dark, whole and at the largest text; run 52151173328, where the shopping list and the stock history in dark came out light, most likely taken before the change of style was drawn |
| Server's shapes | `bun scripts/capture-contracts.ts <stoky> --check` | Linux with Docker; weekly workflow | 88 fixtures have the shapes of `stoky` `6683ba8e`; the ten of `contracts/UNMERGED` are not in it and are not compared |
| The same, on the branch they come from | `bun scripts/capture-contracts.ts <checkout of 6356ece1> --check` | by hand; the branch is draft nogcode/stoky#63 | All 98 match |
| Colours are the web's | `bun scripts/sync-tokens.ts <stoky> --check` | by hand | 39 colours match `6683ba8e` |
| Strings are the web's | `bun scripts/sync-messages.ts <stoky> && git diff --exit-code App/Resources/Localizable.xcstrings` | by hand | 1172 keys, no difference from `6683ba8e` |

CI is `.github/workflows/ci.yml`. A package that runs no tests fails it, and so
does any command in a pipe. The last green run read
for this page is 52151173328 (`gh run view 52151173328`).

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

**Ten fixtures come from a commit that is not merged**: the two-step exchange, from
`stoky` `6356ece1` (draft nogcode/stoky#63), listed in `contracts/UNMERGED`. `contracts/COMMIT` is the commit
of the other 88. While `master` does not answer those ten, the check says so and stays
green. When the branch is merged, `bun scripts/capture-contracts.ts <stoky>` renews
everything from one commit and removes the list; until somebody does, a `master` that
stopped answering them again would not be noticed.

## What the macOS runner has shown

`gh run view 52151173328 --log`, at `29cebc1`: Xcode 27.2 compiled and linked the
app with all 27 screens, warnings as errors, and its tests ran on an iPhone 17 simulator with iOS 27.2. They resolve real
strings, every colour in both themes and every symbol from the built bundle.

- **Every screen, drawn.** `App/Tests/ScreenTests.swift` draws each of the 27 in
  the app's own tabs with the answers of `contracts/`, and also the form's password
  step, its two-step code and a backup code refused for being empty, consuming beside adding,
  the receipts with older ones still to load, the first-launch question and the account sheet.
  A crash, a question that no capture answers or a blank page fails it. An error
  shown where data should be does not: there is no baseline, somebody has to look
  at the pictures. They were looked at on 2026-12-27 against the web's source, not
  against the web running.
- **The queue on iOS.** `App/Tests/QueueTests.swift` queues a change with the
  app's storage in the simulator's Application Support, launches again over it
  and finds the change. The process is the same one; a killed writer is tested on
  Linux only.

It has not shown:

- **iOS 26.** The app is compiled for a deployment target of 26.0. The runner's
  simulator is iOS 27.2, so nothing has run on iOS 26.
- **The app in use.** Nothing is tapped or typed. The sheets but the account's,
  the edit forms, the closed details of adding and consuming, where the location is chosen, the snackbar, the sync banner, the menus, the offline and
  most empty states have not been drawn, nor has any screen in English or on an iPad.
- **The camera.** Scanning and uploading are drawn as on a phone without one.

## What nothing has shown

No test signs the app in to a running server: sign-in, with and without a two-step
code, is checked against the captured exchanges only, and no deployed server takes the
code from the app yet. And the app has not run on a device, so these are
unverified:

- the camera: scanning a barcode, photographing a receipt;
- the Keychain's protection class, before and after the first unlock;
- file protection and the exclusion from backup of the queue and the saved reads;
- reachability: sending when the network comes back;
- the background time asked for when the app is left;
- Face ID and the passcode;
- VoiceOver;
- the system offering the one-time code over the keyboard;
- the local network permission, and a private certificate authority.
