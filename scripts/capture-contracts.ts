#!/usr/bin/env bun
/**
 * Capture what the Stoky server really answers, as fixtures under `contracts/`.
 *
 * Hand-written fixtures passed for 532 server commits while the wire changed
 * under them (docs/DOUBTS.md, D5). This runs the server's own tRPC handler and
 * sign-in route, as `stoky/src/__tests__/integration/bearer.test.ts` does, on
 * an empty PostgreSQL and Valkey, and writes each response body.
 *
 * Usage: bun scripts/capture-contracts.ts [path/to/stoky] [--check | --unmerged]
 *   --check     write nothing; exit 1 when a shape differs from the fixtures.
 *   --unmerged  the checkout is of a branch: write only what the server of
 *               `contracts/COMMIT` does not answer, and list it with this commit
 *               in `contracts/UNMERGED`. A server that does not answer those is
 *               not drift. Capture without the flag once the branch is merged:
 *               it renews everything and removes the list.
 *
 * The checkout needs its `node_modules` and is never written to: its HEAD (not
 * its working tree) is unpacked in a temporary directory and run there. The
 * databases are containers of this script's own, removed at the end, unless
 * CONTRACTS_DATABASE_URL and CONTRACTS_VALKEY_URL name some (CI services).
 *
 * `contracts/<procedure>.json` is an answer and `contracts/requests/<procedure>.json`
 * the body (for a query, the `input` parameter) that got it. Both are written
 * with sorted keys and with ids renumbered in order of appearance; everything
 * else is as sent, except that an answer with a `Retry-After` carries it beside
 * the body as `headers`. The auth API's headers are names only, `Retry-After`
 * aside: no token and no two-step challenge is written down. The one-time codes
 * in `requests/auth.two-factor.*` opened an account of a database that is gone.
 */
import { $ } from "bun";
import { deepStrictEqual as same, ok } from "node:assert";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const args = process.argv.slice(2);
const check = args.includes("--check");
const onlyUnmerged = args.includes("--unmerged");
const stoky = resolve(args.find((arg) => !arg.startsWith("--")) ?? join(import.meta.dir, "..", "..", "stoky"));
const contracts = join(import.meta.dir, "..", "contracts");
const unmergedList = join(contracts, "UNMERGED");

// ---------------------------------------------------------------- shapes --

/** Every path in a body with the types seen there: `result.products[].minStock` → custom:decimal as string, null. */
type Shape = Map<string, Set<string>>;

function shapeOf(body: any): Shape {
  const envelope = body?.result?.data ?? body?.error;
  const wrapped = envelope && typeof envelope === "object" && "json" in envelope;

  // SuperJSON's `meta.values`: a tree of `[type, children?]` and `{ path: tree }`.
  // shortcut: a key holding a dot is read as two; upgrade if the server ever sends one.
  const tags = new Map<string, string>();
  const readTags = (tree: any, at: string[]) => {
    if (Array.isArray(tree)) {
      tags.set(at.join("."), [tree[0]].flat().join(":"));
      if (tree[1]) readTags(tree[1], at);
    } else {
      for (const [path, child] of Object.entries(tree)) readTags(child, [...at, ...path.split(".")]);
    }
  };
  if (wrapped) readTags(envelope.meta?.values ?? {}, []);

  const shape: Shape = new Map();
  const add = (path: string, type: string) => shape.set(path, (shape.get(path) ?? new Set()).add(type));
  const objects = new Map<string, string[][]>();
  const visit = (value: any, at: string[], path: string) => {
    const sent = value === null ? "null" : Array.isArray(value) ? "array" : typeof value;
    const tag = tags.get(at.join("."));
    add(path, tag ? `${tag} as ${sent}` : sent);
    if (Array.isArray(value)) {
      value.forEach((item, index) => visit(item, [...at, String(index)], `${path}[]`));
    } else if (value !== null && typeof value === "object") {
      objects.set(path, [...(objects.get(path) ?? []), Object.keys(value)]);
      for (const [key, child] of Object.entries(value)) visit(child, [...at, key], `${path}.${key}`);
    }
  };
  if (wrapped) visit(envelope.json, [], body.error ? "error" : "result");
  else visit(body, [], "body");
  if (wrapped && body.headers) visit(body.headers, ["headers"], "headers");

  // A key only some elements of a list carry is optional, and says so.
  for (const [path, keyLists] of objects) {
    for (const key of new Set(keyLists.flat())) {
      if (!keyLists.every((keys) => keys.includes(key))) add(`${path}.${key}`, "absent");
    }
  }
  return shape;
}

function shapeDiff(committed: any, captured: any): string[] {
  const [before, after] = [shapeOf(committed), shapeOf(captured)];
  const types = (shape: Shape, path: string) => [...(shape.get(path) ?? [])].sort().join(" | ");
  return [...new Set([...before.keys(), ...after.keys()])].sort().flatMap((path) => {
    const [was, is] = [types(before, path), types(after, path)];
    if (was === is) return [];
    return [...(was ? [`  - ${path}: ${was}`] : []), ...(is ? [`  + ${path}: ${is}`] : [])];
  });
}

