"""SQLite storage for Lift Log. One file, WAL mode, safe for a couple of users."""
import json
import os
import sqlite3
import threading

DB_PATH = os.environ.get("LIFTLOG_DB", "liftlog.db")
_lock = threading.RLock()
_conn = None

SCHEMA = """
CREATE TABLE IF NOT EXISTS users(
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  token_hash TEXT NOT NULL UNIQUE,
  ro_token_hash TEXT,            -- a second key that can only read; NULL = there is none
  settings TEXT NOT NULL DEFAULT '{}'
);
CREATE TABLE IF NOT EXISTS exercises(
  user_id INTEGER NOT NULL,
  id TEXT NOT NULL,
  name TEXT NOT NULL,
  split TEXT NOT NULL,          -- upper | lower
  slot INTEGER NOT NULL,        -- order within the day
  rank INTEGER NOT NULL DEFAULT 0,  -- 0 primary, 1 second, 2 third
  lo INTEGER NOT NULL, hi INTEGER NOT NULL,
  step REAL NOT NULL DEFAULT 5,
  rir INTEGER NOT NULL DEFAULT 1,
  rest_s INTEGER NOT NULL DEFAULT 120,
  muscles TEXT NOT NULL DEFAULT '',  -- comma list, first = primary
  warmup TEXT NOT NULL DEFAULT 'auto',  -- auto | off
  intent TEXT NOT NULL DEFAULT '',
  star INTEGER NOT NULL DEFAULT 0,  -- do before non-starred exercises that share a muscle
  active INTEGER NOT NULL DEFAULT 1,
  PRIMARY KEY(user_id, id)
);
CREATE TABLE IF NOT EXISTS sessions(
  id TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL,
  kind TEXT NOT NULL,            -- lift | cardio
  split TEXT, cardio_type TEXT,
  start_ts INTEGER NOT NULL, end_ts INTEGER,
  kcal REAL, avg_hr REAL, max_hr REAL,
  source TEXT NOT NULL DEFAULT 'watch',
  garmin_id TEXT, leave_by TEXT
);
CREATE TABLE IF NOT EXISTS sets(
  id TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL,
  session_id TEXT,
  ex_id TEXT NOT NULL,
  date TEXT NOT NULL,
  start_ts INTEGER, end_ts INTEGER,
  weight REAL NOT NULL, reps INTEGER NOT NULL, rir INTEGER,
  hr_start INTEGER,
  tags TEXT NOT NULL DEFAULT '',
  note TEXT NOT NULL DEFAULT '',
  source TEXT NOT NULL DEFAULT 'watch'
);
CREATE INDEX IF NOT EXISTS sets_user_ex ON sets(user_id, ex_id, date);
CREATE TABLE IF NOT EXISTS waits(
  id TEXT PRIMARY KEY, user_id INTEGER NOT NULL, session_id TEXT, ex_id TEXT,
  start_ts INTEGER NOT NULL, end_ts INTEGER, kind TEXT NOT NULL DEFAULT 'machine'
);
CREATE TABLE IF NOT EXISTS water(
  id TEXT PRIMARY KEY, user_id INTEGER NOT NULL, ts INTEGER NOT NULL, oz REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS bodyweight(
  id TEXT PRIMARY KEY, user_id INTEGER NOT NULL, date TEXT NOT NULL, lb REAL NOT NULL, ts INTEGER
);
CREATE TABLE IF NOT EXISTS daily(
  user_id INTEGER NOT NULL, date TEXT NOT NULL,
  total_kcal REAL, active_kcal REAL, bmr_kcal REAL, steps INTEGER,
  source TEXT NOT NULL DEFAULT 'garmin',
  PRIMARY KEY(user_id, date)
);
CREATE TABLE IF NOT EXISTS client_errors(
  id TEXT PRIMARY KEY, user_id INTEGER NOT NULL, ts INTEGER NOT NULL,
  source TEXT NOT NULL DEFAULT 'watch', place TEXT, message TEXT, version TEXT
);
CREATE TABLE IF NOT EXISTS push_subs(
  endpoint TEXT PRIMARY KEY, user_id INTEGER NOT NULL, sub TEXT NOT NULL, created INTEGER
);
CREATE TABLE IF NOT EXISTS notified(key TEXT PRIMARY KEY, ts INTEGER);
CREATE TABLE IF NOT EXISTS dup_ok(        -- "these really were two sets", so stop flagging them
  user_id INTEGER NOT NULL, date TEXT NOT NULL, ex_id TEXT NOT NULL, PRIMARY KEY(user_id, date, ex_id)
);
CREATE TABLE IF NOT EXISTS food(
  user_id INTEGER NOT NULL, date TEXT NOT NULL, meal TEXT NOT NULL,
  kcal REAL, protein REAL, carbs REAL, fat REAL,
  PRIMARY KEY(user_id, date, meal)
);
"""


