# Pass of washr 1.3.2 over one published data package. No version change,
# no data change, no push. Usage:
#   Rscript pass.R <package dir> <inputs.csv> <out dir> [--with-unconfirmed]
# Writes <out dir>/<package>.json with the result and the readiness tables.
args <- commandArgs(trailingOnly = TRUE)
pkg_dir <- normalizePath(args[[1]]); inputs <- normalizePath(args[[2]])
out_dir <- normalizePath(args[[3]]); unconfirmed <- "--with-unconfirmed" %in% args
# 1.3.2 is the first version that points the download links at the release
# tag only once the tag exists; 26 of the 49 packages have no tag for the
# version on their main branch.
# WASHR_PASS_MIN lowers the floor for a dry run with a build of the dev branch.
stopifnot(utils::packageVersion("washr") >= Sys.getenv("WASHR_PASS_MIN", "1.3.2"))
setwd(pkg_dir)
pkg <- unname(read.dcf("DESCRIPTION", fields = "Package")[[1]])
res <- list(package = pkg, washr = as.character(utils::packageVersion("washr")),
            notes = character(), stop = character())
note <- function(...) res$notes <<- c(res$notes, paste0(...))
halt <- function(...) res$stop <<- c(res$stop, paste0(...))
finish <- function() {
  jsonlite::write_json(res, file.path(out_dir, paste0(pkg, ".json")),
                       auto_unbox = TRUE, pretty = TRUE, na = "null")
  quit(status = if (length(res$stop)) 2L else 0L)
}
data_files <- function() {
  dirs <- intersect(c("data", "inst/extdata", "data-raw"), list.dirs(".", full.names = FALSE))
  f <- list.files(dirs, recursive = TRUE, full.names = TRUE)
  tools::md5sum(f)
}
readiness <- function() {
  r <- as.data.frame(washr::check_publication_readiness("."))
  r[, intersect(c("id", "area", "status", "detail"), names(r))]
}

version0 <- as.character(desc::desc_get_version())
date0 <- unname(desc::desc_get_field("Date", default = NA))
files0 <- data_files()

# a dollar sign in dictionary text breaks the site build through the JSON-LD
if (file.exists("data-raw/dictionary.csv")) {
  dict <- readLines("data-raw/dictionary.csv", warn = FALSE)
  if (any(grepl("$", dict, fixed = TRUE))) halt("dollar sign in data-raw/dictionary.csv")
} else halt("no data-raw/dictionary.csv")
if (length(res$stop)) finish()

before <- readiness()

# the download links of the metadata point at the tag v<version> of a release
dev_version <- length(unclass(desc::desc_get_version())[[1]]) > 3
tags <- tryCatch(system2("git", c("ls-remote", "--tags", "origin"), stdout = TRUE, stderr = FALSE),
                 error = function(e) character())
has_tag <- any(grepl(paste0("refs/tags/v", version0, "$"), tags))
res$version <- version0; res$has_tag <- has_tag; res$dev_version <- dev_version
if (!dev_version && !has_tag) note("no tag v", version0, " on GitHub: the download links in the metadata lead nowhere until the tag exists")

# 1 the X-schema.org fields, only where the package has none
inp <- utils::read.csv(inputs, stringsAsFactors = FALSE, na.strings = character())
row <- inp[inp$package == pkg, , drop = FALSE]
set_field <- function(field, value) {
  if (!nzchar(value)) return(invisible())
  if (!is.na(desc::desc_get_field(field, default = NA))) {
    note(field, " kept as it was"); return(invisible())
  }
  desc::desc_set(field, value, normalize = FALSE); note(field, " set")
}
if (nrow(row) == 1) {
  set_field("X-schema.org-keywords", row$keywords)
  set_field("X-schema.org-spatialCoverage", row$spatial)
  set_field("X-schema.org-temporalCoverage", row$temporal)
  if (nzchar(row$based_on)) {
    if (identical(row$based_on_confirmed, "yes") || unconfirmed) {
      set_field("X-schema.org-isBasedOn", row$based_on)
    } else note("source article not written: not confirmed")
  }
}

