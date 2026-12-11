# 01_fetch_ojs.R
# Raw backup of the OJS site: issue pages, article pages, OAI-PMH records,
# static pages. Nothing is parsed here; parsing happens offline (02_parse.R).
# Run from the project root:  Rscript scripts/01_fetch_ojs.R

suppressPackageStartupMessages({
  library(httr2)
  library(rvest)
  library(xml2)
})

BASE <- "https://ubp.uni-bamberg.de/jfr/index.php/jfr/"
RAW  <- "data/raw"

req_base <- function(url) {
  request(url) |>
    req_user_agent("jfr-temporary-mirror (R httr2)") |>
    req_retry(max_tries = 5, backoff = ~ 2) |>
    req_timeout(120) |>
    req_throttle(capacity = 4, fill_time_s = 1)
}

fetch_to <- function(url, path, overwrite = FALSE) {
  if (!overwrite && file.exists(path) && file.size(path) > 0) return(invisible(path))
  resp <- req_base(url) |> req_perform()
  writeBin(resp_body_raw(resp), path)
  invisible(path)
}

# ---- 1. Archive page -> all issue ids ---------------------------------------
fetch_to(paste0(BASE, "backissues"), file.path(RAW, "pages", "backissues.html"), overwrite = TRUE)
bi <- read_html(file.path(RAW, "pages", "backissues.html"))
issue_ids <- html_elements(bi, "a") |> html_attr("href") |>
  grep(pattern = "issue/view/\\d+$", value = TRUE) |>
  sub(pattern = ".*issue/view/", replacement = "") |> unique()
# also the paginated OJS archive as a cross-check
for (p in 1:10) {
  f <- file.path(RAW, "pages", sprintf("issue_archive_%02d.html", p))
  ok <- tryCatch({ fetch_to(paste0(BASE, "issue/archive/", p), f, overwrite = TRUE); TRUE },
                 error = function(e) FALSE)
  if (!ok) break
  more <- read_html(f) |> html_elements("a") |> html_attr("href") |>
    grep(pattern = "issue/view/\\d+$", value = TRUE) |>
    sub(pattern = ".*issue/view/", replacement = "")
  if (!length(more)) break
  issue_ids <- unique(c(issue_ids, more))
}
message("Issues found: ", length(issue_ids))

# ---- 2. Issue pages -> article ids -------------------------------------------
article_ids <- character()
for (i in issue_ids) {
  f <- file.path(RAW, "issues", paste0(i, ".html"))
  fetch_to(paste0(BASE, "issue/view/", i), f)
  ids <- read_html(f) |> html_elements("a") |> html_attr("href") |>
    grep(pattern = "article/view/\\d+$", value = TRUE) |>
    sub(pattern = ".*article/view/", replacement = "")
  article_ids <- unique(c(article_ids, ids))
}
message("Articles found: ", length(article_ids))

# ---- 3. Article pages --------------------------------------------------------
n <- 0
for (a in article_ids) {
  fetch_to(paste0(BASE, "article/view/", a), file.path(RAW, "articles", paste0(a, ".html")))
  n <- n + 1
  if (n %% 50 == 0) message("  articles fetched: ", n)
}

# ---- 4. OAI-PMH (oai_dc + jats if available) ---------------------------------
for (prefix in c("oai_dc", "oai_marc")) {
  url <- paste0(BASE, "oai?verb=ListRecords&metadataPrefix=", prefix)
  k <- 1
  repeat {
    f <- file.path(RAW, "oai", sprintf("%s_%03d.xml", prefix, k))
    ok <- tryCatch({ fetch_to(url, f, overwrite = TRUE); TRUE }, error = function(e) FALSE)
    if (!ok) break
    tok <- read_xml(f) |> xml_ns_strip() |> xml_find_first("//resumptionToken") |> xml_text()
    if (is.na(tok) || !nzchar(tok)) break
    url <- paste0(BASE, "oai?verb=ListRecords&resumptionToken=", utils::URLencode(tok, reserved = TRUE))
    k <- k + 1
  }
}

# ---- 5. Static pages ---------------------------------------------------------
pages <- c(index = "", about = "about", editorialTeam = "about/editorialTeam",
           publicationpolicy = "publicationpolicy", ethicsstatement = "ethicsstatement",
           privacy = "about/privacy", submit = "submit", AuthorGuidelines = "AuthorGuidelines",
           contact = "about/contact", special_collections = "special-collections",
           spcoll = "catalog/category/spcoll", current = "issue/current")
for (nm in names(pages)) {
  fetch_to(paste0(BASE, pages[[nm]]), file.path(RAW, "pages", paste0(nm, ".html")), overwrite = TRUE)
}
# special collection category pages
cats <- read_html(file.path(RAW, "pages", "spcoll.html")) |> html_elements("a") |>
  html_attr("href") |> grep(pattern = "catalog/category/", value = TRUE) |> unique()
for (u in cats) {
  slug <- sub(".*catalog/category/", "", u) |> gsub(pattern = "[^A-Za-z0-9_-]", replacement = "_")
  try(fetch_to(u, file.path(RAW, "pages", paste0("cat_", slug, ".html")), overwrite = TRUE))
}

writeLines(issue_ids, file.path(RAW, "issue_ids.txt"))
writeLines(article_ids, file.path(RAW, "article_ids.txt"))
message("Done.")
