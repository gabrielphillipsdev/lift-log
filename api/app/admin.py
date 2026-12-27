"""Admin CLI.

  python -m app.admin add-user <name>          create a user, print its token once
  python -m app.admin new-token <name>         replace a user's token, print it once
  python -m app.admin read-key <name>          take a read-only key from stdin (see deploy/make-read-key.sh); prints no key
  python -m app.admin read-key-off <name>      take the read-only key away again
  python -m app.admin seed-gabe <name>         load the Dec 7 2026 program + starting sets
  python -m app.admin seed-blank <name>        load the same program with no history
  python -m app.admin backup [dir]             nightly copy of the database, keeps 30 days
  python -m app.admin tri13 <name>             Dec 7: cable lying extension becomes the slot-13 primary
"""
import re
import secrets
import sys

from . import db
from .main import hash_token

# (id, name, split, slot, rank, lo, hi, step, rir, rest_s, muscles, intent, last set (w, reps, rir, date) or None)
PROGRAM = [
    ("u1", "Incline Press", "upper", 1, 0, 5, 8, 5, 1, 180, "chest,front_delt,triceps", "", (70, 7, 1, "2026-12-05")),
    ("u2", "PecDeck", "upper", 2, 0, 5, 8, 5, 1, 120, "chest", "", (147.5, 11, 1, "2026-12-05")),
    ("u3", "Lat Pulldown", "upper", 3, 0, 5, 8, 5, 1, 150, "lats,biceps", "", (170, 5, 0, "2026-12-05")),
    ("u4", "SA Close Grip Pull-down", "upper", 4, 0, 5, 8, 5, 1, 120, "lats,biceps", "", (100, 6, 1, "2026-12-05")),
    ("u5", "T-Bar Row", "upper", 5, 0, 5, 8, 5, 1, 150, "upper_back,lats,rear_delt,biceps", "", (60, 6, 1, "2026-12-05")),
    ("u6", "Kelso Shrugs", "upper", 6, 0, 5, 8, 5, 1, 120, "upper_back,traps", "", (70, 7, 0, "2026-12-05")),
    ("u7", "Machine Shoulder Press", "upper", 7, 0, 5, 8, 5, 1, 150, "front_delt,side_delt,triceps", "", (65, 7, 0, "2026-12-05")),
    ("u8", "Cable Lat Raise", "upper", 8, 0, 10, 15, 5, 1, 90, "side_delt", "", (17.5, 7, 1, "2026-12-05")),
    ("u9", "Machine/DB Lat Raise", "upper", 9, 0, 10, 15, 2.5, 1, 120, "side_delt", "", (20, 11, 1, "2026-11-29")),
    ("u10", "45° Rear Delt Fly", "upper", 10, 0, 10, 15, 5, 1, 90, "rear_delt,upper_back", "", (32.5, 8, 1, "2026-12-05")),
    ("u11", "Toosa Curl", "upper", 11, 0, 5, 8, 5, 1, 120, "biceps", "", (25, 11, 1, "2026-12-05")),
    ("u12", "SA Cuffed Reverse Curl", "upper", 12, 0, 8, 12, 2.5, 1, 120, "brachialis,forearms,biceps", "", (42.5, 6, 2, "2026-12-05")),
    ("u13a", "SA Cuffed Cable Lying Ext", "upper", 13, 0, 8, 12, 2.5, 1, 120, "triceps",
     "Low pulley behind head, bench on your mark, upper arm vertical; lower to ear", None),
    ("u13", "Skull Crushers", "upper", 13, 1, 8, 12, 5, 1, 120, "triceps", "Same stretch, free bar", (80, 9, 1, "2026-12-03")),
    ("u13p", "SA Cuffed Pushdown", "upper", 13, 2, 8, 12, 2.5, 1, 120, "triceps", "Bench or cable taken; less long-head stretch", None),
    ("u14", "SA Cuffed Overhead Tricep Ext", "upper", 14, 0, 8, 12, 2.5, 1, 120, "triceps",
     "Long head in the stretch: bench upright, pulley low, elbow pinned", None),
    ("u14b", "SA Tricep Pushdowns", "upper", 14, 1, 5, 8, 2.5, 1, 120, "triceps",
     "Same elbow extension, less long-head stretch", (40.5, 6, 1, "2026-12-03")),
    ("u14c", "Overhead Tricep Machine", "upper", 14, 2, 8, 12, 5, 1, 120, "triceps",
     "Overhead position on a fixed path", None),
    ("l2", "Pendulum Squat", "lower", 1, 0, 5, 8, 5, 1, 180, "quads,glutes,adductors", "", (60, 8, 1, "2026-11-22")),
    ("l4", "Seated Leg Curl", "lower", 2, 0, 5, 8, 5, 1, 120, "hamstrings", "", (135, 5, 1, "2026-12-06")),
    ("l5", "Machine Hip Thrust", "lower", 3, 0, 5, 8, 5, 1, 150, "glutes,hamstrings", "", (270, 6, 1, "2026-11-22")),
    ("l3", "Leg Extension", "lower", 4, 0, 5, 8, 5, 1, 120, "quads", "", (190, 5, 2, "2026-12-06")),
    ("l1", "45° Back Extension", "lower", 5, 0, 8, 12, 5, 1, 150, "glutes,hamstrings,erectors", "", (135, 7, 1, "2026-12-06")),
    ("ab1", "Cable Crunch", "lower", 6, 0, 8, 12, 5, 1, 90, "abs", "Start with spine fully extended, curl ribs to pelvis", None),
    ("ab2", "Ab Wheel Rollout", "lower", 7, 0, 8, 12, 0, 1, 90, "abs", "Kneeling; progress range, then reps, then standing", None),
    ("l6", "Leg Press Calf — Straight Toes", "lower", 8, 0, 5, 8, 5, 1, 90, "calves", "", (330, 6, 2, "2026-11-22")),
    ("l7", "Seated Calf 90°", "lower", 9, 0, 15, 25, 5, 1, 120, "soleus,calves", "", (70, 8, 1, "2026-10-14")),
    ("l8", "Tibialis Raise", "lower", 10, 0, 15, 25, 5, 1, 90, "tibialis", "", (70, 10, 1, "2026-11-22")),
    ("l10", "Hip Adductor", "lower", 11, 0, 5, 8, 5, 1, 120, "adductors", "", (207.5, 6, 0, "2026-11-17")),
    ("l11", "Hip Abductor", "lower", 12, 0, 5, 8, 5, 1, 90, "glutes", "", (180, 8, 2, "2026-11-17")),
]


