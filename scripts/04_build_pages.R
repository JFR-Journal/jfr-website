# 04_build_pages.R
# Generate the Quarto pages (issues, articles, archive, static pages) from
# data/issues.json, data/articles.json, data/files.json and data/raw/pages.
# Run from the project root:  Rscript scripts/04_build_pages.R

suppressPackageStartupMessages({
  library(jsonlite)
  library(xml2)
  library(rvest)
})

# public address of this site (change when the custom domain is live)
SITE_URL <- "https://jfr-journal.github.io/jfr-website"
OJS      <- "https://ubp.uni-bamberg.de/jfr/index.php/jfr/"
MIN_YEAR <- 2020
SSOAR_JOURNAL <- "https://www.ssoar.info/ssoar/discover?filtertype=journal&filter_relational_operator=equals&filter=Zeitschrift+f%C3%BCr+Familienforschung"

issues   <- fromJSON("data/issues.json", simplifyVector = FALSE)
articles <- fromJSON("data/articles.json", simplifyVector = FALSE)
files    <- fromJSON("data/files.json", simplifyVector = FALSE)
names(issues)   <- vapply(issues, `[[`, "", "id")
names(articles) <- vapply(articles, `[[`, "", "id")

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0 || (length(a) == 1 && is.na(a))) b else a
esc <- function(x) { x <- x %||% ""; x <- gsub("&", "&amp;", x, fixed = TRUE); x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE); gsub('"', "&quot;", x, fixed = TRUE) }
yaml_str <- function(x) paste0('"', gsub('"', '\\\\"', gsub("\\\\", "\\\\\\\\", x %||% "")), '"')

# ---- slugs / urls ------------------------------------------------------------
issue_slug <- function(is) {
  s <- paste0("vol-", is$volume)
  if (!is.null(is$number) && !is.na(is$number)) s <- paste0(s, "-no-", gsub("/", "-", is$number))
  paste0(s, "-", is$year)
}
issue_year <- function(id) as.integer(issues[[id]]$year %||% NA)
is_local_article <- function(aid) {
  a <- articles[[aid]]; !is.null(a) && !is.na(issue_year(a$issue %||% "0") %||% NA) && issue_year(a$issue) >= MIN_YEAR
}
issue_url   <- function(id) paste0("/issues/", issue_slug(issues[[id]]), ".html")
article_url <- function(aid) paste0("/articles/jfr-", aid, "/")
ssoar_url <- function(a) {
  doi <- a$doi %||% ""
  q <- if (startsWith(doi, "10.3224/")) paste0('"', doi, '"') else paste0('"', a$title %||% "", '"')
  paste0("https://www.ssoar.info/ssoar/discover?query=", URLencode(q, reserved = TRUE),
         "&filtertype=journal&filter_relational_operator=equals&filter=Zeitschrift+f%C3%BCr+Familienforschung")
}

# category name -> slug (from the OJS category list page)
spcoll <- read_html("data/raw/pages/spcoll.html")
cat_links <- html_elements(spcoll, ".pkp_structure_main a[href*='catalog/category/']")
cat_map <- setNames(sub(".*catalog/category/", "", html_attr(cat_links, "href")), trimws(html_text2(cat_links)))
cat_map <- cat_map[cat_map != "spcoll" & nzchar(names(cat_map))]

