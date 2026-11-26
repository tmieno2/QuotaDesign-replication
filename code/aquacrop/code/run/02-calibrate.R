# Action 02 (calibration): calibrate corn for a region against observed USDA NASS yields, scoring
# on the DRYLAND fit (FAO-conservative crop held fixed; only site levers searched). Config-driven.
# Usage:
#   Rscript code/run/02-calibrate.R <region>      # e.g. champion, stafford
#
# Reads <region>/weather.rds (from 01-weather) and the region's NASS csv; searches the config's
# candidate grid; writes the confirmed spec + ranking + metrics:
#   <region>/calibration.rds  <region>/calibration_ranking.rds  <region>/calibration_fit.rds
# (For the GMD5 8-county comparison, use code/run/calibrate_gmd5_group.R instead.)

suppressMessages(library(data.table))
source("code/engine/calibrate.R"); source("code/engine/gridmet.R")

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1L) stop("usage: Rscript code/run/02-calibrate.R <region>")
region_name <- args[1]
source(sprintf("code/regions/%s.R", region_name))   # defines `region`

cal <- region$calibration; dd <- region$derived_dir
dir.create(dd, recursive = TRUE, showWarnings = FALSE)
W   <- as.data.table(readRDS(file.path(dd, "weather.rds")))
obs <- nass_corn_targets(cal$nass_csv, cal$eval_years)
obs <- obs[!is.na(irr) & !is.na(nonirr)]
grid <- do.call(default_calib_grid, cal$grid)        # build candidates from the config's lever grid

Wc  <- W[Date >= "1978-10-01"]
fit <- calibrate_corn(Wc, obs, candidates = grid,
                      eval_years = cal$eval_years, recent_years = cal$recent_years, verbose = FALSE)
b <- fit$best
saveRDS(b,          file.path(dd, "calibration.rds"))
saveRDS(fit$ranked, file.path(dd, "calibration_ranking.rds"))

# Year-by-year fit of the best spec vs NASS -- the per-year series the calibration report's
# figure and metrics consume (init soil water, simulated vs observed rainfed/irrigated, applied
# irrigation). Computed once for the confirmed spec; one row per evaluated NASS year.
rf <- run_calibrated(Wc, b, "rainfed",   cal$eval_years)
ir <- run_calibrated(Wc, b, "irrigated", cal$eval_years)
ip <- offseason_init_pct(Wc, cal$eval_years, b)
fit_series <- merge(obs[, .(year, nonirr, irr)], rf[, .(year, sim_rainfed = yield_bu)], by = "year")
fit_series <- merge(fit_series, ir[, .(year, sim_irr = yield_bu, irr_acin)], by = "year")
fit_series[, init_pct := ip[match(year, cal$eval_years)]]
saveRDS(fit_series, file.path(dd, "calibration_fit.rds"))

cat(sprintf("%s calibrated: thFC=%.2f depth=%.1f k=%.2f planting=%s | rf_bias=%+.1f rf_corr=%.2f\n",
    region_name, b$soil$thfc, b$soil$depth, b$k, b$planting,
    fit$best_metrics$rf_bias, fit$best_metrics$rf_corr))
