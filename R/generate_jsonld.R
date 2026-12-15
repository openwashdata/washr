# Internal builder behind update_metadata(): derives a schema.org Dataset
# description from the canonical sources of a data package. Nothing here is
# hand edited; every value has a source file, and the fields without a value
# are returned in the "blank" attribute together with where to fill them.
#
# Sources (decision document dev/metadata-2026-08/decision-canonical-sources.md,
# amendment of 2026-09-02):
#   DESCRIPTION            name, description, version, date, license, URLs,
#                          keywords, coverage and source DOIs
#                          (X-schema.org-* fields),
#                          creators, maintainer, funder and publisher (Authors@R),
#                          the website and the data catalogue of the
#                          organisation (Config/washr/home and catalog),
#                          the organisations above the publisher
#                          (Config/washr/parent-organizations)
#   data-raw/dictionary.csv  datasets and variables
#   CITATION.cff           DOI
#   inst/extdata           one distribution per file that belongs to a dataset
#
# @noRd
build_dataset_jsonld <- function(path = ".") {
  desc_file <- file.path(path, "DESCRIPTION")
  blank <- character()
  note_blank <- function(field, where) blank[[field]] <<- where

  field <- function(key) {
    desc::desc_get_field(key, default = "", file = desc_file)
  }

  pkg <- field("Package")
  title <- field("Title")
  description <- field("Description")
  version <- field("Version")
  date <- field("Date")
  license <- field("License")
  keywords <- split_field(field("X-schema.org-keywords"))
  spatial <- field("X-schema.org-spatialCoverage")
  temporal <- field("X-schema.org-temporalCoverage")
  based_on <- source_dois(desc_file)
  authors <- tryCatch(desc::desc_get_authors(file = desc_file),
                      error = function(e) NULL)

  if (identical(date, "")) {
    note_blank("datePublished", "set Date in DESCRIPTION (update_description() does this)")
  }
  if (length(keywords) == 0) {
    note_blank("keywords", "set X-schema.org-keywords in DESCRIPTION (comma separated)")
  }
  if (identical(spatial, "")) {
    note_blank("spatialCoverage", "set X-schema.org-spatialCoverage in DESCRIPTION (e.g., Kampala, Uganda)")
  }
  if (identical(temporal, "")) {
    note_blank("temporalCoverage", "set X-schema.org-temporalCoverage in DESCRIPTION (e.g., 2022-03-01/2022-09-30)")
  }

  # Repository and site from the DESCRIPTION URL field
  repo_url <- github_repo_url(path)
  site_url <- pkg_site_url(path, pkgdown = FALSE)
  if (is.null(site_url)) site_url <- repo_url
  if (is.null(repo_url)) {
    note_blank("url", "add the GitHub repository to URL in DESCRIPTION (update_description() does this)")
  }
  org <- if (!is.null(repo_url)) basename(dirname(repo_url)) else NULL
  repo <- if (!is.null(repo_url)) basename(repo_url) else NULL

  # DOI from CITATION.cff
  cff_file <- file.path(path, "CITATION.cff")
  doi <- NULL
  if (file.exists(cff_file)) {
    cff <- cffr::cff_read(cff_file)
    doi <- cff$doi
  }
  if (is.null(doi) || identical(doi, "")) {
    doi <- NULL
    note_blank("identifier (DOI)", "run update_citation(doi = ...) after the release is deposited")
  }

  # People and organisations from Authors@R
  people <- authors_jsonld(authors)
  if (length(people$creator) == 0) {
    note_blank("creator", "add persons with role aut or cre to Authors@R in DESCRIPTION")
  }
  # The publisher is the copyright holder in Authors@R, else the
  # organisation, with its website when DESCRIPTION names one (#145)
  home <- pkg_config("home", path)
  publisher <- people$publisher
  if (is.null(publisher) && !is.null(org)) {
    publisher <- list("@type" = "Organization", name = org,
                      url = if (is_set(home)) home else paste0("https://github.com/", org))
  }
  # The organisations above the publisher, nearest first, nest under it as a
  # parentOrganization chain on both paths (#153). The links up to and
  # including the publisher itself are skipped, so a cph publisher never
  # names its own group as its parent.
  chain <- parent_organizations(path)
  if (!is.null(publisher)) chain <- chain_above(chain, publisher$name)
  parents <- parent_organizations_jsonld(chain)
  if (!is.null(publisher) && !is.null(parents)) {
    publisher$parentOrganization <- parents
  }
  # The data catalogue of the organisation, where dataset search engines
  # file the package (#145)
  catalog <- pkg_config("catalog", path)
  catalog <- if (is_set(catalog) && !is.null(org)) {
    list("@type" = "DataCatalog", name = org, url = catalog)
  }

  # Datasets and variables from the dictionary
  dictionary <- read_dictionary(path)
  datasets <- unique(tools::file_path_sans_ext(dictionary$file_name))
  if (length(datasets) == 0) {
    note_blank("variableMeasured", "the dictionary in data-raw/dictionary.csv has no rows")
  }
  variables <- variables_jsonld(dictionary, datasets)
  n_blank_desc <- sum(is.na(dictionary$description) | trimws(dictionary$description) == "")
  if (n_blank_desc > 0) {
    note_blank("variable descriptions",
               paste0(n_blank_desc, " description(s) are blank in data-raw/dictionary.csv"))
  }

  # Distributions from the files that exist in inst/extdata
  ref <- download_ref(version, path)
  if (!identical(ref, release_ref(version))) {
    ui_info(paste0("No tag {.val {release_ref(version)}} in this repository yet: the download links ",
                   "point at the main branch. Run {.fun update_metadata} again after the release."))
  }
  dist <- distributions_jsonld(path, datasets, org, repo, ref = ref)
  if (length(dist$distribution) == 0) {
    note_blank("distribution", "export the datasets to inst/extdata (csv, xlsx, csv.gz)")
  }
  if (length(dist$ignored) > 0) {
    note_blank("inst/extdata files not matching a dataset",
               paste(dist$ignored, collapse = ", "))
  }

  out <- list(
    "@context" = "https://schema.org",
    "@type" = "Dataset",
    name = title,
    alternateName = pkg,
    description = description,
    version = version,
    url = site_url,
    sameAs = if (!is.null(doi)) paste0("https://doi.org/", doi),
    identifier = doi,
    datePublished = if (!identical(date, "")) date,
    license = if (!identical(license, "")) license_url(license),
    isAccessibleForFree = TRUE,
    keywords = if (length(keywords)) I(keywords),
    creator = if (length(people$creator)) people$creator,
    maintainer = people$maintainer,
    publisher = publisher,
    includedInDataCatalog = catalog,
    funder = if (length(people$funder)) people$funder,
    spatialCoverage = if (!identical(spatial, "")) list("@type" = "Place", name = spatial),
    temporalCoverage = if (!identical(temporal, "")) temporal,
    isBasedOn = if (length(based_on)) I(paste0("https://doi.org/", based_on)),
    variableMeasured = if (length(variables)) variables,
    distribution = if (length(dist$distribution)) dist$distribution
  )
  out <- out[!vapply(out, is.null, logical(1))]
  attr(out, "blank") <- blank
  out
}

