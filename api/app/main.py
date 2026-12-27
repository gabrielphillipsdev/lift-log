"""Lift Log API: single source of truth for the watch app, the PWA and the import jobs."""
import csv
import hashlib
import hmac
import io
import json
import os
import statistics
import time
from collections import Counter, defaultdict
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

from fastapi import Depends, FastAPI, Header, HTTPException, Request
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse, JSONResponse, PlainTextResponse, Response
from fastapi.staticfiles import StaticFiles

from . import db, logic, push

TZ = ZoneInfo(os.environ.get("LIFTLOG_TZ", "America/New_York"))
PWA_DIR = os.environ.get("LIFTLOG_PWA", os.path.join(os.path.dirname(__file__), "..", "..", "pwa"))

app = FastAPI(title="Lift Log", docs_url=None, redoc_url=None, openapi_url=None)
app.add_middleware(GZipMiddleware, minimum_size=1000)


# ---------------------------------------------------------------- helpers
def hash_token(t):
    return hashlib.sha256(t.encode()).hexdigest()


def user(authorization: str = Header(default="")):
    tok = authorization.removeprefix("Bearer ").strip()
    if not tok:
        raise HTTPException(401, "missing token")
    u = db.one("SELECT id, name FROM users WHERE token_hash=?", (hash_token(tok),))
    if not u:
        if read_only_user(tok):
            raise HTTPException(403, "this key can only read")
        raise HTTPException(401, "bad token")
    return u


def read_only_user(tok):
    """The user whose read-only key this is, or None. No key stored: nobody."""
    if not tok:
        return None
    h, found = hash_token(tok), None
    for u in db.q("SELECT id, name, ro_token_hash FROM users WHERE ro_token_hash IS NOT NULL AND ro_token_hash<>''"):
        if hmac.compare_digest(h, u["ro_token_hash"]):
            found = {"id": u["id"], "name": u["name"]}
    return found


def reader(req: Request, authorization: str = Header(default="")):
    """For the few routes the read-only key may ask. Every other route uses user(), which refuses that key."""
    if req.method == "GET":
        u = read_only_user(authorization.removeprefix("Bearer ").strip())
        if u:
            return u
    return user(authorization)


def today():
    return datetime.now(TZ).date()


def day_of(ts):
    return datetime.fromtimestamp(ts, TZ).date().isoformat()


def day_bounds(d):
    start = datetime(d.year, d.month, d.day, tzinfo=TZ)
    return int(start.timestamp()), int((start + timedelta(days=1)).timestamp())


def exercises(uid, active_only=True):
    sql = "SELECT * FROM exercises WHERE user_id=?" + (" AND active=1" if active_only else "") + " ORDER BY split, slot, rank"
    return db.q(sql, (uid,))


def sets_by_ex(uid, since=None):
    args = [uid]
    sql = "SELECT * FROM sets WHERE user_id=?"
    if since:
        sql += " AND date>=?"
        args.append(since)
    out = defaultdict(list)
    for s in db.q(sql + " ORDER BY date, start_ts", args):
        out[s["ex_id"]].append(s)
    return out


def next_split(uid):
    last = db.one("SELECT split FROM sessions WHERE user_id=? AND kind='lift' AND split IS NOT NULL ORDER BY start_ts DESC LIMIT 1", (uid,))
    if not last:
        last = db.one("SELECT e.split FROM sets s JOIN exercises e ON e.user_id=s.user_id AND e.id=s.ex_id WHERE s.user_id=? ORDER BY s.date DESC, s.start_ts DESC LIMIT 1", (uid,))
    if not last:
        return "upper"
    return "lower" if last["split"] == "upper" else "upper"


# ---------------------------------------------------------------- basics
@app.get("/healthz")
def healthz():
    db.one("SELECT 1 AS ok")
    return {"ok": True}


@app.get("/api/me")
def me(u=Depends(user)):
    return {"name": u["name"], "settings": db.settings(u["id"])}


@app.get("/api/program")
def get_program(u=Depends(reader)):
    return {"exercises": exercises(u["id"], active_only=False), "settings": db.settings(u["id"])}


EX_FIELDS = ["id", "name", "split", "slot", "rank", "lo", "hi", "step", "rir", "rest_s", "muscles", "warmup", "intent", "star", "active", "track_range"]


@app.put("/api/program")
async def put_program(req: Request, u=Depends(user)):
    body = await req.json()
    rows = []
    for e in body.get("exercises", []):
        if not e.get("id") or not e.get("name"):
            raise HTTPException(400, "each exercise needs id and name")
        if e.get("split") not in ("upper", "lower"):
            raise HTTPException(400, "split must be upper or lower")
        rows.append((u["id"], e["id"], e["name"][:80], e["split"], int(e.get("slot", 0)), int(e.get("rank", 0)),
                     int(e.get("lo", 5)), int(e.get("hi", 8)), float(e.get("step", 5)), int(e.get("rir", 1)),
                     int(e.get("rest_s", 120)), str(e.get("muscles", ""))[:200], e.get("warmup", "auto"),
                     str(e.get("intent", ""))[:200], 1 if e.get("star") else 0, 1 if e.get("active", 1) else 0, 1 if e.get("track_range") else 0))
    db.run("DELETE FROM exercises WHERE user_id=?", (u["id"],))
    db.many("INSERT INTO exercises(user_id,id,name,split,slot,rank,lo,hi,step,rir,rest_s,muscles,warmup,intent,star,active,track_range) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", rows)
    return {"saved": len(rows)}