/** Run before every check: a comparison that cannot see a change passes for ever. */
function selfCheck(): void {
  const body = (json: unknown, values?: unknown) => ({ result: { data: { json, ...(values ? { meta: { values } } : {}) } } });
  const row = { id: "c1", at: "2026-01-01", n: "1" };
  const tags = { "0.at": ["Date"], "0.n": [["custom", "decimal"]] };
  const committed = body([row], tags);
  same(shapeDiff(committed, body([{ id: "c2", at: "2027-02-02", n: "9.5" }], tags)), [], "values are ignored");
  same(shapeDiff(committed, body([row], { "0.at": ["Date"] })), ["  - result[].n: custom:decimal as string", "  + result[].n: string"]);
  same(shapeDiff(committed, body([{ ...row, n: 1 }], tags)), ["  - result[].n: custom:decimal as string", "  + result[].n: custom:decimal as number"]);
  ok(shapeDiff(committed, body(row, { at: ["Date"], n: [["custom", "decimal"]] })).length > 0, "a list became an object");
  same(shapeDiff(committed, body([{ ...row, id: null }], tags)), ["  - result[].id: string", "  + result[].id: null"]);
  same(shapeDiff(committed, body([{ at: row.at, n: "1" }], tags)), ["  - result[].id: string"]);
  same(shapeDiff(body([{ a: 1 }, { a: 1 }]), body([{ a: 1 }, {}])), ["  - result[].a: number", "  + result[].a: absent | number"]);
  ok(shapeDiff({ ...committed, headers: { "retry-after": "1" } }, committed).length > 0, "a header went missing");
}

// ----------------------------------------------------------- the machine --

if (check) selfCheck();

const work = mkdtempSync(join(tmpdir(), "stoky-ios-contracts-"));
const containers: string[] = [];
process.on("exit", () => {
  if (containers.length) Bun.spawnSync(["docker", "rm", "-f", "-v", ...containers]);
  rmSync(work, { recursive: true, force: true });
});
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit(130));

/** A container of our own on a free loopback port, once `ready` succeeds inside it. */
async function start(kind: string, port: number, image: string, options: string[], ready: string[]): Promise<number> {
  const name = `stoky-ios-contracts-${kind}-${process.pid}`;
  containers.push(name);
  await $`docker run -d --name ${name} -p 127.0.0.1::${port} ${options} ${image}`.quiet();
  for (let tries = 0; (await $`docker exec ${name} ${ready}`.quiet().nothrow()).exitCode !== 0; tries++) {
    if (tries > 120) throw new Error(`${name} did not become ready in a minute`);
    await Bun.sleep(500);
  }
  return Number((await $`docker port ${name} ${port}`.text()).trim().split(":").pop());
}

let database = process.env.CONTRACTS_DATABASE_URL;
let cache = process.env.CONTRACTS_VALKEY_URL;
if (!database || !cache) {
  // The images of stoky's docker-compose.dev.yml. tmpfs: no volume is made.
  const [db, valkey] = await Promise.all([
    start("db", 5432, "postgres:18-alpine", ["-e", "POSTGRES_PASSWORD=contracts", "--tmpfs", "/var/lib/postgresql"], ["pg_isready", "-h", "127.0.0.1", "-U", "postgres"]),
    start("cache", 6379, "valkey/valkey:8-alpine", ["--tmpfs", "/data"], ["valkey-cli", "ping"]),
  ]);
  database = `postgresql://postgres:contracts@127.0.0.1:${db}/postgres`;
  cache = `redis://127.0.0.1:${valkey}`;
}

// Whatever a variable points at, only an empty database is written to.
const sql = new Bun.SQL(database);
const [{ tables }] = await sql`SELECT count(*)::int AS tables FROM pg_tables WHERE schemaname NOT IN ('pg_catalog', 'information_schema')`;
await sql.close();
if (tables !== 0) throw new Error("The database is not empty. This script only ever writes to a throwaway one.");

// Bun loads the `.env` of the directory it starts in; none of it applies here.
for (const name of Object.keys(process.env)) if (/^(STOKY_|RATE_LIMIT_)/.test(name)) delete process.env[name];
Object.assign(process.env, {
  // Production, because outside it tRPC adds a stack trace to every error.
  NODE_ENV: "production",
  DATABASE_URL: database,
  VALKEY_URL: cache,
  STOKY_SECRET: "contracts-capture-secret-not-a-real-one",
  STOKY_URLS: "http://localhost:3000",
  CHECKPOINT_DISABLE: "1",
});

const commit = (await $`git -C ${stoky} rev-parse HEAD`.text()).trim();
await $`git -C ${stoky} archive --format=tar HEAD | tar -x -C ${work}`;
symlinkSync(join(stoky, "node_modules"), join(work, "node_modules"));
process.chdir(work); // Receipt images are paths relative to the working directory.
await $`bun --bun node_modules/prisma/build/index.js generate`.quiet();
await $`bun --bun node_modules/prisma/build/index.js migrate deploy`.quiet();

// Only Open Food Facts is ever fetched by a procedure, and never from here.
globalThis.fetch = (() => {
  throw new Error("A capture must not leave this machine");
}) as unknown as typeof fetch;

