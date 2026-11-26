"""
AquaCrop-OSPy runner (Python side of the engine; called from R via reticulate).

Runs corn (maize) as a CONTINUOUS multi-year simulation over a daily weather record,
re-planting each year. Because the run is continuous, each season's planting-day soil
water is carried over from the prior off-season water balance (the "antecedent" initial
condition the project specified) rather than reset to a fixed value each year. Only the
very first day uses `initial_water_content` (so the first season is a spin-up).

Configurable: weather arrays, planting date, soil type, and the irrigation management are
all arguments. Returns one row per harvested season.

Depends: aquacrop (>=3.0), pandas.
"""
import inspect
import pandas as pd
from aquacrop import (AquaCropModel, Soil, Crop, InitialWaterContent,
                      IrrigationManagement)


# ---------------------------------------------------------------------------
# Partial-refill patch for the SMT irrigation method (register: refill_pct).
#
# Stock AquaCrop (IrrMethod=1) refills the root zone to FIELD CAPACITY whenever an SMT
# threshold triggers: solution/irrigation.py computes `IrrReq = max(0, NewCond_Depletion)`,
# i.e. enough to drive depletion to 0 (capped by the daily MaxIrr well limit). There is no
# built-in knob to refill only PART way. We add one: when triggered, refill to `refill_pct`%
# of total available water (TAW), leaving (100 - refill_pct)% as headroom.
#
#   refill_pct = 100  -> IrrReq = max(0, Depletion - 0)            == stock behavior, bit-identical
#   refill_pct =  90  -> IrrReq = max(0, Depletion - 0.10*TAW)     leaves 10% TAW unfilled
#
# We do NOT edit the installed package (that would break the pinned-environment promise).
# Instead we monkeypatch at import: take `inspect.getsource` of the stock `irrigation()`,
# replace exactly the one IrrReq line, and exec the result so the patched function tracks the
# stock body byte-for-byte except that line. If the target line is ever absent or duplicated
# (a version bump changed the source), we RAISE rather than silently run the wrong model.
#
# The refill target is process-global state (`_REFILL_PCT`) read by the patched function at
# call time and set via `set_refill_pct()` before each `run_model()`. This is safe here
# because parallelism is at the R level (one process per worker, sequential runs within a
# process); a run sets its own refill target immediately before it runs.
# ---------------------------------------------------------------------------
import aquacrop.solution.irrigation as _irr_mod
import aquacrop.timestep.run_single_timestep as _ts_mod

_REFILL_LINE_OLD = "IrrReq = max(0, NewCond_Depletion)"
_REFILL_LINE_NEW = ("IrrReq = max(0, NewCond_Depletion "
                    "- (1.0 - _REFILL_PCT / 100.0) * NewCond_TAW)")


def _install_refill_patch():
    src = inspect.getsource(_irr_mod.irrigation)
    if src.count(_REFILL_LINE_OLD) != 1:
        raise RuntimeError(
            "aquacrop irrigation() source no longer contains exactly one "
            f"'{_REFILL_LINE_OLD}' line; the partial-refill patch in aquacrop_runner.py "
            "must be reviewed against this aquacrop version before generation can run.")
    patched_src = (src
                   .replace("def irrigation(", "def _patched_irrigation(", 1)
                   .replace(_REFILL_LINE_OLD, _REFILL_LINE_NEW, 1))
    # exec in a namespace seeded from the stock module (so root_zone_water etc. resolve),
    # carrying a mutable _REFILL_PCT global the patched function reads at call time.
    ns = dict(_irr_mod.__dict__)
    ns["_REFILL_PCT"] = 100.0
    exec(compile(patched_src, _irr_mod.__file__ + "#refill_patch", "exec"), ns)
    patched = ns["_patched_irrigation"]
    # rebind at every site that holds a reference: the source module AND run_single_timestep,
    # which did `from ..solution.irrigation import irrigation` and calls it by that local name.
    _irr_mod.irrigation = patched
    _ts_mod.irrigation = patched
    return ns


_PATCH_NS = _install_refill_patch()