@app.put("/api/settings")
async def put_settings(req: Request, u=Depends(user)):
    body = await req.json()
    cur = db.settings(u["id"])
    for k, v in body.items():
        if k in db.DEFAULT_SETTINGS:
            cur[k] = v
    db.run("UPDATE users SET settings=? WHERE id=?", (json.dumps(cur), u["id"]))
    return cur


def ex_names(uid):
    return {e["id"]: e["name"] for e in exercises(uid, active_only=False)}


# ---------------------------------------------------------------- duplicates + summaries
def duplicates(uid, since=None, dates=None):
    """The same exercise logged on the same day from both the watch and the phone, which almost always
    means one set entered twice."""
    sql = "SELECT * FROM sets WHERE user_id=?"
    args = [uid]
    if dates:
        sql += " AND date IN (%s)" % ",".join("?" * len(dates))
        args += list(dates)
    elif since:
        sql += " AND date>=?"
        args.append(since)
    groups = defaultdict(list)
    for r in db.q(sql + " ORDER BY end_ts", args):
        groups[(r["date"], r["ex_id"])].append(r)
    ok = {(r["date"], r["ex_id"]) for r in db.q("SELECT date, ex_id FROM dup_ok WHERE user_id=?", (uid,))}
    names = ex_names(uid)
    out = []
    for (d, ex), rows in sorted(groups.items()):
        # only the watch + phone case: back-off or redone sets logged on one device are real sets
        if len({r["source"] for r in rows if r["source"] != "seed"}) > 1 and (d, ex) not in ok:
            out.append({"date": d, "ex_id": ex, "name": names.get(ex, ex),
                        "sets": [{k: r[k] for k in ("id", "weight", "reps", "rir", "source", "end_ts", "tags", "rom")} for r in rows]})
    return out


def session_summary(uid, sid):
    s = db.one("SELECT * FROM sessions WHERE id=? AND user_id=?", (sid, uid))
    if not s:
        return None
    names = ex_names(uid)
    # the session's own sets, plus anything logged on the phone while it was running
    hi = (s["end_ts"] or int(time.time())) + 600
    ss = db.q("""SELECT * FROM sets WHERE user_id=? AND (session_id=? OR (date=? AND end_ts BETWEEN ? AND ?))
                 ORDER BY COALESCE(start_ts, end_ts)""", (uid, sid, day_of(s["start_ts"]), s["start_ts"] - 600, hi))
    rows, prs = [], 0
    for x in ss:
        prev = logic.best_raw(db.q("""SELECT weight, reps, rir FROM sets
                         WHERE user_id=? AND ex_id=? AND id<>? AND (date<? OR (date=? AND COALESCE(end_ts,0)<COALESCE(?,0)))""",
                      (uid, x["ex_id"], x["id"], x["date"], x["date"], x["end_ts"])))
        e1 = logic.e1rm(x["weight"], x["reps"], x["rir"])
        pr = logic.beats(logic.raw_e1rm(x["weight"], x["reps"], x["rir"]), prev)
        prs += pr
        rows.append({"ex_id": x["ex_id"], "name": names.get(x["ex_id"], x["ex_id"]), "weight": x["weight"], "reps": x["reps"],
                     "rir": x["rir"], "e1rm": e1, "pr": pr, "source": x["source"], "tags": x["tags"], "rom": x["rom"]})
    end = s["end_ts"] or (max((x["end_ts"] or 0) for x in ss) if ss else None)
    rests = [b["start_ts"] - a["end_ts"] for a, b in zip(ss, ss[1:]) if a["end_ts"] and b["start_ts"] and 0 < b["start_ts"] - a["end_ts"] < 1200]
    waits = db.q("SELECT start_ts, end_ts FROM waits WHERE user_id=? AND session_id=? AND kind='machine'", (uid, sid))
    return {
        "id": sid, "date": day_of(s["start_ts"]), "split": s["split"], "start_ts": s["start_ts"], "end_ts": end,
        "minutes": round((end - s["start_ts"]) / 60) if end else None, "kcal": s["kcal"], "avg_hr": s["avg_hr"], "max_hr": s["max_hr"],
        "sets": rows, "prs": prs, "volume": round(sum(r["weight"] * r["reps"] for r in rows)),
        "avg_rest_s": round(statistics.mean(rests)) if rests else None,
        "wait_min": round(sum(((w["end_ts"] or w["start_ts"]) - w["start_ts"]) for w in waits) / 60, 1),
        "dups": [d for d in duplicates(uid, dates=[day_of(s["start_ts"])])],
    }