const load = (path: string): Promise<any> => import(join(work, "src", path));
await load("__tests__/setup/next-environment.ts"); // Before anything of Next's.
const { prisma } = await load("lib/prisma.ts");
const { closeValkey } = await load("lib/valkey.ts");
const { default: superjson } = await load("lib/superjson.ts");
const { readSession } = await load("lib/auth.ts");
const { appRouter } = await load("server/trpc/router.ts");
const { createTRPCContext } = await load("server/trpc/trpc.ts");
const { createTrpcHandler } = await load("server/http/trpc-handler.ts");
const { POST } = await load("app/api/auth/[...all]/route.ts");
const { signInWith, testOrigin } = await load("__tests__/utils/authorize.ts");
const { createTestUser } = await load("__tests__/utils/test-helpers.ts");

// ------------------------------------------------------------- the calls --

const PASSWORD = "cocina despensa nevera";
const captured = new Map<string, any>();
const requests = new Map<string, any>();
const problems: string[] = [];

/** Every session opened, to be sure none is written down. The first is the capture's own. */
const tokens: string[] = [];

/** As the app signs in: no cookie, no `Origin`, the session in `set-auth-token`. */
async function signIn(email: string) {
  const credentials = { email, password: PASSWORD, rememberMe: true };
  const answer = await signInWith(credentials, { userAgent: "Stoky/1.0 (iPhone; iOS 26.0)" });
  const token = answer.headers.get("set-auth-token");
  if (answer.status !== 200 || !token) throw new Error(`Sign-in answered ${answer.status}: ${JSON.stringify(answer.body)}`);
  tokens.push(token);
  return { credentials, answer, token };
}

/** An exchange with the auth API, which is not tRPC: its status and header names count too. */
const exchange = (status: number, headers: Headers, body: unknown) => ({
  status,
  headers: Object.fromEntries([...new Set(headers.keys())].map((name) => [name, name === "retry-after" ? headers.get(name) : "<redacted>"])),
  body,
});

interface CallOptions {
  /** Suffix, when one procedure is worth two fixtures. */
  as?: string;
  /** Written as `error.<status>` when it is not 200. */
  status?: number;
  bearer?: string | null;
  /** Where it comes from, which is what registrations are counted by. */
  address?: string;
}

/** Calls a procedure, keeps the answer and what was sent, and returns the answer's `json`. */
async function capture(path: string, input?: unknown, { as, status = 200, bearer = tokens[0], address = "198.51.100.1" }: CallOptions = {}): Promise<any> {
  const query = appRouter._def.procedures[path]?._def.type !== "mutation";
  // A mutation always has a body: with no input it is SuperJSON's `undefined`, as the web's client sends.
  const sent = query && input === undefined ? undefined : superjson.serialize(input);
  const body = sent && JSON.stringify(sent);
  const url = `${testOrigin()}/api/trpc/${path}${query && body ? `?input=${encodeURIComponent(body)}` : ""}`;
  const request = new Request(url, {
    method: query ? "GET" : "POST",
    headers: {
      "x-forwarded-for": address,
      ...(bearer ? { authorization: `Bearer ${bearer}` } : {}),
      ...(query ? {} : { "content-type": "application/json" }),
    },
    body: query ? undefined : body,
  });
  // The route itself reads `next/headers`, which needs Next running; bearer.test.ts does this too.
  const response: Response = await createTrpcHandler({
    router: appRouter,
    getSession: () => readSession(request.headers, { refresh: true }),
    createContext: createTRPCContext,
  })(request);
  const text = await response.text();
  if (response.status !== status) problems.push(`${path}: expected ${status}, got ${response.status}: ${text.slice(0, 500)}`);
  const answer = response.status === status ? JSON.parse(text) : {};
  if (response.status === status) {
    const name = [status === 200 ? path : `error.${status}`, as].filter(Boolean).join(".");
    const retryAfter = response.headers.get("retry-after");
    captured.set(name, retryAfter === null ? answer : { ...answer, headers: { "retry-after": retryAfter } });
    if (sent && status === 200) requests.set(name, sent);
  }
  return answer.result?.data?.json ?? {};
}

// ------------------------------------------------------------------ seed --

const DAY = 24 * 60 * 60 * 1000;
const on = (day: string) => new Date(`${day}T10:00:00.000Z`);
const fromNow = (days: number) => new Date(Date.now() + days * DAY);

// The first account of an installation makes its household, and only that one may register.
await capture("auth.register", { email: "olivia@example.com", name: "Olivia", password: PASSWORD, householdName: "Casa Contratos" }, { bearer: null, address: "198.51.100.2" });
const owner = await prisma.user.findFirstOrThrow();
const householdId = owner.householdId;
await prisma.household.update({ where: { id: householdId }, data: { createdAt: on("2026-01-01") } });
const kitchen = await createTestUser({ email: "cocina@example.com", name: "Cocina", password: PASSWORD, householdId, role: "KITCHEN" });