# ---- link rewriting for copied OJS html ---------------------------------------
static_map <- c(
  "about" = "/about.html", "about/editorialTeam" = "/editorial-team.html",
  "publicationpolicy" = "/publication-policy.html", "ethicsstatement" = "/ethics-statement.html",
  "about/privacy" = "/privacy.html", "submit" = "/submit.html", "AuthorGuidelines" = "/author-guidelines.html",
  "about/contact" = "/contact.html", "special-collections" = "/special-collections.html",
  "catalog/category/spcoll" = "/special-collections.html", "backissues" = "/archive.html",
  "issue/archive" = "/archive.html", "issue/current" = "/current.html", "index" = "/",
  "about/submissions" = "/submit.html", "search" = "/", "citref" = "/citation-guidelines.html"
)
rewrite_href <- function(h) {
  if (is.na(h)) return(h)
  if (grepl("^https?://ubp\\.uni-bamberg\\.de/jfr/?$", h)) return("/")
  if (!grepl("ubp\\.uni-bamberg\\.de/jfr/index\\.php/jfr", h)) return(h)
  path <- sub("^https?://ubp\\.uni-bamberg\\.de/jfr/index\\.php/jfr/?", "", h)
  anchor <- if (grepl("#", path)) sub("^[^#]*", "", path) else ""
  path <- sub("/$", "", sub("#.*$", "", sub("\\?.*$", "", path)))
  if (!nzchar(path)) return(paste0("/", anchor))
  if (path %in% names(static_map)) return(paste0(static_map[[path]], anchor))
  if (grepl("^issue/view/\\d+", path)) {
    id <- sub("^issue/view/(\\d+).*", "\\1", path)
    if (!is.null(issues[[id]])) return(issue_url(id))
  }
  if (grepl("^article/(view|download)/\\d+", path)) {
    aid <- sub("^article/(view|download)/(\\d+).*", "\\2", path)
    if (is_local_article(aid)) return(article_url(aid))
    if (!is.null(articles[[aid]])) return(ssoar_url(articles[[aid]]))
  }
  if (grepl("^catalog/category/", path)) {
    slug <- sub("^catalog/category/", "", path)
    if (slug %in% cat_map) return(paste0("/collections/", slug, ".html"))
    return("/special-collections.html")
  }
  if (grepl("^(submission|submissions|login|user)", path)) return("/submit.html")
  h
}
rewrite_links <- function(node) {
  for (a in xml_find_all(node, ".//a[@href]")) {
    xml_attr(a, "href") <- rewrite_href(xml_attr(a, "href"))
    # link texts that spell out an old OJS url
    if (grepl("^\\s*https?://ubp\\.uni-bamberg\\.de/jfr", xml_text(a))) {
      xml_text(a) <- if (grepl("publicationpolicy#ai", xml_text(a))) "AI policy" else "this page"
    }
  }
  # decode OJS e-mail obfuscation: document.write(unescape('%3c...'))
  for (s in xml_find_all(node, ".//script")) {
    code <- xml_text(s)
    if (grepl("unescape\\('", code)) {
      html <- URLdecode(sub(".*unescape\\('([^']*)'.*", "\\1", code))
      frag <- xml_find_first(read_html(paste0("<div>", html, "</div>")), "//body/div/*")
      if (!inherits(frag, "xml_missing")) xml_add_sibling(s, frag, .where = "before")
    }
    xml_remove(s)
  }
  node
}
inner_html <- function(node) paste(vapply(xml_contents(node), as.character, ""), collapse = "")

# ---- page writer --------------------------------------------------------------
quicklinks <- '<aside class="jfr-sidebar"><div class="jfr-quicklinks">
<p class="ql-title">Quick links</p>
<ul>
<li><i class="bi bi-file-earmark-text"></i> <a href="/author-guidelines.html">Author guidelines</a></li>
<li><i class="bi bi-grid-fill"></i> <a href="/special-collections.html">Special Collections</a></li>
<li><i class="bi bi-archive-fill"></i> <a href="/archive.html">Archive since 1989</a></li>
<li><i class="bi bi-megaphone-fill"></i> <a href="https://bsky.app/profile/familyresearch.bsky.social">JFR on Bluesky</a></li>
<li><i class="bi bi-info-circle-fill"></i> <a href="/notice.html">About this temporary site</a></li>
</ul>
</div></div>'
breadcrumb <- function(...) {
  items <- list(...)
  parts <- vapply(items, function(it) if (length(it) == 2) sprintf('<a href="%s">%s</a>', it[2], esc(it[1])) else esc(it[1]), "")
  paste0('<nav class="jfr-breadcrumb"><a href="/">Home</a><span class="sep">/</span>',
         paste(parts, collapse = '<span class="sep">/</span>'), "</nav>")
}
write_page <- function(path, title, html, head = "", show_title = TRUE, extra_yaml = "") {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  yml <- c("---", if (show_title) paste0("title: ", yaml_str(title)) else paste0("pagetitle: ", yaml_str(title)))
  # Quarto re-reads raw html as markdown: drop indentation and blank lines so
  # nothing turns into a code block or breaks div nesting
  html <- unlist(strsplit(paste(html, collapse = "\n"), "\n"))
  html <- trimws(html)
  html <- html[nzchar(html)]
  if (nzchar(head)) yml <- c(yml, "include-in-header:", "  - text: |", paste0("      ", strsplit(head, "\n")[[1]]))
  if (nzchar(extra_yaml)) yml <- c(yml, extra_yaml)
  yml <- c(yml, "---", "")
  # guard against pandoc treating raw html fences inside content
  body <- c("```{=html}", '<div class="jfr-layout"><div class="jfr-main">', html, "</div>", quicklinks, "</div>", "```", "")
  writeLines(enc2utf8(c(yml, body)), path, useBytes = TRUE)
}

