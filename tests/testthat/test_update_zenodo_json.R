options(usethis.quiet = TRUE)

# A data package with a person who has an ORCID and an affiliation, a person
# with two given names, an organisation as author, a contributor, who goes
# to the contributors (#138), and a funder, who is left out.
create_zenodo_fixture <- function(env = parent.frame()) {
  create_local_package(env = env)
  rlang::local_interactive(FALSE, frame = env)
  pkg <- desc::desc_get("Package")[[1]]
  desc::desc_set(
    Title = "Trips and trucks in Kampala",
    Description = "Faecal sludge logistics data from Kampala. Two tables.",
    License = "CC BY 4.0",
    Date = "2026-07-08",
    URL = paste0("https://github.com/openwashdata/", pkg, ", https://openwashdata.github.io/", pkg, "/"),
    `X-schema.org-keywords` = "sanitation, faecal sludge, Kampala"
  )
  desc::desc_set_authors(c(
    utils::person("Jane", "Doe", email = "jane@example.org", role = c("aut", "cre"),
                  comment = c(ORCID = "0000-0002-1825-0097", affiliation = "ETH Zurich")),
    utils::person(c("Ana", "María"), "Götsch", role = "aut",
                  comment = c(ORCID = "https://orcid.org/0000-0001-5109-3700")),
    utils::person("Kampala Capital City Authority", role = "aut"),
    utils::person("Sam", "Helper", role = "ctb"),
    utils::person("Global Health Engineering, ETH Zurich", role = "fnd")
  ))
  invisible(pkg)
}

read_zenodo_json <- function() {
  jsonlite::fromJSON(".zenodo.json", simplifyVector = FALSE)
}

test_that("update_zenodo_json() derives the deposit metadata from DESCRIPTION (#56)", {
  create_zenodo_fixture()
  suppressMessages(update_zenodo_json())
  z <- read_zenodo_json()
  expect_identical(names(z), c("title", "description", "upload_type", "creators",
                               "contributors", "license", "keywords", "version",
                               "communities", "related_identifiers"))
  expect_identical(z$title, "Trips and trucks in Kampala")
  expect_match(z$description, "^<p>Faecal sludge logistics data from Kampala. Two tables.</p>")
  expect_identical(z$upload_type, "dataset")
  expect_identical(z$license, "cc-by-4.0")
  expect_identical(z$keywords, list("sanitation", "faecal sludge", "Kampala"))
  expect_identical(z$version, "0.0.0.9000")
  expect_identical(z$communities, list(list(identifier = "openwashdata")))
})

test_that("creators are the aut and cre roles, with ORCID and affiliation (#56)", {
  create_zenodo_fixture()
  suppressMessages(update_zenodo_json())
  creators <- read_zenodo_json()$creators
  expect_length(creators, 3)
  expect_identical(creators[[1]], list(name = "Doe, Jane", affiliation = "ETH Zurich",
                                       orcid = "0000-0002-1825-0097"))
  # two given names, non-ASCII characters, and an ORCID given as a URL
  expect_identical(creators[[2]], list(name = "Götsch, Ana María",
                                       orcid = "0000-0001-5109-3700"))
  # an organisation has no family name and keeps its name as it is
  expect_identical(creators[[3]], list(name = "Kampala Capital City Authority"))
})

test_that("ctb persons are contributors with name, type, affiliation and ORCID (#138)", {
  create_zenodo_fixture()
  suppressMessages(update_zenodo_json())
  z <- read_zenodo_json()
  # the key follows the creators
  expect_identical(names(z)[4:5], c("creators", "contributors"))
  # without a zenodo_type the type is Other; the funder is not a contributor
  expect_identical(z$contributors, list(list(name = "Helper, Sam", type = "Other")))

  desc::desc_set_authors(c(
    utils::person("Jane", "Doe", role = c("aut", "cre")),
    utils::person("Sam", "Helper", role = "ctb",
                  comment = c(ORCID = "https://orcid.org/0000-0001-5109-3700",
                              affiliation = "Makerere University",
                              zenodo_type = "DataCollector")),
    utils::person(c("Ana", "María"), "Götsch", role = "ctb",
                  comment = c(zenodo_type = "Supervisor")),
    utils::person("Kampala Capital City Authority", role = "ctb",
                  comment = c(zenodo_type = "HostingInstitution")),
    utils::person("Pat", "Plain", role = "ctb")
  ))
  suppressMessages(update_zenodo_json())
  expect_identical(read_zenodo_json()$contributors, list(
    list(name = "Helper, Sam", type = "DataCollector",
         affiliation = "Makerere University", orcid = "0000-0001-5109-3700"),
    list(name = "Götsch, Ana María", type = "Supervisor"),
    list(name = "Kampala Capital City Authority", type = "HostingInstitution"),
    list(name = "Plain, Pat", type = "Other")
  ))
})

