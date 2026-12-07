"""Web Push to the installed PWA (iOS 16.4+ home-screen apps, Android, desktop).

The server signs pushes with its own VAPID key (made on first start, kept next to the database),
so nothing goes through a third-party notification service besides the browser vendor's own
push endpoint (Apple's for an iPhone).
"""
import base64
import json
import logging
import os
import threading
import time

from . import db

log = logging.getLogger("liftlog.push")
KEY_PATH = os.path.join(os.path.dirname(os.path.abspath(db.DB_PATH)), "vapid_private.pem")
CONTACT = os.environ.get("LIFTLOG_PUSH_CONTACT", "mailto:gabriel@gabrielphillips.dev")
_vapid = None


def _key():
    global _vapid
    if _vapid is None:
        from py_vapid import Vapid01
        if os.path.exists(KEY_PATH):
            _vapid = Vapid01.from_file(KEY_PATH)
        else:
            _vapid = Vapid01()
            _vapid.generate_keys()
            _vapid.save_key(KEY_PATH)
            os.chmod(KEY_PATH, 0o600)
    return _vapid


def public_key():
    """applicationServerKey for pushManager.subscribe: the raw uncompressed P-256 point, base64url."""
    from cryptography.hazmat.primitives import serialization
    raw = _key().public_key.public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def subscribe(uid, sub):
    db.run("INSERT OR REPLACE INTO push_subs(endpoint,user_id,sub,created) VALUES(?,?,?,?)",
           (sub["endpoint"], uid, json.dumps(sub), int(time.time())))


def unsubscribe(uid, endpoint):
    db.run("DELETE FROM push_subs WHERE endpoint=? AND user_id=?", (endpoint, uid))


def once(key):
    """True the first time a notification key is seen, so a re-sync never repeats a push."""
    cur = db.run("INSERT OR IGNORE INTO notified(key,ts) VALUES(?,?)", (key, int(time.time())))
    return cur.rowcount == 1


def send(uid, title, body, url="/", tag=None):
    """Fire and forget: a slow push endpoint never holds up the watch's sync request."""
    threading.Thread(target=_send, args=(uid, title, body, url, tag), daemon=True).start()


def _send(uid, title, body, url, tag):
    from pywebpush import WebPushException, webpush
    payload = json.dumps({"title": title, "body": body, "url": url, "tag": tag or title})
    for row in db.q("SELECT endpoint, sub FROM push_subs WHERE user_id=?", (uid,)):
        try:
            webpush(json.loads(row["sub"]), payload, vapid_private_key=_key(), vapid_claims={"sub": CONTACT}, ttl=86400)
        except WebPushException as e:
            code = getattr(e.response, "status_code", None)
            if code in (404, 410):  # the phone dropped this subscription
                db.run("DELETE FROM push_subs WHERE endpoint=?", (row["endpoint"],))
            else:
                log.warning("push failed (%s): %s", code, e)
        except Exception as e:  # never let a push problem surface as a sync error
            log.warning("push failed: %s", e)