def notify_after_sync(uid, dates, ended):
    if dates:
        for d in {x["date"] for x in duplicates(uid, dates=sorted(dates))}:
            dd = [x for x in duplicates(uid, dates=[d])]
            key = "dup:%s:%s:%s" % (uid, d, ",".join(sorted("%s=%d" % (x["ex_id"], len(x["sets"])) for x in dd)))
            if push.once(key):
                what = ", ".join(x["name"] for x in dd[:3]) + (" +%d more" % (len(dd) - 3) if len(dd) > 3 else "")
                push.send(uid, "Double-logged set" + ("s" if len(dd) > 1 else ""),
                          "%s logged twice on %s. Tap to keep the right one." % (what, "today" if d == today().isoformat() else d),
                          "/?view=dups&date=" + d, tag="dup-" + d)
    for sid in ended:
        if push.once("sum:%s" % sid):
            sm = session_summary(uid, sid)
            if not sm or not sm["sets"]:
                continue
            bits = ["%d set%s" % (len(sm["sets"]), "" if len(sm["sets"]) == 1 else "s")]
            if sm["minutes"]:
                bits.append("%d min" % sm["minutes"])
            if sm["kcal"]:
                bits.append("%d kcal" % sm["kcal"])
            if sm["prs"]:
                bits.append("%d PR%s" % (sm["prs"], "" if sm["prs"] == 1 else "s"))
            push.send(uid, "%s done" % (sm["split"] or "Lift").title(), " · ".join(bits) + ". Tap for the summary.",
                      "/?view=summary&id=" + sid, tag="sum-" + sid)


# ---------------------------------------------------------------- sync (watch + PWA)
@app.post("/api/sync")
async def sync(req: Request, u=Depends(user)):
    """Idempotent upsert of everything a client logged. Every record carries a client-made id."""
    b = await req.json()
    uid = u["id"]
    n = Counter()
    # a client whose clock is off (seen: a watch reporting Jan 1) sends its own "now"; shift everything by the gap
    shift = 0
    if isinstance(b.get("clock"), (int, float)):
        gap = int(time.time()) - int(b["clock"])
        if abs(gap) > 120:
            shift = gap
            db.run("INSERT OR IGNORE INTO client_errors(id,user_id,ts,source,place,message,version) VALUES(?,?,?,?,?,?,?)",
                   ("clk-%d" % time.time_ns(), uid, int(time.time()), "server", "clock", "client clock off by %ds; corrected" % gap, ""))
    if shift:
        for kind in ("sessions", "sets", "waits", "water", "bodyweight", "errors"):
            for r in b.get(kind, []):
                for k in ("start_ts", "end_ts", "ts"):
                    if isinstance(r.get(k), (int, float)):
                        r[k] = int(r[k]) + shift
                r.pop("date", None)
    dates, ended = set(), []
    for s in b.get("sessions", []):
        if s.get("end_ts") and s.get("kind", "lift") == "lift" and s.get("source", "watch") == "watch":
            prev = db.one("SELECT end_ts FROM sessions WHERE id=?", (s["id"],))
            if not prev or not prev["end_ts"]:
                ended.append(s["id"])
        db.run("""INSERT INTO sessions(id,user_id,kind,split,cardio_type,start_ts,end_ts,kcal,avg_hr,max_hr,source,leave_by)
                  VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
                  ON CONFLICT(id) DO UPDATE SET end_ts=COALESCE(excluded.end_ts,end_ts), kcal=COALESCE(excluded.kcal,kcal),
                  avg_hr=COALESCE(excluded.avg_hr,avg_hr), max_hr=COALESCE(excluded.max_hr,max_hr), split=COALESCE(excluded.split,split)""",
               (s["id"], uid, s.get("kind", "lift"), s.get("split"), s.get("cardio_type"), int(s["start_ts"]), s.get("end_ts"),
                s.get("kcal"), s.get("avg_hr"), s.get("max_hr"), s.get("source", "watch"), s.get("leave_by")))
        n["sessions"] += 1
    for s in b.get("sets", []):
        d = s.get("date") or day_of(s.get("end_ts") or s.get("start_ts") or time.time())
        tags = s.get("tags", "")
        if isinstance(tags, list):
            tags = "|".join(tags)
        db.run("""INSERT INTO sets(id,user_id,session_id,ex_id,date,start_ts,end_ts,weight,reps,rir,hr_start,tags,note,source,pos,rom)
                  VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                  ON CONFLICT(id) DO UPDATE SET weight=excluded.weight, reps=excluded.reps, rir=excluded.rir, tags=excluded.tags,
                  rom=COALESCE(excluded.rom, rom),
                  note=excluded.note, ex_id=excluded.ex_id""",
               (s["id"], uid, s.get("session_id"), s["ex_id"], d, s.get("start_ts"), s.get("end_ts"), float(s["weight"]),
                int(s["reps"]), s.get("rir"), s.get("hr_start"), tags, s.get("note", ""), s.get("source", "watch"), s.get("pos"),
                int(s["rom"]) if s.get("rom") is not None else None))
        n["sets"] += 1
        dates.add(d)
    for w in b.get("waits", []):
        db.run("INSERT INTO waits(id,user_id,session_id,ex_id,start_ts,end_ts,kind) VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET end_ts=excluded.end_ts",
               (w["id"], uid, w.get("session_id"), w.get("ex_id"), int(w["start_ts"]), w.get("end_ts"), w.get("kind", "machine")))
        n["waits"] += 1
    for w in b.get("water", []):
        db.run("INSERT OR REPLACE INTO water(id,user_id,ts,oz) VALUES(?,?,?,?)", (w["id"], uid, int(w["ts"]), float(w["oz"])))
        n["water"] += 1
    for w in b.get("bodyweight", []):
        ts = int(w.get("ts") or time.time())
        db.run("INSERT OR REPLACE INTO bodyweight(id,user_id,date,lb,ts) VALUES(?,?,?,?,?)",
               (w["id"], uid, w.get("date") or day_of(ts), float(w["lb"]), ts))
        n["bodyweight"] += 1
    for e in b.get("errors", []):
        db.run("INSERT OR IGNORE INTO client_errors(id,user_id,ts,source,place,message,version) VALUES(?,?,?,?,?,?,?)",
               (e["id"], uid, int(e.get("ts") or time.time()), e.get("source", "watch"), str(e.get("where", ""))[:120],
                str(e.get("msg", ""))[:500], str(e.get("v", ""))[:20]))
        n["errors"] += 1
    for d in b.get("deleted_sets", []):
        db.run("DELETE FROM sets WHERE id=? AND user_id=?", (d["id"] if isinstance(d, dict) else d, uid))
        n["deleted"] += 1
    try:
        notify_after_sync(uid, dates, ended)
    except Exception as e:  # a notification problem must never fail the upload
        db.run("INSERT OR IGNORE INTO client_errors(id,user_id,ts,source,place,message,version) VALUES(?,?,?,?,?,?,?)",
               ("srv-%d" % time.time_ns(), uid, int(time.time()), "server", "notify", str(e)[:500], ""))
    return {"ok": True, "counts": dict(n)}


