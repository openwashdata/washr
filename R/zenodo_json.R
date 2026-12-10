#' Write the Zenodo metadata file of the data package
#'
#' @description
#' `update_zenodo_json()` writes `.zenodo.json` at the package root. Zenodo
#' reads this file when a GitHub release is archived and takes the metadata
#' of the record from it: the resource type (Dataset), the community, the
#' title, the description, the creators with their ORCID iDs, the
#' contributors, the license, the keywords and the version. Without the file, Zenodo files a data
#' package as Software in no community, because its GitHub integration reads
#' only a few fields of `CITATION.cff`.
#'
#' Nothing in the file is hand edited: to change a value, change its source
#' and run the function again. Running it twice produces no change.
#' [update_citation()] calls it, so the citation files and `.zenodo.json` are
#' written in one step and stay in line with each other.
#'
#' The sources are:
#'
#' | Key | Source |
#' |---|---|
#' | title, version | `Title`, `Version` in DESCRIPTION |
#' | description | `Description` in DESCRIPTION, followed by a link to the package website when the package has one |
#' | upload_type | always `dataset` |
#' | creators | `Authors@R` roles `aut` and `cre`; ORCID and affiliation from the `comment` field |
#' | contributors | `Authors@R` role `ctb`, for a person who is not among the creators; ORCID and affiliation from the `comment` field, and the `type` from its `zenodo_type` key, or else `Other`. Left out when no person has the role |
#' | license | `License` in DESCRIPTION, as the identifier Zenodo uses (e.g., `cc-by-4.0`) |
#' | keywords | `X-schema.org-keywords` in DESCRIPTION, comma separated |
#' | communities | `Config/washr/zenodo-community` in DESCRIPTION: `openwashdata` for an openwashdata package, none for another organisation until it sets one |
#' | related_identifiers | the repository from `URL` in DESCRIPTION, the package website, and the source article DOIs in `X-schema.org-isBasedOn` in DESCRIPTION |
#'
#' @details
#' Zenodo uses `.zenodo.json` in place of `CITATION.cff` for the record, and
#' it reads the file from the release tag. Commit the file before you create
#' the release, and run the function again whenever DESCRIPTION changes.
#'
#' Set `Config/washr/zenodo-community` in DESCRIPTION to file the record in
#' another community, to several (comma separated), or to `none` for no
#' community.
#'
#' A person with the role `ctb` in `Authors@R` is credited on the Zenodo
#' record as a contributor, without being an author of the citation:
#' `CITATION.cff` and `inst/CITATION` name the roles `aut` and `cre` only.
#' Zenodo gives every contributor a type from a fixed list. Name it in the
#' `comment` field of the person, for example
#' `comment = c(ORCID = "0000-0002-1825-0097", zenodo_type = "DataCollector")`.
#' The types Zenodo accepts are `ContactPerson`, `DataCollector`,
#' `DataCurator`, `DataManager`, `Distributor`, `Editor`,
#' `HostingInstitution`, `Producer`, `ProjectLeader`, `ProjectManager`,
#' `ProjectMember`, `RegistrationAgency`, `RegistrationAuthority`,
#' `RelatedPerson`, `Researcher`, `ResearchGroup`, `RightsHolder`,
#' `Supervisor`, `Sponsor`, `WorkPackageLeader` and `Other`. Upper and lower
#' case do not matter; the file carries the spelling of Zenodo. A person
#' without the key gets the type `Other`, and any other value stops the run
#' with the person named. A person who is also `aut` or `cre` is a creator
#' only, and the key is not read for a creator. The roles `rev` and `fnd`
#' are not written to the file. A package without a `ctb` person gets no
#' `contributors` key, so its file stays as it was.
#'
#' The package website is the `url` in `_pkgdown.yml`, or else the entry
#' of the DESCRIPTION `URL` field on the pages domain (`github.io` unless
#' `Config/washr/pages-domain` names another). When there is one, the
#' description becomes HTML, which Zenodo renders: the `Description` field
#' as the first paragraph and "Explore the data on a curated website" with
#' the link as the second. The website is also written as a related
#' identifier with the relation `isDocumentedBy`. Without a website the
#' description is the `Description` field as it is.
#'
#' The repository from the `URL` field is always written as a related
#' identifier with the relation `isSupplementTo`, because any related
#' identifier replaces the link to the release tag on GitHub that Zenodo
#' adds by default. A source article is written with the relation
#' `isDerivedFrom`.
#'
#' When washr does not know the license, the file carries none. Zenodo then
#' takes the license GitHub detects for the repository, and CC0 1.0 for a
#' dataset when GitHub detects none.
#'
#' @returns The path of `.zenodo.json`, invisibly.
#'
#' @seealso Before: [update_description()], which writes the DESCRIPTION fields this reads. [update_citation()] calls this function. Next: the GitHub release that Zenodo archives.
#'
#' @family metadata functions
#'
#' @export
#'
#' @examples
#' \dontrun{
#' update_zenodo_json()
#' }
update_zenodo_json <- function() {
  if (!file.exists("DESCRIPTION")) {
    cli::cli_abort(c(
      "No DESCRIPTION file found.",
      "i" = "Run this from the root of the data package."
    ))
  }
  local_session()
  write_zenodo_json()
}

