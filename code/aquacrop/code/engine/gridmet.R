# Shared helper: configurable gridMET daily weather loader.
#
# Pulls a single gridMET (~4km) grid cell for an arbitrary point and year range and
# returns a daily weather table in the format AquaCrop-OSPy expects. Region, point,
# years, and variables are ARGUMENTS, not literals (configurability rule in CLAUDE.md):
# the Champion / Chase County, NE run is just one set of arguments.
#
# Data source: gridMET (Abatzoglou 2013), served by the Northwest Knowledge Network
# THREDDS as aggregated OPeNDAP datasets `agg_met_<var>_1979_CurrentYear_CONUS.nc`.
# Access is server-side subsetting (read one cell's time slice), so we download only the
# point series, not the CONUS grid.
#
# Depends: ncdf4, data.table.

suppressMessages({
  library(ncdf4)
  library(data.table)
})

# gridMET variables we use. AquaCrop needs Tmin/Tmax (degC), precip (mm), ETo (mm);
# the rest support an optional FAO-56 ETo recomputation as a verification cross-check.
GRIDMET_BASE <- "https://thredds.northwestknowledge.net/thredds/dodsC"

gridmet_url <- function(var) {
  sprintf("%s/agg_met_%s_1979_CurrentYear_CONUS.nc", GRIDMET_BASE, var)
}

# Extract one gridMET variable as a daily series (date, value) for the cell nearest
# (lon, lat), restricted to [date_start, date_end]. Returns a data.table.
# `value` is in the variable's native gridMET units (K for temp, mm for pr/pet, etc.);
# ncvar_get applies the file's scale_factor/offset and maps _FillValue to NA.
gridmet_point <- function(var, lon, lat, date_start, date_end) {
  nc <- nc_open(gridmet_url(var))
  on.exit(nc_close(nc))

  lats <- ncvar_get(nc, "lat")
  lons <- ncvar_get(nc, "lon")
  ilat <- which.min(abs(lats - lat))
  ilon <- which.min(abs(lons - lon))

  tdim <- nc$dim[["day"]]
  origin <- as.Date(sub("days since ", "", tdim$units))
  dates <- origin + as.integer(tdim$vals)
  keep <- which(dates >= as.Date(date_start) & dates <= as.Date(date_end))
  if (!length(keep)) stop("gridmet_point: no dates in [", date_start, ", ", date_end, "]")
  i0 <- min(keep); n <- length(keep)

  # the single 3-D data variable in the file (name varies by var, e.g. air_temperature)
  vname <- names(nc$var)[vapply(nc$var, function(v) length(v$dim) >= 3L, logical(1))][1]
  # dim order is (lon, lat, time)
  vals <- ncvar_get(nc, vname, start = c(ilon, ilat, i0), count = c(1L, 1L, n))

  data.table(date = dates[keep], value = as.numeric(vals),
             cell_lon = lons[ilon], cell_lat = lats[ilat])
}

# Assemble an AquaCrop weather_df for a point and set of years.
# Returns a data.table with columns Date, MinTemp, MaxTemp, Precipitation, ReferenceET
# (degC, degC, mm, mm) plus the matched cell coordinates. If `with_components = TRUE`,
# also returns rhmin, rhmax, wind10, srad for the FAO-56 cross-check.
load_gridmet_weather <- function(lon, lat, years, with_components = FALSE) {
  ds <- sprintf("%d-01-01", min(years))
  de <- sprintf("%d-12-31", max(years))

  tmmn <- gridmet_point("tmmn", lon, lat, ds, de)   # K
  tmmx <- gridmet_point("tmmx", lon, lat, ds, de)   # K
  pr   <- gridmet_point("pr",   lon, lat, ds, de)   # mm
  pet  <- gridmet_point("pet",  lon, lat, ds, de)   # mm (grass reference ETo)

  w <- data.table(
    Date = tmmn$date,
    MinTemp = tmmn$value - 273.15,
    MaxTemp = tmmx$value - 273.15,
    Precipitation = pr$value,
    ReferenceET = pet$value,
    cell_lon = tmmn$cell_lon,
    cell_lat = tmmn$cell_lat
  )

  if (with_components) {
    w[, rhmin  := gridmet_point("rmin", lon, lat, ds, de)$value]  # %
    w[, rhmax  := gridmet_point("rmax", lon, lat, ds, de)$value]  # %
    w[, wind10 := gridmet_point("vs",   lon, lat, ds, de)$value]  # m/s at 10 m
    w[, srad   := gridmet_point("srad", lon, lat, ds, de)$value]  # W/m^2
  }
  setkey(w, Date)
  w[]
}

# ---- FAO-56 Penman-Monteith daily grass reference ETo (verification cross-check) ----
# Inputs are daily vectors; `elev` in m, `lat_deg` in degrees, `doy` day-of-year.
# Wind at 10 m is converted to 2 m. Returns ETo in mm/day. This is a check on gridMET's
# `pet`, not the production ETo (we use gridMET `pet` directly per register Q4).
fao56_eto <- function(tmin, tmax, rhmin, rhmax, wind10, srad_wm2, elev, lat_deg, doy) {
  esat <- function(t) 0.6108 * exp(17.27 * t / (t + 237.3))     # kPa
  tmean <- (tmax + tmin) / 2
  u2 <- wind10 * 4.87 / log(67.8 * 10 - 5.42)                   # 10 m -> 2 m
  delta <- 4098 * esat(tmean) / (tmean + 237.3)^2
  P <- 101.3 * ((293 - 0.0065 * elev) / 293)^5.26               # kPa
  gamma <- 0.000665 * P
  es <- (esat(tmax) + esat(tmin)) / 2
  ea <- (esat(tmin) * rhmax / 100 + esat(tmax) * rhmin / 100) / 2
  Rs <- srad_wm2 * 0.0864                                       # W/m^2 -> MJ/m^2/day

  phi <- lat_deg * pi / 180
  dr <- 1 + 0.033 * cos(2 * pi / 365 * doy)
  sdec <- 0.409 * sin(2 * pi / 365 * doy - 1.39)
  ws <- acos(pmax(-1, pmin(1, -tan(phi) * tan(sdec))))
  Ra <- 24 * 60 / pi * 0.0820 * dr *
    (ws * sin(phi) * sin(sdec) + cos(phi) * cos(sdec) * sin(ws)) # MJ/m^2/day
  Rso <- (0.75 + 2e-5 * elev) * Ra
  Rns <- (1 - 0.23) * Rs
  sb <- 4.903e-9
  Rnl <- sb * ((tmax + 273.16)^4 + (tmin + 273.16)^4) / 2 *
    (0.34 - 0.14 * sqrt(ea)) * (1.35 * pmin(Rs / Rso, 1) - 0.35)
  Rn <- Rns - Rnl

  (0.408 * delta * Rn + gamma * 900 / (tmean + 273) * u2 * (es - ea)) /
    (delta + gamma * (1 + 0.34 * u2))
}
