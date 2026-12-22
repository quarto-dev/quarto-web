# quarto-web Workflow

## Stable → Prerelease

1. PRs target `main` (stable/released docs)
2. On merge, `port-to-prerelease.yml` (korthout/backport-action) auto-creates a cherry-pick PR to `prerelease`
3. Prerelease-specific changes (e.g., v1.10 features) are layered in a follow-up PR after the backport merges

Always PR to `main` first for shared content. Never PR directly to `prerelease` for changes that apply to both stable and prerelease.

The backport runs when a PR without the `no-sync-prerelease` label merges into `main` or when a maintainer comments `/sync-prerelease` on a merged PR. Release merges use that label. Cherry-pick commits pushed directly to `main` (tooling, `.claude/` files, listing fixes) into the `prerelease` worktree yourself.

If the `port-to-prerelease` run fails (including `startup_failure`) or the original `main` PR has the `backport-failed` label, run `git fetch upstream`. Check `upstream/prerelease` for the change and look for an open sync PR. The run can fail after the sync PR merges.

- **The change already landed.** Remove `backport-failed` from the original `main` PR if present.
- **The sync PR is open.** Resolve any conflicts, remove `backport-failed` from the original `main` PR if present, then merge the sync PR. If the merge fails, restore the label. Merging a PR into `prerelease` triggers a retry of the oldest backport still labeled `backport-failed`.
- **The change is missing and there is no open sync PR.** Comment `/sync-prerelease` on the original `main` PR, or cherry-pick the change into `prerelease` and remove the label after it lands.

To check tooling drift, fetch `upstream` and run `git diff --stat upstream/main upstream/prerelease -- .claude/ .githooks/ .github/ docs/extensions/listings/`. The release-merge guide has the repository-wide check.

Release-time `prerelease` → `main` merge: use the `/release-merge` skill.

## Open PR labels

These three labels say why a PR is still open. Without any of them, the next step is ours, whatever other labels it has.

| Label | Add it when | What to do on triage |
|---|---|---|
| `waiting-on-cli` | The PR documents a quarto-cli PR that is not merged. Name that PR in a comment if the description does not | Check the quarto-cli PR. Merged: remove the label, then finish the docs PR if neither of the other two labels remains. Closed: propose closing the docs PR. Open: say whether it is waiting for our review |
| `waiting-on-author` | We asked the author for a change or an answer | Look for a reply or a push since we asked. If there is one, remove the label and review. If not, propose a reminder, or finishing it ourselves |
| `needs-discussion` | Nobody can move until the team decides. Can be combined with `waiting-on-cli` | List it for the team meeting with the question to answer. Remove the label once it is decided |

Show label changes and comments to the maintainer before making them.

## Render and validate

Select the Quarto CLI for the version being documented and record its `--version` output. Use the intended candidate for upcoming features; a stable CLI can reject valid candidate YAML. Commands below assume `quarto` resolves to that selected CLI.

Match the destination's profiles in `.github/workflows/publish.yml` or `.github/workflows/preview.yml`. For prerelease documentation, render with `quarto render <page.qmd> --profile prerelease-docs`; CI previews also use `pr-preview`. Confirm the rendered version, links and callouts reflect the intended destination.

Run each new displayed example separately with the selected CLI and check its output. Rendering a guide does not execute examples inside ordinary fenced code blocks. For an edited include, find and render every consuming page, including each highlight include context. Check links and anchors in the rendered pages.

## `_freeze/` Updates

Before rendering or handling freezes, run `quarto inspect <file.qmd>` with the selected CLI and destination profile for each edited page and edited-include consumer. Its `engines` array determines whether the page executes code: `markdown` means no computational engine; any other engine (for example, `knitr`, `jupyter`, `julia`, or an Engine Extension) executes code.

Any source change to a computational page with a `_freeze/` entry invalidates its freeze hash, even if only prose or includes changed. The cache is per-page, not per-cell. Follow the engine-specific procedure:

- **Computational engine:** explicitly render the page with execution enabled, for example `quarto render <file.qmd> --execute --profile prerelease-docs` for prerelease docs. An explicit file render re-executes the page; a full project render with this site's `freeze: true` can reuse frozen results. Check that the real `_freeze/` output was regenerated, then commit it alongside the source change.
- **Markdown engine:** the page produces no computational output. Any computational freeze for it is vestigial; delete it rather than regenerate it. The freeze-check hook currently falls back to `git show HEAD:` and can reject an intentional staged deletion. If it does, preserve the deletion and track the hook correction separately; keep hooks enabled.

Before committing, run `git diff HEAD -- _freeze/` to inspect both staged and unstaged changes. Every edited computational page with a tracked freeze must have a corresponding freeze update; Markdown pages must have no computational freeze.

## Avoid duplicating doc content

When a plan touches 3+ pages with similar prose, **scan for an existing shared-partial / include pattern in the repo before locking duplication into the plan.** quarto-web uses Quarto's `{{< include _foo.md >}}` shortcode extensively — examples in `docs/computations/` (e.g. `_jupyter-rendering.md`, `_jupyter-install.md`, `_caching-more.md`), `docs/tools/` (`_chunk-options.md`), and `docs/get-started/authoring/` (`_text-editor.md`). Many partials pair `{{< include >}}` with `.content-visible when-meta="..."` so the same source renders differently per consuming page.

Per-page tuning is fine when each page's audience genuinely needs different framing (issue-thread #13514 endorsed per-language snippets in computation pages for this exact reason). But near-identical prose across pages — same sentences with minor word swaps — is a signal to extract into a shared `_*.md` partial.

Apply the check at plan-writing time. After writing the plan, scan it for near-duplicate paragraphs across files and propose extraction before the user has to point it out.