# Write .zenodo.json and report. update_citation() passes the source DOIs it
# has already read, so a note about a skipped entry is printed once.
write_zenodo_json <- function(sources = NULL) {
  target <- ".zenodo.json"
  metadata <- build_zenodo_json(".", sources = sources)
  # Compared and written as bytes: UTF-8 with LF line endings on every
  # platform, so a second run is byte identical.
  new <- charToRaw(enc2utf8(paste0(zenodo_json_text(metadata), "\n")))
  current <- if (file.exists(target)) readBin(target, "raw", file.size(target)) else NULL
  changed <- !identical(current, new)
  if (changed) writeBin(new, target)
  usethis::use_build_ignore(target)

  if (changed) {
    ui_done("Wrote {.path {target}}")
  } else {
    ui_done("{.path {target}} is up to date")
  }
  notes <- attr(metadata, "notes")
  for (nm in names(notes)) {
    ui_info("{.path {target}} has no {nm}: {notes[[nm]]}")
  }
  invisible(target)
}

# Internal builder behind update_zenodo_json(): derives the deposit metadata
# from DESCRIPTION, the canonical source it shares with CITATION.cff and the
# JSON-LD (see build_dataset_jsonld()). The keys are those of Zenodo's
# deposit metadata, which its GitHub integration loads from .zenodo.json.
# Keys without a value are left out and named in the "notes" attribute.
#
# @noRd
build_zenodo_json <- function(path = ".", sources = NULL) {
  desc_file <- file.path(path, "DESCRIPTION")
  notes <- character()
  field <- function(key) {
    desc::desc_get_field(key, default = "", file = desc_file)
  }
  or_null <- function(x) if (identical(x, "")) NULL else x

  authors <- tryCatch(desc::desc_get_authors(file = desc_file),
                      error = function(e) NULL)
  creators <- zenodo_creators(authors)
  if (length(creators) == 0) {
    notes[["creators"]] <- "add persons with role aut or cre to Authors@R in DESCRIPTION. Zenodo names the owner of the repository instead."
  }
  contributors <- zenodo_contributors(authors)

  license <- field("License")
  license_id <- license_zenodo(license)
  if (is.null(license_id)) {
    notes[["license"]] <- paste0(
      "washr has no Zenodo identifier for ", encodeString(license, quote = '"'),
      ". Zenodo takes the license GitHub detects for the repository, and CC0 1.0 for a dataset when GitHub detects none."
    )
  }

  keywords <- split_field(field("X-schema.org-keywords"))
  communities <- split_field(pkg_config("zenodo-community", desc_file))
  if (identical(tolower(communities), "none")) communities <- character()

  # The package website goes into the description and the related
  # identifiers (#154). Zenodo renders the description as HTML once it
  # carries the link, so the Description field is escaped.
  site_url <- pkg_site_url(path)
  description <- field("Description")
  if (!is.null(site_url)) {
    site_link <- paste0(
      "<p>Explore the data on a curated website: <a href=\"",
      html_escape(site_url, quote = TRUE), "\">", html_escape(site_url), "</a></p>"
    )
    description <- paste0(
      if (!identical(description, "")) paste0("<p>", html_escape(description), "</p>"),
      site_link
    )
  }

  # A related_identifiers key replaces the link to the release tag that
  # Zenodo adds by default, so the repository is always written.
  if (is.null(sources)) sources <- source_dois(desc_file)
  repo_url <- github_repo_url(path)
  related <- c(
    if (!is.null(repo_url)) {
      list(list(identifier = repo_url, relation = "isSupplementTo"))
    },
    if (!is.null(site_url)) {
      list(list(identifier = site_url, relation = "isDocumentedBy",
                resource_type = "other"))
    },
    lapply(sources, function(doi) {
      list(identifier = doi, relation = "isDerivedFrom")
    })
  )

  out <- list(
    title = or_null(field("Title")),
    description = or_null(description),
    upload_type = "dataset",
    creators = if (length(creators)) creators,
    contributors = if (length(contributors)) contributors,
    license = license_id,
    keywords = if (length(keywords)) I(keywords),
    version = or_null(field("Version")),
    communities = if (length(communities)) {
      lapply(communities, function(id) list(identifier = id))
    },
    related_identifiers = if (length(related)) related
  )
  out <- out[!vapply(out, is.null, logical(1))]
  attr(out, "notes") <- notes
  out
}

