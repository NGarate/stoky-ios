# What the Stoky server speaks

Measured against `stoky` at `9213aba` (2026-10-06). Every path below is a file
in that repository; when this document and the code disagree, the code is
right and this document is the bug.

The only API is **tRPC 11 over HTTP at `/api/trpc`**, with the **superjson**
transformer, authenticated by an **Auth.js v5 session cookie**. There is no
REST or OpenAPI layer, no bearer token, no CORS configuration, and no route
that serves an uploaded image back. Three web features exist only as Next.js
Server Actions, which a native client cannot call (see §7).

---

## 1. Wire format

Route: `src/app/api/trpc/[trpc]/route.ts`. `fetchRequestHandler`, GET and
POST exported, `allowMethodOverride` unset: **queries are GET, mutations are
POST**, no exceptions.

| Call | Request |
|---|---|
| Query | `GET /api/trpc/<router>.<proc>?input=<urlencoded {"json":…,"meta":…}>` — omit `input` when the procedure takes none |
| Mutation | `POST /api/trpc/<router>.<proc>` body `{"json":{…},"meta":{"values":{"<key>":["Date"]}}}` |
| Success | `200 {"result":{"data":{"json":<value>,"meta":{…}}}}` |
| Error | `<httpStatus> {"error":{"json":{"message":"…","code":-32xxx,"data":{"code":"UNAUTHORIZED","httpStatus":401,"path":"auth.me"}}}}` |

Batching (`?batch=1`) is allowed but this client never uses it: one request
per call, exactly like the web's own offline sender
(`src/lib/offline/sender.ts`). Headers the server reads: `Cookie` and
`Content-Type`. `x-trpc-source` is log colour only.

**superjson tags that occur.** `Date` on every Prisma `DateTime` in outputs and
on four inputs (`expirationDate` of `addStock`/`consumeStock`/`adjustStock`,
`purchaseDate` of `receipt.upload`); `undefined` where a resolver deleted a key
(`product.list` blanks `stockEntries`). Sending a date **without** the tag is a
`400 Expected date, received string`. `StokyAPI.SuperJSON` refuses any other
tag rather than decode it wrong.

**Error codes the app acts on**

| HTTP | tRPC code | Where it comes from |
|---|---|---|
| 400 | BAD_REQUEST | Zod failure (issues JSON in `message`), Prisma P2003, `InvalidInputError` |
| 401 | UNAUTHORIZED | no session, account deleted, `composedByUserId` mismatch is 403 |
| 403 | FORBIDDEN | role lacks the capability |
| 404 | NOT_FOUND | row not in this household (cross-tenant ids are 404, never 403) |
| 408 | TIMEOUT | Prisma P2024/P2028/P2034 — busy database |
| 409 | CONFLICT | P2002, stock floor, replay key reused with a different body |
| 412 | PRECONDITION_FAILED | user has no household |
| 429 | TOO_MANY_REQUESTS | rate limit; `Retry-After` header, ≥ 1 s |
| 500 | INTERNAL_SERVER_ERROR | message rewritten to "Something went wrong on the server." |
| 502 | BAD_GATEWAY | Open Food Facts unreachable |
| 503 | — | Valkey down: the limiter fails closed, no `Retry-After` |