# Split a comma separated DESCRIPTION field into a trimmed character vector.
split_field <- function(x) {
  if (is.null(x) || identical(x, "")) return(character())
  parts <- trimws(strsplit(x, ",")[[1]])
  parts[parts != ""]
}

read_dictionary <- function(path = ".") {
  dictionary <- utils::read.csv(file.path(path, "data-raw", "dictionary.csv"),
                                stringsAsFactors = FALSE, encoding = "UTF-8",
                                na.strings = c("", "NA"))
  needed <- c("file_name", "variable_name", "description")
  missing <- setdiff(needed, names(dictionary))
  if (length(missing)) {
    cli::cli_abort("{.path data-raw/dictionary.csv} lacks {length(missing)} column{?s}: {.val {missing}}.")
  }
  dictionary
}

# Creators (aut, cre), maintainer (cre), funder (fnd) and publisher (cph) from
# a person vector. A person without a family name is treated as an organisation,
# with its ROR comment key as @id.
authors_jsonld <- function(authors) {
  creator <- list()
  funder <- list()
  maintainer <- NULL
  publisher <- NULL
  for (i in seq_along(authors)) {
    p <- authors[i]
    roles <- p$role
    entity <- person_jsonld(p)
    if (any(c("aut", "cre") %in% roles)) creator[[length(creator) + 1]] <- entity
    if ("cre" %in% roles && is.null(maintainer)) {
      maintainer <- entity
      if (!is.null(p$email)) maintainer$email <- p$email
    }
    if ("fnd" %in% roles) funder[[length(funder) + 1]] <- entity
    if ("cph" %in% roles && is.null(publisher)) publisher <- entity
  }
  list(creator = creator, maintainer = maintainer, funder = funder,
       publisher = publisher)
}

