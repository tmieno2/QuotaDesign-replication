# QuotaDesign model for the Champion crop data with seasonal stopping levels.
#
# Same model as the earlier version's code/R/backward_induction.R (solve_BI) and code/R/simulate.R
# (sim_path), in commit da8b57e of the replication repository: balance rule, carry-over cap, penalty, rainfed only when the balance is negative,
# horizon of about 50 years, and the simulation follows the policy of the first allocation
# period. Two implementation differences, both needed for about 10,000 choices and both checked
# against the earlier version's saved results (code/Test/pilot-stopping-level/report.md in the
# project's working repository, not in the replication repository):
#   - the quota grid is uniform with a step of dW inches (0.25), and inside the solver each
#     year's irrigation is rounded to whole grid steps, so the expected next-year value of every
#     grid point and every choice is one matrix product;
#   - the terminal value is the earlier version's one-year payoff, max_s E[profit + 100 * min(0, W - ir)],
#     computed on the grid instead of through a smoothed fit.
# The simulation uses the exact irrigation of each year.

suppressMessages(library(data.table))

# Prices and costs as in the MEWelfareLoss project (2026-11-25): corn $6/bu; pumping $6.25 per acre-inch
# ($0.15/kWh, 500 kWh per acre-foot); other costs $910/acre, the total economic cost of irrigated corn
# under an electric center pivot in UNL's 2026 crop budgets ($1,203.96, Budget 33) less pumping energy
# ($32.83, counted through ir_P) and the opportunity cost of land ($261.90). Other costs enter only the
# simulated profit, never the solver. Before 2026-11-25: $4/bu, $6 per acre-inch, $600/acre.
corn_P <- 6; ir_P <- 6.25; fixed_cost <- 910; sigma <- 1 / (1 + 0.05)

# ---- list of choices ---------------------------------------------------------------------
#' Build the choices from the crop table without stopping levels (`grid_file`) and the table
#' with stopping levels (`stop_file`), with the rule of load_primitives() in the MYFA project:
#' frontier of mean yield against mean irrigation, then the best strategy per 0.05-inch bin of
#' mean irrigation; each kept strategy enters without a stopping level and with every level below
#' its largest single-year irrigation. Choices are numbered by mean irrigation (1 = no irrigation).
#' @return list(base_data = smt, year, yield, ir, profit; strategies = smt, sid, stop, e_ir, e_y)
load_choices <- function(grid_file, stop_file = NULL) {
  g <- as.data.table(readRDS(grid_file))
  stopifnot(g[practice != "rainfed", uniqueN(max_irr_mm)] == 1) # strategies are identified without the daily limit
  g[, sid :=fifelse(practice == "rainfed", "rainfed", paste(smt1, smt2, smt3, smt4, refill_pct, sep = "/"))]
  s <- g[, .(e_ir = mean(ir_acin), e_y = mean(yield_bu), max_ir = max(ir_acin)), by = sid]
  setorder(s, e_ir, -e_y)
  s <- s[e_y > shift(cummax(e_y), fill = -Inf) + 1e-9]
  s[, bin := floor(e_ir / 0.05)]
  s <- s[, .SD[which.max(e_y)], by = bin][, bin := NULL]
  ch <- g[s, on = "sid"][, .(sid, stop = NA_real_, year, yield = yield_bu, ir = ir_acin)]
  if (!is.null(stop_file)) {
    st <- as.data.table(readRDS(stop_file))
    st[, sid := paste(smt1, smt2, smt3, smt4, refill_pct, sep = "/")]
    stopifnot(all(s[sid != "rainfed", sid] %in% st$sid))
    ch <- rbind(ch, st[s[, .(sid, max_ir)], on = "sid", nomatch = NULL][
      stop_in < max_ir, .(sid, stop = as.numeric(stop_in), year, yield = yield_bu, ir = ir_acin)])
  }
  ch[, `:=`(year = as.integer(year - min(year) + 1L), profit = corn_P * yield - ir_P * ir)]
  s2 <- ch[, .(e_ir = mean(ir), e_y = mean(yield)), by = .(sid, stop)]
  setorder(s2, e_ir, -e_y)[, smt := seq_len(.N)]
  b <- ch[s2, on = .(sid, stop)][, .(smt, year, yield, ir, profit)]
  setorder(b, smt, year)
  stopifnot(nrow(b) == nrow(s2) * uniqueN(b$year), b[smt == 1, all(ir == 0)])
  list(base_data = b, strategies = s2[, .(smt, sid, stop, e_ir, e_y)])
}