def set_refill_pct(refill_pct):
    """Set the SMT-method refill target (% of TAW) for subsequent AquaCrop runs in THIS
    process. 100 == stock refill-to-field-capacity. Must be >= the active SMT trigger to be
    meaningful (refilling below the trigger applies nothing). Process-global; set it
    immediately before run_model()."""
    _PATCH_NS["_REFILL_PCT"] = float(refill_pct)


def _weather_df(dates, tmin, tmax, prcp, eto):
    """Build the AquaCrop weather DataFrame from daily arrays (already in degC, mm)."""
    df = pd.DataFrame({
        "MinTemp": list(map(float, tmin)),
        "MaxTemp": list(map(float, tmax)),
        "Precipitation": list(map(float, prcp)),
        "ReferenceET": list(map(float, eto)),
        "Date": pd.to_datetime(list(dates)),
    })
    return df


def _build_soil(soil_type="SandyLoam", thwp=None, thfc=None, ths=None,
                ksat=None, depth=None):
    """
    Predefined soil if thfc is None; otherwise a custom uniform profile whose
    plant-available water is (thfc - thwp) * depth. Tuning thfc (and depth) is the
    calibration knob for the rainfed yield level (register Q3).
    """
    if thfc is None:
        return Soil(soil_type=soil_type)
    depth = float(depth or 1.2)
    n = max(1, int(round(depth / 0.1)))
    soil = Soil(soil_type="custom", dz=[depth / n] * n)
    soil.add_layer(thickness=depth, thWP=float(thwp), thFC=float(thfc),
                   thS=float(ths), Ksat=float(ksat), penetrability=100.0)
    return soil


def _smt_list(smt):
    """Accept a scalar SMT (applied to all 4 growth stages) or a length-4 per-stage vector."""
    try:
        vals = [float(x) for x in smt]          # iterable (R vector -> list)
    except TypeError:
        vals = [float(smt)]                      # scalar
    if len(vals) == 1:
        vals = vals * 4
    if len(vals) != 4:
        raise ValueError(f"SMT must be scalar or length 4, got {len(vals)}")
    return vals


def _management(kind, smt=80.0, max_irr=None):
    """Irrigation management: 'rainfed' or 'irrigated' (per-stage soil-moisture targets)."""
    if kind == "rainfed":
        return IrrigationManagement(irrigation_method=0)
    if kind == "irrigated":
        kwargs = dict(irrigation_method=1, SMT=_smt_list(smt))
        if max_irr is not None:
            kwargs["MaxIrr"] = float(max_irr)   # mm/day well-capacity cap (register Q9)
        return IrrigationManagement(**kwargs)
    raise ValueError(f"unknown management kind: {kind}")


def _yield_col(cols):
    # prefer dry grain yield; fall back to a generic Yield column
    for c in cols:
        if c.lower().startswith("dry yield"):
            return c
    for c in cols:
        if "yield" in c.lower():
            return c
    raise KeyError(f"no yield column in {list(cols)}")


def run_corn_seasonal(dates, tmin, tmax, prcp, eto, years, init_pct,
                      planting_date="05/20", soil_type="SandyLoam",
                      management="rainfed", smt=80.0, max_irr=None,
                      soil_thwp=None, soil_thfc=None, soil_ths=None,
                      soil_ksat=None, soil_depth=None, crop_params=None,
                      season_end="11/30"):
    """
    Run each growing season INDEPENDENTLY, with planting-day soil water set explicitly by
    `init_pct[i]` (% of total available water) for years[i]. This decouples the initial
    condition from any multi-year profile memory: the antecedent moisture is supplied by the
    caller's off-season water-balance rule, so results are reproducible and not locked to a
    spin-up guess. Returns a DataFrame: year, yield_t_ha, irr_mm.
    """
    wdf = _weather_df(dates, tmin, tmax, prcp, eto)
    mm, dd = season_end.split("/")
    rows = []
    # tolerate scalar inputs (reticulate passes a length-1 R vector as a Python scalar)
    years = [int(y) for y in (years if hasattr(years, "__iter__") else [years])]
    init_pct = list(init_pct) if hasattr(init_pct, "__iter__") else [init_pct]
    for i, y in enumerate(years):
        # build fresh Soil/Crop/management per season: AquaCropModel mutates these in place,
        # so reusing them across years leaks state and corrupts results.
        model = AquaCropModel(
            sim_start_time=f"{y}/{planting_date}",
            sim_end_time=f"{y}/{mm}/{dd}",
            weather_df=wdf,
            soil=_build_soil(soil_type, soil_thwp, soil_thfc, soil_ths, soil_ksat, soil_depth),
            crop=Crop("Maize", planting_date=planting_date, **(crop_params or {})),
            initial_water_content=InitialWaterContent(wc_type="Pct",
                                                       value=[float(init_pct[i])]),
            irrigation_management=_management(management, smt=smt, max_irr=max_irr))
        model.run_model(till_termination=True)
        fs = model._outputs.final_stats
        ycol = _yield_col(fs.columns)
        icol = [c for c in fs.columns if "irrigation" in c.lower()][0]
        rows.append({"year": y,
                     "yield_t_ha": float(fs[ycol].iloc[0]) if len(fs) else 0.0,
                     "irr_mm": float(fs[icol].iloc[0]) if len(fs) else 0.0})
    return pd.DataFrame(rows)


