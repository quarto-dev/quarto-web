# Gallery data

How to add examples to the Quarto gallery.

The gallery has one landing page, `index.qmd`.
It also has six category spoke pages: `reports-analytics.qmd`, `dashboards-monitoring.qmd`, `research-scholarship.qmd`, `teaching-learning.qmd`, `software-documentation.qmd`, and `personal-community.qmd`.
Every card is driven by YAML under `data/` and rendered through the EJS templates in `_extensions/quartoorg/assets/ejs/gallery/`.

## Data model

`data/<category>.yml` is the full list for one category, a flat sequence of cards.
The spoke page renders it through `card.ejs.md` with filtering, sorting, and category facets.
The first three cards in each list are the category's landing featured set.

`data/featured.yml` is the curated landing file, grouped by category.
Each category is an object with meta fields and a `cards:` list.
The meta fields are `category`, `slug`, `anchor`, `page`, `gap`, `tagline`, and `capabilities`.
`featured.ejs.md` renders up to three cards per category on the landing.

Both files use the same card shape.

| Field         | Required | Purpose                                                                                          |
| ------------- | -------- | ------------------------------------------------------------------------------------------------ |
| `name`        | yes      | Internal identifier, also the fallback title.                                                    |
| `slug`        | yes      | Category slug (`reports`, `dashboards`, `research`, `teaching`, `docs`, `personal`).             |
| `title`       | yes      | Headline shown on the card.                                                                      |
| `author`      | no       | Credit line.                                                                                     |
| `live`        | yes      | URL to the live example or PDF.                                                                  |
| `code`        | no       | URL to the source.                                                                               |
| `categories`  | yes      | Facet chips (format, project type, language), which are also the clickable filters.              |
| `features`    | no       | Curation notes on the Quarto features used, for example `Listings`. Not shown on the cards.      |
| `image`       | yes      | Thumbnail path, relative to `docs/gallery/`, for example `thumbnails/reports-analytics/whr.png`. |
| `alt`         | no       | Alt text for the thumbnail.                                                                      |
| `description` | yes      | One-line summary.                                                                                |
| `preview`     | no       | Featured only: hover-video base path with no extension.                                          |
| `preview-url` | no       | Featured only: a page to record in place of `live`.                                              |

Thumbnails live under `thumbnails/<category>/<slug>.png`.
Featured hover clips live under `thumbnails/featured/<category>-<slug>.{webm,mp4}`.

## Add a normal entry

Append a card to the matching `data/<category>.yml` and set `slug` to that category's slug.

Add a thumbnail at `thumbnails/<category>/<slug>.png`, or generate one from `_tools/screenshots`.
For a normal web page, use `npm run capture:card-thumbs -- --name <slug>`.
If `live` points at a PDF, use `npm run capture:pdf-thumbs -- --name <slug>`.

The web capture takes three more options:

- `--force` captures a card that already has an `image`, and overwrites that file.
- `--dark` asks the page for its dark theme. If the page still shows its light theme, the script clicks the Quarto colour-scheme toggle.
- `--url <page>` captures `<page>` instead of `live`, and needs a `--name` that matches exactly one card.

`npm run capture:previews` also takes `--dark`.

The card appears on the spoke page automatically.
If it is one of the first three in the list, it also becomes that category's landing featured card.

## Add a featured entry

Add or curate a card under the category's `cards:` in `data/featured.yml`.
Only the first three render on the landing.

To add a hover video:

1. Set `preview:` to `thumbnails/featured/<category>-<slug>`.
2. If the `live` link is not the richest page to record, add `preview-url:`.
3. From `_tools/screenshots`, run `npm run capture:previews -- --name <slug>`.

Leave `preview:` off to keep the still `image` as the poster with no motion.

Each category has a `capabilities` list.
It is the single source for the "Learn the Quarto features used" links, on the landing and on the spoke page.

Featured cards mirror the first entries of the matching `data/<category>.yml`.
When you curate, keep the two in sync.

## Related

`../../_tools/screenshots/README.md` is the capture tooling for thumbnails and previews.
`../../_extensions/quartoorg/assets/ejs/gallery/` holds the EJS templates that render these YAML files.
