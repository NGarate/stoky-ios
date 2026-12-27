# What the Stoky server speaks

Read against `stoky` at `c6bbb235` (2026-12-14, `0.2.0-alpha.1`) on
2026-12-27. Every path below is a file in that repository; when this document
and the code disagree, the code is right and this document is the bug.

The only API is **tRPC 11 over HTTP at `/api/trpc`**, with the **superjson**
transformer, authenticated by a **Better Auth session**: a cookie in a
browser, a signed **bearer token** in a native client. There is no REST or
OpenAPI layer and no CORS configuration. Three web features exist only as
Next.js Server Actions, which a native client cannot call (see §7).

---

## 1. Wire format

Route: `src/app/api/trpc/[trpc]/route.ts`, handler
`src/server/http/trpc-handler.ts`. `fetchRequestHandler`, GET and POST
exported, `allowMethodOverride` unset: **queries are GET, mutations are
POST**, no exceptions. Every answer is `Cache-Control: no-store`.

| Call | Request |
|---|---|
| Query | `GET /api/trpc/<router>.<proc>?input=<urlencoded {"json":…,"meta":…}>` — omit `input` when the procedure takes none |
| Mutation | `POST /api/trpc/<router>.<proc>` body `{"json":{…},"meta":{"values":{"<key>":["Date"]}}}` |
| Mutation without input | body `{"json":null,"meta":{"values":["undefined"]}}` (or `{}`). Only `shopping.generateFromLowStock`, whose schema is `z.void()`: `{"json":{}}` and a bare `{"json":null}` are 400 |
| Success | `200 {"result":{"data":{"json":<value>,"meta":{…}}}}` |
| Error | `<httpStatus> {"error":{"json":{"message":"…","code":-32xxx,"data":{"code":"UNAUTHORIZED","httpStatus":401,"path":"auth.me"}}}}` |

Batching (`?batch=1`) is allowed up to 100 calls but this client never uses
it: one request per call, exactly like the web's own offline sender
(`src/lib/offline/sender.ts`). Headers the server acts on: `Authorization`,
`Cookie`, `Content-Type`, `Sec-Fetch-Site`, and at sign-in `User-Agent` (see
§2). `x-trpc-source` is log colour only.