test_that("zenodo_type is one of Zenodo's contributor types, in Zenodo's spelling (#138)", {
  expect_length(zenodo_contributor_types, 21)
  expect_false(anyDuplicated(zenodo_contributor_types) > 0)
  expect_true(all(c("Other", "Supervisor", "DataCollector", "DataCurator",
                    "ProjectMember", "Researcher") %in% zenodo_contributor_types))
  # every type of the list is accepted
  persons <- do.call(c, lapply(seq_along(zenodo_contributor_types), function(i) {
    utils::person("Person", paste0("N", i), role = "ctb",
                  comment = c(zenodo_type = zenodo_contributor_types[[i]]))
  }))
  types <- vapply(zenodo_contributors(persons), function(x) x$type, character(1))
  expect_identical(types, zenodo_contributor_types)
  # upper and lower case and surrounding spaces do not matter
  loose <- utils::person("Sam", "Helper", role = "ctb",
                         comment = c(zenodo_type = " datacollector "))
  expect_identical(zenodo_contributors(loose)[[1]]$type, "DataCollector")
})

test_that("an unknown zenodo_type stops the run and names the person (#138)", {
  create_zenodo_fixture()
  suppressMessages(update_zenodo_json())
  before <- tools::md5sum(".zenodo.json")
  desc::desc_set_authors(c(
    utils::person("Jane", "Doe", role = c("aut", "cre")),
    utils::person("Sam", "Helper", role = "ctb", comment = c(zenodo_type = "Enumerator"))
  ))
  expect_error(update_zenodo_json(), "Enumerator.*not a contributor type of Zenodo")
  expect_error(update_zenodo_json(), "Helper, Sam")
  expect_error(update_zenodo_json(), "DataCollector")
  # the file on disk is untouched
  expect_identical(tools::md5sum(".zenodo.json"), before)
})

test_that("a person who is also aut or cre is a creator only (#138)", {
  create_zenodo_fixture()
  desc::desc_set_authors(c(
    utils::person("Jane", "Doe", role = c("aut", "ctb"),
                  comment = c(zenodo_type = "Supervisor")),
    utils::person("Max", "Keeper", role = c("cre", "ctb")),
    utils::person("Sam", "Helper", role = "ctb")
  ))
  suppressMessages(update_zenodo_json())
  z <- read_zenodo_json()
  # the zenodo_type of a creator is not read and not written
  expect_identical(z$creators, list(list(name = "Doe, Jane"), list(name = "Keeper, Max")))
  expect_identical(z$contributors, list(list(name = "Helper, Sam", type = "Other")))
  # a zenodo_type that Zenodo does not know is no error for a creator
  desc::desc_set_authors(utils::person("Jane", "Doe", role = c("aut", "cre", "ctb"),
                                       comment = c(zenodo_type = "Enumerator")))
  suppressMessages(update_zenodo_json())
  expect_null(read_zenodo_json()$contributors)
})

test_that("rev and fnd are neither creators nor contributors (#138)", {
  create_zenodo_fixture()
  desc::desc_set_authors(c(
    utils::person("Jane", "Doe", role = c("aut", "cre")),
    utils::person("Rita", "Reader", role = "rev", comment = c(zenodo_type = "Editor")),
    utils::person("Global Health Engineering, ETH Zurich", role = "fnd"),
    utils::person("Carl", "Holder", role = "cph"),
    utils::person("Sam", "Helper", role = c("ctb", "rev"))
  ))
  suppressMessages(update_zenodo_json())
  z <- read_zenodo_json()
  expect_identical(z$creators, list(list(name = "Doe, Jane")))
  # rev next to ctb does not take the person out
  expect_identical(z$contributors, list(list(name = "Helper, Sam", type = "Other")))
})

