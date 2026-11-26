# Groundwater quota design: code and data

Code and data for the paper "Groundwater Management through Quotas: Economic and Water-Use Implications of Design Choices" by Taro Mieno, Timothy Foster, Nicholas Brozovic, and Renata Rimsaite.

The paper models a farmer who chooses an irrigation strategy each year under a groundwater quota and uncertain weather. It solves the farmer's dynamic optimization problem for 2,088 quota designs, which differ in the annual quota, the allocation period length, the maximum carry-over ratio, and the penalty multiplier, and then simulates farmers who follow the optimal decision rule.

This version matches the current preprint. Crop yield and irrigation come from AquaCrop-OS runs for corn at Champion, Chase County, Nebraska, with weather for 1980 to 2025. Prices and costs: corn \$6/bu, irrigation \$6.25 per acre-inch, fixed (non-water) cost \$910/acre. The code and data of the earlier version of the paper (crop data from 2017, 35 weather years) are in commit `da8b57e` of this repository.

## Contents

| Path | What it is |
|------|------------|
| `code/champion/01-data-prep.qmd` | Step 1. Reads the crop tables and builds the farmer's list of choices: the irrigation strategies on the frontier of mean yield against mean irrigation, the highest-yielding one in each 0.05-inch bin of mean irrigation, each without and with a stopping level (a seasonal total at which irrigation stops). Makes Supplementary Fig. S1. Under a minute. |
| `code/champion/02-solve-simulate.R` | Step 2. Solves the farmer's problem by backward induction for each quota design and simulates 500,000 farmers per design over 50 years (54 for three-year allocation periods); then an endowment run and a 10,000-farmer run for Fig. 5. About 2 hours on 10 cores. |
| `code/champion/04-penalty-mechanism.R` | Step 4. The checks behind Supplementary sections 4 and 5 (why long-run water use is not monotone in the penalty multiplier, and why use rises above the quota after the first year under a multiplier of 1), including Table S4. Needs the decision rules from step 2. About 7 minutes on 8 cores. |
| `code/05-make-figures-tables.qmd` | Step 5. Makes the other figures and Tables 1 and 2. About a minute. |
| `code/champion/R/model.R` | Prices, costs and the discount rate, and the functions used by steps 1, 2 and 4: building the list of choices, solving, simulating. |
| `code/aquacrop/` | The AquaCrop-OS code that produced the crop tables, with its own README. Not run by `run_all.R`; it needs Python and takes about 10 hours. |
| `data/raw/champion_qd/` | The crop tables: yield and irrigation of every strategy in each of the 46 weather years without a stopping level (`grid_1980_2025.rds`), the selected strategies (`strategies.csv`), and the selected strategies at each stopping level (`grid_stop_1980_2025.rds`). |
| `results/qd_parameter_case_1.rds` | The 2,088 quota designs, read by step 2. |
| `results/simulation/sim_results_all.rds`, `results/sim_results_with_end.rds`, `results/sim_dist.rds` | Outputs of step 2, included so that step 5 can be run without step 2. |
| `results/policy_agreement.rds` | Output of step 2: for each design, the share of quota levels at which the decision rules for the first and second allocation periods agree (the convergence check in the Methods). |
| `results/penalty_mechanism.rds` | Output of step 4. |
| `results/old_prices_design_summary.rds` | Each design's average water use and profit over years 1 to 30 under the earlier prices (corn \$4/bu, irrigation \$6 per acre-inch, fixed cost \$600/acre), for the statement in the Methods that the results are not sensitive to prices. It comes from `sim_results_all.rds` of steps 1 and 2 run with those values in `code/champion/R/model.R`. |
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

Steps 2 and 4 run designs in parallel with `parallel::mclapply`, which uses multiple cores on macOS and Linux only.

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

Step 2 saves each design's decision rule in `results/optimal_choice/` and its simulation in `results/simulation/parts/` as soon as they are done, and skips any design whose file already exists, so it resumes after a stop. Before rerunning with changed prices or data, delete `results/optimal_choice/`, `results/simulation/parts/` and `results/simulation/parts_end/`.

Figures are written to `writing/figures/` and Tables 1 and 2 to `results/qd_table_NE.rds` and `results/qd_table_KS.rds`.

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
| Supplementary Tables S3 and S4 | `results/simulation/sim_results_all.rds` (Table S3) and `results/penalty_mechanism.rds` | 2 and 4 |

Files ending in `_presentation.png` are larger-font versions for slides.

## Notes

- Random draws use fixed seeds, so rerunning steps 2 and 4 reproduces the included outputs.
- Weather each year is drawn independently, with equal probability, from the 46 historical weather years.
- Dollar totals over a horizon are undiscounted sums of mean annual profit.
- Prices, costs and the discount rate are set at the top of `code/champion/R/model.R`. The fixed cost is subtracted from the reported profit only; it does not affect any of the farmer's choices.

## License

- Code (the scripts in `code/`, and `run_all.R`): MIT License; see `LICENSE`.
- Data and outputs (`data/`, `results/`, and the data files in `code/aquacrop/data/`): Creative Commons Attribution 4.0 International (CC BY 4.0), <https://creativecommons.org/licenses/by/4.0/>. Please cite the paper when you use them.
