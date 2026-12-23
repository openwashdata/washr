#' Set up roxygen documentation for all tidy data sets using the dictionary
#'
#' @description
#' Creates or updates Roxygen documentation for all tidy data sets found
#' in the dictionary file.
#'
#' When first run, this function creates the Roxygen documentation with placeholders
#' for the title and description field. The dictionary should include columns for
#' directory, file name, variable name, variable type, and description. This
#' function generates Roxygen comments with this information, facilitating
#' consistent and thorough documentation for your data sets.
#'
#' When re-run this function, this function updates only the variable description entries
#' in the Roxygen documentation files within R/ directory. The title and description fields remain
#' unchanged.
#'
#' @returns The paths of the documentation files inside "R/", invisibly, one
#'   per data set. Error if tidy data cannot be found.
#'
#' @seealso Before: [setup_dictionary()], or [update_dictionary()] after the data changed. Next: [update_description()].
#'
#' @family setup functions
#'
#' @export
#'
#' @examples
#' \dontrun{
#' setup_dictionary()
#' # Once the dictionary is created, go to data-raw/dictionary.csv and complete the column description.
#' setup_roxygen()
#' }
#'
setup_roxygen <- function() {
  # Check dictionary existence
  input_file_path <- file.path(getwd(), "data-raw", "dictionary.csv")
  if (!file.exists(input_file_path)) {
    cli::cli_abort(c(
      "Data dictionary does not exist in the data-raw/ directory.",
      "i" = "Set up the raw data and create the dictionary with {.fun setup_dictionary} first."
    ))
  }
  local_session()
  # R/ is created when missing (#144): usethis::use_r() needs a file name
  # and stopped the first call
  output_file_dir <- file.path(getwd(), "R")
  dir.create(output_file_dir, showWarnings = FALSE)
  # Check data/ existence
  tidy_datasets <- list.files(path = file.path(getwd(), "data"))
  num_tidy_datasets <- length(tidy_datasets)
  # Write roxygen doc for each tidy dataset
  if (num_tidy_datasets == 0){
    cli::cli_abort(c(
      "No tidy data sets are available in the data/ directory.",
      "i" = "Complete the data processing and export the tidy data first."
    ))
  }
  written <- character()
  for (d in tidy_datasets){
    # Update output_file_path to have the same name as df_name with .R extension
    df_name <- strsplit(basename(file.path(d)), ".rda", fixed = TRUE)[[1]]
    output_file_path <- file.path(output_file_dir, paste0(df_name, ".R"))
    generate_roxygen_docs(input_file_path = input_file_path,
                          output_file_path = output_file_path,
                          df_name = df_name)
    ui_todo("Write the title and description in {.path {output_file_path}}.")
    written <- c(written, output_file_path)
  }
  invisible(written)
}

#' Generate roxygen2 documentation from a CSV file
#'
#' This function takes a CSV table with columns `variable_name` and `description` as input,
#' optionally filters it by `variable_name`, and outputs roxygen2 documentation for `\describe` and `\item`.
#'
#' @param input_file_path Path to the input CSV file.
#' @param output_file_path Path to the output file that will contain the roxygen2 documentation.
#' @param df_name Optional name of the variable to filter the input dataframe by. Default is NULL.
#'
#' @returns Character string of a generated roxygen documentation.
#'
#' @keywords internal
#'
#' @examples \dontrun{
#' # Generate roxygen2 documentation from example.csv
#' generate_roxygen_docs("example.csv", "output.R")
#' # Generate roxygen2 documentation from example.csv for a specific variable name
#' generate_roxygen_docs("example.csv", "output.R", df_name = "specific_variable")
#' }
#'
generate_roxygen_docs <- function(input_file_path, output_file_path, df_name=NULL){
  dict <- utils::read.csv(input_file_path)
  dict <- subset(dict, dict$file_name == paste0(df_name, ".rda"))
  if (nrow(dict) == 0) {
    file_name <- paste0(df_name, ".rda")
    cli::cli_abort(c(
      "The dictionary has no rows for {.val {file_name}}.",
      "i" = "Update {.path data-raw/dictionary.csv} first."
    ))
  }
  markdown <- roxygen_markdown_enabled(dirname(dirname(output_file_path)))
  body <- create_roxygen_body(dict, markdown = markdown)
  label <- paste0('"', df_name, '"')
  if (file.exists(output_file_path)) {
    # Re-run: regenerate only the @format block; the title and description
    # above it and anything below it (e.g., @source, @examples) are kept
    parts <- split_roxygen_file(output_file_path, df_name)
    output <- c(parts$head, body, parts$tail, label)
    current <- readLines(output_file_path, warn = FALSE)
  } else {
    output <- c(create_roxygen_head(df_name), body, label)
    current <- NULL
  }
  if (!identical(current, output)) writeLines(output, output_file_path)
  return(output)
}

create_roxygen_head <- function(df_name) {
  # Create title and description
  roxygen_head <- c(paste0("#' ", df_name, ": Title goes here"),
              "#' ",
              "#' Description of the data goes here...",
              "#' ")
  return(roxygen_head)
}

