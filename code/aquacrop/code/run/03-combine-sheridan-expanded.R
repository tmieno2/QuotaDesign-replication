# Action 03 (combine, EXPANDED grid): assemble the Sheridan released dataset from the persistent
# per-chunk files written by code/run/03-generate-sheridan-expanded.R, validate it against the
# config-derived expected counts, and write the deliverables. Usage:
#   Rscript code/run/03-combine-sheridan-expanded.R [region]    # default region: sheridan
#
# Run this ONLY after every chunk exists (the generator prints "All chunks present"). This step
# does NOT run AquaCrop; it just reads, stacks, gates, and writes:
#   data/derived/<region>/grid_<Y0>_<Y1>.rds   data/derived/<region>/summary.rds   .../frontier.rds
# The chunk store (data/derived/<region>/chunks/) is LEFT IN PLACE -- never auto-deleted -- so the
# intermediate data is preserved. Any existing grid_*.rds is backed up before being overwritten,
# so a failed gate can never corrupt a prior release.

suppressMessages({library(data.table)})
source("code/engine/calibrate.R"); source("code/engine/generate.R")

args <- commandArgs(trailingOnly = TRUE)
region_name <- if (length(args) >= 1L) args[1] else "sheridan"
source(sprintf("code/regions/%s.R", region_name))   # defines `region`

g  <- region$generation; dd <- region$derived_dir
if (is.null(g$refill_levels))
  stop(region_name, ": no refill dimension; use the standard pipeline, not the expanded combine.")
chunk_dir <- file.path(dd, "chunks")

# --- expected chunk inventory (config-derived, not hard-coded) ---------------------------------
exp_irr_files  <- CJ(refill = g$refill_levels, year = g$gen_years)[
  , file.path(chunk_dir, sprintf("refill%03d_%04d.rds", as.integer(refill), year))]
exp_rain_files <- file.path(chunk_dir, sprintf("rainfed_%04d.rds", g$gen_years))
exp_files <- c(exp_irr_files, exp_rain_files)
missing <- exp_files[!file.exists(exp_files)]
if (length(missing))
  stop(sprintf("%s: %d expected chunk(s) missing -- run the generator to completion first:\n  %s",
               region_name, length(missing), paste(basename(missing), collapse = ", ")))

# --- assemble ----------------------------------------------------------------------------------
panel <- rbindlist(lapply(exp_files, readRDS), use.names = TRUE)
setcolorder(panel, .PANEL_COLS)

# --- row-count + per-slice gates (config-derived) ----------------------------------------------
n_strat  <- length(g$smt_levels)^4
n_refill <- length(g$refill_levels)
n_well   <- length(g$wells_gpm)
n_year   <- length(g$gen_years)
exp_irr   <- n_strat * n_refill * n_well * n_year
exp_rain  <- n_year
exp_total <- exp_irr + exp_rain

obs_irr  <- panel[practice == "irrigated", .N]
obs_rain <- panel[practice == "rainfed",  .N]
stopifnot(
  "total row count" = nrow(panel) == exp_total,
  "irrigated row count" = obs_irr == exp_irr,
  "rainfed row count (one per year)" = obs_rain == exp_rain)
# every refill level carries the full strategy x well x year block; rainfed carries refill_pct NA
per_refill <- panel[practice == "irrigated", .N, by = refill_pct][order(refill_pct)]
stopifnot(
  "refill levels present" = setequal(per_refill$refill_pct, g$refill_levels),
  "each refill level is a full block" = all(per_refill$N == n_strat * n_well * n_year),
  "rainfed refill_pct is NA" = all(is.na(panel[practice == "rainfed", refill_pct])),
  "smt levels match config" = setequal(na.omit(unique(panel$smt1)), g$smt_levels),
  "no NA yield/ir" = !anyNA(panel$yield_bu) && !anyNA(panel$ir_acin),
  "years complete" = uniqueN(panel$year) == n_year)

# --- write deliverables (back up any prior grid first) -----------------------------------------
grid_path <- file.path(dd, sprintf("grid_%d_%d.rds", min(g$gen_years), max(g$gen_years)))
if (file.exists(grid_path)) {
  bak <- sub("\\.rds$", "_pre-refill.bak.rds", grid_path)
  file.copy(grid_path, bak, overwrite = TRUE)
  cat(sprintf("backed up prior grid -> %s\n", basename(bak)))
}
saveRDS(panel, grid_path)
summ <- summarize_panel(panel)
saveRDS(summ, file.path(dd, "summary.rds"))
saveRDS(frontier_view(summ), file.path(dd, "frontier.rds"))

cat(sprintf("%s expanded DONE: %d rows (%d irrigated x %d refill levels + %d rainfed). Chunks kept in %s\n",
            region_name, nrow(panel), obs_irr, n_refill, obs_rain, chunk_dir))
cat("Verify next: render code/verification/sheridan/03-generation-verify.qmd\n")