# ---------------------------------------------------------------- push, duplicates, summaries
@app.get("/api/push/key")
def push_key(u=Depends(user)):
    return {"key": push.public_key()}


@app.post("/api/push/subscribe")
async def push_subscribe(req: Request, u=Depends(user)):
    push.subscribe(u["id"], await req.json())
    return {"ok": True}


@app.post("/api/push/unsubscribe")
async def push_unsubscribe(req: Request, u=Depends(user)):
    push.unsubscribe(u["id"], (await req.json())["endpoint"])
    return {"ok": True}


@app.post("/api/push/test")
def push_test(u=Depends(user)):
    push.send(u["id"], "Lift Log", "Notifications are on.", "/")
    return {"ok": True}


def live_watch(uid):
    """A watch session that's still running (no end, something logged or started in the last 90 min)."""
    cut = int(time.time()) - 90 * 60
    s = db.one("""SELECT id, split, start_ts FROM sessions WHERE user_id=? AND kind='lift' AND source='watch' AND end_ts IS NULL
                  AND start_ts>=? ORDER BY start_ts DESC LIMIT 1""", (uid, int(time.time()) - 4 * 3600))
    if not s:
        return None
    last = db.one("SELECT MAX(end_ts) AS t FROM sets WHERE user_id=? AND session_id=?", (uid, s["id"]))["t"]
    if max(last or 0, s["start_ts"]) < cut:
        return None
    return {"id": s["id"], "split": s["split"], "start_ts": s["start_ts"], "last_ts": last}


@app.post("/api/token/rotate")
def rotate_token(u=Depends(user)):
    """Lost a device? Make a new token: every device using the old one stops syncing."""
    import secrets
    tok = secrets.token_urlsafe(32)
    db.run("UPDATE users SET token_hash=? WHERE id=?", (hash_token(tok), u["id"]))
    return {"token": tok}


@app.get("/api/dups")
def get_dups(days: int = 30, u=Depends(user)):
    return duplicates(u["id"], since=(today() - timedelta(days=days)).isoformat())


@app.post("/api/dups/ok")
async def dups_ok(req: Request, u=Depends(user)):
    b = await req.json()
    db.run("INSERT OR IGNORE INTO dup_ok(user_id,date,ex_id) VALUES(?,?,?)", (u["id"], b["date"], b["ex_id"]))
    return {"ok": True}


@app.get("/api/session/{sid}")
def get_session(sid: str, u=Depends(user)):
    sm = session_summary(u["id"], sid)
    if not sm:
        raise HTTPException(404, "no such session")
    return sm


