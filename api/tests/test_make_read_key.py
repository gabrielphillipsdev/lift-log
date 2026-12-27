"""The script Gabe runs, against a real server, with a stand-in for docker."""
import os
import socket
import stat
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

import pytest

API = Path(__file__).resolve().parents[1]
SCRIPT = API.parent / "deploy" / "make-read-key.sh"


@pytest.fixture
def box(tmp_path):
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    env = {**os.environ, "LIFTLOG_DB": str(tmp_path / "t.db"), "PYTHONPATH": str(API)}
    subprocess.run([sys.executable, "-m", "app.admin", "add-user", "gabe"], cwd=API, env=env, check=True, capture_output=True)
    (tmp_path / "etc").mkdir()
    (tmp_path / "bin").mkdir()
    d = tmp_path / "bin" / "docker"
    d.write_text('#!/bin/bash\necho "$*" >> %s/args\nwhile [ "$1" != python ]; do shift; done; shift\nexec %s "$@"\n' % (tmp_path, sys.executable))
    d.chmod(0o755)
    srv = subprocess.Popen([sys.executable, "-m", "uvicorn", "app.main:app", "--port", str(port)], cwd=API, env=env, stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    url = "http://127.0.0.1:%d" % port
    for _ in range(100):
        try:
            urllib.request.urlopen(url + "/healthz")
            break
        except OSError:
            time.sleep(.2)
    yield tmp_path, url, {**env, "PATH": "%s:%s" % (d.parent, env["PATH"]), "ARC_ETC": str(tmp_path / "etc"), "ARC_LIFTLOG": url}
    srv.terminate()
    srv.wait()


def code(url, key, m="GET"):
    try:
        return urllib.request.urlopen(urllib.request.Request(url, method=m, headers={"Authorization": "Bearer " + key})).status
    except urllib.error.HTTPError as e:
        return e.code


@pytest.mark.skipif(os.name != "posix" or os.geteuid() != 0, reason="the script wants root")
def test_script(box):
    tmp, url, env = box
    f = tmp / "etc" / "liftlog.token"
    r = subprocess.run(["bash", SCRIPT], env=env, cwd=API, capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    key = f.read_text()
    st = f.stat()
    assert (st.st_uid, stat.S_IMODE(st.st_mode)) == (1099, 0o400)
    assert key not in r.stdout + r.stderr + (tmp / "args").read_text()
    assert code(url + "/api/sets", key) == 200 and code(url + "/api/sync", key, "POST") == 403
    # again: a new key, the old one is dead
    assert subprocess.run(["bash", SCRIPT], env=env, cwd=API, capture_output=True).returncode == 0
    assert f.read_text() != key and code(url + "/api/sets", key) == 401
    # it fails: the file stays, no key is left open, nothing is left lying about
    now = f.read_text()
    assert subprocess.run(["bash", SCRIPT, "nobody"], env=env, cwd=API, capture_output=True).returncode == 1
    assert f.read_text() == now and code(url + "/api/sets", now) == 200 and [p.name for p in (tmp / "etc").iterdir()] == ["liftlog.token"]
    r = subprocess.run(["bash", SCRIPT], env={**env, "ARC_LIFTLOG": "http://127.0.0.1:9"}, cwd=API, capture_output=True, text=True)
    assert r.returncode == 1 and "taken away" in r.stderr and code(url + "/api/sets", now) == 401
