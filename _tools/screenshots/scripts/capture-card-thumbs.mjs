// Capture still card thumbnails for gallery entries that have no `image` yet.
//
// Data-driven from docs/gallery/data/*.yml: every card that is missing an `image`
// and whose `live` URL is a normal web page (not a PDF) gets a screenshot of that
// page, written to docs/gallery/thumbnails/<category>/<slug>.png. The script prints
// the `image:` (and a placeholder `alt:`) line to add to the card; it does not edit
// the YAML itself.
//
// PDF-linked cards are handled by capture-pdf-thumbs.mjs instead.
//
// Usage (from _tools/screenshots):
//   npm run capture:card-thumbs                 # every image-less web card
//   npm run capture:card-thumbs -- --name rap   # match by name
//   npm run capture:card-thumbs -- --limit 1    # first N matches (staging)
//   npm run capture:card-thumbs -- --name wizard --force --dark
//                                               # recapture an existing image, dark theme
//   npm run capture:card-thumbs -- --name metrics --force --url <page>
//                                               # capture <page> instead of `live` (one card only)
//
// Prerequisites: this tool's dependencies (`npm install`); Playwright's chromium.

import { readFileSync, existsSync, mkdirSync } from "node:fs";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";
import { load as yamlLoad } from "js-yaml";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(HERE, "..", "..", "..");
const GALLERY_DIR = join(REPO_ROOT, "docs", "gallery");
const DATA_DIR = join(GALLERY_DIR, "data");

const VIEWPORT = { width: 1200, height: 760 };

// Reuse the installed full chrome-for-testing build (same as capture-previews);
// override with PREVIEW_CHROME. Falls back to Playwright's default resolution.
const CHROME =
  process.env.PREVIEW_CHROME ||
  join(process.env.HOME || "", "Library/Caches/ms-playwright/chromium-1234/chrome-mac-arm64", "Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing");

function parseArgs(argv) {
  const args = { name: null, limit: Infinity, dark: false, force: false, url: null };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--name") args.name = argv[++i];
    else if (argv[i] === "--limit") args.limit = Number(argv[++i]);
    else if (argv[i] === "--dark") args.dark = true;
    else if (argv[i] === "--force") args.force = true;
    else if (argv[i] === "--url") args.url = argv[++i];
  }
  return args;
}

function isPdf(url) {
  return typeof url === "string" && /\.pdf(\?|#|$)/i.test(url);
}

function slugify(s) {
  return String(s)
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "");
}

function selectCards(force) {
  const out = [];
  const files = ["dashboards-monitoring.yml", "reports-analytics.yml", "research-scholarship.yml", "teaching-learning.yml", "software-documentation.yml", "personal-community.yml"];
  for (const file of files) {
    const path = join(DATA_DIR, file);
    if (!existsSync(path)) continue;
    const category = file.replace(/\.yml$/, "");
    const doc = yamlLoad(readFileSync(path, "utf8"));
    for (const card of doc || []) {
      if (!card || !card.live || isPdf(card.live)) continue;
      if (card.image && !force) continue;
      // With --force, overwrite the card's own image path, which need not match the slug.
      const image = card.image || `thumbnails/${category}/${slugify(card.name || card.title)}.png`;
      out.push({ name: card.name || card.title, url: card.live, category, image });
    }
  }
  return out;
}

// Dismiss a cookie/consent banner if one is covering the page, so it does not
// end up in the thumbnail. Clicks the first visible consent button (buttons only,
// never links, to avoid navigating away).
async function dismissConsent(page) {
  const clicked = await page
    .evaluate(() => {
      const re = /^(i agree|agree|accept all|accept|got it|allow all|allow|i decline|decline|reject all|reject)\b/i;
      const els = [...document.querySelectorAll('button, [role="button"], input[type="button"], input[type="submit"]')];
      const hit = els.find((e) => e.offsetParent !== null && re.test((e.textContent || e.value || "").trim()));
      if (hit) {
        hit.click();
        return true;
      }
      return false;
    })
    .catch(() => false);
  if (clicked) await page.waitForTimeout(600);
}

// Switch a Quarto page to its dark theme. The context already asks for
// `prefers-color-scheme: dark`, but Quarto only follows it when the site opts in,
// so click the colour-scheme toggle when the page still shows its light theme.
// Pages that are already dark, or have no Quarto toggle, are left as they are.
async function switchToDark(page) {
  const clicked = await page
    .evaluate(() => {
      const toggle = document.querySelector(".quarto-color-scheme-toggle");
      if (!toggle || !document.body.classList.contains("quarto-light")) return false;
      toggle.click();
      return true;
    })
    .catch(() => false);
  if (clicked) await page.waitForTimeout(400);
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.force && !args.name) {
    console.error("--force needs --name, so one run never overwrites every thumbnail.");
    process.exit(1);
  }
  let cards = selectCards(args.force);
  if (args.name) {
    const q = args.name.toLowerCase();
    cards = cards.filter((c) => (c.name || "").toLowerCase().includes(q));
  }
  cards = cards.slice(0, args.limit);
  if (args.url) {
    if (cards.length !== 1) {
      const names = cards.map((c) => c.name).join(", ") || "none";
      console.error(`--url needs exactly one card, but --name matched ${cards.length} (${names}). Use a more specific --name, and add --force for a card that already has an image.`);
      process.exit(1);
    }
    cards[0].url = args.url;
  }
  if (cards.length === 0) {
    console.log(args.force ? "No matching web cards found." : "No image-less web cards found (add --force to recapture).");
    return;
  }
  console.log(`Capturing ${cards.length} card thumbnail(s).`);

  const browser = await chromium.launch(existsSync(CHROME) ? { executablePath: CHROME } : {});
  const toAdd = [];
  for (const card of cards) {
    process.stdout.write(`- ${card.name} … `);
    const ctx = await browser.newContext({ viewport: VIEWPORT, deviceScaleFactor: 2, colorScheme: args.dark ? "dark" : "light" });
    const page = await ctx.newPage();
    try {
      await page.goto(card.url, { waitUntil: "domcontentloaded", timeout: 60000 });
      await page.waitForLoadState("networkidle", { timeout: 8000 }).catch(() => {});
      await page.waitForTimeout(1200);
      await dismissConsent(page);
      if (args.dark) await switchToDark(page);
      const out = join(GALLERY_DIR, card.image);
      mkdirSync(dirname(out), { recursive: true });
      await page.screenshot({ path: out }); // viewport only (top of the page)
      console.log(card.image);
      toAdd.push(card);
    } catch (err) {
      console.log(`FAILED: ${err.message}`);
    } finally {
      await ctx.close();
    }
  }
  await browser.close();

  if (toAdd.length && !args.force) {
    console.log("\nAdd to each card's YAML (fill in a real alt):");
    for (const c of toAdd) {
      console.log(`  # ${c.name} (${c.category})`);
      console.log(`  image: ${c.image}`);
      console.log(`  alt: TODO describe the ${c.name} page.`);
    }
  }
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
