# Action 04b: seasonal stopping levels for the selected strategies of a region, generalized from
# code/run/04-generate-sheridan-myfa-stop.R (which is kept as it is, for region sheridan_myfa).
#
# For every strategy in data/derived/<region>_stop/strategies.csv, every weather year of the region
# and every stopping level (quarter inches from 0.25 up to the largest single-season irrigation of
# those strategies, rounded down to a quarter inch), one AquaCrop season in which irrigation follows
# the strategy until cumulative irrigation reaches the level and then stops for the rest of the
# season (AquaCrop's MaxIrrSeason, passed through run_corn_grid(season_caps = )).
# Location, weather, calibrated settings and daily limit are the region's; nothing in the region's
# own folder is written. Output goes only to data/derived/<region>_stop/:
#   chunks/stop_<YYYY>_<b>.rds   one file per (weather year, block of levels), written atomically;
#                                an existing file is skipped, so the script resumes after a crash
#   grid_stop_<Y0>_<Y1>.rds      all years stacked, written only if every check below passes
# Columns: year, smt1..smt4, refill_pct, stop_in (inches), yield_bu (bu/acre), ir_acin (acre-inches
# per acre).
# Usage: Rscript code/run/04-generate-stop-levels.R <region>

suppressMessages({library(parallel); library(data.table)})
source("code/engine/calibrate.R"); source("code/engine/generate.R")
args <- commandArgs(trailingOnly = TRUE); stopifnot(length(args) == 1L)
source(sprintf("code/regions/%s.R", args[1]))   # defines `region`

N_CORES <- 18
g   <- region$generation
src <- region$derived_dir
dd  <- paste0(src, "_stop")
chunk_dir <- file.path(dd, "chunks")
dir.create(chunk_dir, recursive = TRUE, showWarnings = FALSE)
stopifnot(length(g$wells_gpm) == 1L)

spec  <- readRDS(file.path(src, "calibration.rds"))
W     <- as.data.table(readRDS(file.path(src, "weather.rds")))
strat <- fread(file.path(dd, "strategies.csv"))   # smt1, smt2, smt3, smt4, refill_pct
years <- g$gen_years
key   <- c("year", "smt1", "smt2", "smt3", "smt4", "refill_pct")
base  <- as.data.table(readRDS(file.path(src, sprintf("grid_%d_%d.rds", min(years), max(years)))))[practice == "irrigated"]
sel   <- base[strat, on = setdiff(key, "year")]
stopifnot(nrow(sel) == nrow(strat) * length(years), !anyNA(sel$ir_acin))
stop_in <- seq(0.25, floor(max(sel$ir_acin) * 4) / 4, by = 0.25)     # stopping levels (inches)
blocks  <- split(stop_in, cut(seq_along(stop_in), 4, labels = 1:4))  # a job is one year and one block
jobs    <- CJ(year = years, b = names(blocks))
chunk_file <- function(y, b) file.path(chunk_dir, sprintf("stop_%04d_%s.rds", y, b))

one_job <- function(i) {
  y <- jobs$year[i]; b <- jobs$b[i]; levels_in <- blocks[[b]]
  cf <- chunk_file(y, b)
  if (file.exists(cf)) return(invisible(NULL))
  init_aquacrop()
  cap_mm <- gpm_to_mm_day(g$wells_gpm, g$field_acres)
  ip     <- offseason_init_pct(W, y, spec)
  out <- rbindlist(lapply(sort(unique(strat$refill_pct)), function(r) {
    sg <- strat[refill_pct == r]
    setDT(run_corn_grid(format(W$Date, "%Y-%m-%d"),
                        W$MinTemp, W$MaxTemp, W$Precipitation, W$ReferenceET,
                        year = y, init_pct = ip,
                        smt_grid = lapply(seq_len(nrow(sg)),
                                          function(i) as.numeric(sg[i, .(smt1, smt2, smt3, smt4)])),
                        caps = as.list(cap_mm), refill_grid = r, planting_date = spec$planting,
                        soil_thwp = spec$soil$thwp, soil_thfc = spec$soil$thfc,
                        soil_ths = spec$soil$ths, soil_ksat = spec$soil$ksat,
                        soil_depth = spec$soil$depth, crop_params = spec$crop_params,
                        season_caps = as.list(levels_in * 25.4)))
  }))
  out[, `:=`(year = y, stop_in = round(max_irr_season / 25.4 * 4) / 4,
             yield_bu = yield_t_ha * .T_HA_TO_BU_AC, ir_acin = irr_mm * .MM_TO_AC_IN)]
  out <- out[, .(year, smt1, smt2, smt3, smt4, refill_pct, stop_in, yield_bu, ir_acin)]
  tmp <- paste0(cf, ".tmp"); saveRDS(out, tmp); file.rename(tmp, cf)   # atomic publish
  invisible(NULL)
}

todo <- which(!file.exists(chunk_file(jobs$year, jobs$b)))
cat(sprintf("%s_stop: %d strategies x %d stopping levels (0.25 to %.2f in) x %d years; %d of %d chunks to compute\n",
            args[1], nrow(strat), length(stop_in), max(stop_in), length(years), length(todo), nrow(jobs)))
if (length(todo)) {
  t0 <- Sys.time()
  cl <- makeCluster(min(N_CORES, length(todo)))
  clusterEvalQ(cl, {
    suppressMessages(library(data.table))
    source("code/engine/calibrate.R"); source("code/engine/generate.R")
  })
  clusterExport(cl, c("W", "spec", "g", "strat", "blocks", "jobs", "chunk_dir", "chunk_file"),
                envir = environment())
  parLapplyLB(cl, todo, one_job)
  stopCluster(cl)
  cat(sprintf("  computed in %.0f min\n", as.numeric(Sys.time() - t0, units = "mins")))
}
stopifnot(all(file.exists(chunk_file(jobs$year, jobs$b))))

# ---- Stack and check against the table without a stopping level
S <- rbindlist(lapply(chunk_file(jobs$year, jobs$b), function(f) readRDS(f)[, stop_in := as.numeric(stop_in)]))
setorder(S, year, smt1, smt2, smt3, smt4, refill_pct, stop_in)
chk <- base[S, on = key, .(stop_in = i.stop_in, ir0 = x.ir_acin, y0 = x.yield_bu, ir = i.ir_acin, y = i.yield_bu)]
stopifnot(
  nrow(S) == length(years) * nrow(strat) * length(stop_in),   # complete grid
  S[, .N, by = stop_in][, all(N == length(years) * nrow(strat)) && setequal(stop_in, ..stop_in)],
  !anyNA(chk),                                                 # every row has its match without a level
  chk[, max(abs(ir - pmin(ir0, stop_in)))] < 1e-6,             # irrigation = amount without a level, or exactly the level
  chk[stop_in >= ir0, max(abs(y - y0))] < 1e-9)                # a level that is never reached changes nothing
out_file <- file.path(dd, sprintf("grid_stop_%d_%d.rds", min(years), max(years)))
saveRDS(S, out_file)
cat(sprintf("  wrote %s (%d rows); checks passed. Seasons stopped by the level: %.0f%%\n",
            out_file, nrow(S), 100 * chk[, mean(stop_in < ir0)]))
