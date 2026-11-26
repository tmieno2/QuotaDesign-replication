# Region config: Champion (Chase County, Nebraska), low-water strategy grid for the QuotaDesign
# consumer project (QuotaDesign, this repository).
# Requested by the project owner 2026-11-24 (register Q15, provisional).
#
# Same location, weather and calibrated settings as code/regions/champion.R: calibration.rds and
# weather.rds are byte copies of data/derived/champion/. Only the generation block differs:
#   * smt_levels and refill_levels are those of region sheridan_myfa (register Q12, Q13): trigger
#     levels 0 and 10 below the six existing ones, and refill targets 80, 90 and 100.
#   * No well-capacity dimension. The daily irrigation limit is 25 mm, the default of AquaCrop
#     (IrrigationManagement.MaxIrr) that applies when no well limit is given; the owner chose it
#     on 2026-11-24 ("unlimited" well capacity). The engine takes a well capacity in gpm, so the
#     config states the capacity that gives exactly 25 mm per day on 130 acres (about 2,413 gpm);
#     gpm_to_mm_day() of it is identical to 25.
# Writes to its own folder so the existing Champion table is untouched. Run with
#   Rscript code/run/03-generate-sheridan-expanded.R champion_qd
#   Rscript code/run/03-combine-sheridan-expanded.R  champion_qd

region <- list(
  name  = "champion_qd",
  label = "Champion (Chase County, NE), low-water strategy grid (QuotaDesign consumer)",

  weather = list(lon = -101.73, lat = 40.47, pull_years = 1979:2025),

  generation = list(
    gen_years     = 1980:2025,
    smt_levels    = c(0, 10, 20, 40, 55, 70, 85, 100),
    refill_levels = c(80, 90, 100),
    wells_gpm     = 25 * (130 * 4046.8564224) / (5.450992 * 1000),   # 25 mm per day on 130 acres
    field_acres   = 130),

  derived_dir = "data/derived/champion_qd")
