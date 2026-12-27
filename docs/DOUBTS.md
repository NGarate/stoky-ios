# Doubts

Opened 2026-12-27, before building the app out. Each doubt is something the
request, the code and `PLAN.md` do not settle between them. They are put to a
panel of five reviewers with different stakes (iOS platform, server and
security, reliability, design parity, maintenance cost), who answer, read one
another, and answer again. The resolution of each is recorded under it, and
whatever it changes moves into the owning document (`PLAN.md` for
decisions). When every doubt is resolved and folded in, this file can go.

Resolved the same day, after two rounds. Where the panel split, the
resolution says so. Four things are the owner's to answer and are repeated at
the end.

The request: clean this repository, build the native app on the latest Swift,
keep the web's views, use native parts where they are needed, review whether
an API separate from the web app's is necessary, and weigh reliability,
performance and looking as much like the web as possible.

## D1. Does the app need an API of its own, or any server change?

`PLAN.md` §2.1 says no façade: speak tRPC + superjson directly. §2.2 assumed
an Auth.js cookie and proposed device tokens ("Phase 0"). The server has
since moved to Better Auth with database sessions and **already ships a
bearer sign-in for a native client** (`POST /api/auth/sign-in/email`, token in
`set-auth-token`, 90 days idle, one year cap; `SECURITY.md` there). So the
cookie flow in this repository is dead code against a server that answers it
404, and Phase 0 is moot. What is left to decide: (a) nothing more on the
server, tRPC + bearer as it is; (b) small additions to `stoky` for what a
native client still cannot reach (writing the locale, two-step and passkey
sign-in without a cookie challenge, a version in `/api/health`, whether
registration is open); (c) a separate REST/OpenAPI surface. Which, and does
anything in (b) block the app?

