# 02_parse.R
# Parse the raw OJS backup (data/raw) into data/issues.json and data/articles.json.
# Run from the project root:  Rscript scripts/02_parse.R

suppressPackageStartupMessages({
  library(rvest)
  library(xml2)
  library(jsonlite)
})

RAW <- "data/raw"

txt  <- function(x) { v <- trimws(gsub("\\s+", " ", html_text2(x))); if (length(v)) v else NA_character_ }
meta <- function(doc, name) html_elements(doc, sprintf("meta[name='%s']", name)) |> html_attr("content") |> trimws()
first_or_na <- function(x) if (length(x)) x[[1]] else NA_character_
inner <- function(node) if (length(node)) paste(as.character(xml_children(node)), collapse = "") else NA_character_

# ---- Issues ------------------------------------------------------------------
issue_files <- list.files(file.path(RAW, "issues"), "\\.html$", full.names = TRUE)
issues <- lapply(issue_files, function(f) {
  d  <- read_html(f)
  id <- sub("\\.html$", "", basename(f))
  title <- txt(html_element(d, "main h1, .page_issue h1"))
  m <- regmatches(title, regexec("Vol\\. (\\d+)(?: No\\. ([0-9/]+))? \\((\\d{4})\\)(?::\\s*(.*))?", title))[[1]]
  sections <- lapply(html_elements(d, ".obj_issue_toc .sections > .section, .sections .section"), function(s) {
    list(
      name = txt(html_element(s, "h2")),
      articles = html_elements(s, ".obj_article_summary .title a, .obj_article_summary h3 a") |>
        html_attr("href") |> sub(pattern = ".*article/view/", replacement = "") |> unique()
    )
  })
  cover <- html_element(d, ".obj_issue_toc .cover img") |> html_attr("src")
  list(
    id = id,
    title = title,
    volume = if (length(m)) as.integer(m[2]) else NA,
    number = if (length(m) && nzchar(m[3])) m[3] else NA,
    year = if (length(m)) as.integer(m[4]) else NA,
    issue_title = if (length(m) && nzchar(m[5])) m[5] else NA,
    doi = html_element(d, ".obj_issue_toc .heading .doi a, .pub_id.doi a") |> html_attr("href") |> first_or_na(),
    published = txt(html_element(d, ".obj_issue_toc .published .value")),
    description = inner(html_element(d, ".obj_issue_toc .description")),
    cover = cover,
    sections = sections
  )
})
names(issues) <- vapply(issues, `[[`, "", "id")

# map article -> issue / section
art_issue <- list()
for (is in issues) for (s in is$sections) for (a in s$articles) art_issue[[a]] <- list(issue = is$id, section = s$name)

# ---- Articles ----------------------------------------------------------------
art_files <- list.files(file.path(RAW, "articles"), "\\.html$", full.names = TRUE)
articles <- lapply(art_files, function(f) {
  d  <- read_html(f)
  id <- sub("\\.html$", "", basename(f))
  det <- html_element(d, ".obj_article_details")

  authors <- lapply(html_elements(det, ".authors > li, ul.authors li"), function(li) {
    list(
      name = txt(html_element(li, ".name")),
      affiliation = txt(html_element(li, ".affiliation")),
      orcid = html_element(li, ".orcid a") |> html_attr("href") |> first_or_na()
    )
  })

  galleys <- lapply(html_elements(det, ".galleys_links a, .supplementary_galleys_links a"), function(a) {
    href <- html_attr(a, "href")
    list(
      label = txt(a),
      supplementary = length(xml_find_first(a, "ancestor::*[contains(@class,'supplementary_galleys_links')]")) > 0 &&
        !inherits(xml_find_first(a, "ancestor::*[contains(@class,'supplementary_galleys_links')]"), "xml_missing"),
      view_url = href,
      galley_id = if (grepl("view/\\d+/\\d+", href)) sub(".*view/\\d+/(\\d+).*", "\\1", href) else NA_character_
    )
  })

  refs <- html_elements(det, ".item.references .value p, .item.references .value li") |> html_text2() |> trimws()
  if (!length(refs)) {
    rv <- html_element(det, ".item.references .value")
    if (length(rv)) refs <- strsplit(html_text2(rv), "\n+")[[1]] |> trimws() |> Filter(f = nzchar)
  }

  ai <- art_issue[[id]]
  list(
    id = id,
    title = txt(html_element(det, "h1.page_title")),
    subtitle = txt(html_element(det, "h2.subtitle")),
    authors = authors,
    doi = first_or_na(meta(d, "citation_doi")),
    keywords = meta(d, "citation_keywords"),
    abstract_html = inner(html_element(det, ".item.abstract")),
    references = refs,
    galleys = galleys,
    published = txt(html_element(det, ".item.published .value")),
    date_issued = first_or_na(meta(d, "DC.Date.issued")),
    citation_html = inner(html_element(det, "#citationOutput, .csl-bib-body")),
    pages = first_or_na(meta(d, "DC.Identifier.pageNumber")),
    first_page = first_or_na(meta(d, "citation_firstpage")),
    last_page = first_or_na(meta(d, "citation_lastpage")),
    volume = first_or_na(meta(d, "citation_volume")),
    number = first_or_na(meta(d, "citation_issue")),
    language = first_or_na(meta(d, "DC.Language")),
    section = if (!is.null(ai)) ai$section else first_or_na(meta(d, "DC.Type.articleType")),
    issue = if (!is.null(ai)) ai$issue else NA_character_,
    categories = html_elements(det, ".item.categories .value a") |> html_text2() |> trimws(),
    license_url = first_or_na(meta(d, "DC.Rights")[grepl("^http", meta(d, "DC.Rights"))]),
    copyright = txt(html_element(det, ".item.copyright")),
    meta_dc_identifiers = meta(d, "DC.Identifier")
  )
})
names(articles) <- vapply(articles, `[[`, "", "id")

write_json(unname(issues), "data/issues.json", auto_unbox = TRUE, pretty = TRUE, null = "null", na = "null")
write_json(unname(articles), "data/articles.json", auto_unbox = TRUE, pretty = TRUE, null = "null", na = "null")
message("Issues: ", length(issues), "  Articles: ", length(articles))
message("Articles without issue: ", sum(vapply(articles, function(a) is.na(a$issue), TRUE)))
message("Galleys total: ", sum(vapply(articles, function(a) length(a$galleys), 0L)))