# 2 the washr functions, in vignette order
step <- function(label, expr) {
  tryCatch(force(expr), error = function(e) halt(label, ": ", conditionMessage(e)))
}
step("update_description", washr::update_description())
readme0 <- if (file.exists("README.Rmd")) readLines("README.Rmd", warn = FALSE)
step("update_citation", washr::update_citation(build = FALSE))
if (!is.null(readme0)) {
  readme1 <- readLines("README.Rmd", warn = FALSE)
  badge <- function(x) sum(grepl("zenodo.org/badge", x, fixed = TRUE))
  if (!identical(readme0, readme1)) {
    if (badge(readme0) >= 1 && badge(readme1) > badge(readme0)) {
      writeLines(readme0, "README.Rmd"); note("second DOI badge from update_citation() removed")
    } else note("update_citation() changed README.Rmd")
  }
}
step("update_metadata", washr::update_metadata())
step("update_website", washr::update_website())

# 3 the sentence that links metadata.jsonld, in README.Rmd and README.md alike
site <- character()
if (file.exists("_pkgdown.yml")) {
  site <- sub("^url:\\s*", "", grep("^url:\\s*https?://", readLines("_pkgdown.yml", warn = FALSE), value = TRUE))
}
if (!length(site)) site <- grep("github\\.io", trimws(strsplit(desc::desc_get_field("URL", default = ""), ",")[[1]]), value = TRUE)
if (length(site) && file.exists("pkgdown/assets/metadata.jsonld")) {
  site <- sub("/?$", "/", site[[1]])
  sentence <- c("The schema.org metadata of the package, in machine readable form, are at",
                paste0("[metadata.jsonld](", site, "metadata.jsonld)."), "")
  for (f in c("README.Rmd", "README.md")) {
    if (!file.exists(f)) { note(f, " missing"); next }
    x <- readLines(f, warn = FALSE)
    if (any(grepl("metadata.jsonld", x, fixed = TRUE))) { note(f, ": sentence already there"); next }
    at <- grep("^Please cite this package using", x)
    if (length(at) == 1) {
      writeLines(append(x, sentence, after = at - 1), f)
      next
    }
    # no such line: the sentence follows the publisher line of the Citation section
    at <- grep("^Published by openwashdata", x)
    if (length(at) != 1) { note(f, ": no anchor for the metadata sentence, not inserted"); next }
    end <- at
    while (end < length(x) && nzchar(trimws(x[[end + 1]]))) end <- end + 1
    writeLines(append(x, c("", sentence[1:2]), after = end), f)
  }
} else note("no site URL or no metadata.jsonld: sentence not inserted")

after <- readiness()

# 4 stop conditions
if (!identical(as.character(desc::desc_get_version()), version0)) halt("version changed")
if (!identical(unname(desc::desc_get_field("Date", default = NA)), date0)) halt("Date changed")
files1 <- data_files()
changed <- union(setdiff(names(files1), names(files0)),
                 names(files0)[files0 != files1[names(files0)] | is.na(files1[names(files0)])])
if (length(changed)) halt("data files changed: ", paste(changed, collapse = ", "))
m <- merge(before, after, by = "id", suffixes = c("_before", "_after"), all = TRUE)
worse <- m$id[!is.na(m$status_after) & m$status_after == "fail" &
              (is.na(m$status_before) | m$status_before != "fail")]
if (length(worse)) halt("readiness items that fail now and did not before: ", paste(worse, collapse = ", "))

res$readiness <- m[, c("id", "status_before", "status_after", "detail_after")]
res$fail_after <- m$id[!is.na(m$status_after) & m$status_after == "fail"]
res$fixed <- m$id[!is.na(m$status_before) & m$status_before == "fail" & m$status_after != "fail"]
finish()
