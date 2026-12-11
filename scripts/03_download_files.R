# 03_download_files.R
# Download all galley files (PDF, appendix, replication, ...) for articles
# published from 2020 on. Files go to articles/jfr-<id>/files/, a manifest to
# data/files.json. Remote galleys (e.g. OSF links) are recorded as external URLs.
# Run from the project root:  Rscript scripts/03_download_files.R

suppressPackageStartupMessages({
  library(httr2)
  library(jsonlite)
  library(rvest)
})

BASE <- "https://ubp.uni-bamberg.de/jfr/index.php/jfr/"
MIN_YEAR <- 2020

issues   <- fromJSON("data/issues.json", simplifyVector = FALSE)
articles <- fromJSON("data/articles.json", simplifyVector = FALSE)
issue_year <- setNames(vapply(issues, function(i) as.integer(i$year %||% NA), 0L),
                       vapply(issues, `[[`, "", "id"))

req_base <- function(url) {
  request(url) |>
    req_user_agent("jfr-temporary-mirror (R httr2)") |>
    req_retry(max_tries = 5, backoff = ~ 2) |>
    req_timeout(600) |>
    req_throttle(capacity = 4, fill_time_s = 1)
}

safe_name <- function(x) gsub("[^A-Za-z0-9._-]+", "_", x)

manifest_path <- "data/files.json"
manifest <- if (file.exists(manifest_path)) fromJSON(manifest_path, simplifyVector = FALSE) else list()
done <- vapply(manifest, function(m) paste(m$article, m$galley_id), "")

for (a in articles) {
  yr <- issue_year[[a$issue %||% ""]] %||% NA
  if (is.na(yr) || yr < MIN_YEAR) next
  dir <- file.path("articles", paste0("jfr-", a$id), "files")
  for (g in a$galleys) {
    key <- paste(a$id, g$galley_id)
    if (key %in% done) next
    entry <- list(article = a$id, galley_id = g$galley_id, label = g$label)
    if (is.null(g$galley_id) || is.na(g$galley_id)) {
      entry$external_url <- g$view_url
    } else {
      url <- paste0(BASE, "article/download/", a$id, "/", g$galley_id)
      resp <- tryCatch(req_base(url) |> req_perform(), error = function(e) e)
      if (inherits(resp, "error")) {
        entry$error <- conditionMessage(resp)
      } else if (grepl("text/html", resp_content_type(resp) %||% "")) {
        # remote galley: look for the target URL on the view page
        vp <- tryCatch(read_html(g$view_url), error = function(e) NULL)
        ext <- if (!is.null(vp)) html_element(vp, "iframe, a.download, .galley_view a") |> html_attr("src") else NA
        if (is.na(ext) && !is.null(vp)) ext <- html_element(vp, "a.download, header a") |> html_attr("href")
        entry$external_url <- if (!is.na(ext)) ext else resp$url
      } else {
        cd <- resp_header(resp, "content-disposition") %||% ""
        fn <- sub(".*filename\\*=UTF-8''([^;]+).*", "\\1", cd)
        if (identical(fn, cd)) fn <- sub('.*filename="?([^";]+)"?.*', "\\1", cd)
        if (identical(fn, cd) || !nzchar(fn)) fn <- paste0("jfr-", a$id, "_", g$galley_id)
        fn <- safe_name(utils::URLdecode(fn))
        dir.create(dir, recursive = TRUE, showWarnings = FALSE)
        path <- file.path(dir, fn)
        if (file.exists(path)) path <- file.path(dir, paste0(g$galley_id, "_", fn))
        writeBin(resp_body_raw(resp), path)
        entry$path <- path
        entry$size <- file.size(path)
        entry$content_type <- resp_content_type(resp)
      }
    }
    manifest[[length(manifest) + 1]] <- entry
    done <- c(done, key)
    write_json(manifest, manifest_path, auto_unbox = TRUE, pretty = TRUE)
  }
  message("article ", a$id, " done")
}

sizes <- vapply(manifest, function(m) as.numeric(m$size %||% 0), 0)
message("Files: ", sum(sizes > 0), "  Total MB: ", round(sum(sizes) / 1e6, 1),
        "  Largest MB: ", round(max(sizes) / 1e6, 1),
        "  External: ", sum(vapply(manifest, function(m) !is.null(m$external_url), TRUE)),
        "  Errors: ", sum(vapply(manifest, function(m) !is.null(m$error), TRUE)))
