# Yield-data generation: sweep the irrigation-strategy x well-capacity x weather-year grid
# under a confirmed calibration, producing the raw (long) yield-water panel. Configurable:
# weather, calibration spec, years, strategy grid, and caps are all arguments.
#
# Each season is initialized by the off-season water-balance rule (register Q3), so seasons
# are run independently. Depends: data.table, the runner (run_corn_grid / run_calibrated) via
# code/engine/calibrate.R (which must be sourced first).

suppressMessages(library(data.table))

# 1 gpm over a field (acres) -> mm/day applied depth. (1 gpm = 5.45099 m^3/day.)
gpm_to_mm_day <- function(gpm, field_acres = 130) {
  gpm * 5.450992 / (field_acres * 4046.8564224) * 1000
}

# Build the SMT strategy grid: every length-4 per-stage combination of `levels`.
smt_strategy_grid <- function(levels = c(40, 70, 100)) {
  g <- expand.grid(s1 = levels, s2 = levels, s3 = levels, s4 = levels)
  lapply(seq_len(nrow(g)), function(i) as.numeric(g[i, ]))
}

# Generate the full panel for one calibration over `years`. `wells_gpm` are well capacities;
# they are converted to MaxIrr (mm/day) for the field size. Rainfed (no irrigation) is added
# once per year as the zero-water floor. Returns a long data.table.
generate_grid <- function(weather, spec, years,
                          smt_levels = c(40, 70, 100),
                          wells_gpm = c(200, 400, 600, 800, 1000, 1200),
                          field_acres = 130, verbose = TRUE) {
  init_aquacrop()
  dates <- format(weather$Date, "%Y-%m-%d")
  strat <- smt_strategy_grid(smt_levels)
  caps_mm <- gpm_to_mm_day(wells_gpm, field_acres)
  ip_all <- offseason_init_pct(weather, years, spec)

  out <- vector("list", length(years))
  for (j in seq_along(years)) {
    y <- years[j]
    # irrigated grid (strategies x caps) for this year
    d <- run_corn_grid(dates, weather$MinTemp, weather$MaxTemp, weather$Precipitation,
                       weather$ReferenceET, year = y, init_pct = ip_all[j],
                       smt_grid = strat, caps = caps_mm, planting_date = spec$planting,
                       soil_thwp = spec$soil$thwp, soil_thfc = spec$soil$thfc,
                       soil_ths = spec$soil$ths, soil_ksat = spec$soil$ksat,
                       soil_depth = spec$soil$depth, crop_params = spec$crop_params)
    setDT(d)
    d[, well_gpm := wells_gpm[match(round(max_irr, 4), round(caps_mm, 4))]]
    d[, `:=`(year = y, practice = "irrigated")]
    # rainfed floor (cap-independent)
    rf <- run_calibrated(weather, spec, "rainfed", y)
    rf <- data.table(smt1 = NA_real_, smt2 = NA_real_, smt3 = NA_real_, smt4 = NA_real_,
                     max_irr = NA_real_, well_gpm = 0, year = y, practice = "rainfed",
                     yield_t_ha = rf$yield_bu / .T_HA_TO_BU_AC, irr_mm = 0)
    out[[j]] <- rbind(d, rf, fill = TRUE)
    if (verbose) cat(sprintf("  year %d done (%d rows)\n", y, nrow(out[[j]])))
  }
  # conversion constants .T_HA_TO_BU_AC / .MM_TO_AC_IN are defined in code/engine/calibrate.R, which
  # is always sourced alongside this file (generate_grid -> init_aquacrop()); reuse them here
  # rather than re-hardcoding, so the unit conversion has a single source of truth.
  panel <- rbindlist(out, use.names = TRUE)
  panel[, `:=`(yield_bu = yield_t_ha * .T_HA_TO_BU_AC, ir_acin = irr_mm * .MM_TO_AC_IN)]
  panel[, .(year, practice, smt1, smt2, smt3, smt4, well_gpm,
            max_irr_mm = max_irr, yield_bu, ir_acin)]
}

# ---------------------------------------------------------------------------
# Chunk generators (Sheridan expanded grid; register: refill_pct). The expanded run is sliced
# into persistent, atomically-written chunk files so a long multi-hour run survives crashes and
# resumes across machines (see code/run/03-generate-sheridan-expanded.R). Each chunk is one
# (refill_pct, year) slice of the IRRIGATED grid, plus a separate one-row rainfed slice per year.
# These return the FINAL released schema directly, so the combiner just stacks them.
.PANEL_COLS <- c("year", "practice", "smt1", "smt2", "smt3", "smt4",
                 "refill_pct", "well_gpm", "max_irr_mm", "yield_bu", "ir_acin")

