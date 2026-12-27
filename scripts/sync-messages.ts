#!/usr/bin/env bun
/**
 * Generate `App/Resources/Localizable.xcstrings` from the web's catalogues.
 *
 * `messages/es.json` and `messages/en.json` in the Stoky repository are the
 * product's copy, reviewed word by word; the app must not grow a second,
 * drifting set. The ICU text goes in untouched and `Messages.swift` reads it.
 * What that reader does not know is refused here, so it cannot reach a screen:
 * anything but `{name}`, `{n, plural, =N/one/other}` and `{s, select, …}`.
 *
 * Usage: bun scripts/sync-messages.ts [path/to/stoky] [out dir]
 */
import { readFileSync, writeFileSync } from "node:fs";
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

const FORM = String.raw`\s*\{([^{}]|\{\w+\})*\}\s*`;
const PLURAL = new RegExp(String.raw`\{\w+,\s*plural,(\s*(=\d+|one)${FORM})*\s*other${FORM}\}`, "g");
const SELECT = new RegExp(String.raw`\{\w+,\s*select,(\s*\w+${FORM})*\s*other${FORM}\}`, "g");

/** Removes what the app can read, innermost first; a brace left over is something it cannot. */
function assertReadable(key: string, message: string) {
  let rest = message;
  for (let before = ""; before !== rest; ) {
    before = rest;
    rest = rest.replace(PLURAL, "").replace(SELECT, "");
  }
  rest = rest.replace(/\{\w+\}/g, "");
  // ICU quoting (`''`, `'{'`) and rich-text tags have no reader in the app either.
  if (/[{}]/.test(rest) || /''|'[{}]|<\/?\w/.test(message)) {
    throw new Error(`${key}: the app cannot read this ICU message: ${message}`);
  }
}

const [es, en] = ["es", "en"].map((locale) =>
  flatten(JSON.parse(readFileSync(join(stokyRoot, "messages", `${locale}.json`), "utf8"))),
);
const untranslated = [...new Set([...Object.keys(es), ...Object.keys(en)])].filter((key) => !(key in es && key in en));
if (untranslated.length) throw new Error(`only in one language: ${untranslated.join(", ")}`);

const strings: Record<string, unknown> = {};
for (const key of Object.keys(es).sort()) {
  const localizations: Record<string, unknown> = {};
  for (const [locale, catalogue] of Object.entries({ es, en })) {
    assertReadable(key, catalogue[key]);
    localizations[locale] = { stringUnit: { state: "translated", value: catalogue[key] } };
  }
  strings[key] = { extractionState: "manual", localizations };
}

writeFileSync(
  join(outDir, "Localizable.xcstrings"),
  JSON.stringify({ sourceLanguage: "es", strings, version: "1.0" }, null, 2) + "\n",
);
console.log(`${Object.keys(strings).length} keys`);