def run_corn_one(dates, tmin, tmax, prcp, eto, year, init_pct, smt, max_irr, refill_pct=100.0,
                 planting_date="05/20", soil_thwp=None, soil_thfc=None, soil_ths=None,
                 soil_ksat=None, soil_depth=None, crop_params=None, season_end="11/30"):
    """Diagnostic: run a single (year, strategy, cap, refill) and return the daily water_flux
    and crop_growth frames plus final_stats, for investigating the response surface.
    `refill_pct` is the SMT-method refill target (% of TAW; 100 == stock)."""
    wdf = _weather_df(dates, tmin, tmax, prcp, eto)
    mm, dd = season_end.split("/")
    set_refill_pct(refill_pct)
    model = AquaCropModel(
        sim_start_time=f"{int(year)}/{planting_date}", sim_end_time=f"{int(year)}/{mm}/{dd}",
        weather_df=wdf,
        soil=_build_soil("SandyLoam", soil_thwp, soil_thfc, soil_ths, soil_ksat, soil_depth),
        crop=Crop("Maize", planting_date=planting_date, **(crop_params or {})),
        initial_water_content=InitialWaterContent(wc_type="Pct", value=[float(init_pct)]),
        irrigation_management=IrrigationManagement(
            irrigation_method=1, SMT=_smt_list(smt), MaxIrr=float(max_irr)))
    model.run_model(till_termination=True)
    return {"flux": model._outputs.water_flux, "growth": model._outputs.crop_growth,
            "final": model._outputs.final_stats}