# ---- article summaries (issue TOCs, collections) --------------------------------
galley_icon <- function(label, ct = "") {
  l <- tolower(label)
  if (grepl("replication|code|zip", l) || grepl("zip|rar", ct)) "bi-file-earmark-zip"
  else if (grepl("osf|link", l)) "bi-box-arrow-up-right" else "bi-file-earmark-pdf"
}
file_for <- function(aid, gid) {
  for (f in files) if (identical(f$article, aid) && identical(f$galley_id %||% "", gid %||% "")) return(f)
  NULL
}
files_by_article <- split(files, vapply(files, `[[`, "", "article"))
galley_href <- function(aid, g, from_article_page = FALSE) {
  f <- NULL
  for (x in files_by_article[[aid]] %||% list()) if (identical(x$galley_id %||% "", g$galley_id %||% "") && identical(x$label, g$label)) f <- x
  if (is.null(f)) return(NA_character_)
  if (!is.null(f$external_url)) return(f$external_url)
  if (is.null(f$path)) return(NA_character_)
  if (from_article_page) paste0("files/", basename(f$path)) else paste0("/", f$path)
}
author_line <- function(a) paste(vapply(a$authors, function(x) x$name %||% "", ""), collapse = ", ")
article_summary <- function(aid) {
  a <- articles[[aid]]
  if (is.null(a)) return("")
  local <- is_local_article(aid)
  title_html <- esc(a$title)
  if (!is.null(a$subtitle) && !is.na(a$subtitle)) title_html <- paste0(title_html, ": ", esc(a$subtitle))
  link <- if (local) article_url(aid) else ssoar_url(a)
  btns <- ""
  if (local) {
    main <- Filter(function(g) !isTRUE(g$supplementary), a$galleys)
    btns <- paste(vapply(main, function(g) {
      h <- galley_href(aid, g); if (is.na(h)) return("")
      sprintf('<a class="jfr-galley" href="%s"><i class="bi %s"></i>%s</a>', h, galley_icon(g$label), esc(g$label))
    }, ""), collapse = "")
  } else if (grepl("^\\s*Editorial\\b", a$title %||% "", ignore.case = TRUE)) {
    # editorials before 2020 are not deposited at SSOAR
    link <- NA
    btns <- '<span class="jfr-galley jfr-galley-disabled"><i class="bi bi-clock"></i>Temporarily not available for download</span>'
  } else {
    btns <- sprintf('<a class="jfr-galley" href="%s"><i class="bi bi-box-arrow-up-right"></i>Full text at SSOAR</a>', link)
  }
  pages <- if (!is.null(a$pages) && !is.na(a$pages)) sprintf('<span class="pages">%s</span>', esc(a$pages)) else ""
  title_el <- if (is.na(link)) title_html else sprintf('<a href="%s">%s</a>', link, title_html)
  sprintf('<div class="jfr-article-summary"><p class="title">%s</p><div class="authors">%s %s</div><div>%s</div></div>',
          title_el, esc(author_line(a)), pages, btns)
}

