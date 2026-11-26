# Reusable corn calibration procedure (region-agnostic).
#
# Calibrates AquaCrop maize for a region by matching simulated yields, year by year, to
# observed USDA NASS county yields for BOTH practices (irrigated and non-irrigated). The
# same procedure is reused for any region: supply that region's gridMET weather and its
# NASS targets, then call calibrate_corn().
#
# Why these levers (learned during the Champion calibration; see claude-checklist.md):
#   - soil available water (thFC, depth) + planting date set the rainfed yield LEVEL coarsely.
#   - crop water-stress sensitivity (p_up canopy/stomatal thresholds) steepens the
#     irrigated:rainfed RATIO WITHOUT lowering the irrigated ceiling -- this is the lever that
#     reconciles a matched rainfed level with a preserved irrigated match.
#   - lowering crop POTENTIAL (HI0/WP) would match rainfed but also drop irrigated, so it is
#     NOT used as the primary lever.
# Calibration is judged year-by-year (level + interannual covariation), not on averages.
#
# Depends: data.table, reticulate; the Python runner code/engine/aquacrop_runner.py.

suppressMessages(library(data.table))

.T_HA_TO_BU_AC <- 15.932   # 1 t/ha maize -> bu/acre
.MM_TO_AC_IN   <- 1 / 25.4 # seasonal mm depth -> acre-inches/acre

# One-time reticulate + AquaCrop runner setup (idempotent within a session). Paths resolve
# from the project root via here::here(), so this works regardless of the caller's working
# directory (e.g. when a qmd renders from code/main or code/verification).
init_aquacrop <- function(venv = here::here(".venv"),
                          runner = here::here("code/engine/aquacrop_runner.py")) {
  library(reticulate)
  if (!exists(".aquacrop_ready", envir = globalenv())) {
    use_virtualenv(venv, required = TRUE)
    source_python(runner, envir = globalenv())  # define run_corn_series() globally
    assign(".aquacrop_ready", TRUE, envir = globalenv())
  }
  invisible(TRUE)
}

# Build NASS irrigated / non-irrigated annual corn-yield targets (bu/acre) from a Quick
# Stats CSV (as pulled by code/engine/pull_nass.R). Returns data.table(year, irr, nonirr).
nass_corn_targets <- function(nass_csv, years) {
  d <- fread(nass_csv)
  d <- d[grepl("BU / ACRE", short_desc) & !grepl("NET PLANTED", short_desc) &
         statisticcat_desc == "YIELD"]
  d[, prac := fifelse(grepl("NON-IRRIGATED", short_desc), "nonirr",
              fifelse(grepl("IRRIGATED", short_desc), "irr", "all"))]
  d[, Value := as.numeric(gsub(",", "", Value))]
  dcast(d[year %in% years & prac %in% c("irr", "nonirr")],
        year ~ prac, value.var = "Value")
}

# A calibration spec: soil profile + planting date + off-season recharge + irrigation target.
# The crop keeps AquaCrop's FAO-CONSERVATIVE maize parameters by default (canopy-expansion
# p=0.14, stomatal p=0.69, senescence p=0.69; Hsiao et al. 2009) -- these are validated and
# transferable, NOT meant to be site-tuned. Calibrate the *site* instead: soil available water
# (thfc, depth) and the off-season recharge fraction k. (Tuning the stress parameters, as an
# earlier version did, both lacks agronomic basis and makes the yield surface non-monotone in
# well capacity; see register Q10.) Pass crop_params only to deliberately override defaults.
calib_spec <- function(thfc, planting,
                       thwp = 0.10, ths = 0.43, ksat = 500, depth = 1.2,
                       smt = 80, k = 0.4, offseason_start = "10-01",
                       crop_params = list()) {
  list(soil = list(thwp = thwp, thfc = thfc, ths = ths, ksat = ksat, depth = depth),
       planting = planting, smt = smt,
       k = k, offseason_start = offseason_start,
       crop_params = crop_params)
}

# Total available water (mm) of a spec's soil profile.
spec_taw_mm <- function(spec) {
  (spec$soil$thfc - spec$soil$thwp) * spec$soil$depth * 1000
}

# Off-season water-balance rule -> planting-day initial soil water (% of TAW) per year.
# Each season starts from a depleted profile and recharges by a fraction `k` of the
# off-season (offseason_start of year-1 through planting of year) precipitation, capped at
# field capacity (100% TAW). This is the documented, reproducible "antecedent" initializer;
# it resets every year, so there is no multi-decade profile memory.
offseason_init_pct <- function(weather, years, spec) {
  taw <- spec_taw_mm(spec)
  pmd <- gsub("/", "-", spec$planting)
  vapply(years, function(y) {
    p0 <- as.Date(sprintf("%d-%s", y - 1L, spec$offseason_start))
    p1 <- as.Date(sprintf("%d-%s", y, pmd))
    pr <- weather[Date >= p0 & Date < p1, sum(Precipitation)]
    100 * min(taw, spec$k * pr) / taw
  }, numeric(1))
}