const room = await prisma.storageLocation.create({ data: { name: "Cocina", householdId } });
const fridge = await prisma.storageLocation.create({ data: { name: "Nevera", householdId, parentId: room.id } });
const market = await prisma.store.create({ data: { name: "Mercadona", address: "Calle Mayor 1", householdId } });
const corner = await prisma.store.create({ data: { name: "Frutería", householdId } });

// One product with everything filled in, one with every optional left null,
// one that has run out.
const dates = { createdAt: on("2026-01-02"), updatedAt: on("2026-01-03") };
const milk = await prisma.product.create({
  data: {
    name: "Leche entera", barcode: "8480000100000", brand: "Hacendado", category: "Lácteos",
    imageUrl: "https://example.com/leche.jpg", defaultUnit: "l", minStock: 2.5,
    openFoodFactsData: { product_name: "Leche entera", nutriscore_grade: "b", nova_group: 1 }, householdId, ...dates,
  },
});
const chickpeas = await prisma.product.create({ data: { name: "Garbanzos", householdId, ...dates } });
const tomatoes = await prisma.product.create({ data: { name: "Tomate", category: "Verdura", defaultUnit: "kg", minStock: 1, householdId, ...dates } });

const milkEntry = { productId: milk.id, unit: "l", createdBy: owner.id };
const soon = await prisma.stockEntry.create({
  data: { ...milkEntry, quantity: 2, remaining: 1.5, operationType: "PURCHASE", expirationDate: fromNow(2), locationId: fridge.id, createdAt: on("2026-02-01") },
});
await prisma.stockEntry.create({ data: { ...milkEntry, quantity: -0.5, operationType: "CONSUME", batchId: soon.id, note: "Desayuno", createdAt: on("2026-02-02") } });
await prisma.stockEntry.create({ data: { ...milkEntry, quantity: 1, remaining: 1, operationType: "PURCHASE", expirationDate: fromNow(6), createdAt: on("2026-02-03") } });
await prisma.stockEntry.create({ data: { ...milkEntry, quantity: 1, remaining: 1, operationType: "ADJUST", expirationDate: fromNow(-3), locationId: fridge.id, note: "Recuento", createdAt: on("2026-02-04") } });
await prisma.stockEntry.create({ data: { productId: chickpeas.id, unit: "unit", createdBy: owner.id, quantity: 4, remaining: 4, operationType: "PURCHASE", createdAt: on("2026-02-05") } });

await prisma.priceRecord.create({ data: { productId: milk.id, storeId: market.id, price: 1.95, unit: "l", quantity: 2, recordedAt: on("2026-02-01") } });
await prisma.priceRecord.create({ data: { productId: milk.id, storeId: corner.id, price: 1.2, unit: "l", quantity: 1, recordedAt: on("2026-02-03") } });

const list = await prisma.shoppingList.create({ data: { name: "Compra semanal", householdId, createdAt: on("2026-03-01"), updatedAt: on("2026-03-01") } });
await prisma.shoppingItem.create({ data: { shoppingListId: list.id, productId: tomatoes.id, quantity: 1.5, unit: "kg", storeId: corner.id } });
const plainItem = await prisma.shoppingItem.create({ data: { shoppingListId: list.id, productId: chickpeas.id } });
await prisma.shoppingItem.create({ data: { shoppingListId: list.id, productId: milk.id, quantity: 2, unit: "l", isChecked: true, checkedAt: on("2026-03-02") } });
await prisma.shoppingList.create({ data: { name: "Ferretería", householdId, createdAt: on("2026-03-02"), updatedAt: on("2026-03-02") } });

// Receipts are rows and an image file, never an upload: nothing here runs OCR.
mkdirSync(join(work, "uploads/receipts"), { recursive: true });
const imagePath = "uploads/receipts/ticket.jpg";
const pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
await Bun.write(join(work, imagePath), await new (Bun as any).Image(Buffer.from(pixel, "base64")).jpeg().bytes());
const receipt = { imagePath, householdId, uploadedBy: owner.id };
const review = await prisma.receipt.create({
  data: {
    ...receipt, status: "NEEDS_REVIEW", storeId: market.id, purchaseDate: on("2026-04-01"), totalAmount: 5.35,
    rawOcrText: "MERCADONA\nLECHE ENTERA 1,95\nTOTAL ARTICULOS: 4", ticketQuad: [[0.1, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9]],
    createdAt: on("2026-04-01"), processedAt: on("2026-04-01"),
  },
});
const lines: { id: string }[] = [];
for (const line of [
  { rawText: "LECHE ENT 1,95", parsedName: "Leche ent", parsedPrice: 1.95, parsedQuantity: 2 },
  { rawText: "GARBANZOS 0,85", parsedName: "Garbanzos", parsedPrice: 0.85, parsedQuantity: 1, matchedProductId: chickpeas.id, matchConfidence: 0.98, matchStatus: "AUTO_MATCHED" },
  { rawText: "TOMATE 2,10", parsedName: "Tomate", parsedPrice: 2.1, parsedQuantity: 1.25, matchedProductId: tomatoes.id, matchConfidence: 1, matchStatus: "USER_CONFIRMED" },
  { rawText: "BOLSA", matchStatus: "SKIPPED" },
]) lines.push(await prisma.receiptItem.create({ data: { receiptId: review.id, ...line } }));