# ---- issue pages ---------------------------------------------------------------
issue_body <- function(id) {
  is <- issues[[id]]
  local <- (is$year %||% 0) >= MIN_YEAR
  h <- c(breadcrumb(c("Archive", "/archive.html"), c(is$title)))
  h <- c(h, sprintf("<h1>%s</h1>", esc(is$title)))
  meta <- c()
  if (!is.null(is$doi) && !is.na(is$doi)) meta <- c(meta, sprintf('<p><strong>DOI:</strong> <a href="%1$s">%1$s</a></p>', is$doi))
  if (!is.null(is$published) && !is.na(is$published)) meta <- c(meta, sprintf("<p><strong>Published:</strong> %s</p>", esc(is$published)))
  h <- c(h, '<div class="jfr-issue-meta">', meta, "</div>")
  if (!is.null(is$description) && !is.na(is$description) && nzchar(trimws(is$description))) {
    d <- read_html(paste0("<div>", is$description, "</div>")) |> xml_find_first("//body/div")
    h <- c(h, '<div class="jfr-issue-description">', inner_html(rewrite_links(d)), "</div>")
  }
  if (!local) {
    h <- c(h, sprintf('<div class="jfr-ssoar-note"><strong>Full texts of issues published before 2020</strong> are available from the Social Science Open Access Repository (SSOAR). The links below open the matching record at SSOAR. You can also <a href="%s">browse all issues of the Zeitschrift für Familienforschung at SSOAR</a>.</div>', SSOAR_JOURNAL))
  }
  for (s in is$sections) {
    h <- c(h, sprintf('<h2 class="jfr-section-heading">%s</h2>', esc(s$name %||% "Articles")))
    h <- c(h, vapply(unlist(s$articles), article_summary, ""))
  }
  paste(h, collapse = "\n")
}
for (id in names(issues)) {
  is <- issues[[id]]
  head <- sprintf('<link rel="canonical" href="%sissue/view/%s">', OJS, id)
  write_page(file.path("issues", paste0(issue_slug(is), ".qmd")), is$title, issue_body(id), head = head, show_title = FALSE)
}
message("Issue pages: ", length(issues))

# current = most recent issue
cur <- names(issues)[order(-vapply(issues, function(i) i$year %||% 0L, 0L), -as.integer(names(issues)))][1]
write_page("current.qmd", issues[[cur]]$title, issue_body(cur), show_title = FALSE,
           head = sprintf('<link rel="canonical" href="%sissue/current">', OJS))

