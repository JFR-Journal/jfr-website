# Journal of Family Research – temporary website

Temporary static mirror of the Journal of Family Research (JFR), online while the
journal system (OJS) at the University of Bamberg is offline
(December 18, 2026 – January 6, 2027). Built with [Quarto](https://quarto.org) and
published via GitHub Pages at <https://journal-of-family-research.eu>.

## Contents

- Articles from 2020 on: full article pages with PDF, appendix and replication files
  (`articles/jfr-<id>/`).
- Issues from 1989 to 2019: tables of contents with links to the full texts at SSOAR.
- Static pages copied from OJS (About, Policies, Author Guidelines, Contact, …).
- `Submit` shows a notice that submissions reopen on January 7, 2027.

## How it is built

The data was scraped once from OJS while it was still online. Rendering does not
need R; the generated `.qmd` files are committed.

| Script | Purpose |
|---|---|
| `scripts/01_fetch_ojs.R` | Raw backup of OJS: issue/article pages, OAI-PMH, static pages → `data/raw/` |
| `scripts/02_parse.R` | Parse raw HTML → `data/issues.json`, `data/articles.json` |
| `scripts/03_download_files.R` | Download all galley files (2020+) → `articles/jfr-<id>/files/`, `data/files.json` |
| `scripts/04_build_pages.R` | Generate all `.qmd` pages from the data |

To change the layout or texts: edit `scripts/04_build_pages.R`, `notice.qmd`,
`_quarto.yml` or `assets/jfr.scss`, then

```
Rscript scripts/04_build_pages.R
quarto render
```

Pushing to `main` renders and deploys the site via `.github/workflows/publish.yml`.

## GitHub Pages setup

1. Repository → Settings → Pages → *Build and deployment* → Source: **GitHub Actions**.
2. Pages from a private repository need a paid GitHub plan (Team/Enterprise);
   otherwise make the repository public.
3. After each push, the *Actions* tab shows the run; the site is then at
   <https://jfr-journal.github.io/jfr-website/>.

## Switching to journal-of-family-research.eu

1. DNS at IONOS: A records `185.199.108.153`, `185.199.109.153`, `185.199.110.153`,
   `185.199.111.153`; AAAA records `2606:50c0:8000::153` … `2606:50c0:8003::153`;
   CNAME `www` → `jfr-journal.github.io`.
2. Settings → Pages → Custom domain: `journal-of-family-research.eu`, then tick
   *Enforce HTTPS* once the certificate is ready.
3. Set `site-url` in `_quarto.yml` and `SITE_URL` in `scripts/04_build_pages.R` to
   `https://journal-of-family-research.eu`, run `Rscript scripts/04_build_pages.R`,
   commit and push.