# ---------------------------------------------------------------- watch bootstrap
@app.get("/api/watch/bootstrap")
def bootstrap(u=Depends(reader)):
    """Compact program + targets for the watch. Short keys keep the payload small for Connect IQ."""
    uid = u["id"]
    st = db.settings(uid)
    by_ex = sets_by_ex(uid)
    exs = []
    for e in exercises(uid):
        sets = by_ex.get(e["id"], [])
        perfs = logic.performances(sets)
        last = perfs[0] if perfs else None
        t = logic.target(e, last)
        rg = bool(dict(e).get("track_range"))
        lr = None
        if rg:
            withr = [s for s in sets if dict(s).get("rom") is not None]
            lr = withr[-1]["rom"] if withr else None
            if last and lr is not None:
                t = dict(t)
                t["text"] = (f"{e['hi']} hit · go {min(lr + 10, 100)}%" if last["reps"] >= e["hi"] and lr < 100
                             else f"{min(last['reps'] + 1, e['hi'])}+ reps @ {lr}%")
        # the watch says "PR" for anything above "b", so it gets the exact best plus a hair: a tie stays below it
        best = logic.best_raw(sets)
        best = round(best + logic.HAIR, 4) if best else 0
        exs.append({
            "rg": rg, "lr": lr,
            "i": e["id"], "n": e["name"], "sp": e["split"], "sl": e["slot"], "rk": e["rank"],
            "lo": e["lo"], "hi": e["hi"], "st": e["step"], "ri": e["rir"], "rs": e["rest_s"],
            "m": logic.muscles(e), "wu": e["warmup"], "it": e["intent"], "fs": e["star"],
            "l": [last["weight"], last["reps"], last["rir"], last["date"]] if last else None,
            "tw": t["weight"], "tt": t["text"], "up": t["ready"], "b": best,
            "sx": logic.stalled(perfs), "hr": logic.hr_ready(sets), "ds": logic.typical_set_s(sets),
        })
    t0, t1 = day_bounds(today())
    water = db.one("SELECT COALESCE(SUM(oz),0) AS oz FROM water WHERE user_id=? AND ts>=? AND ts<?", (uid, t0, t1))["oz"]
    bw = db.one("SELECT lb, date FROM bodyweight WHERE user_id=? ORDER BY date DESC, ts DESC LIMIT 1", (uid,))
    wk0 = (today() - timedelta(days=today().weekday())).isoformat()
    cardio_wk = db.one("SELECT COUNT(*) AS n FROM sessions WHERE user_id=? AND kind='cardio' AND start_ts>=?",
                       (uid, day_bounds(date.fromisoformat(wk0))[0]))["n"]
    # everything already logged today (from the phone too), so the watch's checklist matches
    td = {}
    for r in db.q("SELECT ex_id, weight, reps, rir FROM sets WHERE user_id=? AND date=? ORDER BY end_ts", (uid, today().isoformat())):
        td[r["ex_id"]] = [r["weight"], r["reps"], r["rir"] if r["rir"] is not None else 0]
    return {
        "td": td, "dd": len(duplicates(uid, since=(today() - timedelta(days=14)).isoformat())),
        "v": 1, "ts": int(time.time()), "nx": next_split(uid),
        "set": {"bo": st["bottle_oz"], "wg": st["water_goal_oz"], "rf": st["rest_floor_s"], "wp": st["warmup_pct"],
                "wr": st["warmup_reps"], "wl": st["warmup_light"], "ib": st["idle_buzz_s"], "lb": st["leave_by"],
                "tg": st["tags"], "ct": st["cardio_types"], "cg": st["cardio_per_week"]},
        "ex": exs, "wt": water, "bw": [bw["lb"], bw["date"]] if bw else None, "cw": cardio_wk,
    }


# ---------------------------------------------------------------- import jobs
@app.post("/api/daily")
async def post_daily(req: Request, u=Depends(user)):
    b = await req.json()
    rows = b if isinstance(b, list) else [b]
    for d in rows:
        db.run("""INSERT INTO daily(user_id,date,total_kcal,active_kcal,bmr_kcal,steps,source) VALUES(?,?,?,?,?,?,?)
                  ON CONFLICT(user_id,date) DO UPDATE SET total_kcal=excluded.total_kcal, active_kcal=excluded.active_kcal,
                  bmr_kcal=excluded.bmr_kcal, steps=excluded.steps, source=excluded.source""",
               (u["id"], d["date"], d.get("total_kcal"), d.get("active_kcal"), d.get("bmr_kcal"), d.get("steps"), d.get("source", "garmin")))
    return {"saved": len(rows)}