# ---- article pages (2020+) -----------------------------------------------------
orcid_icon <- '<svg width="14" height="14" viewBox="0 0 256 256" style="vertical-align:-2px;margin-right:4px"><circle cx="128" cy="128" r="128" fill="#A6CE39"/><g fill="#fff"><rect x="70" y="80" width="18" height="100"/><circle cx="79" cy="60" r="11"/><path d="M108 80h40c38 0 56 24 56 50s-20 50-56 50h-40zm18 16v68h22c26 0 38-16 38-34 0-17-11-34-38-34z"/></g></svg>'
n_art <- 0
for (aid in names(articles)) {
  if (!is_local_article(aid)) next
  a  <- articles[[aid]]
  is <- issues[[a$issue]]
  title <- a$title %||% ""
  if (!is.null(a$subtitle) && !is.na(a$subtitle)) title <- paste0(title, ": ", a$subtitle)

  authors <- paste(vapply(a$authors, function(x) {
    paste0('<div class="jfr-author"><div class="name">', esc(x$name), "</div>",
           if (!is.null(x$affiliation) && !is.na(x$affiliation)) paste0('<div class="aff">', esc(x$affiliation), "</div>") else "",
           if (!is.null(x$orcid) && !is.na(x$orcid)) sprintf('<div class="orcid">%s<a href="%2$s">%2$s</a></div>', orcid_icon, x$orcid) else "",
           "</div>")
  }, ""), collapse = "")

  abstract <- a$abstract_html %||% ""
  abstract <- sub('<h2 class="label">\\s*Abstract\\s*</h2>', "", abstract)

  refs <- unlist(a$references)
  refs_html <- if (length(refs)) paste0('<div class="jfr-block"><details class="jfr-references"><summary>References</summary>',
                                        paste0("<p>", esc(refs), "</p>", collapse = ""), "</details></div>") else ""

  main_g  <- Filter(function(g) !isTRUE(g$supplementary), a$galleys)
  suppl_g <- Filter(function(g) isTRUE(g$supplementary), a$galleys)
  gl <- function(gs, cls) paste(vapply(gs, function(g) {
    h <- galley_href(aid, g, from_article_page = TRUE); if (is.na(h)) return("")
    sprintf('<a class="%s" href="%s"><i class="bi %s"></i> %s</a>', cls, h, galley_icon(g$label), esc(g$label))
  }, ""), collapse = "")

  cats <- unlist(a$categories)
  cats_html <- if (length(cats)) paste0('<div class="jfr-block"><p class="jfr-label">Categories</p>',
    paste(vapply(cats, function(cn) { s <- cat_map[cn]; if (is.na(s)) esc(cn) else sprintf('<a href="/collections/%s.html">%s</a>', s, esc(cn)) }, ""), collapse = "<br>"), "</div>") else ""

  doi_url <- if (!is.null(a$doi) && !is.na(a$doi)) paste0("https://doi.org/", a$doi) else NA
  side <- c(
    '<div class="jfr-block">', gl(main_g, "jfr-galley"), "</div>",
    if (length(suppl_g)) c('<div class="jfr-block jfr-suppl"><p class="jfr-label">Additional Files</p>', gl(suppl_g, ""), "</div>"),
    sprintf('<div class="jfr-block"><p class="jfr-label">Published</p>%s</div>', esc(a$published)),
    if (!is.null(a$citation_html) && !is.na(a$citation_html)) sprintf('<div class="jfr-block jfr-citation"><p class="jfr-label">How to Cite</p>%s</div>', a$citation_html),
    sprintf('<div class="jfr-block"><p class="jfr-label">Issue</p><a href="%s">%s</a></div>', issue_url(a$issue), esc(is$title)),
    sprintf('<div class="jfr-block"><p class="jfr-label">Section</p>%s</div>', esc(a$section)),
    cats_html,
    '<div class="jfr-block"><p class="jfr-label">License</p><a href="https://creativecommons.org/licenses/by/4.0"><img src="https://i.creativecommons.org/l/by/4.0/88x31.png" alt="CC BY 4.0" style="margin-bottom:.4rem"></a><br>This work is licensed under a <a href="https://creativecommons.org/licenses/by/4.0">Creative Commons Attribution 4.0 International License</a>.</div>'
  )
  mainc <- c(
    sprintf('<div class="jfr-block">%s</div>', authors),
    if (!is.na(doi_url)) sprintf('<div class="jfr-block"><strong>DOI:</strong> <a href="%1$s">%1$s</a></div>', doi_url),
    if (length(unlist(a$keywords))) sprintf('<div class="jfr-block"><strong>Keywords:</strong> %s</div>', esc(paste(unlist(a$keywords), collapse = ", "))),
    sprintf('<div class="jfr-block jfr-abstract"><h2 style="font-size:1.14rem">Abstract</h2>%s</div>', abstract),
    refs_html
  )
  html <- c(
    '<div class="jfr-article">',
    breadcrumb(c("Archive", "/archive.html"), c(is$title, issue_url(a$issue)), c(a$section %||% "Articles")),
    sprintf("<h1>%s</h1>", esc(title)),
    '<div class="jfr-article-grid"><div class="jfr-main-col">', mainc, '</div><div class="jfr-side-col">', side, "</div></div></div>"
  )

  pdf <- NA
  for (g in main_g) { h <- galley_href(aid, g); if (!is.na(h) && grepl("\\.pdf$", h, ignore.case = TRUE)) { pdf <- h; break } }
  head <- c(
    sprintf('<link rel="canonical" href="%sarticle/view/%s">', OJS, aid),
    sprintf('<meta name="citation_title" content="%s">', esc(title)),
    vapply(a$authors, function(x) sprintf('<meta name="citation_author" content="%s">', esc(x$name)), ""),
    '<meta name="citation_journal_title" content="Journal of Family Research">',
    '<meta name="citation_issn" content="2699-2337">',
    if (!is.null(a$volume) && !is.na(a$volume)) sprintf('<meta name="citation_volume" content="%s">', esc(a$volume)),
    if (!is.null(a$number) && !is.na(a$number)) sprintf('<meta name="citation_issue" content="%s">', esc(a$number)),
    if (!is.null(a$first_page) && !is.na(a$first_page)) sprintf('<meta name="citation_firstpage" content="%s">', esc(a$first_page)),
    if (!is.null(a$last_page) && !is.na(a$last_page)) sprintf('<meta name="citation_lastpage" content="%s">', esc(a$last_page)),
    if (!is.null(a$published) && !is.na(a$published)) sprintf('<meta name="citation_publication_date" content="%s">', gsub("-", "/", a$published)),
    if (!is.null(a$doi) && !is.na(a$doi)) sprintf('<meta name="citation_doi" content="%s">', esc(a$doi)),
    if (!is.na(pdf)) sprintf('<meta name="citation_pdf_url" content="%s%s">', SITE_URL, pdf)
  )
  write_page(file.path("articles", paste0("jfr-", aid), "index.qmd"), title, paste(html, collapse = "\n"),
             head = paste(head, collapse = "\n"), show_title = FALSE)
  n_art <- n_art + 1
}
message("Article pages: ", n_art)