person_jsonld <- function(p) {
  given <- p$given
  family <- p$family
  comment <- p$comment
  if (is.null(family)) {
    out <- list("@type" = "Organization")
    # An organisation (cph, fnd) names its ROR in the comment field, as
    # utils::person() documents it: the identifier or its URL (#153)
    if (!is.null(comment) && "ROR" %in% names(comment)) {
      ror <- trimws(comment[["ROR"]])
      out[["@id"]] <- if (grepl("^https?://", ror)) ror else paste0("https://ror.org/", ror)
    }
    out$name <- paste(given, collapse = " ")
    return(out)
  }
  out <- list("@type" = "Person",
              givenName = paste(given, collapse = " "),
              familyName = family,
              name = paste(c(given, family), collapse = " "))
  if (!is.null(comment) && "ORCID" %in% names(comment)) {
    out$sameAs <- paste0("https://orcid.org/", comment[["ORCID"]])
  }
  if (!is.null(comment) && "affiliation" %in% names(comment)) {
    out$affiliation <- list("@type" = "Organization", name = comment[["affiliation"]])
  }
  out
}

# The part of a parent organisations chain above the publisher: the entry
# that names the publisher and every entry before it are dropped. An entry
# names the publisher when the names agree, ignoring case and surrounding
# whitespace, or when the publisher name starts with the entry name and a
# comma ("Global Health Engineering, ETH Zurich" and "Global Health
# Engineering"). A publisher outside the chain keeps the whole chain (#153).
chain_above <- function(chain, publisher) {
  if (length(chain) == 0 || is.null(publisher)) return(chain)
  pub <- tolower(trimws(publisher))
  hits <- which(vapply(chain, function(entry) {
    name <- tolower(trimws(entry$name))
    identical(pub, name) || startsWith(pub, paste0(name, ","))
  }, logical(1)))
  if (length(hits) == 0) return(chain)
  last <- max(hits)
  if (last >= length(chain)) list() else chain[(last + 1):length(chain)]
}

# The parent organisations as a nested schema.org chain: each entry is an
# Organization whose parentOrganization is the next entry. A ror.org URL is
# the @id of the entry, any other URL its url. NULL for an empty chain (#153).
parent_organizations_jsonld <- function(chain) {
  node <- NULL
  for (entry in rev(chain)) {
    org <- list("@type" = "Organization")
    if (is_ror_url(entry$url)) org[["@id"]] <- entry$url
    org$name <- entry$name
    if (!is.null(entry$url) && !is_ror_url(entry$url)) org$url <- entry$url
    if (!is.null(node)) org$parentOrganization <- node
    node <- org
  }
  node
}

