"""Training logic shared by the dashboard and the watch bootstrap."""
import statistics
from collections import defaultdict


HAIR = 0.01  # lb. Two equal estimates can differ far behind the decimal point; a real gain is always more than this


def raw_e1rm(weight, reps, rir):
    """Epley with RIR folded in: reps the set could have done to failure. Not rounded: this is what records compare."""
    if not weight or not reps:
        return 0.0
    return weight * (1 + (reps + (rir or 0)) / 30.0)


def e1rm(weight, reps, rir):
    """The same, rounded to show."""
    return round(raw_e1rm(weight, reps, rir), 1)


def best_raw(sets):
    return max((raw_e1rm(s["weight"], s["reps"], s["rir"]) for s in sets), default=0)


def beats(raw, best):
    """A record beats the old best; the same again does not count. A first set has nothing to beat, so it is none either."""
    return best > 0 and raw > best + HAIR


def performances(sets):
    """Group sets by date (one working set per exercise per day): newest first."""
    by_day = defaultdict(list)
    for s in sets:
        by_day[s["date"]].append(s)
    out = []
    for d in sorted(by_day, reverse=True):
        best = max(by_day[d], key=lambda s: e1rm(s["weight"], s["reps"], s["rir"]))
        out.append(best)
    return out


def target(ex, last):
    """Progression: add the exercise's step once the top of the range is hit at or below target RIR."""
    if not last:
        return {"weight": None, "reps_lo": ex["lo"], "reps_hi": ex["hi"], "ready": False, "text": f"{ex['lo']}-{ex['hi']} reps"}
    rir_ok = last["rir"] is None or last["rir"] <= ex["rir"]
    if last["reps"] >= ex["hi"] and rir_ok and ex["step"] > 0:
        w = round(last["weight"] + ex["step"], 2)
        return {"weight": w, "reps_lo": ex["lo"], "reps_hi": ex["hi"], "ready": True,
                "text": f"{fmt(w)} x {ex['lo']}+"}
    if ex["step"] == 0:
        return {"weight": last["weight"], "reps_lo": last["reps"] + 1, "reps_hi": ex["hi"], "ready": False,
                "text": f"beat {last['reps']} reps"}
    return {"weight": last["weight"], "reps_lo": min(last["reps"] + 1, ex["hi"]), "reps_hi": ex["hi"], "ready": False,
            "text": f"{fmt(last['weight'])} x {last['reps'] + 1}+"}


def stalled(perfs):
    """No estimated-1RM gain across the last 3 sessions the exercise was actually done."""
    if len(perfs) < 4:
        return False
    recent = max(e1rm(p["weight"], p["reps"], p["rir"]) for p in perfs[:3])
    before = e1rm(perfs[3]["weight"], perfs[3]["reps"], perfs[3]["rir"])
    return recent <= before + 0.05


def hr_ready(sets):
    """Median heart rate at set start over recent sets; needs 5 readings."""
    vals = [s["hr_start"] for s in sorted(sets, key=lambda s: s["start_ts"] or 0, reverse=True) if s.get("hr_start")][:10]
    if len(vals) < 5:
        return None
    return int(statistics.median(vals))


def typical_set_s(sets):
    durs = [s["end_ts"] - s["start_ts"] for s in sets if s.get("start_ts") and s.get("end_ts") and 5 < s["end_ts"] - s["start_ts"] < 300]
    return int(statistics.median(durs)) if durs else 45


def fmt(w):
    return str(int(w)) if float(w).is_integer() else str(w)


def muscles(ex):
    return [m for m in (ex.get("muscles") or "").split(",") if m]


def fractional(ex):
    """Primary muscle counts 1 set, the rest count half."""
    ms = muscles(ex)
    return {m: (1.0 if i == 0 else 0.5) for i, m in enumerate(ms)}
