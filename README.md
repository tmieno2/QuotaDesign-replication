# Groundwater quota design: code and data

Code and data for the paper "Groundwater Management through Quotas: Economic and Water-Use Implications of Design Choices" by Taro Mieno, Timothy Foster, Nicholas Brozovic, and Renata Rimsaite.

The paper models a farmer who chooses an irrigation strategy each year under a groundwater quota and uncertain weather. It solves the farmer's dynamic optimization problem for 2,088 quota designs, which differ in the annual quota, the allocation period length, the maximum carry-over ratio, and the penalty multiplier, and then simulates farmers who follow the optimal decision rule.

This version matches the current preprint. Crop yield and irrigation come from AquaCrop-OS runs for corn at Champion, Chase County, Nebraska, with weather for 1980 to 2025. Prices and costs: corn \$6/bu, irrigation \$6.25 per acre-inch, fixed (non-water) cost \$910/acre. The code and data of the earlier version of the paper (crop data from 2017, 35 weather years) are in commit `da8b57e` of this repository.

## Contents

| Path | What it is |
|------|------------|
| `code/champion/01-data-prep.qmd` | Step 1. Reads the crop tables and builds the farmer's list of choices: the irrigation strategies on the frontier of mean yield against mean irrigation, the highest-yielding one in each 0.05-inch bin of mean irrigation, each without and with a stopping level (a seasonal total at which irrigation stops). Makes Supplementary Fig. S1. Under a minute. |
| `code/champion/02-solve-simulate.R` | Step 2. Solves the farmer's problem by backward induction for each quota design and simulates 500,000 farmers per design over 50 years (54 for three-year allocation periods); then an endowment run and a 10,000-farmer run for Fig. 5. About 2 hours on 10 cores. |
| `code/champion/04-penalty-mechanism.R` | Step 4. The checks behind Supplementary sections 4 and 5 (why long-run water use is not monotone in the penalty multiplier, and why use rises above the quota after the first year under a multiplier of 1), including Table S4. Needs the decision rules of nine designs from step 2, which are included. About 7 minutes on 8 cores. |
| `code/05-make-figures-tables.qmd` | Step 5. Makes the other figures and Tables 1 and 2. About a minute. |
| `code/champion/old-prices-summary.R` | Makes `results/old_prices_design_summary.rds` and `results/price_comparison.rds` from the output folder of a run of step 2 with a corn price of \$4/bu, an irrigation cost of \$6 per acre-inch and a fixed cost of \$600/acre; its first lines list the steps. Not run by `run_all.R`. |
| `code/champion/grid-step-test.R` | Solves and simulates again, with a balance grid step of 0.05 inch instead of 0.25, the nine designs of Supplementary Table S3, for the check in the Supplementary section *Numerical solution: state grid*. Writes `results/grid_step_test.rds`. Needs step 1. About 20 minutes on 9 cores. Not run by `run_all.R`. |
| `code/champion/R/model.R` | Prices, costs and the discount rate, and the functions used by steps 1, 2 and 4: building the list of choices, solving, simulating. |
| `code/aquacrop/` | The AquaCrop-OS code that produced the crop tables, with its own README. Not run by `run_all.R`; it needs Python and takes about 10 hours on 18 parallel workers. |
| `data/raw/champion_qd/` | The crop tables: yield and irrigation of every strategy in each of the 46 weather years without a stopping level (`grid_1980_2025.rds`), the selected strategies (`strategies.csv`), and the selected strategies at each stopping level (`grid_stop_1980_2025.rds`). |
| `manuscript/preprint_main.qmd`, `manuscript/preprint_si.qmd` | The text of the paper and of the Supplementary Information, with the R code that computes the numbers in the text and Supplementary Tables S3, S4, S6 and S7. The bibliography and citation style files are not included, so these files do not render to PDF here; see "Numbers in the text" below. |
| `results/qd_parameter_case_1.rds` | The 2,088 quota designs, read by step 2. |
| `results/simulation/sim_results_all.rds`, `results/sim_results_with_end.rds`, `results/sim_dist.rds` | Outputs of step 2, included so that step 5 can be run without step 2. |
| `results/optimal_choice/aq_10_ay_*_max_co_ratio_3_co_1_pen_*.rds` | Output of step 2: the decision rules of the nine designs that step 4 uses (annual quota 10 inches, full carry-over, each allocation period length and penalty multiplier), included so that step 4 can be run without step 2. |
| `results/price_comparison.rds` | The main text's key results at corn prices of \$6/bu and \$4/bu (Supplementary Table S7). Made by `code/champion/old-prices-summary.R`. |
| `results/policy_agreement.rds` | Output of step 2: for each design, the share of quota levels at which the decision rules for the first and second allocation periods agree (the convergence check in the Methods). |
| `results/penalty_mechanism.rds` | Output of step 4. |
| `results/old_prices_design_summary.rds` | Each design's average water use and profit over years 1 to 30 with a corn price of \$4/bu, an irrigation cost of \$6 per acre-inch and a fixed cost of \$600/acre, for the statement in the Methods that the results are not sensitive to prices, Supplementary Table S6 and Fig. S6. Made by `code/champion/old-prices-summary.R`. |
| `results/grid_step_test.rds` | Yearly averages of the nine designs of Supplementary Table S3 with grid steps of 0.25 inch (from the main run) and 0.05 inch. Made by `code/champion/grid-step-test.R`. |
| `run_all.R` | Runs the steps in order. |

There is no step 3.

## Requirements

R (tested with R 4.5.0) and these packages:

```r
install.packages(c(
  "data.table", "dplyr", "flextable", "ggplot2", "ggridges", "ggthemes",
  "here", "knitr", "officer", "rmarkdown", "scales", "viridis", "viridisLite"
))
```