def conn():
    global _conn
    with _lock:
        if _conn is None:
            os.makedirs(os.path.dirname(os.path.abspath(DB_PATH)), exist_ok=True)
            _conn = sqlite3.connect(DB_PATH, check_same_thread=False, isolation_level=None)
            _conn.row_factory = sqlite3.Row
            _conn.execute("PRAGMA journal_mode=WAL")
            _conn.execute("PRAGMA foreign_keys=ON")
            _conn.executescript(SCHEMA)
            migrate(_conn)
        return _conn


def migrate(c):
    """Columns added after the first deploy (CREATE TABLE IF NOT EXISTS won't add them)."""
    cols = {r[1] for r in c.execute("PRAGMA table_info(sets)")}
    if "pos" not in cols:
        c.execute("ALTER TABLE sets ADD COLUMN pos INTEGER")  # order within the session (lifts get done out of order)
    if "rom" not in cols:
        c.execute("ALTER TABLE sets ADD COLUMN rom INTEGER")  # range of motion, % of the full movement (range-tracked lifts)
    ecols = {r[1] for r in c.execute("PRAGMA table_info(exercises)")}
    if "track_range" not in ecols:
        c.execute("ALTER TABLE exercises ADD COLUMN track_range INTEGER NOT NULL DEFAULT 0")
        c.execute("UPDATE exercises SET track_range=1 WHERE name LIKE '%Rollout%'")
    if "ro_token_hash" not in {r[1] for r in c.execute("PRAGMA table_info(users)")}:
        c.execute("ALTER TABLE users ADD COLUMN ro_token_hash TEXT")


def backup(dest):
    """Consistent online copy (safe while the API is writing)."""
    with _lock:
        out = sqlite3.connect(dest)
        conn().backup(out)
        out.close()


def q(sql, args=()):
    with _lock:
        return [dict(r) for r in conn().execute(sql, args).fetchall()]


def one(sql, args=()):
    r = q(sql, args)
    return r[0] if r else None


def run(sql, args=()):
    with _lock:
        return conn().execute(sql, args)


def many(sql, rows):
    with _lock:
        c = conn()
        c.execute("BEGIN")
        try:
            c.executemany(sql, rows)
            c.execute("COMMIT")
        except Exception:
            c.execute("ROLLBACK")
            raise


def settings(user_id):
    r = one("SELECT settings FROM users WHERE id=?", (user_id,))
    s = json.loads(r["settings"]) if r else {}
    merged = dict(DEFAULT_SETTINGS)
    merged.update(s)
    return merged


DEFAULT_SETTINGS = {
    "unit": "lb",
    "bottle_oz": 32,
    "water_goal_oz": 128,
    "rest_floor_s": 90,
    "warmup_pct": 75,
    "warmup_reps": "3-4",
    "warmup_light": False,
    "idle_buzz_s": 300,
    "leave_by": None,
    "tags": ["Machine swapped", "Form break", "Partials", "Grip limited", "Felt strong", "Felt off"],
    "cardio_types": ["Seated Bike", "Treadmill", "Stair Climber", "Walk"],
    "targets": {"kcal": 3200, "protein": 150, "fat": 85, "carbs": 460},
    "lifts_per_week": 6,
    "cardio_per_week": 3,
    "gain_lb_per_week": 0.75,
}
