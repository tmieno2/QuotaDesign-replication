# AquaCrop code that produced the Champion crop tables

The crop tables in `data/raw/champion_qd/` were produced by the code in this folder: a copy, taken
on 2026-11-24, of the files used from the project YieldDataGeneration-AquaCrop (region `champion_qd`).
The tables and the files below have the same MD5 sums as the originals.

| Table in `data/raw/champion_qd/` | Rows | MD5 |
|---|---|---|
| `grid_1980_2025.rds`: every strategy, no stopping level | 565,294 | a785b03c57303d19f007ded58fa46496 |
| `strategies.csv`: the 114 selected strategies | 114 | 50a38d322185ab6c1e6a0b1bcb2e1cfd |
| `grid_stop_1980_2025.rds`: selected strategies at each stopping level | 697,452 | 96604c508ea6765443df9902fd677a14 |

## What the tables contain

- Corn at Champion, Chase County, Nebraska (lon -101.73, lat 40.47), gridMET weather for 1980 to 2025 (46 seasons).
- A strategy irrigates when soil moisture falls below a trigger level, set separately for four growth stages
  (0, 10, 20, 40, 55, 70, 85 or 100 percent of available water), and refills to 80, 90 or 100 percent:
  8^4 x 3 = 12,288 strategies, plus no irrigation.
- Daily irrigation is limited to 25 mm, the AquaCrop default; there is no well-capacity limit beyond it.
  The engine takes a well capacity, so `code/regions/champion_qd.R` states the capacity that gives exactly
  25 mm per day on 130 acres (about 2,413 gpm).
- Selected strategies (`code/run/04-select-strategies.R`): the frontier of mean yield against mean
  irrigation, then the highest mean yield in each 0.05-inch bin of mean irrigation.
- Stopping level (`code/run/04-generate-stop-levels.R`): the strategy irrigates until the season's total
  reaches the level, then stops; levels every 0.25 inch from 0.25 to 33.25 inches.

## How to rerun

Work in a copy of this folder (it is laid out as the original project's root; the empty `.here` file
lets `here::here()` find it).

1. Python 3.9 with the packages in `requirements.txt` (AquaCrop-OSPy 3.0.12) in a virtual environment
   named `.venv` in this folder; R 4.5.0 with the packages in `renv.lock` (`renv::restore()`).
2. Optional, to remake the two inputs in `data/derived/champion_qd/` (`weather.rds`, `calibration.rds`):
   `Rscript code/run/01-weather.R champion` (pulls gridMET over the internet) and
   `Rscript code/run/02-calibrate.R champion` (calibrates to the Chase County yields in `data/raw/nass/`),
   then copy `weather.rds` and `calibration.rds` from `data/derived/champion/` to `data/derived/champion_qd/`.
   These two scripts are the versions in the original project on 2026-11-24; the two input files were made
   with them earlier (May and June 2026) and were not regenerated for this copy.
3. The tables, each step called with the region name:
   ```
   Rscript code/run/03-generate-sheridan-expanded.R champion_qd   # 116 minutes on 18 workers
   Rscript code/run/03-combine-sheridan-expanded.R  champion_qd   # -> data/derived/champion_qd/grid_1980_2025.rds
   Rscript code/run/04-select-strategies.R          champion_qd   # -> data/derived/champion_qd_stop/strategies.csv
   Rscript code/run/04-generate-stop-levels.R       champion_qd   # 503 minutes; -> data/derived/champion_qd_stop/grid_stop_1980_2025.rds
   ```
4. Copy the three outputs to `data/raw/champion_qd/` of this project.
