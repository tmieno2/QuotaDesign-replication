# Runs the analysis. Run from the repository root.
#
#   Rscript run_all.R           # all steps (step 02 takes about 2 hours on 10 cores)
#   Rscript run_all.R 05        # figures and tables only, from the included outputs
#   Rscript run_all.R 01 05     # any subset of steps, in the order given
#
# Steps 02 and 04 use 10 and 8 cores; to choose the number (1 on Windows), run them directly (see README.md).

steps <- c(
  "01" = "code/champion/01-data-prep.qmd",
  "02" = "code/champion/02-solve-simulate.R",
  "04" = "code/champion/04-penalty-mechanism.R",
  "05" = "code/05-make-figures-tables.qmd"
)

args <- commandArgs(trailingOnly = TRUE)
if (length(args) > 0) steps <- steps[args]
if (anyNA(steps)) stop("unknown step; the steps are ", paste(c("01", "02", "04", "05"), collapse = ", "))

for (f in steps) {
  message("Running ", f)
  if (endsWith(f, ".R")) {
    step_args <- if (grepl("02-", f)) c("champion", "results") else character()
    if (system2(file.path(R.home("bin"), "Rscript"), c(f, step_args)) != 0) stop(f, " failed")
  } else {
    env <- new.env()
    env$params <- rmarkdown::yaml_front_matter(f)$params # the defaults set at the top of the .qmd
    r_file <- tempfile(fileext = ".R")
    knitr::purl(f, output = r_file, quiet = TRUE)
    source(r_file, local = env)
  }
}