# ---- special collections ---------------------------------------------------------
for (cn in names(cat_map)) {
  slug <- cat_map[[cn]]
  aids <- names(articles)[vapply(articles, function(a) cn %in% unlist(a$categories), TRUE)]
  aids <- aids[order(-as.integer(aids))]
  desc <- ""
  f <- file.path("data/raw/pages", paste0("cat_", slug, ".html"))
  if (file.exists(f)) {
    dn <- html_element(read_html(f), ".about_section .description")
    if (length(dn) && nzchar(trimws(html_text2(dn)))) desc <- inner_html(rewrite_links(dn))
  }
  html <- c(breadcrumb(c("Special Collections", "/special-collections.html"), c(cn)),
            sprintf("<h1>%s</h1>", esc(cn)), sprintf('<p class="text-muted">%d Items</p>', length(aids)), desc,
            '<h2 class="jfr-section-heading">All Items</h2>', vapply(aids, article_summary, ""))
  write_page(file.path("collections", paste0(slug, ".qmd")), cn, paste(html, collapse = "\n"), show_title = FALSE,
             head = sprintf('<link rel="canonical" href="%scatalog/category/%s">', OJS, slug))
}
message("Collections: ", length(cat_map))

# ---- static pages copied from OJS ------------------------------------------------
page_node <- function(file) {
  d <- read_html(file.path("data/raw/pages", paste0(file, ".html")))
  p <- html_element(d, ".pkp_structure_main .page")
  for (n in xml_find_all(p, ".//nav[contains(@class,'cmp_breadcrumbs')] | .//h1")) xml_remove(n)
  rewrite_links(p)
}
static_page <- function(file, out, title, crumb = title, before = "", after = "", node_fun = identity) {
  p <- node_fun(page_node(file))
  html <- c(breadcrumb(c(crumb)), sprintf('<h1 class="jfr-page-title">%s</h1>', esc(title)), before, inner_html(p), after)
  write_page(out, title, paste(html, collapse = "\n"), show_title = FALSE)
}

static_page("about", "about.qmd", "About the Journal")
static_page("editorialTeam", "editorial-team.qmd", "Editorial Team")
static_page("publicationpolicy", "publication-policy.qmd", "Publication policy")
static_page("ethicsstatement", "ethics-statement.qmd", "Ethics Statement")
static_page("AuthorGuidelines", "author-guidelines.qmd", "Author Guidelines",
            before = '<div class="jfr-notice"><p class="k">Please note</p><p>Our submission system is offline until January 6, 2027. <strong>New submissions and resubmissions will be possible again from January 7, 2027.</strong> All deadlines will be extended by the length of the shutdown.</p></div>')
static_page("citref", "citation-guidelines.qmd", "Citation and reference guidelines")
static_page("special_collections","special-collections.qmd", "Special Collections")
static_page("contact", "contact.qmd", "Contact",
            before = '<div class="jfr-notice"><p class="k">During the shutdown</p><p>The editorial office remains reachable by e-mail at <a href="mailto:jfr@ifb.uni-bamberg.de">jfr@ifb.uni-bamberg.de</a>. Reviewers can send their reports to this address; we will enter them into the system for you.</p></div>')

privacy_note <- '<div class="jfr-notice"><p class="k">This temporary website</p><p>From December 18, 2026 to January 6, 2027, the Journal of Family Research is served from this temporary website, hosted via GitHub Pages (GitHub Inc., USA). When you visit it, GitHub processes technical data such as your IP address in server logs to deliver the pages securely. This website sets no cookies and uses no tracking or analytics. There is no user registration or login on this site; the statement below refers to the regular journal system.</p></div>'
static_page("privacy", "privacy.qmd", "Data Privacy Policy", before = privacy_note)

