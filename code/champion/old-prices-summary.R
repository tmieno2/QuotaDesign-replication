# Results under the earlier prices (corn $4/bu, irrigation $6 per acre-inch, fixed cost $600/acre), for the
# statement in the Methods that the results are not sensitive to prices and for Supplementary Section 9. Writes
#   results/old_prices_design_summary.rds  each design's average water use and profit over years 1 to 30
#   results/price_comparison.rds           the main text's key results under the current and the earlier prices,
#                                          computed as in the main text (annual quota 10 inches)
#
# The input is the output folder of a run of step 2 with the earlier prices. To make it, from the project root:
#   1. set corn_P <- 4; ir_P <- 6; fixed_cost <- 600 at the top of code/champion/R/model.R;
#   2. run step 1 (code/champion/01-data-prep.qmd), which stores each choice's profit for step 2;
#   3. Rscript code/champion/02-solve-simulate.R champion results_old_prices   (about 2 hours on 10 cores);
#   4. restore the prices in model.R and run step 1 again;
#   5. Rscript code/champion/old-prices-summary.R results_old_prices

suppressMessages(library(data.table))
old_dir <- commandArgs(TRUE)[1]
design_vars <- c("annual_quota", "alloc_year", "max_co_ratio", "pen_ratio")
sim_all <- function(dir) as.data.table(readRDS(file.path(dir, "simulation/sim_results_all.rds")))

design_summary <- sim_all(old_dir)[period <= 30, .(ir30 = mean(ir), profit30 = mean(profit)), by = design_vars]
stopifnot(nrow(design_summary) == 2088)
saveRDS(design_summary, "results/old_prices_design_summary.rds")

# One value per result; Supplementary Section 9 labels them.
key_results <- function(dir) {
  s <- sim_all(dir)
  s10 <- s[annual_quota == 10]
  tot <- s10[period <= 50, .(profit = sum(profit), use = sum(ir)), by = .(alloc_year, max_co_ratio, pen_ratio)]
  total <- function(al, co, pen) tot[alloc_year == al & max_co_ratio == co & pen_ratio == pen, profit]
  long_run <- function(al, pen, v) s10[max_co_ratio == 3 & alloc_year == al & pen_ratio == pen & period > 15 & period <= 50, mean(get(v))]
  pump_saved <- dcast(tot[max_co_ratio == 3 & pen_ratio %in% c(1, 2)], alloc_year ~ pen_ratio, value.var = "use")[, `1` - `2`]
  e <- as.data.table(readRDS(file.path(dir, "sim_results_with_end.rds")))[
    period <= 50 & alloc_year == 1 & max_co_ratio == 3 & pen_ratio == 2, .(profit = sum(profit)), by = endowment]
  at_9 <- s[period <= 30, .(ir = mean(ir), profit = mean(profit)), by = design_vars][abs(ir - 9) < 0.05, range(profit)]
  d <- as.data.table(readRDS(file.path(dir, "sim_dist.rds")))[period == 10 & alloc_year == 1 & pen_ratio == 2]
  c(
    al_5_vs_1 = total(5, 0, 2) - total(1, 0, 2),
    co_vs_al = total(1, 3, 2) - total(5, 0, 2),
    co_3yr = total(3, 3, 2) - total(3, 0.75, 2),
    co_5yr = total(5, 3, 2) - total(5, 0.5, 2),
    co_1yr = total(1, 3, 2) - total(1, 2, 2),
    bank_pen_1 = long_run(1, 1, "W_start") - 10,
    bank_pen_2 = long_run(1, 2, "W_start") - 10,
    profit_lost_pen = total(1, 3, 1) - total(1, 3, 2),
    pump_saved_min = min(pump_saved),
    pump_saved_max = max(pump_saved),
    use_5yr_pen_1 = long_run(5, 1, "ir"),
    use_5yr_pen_15 = long_run(5, 1.5, "ir"),
    use_5yr_pen_2 = long_run(5, 2, "ir"),
    endowment_10 = e[endowment == 10, profit] - e[endowment == 0, profit],
    endowment_5 = e[endowment == 5, profit] - e[endowment == 0, profit],
    gap_at_9 = diff(at_9),
    sd_profit_no_co = d[max_co_ratio == 0, sd(profit)],
    sd_profit_full_co = d[max_co_ratio == 3, sd(profit)],
    share_above_no_co_max = 100 * d[max_co_ratio == 3, mean(ir > d[max_co_ratio == 0, max(ir)])]
  )
}
current <- key_results("results")
saveRDS(data.table(result = names(current), current = unname(current), old = unname(key_results(old_dir))), "results/price_comparison.rds")
