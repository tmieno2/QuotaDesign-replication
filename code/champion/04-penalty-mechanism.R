# Checks behind the SI section "Penalty multiplier and long-run water use" (preprint_si.qmd): why, with
# full carry-over, long-run use can be lower under a penalty multiplier of 1.5 than under 2.
# Annual quota 10 inches, maximum carry-over ratio 3. Reads the decision rules saved by
# 02-solve-simulate.R (results/optimal_choice/) and writes results/penalty_mechanism.rds, a list of
#   last_year: the last year of each allocation period, years 16 to 50, 20,000 farmers: mean balance,
#              share of farmers whose choice can pump more than the balance (its largest single-year
#              irrigation exceeds the balance), share who overuse, mean overuse among them (inches)
#   free_bank: banked quota at the start of each allocation period when the farmer starts with 0, 3 or
#              6 inches of extra banked quota (5-year allocation, multiplier 1.5)
#   discount:  long-run outcomes (years 101 to 150) re-solved with a long horizon (200 years at a 5%
#              discount rate, 600 years at 1%): use, overuse and banked quota
#   early_by_year, early_year2: 1-year allocation, multipliers 1 and 2: use and banked quota in years 1
#              to 30, and in year 2, farmers who carried quota over against farmers who start in debt
# Usage (from the project root): Rscript code/champion/04-penalty-mechanism.R [n_cores]
# About 7 minutes on 8 cores.

source("code/champion/R/model.R")
suppressMessages(library(parallel))
args <- commandArgs(TRUE)
n_cores <- if (length(args)) as.integer(args[1]) else 8L
b <- readRDS("data/processed/champion/smt-yield.rds"); setorder(b, smt, year)
max_ir <- b[, .(max_ir = max(ir)), by = smt]
pol <- function(al, pen) readRDS(sprintf("results/optimal_choice/aq_10_ay_%s_max_co_ratio_3_co_1_pen_%s.rds", al, pen))

last_year <- rbindlist(lapply(c(1, 3, 5), function(al) rbindlist(lapply(c(1, 1.5, 2), function(pen) {
  d <- simulate_design(pol(al, pen), b, num_sim = 20000, summarize = FALSE)[year_in_alloc == al & period > 15]
  d <- max_ir[d, on = "smt"][, over := pmax(ir - pmax(W, 0), 0)]
  d[, .(alloc_year = al, pen_ratio = pen, balance = mean(W), can_overuse = mean(W >= 0 & max_ir > W + 1e-9),
        share_over = mean(over > 0), over_if_over = mean(over[over > 0]))]
}))))

free_bank <- rbindlist(lapply(c(0, 3, 6), function(e) {
  simulate_design(pol(5, 1.5), b, num_sim = 20000, endowment = e)[year_in_alloc == 1, .(endowment = e, period, bank = W_start - 50)]
}))

runs <- CJ(rate = c(0.05, 0.01), alloc_year = c(1, 5), pen_ratio = c(1.5, 2))
discount <- rbindlist(mclapply(seq_len(nrow(runs)), function(i) {
  r <- runs[i]
  s <- solve_design(b, 10, r$alloc_year, r$pen_ratio, 3, 1, horizon = if (r$rate == 0.05) 200 else 600, delta = 1 / (1 + r$rate))
  w <- simulate_design(s, b, num_sim = 20000)[period %between% c(101, 150)]
  data.table(r, use = w[, mean(ir)], over = w[, mean(over_in)], bank = w[year_in_alloc == 1, mean(W_start)] - 10 * r$alloc_year)
}, mc.cores = n_cores, mc.preschedule = FALSE))

early <- lapply(c(1, 2), function(pen) {
  d <- simulate_design(pol(1, pen), b, num_sim = 20000, summarize = FALSE)
  list(by_year = d[period <= 30, .(pen_ratio = pen, use = mean(ir), bank = mean(W_start) - 10), by = period],
       year2 = d[period == 2, .(pen_ratio = pen, share = .N / 20000, balance = mean(W_start), use = mean(ir)),
                 by = .(group = fifelse(W_start > 10 + 1e-9, "carry-over", fifelse(W_start < 10 - 1e-9, "in debt", "exactly 10")))])
})

out <- list(last_year = last_year, free_bank = free_bank, discount = discount,
            early_by_year = rbindlist(lapply(early, `[[`, "by_year")), early_year2 = rbindlist(lapply(early, `[[`, "year2")))
saveRDS(out, "results/penalty_mechanism.rds")
print(out$last_year, digits = 3); print(out$free_bank[period %in% c(1, 6, 11, 21, 46)], digits = 3); print(out$discount, digits = 3)
print(out$early_by_year[period <= 8], digits = 3); print(out$early_year2, digits = 3)