test_that("a package without ctb persons keeps its file byte for byte (#138)", {
  pkg <- create_zenodo_fixture()
  no_ctb <- c(
    utils::person("Jane", "Doe", email = "jane@example.org", role = c("aut", "cre"),
                  comment = c(ORCID = "0000-0002-1825-0097", affiliation = "ETH Zurich")),
    utils::person("Global Health Engineering, ETH Zurich", role = "fnd")
  )
  desc::desc_set_authors(no_ctb)
  suppressMessages(update_zenodo_json())
  # the whole file as washr 1.3.0 wrote it for this package
  repo <- paste0("https://github.com/openwashdata/", pkg)
  site <- paste0("https://openwashdata.github.io/", pkg, "/")
  expected <- paste0(paste(c(
    '{',
    '  "title": "Trips and trucks in Kampala",',
    paste0('  "description": "<p>Faecal sludge logistics data from Kampala. Two tables.</p>',
           '<p>Explore the data on a curated website: <a href=\\"', site, '\\">', site, '</a></p>",'),
    '  "upload_type": "dataset",',
    '  "creators": [',
    '    {',
    '      "name": "Doe, Jane",',
    '      "affiliation": "ETH Zurich",',
    '      "orcid": "0000-0002-1825-0097"',
    '    }',
    '  ],',
    '  "license": "cc-by-4.0",',
    '  "keywords": ["sanitation", "faecal sludge", "Kampala"],',
    '  "version": "0.0.0.9000",',
    '  "communities": [',
    '    {',
    '      "identifier": "openwashdata"',
    '    }',
    '  ],',
    '  "related_identifiers": [',
    '    {',
    paste0('      "identifier": "', repo, '",'),
    '      "relation": "isSupplementTo"',
    '    },',
    '    {',
    paste0('      "identifier": "', site, '",'),
    '      "relation": "isDocumentedBy",',
    '      "resource_type": "other"',
    '    }',
    '  ]',
    '}'
  ), collapse = "\n"), "\n")
  # jsonlite writes the slash of a closing tag escaped
  expected <- gsub("</", "<\\/", expected, fixed = TRUE)
  bytes <- readBin(".zenodo.json", "raw", file.size(".zenodo.json"))
  expect_identical(bytes, charToRaw(expected))
  # a ctb person changes nothing but the contributors key
  before <- read_zenodo_json()
  desc::desc_set_authors(c(no_ctb, utils::person("Sam", "Helper", role = "ctb")))
  suppressMessages(update_zenodo_json())
  after <- read_zenodo_json()
  expect_identical(after[names(after) != "contributors"], before)
})

test_that("CITATION.cff and inst/CITATION name no ctb person (#138)", {
  create_zenodo_fixture()
  local_mocked_bindings(fetch_doi_csl = function(doi) NULL)
  desc::desc_set_authors(c(
    utils::person("Jane", "Doe", email = "jane@example.org", role = c("aut", "cre")),
    utils::person("Sam", "Helper", role = "ctb", comment = c(zenodo_type = "DataCollector"))
  ))
  suppressWarnings(suppressMessages(update_citation(build = FALSE)))
  expect_identical(read_zenodo_json()$contributors,
                   list(list(name = "Helper, Sam", type = "DataCollector")))
  cited <- c(readLines("CITATION.cff"), readLines(file.path("inst", "CITATION")))
  expect_true(any(grepl("Doe", cited)))
  expect_false(any(grepl("Helper|zenodo_type|DataCollector", cited)))
})

test_that("the file is UTF-8 with LF line endings and a trailing newline (#56)", {
  create_zenodo_fixture()
  suppressMessages(update_zenodo_json())
  bytes <- readBin(".zenodo.json", "raw", file.size(".zenodo.json"))
  expect_identical(bytes[length(bytes)], charToRaw("\n"))
  expect_false(any(bytes == charToRaw("\r")))
  text <- rawToChar(bytes)
  Encoding(text) <- "UTF-8"
  expect_true(validUTF8(text))
  expect_match(text, "Götsch, Ana María", fixed = TRUE)
  expect_match(text, "^\\{\n  \"title\": ")
})

test_that("the License field maps to the identifier Zenodo uses (#56)", {
  create_zenodo_fixture()
  desc::desc_set("License", "MIT + file LICENSE")
  suppressMessages(update_zenodo_json())
  expect_identical(read_zenodo_json()$license, "mit")
  desc::desc_set("License", "GPL (>= 3)")
  suppressMessages(update_zenodo_json())
  expect_identical(read_zenodo_json()$license, "gpl-3.0-or-later")
  for (key in names(license_map)) {
    expect_named(license_map[[key]], c("url", "zenodo"))
    expect_identical(license_url(key), license_map[[key]][["url"]])
    expect_identical(license_zenodo(key), license_map[[key]][["zenodo"]])
  }
  expect_identical(license_url("Custom licence"), "Custom licence")
})

