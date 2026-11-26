# Solve and simulate every case-1 quota design (results/qd_parameter_case_1.rds, 2,088 designs)
# and write the three simulation files the figure script (code/05-make-figures-tables.qmd) reads,
# in the same format as the earlier version's code (02-1-solve-DP.qmd, 03-1-simulate.qmd;
# commit da8b57e of the replication repository).
#
# Usage (from the project root):
#   Rscript code/champion/02-solve-simulate.R <data> <out_dir> [n_cores] [design_rows]
#   <data>: champion (data/processed/champion/smt-yield.rds, from 01-data-prep.qmd). The project's
#           working version also accepted two test data sets that are not part of this repository.
#   <out_dir>: results (the folder the figure script and the manuscripts read). Writes
#     <out_dir>/optimal_choice/<design>.rds       policy of the first allocation period
#     <out_dir>/simulation/parts/<design>.rds     per-design summary (500,000 farmers)
#     <out_dir>/simulation/sim_results_all.rds    main run (as results/simulation/sim_results_all.rds)
#     <out_dir>/sim_results_with_end.rds          endowment run (AQ 10, endowment 0 to 15)
#     <out_dir>/sim_dist.rds                      10,000 farmers per design, one row per farmer-year
#   [design_rows]: optional, e.g. 1:50, to run part of the main run only (tests).
# Each design is written as soon as it is done and skipped when its file exists, so the script
# resumes after a stop.

source("code/champion/R/model.R")
suppressMessages(library(parallel))
args <- commandArgs(TRUE)
data_name <- args[1]; out_dir <- args[2]
n_cores <- if (length(args) >= 3) as.integer(args[3]) else 10L

b <- switch(data_name,
  champion = readRDS("data/processed/champion/smt-yield.rds"),
  stop("unknown data: ", data_name))
setorder(b, smt, year)
cat(sprintf("%s: %d choices, %d weather years\n", data_name, uniqueN(b$smt), uniqueN(b$year)))

designs <- readRDS("results/qd_parameter_case_1.rds")[, dp_result_file := NULL]
designs[, name := sprintf("aq_%s_ay_%s_max_co_ratio_%s_co_%s_pen_%s", annual_quota, alloc_year, max_co_ratio, co_ratio, pen_ratio)]
for (d in c("optimal_choice", "simulation/parts", "simulation/parts_end")) dir.create(file.path(out_dir, d), recursive = TRUE, showWarnings = FALSE)
pol_file <- function(nm) file.path(out_dir, "optimal_choice", paste0(nm, ".rds"))

run_parallel <- function(idx, f) {
  r <- mclapply(idx, function(i) tryCatch(f(i), error = function(e) paste("design", i, ":", conditionMessage(e))),
                mc.cores = n_cores, mc.preschedule = FALSE)
  err <- unlist(Filter(is.character, r))
  if (length(err)) stop("failed:\n", paste(err, collapse = "\n"))
}

# ---- main run --------------------------------------------------------------------------
rows <- if (length(args) >= 4) eval(parse(text = args[4])) else seq_len(nrow(designs))
t0 <- Sys.time()
run_parallel(rows, function(i) {
  d <- designs[i]
  part <- file.path(out_dir, "simulation/parts", paste0(d$name, ".rds"))
  if (file.exists(part)) return(NULL)
  sol <- if (file.exists(pol_file(d$name))) readRDS(pol_file(d$name)) else {
    s <- solve_design(b, d$annual_quota, d$alloc_year, d$pen_ratio, d$max_co_ratio, d$co_ratio)
    saveRDS(s, pol_file(d$name)); s
  }
  saveRDS(simulate_design(sol, b), part)
  NULL
})
cat(sprintf("main run: %d designs in %.1f min\n", length(rows), as.numeric(difftime(Sys.time(), t0, units = "mins"))))
if (length(args) >= 4) quit(save = "no")

parts <- file.path(out_dir, "simulation/parts", paste0(designs$name, ".rds"))
stopifnot(all(file.exists(parts)))
saveRDS(rbindlist(lapply(parts, readRDS)), file.path(out_dir, "simulation/sim_results_all.rds"))

# convergence check (Methods): share of balance grid points at or above zero where the policies of the
# first and second allocation periods choose the same strategy (below zero only no irrigation is allowed)
agree <- rbindlist(lapply(designs$name, function(nm) {
  s <- readRDS(pol_file(nm)); ok <- s$W_ls >= 0
  data.table(name = nm, agree = mean(unlist(lapply(s$pol, `[`, ok)) == unlist(lapply(s$pol2, `[`, ok))))
}))
saveRDS(agree, file.path(out_dir, "policy_agreement.rds"))
cat(sprintf("policy agreement, periods 1 and 2: mean %.4f, min %.4f\n", mean(agree$agree), min(agree$agree)))

# ---- endowment run (as 03-1-simulate.qmd: AQ 10, AL 1, 3, 5, endowment 0 to 15) ---------
end_designs <- designs[annual_quota == 10 & alloc_year %in% c(1, 3, 5)][, .(name, k = 1)][data.table(endowment = 0:15, k = 1), on = "k", allow.cartesian = TRUE]
t0 <- Sys.time()
run_parallel(seq_len(nrow(end_designs)), function(i) {
  e <- end_designs[i]
  part <- file.path(out_dir, "simulation/parts_end", sprintf("%s_end_%d.rds", e$name, e$endowment))
  if (!file.exists(part)) saveRDS(simulate_design(readRDS(pol_file(e$name)), b, endowment = e$endowment), part)
  NULL
})
saveRDS(rbindlist(lapply(file.path(out_dir, "simulation/parts_end", sprintf("%s_end_%d.rds", end_designs$name, end_designs$endowment)), readRDS)),
        file.path(out_dir, "sim_results_with_end.rds"))
cat(sprintf("endowment run: %d simulations in %.1f min\n", nrow(end_designs), as.numeric(difftime(Sys.time(), t0, units = "mins"))))

# ---- distribution run (as 03-1-simulate.qmd: AQ 10, AL 1, penalty 1 and 2, cap 0 and 3) ---
dist_names <- designs[annual_quota == 10 & alloc_year %in% c(1, 7) & pen_ratio %in% c(1, 2) & max_co_ratio %in% c(0, 3), name]
saveRDS(rbindlist(lapply(dist_names, function(nm) simulate_design(readRDS(pol_file(nm)), b, num_sim = 10000, summarize = FALSE))),
        file.path(out_dir, "sim_dist.rds"))
cat("done\n")