Steps 2 and 4 run designs in parallel with `parallel::mclapply`, which uses multiple cores on macOS and Linux only. On Windows, run steps 2 and 4 directly with 1 as the number of cores (see below); `run_all.R` asks for 10 and 8 cores, and on Windows those steps then stop with an error. With 1 core, step 2 takes about 15 hours.

## How to run

Run from the repository root (for example, open `QuotaDesign.Rproj` in RStudio, or `cd` into the folder before calling `Rscript`).

```sh
Rscript run_all.R 05     # figures and tables from the included outputs
Rscript run_all.R        # everything: steps 1, 2, 4 and 5
```

Steps 2 and 4 can also be run directly, with the number of cores as the last argument:

```sh
Rscript code/champion/02-solve-simulate.R champion results 10
Rscript code/champion/04-penalty-mechanism.R 8
```

Step 2 saves each design's decision rule in `results/optimal_choice/` and its simulation in `results/simulation/parts/` as soon as they are done, and skips any design whose file already exists, so it resumes after a stop. Before rerunning with changed prices or data, delete `results/optimal_choice/` (including the nine included decision rules), `results/simulation/parts/` and `results/simulation/parts_end/`. After changing the corn price or the irrigation cost, also run step 1 again before step 2: step 1 stores the profit of each choice in each weather year (corn price times yield, minus irrigation cost times irrigation) in `data/processed/champion/smt-yield.rds`, and step 2 reads it from there. `Rscript run_all.R` runs both.

Figures are written to `writing/figures/` and Tables 1 and 2 to `results/qd_table_NE.rds` and `results/qd_table_KS.rds`.

### Numbers in the text

The numbers in the text and Supplementary Tables S3, S4, S6 and S7 are computed by the R code in `manuscript/preprint_main.qmd` and `manuscript/preprint_si.qmd`. The code reads the outputs of steps 1 and 5, so run `Rscript run_all.R 01 05` first. Then, in R, from the repository root:

```r
knitr::purl("manuscript/preprint_main.qmd", output = "main.R"); source("main.R")
knitr::purl("manuscript/preprint_si.qmd", output = "si.R"); source("si.R")
```

In the `.qmd` files each number is an inline expression such as `` `r max_ir_change_old_prices` ``; after `source()`, the objects it uses hold the values.

## Where each paper item comes from

| Paper item | Source | Step |
|------------|--------|------|
| Figure 1 | `writing/figures/path_AQ_10_pen_2_co_varied.png` | 5 |
| Figure 2 | `writing/figures/path_AQ_10_co_1_pen_varied.png` | 5 |
| Figure 3 | `writing/figures/g_value_endowment.png` | 5 |
| Figure 4 | `writing/figures/g_ef_frontier_co.png` | 5 |
| Figure 5 | `writing/figures/g_variability.png` | 5 |
| Tables 1 and 2 | `writing/figures/qd_table_NE.png`, `writing/figures/qd_table_KS.png` | 5 |
| Supplementary Fig. S1 | `writing/figures/g_ef_frontier.png` | 1 |
| Supplementary Fig. S2 | `writing/figures/g_ex_end.png` | 5 |
| Supplementary Figs. S3 and S4 | `writing/figures/path_AQ_8_pen_2_co_varied.png`, `writing/figures/path_AQ_12_pen_2_co_varied.png` | 5 |
| Supplementary Fig. S5 | `writing/figures/g_cumulative_paths.png` | 5 |
| Supplementary Fig. S6 | `writing/figures/g_ef_frontier_co_prices.png`, from `results/old_prices_design_summary.rds` | 5 |
| Supplementary Tables S3 and S4 | `manuscript/preprint_si.qmd`, from `results/simulation/sim_results_all.rds` (Table S3) and `results/penalty_mechanism.rds` (Table S4) | 2 and 4 |
| Supplementary Tables S6 and S7 | `manuscript/preprint_si.qmd`, from `results/old_prices_design_summary.rds` (Table S6) and `results/price_comparison.rds` (Table S7) | `code/champion/old-prices-summary.R` |
| Supplementary section *Numerical solution: state grid*, check with a 0.05-inch step | `manuscript/preprint_si.qmd`, from `results/grid_step_test.rds` | `code/champion/grid-step-test.R` |
| Numbers in the text | `manuscript/preprint_main.qmd`, `manuscript/preprint_si.qmd` | 1, 2, 4 and 5 |

Files ending in `_presentation.png` are larger-font versions for slides.

## Notes

- Random draws use fixed seeds, so rerunning steps 2 and 4 reproduces the included outputs, up to rounding error in the last digits (differences below 1e-11).
- Weather each year is drawn independently, with equal probability, from the 46 historical weather years.
- Dollar totals over a horizon are undiscounted sums of mean annual profit.
- Prices, costs and the discount rate are set at the top of `code/champion/R/model.R`. The fixed cost is subtracted from the reported profit only; it does not affect any of the farmer's choices.

## License

- Code (the scripts in `code/`, `run_all.R`, and the R code in `manuscript/`): MIT License; see `LICENSE`.
- Data and outputs (`data/`, `results/`, and `code/aquacrop/data/derived/champion_qd/calibration.rds`): Creative Commons Attribution 4.0 International (CC BY 4.0), <https://creativecommons.org/licenses/by/4.0/>. Please cite the paper when you use them.
- The text in `manuscript/`: CC BY 4.0, the license of the posted preprint.
- Files from other sources keep their providers' terms: the Chase County corn yields in `code/aquacrop/data/raw/nass/` are from the USDA National Agricultural Statistics Service, and the daily weather in `code/aquacrop/data/derived/champion_qd/weather.rds` is from gridMET (Abatzoglou, 2013, *International Journal of Climatology* 33, 121-131).