test_that("an unknown license is left out and the message says what Zenodo does (#56)", {
  create_zenodo_fixture()
  desc::desc_set("License", "file LICENSE")
  messages <- paste(capture_messages(update_zenodo_json()), collapse = " ")
  expect_match(gsub("\\s+", " ", messages), "has no license: .*CC0 1\\.0")
  expect_null(read_zenodo_json()$license)
})

test_that("a package without aut or cre has no creators key and says so (#56)", {
  create_zenodo_fixture()
  desc::desc_set_authors(utils::person("Global Health Engineering", role = "fnd"))
  messages <- paste(capture_messages(update_zenodo_json()), collapse = " ")
  expect_match(messages, "has no creators")
  expect_null(read_zenodo_json()$creators)
})

test_that("the community comes from Config/washr/zenodo-community (#56, #81)", {
  create_zenodo_fixture()
  desc::desc_set("Config/washr/zenodo-community", "global-health-engineering")
  suppressMessages(update_zenodo_json())
  expect_identical(read_zenodo_json()$communities,
                   list(list(identifier = "global-health-engineering")))
  desc::desc_set("Config/washr/zenodo-community", "openwashdata, ghe")
  suppressMessages(update_zenodo_json())
  expect_identical(read_zenodo_json()$communities,
                   list(list(identifier = "openwashdata"), list(identifier = "ghe")))
  desc::desc_set("Config/washr/zenodo-community", "none")
  suppressMessages(update_zenodo_json())
  expect_null(read_zenodo_json()$communities)
})

test_that("washr_config() reads Config/washr fields and falls back to the default (#81)", {
  create_local_package()
  expect_null(washr_config("zenodo-community"))
  expect_identical(washr_config("zenodo-community", default = "openwashdata"), "openwashdata")
  desc::desc_set("Config/washr/zenodo-community", "  ghe  ")
  expect_identical(washr_config("zenodo-community", default = "openwashdata"), "ghe")
  expect_identical(washr_config("zenodo-community", file = "DESCRIPTION"), "ghe")
  expect_identical(washr_config("zenodo-community", file = getwd()), "ghe")
  # an empty field counts as absent
  lines <- readLines("DESCRIPTION")
  lines[startsWith(lines, "Config/washr/zenodo-community:")] <- "Config/washr/zenodo-community:"
  writeLines(lines, "DESCRIPTION")
  expect_identical(washr_config("zenodo-community", default = "openwashdata"), "openwashdata")
})

test_that("source articles become related identifiers next to the repository (#56, #134, #154)", {
  pkg <- create_zenodo_fixture()
  repo <- list(identifier = paste0("https://github.com/openwashdata/", pkg),
               relation = "isSupplementTo")
  site <- list(identifier = paste0("https://openwashdata.github.io/", pkg, "/"),
               relation = "isDocumentedBy", resource_type = "other")
  suppressMessages(update_zenodo_json())
  # without a source the repository and the website are still written
  expect_identical(read_zenodo_json()$related_identifiers, list(repo, site))
  desc::desc_set("X-schema.org-isBasedOn",
                 "https://doi.org/10.2166/wh.2026.173, 10.5281/zenodo.11185699")
  suppressMessages(update_zenodo_json())
  expect_identical(read_zenodo_json()$related_identifiers, list(
    repo, site,
    list(identifier = "10.2166/wh.2026.173", relation = "isDerivedFrom"),
    list(identifier = "10.5281/zenodo.11185699", relation = "isDerivedFrom")
  ))
})

test_that("the description links the package website (#154)", {
  pkg <- create_zenodo_fixture()
  site <- paste0("https://openwashdata.github.io/", pkg, "/")
  suppressMessages(update_zenodo_json())
  expect_identical(read_zenodo_json()$description, paste0(
    "<p>Faecal sludge logistics data from Kampala. Two tables.</p>",
    "<p>Explore the data on a curated website: <a href=\"", site, "\">", site, "</a></p>"
  ))
})