const applied = await prisma.receipt.create({
  data: { ...receipt, status: "APPLIED", storeId: market.id, purchaseDate: on("2026-03-15"), totalAmount: 2.8, createdAt: on("2026-03-15"), processedAt: on("2026-03-15") },
});
const bought = await prisma.receiptItem.create({
  data: { receiptId: applied.id, rawText: "TOMATE 2,80", parsedName: "Tomate", parsedPrice: 2.8, parsedQuantity: 1, matchedProductId: tomatoes.id, matchConfidence: 1, matchStatus: "USER_CONFIRMED" },
});
await prisma.receiptItem.create({ data: { receiptId: applied.id, rawText: "GARBANZOS", parsedName: "Garbanzos", matchedProductId: chickpeas.id, matchStatus: "USER_CREATED" } });
await prisma.receiptItem.create({ data: { receiptId: applied.id, rawText: "BOLSA", matchStatus: "SKIPPED" } });
const eaten = await prisma.stockEntry.create({
  data: { productId: tomatoes.id, unit: "kg", createdBy: owner.id, quantity: 1, remaining: 0, operationType: "PURCHASE", receiptItemId: bought.id, createdAt: on("2026-03-15") },
});
await prisma.stockEntry.create({ data: { productId: tomatoes.id, unit: "kg", createdBy: owner.id, quantity: -1, operationType: "CONSUME", batchId: eaten.id, createdAt: on("2026-03-16") } });
await prisma.priceRecord.create({ data: { productId: tomatoes.id, storeId: market.id, price: 2.8, unit: "kg", quantity: 1, receiptId: applied.id, recordedAt: on("2026-03-15") } });
const waiting = await prisma.receipt.create({ data: { ...receipt, status: "PROCESSING", createdAt: on("2026-04-02") } });

// --------------------------------------------------------------- capture --

const { credentials, answer } = await signIn(owner.email);
captured.set("auth.sign-in", exchange(answer.status, answer.headers, answer.body));
requests.set("auth.sign-in", credentials);
const { token: kitchenToken } = await signIn(kitchen.email);

let keys = 0;
/** What makes a queued change apply once. Numbered, so the requests do not change between runs. */
const envelope = () => ({ idempotencyKey: `00000000-0000-4000-8000-${String(++keys).padStart(12, "0")}`, composedByUserId: owner.id });

await capture("auth.me");
await capture("auth.session");
await capture("auth.session", undefined, { as: "signed-out", bearer: null });
await capture("auth.listSessions");
await capture("household.current");
await capture("household.members");
await capture("household.memberSessions", { userId: kitchen.id });
await capture("product.list", { limit: 100 });
await capture("product.list", { limit: 1 }, { as: "page" });
await capture("product.list", { search: "nada" }, { as: "empty" });
await capture("product.getById", { id: milk.id });
await capture("product.getByBarcode", { barcode: milk.barcode });
await capture("product.getByBarcode", { barcode: "0000000000000" }, { as: "missing" });
await capture("product.suggestions");
await capture("location.list");
await capture("location.getTree");
await capture("store.list", {});
await capture("inventory.getStockOverview", { limit: 20, page: 1, sort: "name", direction: "asc" });
await capture("inventory.getExpiringItems", { days: 7 });
await capture("inventory.getExpiredItems", {});
await capture("inventory.getStockHistory", { productId: milk.id, limit: 100 });
await capture("inventory.getStockHistory", { productId: milk.id, limit: 1 }, { as: "page" });
await capture("price.getHistory", { productId: milk.id, days: 3650 });
await capture("price.getLatestPrices", { productId: milk.id });
await capture("price.getProductPrices", { limit: 50 });
await capture("receipt.list", { limit: 50 });
await capture("receipt.list", { limit: 1 }, { as: "page" });
await capture("receipt.getStatus", { receiptId: review.id });
await capture("receipt.getImage", { receiptId: review.id });
await capture("receipt.getReceiptWithItems", { receiptId: review.id });
await capture("receipt.getReceiptWithItems", { receiptId: waiting.id }, { as: "processing" });
await capture("receipt.getAppliedSummary", { receiptId: applied.id });
await capture("shopping.getAutoList", undefined, { as: "none" });
const auto = await prisma.shoppingList.create({
  data: { name: "Lista automática - Stock bajo", isAutoGenerated: true, householdId, createdAt: on("2026-03-03"), updatedAt: on("2026-03-03") },
});
const autoItem = await prisma.shoppingItem.create({ data: { shoppingListId: auto.id, productId: tomatoes.id, quantity: 1.5, unit: "kg" } });
await capture("shopping.getAutoList");
await capture("shopping.list", {});
await capture("shopping.getById", { id: list.id });
await capture("shopping.getBuyList");
await capture("data.exportHousehold");

