"""Garmin Connect -> Lift Log.

Runs inside its own container. Data flows one way (Garmin Connect -> your API), plus one write back:
your 7-day average bodyweight goes to your Garmin profile so its calorie math uses a current weight.

  python pull.py login   one-time interactive sign-in (handles the MFA prompt), saves tokens to /tokens
  python pull.py once    pull the last DAYS days now
  python pull.py loop    pull every INTERVAL_H hours (the container's default command)
"""
import os
import sys
import time
from datetime import date, datetime, timedelta, timezone

import requests
from garminconnect import Garmin

API = os.environ["LIFTLOG_API"].rstrip("/")
TOKEN = os.environ["LIFTLOG_TOKEN"]
TOKENS_DIR = os.environ.get("GARMIN_TOKENS", "/tokens")
DAYS = int(os.environ.get("DAYS", "3"))
INTERVAL_H = float(os.environ.get("INTERVAL_H", "3"))
PUSH_WEIGHT = os.environ.get("PUSH_WEIGHT", "1") == "1"
H = {"Authorization": f"Bearer {TOKEN}"}
LIFT_TYPES = {"strength_training", "indoor_strength_training"}


def log(*a):
    print(datetime.now().strftime("%Y-%m-%d %H:%M:%S"), *a, flush=True)


def login():
    email = input("Garmin email: ").strip()
    import getpass
    pw = getpass.getpass("Garmin password: ")
    g = Garmin(email, pw, prompt_mfa=lambda: input("MFA code: ").strip())
    g.login(TOKENS_DIR)  # signs in with the password, then saves tokens to TOKENS_DIR
    log("tokens saved to", TOKENS_DIR, "- the password is not stored anywhere")


def client():
    g = Garmin()
    g.login(TOKENS_DIR)
    return g


def ts(s):
    return int(datetime.strptime(s, "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc).timestamp())


def pull_once():
    g = client()
    today = date.today()
    daily = []
    for i in range(DAYS):
        d = (today - timedelta(days=i)).isoformat()
        s = g.get_stats(d) or {}
        if s.get("totalKilocalories") is None:
            continue
        daily.append({"date": d, "total_kcal": s.get("totalKilocalories"), "active_kcal": s.get("activeKilocalories"),
                      "bmr_kcal": s.get("bmrKilocalories"), "steps": s.get("totalSteps"), "source": "garmin"})
    r = requests.post(f"{API}/api/daily", json=daily, headers=H, timeout=30)
    r.raise_for_status()

    acts = []
    for a in g.get_activities_by_date((today - timedelta(days=DAYS)).isoformat(), today.isoformat()) or []:
        typ = (a.get("activityType") or {}).get("typeKey", "")
        st = ts(a["startTimeGMT"])
        acts.append({"garmin_id": a["activityId"], "kind": "lift" if typ in LIFT_TYPES else "cardio",
                     "type": a.get("activityName") or typ, "start_ts": st, "end_ts": st + int(a.get("duration") or 0),
                     "kcal": a.get("calories"), "avg_hr": a.get("averageHR"), "max_hr": a.get("maxHR")})
    r2 = requests.post(f"{API}/api/activities", json=acts, headers=H, timeout=30)
    r2.raise_for_status()
    log(f"daily {len(daily)} days, activities {r2.json()}")

    if PUSH_WEIGHT:
        w = requests.get(f"{API}/api/weight/avg7", headers=H, timeout=30).json()
        marker = os.path.join(TOKENS_DIR, "last_weight")
        last = open(marker).read().strip() if os.path.exists(marker) else ""
        if w.get("lb") and f"{today}:{w['lb']}" != last:
            g.add_body_composition(datetime.now().isoformat(timespec="seconds"), weight=round(w["lb"] * 0.45359237, 2))
            open(marker, "w").write(f"{today}:{w['lb']}")
            log("pushed 7-day avg weight", w["lb"], "lb")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "loop"
    if cmd == "login":
        login()
    elif cmd == "once":
        pull_once()
    else:
        while True:
            try:
                pull_once()
            except Exception as e:  # keep the loop alive; Uptime Kuma watches the API, logs show failures
                log("pull failed:", repr(e))
            time.sleep(INTERVAL_H * 3600)
