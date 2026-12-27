"""A record beats the old best. The same again is not a record."""
import json
import shutil
import struct
import subprocess
from datetime import datetime
from pathlib import Path

import pytest
from conftest import FULL, add_set, head

from app import db, logic, main

PWA = Path(__file__).resolve().parents[2] / "pwa" / "index.html"
T = int(datetime(2026, 12, 20, 12, tzinfo=main.TZ).timestamp())


def session(api, old, new):
    """The summary of a session with one set `new`, after an older set `old` (or None)."""
    db.run("INSERT INTO sessions(id,user_id,kind,split,start_ts,end_ts) VALUES('s',1,'lift','upper',?,?)", (T, T + 3600))
    if old:
        add_set("old", "2026-12-10", *old, end=T - 864000)
    add_set("new", "2026-12-20", *new, end=T + 600, sid="s")
    return api.get("/api/session/s", headers=head(FULL)).json()


def every_tie():
    """Pairs with the same estimate: the same set again, reps traded for reps in reserve, and different weights."""
    out = [((w / 2, r, rir), (w / 2, r, rir)) for w in range(10, 700, 5) for r in (5, 6, 7, 8, 11) for rir in (0, 1, 2)]
    out += [((70, 7, 1), (70, 8, 0)), ((87.5, 9, 1), (100, 5, 0)), ((100, 5, 0), (87.5, 9, 1)), ((46.5, 15, 0), (67.5, 1, 0)), ((67.5, 1, 0), (46.5, 15, 0))]
    return out


def test_a_tie_is_no_record_on_the_server(api):
    for old, new in every_tie()[::7] + every_tie()[-5:]:
        for t in ("sets", "sessions"):
            db.run("DELETE FROM " + t)
        s = session(api, old, new)
        assert (s["prs"], s["sets"][0]["pr"]) == (0, False), (old, new)


@pytest.mark.parametrize("new", [(70, 8, 1), (72.5, 7, 1), (70, 7, 2)])
def test_more_is_a_record(api, new):
    assert session(api, (70, 7, 1), new)["prs"] == 1


def test_less_is_none(api):
    assert session(api, (70, 7, 1), (70, 6, 1))["prs"] == 0


def test_first_set_ever_is_no_record(api):
    assert session(api, None, (70, 7, 1))["prs"] == 0


def test_tie_with_a_set_from_earlier_the_same_day(api):
    add_set("first", "2026-12-20", 80, 11, end=T + 300, sid="s")
    s = session(api, (70, 7, 1), (80, 11, 1))
    assert [x["pr"] for x in s["sets"]] == [True, False] and s["prs"] == 1


def f32(x):
    return struct.unpack("f", struct.pack("f", x))[0]


def test_the_watch_as_it_is_now_sees_no_record_in_a_tie(api):
    """The watch compares its own 32-bit sum with the "b" it is given (LiftSession.mc), so "b" has to stand a hair above the best."""
    def watch(b, w, r, rir):
        return f32(w * f32(1 + f32((r + rir) / 30))) > f32(b) and b > 0

    def b():
        return next(e for e in api.get("/api/watch/bootstrap", headers=head(FULL)).json()["ex"] if e["i"] == "a")["b"]
    assert b() == 0
    for old, new in every_tie()[::23] + every_tie()[-5:]:
        db.run("DELETE FROM sets")
        add_set("old", "2026-12-10", *old)
        best = b()
        assert not watch(best, *new), (old, new)
        assert watch(best, new[0], new[1] + 1, new[2]), new


@pytest.mark.skipif(not shutil.which("node"), reason="needs node")
def test_the_phone_app(api):
    src = PWA.read_text().splitlines()
    fns = "\n".join(l for l in src if l.startswith(("function rawE1rm(", "function e1rm(", "function beatsBest(", "function recordDay(")))
    cases = []
    for old, new in every_tie()[::23] + every_tie()[-5:]:
        db.run("DELETE FROM sets")
        add_set("old", "2026-12-10", *old)
        st = next(e for e in api.get("/api/dashboard", headers=head(FULL)).json()["exercises"] if e["id"] == "a")
        cases.append([st, new, [new[0], new[1] + 1, new[2]]])
    js = fns + """
const C = %s;
for (const [st, tie, more] of C) {
  if (beatsBest(st, ...tie)) throw Error("tie counted " + tie);
  if (!beatsBest(st, ...more)) throw Error("record missed " + more);
  const kept = {best: st.best};                       // what an older copy in the phone still holds
  if (beatsBest(kept, ...tie)) throw Error("tie counted, old copy " + tie);
  if (!beatsBest(kept, ...more)) throw Error("record missed, old copy " + more);
}
if (!beatsBest({best: 0, best_raw: 0}, 70, 7, 1)) throw Error("first set changed");
const s = [["d1", 80], ["d2", 90], ["d3", 90], ["d4", 85]];
if (recordDay({series: s, best: 90}) !== "d2") throw Error("the day it was set, not the day it was matched");
if (recordDay({series: [["d1", 80]], best: 80}) !== "d1") throw Error("first day changed");
""" % json.dumps(cases)
    r = subprocess.run(["node", "-e", js], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr[-600:]