# One PropertyValue per dictionary row. With several datasets the variable
# name is prefixed by its dataset so names stay unique.
variables_jsonld <- function(dictionary, datasets) {
  if (nrow(dictionary) == 0) return(list())
  dataset <- tools::file_path_sans_ext(dictionary$file_name)
  lapply(seq_len(nrow(dictionary)), function(i) {
    name <- dictionary$variable_name[i]
    if (length(datasets) > 1) name <- paste0(dataset[i], ".", name)
    out <- list("@type" = "PropertyValue", name = name)
    d <- dictionary$description[i]
    if (!is.na(d) && trimws(d) != "") out$description <- d
    out
  })
}

# One DataDownload per file in inst/extdata whose name starts with a dataset
# name. Files that belong to no dataset are returned as `ignored`. The
# contentUrl points at the raw file on `ref` of the repository: the release
# tag for a release, the main branch for a development version (#137).
distributions_jsonld <- function(path, datasets, org, repo, ref = "main") {
  dir <- file.path(path, "inst", "extdata")
  files <- sort(list.files(dir))
  belongs <- vapply(files, function(f) {
    any(startsWith(f, paste0(datasets, ".")))
  }, logical(1))
  distribution <- lapply(files[belongs], function(f) {
    out <- list("@type" = "DataDownload", name = f, encodingFormat = mime_type(f))
    if (!is.null(org) && !is.null(repo)) {
      out$contentUrl <- sprintf("https://raw.githubusercontent.com/%s/%s/%s/inst/extdata/%s",
                                org, repo, ref, f)
    }
    out
  })
  list(distribution = unname(distribution), ignored = files[!belongs])
}

# The git ref that holds the files of a version: the tag `v<version>` for a
# release (three components, such as 1.0.0), the main branch for a
# development version (a fourth component, such as 1.0.0.9000). A citation of
# a release then gets the same files later (#137). The README template
# (inst/templates/README.Rmd) applies the same rule to its download links; it
# runs in the data package, so it carries its own copy of the pattern.
release_ref <- function(version) {
  if (grepl("^[0-9]+\\.[0-9]+\\.[0-9]+$", version)) paste0("v", version) else "main"
}

# The git ref the download links of a version point at. A release links its
# own tag, but only once the tag exists: a release version that sits on the
# main branch without its tag would get links that lead nowhere. Until then
# the links point at the main branch, and the run after the release pins
# them. Where git cannot decide, the rule of release_ref() holds.
download_ref <- function(version, path = ".") {
  ref <- release_ref(version)
  if (identical(ref, "main")) return(ref)
  if (isFALSE(git_has_tag(path, ref))) "main" else ref
}

# TRUE when the repository of the package carries the tag, FALSE when it does
# not, NA when git cannot decide: no git, no repository, a package inside the
# repository of another project, or a shallow clone that lacks the tag.
git_has_tag <- function(path, tag) {
  git <- function(...) {
    tryCatch(
      system2("git", c("-C", shQuote(path), ...), stdout = TRUE, stderr = FALSE),
      warning = function(w) character(), error = function(e) character()
    )
  }
  inside <- git("rev-parse", "--is-inside-work-tree")
  if (!(length(inside) && identical(trimws(inside[1]), "true"))) return(NA)
  if (any(nzchar(trimws(git("rev-parse", "--show-prefix"))))) return(NA)
  found <- git("rev-parse", "--verify", "--quiet",
               shQuote(paste0("refs/tags/", tag, "^{commit}")))
  if (length(found)) return(TRUE)
  shallow <- git("rev-parse", "--is-shallow-repository")
  if (length(shallow) && identical(trimws(shallow[1]), "true")) return(NA)
  FALSE
}

mime_type <- function(file) {
  lower <- tolower(file)
  if (grepl("\\.gz$", lower)) return("application/gzip")
  switch(tools::file_ext(lower),
    csv = "text/csv",
    tsv = "text/tab-separated-values",
    txt = "text/plain",
    xlsx = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    xls = "application/vnd.ms-excel",
    json = "application/json",
    parquet = "application/vnd.apache.parquet",
    zip = "application/zip",
    "application/octet-stream"
  )
}

