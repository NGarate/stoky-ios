# Stoky for iOS: the plan

This document owns *what is being built, the decisions it rests on, and what is out*.
What the server speaks is in [`API_CONTRACT.md`](API_CONTRACT.md); what has been
measured is in [`STATUS.md`](STATUS.md). "The web" is the `stoky` repository, which
stays the source of truth for product behaviour.

## 1. What this is

A native iOS app, in Swift, for a household that runs its own Stoky server: the web's
product, Spanish first and English second, EUR by default. It looks as much like the web
as iOS allows, works without a signal under the web's own rules, and has no server of
its own: a self-hosted product whose mobile client phones home is not self-hosted.

## 2. Decisions

**2.1 The server's own API, with nothing added.** A hand-written client speaks tRPC 11
and superjson, one request per call. A REST or OpenAPI façade lost: it is a second
contract to authorise, limit and test for 73 procedures. No maintained generator exists
for Swift. Done without: the language is iOS's per-app setting, the starting screen is
kept on the device, and nobody asks for the server's version, passkeys or whether
registration is open. The cost, a changed shape that fails only at run time, is what the
captured contracts (§5) are for.

**2.2 Sign-in with the server's bearer token.** It lasts 90 idle days, a year at most.
It is kept only in the Keychain, and the app stores no cookie of any kind: a stored
`stoky_device` breaks the next sign-in. Redirects are followed only within the origin,
the session names itself `Stoky/<v> (iPhone; iOS <v>)` for "Tus dispositivos", and
signing out ends it on the server. **An account with two-step verification is asked for
its code**, from the authenticator or a backup one, when the server hands the challenge in
a header (§7); the challenge stays in memory and goes with the step. A server that does
not is refused with a sentence that points to the web. Carrying the challenge cookie by
hand lost because the server withholds the token from a request that had a cookie; a
hand-off to the browser lost because it needs a page, a code store and an exchange
endpoint there. A session that ends keeps its unsent changes on the device, in view. **Face ID or the
passcode** stands before the four actions the server performs without a password:
setting a member's password, changing a role, removing a member, exporting.

**2.3 Swift 6.4, Xcode 27.2, the iOS 27 SDK, deployment target iOS 26.0.** iOS 18 would
mean a second look, from before Liquid Glass, that the CI image has no simulator to
show. iOS 27 would drop five iPads that 26 still runs, and the kitchen screen is an old
tablet (`DECISIONS.md` SCREENS there). A cross-platform framework lost: the web already
serves every other device.

**2.4 Files, not a database.** The queue is one JSON file and each kept read is another,
replaced atomically, in a directory per server and user, so one person's sign-in never
sends what another left. They are protected until the first unlock and excluded from
backup. A missing file is empty; an unreadable queue never is: locked, nothing is sent
or written; damaged, it is copied aside, what can be read is kept, and the banner says
so. A failed save keeps the change in memory, sends it and warns. GRDB, the usual choice
of comparable apps, lost because at most 200 small changes are always read whole and
nothing asks for SQL. A second process writing the queue, such as a widget, would
reverse this. Accounts are Keychain items, one per server and user, beside the name of
the open one: a development server can sit next to the real one without a list in a
file, which would read as empty while the phone is locked.

**2.5 One address, the system's trust, plain HTTP only at home.** The address is checked
against `/api/health`. A household with its own certificate authority installs the root
on the phone, and the error says so; a "trust this certificate" switch lost because it
turns validation off. Plain HTTP is allowed only for the local network, because it
carries a 90-day token in clear.

**2.6 Offline is the web's design, and the envelope decides.** `StokyCore/Offline` ports
`DECISIONS.md` OFFLINE and CLIENT-STATE there. The queue never decodes a success: JSON
with a `result` is applied; a tRPC `error` is a verdict, read from `data.httpStatus`;
anything else, at any status, is no answer, so the change stays without a strike and the
waits grow. Decoding the answer lost because one that could not be read would block the
queue for ever; trusting the status lost because a captive portal answers 200. After
eight foreign answers in a row the banner says something other than Stoky is answering.
A change is stamped on disk before its first send, which alone tells "never sent" from
"may already be applied"; one first sent over 80 days ago goes to a person, since the
server remembers what it applied for 90. Counting from its creation lost: it would stop
changes that never left the phone.

**2.7 The system draws what floats or navigates; the app draws what scrolls.** The
system's: the tab bar (Inicio, Compra, Inventario, Tickets), the navigation bar with an
empty title, sheets on an opaque `card`, alerts, menus, date pickers, charts, San
Francisco through text styles, SF Symbols with two bundled glyphs. The app's, to the
web's spec: the page header, `ItemRow`, badges, buttons, boxed fields, the primary
action, the snackbar, the sync banner, every colour token in both themes. Bars drawn by
the app lost: the SDK ignores the opt-out from glass, and hiding the system's risks the
edge swipe. `List` and `Form` lost: restyling them costs more than a `LazyVStack` of a
hundred rows at most. Swipe actions lost to the web's "no gestures to discover", and
Arial to one typeface with the bars.

**2.8 What decides is in a package; a view holds layout.** Pure functions and one cached
loader in `StokyCore`, tested on Linux; an `@Observable` model only where a flow has
steps (signing in, scanning, reviewing a receipt), gone with its screen. A model per
screen lost as ceremony; logic in views lost because only the macOS job could
test it.