# Compounds that must come before isolations sharing a muscle: pre-tiring the small muscles
# first would cap the load on the big lift. Everything else can go in any order.
STARRED = {"u1", "u3", "u5", "u7", "l2", "l5"}


def add_user(name):
    tok = secrets.token_urlsafe(32)
    db.run("INSERT INTO users(name, token_hash) VALUES(?,?)", (name, hash_token(tok)))
    print(f"user {name} created. Token (shown once, save it in Bitwarden):\n{tok}")


def new_token(name):
    tok = secrets.token_urlsafe(32)
    cur = db.run("UPDATE users SET token_hash=? WHERE name=?", (hash_token(tok), name))
    if cur.rowcount == 0:
        sys.exit(f"no user {name}")
    print(f"new token for {name} (old one no longer works):\n{tok}")


def set_read_key(name, key):
    """Only the hash is kept, like the full key's."""
    key = key.strip()
    if not re.fullmatch(r"[A-Za-z0-9_-]{20,200}", key):
        sys.exit("that is no usable key; nothing was changed")
    if db.one("SELECT 1 AS x FROM users WHERE token_hash=?", (hash_token(key),)):
        sys.exit("that is a full key, not a new one; nothing was changed")
    if db.run("UPDATE users SET ro_token_hash=? WHERE name=?", (hash_token(key), name)).rowcount == 0:
        sys.exit(f"no user {name}")
    print(f"read-only key saved for {name}")


