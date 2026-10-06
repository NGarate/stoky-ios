#!/usr/bin/env bun
/**
 * Generate the app's String Catalog from the web's message catalogues.
 *
 * `messages/es.json` and `messages/en.json` in the Stoky repository are the
 * product's copy, reviewed word by word; the app must not grow a second,
 * drifting set. This turns them into `Localizable.xcstrings` plus a sidecar
 * `MessageArguments.json` the Swift side uses to map named ICU arguments
 * (`{name}`) onto the positional ones String Catalogs support (`%1$@`).
 *
 * What is converted:
 *   - `{name}`                               → `%N$@`, N by first appearance
 *   - `{count, plural, one {…} other {…}}`   → catalogue plural variations,
 *     `#` → `%lld`, `=0`/`=1`/`=2` → `zero`/`one`/`two`; the surrounding text is repeated per form
 *     because a String Catalog varies the *whole* string.
 *   - a string that uses two plural blocks is refused: none does today, and
 *     the day one appears this script should say so rather than guess.
 *
 * Usage: bun scripts/sync-messages.ts [path/to/stoky] [out dir]
 */
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";

const stokyRoot = process.argv[2] ?? join(import.meta.dir, "..", "..", "stoky");
const outDir = process.argv[3] ?? join(import.meta.dir, "..", "App", "Resources");

type Tree = { [key: string]: string | Tree };
type Catalogue = Record<string, string>;

function flatten(tree: Tree, prefix = ""): Catalogue {
  const out: Catalogue = {};
  for (const [key, value] of Object.entries(tree)) {
    const path = prefix ? `${prefix}.${key}` : key;
    if (typeof value === "string") out[path] = value;
    else Object.assign(out, flatten(value, path));
  }
  return out;
}

interface Converted {
  /** Plain string, or one string per plural form. */
  value?: string;
  plural?: Record<string, string>;
  args: string[];
}

const PLURAL_FORMS: Record<string, string> = { "=0": "zero", "=1": "one", "=2": "two", zero: "zero", one: "one", two: "two", few: "few", many: "many", other: "other" };

/** Finds `{var, plural, …}` with balanced braces; returns [start, end, var, body]. */
function findPlural(s: string): [number, number, string, string] | null {
  const m = /\{(\w+),\s*plural\s*,/.exec(s);
  if (!m) return null;
  let depth = 0;
  for (let i = m.index; i < s.length; i++) {
    if (s[i] === "{") depth++;
    else if (s[i] === "}") {
      depth--;
      if (depth === 0) {
        const body = s.slice(m.index + m[0].length, i);
        return [m.index, i + 1, m[1], body];
      }
    }
  }
  throw new Error(`unbalanced plural in: ${s}`);
}

function pluralForms(body: string): Record<string, string> {
  const forms: Record<string, string> = {};
  const re = /(=\d+|zero|one|two|few|many|other)\s*\{/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(body))) {
    let depth = 1;
    let i = m.index + m[0].length;
    const start = i;
    for (; i < body.length && depth > 0; i++) {
      if (body[i] === "{") depth++;
      else if (body[i] === "}") depth--;
    }
    const form = PLURAL_FORMS[m[1]];
    if (!form) throw new Error(`unsupported plural selector ${m[1]}`);
    forms[form] = body.slice(start, i - 1);
    re.lastIndex = i;
  }
  if (!forms.other) throw new Error(`plural without 'other': ${body}`);
  return forms;
}

function convert(key: string, message: string): Converted {
  const args: string[] = [];
  const positional = (name: string): string => {
    let index = args.indexOf(name);
    if (index === -1) { args.push(name); index = args.length - 1; }
    return `%${index + 1}$@`;
  };

  const plural = findPlural(message);
  if (plural) {
    const [start, end, variable, body] = plural;
    if (findPlural(message.slice(end))) throw new Error(`${key}: two plural blocks in one string`);
    const countIndex = args.push(variable) - 1;
    const before = message.slice(0, start);
    const after = message.slice(end);
    const forms = pluralForms(body);
    const out: Record<string, string> = {};
    for (const [form, text] of Object.entries(forms)) {
      const full = before + text.replaceAll("#", `%${countIndex + 1}$lld`) + after;
      out[form] = full.replace(/\{(\w+)\}/g, (_, name) => (name === variable ? `%${countIndex + 1}$lld` : positional(name)));
    }
    return { plural: out, args };
  }
  return { value: message.replace(/\{(\w+)\}/g, (_, name) => positional(name)), args };
}

const locales = ["es", "en"] as const;
const catalogues = Object.fromEntries(
  locales.map((l) => [l, flatten(JSON.parse(readFileSync(join(stokyRoot, "messages", `${l}.json`), "utf8")))]),
) as Record<(typeof locales)[number], Catalogue>;

const strings: Record<string, unknown> = {};
const arguments_: Record<string, string[]> = {};
let plurals = 0;

for (const key of Object.keys(catalogues.es).sort()) {
  const localizations: Record<string, unknown> = {};
  let args: string[] | null = null;
  for (const locale of locales) {
    const message = catalogues[locale][key];
    if (message === undefined) continue;
    const converted = convert(key, message);
    if (args && converted.args.join() !== args.join()) {
      // Same key, different argument order between languages: keep es as
      // the reference and warn, the Swift side maps by name anyway.
      console.warn(`[warn] ${key}: argument order differs between locales`);
    }
    args ??= converted.args;
    if (converted.plural) {
      plurals++;
      localizations[locale] = {
        variations: {
          plural: Object.fromEntries(
            Object.entries(converted.plural).map(([form, value]) => [form, { stringUnit: { state: "translated", value } }]),
          ),
        },
      };
    } else {
      localizations[locale] = { stringUnit: { state: "translated", value: converted.value } };
    }
  }
  strings[key] = { extractionState: "manual", localizations };
  if (args && args.length) arguments_[key] = args;
}

mkdirSync(outDir, { recursive: true });
writeFileSync(
  join(outDir, "Localizable.xcstrings"),
  JSON.stringify({ sourceLanguage: "es", strings, version: "1.0" }, null, 2) + "\n",
);
writeFileSync(join(outDir, "MessageArguments.json"), JSON.stringify(arguments_, null, 2) + "\n");

const missingEn = Object.keys(catalogues.es).filter((k) => !(k in catalogues.en));
console.log(`${Object.keys(strings).length} keys, ${plurals} plural variations, ${Object.keys(arguments_).length} with arguments`);
if (missingEn.length) console.warn(`[warn] ${missingEn.length} keys have no English: ${missingEn.slice(0, 5).join(", ")}…`);
