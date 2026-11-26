# Action 01 (weather): pull a region's gridMET daily weather record and cache it.
#
# Generic and config-driven: all region specifics come from code/regions/<region>.R. Adding a
# region needs no edit here. Usage:
#   Rscript code/run/01-weather.R <region>        # e.g. champion, stafford
#
# Output: <region>/weather.rds (the AquaCrop weather_df: Date, MinTemp, MaxTemp, Precipitation,
# ReferenceET). Re-pulls from gridMET OPeNDAP; the cache is gitignored (regenerable).

suppressMessages(library(data.table))
source("code/engine/gridmet.R")

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1L) stop("usage: Rscript code/run/01-weather.R <region>")
region_name <- args[1]
source(sprintf("code/regions/%s.R", region_name))   # defines `region`

w <- region$weather; dd <- region$derived_dir
dir.create(dd, recursive = TRUE, showWarnings = FALSE)
W <- as.data.table(load_gridmet_weather(w$lon, w$lat, w$pull_years))
saveRDS(W, file.path(dd, "weather.rds"))
cat(sprintf("%s weather: %s..%s, %d rows -> %s/weather.rds\n", region_name,
            format(min(W$Date)), format(max(W$Date)), nrow(W), dd))
