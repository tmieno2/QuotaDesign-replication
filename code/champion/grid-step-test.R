# Check behind the SI paragraph "Grid step" (preprint_si.qmd, section 7.4). The published runs round
# the quota balance to a grid with a step of 0.25 inch. This script solves and simulates again, with a
# step of 0.05 inch, the nine designs of SI Table S3: annual quota 10 inches, full carry-over (maximum
# carry-over ratio 3), penalty multipliers 1, 1.5 and 2, allocation periods of 1, 3 and 5 years,
# 500,000 farmers. It writes results/grid_step_test.rds: the yearly averages of these nine designs on
# both grids (column grid: 0.25 from results/simulation/sim_results_all.rds, 0.05 from this run).
# Usage (from the project root): Rscript code/champion/grid-step-test.R [n_cores]
# About 20 minutes on 9 cores (the 5-year designs take longest).

source("code/champion/R/model.R")
suppressMessages(library(parallel))
args <- commandArgs(TRUE)
n_cores <- if (length(args)) as.integer(args[1]) else 9L
b <- readRDS("data/processed/champion/smt-yield.rds"); setorder(b, smt, year)
d <- CJ(alloc_year = c(5, 3, 1), pen_ratio = c(1, 1.5, 2))

fine <- mclapply(seq_len(nrow(d)), function(i)
  simulate_design(solve_design(b, 10, d$alloc_year[i], d$pen_ratio[i], 3, 1, dW = 0.05), b),
  mc.cores = n_cores, mc.preschedule = FALSE)
if (any(sapply(fine, inherits, "try-error"))) stop("a design failed: ", paste(Filter(function(x) inherits(x, "try-error"), fine), collapse = "\n"))

pub <- as.data.table(readRDS("results/simulation/sim_results_all.rds"))[
  annual_quota == 10 & max_co_ratio == 3 & pen_ratio %in% d$pen_ratio]
saveRDS(rbind(pub[, grid := 0.25], rbindlist(fine)[, grid := 0.05]), "results/grid_step_test.rds")
