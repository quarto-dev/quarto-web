# Extension Listing Verification Checklist

A topic assessment, then the mechanical checks per submission, then an upstream-thread search.

Official requirements (from `docs/extensions/listings/README.md`):
1. Hosted from a GitHub repository
2. README.md with install instructions and usage examples
3. Open-source license

---

## Check 0: Topic and Substance

Read the extension's README and docs site first. Answer in the report:

| Question | Verdict |
|----------|---------|
| What problem does it solve (one sentence, author's terms)? | Cannot write the sentence → WARN: description inadequate |
| Does Quarto do this natively? (`grep -rniE '<keyword>' docs/ --include=*.qmd -l`) | No native support → PASS, name the gap |
| | Native and equivalent → INVESTIGATE: redundant with a built-in feature |
| | Native but narrower → PASS, name the limit precisely |
| Does an existing listing entry solve it? (`grep -rniE '<keyword>' docs/extensions/listings/*.yml`) | Near-identical scope under another name → INVESTIGATE |
| Implementation weight, repository age, user count, number of authors, machine-generated prose | Context, not a gate. A new repository with one author warrants a cautious public description. The one gate on who submitted is Check 9 (submitter footprint) |
| Author link or description that points at a non-GitHub site or carries brand text | WARN as context, and follow it up in Check 10: a personal site is fine, a product site is promotion |

(Check 1 matches `name` and `owner/repo` only, not function.)

---

## Check 1: Duplicate Detection

Script: `check-duplicate.sh <name> <owner/repo>`

| Result | Verdict |
|--------|---------|
| No output | PASS |
| `NAME_DUPLICATE` in same file as submission | FAIL |
| `PATH_DUPLICATE` in same file | FAIL |
| Match found in a *different* listing file | INVESTIGATE (cross-listing or misfile) |

Normalization: compare names case-insensitively; compare paths after extracting `owner/repo` (strip URL prefix, trailing slash, `.git`, `/blob/`, `/tree/` segments), lowercase.

---

## Check 2: Repo Exists and Is Public

Tool: `gh repo view <owner/repo> --json name,description,licenseInfo,isPrivate,isArchived,createdAt,pushedAt,stargazerCount`

| Condition | Verdict |
|-----------|---------|
| `Could not resolve to a Repository` | FAIL: repo not found |
| Any other failure (auth, rate limit, network, 5xx) | UNVERIFIED: report as not checked, do not infer the repo is missing |
| `isPrivate: true` | FAIL: private repo |
| `isArchived: true` | WARN: archived (may be unmaintained) |
| Public, not archived | PASS |

`pushedAt` and `stargazerCount` are context-only (not gates).

---

## Check 3: README Present

Tool: `gh repo read-file README.md --repo <owner/repo>`

| Result | Verdict |
|--------|---------|
| `HTTP 404: Not Found` | FAIL: no README (Check 2 already established the repo exists) |
| Any other failure (auth, rate limit, network, 5xx) | UNVERIFIED: report as not checked, do not infer absence |
| Content with install + usage | PASS |
| Content, but thin (no install/usage examples) | WARN |

The exit code alone cannot tell these apart; a missing file and an unreachable API both exit non-zero. Read the message.

Look for: `quarto add`, install instructions, example syntax, usage section headers.

---

## Check 4: License

`docs/extensions/listings/README.md` requires a submission to indicate an open-source license, so an unlicensed repo cannot reach APPROVE. GitHub's detector does miss CC0, some BSD variants and custom OSS texts, so a detector miss is not itself absence — the two cases are separated below.

Priority order:
1. `licenseInfo` non-null from Check 2 and `licenseInfo.key` is not `other` → PASS (record `.name`). A key of `other` (GitHub's NOASSERTION) means the text was not recognised, for example an altered or truncated standard license, so treat it as a detector miss and continue to step 2
2. `gh repo read-file LICENSE --repo <owner/repo>` → present → verify manually
3. Try `LICENSE.md`, `LICENSE.txt`, `COPYING`
4. Check the README for a license section naming a license
5. Nothing found by any route → FAIL

| Result | Verdict |
|--------|---------|
| licenseInfo detected and not `other` | PASS: `<license name>` |
| Detector missed it or reported `other`, but a license file or README section exists | WARN: read the text and name the license; PASS once identified. Report an altered standard text (for example MIT without its warranty paragraph) as what it is, and keep it WARN: it is not a standard license until the submitter restores the text |
| No license detected, no license file, no README statement | FAIL: unlicensed, the listing requires one |
| Any lookup failed for another reason (auth, rate limit, network) | UNVERIFIED: report as not checked, do not infer absence |

---

## Check 5: Category Fit

| File | Belongs here |
|------|-------------|
| `shortcodes-and-filters.yml` | Shortcodes, Lua filters, HTML rendering behavior, interactive elements |
| `custom-formats.yml` | New document formats (PDF, DOCX, Typst, HTML themes) |
| `journal-articles.yml` | Academic journal/manuscript templates (LaTeX/PDF focus) |
| `revealjs.yml` | Plugins that extend Reveal.js behavior |
| `revealjs-formats.yml` | Custom Reveal.js themes and format templates |
| `engines.yml` | Execution engines (`contributes: engines` in `_extension.yml`) |

Clear mismatch → WARN with suggested file. Ambiguous (e.g., format that's also a shortcode wrapper) → PASS with note.

---

## Check 6: YAML Quality

| Field | Pass | Warn/Fail |
|-------|------|-----------|
| `author` | Valid `[text](url)` markdown link | WARN: malformed |
| `path` | Starts with `https://github.com/` | FAIL: not a GitHub URL |
| `description` | Clear English prose, 1–4 lines | WARN: spam/vague/too long |
| Description accuracy | Matches repo purpose | WARN: misleading |

---

## Check 7: Security Scan

List and read every file inside the extension root, starting with files that may contain executable code. The filter `\.(lua|js|mjs|cjs|ts|py|rb|pl|sh|ps1|html|wasm|[Rr])$` covers the expected scripting formats. The extension root is the directory containing the manifest reported by `validate-extension.sh`. Because `quarto add` copies that directory in full, review all of its contents, including `tests/` and `docs/` subdirectories.

Tool: `gh api repos/<owner/repo>/git/trees/HEAD?recursive=1` then `gh repo read-file <path> --repo <owner/repo>`

| Pattern | Verdict |
|---------|---------|
| Code is straightforward, matches description | PASS |
| Pure template/config (Typst, LaTeX) with no scripting surface | PASS: minimal risk |
| `os.execute`/`io.popen` consistent with stated purpose (e.g., LaTeX format calling compiler) | WARN: note usage |
| JS fetching from external CDN | WARN: note domain |
| Outbound network calls not explained by description | FAIL |
| Shell execution with curl/wget/nc to external hosts | FAIL |
| Obfuscated/minified code with no clear purpose | FAIL |
| Code clearly mismatches description | FAIL |

**Security WARN → INVESTIGATE** (requires human review before merge, even if other checks pass).

Files outside the extension root never reach a user's machine through `quarto add`. Weigh a test suite or docs tooling as authorship signal for Check 0, not as attack surface.

---

## Check 8: Upstream Threads

Search quarto-cli for issues and discussions the extension answers. Not a gate: it produces a comment draft, and a listed extension that resolves a standing request is worth surfacing to the people who asked.

Feature requests of this kind appear more often in discussions than in issues. Query both with `gh discussion list --search` and `gh issue list --search`, each with `--state all`.

Traps:

| Trap | Detail |
|------|--------|
| `gh search discussions` | Does not exist. `gh search` covers code, commits, issues, prs, repos only; use `gh discussion list --search`. |
| `gh discussion list --json` shape | `{discussions: [...]}`, so jq needs `.discussions[]`. No `state` field; use `closed` and `stateReason`. |
| `gh search issues --state all` | Rejected, accepts `open` or `closed` only. Use `gh issue list --search`, which also handles OR correctly with `--repo`. |
| `OR` | Works in both, real union across terms. Use it for true synonyms. |
| `AND` | Real operator, and whitespace already means it: [GitHub docs](https://docs.github.com/en/search-github/github-code-search/understanding-github-code-search-syntax#using-boolean-operations) state `sparse index` equals `sparse AND index`. Every added term narrows the result set, so a long phrase finds nothing. |
| Qualifiers | `in:title`, `category:`, `author:` all work inside `--search`. |

| Signal | Action |
|--------|--------|
| Open Feature Request with upvotes | Best venue. Draft a comment. |
| Q&A closed as duplicate | Comment on the canonical thread it names, not this one. |
| Open Q&A whose only answer misread the question | Good venue. Link the canonical thread too. |
| Related-looking thread that is a different problem (config error, not missing feature) | Skip, and say why. |
| Nothing found | Report "none found" — after several one-concept queries, not one long phrase. |

Search the feature vocabulary and the underlying mechanism, never the extension name; nobody upstream has used it yet. Combine synonyms with `OR` in a single query rather than running one query per word.

---

## Check 9: Submitter Footprint

Script: `submitter-footprint.sh <login> [pr-created-at]`, run at the start of the review for the PR author, and for the repository owner as well when that is a different account. It prints facts only: account type, age at the PR date, public repo count (today's count, not the count at the PR date), followers, and the repos created in the 14 days before the PR. A flagged submitter gets the status `INVESTIGATE` on the report's `submitter` line. The judgement stays with the reviewer.

Flag when **both** hold:

1. The account is under 30 days old at the PR date.
2. Several repos were created in the 14 days before the PR that share a template, such as near-identical names, descriptions or README structure, across unrelated languages or ecosystems.

A flag makes the recommendation `INVESTIGATE (submitter footprint)`. The maintainer decides; this skill never closes or bans.

An `UNVERIFIED` line from the script means the repo burst could not be checked. If the printed account age is 30 days or more, the flag is ruled out anyway: report the line as context. Otherwise, including when the account itself could not be fetched, the flag cannot be ruled out: report the submitter as `UNVERIFIED` and handle the PR as flagged.

These are not signals, because legitimate submitters show them: the public repo count, bulk-upload or "Add files via upload" commits, a young or unstarred repository, a non-GitHub author link, and AI authorship that the submission discloses. A burst of repos on an old account is not a flag either; the age condition is what separates the two. An `Organization` owner is reported as a fact, not a flag.

State observations in the report ("55 repos created since 2026-11-16, across Go, Swift and Vim"), not conclusions about the person.

Calibration (2026-11-18): across 177 merged listing PRs from 98 distinct human authors since 2023-01, the youngest account at PR time was 317 days old, and the median was about 3,800 days. The 30-day threshold is a judgement call set well inside that gap. The sample is merged PRs only, so it says nothing about rejected submissions. `submitter-footprint.sh` reads only the 100 most recently created repos and prints `UNVERIFIED` when they do not reach back to the start of the window; the events API is not used.

---

## Check 10: Promotion and Topic

The listing carries community extensions that stand on their own. It does not carry extensions that advertise a commercial product or service, or extensions in the crypto space. Judge the extension and what it does to a user's document, not the person: account behaviour belongs to Check 9.

Use the files already read in Check 7, plus the README, the repo `homepageUrl` and the entry's author link. Look in the shipped files for anything that lands in a user's rendered output: footers, `include-*` HTML, `title`/`alt` attributes, meta tags, badges, "made with" credits. For each external site a link leads to, find out what it sells: fetch its homepage or pricing page when the README does not say.

| Finding | Verdict |
|---------|---------|
| Crypto-related topic such as blockchain, web3, crypto tokens or crypto trading | INVESTIGATE (out of scope) |
| Default rendered output includes commercial branding or a link to a commercial product, course or service | FAIL (promotion in output). Remove the branding or link, or make it opt-in. |
| Extension authored by the vendor of a paid product or service it funnels users to (README, author link, homepage) | INVESTIGATE (promotion): state what the service is and what is paid; the maintainer decides |
| Author link points at a product site rather than a GitHub profile or personal page | WARN: ask for a GitHub profile link |
| Integrates a third-party service the user chooses to use (API key, icon library, ad network, analytics) | PASS: name the service and whether it is free, freemium or paid |
| Credit that names the maintainer or links to the extension's own repo or docs, or a donation or sponsor link | PASS |

A credit link to a paid product, course or service counts as promotion when it appears in the default output. A plain credit that names the maintainer, even a company, without linking to a paid offering is PASS.

Output claims are part of this check: an extension that labels content in the rendered document as verified, safe or compliant must actually check what it claims. A label backed by a weaker check (a format regex presented as verification) is FAIL under this check. Check 6 applies separately when the listing description itself misstates what the extension does.

When a linked site the verdict depends on cannot be reached, the README does not say what it sells, and no other finding already settles this check, record it as UNVERIFIED.

Precedents (2026-12): `crypto-address` (#2367, closed) put AllSwap branding in a `title` attribute on every address and labelled format-only matches "✓ Verified". `lumo` ships a default footer linking to the author's course site, listed before this check existed. `readable-resume` is vendor-authored, with no branding in output; its author link was moved to GitHub.

---

## Verdict Rules

| Conditions | Recommendation |
|------------|---------------|
| All PASS | APPROVE |
| WARN only on non-security checks (license, thin README, archived) | APPROVE with notes |
| Security WARN | INVESTIGATE |
| Any FAIL | REQUEST_CHANGES |
| UNVERIFIED on a gating check (repo, license, README, extension validity, install, security, promotion) | INVESTIGATE: verification is incomplete, so approval has nothing to rest on |
| INVESTIGATE (cross-listing duplicate) | INVESTIGATE |
| Redundant with native Quarto functionality | INVESTIGATE |
| Functional duplicate of an existing entry under another name | INVESTIGATE |
| Check 10 out of scope (crypto) | `INVESTIGATE (out of scope)` takes precedence over promotion and any FAIL. Record the other findings in the report. Skip the upstream-thread search and use the out-of-scope PR comment instructions. |
| Check 10 vendor promotion | `INVESTIGATE (promotion)` takes precedence over a FAIL. Include each FAIL and its fix in the report so the maintainer can decide which fixes to request. Skip the upstream-thread search. |
| Submitter footprint flag (Check 9), or Check 9 UNVERIFIED on an account under 30 days old or of unknown age | `INVESTIGATE (submitter footprint)`: skip the upstream-thread search, draft no PR comment and no upstream comment |
| Private or 404 repo | REQUEST_CHANGES |
