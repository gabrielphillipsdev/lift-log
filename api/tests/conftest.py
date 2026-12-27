"""A made-up database for every test run. Run from api/:  python -m pytest tests"""
import os
import sys
import tempfile
from pathlib import Path

import pytest

os.environ["LIFTLOG_DB"] = os.path.join(tempfile.mkdtemp(), "test.db")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from fastapi.testclient import TestClient  # noqa: E402

from app import db, main  # noqa: E402

FULL, READ = "full-key-made-up-for-tests-0001", "read-key-made-up-for-tests-0002"


def head(tok):
    return {"Authorization": "Bearer " + tok}


@pytest.fixture
def api():
    for t in ("sets", "sessions", "exercises", "users"):
        db.run("DELETE FROM " + t)
    db.run("INSERT INTO users(id,name,token_hash) VALUES(1,'tester',?)", (main.hash_token(FULL),))
    for i in ("a", "b"):
        db.run("INSERT INTO exercises(user_id,id,name,split,slot,lo,hi) VALUES(1,?,?,'upper',1,5,8)", (i, "Lift " + i))
    return TestClient(main.app)


def add_set(id, date, w, reps, rir=1, end=None, sid=None, ex="a"):
    db.run("INSERT INTO sets(id,user_id,session_id,ex_id,date,start_ts,end_ts,weight,reps,rir) VALUES(?,1,?,?,?,?,?,?,?,?)",
           (id, sid, ex, date, end and end - 40, end, w, reps, rir))