@app.post("/api/activities")
async def post_activities(req: Request, u=Depends(user)):
    """Garmin activities. A lift already logged by the watch (start within 10 min) gets Garmin's numbers merged in."""
    uid = u["id"]
    acts = await req.json()
    added = merged = 0
    for a in acts:
        st = int(a["start_ts"])
        existing = db.one("SELECT id FROM sessions WHERE user_id=? AND (garmin_id=? OR (ABS(start_ts-?)<600 AND kind=?))",
                          (uid, str(a["garmin_id"]), st, a["kind"]))
        if existing:
            db.run("UPDATE sessions SET garmin_id=?, kcal=COALESCE(?,kcal), avg_hr=COALESCE(?,avg_hr), max_hr=COALESCE(?,max_hr) WHERE id=?",
                   (str(a["garmin_id"]), a.get("kcal"), a.get("avg_hr"), a.get("max_hr"), existing["id"]))
            merged += 1
        else:
            db.run("""INSERT INTO sessions(id,user_id,kind,cardio_type,start_ts,end_ts,kcal,avg_hr,max_hr,source,garmin_id)
                      VALUES(?,?,?,?,?,?,?,?,?,'garmin',?)""",
                   ("g" + str(a["garmin_id"]), uid, a["kind"], a.get("type"), st, a.get("end_ts"), a.get("kcal"),
                    a.get("avg_hr"), a.get("max_hr"), str(a["garmin_id"])))
            added += 1
    return {"added": added, "merged": merged}


@app.get("/api/weight/avg7")
def weight_avg7(u=Depends(user)):
    since = (today() - timedelta(days=6)).isoformat()
    r = db.one("SELECT AVG(lb) AS lb, COUNT(*) AS n FROM bodyweight WHERE user_id=? AND date>=?", (u["id"], since))
    return {"lb": round(r["lb"], 1) if r["lb"] else None, "n": r["n"]}


@app.post("/api/food")
async def post_food(req: Request, u=Depends(user)):
    """From the iOS Shortcut: {date, meals:[{meal,kcal,protein,carbs,fat}]} or day totals {date,kcal,...}."""
    b = await req.json()
    d = b.get("date") or today().isoformat()
    meals = b.get("meals") or [{"meal": "day", **{k: b.get(k) for k in ("kcal", "protein", "carbs", "fat")}}]

    def num(v):
        try:
            return round(float(str(v).replace(",", "").split()[0]), 1)
        except (ValueError, IndexError):
            return None

    if any(m.get("meal") != "day" for m in meals):
        db.run("DELETE FROM food WHERE user_id=? AND date=? AND meal='day'", (u["id"], d))
    for m in meals:
        db.run("INSERT OR REPLACE INTO food(user_id,date,meal,kcal,protein,carbs,fat) VALUES(?,?,?,?,?,?,?)",
               (u["id"], d, str(m.get("meal", "day")).lower(), num(m.get("kcal")), num(m.get("protein")),
                num(m.get("carbs")), num(m.get("fat"))))
    return {"saved": len(meals), "date": d}


@app.get("/api/errors")
def get_errors(limit: int = 50, u=Depends(user)):
    """Problems the watch app reported on its last syncs, newest first (for troubleshooting remotely)."""
    return db.q("SELECT ts, source, place, message, version FROM client_errors WHERE user_id=? ORDER BY ts DESC LIMIT ?", (u["id"], limit))


# ---------------------------------------------------------------- history + export
@app.get("/api/sets")
def get_sets(since: str = "", u=Depends(reader)):
    args = [u["id"]]
    sql = "SELECT * FROM sets WHERE user_id=?"
    if since:
        sql += " AND date>=?"
        args.append(since)
    return db.q(sql + " ORDER BY date DESC, start_ts DESC", args)


@app.get("/api/export.csv")
def export_csv(u=Depends(user)):
    names = {e["id"]: e["name"] for e in exercises(u["id"], active_only=False)}
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["date", "exercise", "weight", "reps", "rir", "hr_start", "tags", "note", "session_id"])
    for s in db.q("SELECT * FROM sets WHERE user_id=? ORDER BY date, start_ts", (u["id"],)):
        w.writerow([s["date"], names.get(s["ex_id"], s["ex_id"]), s["weight"], s["reps"], s["rir"], s["hr_start"], s["tags"], s["note"], s["session_id"]])
    return Response(buf.getvalue(), media_type="text/csv", headers={"Content-Disposition": "attachment; filename=liftlog.csv"})