def read_key_off(name):
    if db.run("UPDATE users SET ro_token_hash=NULL WHERE name=?", (name,)).rowcount == 0:
        sys.exit(f"no user {name}")
    print(f"{name} has no read-only key any more")


def seed(name, with_sets):
    u = db.one("SELECT id FROM users WHERE name=?", (name,))
    if not u:
        sys.exit(f"no user {name}")
    uid = u["id"]
    db.run("DELETE FROM exercises WHERE user_id=?", (uid,))
    for (i, n, sp, sl, rk, lo, hi, step, rir, rest, mus, intent, last) in PROGRAM:
        db.run("INSERT INTO exercises(user_id,id,name,split,slot,rank,lo,hi,step,rir,rest_s,muscles,warmup,intent,star,active) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,'auto',?,?,1)",
               (uid, i, n, sp, sl, rk, lo, hi, step, rir, rest, mus, intent, 1 if i in STARRED else 0))
        if with_sets and last:
            w, r, ri, d = last
            db.run("INSERT OR IGNORE INTO sets(id,user_id,ex_id,date,weight,reps,rir,source) VALUES(?,?,?,?,?,?,?,'seed')",
                   (f"seed-{i}-{d}", uid, i, d, w, r, ri))
    print(f"seeded {len(PROGRAM)} exercises for {name}" + (" with starting sets" if with_sets else ""))


def backup(folder):
    import glob, os, sqlite3, time
    folder = folder or "/data/backups"
    os.makedirs(folder, exist_ok=True)
    dest = os.path.join(folder, time.strftime("liftlog-%Y%m%d-%H%M.db"))
    db.backup(dest)
    # prove it restores: open the copy and count what matters
    c = sqlite3.connect(dest)
    ok = c.execute("PRAGMA integrity_check").fetchone()[0]
    n = {t: c.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0] for t in ("users", "exercises", "sets", "sessions")}
    c.close()
    for old in sorted(glob.glob(os.path.join(folder, "liftlog-*.db")))[:-30]:
        os.remove(old)
    print(f"backup {dest}: integrity {ok}, rows {n}")
    if ok != "ok":
        sys.exit(1)


def tri13(name):
    """Slot 13 becomes the cuffed cable lying extension; skull crushers and history stay as swap 2."""
    u = db.one("SELECT id FROM users WHERE name=?", (name,))
    if not u:
        sys.exit(f"no user {name}")
    for (i, n, sp, sl, rk, lo, hi, step, rir, rest, mus, intent, last) in PROGRAM:
        if sl != 13 or sp != "upper":
            continue
        db.run("""INSERT INTO exercises(user_id,id,name,split,slot,rank,lo,hi,step,rir,rest_s,muscles,warmup,intent,star,active)
                  VALUES(?,?,?,?,?,?,?,?,?,?,?,?,'auto',?,0,1)
                  ON CONFLICT(user_id,id) DO UPDATE SET name=excluded.name, slot=excluded.slot, rank=excluded.rank, intent=excluded.intent""",
               (u["id"], i, n, sp, sl, rk, lo, hi, step, rir, rest, mus, intent))
    print("slot 13:", [(r["rank"], r["name"]) for r in db.q("SELECT rank,name FROM exercises WHERE user_id=? AND split='upper' AND slot=13 ORDER BY rank", (u["id"],))])


if __name__ == "__main__":
    cmd, arg = (sys.argv[1:3] + [None, None])[:2]
    {"add-user": add_user, "new-token": new_token,
     "read-key": lambda n: set_read_key(n, sys.stdin.readline()), "read-key-off": read_key_off,
     "tri13": tri13, "backup": backup, "seed-gabe": lambda n: seed(n, True), "seed-blank": lambda n: seed(n, False)}.get(cmd, lambda n: print(__doc__))(arg)