# Irrigated chunk: every length-4 strategy over `smt_levels`, at a single `refill_pct`, across
# all `wells_gpm`, for ONE year. Returns a data.table in .PANEL_COLS order. `refill_pct` is the
# SMT-method refill target (% of TAW); 100 reproduces the stock refill-to-field-capacity model
# exactly. Args: weather (daily table), spec (calibration spec), year (int), smt_levels (numeric
# vector of per-stage SMT levels), refill_pct (scalar), wells_gpm (numeric vector), field_acres.
generate_irrigated_chunk <- function(weather, spec, year, smt_levels, refill_pct,
                                     wells_gpm, field_acres = 130) {
  init_aquacrop()
  strat   <- smt_strategy_grid(smt_levels)
  caps_mm <- gpm_to_mm_day(wells_gpm, field_acres)
  ip      <- offseason_init_pct(weather, year, spec)   # length-1 antecedent moisture
  d <- run_corn_grid(format(weather$Date, "%Y-%m-%d"),
                     weather$MinTemp, weather$MaxTemp, weather$Precipitation, weather$ReferenceET,
                     year = year, init_pct = ip, smt_grid = strat, caps = as.list(caps_mm),  # list even for one capacity
                     refill_grid = refill_pct, planting_date = spec$planting,
                     soil_thwp = spec$soil$thwp, soil_thfc = spec$soil$thfc,
                     soil_ths = spec$soil$ths, soil_ksat = spec$soil$ksat,
                     soil_depth = spec$soil$depth, crop_params = spec$crop_params)
  setDT(d)
  d[, well_gpm := wells_gpm[match(round(max_irr, 4), round(caps_mm, 4))]]
  d[, `:=`(year = year, practice = "irrigated",
           yield_bu = yield_t_ha * .T_HA_TO_BU_AC, ir_acin = irr_mm * .MM_TO_AC_IN,
           max_irr_mm = max_irr)]
  d[, .PANEL_COLS, with = FALSE]
}

# Rainfed chunk: the cap-independent, refill-independent zero-water floor for ONE year (one row,
# refill_pct = NA). Returns a one-row data.table in .PANEL_COLS order.
generate_rainfed_chunk <- function(weather, spec, year) {
  init_aquacrop()
  rf <- run_calibrated(weather, spec, "rainfed", year)   # data.table(year, yield_bu, irr_acin)
  data.table(year = year, practice = "rainfed",
             smt1 = NA_real_, smt2 = NA_real_, smt3 = NA_real_, smt4 = NA_real_,
             refill_pct = NA_real_, well_gpm = 0, max_irr_mm = NA_real_,
             yield_bu = rf$yield_bu[1], ir_acin = 0)[, .PANEL_COLS, with = FALSE]
}

# Per-(strategy, refill, well) expected yield and irrigation, averaged over the weather years
# (the stochastic-DGP summary a consumer like QuotaDesign uses). refill_pct is a grouping key, so
# each (strategy, refill, well) cell gets its own expected-value row.
summarize_panel <- function(panel) {
  panel[, .(e_yield = mean(yield_bu), e_ir = mean(ir_acin),
            sd_yield = sd(yield_bu), sd_ir = sd(ir_acin), n_year = .N),
        by = .(practice, smt1, smt2, smt3, smt4, refill_pct, well_gpm)]
}

# Water-efficiency frontier (convenience view, register Q6): for each well capacity, the
# non-dominated strategies in expected (irrigation, yield) space -- i.e. no other strategy at
# that capacity gives >= yield with <= irrigation. A "strategy" now includes its refill_pct, so
# (smt1..4, refill_pct) combinations compete jointly on the frontier. The rainfed point (0 water,
# refill_pct = NA) anchors each capacity.
frontier_view <- function(summ, tol = 1e-6) {
  rf <- summ[practice == "rainfed", .(e_yield = mean(e_yield), e_ir = 0)]
  out <- list()
  for (w in sort(unique(summ[well_gpm > 0]$well_gpm))) {
    cand <- rbind(summ[well_gpm == w,
                       .(well_gpm = w, smt1, smt2, smt3, smt4, refill_pct, e_yield, e_ir)],
                  data.table(well_gpm = w, smt1 = NA, smt2 = NA, smt3 = NA, smt4 = NA,
                             refill_pct = NA, e_yield = rf$e_yield, e_ir = rf$e_ir))
    # Proper Pareto filter: drop any point another strategy dominates (strictly higher yield at
    # no more irrigation). Robust to near-tie e_ir, where a cummax envelope can keep the wrong
    # one of two strategies at the same irrigation level.
    ey <- cand$e_yield; ei <- cand$e_ir
    dominated <- vapply(seq_along(ey),
                        function(i) any(ey > ey[i] + tol & ei <= ei[i] + tol), logical(1))
    out[[as.character(w)]] <- cand[!dominated]
  }
  setorder(rbindlist(out), well_gpm, e_ir)
}
