# Region config: Champion (Chase County, Nebraska) -- the Phase-1 corn site.
#
# A region config is pure DATA: every region-specific parameter the generic action runners
# (code/run/01-weather.R, 02-calibrate.R, 03-generate.R) need, in one auditable place. Adding a
# region == adding one of these files; no engine or runner edits. The region-agnostic ENGINE
# (code/engine/*) reads these fields; nothing region-specific is hard-coded in the engine.
#
# NOTE (2026-05-31): calibrating from this config on the full 1979-2025 weather selects
# thFC 0.20, depth 1.2 m, k 0.4, planting 05/10 (FAO-default crop). The grid is calibrate.R's
# default_calib_grid() defaults. This SUPERSEDES the earlier interactively-derived spec (planting
# 05/20), which had been calibrated on the legacy 1999-2018 weather cache; on the full series
# (giving 1999 a proper antecedent off-season) 05/10 fits marginally better. Adopting 05/10 makes
# calibration and generation use the same weather and reproduce end-to-end from raw via
# code/run/02-calibrate.R champion. The Champion grid is regenerated on this spec.

region <- list(
  name  = "champion",
  label = "Champion (Chase County, NE)",

  # --- action 01: weather (single gridMET cell at the site; FAO-56 pet used as ETo) ---
  weather = list(
    lon = -101.73, lat = 40.47,
    pull_years = 1979:2025),            # 1979 gives 1980 a real antecedent off-season

  # --- action 02: calibration vs observed USDA NASS (dryland-scored; FAO-conservative crop) ---
  calibration = list(
    nass_csv     = "data/raw/nass/nass_chase_corn_yield.csv",
    eval_years   = 1999:2018,           # recent window (avoids NASS technology trend; register Q7)
    recent_years = 2014:2018,           # irrigated level judged on the recent end only
    grid = list(thfc     = c(0.17, 0.20, 0.23),
                depth    = c(1.0, 1.2),
                planting = c("05/10", "05/20"),
                k        = c(0.4, 0.6, 0.8))),

  # --- action 03: generation (strategy x well-capacity x weather-year sweep) ---
  generation = list(
    gen_years   = 1980:2025,            # released window (register Q7)
    smt_levels  = c(40, 55, 70, 85, 100),   # 5^4 = 625 SMT strategies (register Q5)
    wells_gpm   = seq(100, 1000, 50),        # 19 capacities, dense to the ~1000-gpm plateau (Q9)
    field_acres = 130),

  # all derived artifacts for this region live here (created if absent)
  derived_dir = "data/derived/champion")