Error messages are **English transport strings** the screens map to
catalogue keys (e.g. "Not enough stock available", "Batch quantity needs
confirmation", "Stock changed; refresh before adjusting"). Never shown raw.

## 2. Authentication (as the server is today)

`src/lib/auth.ts`: Credentials provider only, Argon2id, `session.strategy:
"jwt"`, **15-minute sliding expiry** (`maxAge` 900 s, `updateAge` 300 s),
`trustHost: true`, default Auth.js cookie names:

| Cookie | over https | over http |
|---|---|---|
| session | `__Secure-authjs.session-token` | `authjs.session-token` |
| CSRF | `__Host-authjs.csrf-token` | `authjs.csrf-token` |

The token is an encrypted JWE: opaque, carries `sub`, `householdId`, `role`.
Revocation: `User.sessionsValidFrom` invalidates every token issued before it
(`auth.revokeMySessions`, `household.revokeMemberSessions`).

**Sign-in, as `next-auth/react` does it**

1. `GET /api/auth/csrf` → `{csrfToken}` + CSRF cookie.
2. `POST /api/auth/callback/credentials`, `application/x-www-form-urlencoded`:
   `email`, `password`, `csrfToken`, `callbackUrl`. Header
   `X-Auth-Return-Redirect: 1` turns the 302 into JSON `{url}`.
   Failure → `url` ends in `/login?error=CredentialsSignin&code=<credentials|rate_limited|auth_unavailable>`.
   **Sign-in never returns 429 or `Retry-After`.**
3. `GET /api/auth/session` → `{user:{id,email,name,…},expires}` or `null`.
   **This is the only call that slides the expiry.** tRPC calls do not.

Rate limits (`src/lib/rate-limit.ts`, Valkey, fixed window, fail closed):
login 5/15 min per IP and 10/15 min per account (SHA-256 of the email),
register 3/h per IP, receipt upload 30/h per user. IP is the last
`X-Forwarded-For` hop.

Sign-out: `POST /api/auth/signout` with `csrfToken`. `auth.logout` is a no-op.

`/api/health` (GET, unauthenticated, `no-store`) returns `{status:"ok"|"degraded"}`
with 200/503 and **no version**. It is the only probe a setup screen has.

**There is no token, API key or refresh mechanism.** `docs/PLAN.md` Phase 0
proposes one; until then the app signs in with the cookie flow and re-signs
in silently from the Keychain when a call answers 401.

## 3. Procedure tiers

`src/server/trpc/trpc.ts`

| Tier | Needs |
|---|---|
| public | nothing |
| protected (Pr) | a session |
| household (H) | a session whose user has a household, re-read from the DB on every call (412 without one) |
| write (W) | H and role OWNER, ADMIN or MEMBER |
| admin (A) | H and role OWNER or ADMIN |

**KITCHEN** can call every H procedure and nothing W or A. Note the three
mutations deliberately left at H so the kitchen screen works:
`inventory.consumeStock`, `shopping.create`, `shopping.addItem`.

## 4. Procedures

Schemas live in `src/lib/validations/`. Q = query, M = mutation. Tier in brackets.

**auth** — `register` M [public] `{email,name,password,householdName?}` (409 on
duplicate; without `householdName` the user is a MEMBER with no household) ·
`me` Q [Pr] → `{id,email,name,locale,snackbarDuration,role,household}` ·
`setSnackbarDuration` M [Pr] · `revokeMySessions` M [Pr] · `logout` M [Pr] no-op.

**household** — `current` Q [Pr] → `{household|null, role}` · `create` M [Pr]
(409 if already in one) · `members` Q [A] · `addMember` M [A]
`{name,email,password,role: MEMBER|KITCHEN}` · `updateRole` M [A] ·
`removeMember` M [A] · `revokeMemberSessions` M [A].

**product** — `list` Q [H] `{cursor?,limit≤100=20,search?}` → `{products:[…+totalStock], nextCursor}`
(cursor = id of the next page's first row) · `getById` Q [H] (with stock
entries + last 5 prices) · `getByBarcode` Q [H] `barcode /^\d{6,14}$/` → product|null ·
`count` Q [H] · `create` M [W] `{name,barcode?,brand?,category?,defaultUnit="unit",minStock?}`
(dozens stored as "unidad") · `update` M [W] (changing `defaultUnit` converts
stock, prices and list rows) · `delete` M [A] (409 if referenced) ·
`searchByName` Q [H] `{query 1–100, limit=10}` pg_trgm · `scanBarcode` M [W]
→ `{product|null, source: local|open_food_facts|not_found}` (creates from OFF) ·
`resolveScan` M [W] barcode + replayable; **404 "Barcode not found"** when OFF
has nothing.

**location** — `list` Q [H] · `getTree` Q [H] · `create`/`update`/`delete` M [A]
(409 with children or stock).

**inventory** — `getStockOverview` Q [H] `{locationId?,category?,search?,lowStock?,needsRestock?,sort name|stock,direction,page 1–10000,limit≤100}`
**offset paging** → `{products:[{id,name,category,defaultUnit,minStock,totalStock,onListQuantity,isLowStock}],total,page,pageCount}` ·
`addStock` M [W] `{productId,quantity>0,unit,expirationDate?,locationId?,note?,price?,storeId?}`+replayable → StockEntry ·
`consumeStock` M [**H**] `{…,batchId?,consumeFromLocationId?}`+replayable; 409 "Not enough stock available" / "Batch quantity needs confirmation" ·
`adjustStock` M [W] `{productId,quantity≠0 signed,unit,reason,expectedStock?}`; 409 when `expectedStock` is stale; **not replayable** ·
`transferStock` M [W] not replayable · `getStockHistory` Q [H] `{productId,cursor?,limit}` ·
`getExpiringItems` Q [H] `{days=7,locationId?}` · `getExpiredItems` Q [H].

**receipt** — see §5. `upload` M [W] · `getStatus` Q [H] · `getReceiptWithItems` Q [H] ·
`confirmItem` M [W] · `confirmAll` M [W] (≤ 500 items) · `applyReceipt` M [W] ·
`getAppliedSummary` Q [H] · `list` Q [H] `{status?,limit,cursor?}` (cursor = last id, `skip: 1`).

**store** — `list` Q [H] `{search?,limit}` no cursor · `create`/`update`/`delete` M [A].

**price** — `recordPrice` M [W] (currency default EUR) · `getHistory` Q [H]
`{productId,storeId?,days=90}` · `getLatestPrices` Q [H] · `getProductPrices` Q [H].

**shopping** — `list` Q [H] `{includeCompleted}` · `getById` Q [H] · `create` M [**H**] ·
`update`/`delete` M [W] · `addItem` M [**H**] `{shoppingListId,productId,quantity=1,unit?,storeId?}`+replayable ·
`updateItem` M [W] `{id,isChecked?,quantity?,quantityUnit?,storeId?}`+replayable —
**`quantityUnit` is required whenever `quantity` is sent** · `removeItem` M [W] `{id}`+replayable ·
`generateFromLowStock` M [W] · `getBuyList` Q [H] → flat rows
`{id,name,quantity,unit,isChecked,productId,listId,listName,stock,minStock}` · `getAutoList` Q [H].

**data** — `exportHousehold` Q [A] full JSON export.

Bounds (`validations/bounds.ts`): page size ≤ 100, quantity ≤ 1 000 000,
search ≤ 100 chars, days ≤ 3650, receipt lines ≤ 500.

### Idempotency

`replayable = {idempotencyKey: uuid, composedByUserId: cuid}` is **required**
on six procedures: `inventory.addStock`, `inventory.consumeStock`,
`shopping.addItem`, `shopping.updateItem`, `shopping.removeItem`,
`product.resolveScan`. `src/server/trpc/replay.ts`:

- `composedByUserId` ≠ session user → 403.
- The replay row and the effect are written in one transaction.
- Same key + same canonical body → the stored result is returned again.
- Same key + different body → 400 "This key was already used for a different change".
- Other household → 409. Record swept (7 days) → 409. Busy DB → 408.

The web mints a fresh key per tap even online. So does this app.

## 5. Receipts

`receipt.upload`: **base64 inside JSON**, `{fileBase64, mimeType, storeId?, purchaseDate?}`.
Checks in order: rate limit 30/h → store ownership → MIME ∈ {image/jpeg, image/png, image/webp}
(**HEIC refused**) → decoded ≤ 10 MiB → magic bytes → re-encode to JPEG with
`Bun.Image` (EXIF stripped, ≤ 50 Mpx) → saved under `uploads/receipts/<householdId>/<uuid>.jpg`.
Returns the Receipt row with status UPLOADING.

The request body is capped at 15 MiB by `experimental.proxyClientMaxBodySize`;
an oversized body is **truncated** and fails as a JSON parse error, not a
clean 413. Base64 inflates by a third, so the practical ceiling is ~10 MiB of
image and the app should aim far lower (a 2000 px long edge at JPEG q0.8 is
well under 1 MiB and OCR-sufficient).

OCR is `tesseract.js` **in-process**, one shared worker, fire-and-forget after
the response. **No push, no webhook: poll `getStatus`** until `status` leaves
UPLOADING/PROCESSING/PARSED. Status machine
`UPLOADING → PROCESSING → PARSED → NEEDS_REVIEW | CONFIRMED → APPLIED`, FAILED from
the middle. CONFIRMED straight away when every line auto-matched (similarity
> 0.7); candidates 0.3–0.7 come back on `getReceiptWithItems` for PENDING and
AUTO_MATCHED lines.

`confirmItem`/`confirmAll` take `action: MATCH{productId} | CREATE{customName} | SKIP`,
only in NEEDS_REVIEW or CONFIRMED. `applyReceipt` needs CONFIRMED, writes a
PURCHASE StockEntry per line (no location) and a PriceRecord per line when
the receipt has a store.

**The uploaded image is never served back.** `imagePath` appears only in the
export. A review screen on iOS shows the photo it took, from its own cache.

## 6. Offline semantics the app mirrors

`src/lib/offline/*` and `docs/REDESIGN_PLAN.md` §5.5, §5.7. Ported to
`StokyCore/Offline`:

- Queueable paths: exactly the six replayable mutations. `MAX_PENDING` 200.
- Op = `{id (= idempotency key, UUID v4), path, input (no envelope), householdId, label, createdAt, attempts, hold}`.
  Entity ids are **always server cuids**; an offline add is projected with
  the op id as a temporary id until the drain returns the real one.
- Drain: strictly in order, one at a time, persisted before every send, stops
  at a held head (undo window: cancel, never compensate), stops on 401 keeping
  everything, invalidates reads once per drain that sent something.
- Classify (`classify.ts`): no status → transient (not a strike); 401 → auth;
  ≥ 500, 408, 425, 429 → transient; 409 on `consumeStock` → reconcile; 404 on
  `resolveScan` → review; else permanent. `MAX_ATTEMPTS` 8 server responses.
- Backoff: full jitter, `random × min(30 s, 2^attempts s)`.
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
| Sign-out | Server Action `signOutAction` | `POST /api/auth/signout` |
| Receipt image | not served | the device keeps its own photo |
| OCR completion | — | poll `getStatus` |
| Server version / capabilities | — | none; `docs/PLAN.md` Phase 0 adds one |

## 8. Data model essentials

`prisma/schema.prisma`. One household per user: membership is a column on
`User` (`householdId`, `role`), no join table. `StockEntry` is an
**append-only ledger** of signed quantities (`PURCHASE|CONSUME|ADJUST|TRANSFER`);
total stock is a sum. Units are free strings; only `unidad/ud/unit` (1) and
`docena/dozen` (12) convert (`src/lib/inventory/units.ts`); anything else must
equal the product's `defaultUnit` or the call is a 400. Product barcode is
unique per household. `openFoodFactsData` is the raw OFF payload the web rates
client-side (`src/lib/rating.ts`, ported to `StokyCore.Rating`).

Tenancy is enforced per resolver from the session's household, never from
input. Cross-household ids are 404.

## 9. Deployment facts that shape connection

`deploy/docker-compose.yml`: Traefik v3 is the only published port, Let's
Encrypt TLS-ALPN on `Host(${DOMAIN})`, HTTP redirected to HTTPS, HSTS on. The
app listens on 3000 inside the network. Any host works (`trustHost: true`), so
a LAN or Tailscale hostname that reaches Traefik works too. A plain-HTTP
deploy (development, `bun run dev` on :3000) issues non-`__Secure-` cookies.
