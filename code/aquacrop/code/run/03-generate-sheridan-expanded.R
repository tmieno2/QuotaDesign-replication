# Action 03 (generation, EXPANDED grid): produce the Sheridan yield-water dataset over the
# expanded strategy grid -- the SMT strategy x REFILL-target x well-capacity x weather-year sweep
# under the region's confirmed calibration. This is the long (~12 h on 12 cores, ~3.4M AquaCrop
# runs) job. It ONLY writes persistent per-(refill, year) chunk files; assembly/validation is the
# separate combine step (code/run/03-combine-sheridan-expanded.R). Usage:
#   Rscript code/run/03-generate-sheridan-expanded.R [region]    # default region: sheridan
#   (re-run as many times as needed; completed chunks are skipped, so it RESUMES after any crash
#    or machine move)
#
# Why a dedicated script (vs the generic 03-generate.R): this region adds a `refill_levels`
# dimension (the partial-refill patch, code/engine/aquacrop_runner.py) and uses a persistent,
# never-auto-deleted chunk store in the DATA folder (not the throwaway data/derived/cache/), so a
# multi-hour run on another machine is crash-safe and its intermediate data is preserved.
#
# Chunk store (gitignored, persistent):
#   data/derived/<region>/chunks/refill<RRR>_<YYYY>.rds   irrigated: smt_levels^4 strategies x wells
#   data/derived/<region>/chunks/rainfed_<YYYY>.rds       rainfed floor: 1 row (refill-independent)
# Each chunk is written atomically (tmp + rename) the instant it finishes; an existing chunk file
# is skipped on the next run. Self-contained: no dependency on any prior grid_*.rds.

suppressMessages({library(parallel); library(data.table)})
source("code/engine/calibrate.R"); source("code/engine/generate.R")

N_CORES <- 18
args <- commandArgs(trailingOnly = TRUE)
region_name <- if (length(args) >= 1L) args[1] else "sheridan"
source(sprintf("code/regions/%s.R", region_name))   # defines `region`

g  <- region$generation; dd <- region$derived_dir
if (is.null(g$refill_levels))
  stop(region_name, ": generation$refill_levels is not defined; this expanded script is only for ",
       "regions with a refill dimension. Use code/run/03-generate.R for the standard grid.")

chunk_dir <- file.path(dd, "chunks")
dir.create(chunk_dir, recursive = TRUE, showWarnings = FALSE)

spec  <- readRDS(file.path(dd, "calibration.rds"))
W     <- as.data.table(readRDS(file.path(dd, "weather.rds")))

# Build the full job list: one chunk per (refill, year) irrigated slice + one per year rainfed.
irr_jobs <- CJ(refill = g$refill_levels, year = g$gen_years)
irr_jobs <- lapply(seq_len(nrow(irr_jobs)),
                   function(i) list(type = "irrigated",
                                    refill = irr_jobs$refill[i], year = irr_jobs$year[i]))
rain_jobs <- lapply(g$gen_years, function(y) list(type = "rainfed", year = y))
jobs <- c(irr_jobs, rain_jobs)

# Pure (no free variables) so it serializes cleanly to the parallel workers.
chunk_file <- function(job, dir) file.path(dir,
  if (job$type == "irrigated") sprintf("refill%03d_%04d.rds", as.integer(job$refill), job$year)
  else                          sprintf("rainfed_%04d.rds", job$year))

n_done0 <- sum(vapply(jobs, function(j) file.exists(chunk_file(j, chunk_dir)), logical(1)))
cat(sprintf("%s expanded: %d chunk-jobs (%d irrigated + %d rainfed); %d already on disk, computing the rest\n",
            region_name, length(jobs), length(irr_jobs), length(rain_jobs), n_done0))

cl <- makeCluster(N_CORES)
clusterEvalQ(cl, {
  suppressMessages(library(data.table))
  source("code/engine/calibrate.R"); source("code/engine/generate.R"); init_aquacrop()
})
clusterExport(cl, c("W", "spec", "g", "chunk_dir", "chunk_file"), envir = environment())

t0 <- Sys.time()
# Each worker computes ONE chunk and atomically publishes it; existing chunks are skipped (resume).
parLapplyLB(cl, jobs, function(job) {
  cf <- chunk_file(job, chunk_dir)
  if (file.exists(cf)) return(invisible(NULL))
  ch <- if (job$type == "irrigated")
          generate_irrigated_chunk(W, spec, job$year, smt_levels = g$smt_levels,
                                   refill_pct = job$refill, wells_gpm = g$wells_gpm,
                                   field_acres = g$field_acres)
        else
          generate_rainfed_chunk(W, spec, job$year)
  tmp <- paste0(cf, ".tmp"); saveRDS(ch, tmp); file.rename(tmp, cf)   # atomic publish
  invisible(NULL)
})
stopCluster(cl)

missing <- jobs[!vapply(jobs, function(j) file.exists(chunk_file(j, chunk_dir)), logical(1))]
cat(sprintf("%s expanded: %d/%d chunks present after %.0f min.\n",
            region_name, length(jobs) - length(missing), length(jobs),
            as.numeric(Sys.time() - t0, units = "mins")))
if (length(missing)) {
  cat(sprintf("  %d chunks still missing -- re-run this script to finish them, then run the combine step.\n",
              length(missing)))
} else {
  cat("  All chunks present. Next: Rscript code/run/03-combine-sheridan-expanded.R", region_name, "\n")
}