# Creators (roles aut and cre) from a person vector, in the form Zenodo
# reads: the name as "Family, Given", the bare ORCID iD and the affiliation.
# A person without a family name is an organisation and keeps its name.
zenodo_creators <- function(authors) {
  creators <- list()
  for (i in seq_along(authors)) {
    p <- authors[i]
    if (!zenodo_is_creator(p)) next
    creators[[length(creators) + 1]] <- zenodo_person(p)
  }
  creators
}

# Contributors (role ctb) from a person vector (#138): the same keys as a
# creator, and the type Zenodo asks for, after the name as in its
# documentation. A person who is also a creator is not repeated here, and
# the roles rev and fnd are left out.
zenodo_contributors <- function(authors) {
  contributors <- list()
  for (i in seq_along(authors)) {
    p <- authors[i]
    if (!"ctb" %in% p$role || zenodo_is_creator(p)) next
    person <- zenodo_person(p)
    contributor <- c(person["name"],
                     list(type = zenodo_contributor_type(p, person$name)),
                     person[names(person) != "name"])
    contributors[[length(contributors) + 1]] <- contributor
  }
  contributors
}

zenodo_is_creator <- function(p) any(c("aut", "cre") %in% p$role)

# Name, affiliation and ORCID iD of one person, as Zenodo reads them for
# creators and contributors alike.
zenodo_person <- function(p) {
  given <- paste(p$given, collapse = " ")
  out <- list(
    name = if (is.null(p$family)) given else paste0(p$family, ", ", given)
  )
  comment <- p$comment
  if (!is.null(comment) && "affiliation" %in% names(comment)) {
    out$affiliation <- comment[["affiliation"]]
  }
  if (!is.null(comment) && "ORCID" %in% names(comment)) {
    out$orcid <- sub("^https?://orcid\\.org/", "", comment[["ORCID"]])
  }
  out
}

# The contributor types of Zenodo's deposit metadata, which .zenodo.json
# follows: the controlled vocabulary of the `contributors` field in the
# deposit metadata at https://developers.zenodo.org, the same 21 values as
# the enum of Zenodo's legacy deposit JSON Schema (both read on 2026-12-06).
zenodo_contributor_types <- c(
  "ContactPerson", "DataCollector", "DataCurator", "DataManager",
  "Distributor", "Editor", "HostingInstitution", "Producer", "ProjectLeader",
  "ProjectManager", "ProjectMember", "RegistrationAgency",
  "RegistrationAuthority", "RelatedPerson", "Researcher", "ResearchGroup",
  "RightsHolder", "Supervisor", "Sponsor", "WorkPackageLeader", "Other"
)

# The type of one contributor: the zenodo_type key of the comment field in
# the spelling of Zenodo, "Other" without the key. Any other value stops the
# run, because Zenodo does not accept it.
zenodo_contributor_type <- function(p, name) {
  comment <- p$comment
  if (is.null(comment) || !"zenodo_type" %in% names(comment)) return("Other")
  value <- trimws(comment[["zenodo_type"]])
  hit <- match(tolower(value), tolower(zenodo_contributor_types))
  if (is.na(hit)) {
    cli::cli_abort(c(
      "{.val {value}} is not a contributor type of Zenodo.",
      "x" = "It is the {.field zenodo_type} of {name} in {.field Authors@R} in DESCRIPTION.",
      "i" = "Use one of {.val {zenodo_contributor_types}}, or drop the key for {.val Other}."
    ))
  }
  zenodo_contributor_types[[hit]]
}

# Text for an HTML description: &, < and > escaped, and the double quote
# with `quote = TRUE` for an attribute value.
html_escape <- function(x, quote = FALSE) {
  x <- gsub("&", "&amp;", x, fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE)
  if (quote) x <- gsub("\"", "&quot;", x, fixed = TRUE)
  x
}

# The JSON text of the file: pretty printed, keys in the order of the list.
zenodo_json_text <- function(metadata) {
  attr(metadata, "notes") <- NULL
  as.character(jsonlite::toJSON(metadata, pretty = TRUE, auto_unbox = TRUE))
}