**Refusals that are not tRPC envelopes.** Before tRPC runs, the handler answers
in **plain text**: 403 when `Sec-Fetch-Site` is present and is neither
`same-origin` nor `none` (absent passes, which is a native client's case), 415
when a POST is not `application/json`, 413 when the body exceeds 15 MiB
(`request-guards.ts`, `body-limit.ts`). `Origin` is not checked on tRPC.

**superjson tags that occur** (`src/lib/superjson.ts`)

- **`["custom","decimal"]`** on every quantity and every amount of money in
  outputs. The value is a **JSON string**:
  `{"json":{"quantity":"1.5"},"meta":{"values":{"quantity":[["custom","decimal"]]},"v":1}}`.
  It covers `quantity`, `remaining`, `minStock`, `totalStock`,
  `onListQuantity`, `stock`, `price`, `unitPrice`, `totalAmount`,
  `parsedPrice`, `parsedQuantity`. Trailing zeros are gone. Similarities
  (`matchConfidence`, `similarity`) are plain numbers. **Inputs are plain JSON
  numbers**, untagged.
- `Date` on every Prisma `DateTime` in outputs and on four inputs:
  `expirationDate` of `addStock`/`consumeStock`/`adjustStock`, and
  `purchaseDate` of `receipt.updateDetails`. Sending a date **without** the tag
  is a 400. `auth.session.expires` and `auth.confirmPassword.expiresAt` are
  plain ISO strings.
- `undefined` where a resolver returned no value (`nextCursor` on the last page
  of `product.list` and `getStockHistory`).

**Error codes the app acts on**

| HTTP | tRPC code | Where it comes from |
|---|---|---|
| 400 | BAD_REQUEST | Zod failure (issues JSON in `message`), Prisma P2003, `InvalidInputError`, unconvertible unit, a wrong **re-entered** password |
| 401 | UNAUTHORIZED | no session, or the account was deleted |
| 403 | FORBIDDEN | role lacks the capability, registration closed, `composedByUserId` is another account |
| 404 | NOT_FOUND | row not in this household (cross-tenant ids are 404, never 403) |
| 408 | TIMEOUT | Prisma P2024/P2028/P2034 — busy database |
| 409 | CONFLICT | P2002, stock floor, stale `expectedStock`, referenced row, swept or foreign replay key |
| 412 | PRECONDITION_FAILED | user has no household |
| 413 | — | body over 15 MiB, plain text |
| 429 | TOO_MANY_REQUESTS | rate limit; `Retry-After` header, ≥ 1 s |
| 500 | INTERNAL_SERVER_ERROR | message rewritten to "Something went wrong on the server." |
| 502 | BAD_GATEWAY | Open Food Facts failed, or the server's image thread did |
| 503 | SERVICE_UNAVAILABLE | Valkey down: the limiter fails closed, no `Retry-After` |

Error messages are **English transport strings** the screens map to
catalogue keys (e.g. "Not enough stock available", "Batch quantity needs
confirmation", "Stock changed; refresh before adjusting"). Never shown raw.

## 2. Authentication (as the server is today)

`src/lib/auth/instance.ts`: **Better Auth 1.7.12**, email and password,
Argon2id, with sessions as **rows in the database** read on every request. Its
sign-up endpoint is off; accounts come from `auth.register` and
`household.addMember`. Two-step verification (TOTP) and passkeys exist.

**Sign-in for a native client.** The server's `SECURITY.md` (*Authentication*)
writes this contract for this app; `src/__tests__/integration/bearer.test.ts`
there holds it.

1. **Keep no cookies** (`httpShouldSetCookies = false`). The token is handed
   only to a request that carried none, and a request with a cookie and no
   trusted `Origin` is refused with 403. Mind that a call with neither cookie
   nor bearer outside `/api/auth/` (`/api/health`, `auth.register`) is answered
   with a `Set-Cookie: stoky_device` (`src/proxy.ts`).
2. `POST /api/auth/sign-in/email`, `Content-Type: application/json`,
   `{"email","password","rememberMe":true}`. No `Origin` needed. `rememberMe`
   must be the literal `true`; anything else is a fifteen-minute browser session.
3. Read the **`set-auth-token` response header**: `<token>.<signature>`,
   possibly percent-encoded. It is never in the body. Keep it in the Keychain.
4. Send `Authorization: Bearer <that value>` on every request, tRPC and
   `/api/auth/*` alike. An unsigned or badly signed token reads as no session.
5. Sign out with `POST /api/auth/sign-out`, the header, `Content-Type:
   application/json`, body `{}`. That deletes the row.

A 401 from tRPC, or `null` from `GET /api/auth/get-session`, means the session
has ended. There is no refresh token and nothing to refresh: the token does not
change while the session lives.

**Two-step verification is not supported on native clients** (deferred by the
owner, 2026-10-15). Such an account gets `twoFactorRedirect` in the body and
no token, because the challenge is a cookie. It signs in on the web only.

**Lifetimes** (`src/lib/auth/session-policy.ts`)

| Session | Idle | Cap from sign-in | What slides it |
|---|---|---|---|
| remembered (`rememberMe: true`, the native case) | 90 days | 365 days | any tRPC call, at most once a day |
| browser | 15 min | 24 h | `auth.session` only |

An account holds **10 sessions**; the next sign-in ends the least recently
used. Signing in while presenting an old bearer ends that session. Revocation
is deletion of the row, effective on the next request: `auth.endSessions`,
`household.endMemberSessions`, `household.endHouseholdSessions`, a password
change or reset, removal of the member. Rotating `STOKY_SECRET` ends every
native session. `auth.changePassword` over bearer ends the caller's own session
too, so the app signs in again with the new password.

**Refusals of sign-in**, JSON `{code,message}`: 401 `INVALID_EMAIL_OR_PASSWORD`,
429 `RATE_LIMITED` (address) or `ACCOUNT_RATE_LIMITED` (account) with
`Retry-After`, 503 `AUTH_UNAVAILABLE`, 400 `INVALID_REQUEST`, 403
`INVALID_ORIGIN` / `MISSING_OR_NULL_ORIGIN` (only beside a cookie). Auth bodies
are capped at 64 KiB. Any `/api/auth` path outside the 17 allowed in
`src/server/http/auth-handler.ts` is a plain-text 404; the old Auth.js paths
(`/csrf`, `/callback/credentials`, `/session`, `/signout`) are among them.

**Cookie names**, for reference only: `stoky.session_token`,
`stoky.dont_remember` and the two-step challenge, each `__Secure-` prefixed when
the first `STOKY_URLS` entry is https, plus `stoky_device`. There is no CSRF
cookie or token.

**Device names.** `auth.listSessions` names a session from the `User-Agent` sent
at sign-in (`src/lib/auth/device-label.ts`): `Stoky/` reads as "Stoky", and
`iPhone` or `iPad` gives the system. `Stoky-iOS` matches neither.

**Rate limits** (`src/lib/rate-limit.ts`, Valkey, fixed window, fail closed,
defaults an operator can change by environment variable)

| Limit | Budget |
|---|---|
| sign-in | 5/15 min per address (IPv6 by /64) and 10/15 min per account |
| register | 3/h per address |
| receipt upload and reframe | 30/h per user |
| `receipt.readRegion` | 120/h per user |
| Open Food Facts lookups | 60/h per user; skipped, not refused, when Valkey is down |
| `addMember` and `resetMemberPassword` | 20/h per admin, shared |
| re-entered password | 5/15 min per session, 20/15 min per account |

The address is the peer's, or what `X-Forwarded-For` says when the peer is in
`STOKY_TRUSTED_PROXIES`; with that unset behind a proxy, everybody shares one
address budget.

`/api/health` (GET, unauthenticated, `no-store`) returns `{status:"ok"|"degraded"}`
with 200/503 and **no version or capabilities**, deliberately. It is the only
probe a setup screen has.

## 3. Procedure tiers

`src/server/trpc/trpc.ts`

| Tier | Needs |
|---|---|
| public | nothing |
| protected (Pr) | a session |
| household (H) | a session whose user has a household; membership and role re-read from the DB on every call (412 without one) |
| write (W) | H and role OWNER, ADMIN or MEMBER |
| admin (A) | H and role OWNER or ADMIN |

**KITCHEN** can call every H procedure and nothing W or A. Note the three
mutations deliberately left at H so the kitchen screen works:
`inventory.consumeStock`, `shopping.create`, `shopping.addItem`. One query is
W: `receipt.getImage`.

## 4. Procedures

73 of them. Schemas live in `src/lib/validations/`. Q = query, M = mutation.
Tier in brackets.

**auth** — `register` M [public] `{email,name,password,householdName}`, all
required → `{success,user:{id,email,name}}`; the caller becomes OWNER of the
installation's one household and still has to sign in. Refused with 403 unless
`STOKY_REGISTRATION` is `first-user` (the default) and no account exists ·
`me` Q [Pr] → `{id,email,name,locale,snackbarDuration,role,household,twoFactorEnabled,passkeyOrigin}` ·
`session` Q [public] → `{expires,kind: idle|cap}`|null ·
`setSnackbarDuration` M [Pr] `default|long|forever` ·
`listSessions` Q [Pr] → `[{id,device:{browser,os},screen,signedInAt,lastUsedAt,expiresAt,remembered,current}]` ·
`endSessions` M [Pr] `{currentPassword,scope: one|others|all,sessionId?}` (`sessionId` with `one`) → `{ended,includedCurrent}` ·
`changePassword` M [Pr] `{currentPassword,newPassword}` → `{success}` ·
`confirmPassword` M [Pr] `{currentPassword}` → `{expiresAt}` (five minutes, for one passkey change).

A **new** password is 12–128 characters, not a common one, and does not contain
the person's name or the local part of their address.

**household** — `current` Q [Pr] → `{household:{id,name,tabName,appName}|null, role}` ·
`update` M [A] `{name,tabName?,appName?}` · `members` Q [A] → `[{id,name,email,role,twoFactorEnabled}]` ·
`addMember` M [A] `{name,email,password,role: MEMBER|KITCHEN}` (409 on
duplicate) · `updateRole` M [A] `{userId,role}` · `removeMember` M [A]
`{userId}` (**deletes the account**; never your own) · `memberSessions` Q [A]
`{userId}` · `endMemberSessions` M [A] `{userId,sessionId?}` ·
`endHouseholdSessions` M [A, OWNER only] `{currentPassword}` ·
`resetMemberPassword` M [A] `{userId,newPassword}` · `removeMemberTwoFactor` M [A]
`{userId,currentPassword}`. There is no way to create or join a second
household, and there are no invitations.

**product** — `list` Q [H] `{cursor?,limit≤100=20,search?}` → `{products:[…+totalStock+_count], nextCursor}`
(by name; `search` is part of the name or an exact barcode; cursor = id of the
next page's first row) · `getById` Q [H] (with stock entries, the last 5
prices and `totalStock`) · `getByBarcode` Q [H] `barcode /^\d{6,14}$/` →
product+totalStock|null · `suggestions` Q [H] → `{brands,categories,units}` ·
`create` M [W] `{name,barcode?,brand?,category?,defaultUnit="unit",minStock?}`
(dozens stored as "unidad") · `update` M [W] (`null` clears `barcode`, `brand`,
`category`, `minStock`; changing `defaultUnit` converts stock, prices and list
rows, or is a 400) · `delete` M [A] (409 if referenced) · `scanBarcode` M [W]
→ `{product+totalStock|null, source: local|open_food_facts|not_found}` (creates
from OFF) · `resolveScan` M [W] barcode + replayable →
`{product, source: local|open_food_facts}`, no `totalStock`; **404 "Barcode not
found"** when OFF has nothing. Both scans are 429 when the lookup budget is
spent.

**location** — `list` Q [H] (with parent, children, `_count`) · `getTree` Q [H]
(nested `children`) · `create`/`update`/`delete` M [A] (409 with children or stock).

**inventory** — `getStockOverview` Q [H] `{locationId?,category?,search?,lowStock?,needsRestock?,sort name|stock,direction,page 1–10000,limit≤100}`
**offset paging** → `{products:[{id,name,category,defaultUnit,minStock,totalStock,onListQuantity,isLowStock}],total,page,pageCount}` ·
`addStock` M [W] `{productId,quantity>0,unit,expirationDate?,locationId?,note?,price?,storeId?}`+replayable → StockEntry;
`price` is the total paid and is recorded only beside a `storeId` ·
`consumeStock` M [**H**] `{…,batchId?,consumeFromLocationId?}`+replayable → **array of StockEntry**, one per
batch drawn from, soonest to expire first; 409 "Not enough stock available" / "Batch quantity needs confirmation" ·
`adjustStock` M [W] `{productId,quantity≠0 signed,unit,reason,expectedStock?}` → **array of StockEntry**; 409 when `expectedStock` is stale or the result would be below zero; **not replayable** ·
`getStockHistory` Q [H] `{productId,cursor?,limit}` → `{entries,nextCursor}` ·
`getExpiringItems` Q [H] `{days=7,locationId?}` → batches with `quantity` = what is left of it, `product`, `location`, `daysUntilExpiry`, `isExpiringSoon` (≤ 3 days); whole calendar days, today being Europe/Madrid's ·
`getExpiredItems` Q [H] `{locationId?}` → the same with `daysExpired`. Its input object is **required**: send `{}`.

**receipt** — see §5. `upload` M [W] · `reframe` M [W] · `getStatus` Q [H] ·
`getImage` Q [**W**] · `getReceiptWithItems` Q [H] · `confirmItem` M [W] ·
`updateItem` M [W] · `removeItem` M [W] · `readRegion` M [W] · `addItem` M [W] ·
`updateDetails` M [W] · `confirmAll` M [W] (≤ 500 items) · `applyReceipt` M [W] ·
`getAppliedSummary` Q [H] · `list` Q [H] `{status?,limit,cursor?}` →
`{items,nextCursor|null}` (cursor = last id, `skip: 1`).

**store** — `list` Q [H] `{search?,limit≤100=20}` no cursor · `create`/`update`/`delete` M [A]
(409 with prices or receipts).

**price** — `getHistory` Q [H] `{productId,storeId?,days=90}` ·
`getLatestPrices` Q [H] `{productId}` (one per store) · `getProductPrices` Q [H]
`{search?,limit=50}` (products with their latest price). Rows carry `store` and
`unitPrice`, restated in the product's unit; one that cannot be converted is
left out. Nothing records a price on its own: `addStock` and receipts do.

**shopping** — `list` Q [H] `{includeCompleted=false}` (empty lists included) ·
`getById` Q [H] (items also carry `store`) · `create` M [**H**] ·
`delete` M [W] · `addItem` M [**H**] `{shoppingListId,productId,quantity=1,unit?,storeId?}`+replayable ·
`updateItem` M [W] `{id,isChecked?,quantity?,quantityUnit?,storeId?}`+replayable —
**`quantityUnit` is required whenever `quantity` is sent**, and is `null` for an
item without a unit; 409 when it no longer matches; `storeId: null` clears the
store · `removeItem` M [W] `{id}`+replayable → `{success}` ·
`generateFromLowStock` M [W], no input · `getBuyList` Q [H] → flat rows
`{id,name,quantity,unit,isChecked,productId,listId,listName,stock,minStock}` ·
`getAutoList` Q [H] → list|null.

**data** — `exportHousehold` Q [A] full JSON export (`formatVersion: 1`, images
by path only). There is no import.

Bounds (`validations/bounds.ts`, `amounts.ts`): page size ≤ 100, quantity and
price > 0 and ≤ 1 000 000 (`minStock` may be 0), quantities rounded to 3 decimals and money to 2,
name ≤ 200, note ≤ 1000, unit ≤ 32, barcode ≤ 64, search ≤ 100 chars, days ≤ 3650,
receipt lines ≤ 500.

### Idempotency

`replayable = {idempotencyKey: uuid, composedByUserId: cuid}` is **required**
on six procedures: `inventory.addStock`, `inventory.consumeStock`,
`shopping.addItem`, `shopping.updateItem`, `shopping.removeItem`,
`product.resolveScan`. `src/server/trpc/replay.ts`:

- `composedByUserId` ≠ session user → 403.
- The replay row and the effect are written in one transaction.
- Same key + same canonical body → the rows the first call wrote, **re-read as
  they are now**; 404 if one was deleted since.
- Same key + different body → 400 "This key was already used for a different change".
- Other household → 409. Busy DB → 408.
- Keys are per user and kept **90 days**. A resend after its record was swept
  **applies again** (the server's ISSUES OFFLINE-1, open): only a client that
  stops resending a possibly applied change older than that closes it.

The web mints a fresh key per tap even online. So does this app.

## 5. Receipts

`receipt.upload`: **base64 inside JSON**,
`{fileBase64, mimeType, storeId? | storeName?, quad?}`. `storeName` finds or
creates the store; `quad` is the ticket's four corners as `[x,y]` fractions of
the image. Checks in order: rate limit 30/h → store ownership → MIME ∈
{image/jpeg, image/png, image/webp, image/heic, image/heif} → decoded ≤ 10 MiB
→ magic bytes → re-encode to JPEG with `Bun.Image` (EXIF stripped, ≤ 50 Mpx,
≤ 10 MiB again) → saved under `uploads/receipts/<householdId>/<uuid>.jpg`.
Returns the Receipt row with status UPLOADING.

The request body is capped at 15 MiB and one over it is a clean **413**, in
plain text. Base64 inflates by a third, so the 10 MiB image limit is reached
first, and the app should aim far lower.

OCR is `tesseract.js` **in-process**, a pool of `OCR_WORKERS` (3) with a
two-minute limit per reading, fire-and-forget after the response. **No push, no
webhook: poll `getStatus`** → `{id,status,progress:{total,processed}}` and
nothing else, until `status` leaves UPLOADING/PROCESSING/PARSED. Status machine
`UPLOADING → PROCESSING → PARSED → NEEDS_REVIEW | CONFIRMED → APPLIED`, FAILED from
the middle; a server restart fails whatever was in flight. CONFIRMED straight
away when every line auto-matched (similarity ≥ 0.7). `getReceiptWithItems`
returns `candidates: [{productId,name,similarity}]` for PENDING and
AUTO_MATCHED lines, empty for the rest.

`getReceiptWithItems` → `{id,status,storeId,store:{id,name},purchaseDate,totalAmount,createdAt,ticketQuad,printedArticles,items}`;
`list` rows are the same header plus `_count.items`. The OCR dump is not sent.

Reviewing, in NEEDS_REVIEW or CONFIRMED:

- `confirmItem` `{receiptItemId, action}` and `confirmAll` `{receiptId, items}`
  take `action: MATCH{productId} | CREATE{customName} | SKIP`. `confirmAll`
  moves the receipt to CONFIRMED; `confirmItem` does not.
- `updateItem` `{receiptItemId,name,price?,quantity}` · `removeItem` `{receiptItemId}`.

And also from FAILED, so a receipt that would not read can be typed in:

- `addItem` `{receiptId,name,price?,quantity}` → `{id}`, moves it to NEEDS_REVIEW.
- `updateDetails` `{receiptId,storeId? | storeName?,purchaseDate|null,totalAmount|null}`.
  The last two keys are required; leaving out the store clears it.
- `reframe` `{receiptId,quad}` deletes the lines and reads again; it spends the
  upload budget.

`readRegion` `{receiptId,quad}` → `{text,line:{name,price?,quantity}|null}` reads
one framed area and writes nothing.

`applyReceipt` needs CONFIRMED, writes a PURCHASE StockEntry per matched line
(no location) and a PriceRecord per priced line when the receipt has a store.

**The image is served back by `receipt.getImage`** `{receiptId}`, as a
`data:image/jpeg;base64,…` string, to W roles only. A KITCHEN device cannot
read it.

## 6. Offline semantics the app mirrors

`src/lib/offline/*` and `docs/DECISIONS.md` OFFLINE, CLIENT-STATE. Ported to
`StokyCore/Offline`:

- Queueable paths: exactly the six replayable mutations. `MAX_PENDING` 200.
- Op = `{id (= idempotency key, UUID v4), path, input (no envelope), householdId, label, createdAt, attempts, hold}`.
  Entity ids are **always server cuids**; an offline add is projected with
  the op id as a temporary id until the drain returns the real one. An op
  composed before the household was known is stamped with the first one learnt.
- Drain: strictly in order, one at a time, persisted before every send, stops
  at a held head (undo window: cancel, never compensate), stops on 401 keeping
  everything, invalidates reads once per drain that sent something. 15 s per
  request.
- Classify (`classify.ts`): no tRPC status → transient (not a strike), and that
  includes a plain-text or HTML answer; 401 → auth; 429 or 404 on `resolveScan`
  → review; ≥ 500, 408, 425, 429 → transient; 409 on `consumeStock` → reconcile;
  else permanent. `MAX_ATTEMPTS` 8 server responses.
- Backoff: full jitter, `random × min(30 s, 2^n s)`, where `n` is the op's
  attempts plus the unanswered sends in a row. The web does not read
  `Retry-After`.
- Retry puts a failed op back **in the order it was made**, same id. A
  `shopping.updateItem` that lands drops an older failed one for the same item
  whose fields it all covers.
- Conflicts: "allow and reconcile, never discard". Adds always merge. A refused
  consume becomes a person's `adjustStock` with `expectedStock`. KITCHEN
  cannot reconcile. An unknown barcode scanned offline opens a prefilled
  create form.
- Reads the web persists for 24 h (`persist.ts`): `shopping.getBuyList|getById|list`,
  `inventory.getStockOverview|getExpiringItems|getExpiredItems`, `product.list`.

## 7. What a native client cannot reach today

| Feature | Web path | Native alternative |
|---|---|---|
| Locale preference | Server Action `setLocalePreference` | none; `auth.me.locale` is readable. The app uses the device locale |
| Screen choice (dashboard / shopping / kitchen) | Server Action `chooseScreen` keyed on the `stoky_device` cookie | store the choice on the device |
| Sign-out | Server Action `signOutAction` | `POST /api/auth/sign-out` |
| Whether registration is open | decided while rendering `/register` | call `auth.register` and read the 403 |
| Signing in with two-step verification | challenge cookie on `/login` | none; the web only |
| Signing in with a passkey | challenge cookie on `/login` | none; the server publishes no associated-domains file |
| OCR completion | — | poll `getStatus` |
| Server version / capabilities | — | none |

## 8. Data model essentials

`prisma/schema.prisma`. **One household per installation**, and membership is
a column on `User` (`householdId`, `role`), no join table. `StockEntry` is a
ledger of signed quantities (`PURCHASE|CONSUME|ADJUST`) that is only ever added
to, except for one column: an entry that brought stock in is a batch and carries
its balance in `remaining`, which withdrawals draw down (`null` on the
withdrawals themselves, which name their `batchId`). Total stock is a sum of
`quantity`. Quantities are `Decimal(12,3)` and money `Decimal(12,2)`.

Units are free strings; only `unidad(es)/ud(s)/unit(s)` (1) and
`docena(s)/dozen(s)` (12) convert (`src/lib/inventory/units.ts`), ignoring case
and surrounding space. For a stock movement anything else must equal the
product's `defaultUnit` or the call is a 400; a shopping item keeps it as
written. Product barcode is unique per household. `openFoodFactsData` is the raw
OFF payload the web rates client-side (`src/lib/rating.ts`, ported to
`StokyCore.Rating`).

Tenancy is enforced per resolver from the session's household, never from
input. Cross-household ids are 404.

## 9. Deployment facts that shape connection

`deploy/docker-compose.yml`: the app serves **plain HTTP on one port** (3000,
`STOKY_BIND`/`STOKY_PORT`) and TLS belongs to the operator's own reverse proxy.
No proxy ships with it, so nothing in the bundle redirects HTTP to HTTPS; the
app itself sends HSTS. `STOKY_URLS` is `https://${DOMAIN}`: it names the cookies'
`Secure` flag and the trusted origins, neither of which a bearer client meets,
so a LAN or Tailscale address that reaches the port works for this app too.
`STOKY_TRUSTED_PROXIES` decides whose `X-Forwarded-*` count and is empty until
the operator sets it.