# Split an existing roxygen file into the lines before the @format block
# (title, description, other tags) and the lines after the block's closing
# "#' }" up to the dataset label. Errors when no @format line exists.
split_roxygen_file <- function(roxygen_file_path, df_name){
  lines <- readLines(roxygen_file_path, warn = FALSE)
  fmt <- which(startsWith(lines, "#' @format"))
  if (length(fmt) == 0) {
    tag <- "#' @format"
    cli::cli_abort(c(
      "{.path {roxygen_file_path}} has no {.code {tag}} line, so the generated block cannot be told from your text.",
      "i" = "Add the line back, or delete the file and run {.fun setup_roxygen} again."
    ))
  }
  fmt <- fmt[1]
  closing <- which(trimws(lines) == "#' }")
  closing <- closing[closing > fmt]
  end <- if (length(closing)) closing[1] else fmt
  tail <- if (end < length(lines)) lines[(end + 1):length(lines)] else character()
  tail <- tail[trimws(tail) != paste0('"', df_name, '"')]
  list(head = lines[seq_len(fmt - 1)], tail = tail)
}

create_roxygen_body <- function(dict, markdown = TRUE){
  # Create format line
  dataobj <- file.path("data", dict$file_name[1])
  n_rows <- nrow(load_object(dataobj)) #TODO: Load the data object
  n_vars <- nrow(dict)
  format_line <- paste0("#' @format A tibble with ", n_rows," rows and ", n_vars," variables")

  # Create \describe block
  block <- create_describe_block(dict, markdown = markdown)
  output <- c(format_line, block)
  return(output)
}

create_describe_block <- function(dict, markdown = TRUE){
  block <- character()
  block <- c(block, paste0("#' ", "\\describe{"))

  # Iterate over input rows and create \item blocks
  for (i in seq_len(nrow(dict))) {
    variable_name <- escape_roxygen_text(dict[i, "variable_name"], markdown = markdown)
    description <- escape_roxygen_text(dict[i, "description"], markdown = markdown)

    # Create \item block
    item <- paste0("#'   ", "\\item{", variable_name, "}{", description, "}")

    # Append to output
    block <- c(block, item)
  }

  # Close \describe block
  block <- c(block, "#' }")
  return(block)
}

roxygen_markdown_enabled <- function(path = ".") {
  desc_path <- file.path(path, "DESCRIPTION")
  if (!file.exists(desc_path) && file.exists("DESCRIPTION")) {
    desc_path <- "DESCRIPTION"
  }
  if (!file.exists(desc_path)) return(TRUE)
  md <- desc::desc_get_field("Config/roxygen2/markdown", default = NA_character_, file = desc_path)
  if (!is.na(md)) return(tolower(trimws(md)) %in% c("true", "yes"))
  roxygen_field <- desc::desc_get_field("Roxygen", default = NA_character_, file = desc_path)
  if (is.na(roxygen_field)) return(FALSE)
  grepl("\\bmarkdown\\s*=\\s*(TRUE|T)\\b", roxygen_field, perl = TRUE)
}

escape_roxygen_text <- function(x, markdown = TRUE) {
  if (length(x) == 0) return(x)
  x <- as.character(x)
  na <- is.na(x)
  # Collapse newlines so each \item{}{} stays on a single roxygen line
  x <- gsub("\r\n|\r|\n", " ", x)
  if (!markdown) {
    x <- gsub("\\", "\\\\", x, fixed = TRUE)
    x <- gsub("{", "\\{", x, fixed = TRUE)
    x <- gsub("}", "\\}", x, fixed = TRUE)
    x <- gsub("%", "\\%", x, fixed = TRUE)
    x[na] <- NA_character_
    return(x)
  }
  # Protect literal entity-like & sequences before introducing numeric entities
  x <- gsub("&(?=#|[A-Za-z0-9]+;)", "&amp;", x, perl = TRUE)
  # Escape backslashes first, then Rd braces and markdown link brackets:
  # roxygen2 doubles every backslash except \[ and \] before running CommonMark
  x <- gsub("\\", "\\\\", x, fixed = TRUE)
  x <- gsub("{", "\\{", x, fixed = TRUE)
  x <- gsub("}", "\\}", x, fixed = TRUE)
  x <- gsub("[", "\\[", x, fixed = TRUE)
  x <- gsub("]", "\\]", x, fixed = TRUE)
  # Numeric entities prevent CommonMark emphasis, code spans, inline R
  # evaluation (`r ...`), and raw HTML tags without backslash doubling
  x <- gsub("(?<![A-Za-z0-9])_|_(?![A-Za-z0-9])", "&#95;", x, perl = TRUE)
  x <- gsub("*", "&#42;", x, fixed = TRUE)
  x <- gsub("`", "&#96;", x, fixed = TRUE)
  x <- gsub("<", "&#60;", x, fixed = TRUE)
  x <- gsub(">", "&#62;", x, fixed = TRUE)
  x[na] <- NA_character_
  x
}