# ---- solver ------------------------------------------------------------------------------
#' @return list with the policy of the first `alloc_year` steps (pol[[y]]: choice by grid point,
#'   value[[y]]: expected discounted profit), the policy of the second allocation period (pol2[[y]]),
#'   and the grid. `horizon` (years) and `delta` (discount factor) default to the paper's 50 and 1/1.05;
#'   04-penalty-mechanism.R changes them.
solve_design <- function(b, annual_quota, alloc_year, pen_ratio, max_co_ratio, co_ratio = 1, dW = 0.25,
                         horizon = 50, delta = sigma) {
  prod_T <- ((horizon %/% alloc_year) + ceiling(horizon %% alloc_year)) * alloc_year
  W_total <- alloc_year * annual_quota
  max_co <- W_total * max_co_ratio
  max_ir <- ceiling(max(b$ir))
  W_min <- floor(min(-max_ir, -max_ir * pen_ratio + W_total))
  W_max <- W_total + max_co
  W_ls <- W_min + dW * (0:ceiling((W_max - W_min) / dW - 1e-9))
  n_W <- length(W_ls)
  # nearest grid point; exactly halfway goes to the lower one (as data.table roll = "nearest")
  snap <- function(x) pmin(pmax(ceiling((x - W_min) / dW - 0.5 - 1e-9) + 1, 1), n_W)

  smt_ls <- sort(unique(b$smt)); n_s <- length(smt_ls); ny <- uniqueN(b$year)
  sh <- floor(b$ir / dW + 0.5) # irrigation in whole grid steps
  n_sh <- max(sh) + 1
  C <- matrix(0, n_s, n_sh) # share of weather years with each step count, by choice
  cnt <- b[, .N, by = .(smt, sh = sh)]
  C[cbind(match(cnt$smt, smt_ls), cnt$sh + 1)] <- cnt$N / ny
  e_profit <- b[, mean(profit), by = smt][match(smt_ls, smt), V1]

  rem <- outer(W_ls, (0:(n_sh - 1)) * dW, "-") # balance minus rounded irrigation
  G_regular <- snap(pmax(pmin(rem, W_max), W_min))
  G_boundary <- snap(pmax(pmin(W_total + ifelse(rem >= 0, pmax(0, pmin(max_co, rem * co_ratio)), rem * pen_ratio), W_max), W_min))

  ET <- matrix(e_profit, n_W, n_s, byrow = TRUE) + 100 * (pmin(rem, 0) %*% t(C))
  ET[W_ls < 0, smt_ls != 1] <- -Inf
  V <- apply(ET, 1, max)

  neg <- which(W_ls < 0)
  pol <- pol2 <- value <- vector("list", alloc_year)
  for (t in (prod_T - 1):1) {
    G <- if ((t %% alloc_year) == 0) G_boundary else G_regular
    E <- sweep(delta * (matrix(V[G], n_W) %*% t(C)), 2, e_profit, "+")
    E[neg, smt_ls != 1] <- -Inf
    best <- apply(E, 1, which.max)
    V <- E[cbind(seq_len(n_W), best)]
    if (t <= alloc_year) { pol[[t]] <- smt_ls[best]; value[[t]] <- V }
    else if (t <= 2 * alloc_year) pol2[[t - alloc_year]] <- smt_ls[best] # for the convergence check
  }
  list(W_ls = W_ls, W_min = W_min, dW = dW, n_W = n_W, pol = pol, pol2 = pol2, value = value, prod_T = prod_T,
       annual_quota = annual_quota, W_total = W_total, max_co = max_co, alloc_year = alloc_year,
       pen_ratio = pen_ratio, max_co_ratio = max_co_ratio, co_ratio = co_ratio)
}

