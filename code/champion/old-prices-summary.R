# Each design's average water use and profit over years 1 to 30 under the earlier prices (corn $4/bu,
# irrigation $6 per acre-inch, fixed cost $600/acre), for the statement in the Methods that the results
# are not sensitive to prices. Writes results/old_prices_design_summary.rds, which the main text reads.
#
# The input is the main simulation file of a run with the earlier prices. To make it, from the project root:
#   1. set corn_P <- 4; ir_P <- 6; fixed_cost <- 600 at the top of code/champion/R/model.R;
#   2. run step 1 (code/champion/01-data-prep.qmd), which stores each choice's profit for step 2;
#   3. Rscript code/champion/02-solve-simulate.R champion results_old_prices   (about 2 hours on 10 cores);
#   4. Rscript code/champion/old-prices-summary.R results_old_prices/simulation/sim_results_all.rds
#   5. restore the prices in model.R and run step 1 again.

suppressMessages(library(data.table))
sim <- as.data.table(readRDS(commandArgs(TRUE)[1]))
out <- sim[period <= 30, .(ir30 = mean(ir), profit30 = mean(profit)), by = .(annual_quota, alloc_year, max_co_ratio, pen_ratio)]
stopifnot(nrow(out) == 2088)
saveRDS(out, "results/old_prices_design_summary.rds")
