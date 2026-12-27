#!/usr/bin/env bun
/**
 * Capture what the Stoky server really answers, as fixtures under `contracts/`.
 *
 * Hand-written fixtures passed for 532 server commits while the wire changed
 * under them (docs/DOUBTS.md, D5). This runs the server's own tRPC handler and
 * sign-in route, as `stoky/src/__tests__/integration/bearer.test.ts` does, on
 * an empty PostgreSQL and Valkey, and writes each response body.
 *
 * Usage: bun scripts/capture-contracts.ts [path/to/stoky] [--check]
 *   --check  write nothing; exit 1 when a shape differs from the fixtures.
 *
 * The checkout needs its `node_modules` and is never written to: its HEAD (not
 * its working tree) is unpacked in a temporary directory and run there. The
 * databases are containers of this script's own, removed at the end, unless
 * CONTRACTS_DATABASE_URL and CONTRACTS_VALKEY_URL name some (CI services).
 *
 * Bodies are written with sorted keys and with ids renumbered in order of
 * appearance; everything else is as sent.
 */
import { $ } from "bun";
import { deepStrictEqual as same, ok } from "node:assert";
import { randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const args = process.argv.slice(2);
const check = args.includes("--check");
const stoky = resolve(args.find((arg) => !arg.startsWith("--")) ?? join(import.meta.dir, "..", "..", "stoky"));
const contracts = join(import.meta.dir, "..", "contracts");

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
const { signInWith, testOrigin } = await load("__tests__/utils/authorize.ts");
const { createTestUser } = await load("__tests__/utils/test-helpers.ts");

// ------------------------------------------------------------------ seed --

const PASSWORD = "cocina despensa nevera";
const DAY = 24 * 60 * 60 * 1000;
const on = (day: string) => new Date(`${day}T10:00:00.000Z`);
const fromNow = (days: number) => new Date(Date.now() + days * DAY);

const household = await prisma.household.create({ data: { name: "Casa Contratos", createdAt: on("2026-01-01") } });
const householdId = household.id;
const owner = await createTestUser({ email: "olivia@example.com", name: "Olivia", password: PASSWORD, householdId, role: "OWNER" });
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
for (const line of [
  { rawText: "LECHE ENT 1,95", parsedName: "Leche ent", parsedPrice: 1.95, parsedQuantity: 2 },
  { rawText: "GARBANZOS 0,85", parsedName: "Garbanzos", parsedPrice: 0.85, parsedQuantity: 1, matchedProductId: chickpeas.id, matchConfidence: 0.98, matchStatus: "AUTO_MATCHED" },
  { rawText: "TOMATE 2,10", parsedName: "Tomate", parsedPrice: 2.1, parsedQuantity: 1.25, matchedProductId: tomatoes.id, matchConfidence: 1, matchStatus: "USER_CONFIRMED" },
  { rawText: "BOLSA", matchStatus: "SKIPPED" },
]) await prisma.receiptItem.create({ data: { receiptId: review.id, ...line } });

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

const captured = new Map<string, any>();
const problems: string[] = [];

/** As the app signs in: no cookie, no `Origin`, the session in `set-auth-token`. */
async function signIn(email: string) {
  const answer = await signInWith({ email, password: PASSWORD, rememberMe: true }, { userAgent: "Stoky/1.0 (iPhone; iOS 26.0)" });
  const token = answer.headers.get("set-auth-token");
  if (answer.status !== 200 || !token) throw new Error(`Sign-in answered ${answer.status}: ${JSON.stringify(answer.body)}`);
  return { answer, token };
}
const { answer, token } = await signIn(owner.email);
const { token: kitchenToken } = await signIn(kitchen.email);
captured.set("auth.sign-in", {
  status: answer.status,
  headers: Object.fromEntries([...new Set(answer.headers.keys())].map((name) => [name, "<redacted>"])),
  body: answer.body,
});

interface CallOptions {
  /** Suffix, when one procedure is worth two fixtures. */
  as?: string;
  /** Written as `error.<status>` when it is not 200. */
  status?: number;
  bearer?: string | null;
}

async function capture(path: string, input?: unknown, { as, status = 200, bearer = token }: CallOptions = {}) {
  const query = appRouter._def.procedures[path]?._def.type !== "mutation";
  const body = input === undefined ? undefined : JSON.stringify(superjson.serialize(input));
  const url = `${testOrigin()}/api/trpc/${path}${query && body ? `?input=${encodeURIComponent(body)}` : ""}`;
  const request = new Request(url, {
    method: query ? "GET" : "POST",
    headers: {
      "x-forwarded-for": "198.51.100.1",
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
  else captured.set([status === 200 ? path : `error.${status}`, as].filter(Boolean).join("."), JSON.parse(text));
}

const envelope = () => ({ idempotencyKey: randomUUID(), composedByUserId: owner.id });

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
  productId: milk.id, quantity: 1, unit: "l", expirationDate: fromNow(20), locationId: fridge.id, note: "Oferta", price: 0.95, storeId: market.id, ...envelope(),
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

await prisma.$disconnect();
await closeValkey();

for (const [path, procedure] of Object.entries<any>(appRouter._def.procedures)) {
  if (procedure._def.type === "query" && ![...captured.keys()].some((name) => name === path || name.startsWith(`${path}.`)))
    problems.push(`${path}: a query of the server's that this script does not capture`);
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
  [...captured].map(([name, body]) => {
    const text = JSON.stringify(sorted(body), null, 2);
    for (const secret of [token, kitchenToken]) ok(!text.includes(decodeURIComponent(secret).split(".")[0]!), `${name} holds a session token`);
    // Prisma's cuids, and the 32 characters Better Auth gives a session.
    const numbered = text.replace(/"(c[a-z0-9]{24}|[A-Za-z0-9]{32})"/g, (_, id) => {
      if (!ids.has(id)) ids.set(id, `cfixture${String(ids.size + 1).padStart(id.length - 8, "0")}`);
      return `"${ids.get(id)}"`;
    });
    return [`${name}.json`, `${numbered}\n`];
  }),
);

const committed = existsSync(contracts) ? readdirSync(contracts).filter((name) => name.endsWith(".json")) : [];
if (check) {
  const drift: string[] = [];
  for (const name of [...new Set([...committed, ...files.keys()])].sort()) {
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
  console.log(`\n${files.size} fixtures from stoky ${against} have the shapes of ${commit}.`);
} else {
  mkdirSync(contracts, { recursive: true });
  for (const name of committed) if (!files.has(name)) rmSync(join(contracts, name));
  for (const [name, text] of files) writeFileSync(join(contracts, name), text);
  writeFileSync(join(contracts, "COMMIT"), `${commit}\n`);
  console.log(`\n${files.size} fixtures written to ${contracts} from stoky ${commit}.`);
}
process.exit(0);