// The six the offline queue may hold (`stoky/src/lib/offline/queue.ts`).
await capture("shopping.addItem", { shoppingListId: list.id, productId: tomatoes.id, quantity: 0.5, unit: "kg", storeId: corner.id, ...envelope() });
await capture("shopping.updateItem", { id: plainItem.id, isChecked: true, ...envelope() });
await capture("shopping.removeItem", { id: autoItem.id, ...envelope() });
await capture("inventory.addStock", {
  productId: milk.id, quantity: 1, unit: "l", expirationDate: on("2030-01-01"), locationId: fridge.id, note: "Oferta", price: 0.95, storeId: market.id, ...envelope(),
});
// More than any one batch holds, so the answer is several rows.
await capture("inventory.consumeStock", { productId: milk.id, quantity: 2.25, unit: "l", ...envelope() });
await capture("product.resolveScan", { barcode: milk.barcode, ...envelope() });

await capture("auth.me", undefined, { status: 401, bearer: null });
await capture("inventory.addStock", { productId: milk.id, quantity: 1, unit: "l", ...envelope() }, { status: 403, bearer: kitchenToken });
await capture("inventory.consumeStock", { productId: milk.id, quantity: 9999, unit: "l", ...envelope() }, { status: 409 });
// Registration allows three an hour from one address; it is closed, so the first three are 403.
const stranger = { email: "nadie@example.com", name: "Nadie", password: "tortilla sin cebolla", householdName: "Otra" };
for (let sent = 0; sent < 3; sent++) await capture("auth.register", stranger, { as: "registration-closed", status: 403, bearer: null });
await capture("auth.register", stranger, { status: 429, bearer: null });

// Every other change a web page makes, with what its form sends.
await capture("auth.setSnackbarDuration", { snackbarDuration: "long" });

const rice = await capture("product.create", { name: "Arroz", barcode: "8480000200000", brand: "La Fallera", category: "Despensa", defaultUnit: "kg", minStock: 1 });
await capture("product.update", { id: rice.id, name: "Arroz bomba", defaultUnit: "kg", barcode: null, brand: "La Fallera", category: null, minStock: 0.5 });
await capture("product.delete", { id: rice.id });
await capture("product.scanBarcode", { barcode: milk.barcode });

// Milk is below its minimum by now, so there is something to put on the list.
await capture("shopping.generateFromLowStock");
const dinner = await capture("shopping.create", { name: "Cena" });
await capture("shopping.delete", { id: dinner.id });

await capture("inventory.adjustStock", { productId: milk.id, quantity: 1.5, expectedStock: 2.25, unit: "l", reason: "Recuento" });
// Down by more than one batch holds: several rows, as a consumption.
await capture("inventory.adjustStock", { productId: milk.id, quantity: -2.75, expectedStock: 3.75, unit: "l", reason: "Recuento" }, { as: "down" });

const drawer = await capture("location.create", { name: "Cajón", parentId: fridge.id });
await capture("location.update", { id: drawer.id, name: "Cajón de verduras", parentId: room.id });
await capture("location.delete", { id: drawer.id });
const bakery = await capture("store.create", { name: "Panadería", address: "Plaza 2" });
await capture("store.update", { id: bakery.id, name: "Panadería Sol", address: "Plaza 3" });
await capture("store.delete", { id: bakery.id });

const [milkLine, chickpeaLine, tomatoLine, bagLine] = lines as [{ id: string }, { id: string }, { id: string }, { id: string }];
await capture("receipt.updateItem", { receiptItemId: milkLine.id, name: "Leche entera", price: 1.95, quantity: 2 });
const typed = await capture("receipt.addItem", { receiptId: review.id, name: "Pan", price: 1.1, quantity: 1 });
await capture("receipt.removeItem", { receiptItemId: typed.id });
await capture("receipt.updateDetails", { receiptId: review.id, storeId: market.id, purchaseDate: on("2026-04-01"), totalAmount: 5.35 });
const decisions = [
  { receiptItemId: milkLine.id, action: "MATCH", productId: milk.id },
  { receiptItemId: chickpeaLine.id, action: "CREATE", customName: "Garbanzos cocidos" },
  { receiptItemId: bagLine.id, action: "SKIP" },
];
for (const decision of decisions) await capture("receipt.confirmItem", decision, { as: decision.action.toLowerCase() });
await capture("receipt.confirmAll", { receiptId: review.id, items: [...decisions, { receiptItemId: tomatoLine.id, action: "MATCH", productId: tomatoes.id }] });
await capture("receipt.applyReceipt", { receiptId: review.id });

await capture("household.update", { name: "Casa Contratos", tabName: "Casa", appName: "" });
const member = await capture("household.addMember", { name: "Vega", email: "vega@example.com", password: PASSWORD, role: "MEMBER" });
await capture("household.updateRole", { userId: member.id, role: "ADMIN" });
// Over a bearer this ends every session of the account, the caller's included: not the capture's own.
const { token: memberToken } = await signIn("vega@example.com");
await capture("auth.changePassword", { currentPassword: PASSWORD, newPassword: "lentejas con chorizo" }, { bearer: memberToken });
await capture("household.resetMemberPassword", { userId: member.id, newPassword: "croquetas de jamon" });
await prisma.user.update({ where: { id: member.id }, data: { twoFactorEnabled: true } });
await capture("household.removeMemberTwoFactor", { userId: member.id, currentPassword: PASSWORD });
await capture("household.removeMember", { userId: member.id });
await capture("household.endMemberSessions", { userId: kitchen.id });