# Run corn for one management ("rainfed"/"irrigated") under a spec over `years`; returns
# data.table(year, yield_bu, irr_acin). Each season is run independently with its
# antecedent planting-day moisture from offseason_init_pct() (no profile carry-over).
run_calibrated <- function(weather, spec, management, years) {
  ip <- offseason_init_pct(weather, years, spec)
  a <- run_corn_seasonal(
    format(weather$Date, "%Y-%m-%d"),
    weather$MinTemp, weather$MaxTemp, weather$Precipitation, weather$ReferenceET,
    years = years, init_pct = ip,
    planting_date = spec$planting, management = management, smt = spec$smt,
    soil_thwp = spec$soil$thwp, soil_thfc = spec$soil$thfc, soil_ths = spec$soil$ths,
    soil_ksat = spec$soil$ksat, soil_depth = spec$soil$depth,
    crop_params = spec$crop_params)
  setDT(a)
  a[, .(year, yield_bu = yield_t_ha * .T_HA_TO_BU_AC, irr_acin = irr_mm * .MM_TO_AC_IN)]
}

# Evaluate a spec against NASS over eval_years; irrigated level judged on recent_years
# (NASS irrigated carries a technology trend the fixed cultivar cannot reproduce).
eval_spec <- function(weather, obs, spec, eval_years, recent_years) {
  rf <- run_calibrated(weather, spec, "rainfed", eval_years)[year %in% eval_years]
  ir <- run_calibrated(weather, spec, "irrigated", eval_years)[year %in% eval_years]
  mr <- merge(obs, rf[, .(year, s = yield_bu)], by = "year")
  mi <- merge(obs, ir[, .(year, s = yield_bu, acin = irr_acin)], by = "year")
  recent <- mi[year %in% recent_years]
  list(rf_bias = mean(mr$s - mr$nonirr, na.rm = TRUE),
       rf_rmse = sqrt(mean((mr$s - mr$nonirr)^2, na.rm = TRUE)),
       rf_corr = cor(mr$s, mr$nonirr, use = "complete.obs"),
       ir_recent_bias = mean(recent$s - recent$irr, na.rm = TRUE),
       ir_mean = mean(mi$s), irr_acin = mean(mi$acin))
}

# Scalar score (lower = better). Calibrate on the DRYLAND (non-irrigated) fit: level (|bias|),
# pattern (reward corr), rmse a mild tiebreak. Irrigated is deliberately NOT scored: observed
# NASS "irrigated" yield is confounded by each region's well capacity (low-capacity wells bind
# and depress observed irrigated below the crop's water-non-limited potential), so it is not a
# clean calibration target -- and irrigated yield is insensitive to the site levers anyway.
# The released data sweeps well capacity, so well-limited irrigated yields appear there.
calib_score <- function(m, weights = c(bias = 1, rmse = 0.5, corr = 40)) {
  abs(m$rf_bias) * weights["bias"] + m$rf_rmse * weights["rmse"] -
    m$rf_corr * weights["corr"]
}

# Default candidate grid over SITE levers (soil available water x rooting depth x planting x
# off-season recharge k), with FAO-default crop physiology held fixed. Region-agnostic
# starting point; widen/narrow per region.
default_calib_grid <- function(thfc = c(0.17, 0.20, 0.23),
                               depth = c(1.0, 1.2),
                               planting = c("05/10", "05/20"),
                               k = c(0.4, 0.6, 0.8)) {
  g <- CJ(thfc = thfc, depth = depth, planting = planting, k = k, sorted = FALSE)
  lapply(seq_len(nrow(g)), function(i)
    calib_spec(thfc = g$thfc[i], depth = g$depth[i],
               planting = g$planting[i], k = g$k[i]))
}

# Main entry point. Searches `candidates` (default: default_calib_grid()), scores each
# against NASS, returns the ranked table, the best spec, and its metrics.
calibrate_corn <- function(weather, obs,
                           candidates = default_calib_grid(),
                           eval_years = NULL, recent_years = NULL,
                           score_fn = calib_score, verbose = TRUE) {
  init_aquacrop()
  if (is.null(eval_years))   eval_years   <- sort(obs$year)
  if (is.null(recent_years)) recent_years <- tail(sort(obs$year), 5)
  rows <- lapply(seq_along(candidates), function(i) {
    sp <- candidates[[i]]
    # AquaCrop rejects some very-low-available-water soils; skip such candidates rather than
    # abort the whole search.
    m <- tryCatch(eval_spec(weather, obs, sp, eval_years, recent_years),
                  error = function(e) NULL)
    if (is.null(m)) { if (verbose) cat(sprintf("  [%d/%d] skipped (infeasible soil)\n", i, length(candidates))); return(NULL) }
    if (verbose) cat(sprintf("  [%d/%d] thFC=%.2f depth=%.1f plant=%s k=%.2f -> rf_bias=%+.0f rf_corr=%.2f ir_recent_bias=%+.0f\n",
        i, length(candidates), sp$soil$thfc, sp$soil$depth, sp$planting, sp$k,
        m$rf_bias, m$rf_corr, m$ir_recent_bias))
    data.table(i = i, thfc = sp$soil$thfc, depth = sp$soil$depth, planting = sp$planting,
               k = sp$k, as.data.table(m), score = score_fn(m))
  })
  res <- rbindlist(rows)[order(score)]
  list(ranked = res, best = candidates[[res$i[1]]], best_metrics = res[1])
}
