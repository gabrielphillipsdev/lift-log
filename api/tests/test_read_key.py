"""The read-only key: three questions, and no for everything else, also for routes that do not exist yet."""
import re

import pytest
from conftest import FULL, READ, add_set, head
from fastapi import Depends
from fastapi.routing import APIRoute

from app import admin, db, main

OPEN = {("GET", "/healthz"), ("GET", "/"), ("GET", "/sw.js")}                       # no key at all: health and the app's own files
READS = {("GET", "/api/sets"), ("GET", "/api/program"), ("GET", "/api/watch/bootstrap")}   # what the TV's gym page asks
ROUTES = sorted((m, r.path) for r in main.app.routes if isinstance(r, APIRoute) for m in r.methods)
TABLES = ("users", "exercises", "sets", "sessions", "waits", "water", "bodyweight", "daily", "food", "push_subs", "dup_ok", "client_errors")


def everything():
    return {t: db.q("SELECT * FROM " + t) for t in TABLES}


@pytest.fixture
def ro(api):
    add_set("x", "2026-12-10", 70, 7)
    admin.set_read_key("tester", READ)
    return api


def ask(api, m, path, h):
    return api.request(m, re.sub(r"{\w+}", "x", path), headers=h, json={} if m != "GET" else None)


def test_the_list_of_routes_is_whole():
    assert READS | OPEN <= set(ROUTES) and len(ROUTES) > 20


@pytest.mark.parametrize("m,path", [r for r in ROUTES if r not in OPEN])
def test_every_route(ro, m, path):
    before = everything()
    assert ask(ro, m, path, {}).status_code == 401
    assert ask(ro, m, path, head("wrong-key-wrong-key-wrong-key")).status_code == 401
    assert ask(ro, m, path, head(READ)).status_code == (200 if (m, path) in READS else 403)
    assert everything() == before


@pytest.mark.parametrize("path", sorted(p for _, p in READS))
@pytest.mark.parametrize("m", ["POST", "PUT", "PATCH", "DELETE"])
def test_no_writing_on_the_same_paths(ro, m, path):
    before = everything()
    assert ask(ro, m, path, head(READ)).status_code in (403, 405)
    assert everything() == before


def test_a_new_route_is_refused_by_itself(ro):
    n = len(main.app.router.routes)
    try:
        main.app.add_api_route("/api/new", lambda u=Depends(main.user): {"ok": True}, methods=["GET", "POST"])
        main.app.add_api_route("/api/slip", lambda u=Depends(main.reader): {"ok": True}, methods=["POST"])   # even with the wrong guard
        main.app.router.routes.insert(0, main.app.router.routes.pop())
        main.app.router.routes.insert(0, main.app.router.routes.pop())
        assert [ask(ro, m, "/api/new", head(READ)).status_code for m in ("GET", "POST")] == [403, 403]
        assert ask(ro, "POST", "/api/slip", head(READ)).status_code == 403
        assert ask(ro, "POST", "/api/new", head(FULL)).status_code == 200
    finally:
        del main.app.router.routes[:len(main.app.router.routes) - n]


def test_same_answer_as_the_full_key(ro):
    for _, p in READS:
        a, b = (ro.get(p, headers=head(k)).json() for k in (FULL, READ))
        [x.pop("ts", None) for x in (a, b) if isinstance(x, dict)]
        assert a == b


@pytest.mark.parametrize("stored", [None, "", main.hash_token("")])
def test_no_read_key_means_off(api, stored):
    db.run("UPDATE users SET ro_token_hash=?", (stored,))
    for h in ({}, {"Authorization": ""}, {"Authorization": "Bearer"}, {"Authorization": "Bearer "}, head(READ), head("None"), head("é")):
        h = {k: v.encode("latin-1") for k, v in h.items()}
        assert api.get("/api/sets", headers=h).status_code == 401
    assert api.get("/api/sets", headers=head(FULL)).status_code == 200


def test_only_the_hash_is_kept_and_it_can_be_taken_away(ro, capsys):
    assert READ not in str(everything()) and db.one("SELECT ro_token_hash AS h FROM users")["h"] == main.hash_token(READ)
    admin.read_key_off("tester")
    assert ro.get("/api/sets", headers=head(READ)).status_code == 401
    assert READ not in capsys.readouterr().out


@pytest.mark.parametrize("bad", ["", "short", "has a space in the middle of it", "x" * 201, FULL])
def test_a_bad_key_is_not_taken(api, bad):
    with pytest.raises(SystemExit):
        admin.set_read_key("tester", bad)
    assert db.one("SELECT ro_token_hash AS h FROM users")["h"] is None


def test_unknown_user(api):
    with pytest.raises(SystemExit):
        admin.set_read_key("nobody", READ)


def test_compare_takes_the_same_time():
    import inspect
    assert "compare_digest" in inspect.getsource(main.read_only_user)