await capture("auth.confirmPassword", { currentPassword: PASSWORD });
await signIn(owner.email);
const other = await prisma.session.findFirstOrThrow({ where: { userId: owner.id }, orderBy: { createdAt: "desc" } });
await capture("auth.endSessions", { currentPassword: PASSWORD, scope: "one", sessionId: other.id }, { as: "one" });
await capture("auth.endSessions", { currentPassword: PASSWORD, scope: "others" });

const { token: leaving } = await signIn(owner.email);
const signedOut: Response = await POST(
  new Request(`${testOrigin()}/api/auth/sign-out`, {
    method: "POST",
    headers: { authorization: `Bearer ${leaving}`, "content-type": "application/json" },
    body: "{}",
  }),
);
if (signedOut.status !== 200) problems.push(`sign-out answered ${signedOut.status}: ${await signedOut.text()}`);
else captured.set("auth.sign-out", exchange(signedOut.status, signedOut.headers, await signedOut.json()));
requests.set("auth.sign-out", {});

// Last: it ends the capture's own session.
await capture("household.endHouseholdSessions", { currentPassword: PASSWORD });

// Two-step verification, on an account made after everything else, so that the
// numbers of the other fixtures' ids do not depend on it.
const { getAuth } = await load("lib/auth/instance.ts");
const { hotp, totpStep } = await load("lib/auth/policy-plugin.ts");
const { symmetricDecrypt } = await import(Bun.resolveSync("better-auth/crypto", work));
const paula = await createTestUser({ email: "paula@example.com", name: "Paula", password: PASSWORD, householdId, role: "MEMBER" });
const browser = new Headers({ cookie: (await signInWith({ email: paula.email, password: PASSWORD })).cookieHeader });
const { backupCodes } = await getAuth().api.enableTwoFactor({ body: { password: PASSWORD }, headers: browser });
const ofPaula = { where: { userId: paula.id } };
const secret = await symmetricDecrypt({ key: (await getAuth().$context).secretConfig, data: (await prisma.twoFactor.findUniqueOrThrow(ofPaula)).secret });
/** What the authenticator shows, `steps` half-minutes from now. A code works once and turning it on spends the present one. */
const totp = (steps: number): string => hotp(secret, totpStep(Date.now()) + steps);
await getAuth().api.verifyTOTP({ body: { code: totp(0) }, headers: browser });
const wrongTotp = ["000000", "111111", "222222", "333333", "444444", "555555"].find((code) => ![-2, -1, 0, 1, 2].map(totp).includes(code))!;

/** The password step: what it answers, and the challenge a client without cookies gets, if this server gives one. */
async function challenge(): Promise<string | null> {
  const credentials = { email: paula.email, password: PASSWORD, rememberMe: true };
  const { status, headers, body } = await signInWith(credentials);
  const carried = headers.get("x-stoky-two-factor");
  if (body?.twoFactorRedirect !== true) problems.push(`a two-step account signed in without a code: ${status}`);
  if (carried) {
    captured.set("auth.sign-in.two-factor", exchange(status, headers, body));
    requests.set("auth.sign-in.two-factor", credentials);
  }
  return carried;
}

/** A code with its challenge, captured as `auth.two-factor.<name>`; `refusal` is the code it must be refused with. */
async function secondStep(name: string, kind: "totp" | "backup-code", carried: string | null, code: string, refusal?: string) {
  const response: Response = await POST(
    new Request(`${testOrigin()}/api/auth/two-factor/verify-${kind}`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-stoky-two-factor": carried!, "x-forwarded-for": `198.51.100.3-${captured.size}-${name}` },
      body: JSON.stringify({ code }),
    }),
  );
  const body: any = await response.json();
  if (body.code !== refusal) problems.push(`auth.two-factor.${name}: expected ${refusal ?? "a sign-in"}, got ${response.status}: ${JSON.stringify(body)}`);
  const token = response.headers.get("set-auth-token");
  if (token) tokens.push(token);
  captured.set(`auth.two-factor.${name}`, exchange(response.status, response.headers, body));
  if (!refusal) requests.set(`auth.two-factor.${name}`, { code });
}

const first = await challenge();
if (first) {
  await secondStep("wrong-code", "totp", first, wrongTotp, "INVALID_CODE");
  await secondStep("totp", "totp", first, totp(1));
  await secondStep("expired", "totp", first, totp(1), "INVALID_TWO_FACTOR_COOKIE");
  const second = await challenge();
  await secondStep("wrong-backup-code", "backup-code", second, "aaaaa-aaaaa", "INVALID_BACKUP_CODE");
  await secondStep("backup-code", "backup-code", second, backupCodes[0]);

  const third = await challenge();
  for (let tries = 0; tries < 5; tries++) await secondStep("wrong-code", "totp", third, wrongTotp, "INVALID_CODE");
  await secondStep("too-many-tries", "totp", third, wrongTotp, "TOO_MANY_ATTEMPTS_REQUEST_NEW_CODE");
  // What ten wrong in a row, a day of them, and a new STOKY_SECRET leave.
  await prisma.twoFactor.update({ ...ofPaula, data: { failedVerificationCount: 10, lockedUntil: new Date(Date.now() + 15 * 60 * 1000) } });
  await secondStep("locked", "totp", await challenge(), wrongTotp, "ACCOUNT_TEMPORARILY_LOCKED");
  await prisma.twoFactor.update({ ...ofPaula, data: { failedVerificationCount: 0, lockedUntil: null } });
  process.env.RATE_LIMIT_TWO_FACTOR_CODE_ATTEMPTS = "1";
  await secondStep("codes-spent", "totp", await challenge(), wrongTotp, "TOO_MANY_WRONG_CODES");
  delete process.env.RATE_LIMIT_TWO_FACTOR_CODE_ATTEMPTS;
  await prisma.twoFactor.update({ ...ofPaula, data: { secret: "$ba$9$00ff" } });
  await secondStep("unreadable", "totp", await challenge(), wrongTotp, "TWO_FACTOR_UNREADABLE");
}