# ---------------------------------------------------------------- dashboard
@app.get("/api/dashboard")
def dashboard(days: int = 120, u=Depends(user)):
    uid = u["id"]
    st = db.settings(uid)
    td = today()
    since = (td - timedelta(days=days)).isoformat()
    exs = exercises(uid, active_only=False)
    exmap = {e["id"]: e for e in exs}
    allsets = sets_by_ex(uid)
    sets = [s for ss in allsets.values() for s in ss]

    # ---- per exercise
    per_ex = []
    for e in exs:
        ss = allsets.get(e["id"], [])
        perfs = logic.performances(ss)
        if not perfs and not e["active"]:
            continue
        last = perfs[0] if perfs else None
        per_ex.append({
            "id": e["id"], "name": e["name"], "split": e["split"], "slot": e["slot"], "rank": e["rank"], "star": e["star"],
            "last": last and {k: last[k] for k in ("date", "weight", "reps", "rir", "rom")},
            "rg": any(dict(s).get("rom") is not None for s in ss),
            "target": logic.target(e, last), "stalled": logic.stalled(perfs),
            "best": max((logic.e1rm(s["weight"], s["reps"], s["rir"]) for s in ss), default=0),
            "best_raw": logic.best_raw(ss),
            "series": [[p["date"], logic.e1rm(p["weight"], p["reps"], p["rir"]), p["weight"], p["reps"], p["rir"], dict(p).get("rom")] for p in reversed(perfs)],
        })

    # ---- weekly sets per muscle: planned (primary slots x sessions per week) vs done (last 7 days)
    per_split = st["lifts_per_week"] / 2.0
    planned, done = Counter(), Counter()
    for e in exs:
        if e["active"] and e["rank"] == 0:
            for m, f in logic.fractional(e).items():
                planned[m] += f * per_split
    wk_since = (td - timedelta(days=6)).isoformat()
    for s in sets:
        if s["date"] >= wk_since and s["ex_id"] in exmap:
            for m, f in logic.fractional(exmap[s["ex_id"]]).items():
                done[m] += f
    muscles = sorted(set(planned) | set(done), key=lambda m: -planned[m])
    volume = [{"muscle": m, "planned": round(planned[m], 1), "done": round(done[m], 1)} for m in muscles]

    # ---- sessions
    sess = db.q("SELECT * FROM sessions WHERE user_id=? AND start_ts>=? ORDER BY start_ts", (uid, day_bounds(date.fromisoformat(since))[0]))
    sets_by_session = defaultdict(list)
    for s in sets:
        if s["session_id"]:
            sets_by_session[s["session_id"]].append(s)
    slots = Counter(e["split"] for e in exs if e["active"] and e["rank"] == 0)
    lift_sessions = []
    for s in sess:
        if s["kind"] != "lift":
            continue
        ss = sorted(sets_by_session.get(s["id"], []), key=lambda x: x["start_ts"] or 0)
        rests = [b["start_ts"] - a["end_ts"] for a, b in zip(ss, ss[1:]) if a["end_ts"] and b["start_ts"] and 0 < b["start_ts"] - a["end_ts"] < 1200]
        lift_sessions.append({
            "id": s["id"], "date": day_of(s["start_ts"]), "split": s["split"], "sets": len(ss),
            "completion": round(len({x["ex_id"] for x in ss}) / max(1, slots.get(s["split"], 1)), 2),
            "minutes": round((s["end_ts"] - s["start_ts"]) / 60) if s["end_ts"] else None,
            "kcal": s["kcal"], "avg_hr": s["avg_hr"], "avg_rest_s": round(statistics.mean(rests)) if rests else None,
        })
    # sessions with no session record (imported history): fall back to dates
    lift_dates = sorted({s["date"] for s in sets if s["date"] >= since})

    cardio = [{"date": day_of(s["start_ts"]), "type": s["cardio_type"], "minutes": round((s["end_ts"] - s["start_ts"]) / 60) if s["end_ts"] else None,
               "kcal": s["kcal"], "avg_hr": s["avg_hr"]} for s in sess if s["kind"] == "cardio"]

    # ---- weeks
    def wk(dstr):
        d = date.fromisoformat(dstr)
        return (d - timedelta(days=d.weekday())).isoformat()
    weeks = [(td - timedelta(days=td.weekday()) - timedelta(weeks=i)).isoformat() for i in range(11, -1, -1)]
    lifts_wk = Counter(wk(d) for d in lift_dates)
    cardio_wk = Counter(wk(c["date"]) for c in cardio)
    weekly = [{"week": w, "lifts": lifts_wk.get(w, 0), "cardio": cardio_wk.get(w, 0)} for w in weeks]

    # ---- waits
    waits = db.q("SELECT * FROM waits WHERE user_id=? AND start_ts>=?", (uid, day_bounds(date.fromisoformat(since))[0]))
    heat = defaultdict(lambda: [0, 0])
    by_machine = Counter()
    for w in waits:
        if w["kind"] != "machine":
            continue
        dt = datetime.fromtimestamp(w["start_ts"], TZ)
        mins = ((w["end_ts"] or w["start_ts"]) - w["start_ts"]) / 60
        cell = heat[f"{dt.weekday()}-{dt.hour}"]
        cell[0] += 1
        cell[1] += round(mins, 1)
        by_machine[exmap.get(w["ex_id"], {}).get("name", w["ex_id"] or "?")] += round(mins, 1)
    wait_stats = {"heat": dict(heat), "machines": by_machine.most_common(8),
                  "per_session": round(sum(c[1] for c in heat.values()) / max(1, len(lift_sessions)), 1)}

    # ---- body
    bws = db.q("SELECT date, lb FROM bodyweight WHERE user_id=? AND date>=? ORDER BY date, ts", (uid, since))
    by_day = {}
    for b in bws:
        by_day[b["date"]] = b["lb"]
    bw_series = []
    ds = sorted(by_day)
    for d in ds:
        win = [by_day[x] for x in ds if date.fromisoformat(d) - timedelta(days=6) <= date.fromisoformat(x) <= date.fromisoformat(d)]
        bw_series.append([d, by_day[d], round(sum(win) / len(win), 1)])
    rate = None
    recent = [(date.fromisoformat(d), a) for d, _, a in bw_series if date.fromisoformat(d) >= td - timedelta(days=28)]
    if len(recent) >= 4:
        xs = [(d - recent[0][0]).days for d, _ in recent]
        ys = [a for _, a in recent]
        mx, my = statistics.mean(xs), statistics.mean(ys)
        den = sum((x - mx) ** 2 for x in xs)
        if den:
            rate = round(sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / den * 7, 2)

    # ---- energy + food + water
    daily = {d["date"]: d for d in db.q("SELECT * FROM daily WHERE user_id=? AND date>=?", (uid, since))}
    food = defaultdict(lambda: {"kcal": 0, "protein": 0, "carbs": 0, "fat": 0, "meals": {}})
    for f in db.q("SELECT * FROM food WHERE user_id=? AND date>=?", (uid, since)):
        day = food[f["date"]]
        for k in ("kcal", "protein", "carbs", "fat"):
            day[k] += f[k] or 0
        day["meals"][f["meal"]] = {k: f[k] for k in ("kcal", "protein", "carbs", "fat")}
    water = Counter()
    for w in db.q("SELECT ts, oz FROM water WHERE user_id=? AND ts>=?", (uid, day_bounds(date.fromisoformat(since))[0])):
        water[day_of(w["ts"])] += w["oz"]
    lift_kcal, cardio_kcal = Counter(), Counter()
    for s in sess:
        if s["kcal"]:
            (lift_kcal if s["kind"] == "lift" else cardio_kcal)[day_of(s["start_ts"])] += s["kcal"]
    energy = []
    for i in range(days, -1, -1):
        d = (td - timedelta(days=i)).isoformat()
        dl = daily.get(d, {})
        energy.append({"date": d, "burned": dl.get("total_kcal"), "active": dl.get("active_kcal"), "steps": dl.get("steps"),
                       "lift": lift_kcal.get(d), "cardio": cardio_kcal.get(d),
                       "eaten": round(food[d]["kcal"]) if d in food else None,
                       "protein": round(food[d]["protein"]) if d in food else None,
                       "water": water.get(d)})
    tgt = st["targets"]
    logged = [e for e in energy[-30:] if e["protein"] is not None]
    protein_hit = round(sum(1 for e in logged if e["protein"] >= tgt["protein"]) / len(logged), 2) if logged else None
    streak = 0
    for e in reversed(energy[:-1]):
        if (e["water"] or 0) >= st["water_goal_oz"]:
            streak += 1
        else:
            break
    if (energy[-1]["water"] or 0) >= st["water_goal_oz"]:
        streak += 1

    # ---- tags
    tag_counts, tag_ex = Counter(), defaultdict(Counter)
    for s in sets:
        for t in filter(None, (s["tags"] or "").split("|")):
            tag_counts[t] += 1
            tag_ex[t][exmap.get(s["ex_id"], {}).get("name", s["ex_id"])] += 1

    tdy = td.isoformat()
    last_lift = lift_sessions[-1] if lift_sessions else None
    if not last_lift and lift_dates:
        ld = lift_dates[-1]
        dsets = [s for s in sets if s["date"] == ld]
        last_lift = {"date": ld, "split": exmap.get(dsets[0]["ex_id"], {}).get("split"), "sets": len(dsets)}
    return {
        "today": {
            "date": tdy, "next_split": next_split(uid), "last_session": last_lift,
            "energy": energy[-1], "food": food.get(tdy) if tdy in food else None,
            "water_goal": st["water_goal_oz"], "bodyweight": bw_series[-1] if bw_series else None,
        },
        "settings": st, "exercises": per_ex, "volume": volume, "sessions": lift_sessions, "cardio": cardio,
        "weekly": weekly, "waits": wait_stats, "bodyweight": bw_series, "gain_rate": rate, "energy": energy,
        "protein_hit": protein_hit, "water_streak": streak,
        "tags": {"counts": tag_counts.most_common(), "by_ex": {t: c.most_common(5) for t, c in tag_ex.items()}},
        "calendar": {"lift": lift_dates, "cardio": sorted({c["date"] for c in cardio})},
        "live_watch": live_watch(uid),
        "today_sets": [{k: s[k] for k in ("id", "ex_id", "weight", "reps", "rir", "source", "end_ts", "session_id", "rom")}
                       for s in sorted((s for s in sets if s["date"] == tdy), key=lambda x: x["end_ts"] or 0)],
        "dups": duplicates(uid, since=(td - timedelta(days=30)).isoformat()),
    }


# ---------------------------------------------------------------- PWA
if os.path.isdir(PWA_DIR):
    @app.get("/")
    def index():
        return FileResponse(os.path.join(PWA_DIR, "index.html"), headers={"Cache-Control": "no-cache"})

    @app.get("/sw.js")
    def sw():
        return FileResponse(os.path.join(PWA_DIR, "sw.js"), media_type="application/javascript", headers={"Cache-Control": "no-cache"})

    app.mount("/", StaticFiles(directory=PWA_DIR), name="pwa")
