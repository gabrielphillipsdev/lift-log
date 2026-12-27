"""The live database is from before the read-only key: it gets one empty column, and every row stays as it is."""
import sqlite3

from app import db


def test_an_older_database_keeps_everything():
    c = sqlite3.connect(":memory:", isolation_level=None)
    c.executescript(db.SCHEMA.replace("  ro_token_hash TEXT,", "  ").replace("-- a second key that can only read; NULL = there is none", ""))
    assert "ro_token_hash" not in {r[1] for r in c.execute("PRAGMA table_info(users)")}
    c.execute("INSERT INTO users(name,token_hash) VALUES('x','h')")
    c.execute("INSERT INTO sets(id,user_id,ex_id,date,weight,reps) VALUES('s',1,'a','2026-12-10',70,7)")
    db.migrate(c)
    after = c.execute("SELECT * FROM sets").fetchall()
    db.migrate(c)                              # and again, at the next start
    assert c.execute("SELECT name,token_hash,ro_token_hash FROM users").fetchall() == [("x", "h", None)]
    assert c.execute("SELECT * FROM sets").fetchall() == after and len(after) == 1