await prisma.$disconnect();
await closeValkey();

// These three read a photograph with OCR.
const uncaptured = ["receipt.upload", "receipt.reframe", "receipt.readRegion"];
for (const path of Object.keys(appRouter._def.procedures)) {
  if (!uncaptured.includes(path) && ![...captured.keys()].some((name) => name === path || name.startsWith(`${path}.`)))
    problems.push(`${path}: a procedure of the server's that this script does not capture`);
}
if (problems.length) {
  console.error(`\n${problems.join("\n")}`);
  process.exit(1);
}

// ---------------------------------------------------------------- output --

const sorted = (value: any): any =>
  Array.isArray(value) ? value.map(sorted)
  : value !== null && typeof value === "object" ? Object.fromEntries(Object.keys(value).sort().map((key) => [key, sorted(value[key])]))
  : value;

const ids = new Map<string, string>();
const files = new Map(
  [...captured, ...[...requests].map(([name, body]) => [`requests/${name}`, body] as const)].map(([name, body]) => {
    const text = JSON.stringify(sorted(body), null, 2);
    for (const secret of tokens) ok(!text.includes(decodeURIComponent(secret).split(".")[0]!), `${name} holds a session token`);
    // Prisma's cuids, and the 32 characters Better Auth gives a session.
    const numbered = text.replace(/"(c[a-z0-9]{24}|[A-Za-z0-9]{32})"/g, (_, id) => {
      if (!ids.has(id)) ids.set(id, `cfixture${String(ids.size + 1).padStart(id.length - 8, "0")}`);
      return `"${ids.get(id)}"`;
    });
    return [`${name}.json`, `${numbered}\n`];
  }),
);

const committed = existsSync(contracts) ? (readdirSync(contracts, { recursive: true }) as string[]).filter((name) => name.endsWith(".json")) : [];
const [unmergedCommit, ...unmerged] = existsSync(unmergedList)
  ? readFileSync(unmergedList, "utf8").split("\n").filter((line) => line && !line.startsWith("#"))
  : [];
/** Captured from a branch, and this server does not answer them yet. */
const ahead = unmerged.filter((name) => !files.has(name));

if (check) {
  const drift: string[] = [];
  for (const name of [...new Set([...committed, ...files.keys()])].sort()) {
    if (ahead.includes(name)) continue;
    if (!files.has(name)) drift.push(`${name}\n  committed, and no longer captured`);
    else if (!committed.includes(name)) drift.push(`${name}\n  captured, and not committed`);
    else {
      const lines = shapeDiff(await Bun.file(join(contracts, name)).json(), JSON.parse(files.get(name)!));
      if (lines.length) drift.push([name, ...lines].join("\n"));
    }
  }
  const against = (await Bun.file(join(contracts, "COMMIT")).text()).trim();
  if (drift.length) {
    console.error(`\nShapes differ (- committed, from stoky ${against}; + captured, from ${commit}):\n\n${drift.join("\n\n")}`);
    process.exit(1);
  }
  console.log(`\n${captured.size} fixtures from stoky ${against} have the shapes of ${commit}.`);
  if (ahead.length) console.log(`Not checked: ${ahead.length} files from ${unmergedCommit}, which is not merged, that this server does not answer.`);
  else if (unmerged.length) console.log("contracts/UNMERGED is answered too: if this is stoky's master, capture again without --unmerged.");
} else {
  mkdirSync(join(contracts, "requests"), { recursive: true });
  if (onlyUnmerged) {
    for (const name of files.keys()) if (committed.includes(name) && !unmerged.includes(name)) files.delete(name);
    writeFileSync(unmergedList, `# From a commit of stoky that is not on its master yet. The rest is from COMMIT.\n${[commit, ...files.keys()].join("\n")}\n`);
  } else {
    for (const name of committed) if (!files.has(name) && !ahead.includes(name)) rmSync(join(contracts, name));
    writeFileSync(join(contracts, "COMMIT"), `${commit}\n`);
    if (!ahead.length) rmSync(unmergedList, { force: true });
  }
  for (const [name, text] of files) writeFileSync(join(contracts, name), text);
  console.log(`\n${files.size} files written to ${contracts} from stoky ${commit}.`);
}
process.exit(0);