def run_corn_grid(dates, tmin, tmax, prcp, eto, year, init_pct, smt_grid, caps,
                  refill_grid=(100.0,),
                  planting_date="05/20", soil_thwp=None, soil_thfc=None, soil_ths=None,
                  soil_ksat=None, soil_depth=None, crop_params=None, season_end="11/30",
                  season_caps=None):
    """
    For ONE year (with its antecedent init_pct), run every (strategy, refill, cap) combination.
    `smt_grid` is a list of length-4 per-stage SMT vectors, `refill_grid` a list of refill
    targets (% of TAW; 100 == stock refill-to-field-capacity), and `caps` a list of MaxIrr
    values (mm/day). Returns a DataFrame: smt1..smt4, refill_pct, max_irr, yield_t_ha, irr_mm.
    Loops internally so R makes a single call. `refill_grid=(100,)` reproduces the stock model.
    `season_caps` (optional): seasonal irrigation limits in mm (AquaCrop's MaxIrrSeason: once
    cumulative irrigation reaches the limit, no more water is applied that season). When given,
    every combination is also run at each limit and the result has a `max_irr_season` column.
    When None (the default) nothing changes: no limit, no extra column.
    """
    wdf = _weather_df(dates, tmin, tmax, prcp, eto)
    mm, dd = season_end.split("/")
    year = int(year)
    refills = [float(r) for r in (refill_grid if hasattr(refill_grid, "__iter__")
                                  else [refill_grid])]
    scaps = ([None] if season_caps is None else
             [float(c) for c in (season_caps if hasattr(season_caps, "__iter__")
                                 else [season_caps])])
    rows = []
    for smt in smt_grid:
        smtl = _smt_list(smt)
        for refill in refills:
            set_refill_pct(refill)   # process-global; read by the patched irrigation() below
            for cap in caps:
              for scap in scaps:
                # build fresh Soil/Crop/IWC per run: AquaCropModel mutates these objects in
                # place, so reusing them leaks state between simulations and corrupts results.
                skw = {} if scap is None else {"MaxIrrSeason": scap}
                model = AquaCropModel(
                    sim_start_time=f"{year}/{planting_date}", sim_end_time=f"{year}/{mm}/{dd}",
                    weather_df=wdf,
                    soil=_build_soil("SandyLoam", soil_thwp, soil_thfc, soil_ths,
                                     soil_ksat, soil_depth),
                    crop=Crop("Maize", planting_date=planting_date, **(crop_params or {})),
                    initial_water_content=InitialWaterContent(wc_type="Pct",
                                                              value=[float(init_pct)]),
                    irrigation_management=IrrigationManagement(
                        irrigation_method=1, SMT=smtl, MaxIrr=float(cap), **skw))
                model.run_model(till_termination=True)
                fs = model._outputs.final_stats
                ycol = _yield_col(fs.columns)
                icol = [c for c in fs.columns if "irrigation" in c.lower()][0]
                row = {"smt1": smtl[0], "smt2": smtl[1], "smt3": smtl[2],
                       "smt4": smtl[3], "refill_pct": refill, "max_irr": float(cap),
                       "yield_t_ha": float(fs[ycol].iloc[0]) if len(fs) else 0.0,
                       "irr_mm": float(fs[icol].iloc[0]) if len(fs) else 0.0}
                if scap is not None:
                    row["max_irr_season"] = scap
                rows.append(row)
    set_refill_pct(100.0)   # restore stock default so later calls in this process are unaffected
    return pd.DataFrame(rows)


def run_corn_series(dates, tmin, tmax, prcp, eto,
                    planting_date="05/01", soil_type="SandyLoam",
                    management="rainfed", smt=80.0, max_irr=None,
                    init_wc="FC",
                    soil_thwp=None, soil_thfc=None, soil_ths=None,
                    soil_ksat=None, soil_depth=None,
                    crop_params=None):
    """
    Continuous corn run over the full weather record. Returns a pandas DataFrame with
    columns: year, yield_t_ha, irr_mm, harvest_date. One row per harvested season.
    Pass soil_thfc (+ soil_thwp/soil_ths/soil_ksat/soil_depth) to use a tunable custom
    soil instead of the predefined soil_type.
    """
    wdf = _weather_df(dates, tmin, tmax, prcp, eto)
    sim_start = wdf["Date"].iloc[0].strftime("%Y/%m/%d")
    sim_end = wdf["Date"].iloc[-1].strftime("%Y/%m/%d")

    model = AquaCropModel(
        sim_start_time=sim_start,
        sim_end_time=sim_end,
        weather_df=wdf,
        soil=_build_soil(soil_type, soil_thwp, soil_thfc, soil_ths,
                         soil_ksat, soil_depth),
        crop=Crop("Maize", planting_date=planting_date, **(crop_params or {})),
        initial_water_content=InitialWaterContent(value=[init_wc]),
        irrigation_management=_management(management, smt=smt, max_irr=max_irr),
    )
    model.run_model(till_termination=True)

    fs = model._outputs.final_stats.copy()
    ycol = _yield_col(fs.columns)
    icol = [c for c in fs.columns if "irrigation" in c.lower()][0]
    hcol = [c for c in fs.columns if "harvest date (y" in c.lower()][0]

    out = pd.DataFrame({
        "year": pd.to_datetime(fs[hcol]).dt.year.astype(int),
        "yield_t_ha": fs[ycol].astype(float),
        "irr_mm": fs[icol].astype(float),
        "harvest_date": fs[hcol].astype(str),
    })
    return out.reset_index(drop=True)