# ---- statement from the editor (full text; used on home, submit and notice page) ----
statement_body <- paste0(
  '<p>Because of the current IT security situation, University of Bamberg IT will take the JFR\'s online system (OJS) offline from December 18, 2026, to January 6, 2027 (Berlin time). This is a precautionary measure. No JFR data has been compromised. University IT says the current threat level leaves no alternative. In addition, reduced staffing over the holidays means the system cannot be monitored as usual during this period.</p>',
  '<h3>What this means for you</h3><ul>',
  '<li><strong>Readers:</strong> All journal activity through the online system is paused while it is offline. This temporary website keeps our published articles accessible throughout: all articles from 2020 on, including appendices and replication files, are available here. Articles from 1989 to 2019 are linked to their full texts at the <a href="', SSOAR_JOURNAL, '">Social Science Open Access Repository (SSOAR)</a>.</li>',
  '<li><strong>Reviewers:</strong> You may send your reports by email to <a href="mailto:jfr@ifb.uni-bamberg.de">jfr@ifb.uni-bamberg.de</a>. We will enter them into the system for you.</li>',
  '<li><strong>Authors:</strong> Please hold new submissions and resubmissions until January 7, 2027. All deadlines will, of course, be extended by the length of the shutdown.</li></ul>',
  '<p>We admit this is a mixed blessing. We are glad to have a university IT team that takes security this seriously, even if the timing puts a strain on our workflows. But it is also the other side of what makes JFR possible. Our non-commercial home at the University of Bamberg is exactly what allows us to be a free, diamond open access journal, independent of large publishers. We think that is worth a few quiet weeks.</p>',
  '<p>Thank you for your patience. We wish you a restful holiday season.</p>',
  '<p class="jfr-signature"><strong>Henriette Engelhardt-Wölfler</strong><br>Editor-in-chief of the Journal of Family Research</p>'
)
statement_title <- "Statement from the Editor: Temporary Shutdown of the JFR Online System"
statement_box <- function(kicker) paste0('<div class="jfr-notice"><p class="k">', kicker, '</p><h2>', statement_title,
  ' (December 18, 2026, to January 6, 2027, Berlin time)</h2>', statement_body, '</div>')

write_page("notice.qmd", statement_title, paste0(breadcrumb(c("Statement from the Editor")),
  '<h1 class="jfr-page-title">', statement_title, '</h1><p class="text-muted">December 18, 2026, to January 6, 2027, Berlin time</p>',
  '<div class="jfr-statement">', statement_body, '</div>'), show_title = FALSE)

# submit: replace the "make a new submission" hero with the full statement
submit_notice <- statement_box("Submissions paused until January 7, 2027")
static_page("submit", "submit.qmd", "Submit", before = submit_notice, node_fun = function(p) {
  hero <- xml_find_first(p, "./div[1]")
  if (!inherits(hero, "xml_missing") && grepl("submission", xml_text(hero), ignore.case = TRUE)) xml_remove(hero)
  for (a in xml_find_all(p, ".//a[contains(@href,'/submit.html') and not(contains(@href,'#'))]")) {
    if (grepl("new submission|submissions", xml_text(a), ignore.case = TRUE)) xml_remove(a)
  }
  p
})

# ---- home page -----------------------------------------------------------------
home <- read_html("data/raw/pages/index.html") |> html_element(".additional_content") |> rewrite_links()
for (p in xml_find_all(home, ".//p")) {
  t <- xml_text(p)
  if (grepl("^\\s*Empirical analyses, methodological innovations, and state-of-the-art reviews in family research", t))
    xml_text(p) <- "Empirical analyses, methodological innovations, and state-of-the-art reviews in family research. Submissions reopen on January 7, 2027."
  if (grepl("^\\s*Every article since 1989 is freely available", t))
    xml_text(p) <- "Every article since 1989 is freely available. Articles from 2020 on are hosted here; earlier volumes are available via SSOAR."
}
home_notice <- statement_box("You are viewing a temporary website")
write_page("index.qmd", "Journal of Family Research", paste(home_notice, inner_html(home), sep = "\n"), show_title = FALSE)

# ---- archive -------------------------------------------------------------------
ar <- page_node("backissues")
# the decade blocks in OJS are collapsed <details>; keep them open for the local volumes
html <- c(breadcrumb(c("Archive")), '<h1 class="jfr-page-title">Archive</h1>',
          sprintf('<div class="jfr-ssoar-note"><strong>Note:</strong> On this temporary website, articles from 2020 on are available in full, including appendices and replication files. Issues from 1989 to 2019 list their articles with links to the full texts at the Social Science Open Access Repository (SSOAR). <a href="%s">Browse all issues of the Zeitschrift für Familienforschung at SSOAR →</a></div>', SSOAR_JOURNAL),
          inner_html(ar))
write_page("archive.qmd", "Archive", paste(html, collapse = "\n"), show_title = FALSE)

message("Done.")