test_that("the url of _pkgdown.yml is the website, as written (#154)", {
  create_zenodo_fixture()
  writeLines(c("url: https://data.example.org/trips", "template:", "  bootstrap: 5"),
             "_pkgdown.yml")
  suppressMessages(update_zenodo_json())
  z <- read_zenodo_json()
  expect_match(z$description,
               "<a href=\"https://data.example.org/trips\">https://data.example.org/trips</a></p>$")
  expect_identical(z$related_identifiers[[2]],
                   list(identifier = "https://data.example.org/trips",
                        relation = "isDocumentedBy", resource_type = "other"))
})

test_that("without a website the description is plain and only the repository is linked (#154)", {
  pkg <- create_zenodo_fixture()
  desc::desc_set_urls(paste0("https://github.com/openwashdata/", pkg))
  suppressMessages(update_zenodo_json())
  z <- read_zenodo_json()
  expect_identical(z$description, "Faecal sludge logistics data from Kampala. Two tables.")
  expect_identical(z$related_identifiers, list(
    list(identifier = paste0("https://github.com/openwashdata/", pkg), relation = "isSupplementTo")
  ))
  # no repository and no source: no related_identifiers key
  desc::desc_del("URL")
  suppressMessages(update_zenodo_json())
  expect_null(read_zenodo_json()$related_identifiers)
})

test_that("the HTML description escapes the Description field (#154)", {
  create_zenodo_fixture()
  desc::desc_set("Description", "Water & sanitation data with values < 5 mg/l.")
  suppressMessages(update_zenodo_json())
  expect_match(read_zenodo_json()$description,
               "^<p>Water &amp; sanitation data with values &lt; 5 mg/l.</p><p>Explore")
})

test_that("an empty Description with a website writes only the website paragraph (#154)", {
  pkg <- create_zenodo_fixture()
  desc::desc_del("Description")
  suppressMessages(update_zenodo_json())
  expect_match(read_zenodo_json()$description,
               "^<p>Explore the data on a curated website: <a href=")
})

test_that("build_zenodo_json() reads the website of the package at path (#154)", {
  create_zenodo_fixture()
  writeLines("url: https://data.example.org/trips", "_pkgdown.yml")
  root <- getwd()
  withr::local_dir(tempdir())
  z <- build_zenodo_json(root)
  expect_identical(z$related_identifiers[[2]]$identifier, "https://data.example.org/trips")
})

test_that("update_zenodo_json() is idempotent and build ignores the file (#56)", {
  create_zenodo_fixture()
  expect_message(update_zenodo_json(), "Wrote")
  first <- tools::md5sum(".zenodo.json")
  stamp <- file.mtime(".zenodo.json")
  expect_message(update_zenodo_json(), "up to date")
  expect_identical(tools::md5sum(".zenodo.json"), first)
  expect_identical(file.mtime(".zenodo.json"), stamp)
  expect_identical(sum(readLines(".Rbuildignore") == "^\\.zenodo\\.json$"), 1L)
})

test_that("update_zenodo_json() returns the path invisibly and respects washr.quiet (#56, #84)", {
  create_zenodo_fixture()
  suppressMessages(expect_invisible(path <- update_zenodo_json()))
  expect_identical(path, ".zenodo.json")
  desc::desc_set("License", "file LICENSE")
  withr::local_options(washr.quiet = TRUE, usethis.quiet = FALSE)
  expect_no_message(update_zenodo_json())
})

test_that("update_zenodo_json() stops outside a package (#56)", {
  withr::local_dir(withr::local_tempdir())
  expect_error(update_zenodo_json(), "No DESCRIPTION file found")
})

test_that("update_citation() writes .zenodo.json with the citation files (#56)", {
  create_zenodo_fixture()
  local_mocked_bindings(fetch_doi_csl = function(doi) NULL)
  desc::desc_set("X-schema.org-isBasedOn", "10.2166/wh.2026.173")
  paths <- suppressWarnings(suppressMessages(update_citation(build = FALSE)))
  expect_identical(paths, c("CITATION.cff", file.path("inst", "CITATION"), ".zenodo.json"))
  expect_true(all(file.exists(paths)))
  z <- read_zenodo_json()
  expect_identical(z$upload_type, "dataset")
  # the source is listed even when its lookup for CITATION.cff failed
  expect_identical(z$related_identifiers[[3]]$identifier, "10.2166/wh.2026.173")
  # a second run changes neither file
  before <- tools::md5sum(c("CITATION.cff", ".zenodo.json"))
  suppressWarnings(suppressMessages(update_citation(build = FALSE)))
  expect_identical(tools::md5sum(c("CITATION.cff", ".zenodo.json")), before)
})