*Resolution:* no API of its own and no server change for the first version (five of
five). tRPC + the bearer sign-in the server already ships. The language is
iOS's per-app setting; the landing screen is kept on the device; whether
registration is open, a server version and passkeys are done without. What
the client owes in return: no cookie storage at all (a stored `stoky_device`
breaks the next sign-in), the literal `rememberMe: true`, a `User-Agent` of
`Stoky/<v> (iPhone; iOS <v>)` so the session has a name in "Tus
dispositivos", the token in the Keychain only, `POST /api/auth/sign-out` on
sign-out, and everything stored on the device keyed by server origin + user
id so a second person's sign-in can never drain the first's queue. The four
admin actions the server performs without asking for a password (reset a
member's password, change a role, remove a member, export) sit behind Face ID
or the passcode on the phone.

## D2. Minimum iOS and toolchain

The request says "the latest versions of Swift". Swift 6.4 is current; the
repository pins 6.2 and deploys to iOS 18 on the argument that the kitchen's
old phone matters (§2.3). Options: stay on iOS 18 with the newest toolchain;
raise to iOS 26; raise to the newest. What does each cost in devices and buy
in APIs this app would actually use?

*Resolution:* Swift 6.4, Xcode 27.2, the iOS 27 SDK, **deployment target iOS 26.0**
(four of five; reliability preferred 27). iOS 18 would mean a second, pre-glass
look that no CI simulator can show. iOS 27 alone would drop five iPads that 26
still runs, and the kitchen screen is "an old tablet propped up"
(`DECISIONS.md` in `stoky`). `STATUS.md` says 26 is compiled and 27 is what
the tests run on. Open for the owner: the tablet's model.

## D3. How close to the web, where native and web disagree

§2.11 says "parity of meaning, not of layout: where SwiftUI has a native
idiom, the native idiom wins". The request says "visually as similar as
possible to the web". These pull apart on: the navigation bar and tab bar
(system chrome vs the web's own bottom bar and headers), lists (`List` vs the
web's `ItemRow` cards), buttons and form controls, sheets and dialogs,
typography (system font and Dynamic Type vs the web's scale), Liquid Glass on
iOS 26+. Built with the iOS 27 SDK (required for App Store uploads from April
2027) the Liquid Glass opt-out is ignored, so system bars will be glass
whatever we do; only content we draw ourselves keeps the web's look. Where is
the line?

*Resolution:* the system draws what floats or navigates; the app draws everything
that scrolls, to the web's spec. Settled in round two by the designer
conceding the bars and the platform engineer conceding the content.
**System:** the tab bar (the web's four: Inicio, Compra, Inventario, Tickets,
in that order, `primary` tint, no role filter; Cocina and Configuración are
reached from the avatar, as on the web), the navigation bar with an empty
title (back on the left, avatar on the right of root screens), sheets with an
opaque `card` background, alerts, menus, date pickers, Swift Charts, San
Francisco through text styles so Dynamic Type works, SF Symbols (two bundled
glyphs, receipt and cooking pot, where no symbol matches).
**Ours:** the page header in the content (H1, intro, underline view switch,
actions), `ItemRow` cards (radius 8, border, tint, label over value, the title
underlined in `primary` and no chevron; title and details open the item, the
actions strip never navigates), badges at radius 4, the seven button variants
at radius 6 and 48 pt, boxed fields with the label above and the error in
words, the solid 56 pt primary action, the snackbar, the sync banner.
`ScrollView` + `LazyVStack`, no `List`, no `Form`, no swipe actions (the web's
"no gestures to discover"). Tokens in both themes exactly as `globals.css`,
checked by a script that fails when they differ. Replaces `PLAN.md` §2.11.

## D4. What "clean this repository" covers

Nothing under `App/` has been built by a person: CI reports green on a build
that failed, because the workflow masks `xcodebuild`'s exit code. Options:
keep and repair the existing shell (accounts, setup, design-system skeleton);
or delete `App/` and rebuild it against the packages, which are tested. And
which documents stay: `RESEARCH.md` (252 lines of peer research already
folded into the plan), the phase structure in `PLAN.md`.

*Resolution:* repair, do not start over. Delete the cookie sign-in and everything
that exists for it, Phase 0, the six role-filtered tabs, what nothing calls,
`RESEARCH.md`, and the procedure table in `API_CONTRACT.md` (a copy of the
router; `Procedures.swift` is the living one). Fix both workflows first: each
hides failures. `PLAN.md` shrinks to decisions, the screen list and what is
out; `STATUS.md` stays, short. The accounts file goes: one Keychain item per
server + user and an "active" key, which keeps a development server beside
the real one without a file that can be read as empty while the phone is
locked.

## D5. How anything under `App/` is verified without a Mac

The only compiler for SwiftUI is the macOS runner on GitHub Actions; the
repository is private, so macOS minutes are billed at a multiple. Options:
(a) push the branch and iterate on CI until it builds and its tests pass;
(b) move everything that is not a view (screen state, formatting, projection,
navigation decisions) into packages that test on Linux, so the uncompiled
surface is thin, and still do (a); (c) write it and leave compiling to the
owner. How much logic may live in a view?

*Resolution:* (b) and (a), never (c). Anything that decides what is true is a
function or a model in a package and is tested on Linux; a view holds layout
and bindings. Linux, every push: package tests with honest exit codes, zero
tests is a failure, and a syntax parse of `App/`. macOS (`xcode-27` runner,
Xcode 27.2), pull requests only, after Linux passes, path-filtered, superseded
runs cancelled: build, a smoke test that resolves a real string and colour,
and one test that enqueues, reopens the real file and finds the op. Response
fixtures are captured from the real server's handler by a script, not written
by hand, and a weekly job reruns it against `stoky`'s `master`: hand-written
fixtures passed for 532 commits while the server changed under them.
Screenshots of every screen (light, dark, largest text) on demand, without
baselines: nobody here can otherwise see the app.

## D6. Persistence

§2.4 chose GRDB for the read cache and the write queue, in a
`StokyPersistence` package that does not exist yet. The cache is "payload by
query key"; the queue is two small ordered tables. Options: GRDB as planned;
SQLite through the system library with no dependency; SwiftData; plain files
written atomically. Which is the most reliable for a queue that must survive a
kill mid-drain, with the least code and no dependency we do not need?

*Resolution:* atomically replaced JSON files in `StokyCore`; no GRDB, no third
package (five of five). One directory per server + user: the queue in one
file, each cached read in its own. Protected until first unlock, excluded from
backup. A missing file is empty; an unreadable one never is (locked: do not
drain or write; corrupt: move it aside and say so). A failed save keeps the op
in memory, sends it and warns, as the web does. The save before each send
goes (it rewrote the same bytes); in its place one stamp, saved before an
op's first send, which is the only thing that tells "never sent" from "may
already be applied". Reversed by: a second process (a widget) writing the
queue. `AGENTS.md`'s architecture line changes with this.

## D7. Scope and order of this pass

The web has 33 pages. The plan spreads them over phases 2 to 5 (shell and
accounts, reads, writes with the queue, camera). Options: every view in one
pass, reads and writes together per screen; or reads for everything first,
then writes. And which web views have no place in a native app (`/offline`,
`/start`, `settings/unsaved`), and which need a native part instead of a port
(barcode scanning, receipt capture, sharing, notifications)?

*Resolution:* the web's 33 routes are 27 screens, built in vertical slices with
reads and writes together, Compra first. Gone: `/`, `/offline`,
`/products/[id]/edit` (already a redirect) and `/register` (it works once,
before any account exists). Merged: add + consume (one form, two modes),
`/start` + `settings/screen` (one view, shown once after the first sign-in).
`settings/unsaved` stays: refused changes need somewhere to be read. Same
navigation for every role, the web's gates ported exactly, except that a
queued write is not offered to a role known to be refused. The add and
consume forms go through the queue (the web sends them directly and loses
them on a kill; it should follow). Native in place of a port: VisionKit's
data scanner with the manual field under it, the document camera (it frames
and straightens, so camera shots need no corner step), the share sheet for
export, Swift Charts. Out of this pass, for the owner to know: setting up
two-step and passkeys (links to the web), `reframe` / `readRegion` and corner
framing for library photos, the tablet rail and tables, background refresh,
notifications, widgets, TestFlight.

## D9. Accounts the app cannot sign in today

The server's native sign-in has no second step: an account with two-step
verification or a passkey-only habit cannot get a bearer token (the challenge
rides in a cookie; the owner deferred it on 2026-10-15). Options: refuse with
a plain sentence and point at the web; accept the challenge cookie for the
length of the sign-in only; add a cookie-less second step to the server
first.

*Resolution:* the first version refuses with a sentence that says where to sign in
instead, and keeps showing unsent changes while signed out. Carrying the
challenge cookie is rejected (the server withholds the token from any request
that carried one). What comes next, if the owner says yes, is on the server:
the challenge in a header on the existing endpoints, no new endpoint. Open for
the owner: does any account in the household use two-step.

*Superseded, 2026-12-27:* two accounts will use it, so the refusal would lock them
out. The server gained that header on a branch (`6356ece1`, D156 there; the draft
nogcode/stoky#63) and the app asks for the code. The refusal stays for a server without it
(`PLAN.md` §2.2, §7).

## D10. A write that was applied and whose answer could not be read

Every quantity and price now arrives tagged `["custom","decimal"]`, which the
Swift client does not revive: it throws after the server has applied the
change, the queue calls it transient, and the op blocks the head for ever.
Reviving the tag fixes this instance. The general question stays: what should
the queue do with a 2xx it cannot decode, and with a plain-text or HTML answer
(captive portal, proxy 502) that the web treats as "no answer" and Swift
treats as a verdict?

*Resolution:* the envelope decides, and the queue never decodes a success. A 2xx
whose JSON has `result` is applied: the sender returns nothing and the op
leaves. A tRPC `error` is a verdict, read from `data.httpStatus`. Anything
else, at any status (a portal's 200, a proxy's 502, plain text) is no answer:
the op stays, no strike, longer waits, and after eight in a row the banner
says something other than Stoky is answering. An op first attempted more than
80 days ago goes to a person as "may already be saved" (the server's replay
records last 90; `ISSUES.md` OFFLINE-1 there). The stamp, the gate and the
notice do not exist on the web yet; they are written here to its issue's
specification and are owed there.

## D8. Where screen logic lives

Follows from D5. `AGENTS.md` says nothing below the app imports SwiftUI and
that the write queue is the only store that outlives screens. Screen models
written with `Observation` (available on Linux) could live in `StokyCore` and
be tested there, leaving views as layout. Is that a second long-lived store by
another name, or the right way to make the app testable without a Mac?

*Resolution:* pure functions plus one cached loader in `StokyCore`, tested on Linux;
an `@Observable` model only where a flow has steps (sign-in, scan mode,
receipt review), created by its screen and gone with it. Nothing but the
queue outlives a screen, so the rule in `AGENTS.md` holds.

## For the owner

1. Which model is the kitchen tablet? It decides whether iOS 26 is the right
   floor (D2).
2. Does any account in the household use two-step verification? That account
   cannot sign in to the app until the server gains a cookie-less second step
   (D9). *Answered, 2026-12-27: two will.*
3. An Apple developer account: without a Mac, TestFlight is the practical way
   onto a phone, and only a phone can prove the camera works.
4. Would this repository be public, like `stoky`? Hosted macOS runners are
   free there; private, each run costs about $0.40.