# ---- simulation --------------------------------------------------------------------------
#' Simulate `num_sim` farmers as sim_path() does: weather years drawn with set.seed(784343) and
#' sample(), the balance snapped to the grid to pick the choice, then updated with the exact
#' irrigation. summarize = TRUE returns sim_path's per-period summary (plus `over`, the share
#' of farmers whose pumping exceeded a nonnegative starting balance, and `over_in`, the mean
#' inches by which it did); FALSE returns one row per farmer and period.
simulate_design <- function(sol, b, endowment = 0, num_sim = 500000, summarize = TRUE) {
  years <- sort(unique(b$year)); ny <- length(years)
  ir_m <- matrix(b$ir, ny); y_m <- matrix(b$yield, ny); smt_ls <- sort(unique(b$smt))
  set.seed(784343)
  yr <- matrix(sample(years, sol$prod_T * num_sim, replace = TRUE), num_sim) # column = period
  W_start <- rep(sol$W_total + endowment, num_sim)
  out <- vector("list", sol$prod_T)
  for (k in 1:sol$prod_T) {
    yia <- if (k %% sol$alloc_year == 0) sol$alloc_year else k %% sol$alloc_year
    i <- pmin(pmax(ceiling((W_start - sol$W_min) / sol$dW - 0.5 - 1e-9) + 1, 1), sol$n_W)
    W <- sol$W_ls[i]
    s <- match(sol$pol[[yia]][i], smt_ls)
    ir <- ir_m[cbind(yr[, k], s)]; yield <- y_m[cbind(yr[, k], s)]
    profit <- corn_P * yield - ir_P * ir - fixed_cost
    W_next <- if (yia == sol$alloc_year) {
      rem <- W - ir
      sol$W_total + ifelse(rem >= 0, pmax(0, pmin(sol$max_co, rem * sol$co_ratio)), rem * sol$pen_ratio)
    } else W - ir
    ap <- (k - 1) %/% sol$alloc_year + 1
    out[[k]] <- if (summarize) {
      qp <- quantile(profit, c(.25, .5, .75), names = FALSE); qi <- quantile(ir, c(.25, .5, .75), names = FALSE)
      data.table(period = k, year_in_alloc = yia, yield = mean(yield), profit = mean(profit),
                 profit_q_0 = min(profit), profit_q_25 = qp[1], profit_q_50 = qp[2], profit_q_75 = qp[3], profit_q_100 = max(profit),
                 yield_sd = sd(yield), ir_q_0 = min(ir), ir_q_25 = qi[1], ir_q_50 = qi[2], ir_q_75 = qi[3], ir_q_100 = max(ir),
                 ir = mean(ir), W_start = mean(W_start), W_broke = mean(W_start < 0), alloc_period = ap,
                 over = mean(W >= 0 & ir > W), over_in = mean(pmax(ir - pmax(W, 0), 0)))
    } else {
      data.table(sim_id = seq_len(num_sim), period = k, year = yr[, k], W_start = W_start, W = W, smt = smt_ls[s],
                 yield = yield, ir = ir, profit = profit, W_next = W_next, alloc_period = ap, year_in_alloc = yia,
                 w_broke = as.numeric(W_start < 0))
    }
    W_start <- W_next
  }
  rbindlist(out)[, `:=`(annual_quota = sol$annual_quota, alloc_year = sol$alloc_year, max_co_ratio = sol$max_co_ratio,
                        co_ratio = sol$co_ratio, pen_ratio = sol$pen_ratio, endowment = endowment)][]
}