**2.9 Whole screens at a time, the same for every role.** Each has its reads and its
writes, Compra first; reads for everything first lost because each screen would be
reworked for its unsent changes. The web's gates are ported exactly, with one exception:
a queued write is not offered to a role known to be refused, since it would be accepted
here and fail later. Adding and consuming go through the queue; the web sends those
forms directly and loses them if it is closed. Other writes go directly and are never
repeated without asking.

**2.10 One owner for each fact.** Strings, colours and response fixtures are generated
from `stoky` by `scripts/`; hand-written fixtures passed for 532 server commits while
the server changed. The Xcode project comes from `project.yml`, so its diff can be read,
and changed without Xcode. What nothing calls is deleted and no document copies the router.
Starting `App/` again lost to repairing it, because the packages under it were sound.

## 3. Architecture

`App` → `StokyCore` → `StokyAPI`, with no third-party dependency. The first is views,
the second rules, the third the wire.

- **What outlives a screen belongs to an account.** `Accounts` lists who is signed in on
  this device; each `AccountSession` lasts as long as its account does and owns the
  write queue, the read cache and the notices. The queue is the one long-lived store:
  only it holds what the server does not have.
- **A read** goes through a `Loader`: what the device last saw at once, a new request
  when that is over 30 seconds old, and unsent changes folded onto it. Seven reads stay
  on disk for 24 hours; the rest are in memory.
- **A write** is saved before the tap returns, held while it can be undone, then sent:
  at launch, on return, when the network comes back, after a change, and in the seconds
  iOS gives an app that is left.

## 4. Screens

The web's 33 routes are 27 screens.

| Section | Screens |
|---|---|
| Before the tabs | sign-in, with the server's address |
| Inicio | dashboard, kitchen |
| Compra | buy list, lists, one list, prices, one product's prices |
| Inventario | stock, products, one product, new product, recount, history, scan, add or consume |
| Tickets | receipts, upload, review, applied |
| Configuración | hub, people, locations, stores, security, unsaved changes, starting screen |

Gone: `/` (the app decides at launch), `/offline` (a service worker's page),
`/products/[id]/edit` (a redirect) and `/register` (it works once, before any account
exists). Merged: adding and consuming, one form with two modes; `/start` and
`/settings/screen`, one view asked once after the first sign-in. Unsaved changes stays,
because a refused change needs somewhere to be read.

Native in place of a port: VisionKit's data scanner with the manual field under it; the
document camera, which frames and straightens, so a camera shot needs no corner step;
the share sheet for export; Swift Charts. **Receipts** go as JPEG with a long edge of
4000 px at most, the server's own cap, because less costs a long receipt its lines;
nothing signals that reading has ended, so `getStatus` is polled.

## 5. How it is verified

- **Linux, every push:** both packages' tests and a syntax parse of `App/`.
- **macOS, pull requests that touch the app, after Linux:** Xcode builds it and tests
  what only the bundle can show: a real string, every colour and symbol.
- **Captured contracts:** `contracts/` is what `stoky`'s own handler answered, and the
  packages must read all of it. **Weekly,** a job captures again from `master` there and
  fails when a shape differs. What comes from a branch not merged there is listed in
  `contracts/UNMERGED` with its commit, and its absence from `master` is not a failure.
- **Screenshots of every screen** (light, dark, largest text), by that same job, without
  baselines: nobody here can otherwise see the app.
- **A real phone** for the camera, the Keychain, file protection and VoiceOver. No
  runner shows those, so none is called done from CI.

## 6. Out of this pass

- Setting up two-step verification and passkeys, and signing in with a passkey: links to
  the web.
- `reframe`, `readRegion`, and corner framing for photographs from the library.
- The tablet's rail and tables: an iPad gets the same column, width-capped.
- Background refresh, notifications and widgets. Remote push needs the publisher's key
  and so a relay, which is a server (§1).
- TestFlight and the App Store, where review asks an app behind a sign-in for a demo
  (guideline 2.1(a)).

## 7. What the web owes back

**The second step of a sign-in without cookies** (D156 there): written on the branch
`feat/native-second-step-2026-12-27` (`fa7e3c03`), and on 2026-12-27 neither merged nor
deployed. Until it is, an account with two-step verification cannot sign in here.

Rules that exist here first: the first-attempt stamp and the 80-day gate (`ISSUES.md`
OFFLINE-1 there), the state for something other than Stoky answering, and the add and
consume forms through the queue. And a gap on the server:
`household.resetMemberPassword`, `household.updateRole`, `household.removeMember` and
`data.exportHousehold` ask for no password. Face ID protects this app, not the API.

## 8. Open questions for the owner

Answered on 2026-12-27: iOS 26 is the floor; two accounts will use two-step
verification, so the app asks for the code (§2.2, §7); the repository is public, like
`stoky`; an Apple developer account does not exist yet and will be created.

1. **Bundle identifier, team, store name.** `es.accn.stoky` and "Stoky" are in use; no
   team is set until the developer account exists, and the name has not been checked in
   the App Store. Without a Mac, TestFlight is the practical way onto a phone, and only
   a phone can prove that the camera works.
2. **Licence.** `stoky` is ISC; this repository is public and has no licence file.
