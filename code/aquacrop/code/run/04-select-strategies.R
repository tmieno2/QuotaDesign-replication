# Action 04a: select the strategies that get a seasonal stopping level, for a region generated
# with the expanded grid. The rule is the consumer's (load_primitives() in the MYFA project's
# code/R/function.R, also used by QuotaDesign): over all irrigated strategies plus no irrigation,
# mean irrigation and mean yield by strategy; sort by mean irrigation (ties: higher yield first);
# keep the frontier (mean yield above the running maximum + 1e-9); then in each 0.05-inch bin of
# mean irrigation keep the strategy with the highest mean yield. The irrigated ones are written to
# data/derived/<region>_stop/strategies.csv (smt1..smt4, refill_pct).
# Usage: Rscript code/run/04-select-strategies.R <region>

suppressMessages(library(data.table))
args <- commandArgs(trailingOnly = TRUE); stopifnot(length(args) == 1L)
source(sprintf("code/regions/%s.R", args[1]))   # defines `region`
g  <- region$generation
dd <- paste0(region$derived_dir, "_stop")
grid <- as.data.table(readRDS(file.path(region$derived_dir, sprintf("grid_%d_%d.rds", min(g$gen_years), max(g$gen_years)))))
grid[, sid := fifelse(practice == "rainfed", "rainfed", paste(smt1, smt2, smt3, smt4, refill_pct, sep = "/"))]
s <- grid[, .(e_ir = mean(ir_acin), e_y = mean(yield_bu), max_ir = max(ir_acin)), by = sid]
n_sim <- nrow(s)
setorder(s, e_ir, -e_y)
s <- s[e_y > shift(cummax(e_y), fill = -Inf) + 1e-9]
s[, bin := floor(e_ir / 0.05)]
s <- s[, .SD[which.max(e_y)], by = bin][, bin := NULL]
sel <- unique(grid[practice == "irrigated", .(sid, smt1, smt2, smt3, smt4, refill_pct)])[s[sid != "rainfed"], on = "sid"]
stopifnot(nrow(sel) == s[sid != "rainfed", .N], !anyNA(sel), "rainfed" %in% s$sid)
dir.create(dd, recursive = TRUE, showWarnings = FALSE)
fwrite(sel[order(e_ir), .(smt1, smt2, smt3, smt4, refill_pct)], file.path(dd, "strategies.csv"))
cat(sprintf("%s: %d strategies simulated, %d selected (%d irrigated + no irrigation); mean irrigation %.2f to %.2f in; largest season %.2f in\n",
            args[1], n_sim, nrow(s), nrow(sel), min(sel$e_ir), max(sel$e_ir), max(sel$max_ir)))