# The DESCRIPTION License values washr knows, each with its URL (schema.org
# license in the JSON-LD) and its Zenodo identifier (.zenodo.json, #56). The
# identifiers are the lower case SPDX ids of Zenodo's license vocabulary.
license_map <- list(
  "CC BY 4.0" = c(url = "https://creativecommons.org/licenses/by/4.0/", zenodo = "cc-by-4.0"),
  "CC BY-SA 4.0" = c(url = "https://creativecommons.org/licenses/by-sa/4.0/", zenodo = "cc-by-sa-4.0"),
  "CC BY-NC 4.0" = c(url = "https://creativecommons.org/licenses/by-nc/4.0/", zenodo = "cc-by-nc-4.0"),
  "CC BY-NC-SA 4.0" = c(url = "https://creativecommons.org/licenses/by-nc-sa/4.0/", zenodo = "cc-by-nc-sa-4.0"),
  "CC0" = c(url = "https://creativecommons.org/publicdomain/zero/1.0/", zenodo = "cc0-1.0"),
  "MIT" = c(url = "https://opensource.org/license/mit", zenodo = "mit"),
  "Apache License (>= 2)" = c(url = "https://www.apache.org/licenses/LICENSE-2.0", zenodo = "apache-2.0"),
  "GPL-2" = c(url = "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html", zenodo = "gpl-2.0-only"),
  "GPL-3" = c(url = "https://www.gnu.org/licenses/gpl-3.0.html", zenodo = "gpl-3.0-only"),
  "GPL (>= 2)" = c(url = "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html", zenodo = "gpl-2.0-or-later"),
  "GPL (>= 3)" = c(url = "https://www.gnu.org/licenses/gpl-3.0.html", zenodo = "gpl-3.0-or-later")
)

# The License field without the "+ file LICENSE" suffix.
license_key <- function(license) {
  trimws(sub("\\+\\s*file\\s+LICEN[CS]E", "", license))
}

# Map the DESCRIPTION License field to a URL; unknown licenses pass through.
license_url <- function(license) {
  key <- license_key(license)
  if (key %in% names(license_map)) license_map[[key]][["url"]] else license
}

# Map the DESCRIPTION License field to its Zenodo identifier; NULL when
# washr does not know the license.
license_zenodo <- function(license) {
  key <- license_key(license)
  if (key %in% names(license_map)) license_map[[key]][["zenodo"]] else NULL
}

# The Dataset as JSON text, the one serialisation that both the head of the
# pages (jsonld_template()) and the metadata file on the site
# (pkgdown/assets/metadata.jsonld) carry, so the two never differ (#137).
jsonld_json <- function(dataset) {
  attr(dataset, "blank") <- NULL
  as.character(jsonlite::toJSON(dataset, pretty = TRUE, auto_unbox = TRUE))
}

# The JSON-LD embedded in the text of in-header.html, or NULL when the text
# carries no JSON-LD script block.
embedded_jsonld <- function(lines) {
  start <- grep('<script type="application/ld+json">', lines, fixed = TRUE)
  if (length(start) == 0) return(NULL)
  end <- which(lines == "</script>")
  end <- end[end > start[[1]]]
  if (length(end) == 0) return(NULL)
  paste(lines[seq(start[[1]] + 1, length.out = end[[1]] - start[[1]] - 1)], collapse = "\n")
}

# The pkgdown template that carries the JSON-LD. The first line keeps the
# in_header includes from _pkgdown.yml working (it is pkgdown's own template).
jsonld_template <- function(dataset) {
  json <- jsonld_json(dataset)
  paste(c(
    "{{#includes}}{{{in_header}}}{{/includes}}",
    "<!-- schema.org Dataset metadata generated by washr::update_metadata() from DESCRIPTION, data-raw/dictionary.csv, CITATION.cff and inst/extdata. Do not edit: change the source and run it again. -->",
    "<script type=\"application/ld+json\">",
    as.character(json),
    "</script>"
  ), collapse = "\n")
}
