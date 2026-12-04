"""Checks for ui/server.py. Run: python3 -m unittest ui/test_server.py"""
import http.client
import json
import os
import stat
import sys
import tempfile
import threading
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import server  # noqa: E402

# Fake engine `story <folder>`: records its args, writes one slide, prints a STATS line.
FAKE_ENGINE = """#!/bin/sh
echo "$@" >> "$1/.story_calls"
if [ -f "$1/FAIL" ]; then echo "no usable photos"; exit 2; fi
mkdir -p "$1/.story/out"
printf 'jpg' > "$1/.story/out/slide_01.jpg"
echo "STATS maxrss=2097152 peak_heap=1024 allocs=3 arena_hw=0 wall_ms=150" >&2
"""


class ServerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = server.make_server(0)
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.folder = Path(self.tmp.name) / "photos"
        self.folder.mkdir()
        engine = Path(self.tmp.name) / "story"
        engine.write_text(FAKE_ENGINE)
        engine.chmod(engine.stat().st_mode | stat.S_IEXEC)
        os.environ["STORY_BIN"] = str(engine)

    def tearDown(self):
        os.environ.pop("STORY_BIN", None)
        self.tmp.cleanup()

    def request(self, method, path, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        h = {"Host": f"127.0.0.1:{self.port}"}
        if body is not None:
            h["Content-Type"] = "application/json"
        h.update(headers or {})
        conn.request(method, path, body=json.dumps(body) if body is not None else None, headers=h)
        res = conn.getresponse()
        data = res.read()
        conn.close()
        return res.status, data

    def test_index_served(self):
        status, data = self.request("GET", "/")
        self.assertEqual(status, 200)
        self.assertIn(b"Make stories", data)

    def test_run_calls_story_with_folder_and_parses_stats(self):
        status, data = self.request("POST", "/api/run", {"folder": str(self.folder)})
        self.assertEqual(status, 200)
        out = json.loads(data)
        self.assertEqual(out["code"], 0)
        self.assertEqual(out["stats"]["maxrss"], 2097152)
        self.assertEqual([o["name"] for o in out["outputs"]], ["slide_01.jpg"])
        calls = (self.folder / ".story_calls").read_text().splitlines()
        self.assertEqual(calls, [str(self.folder)])

    def test_run_reports_engine_failure(self):
        (self.folder / "FAIL").write_text("")
        out = json.loads(self.request("POST", "/api/run", {"folder": str(self.folder)})[1])
        self.assertEqual(out["code"], 2)
        self.assertIn("no usable photos", out["stdout"])
        self.assertEqual(out["outputs"], [])

    def test_engine_missing(self):
        os.environ["STORY_BIN"] = "/nonexistent/story"
        status, data = self.request("POST", "/api/run", {"folder": str(self.folder)})
        self.assertEqual(status, 409)
        self.assertEqual(json.loads(data)["error"], "engine_missing")

    def test_bad_folders(self):
        self.assertEqual(self.request("POST", "/api/run", {"folder": "relative/path"})[0], 400)
        self.assertEqual(self.request("POST", "/api/run", {"folder": "/no/such/folder"})[0], 404)
        self.assertEqual(self.request("POST", "/api/run", {"folder": 5})[0], 400)

    def test_output_only_serves_out_jpgs(self):
        self.request("POST", "/api/run", {"folder": str(self.folder)})
        q = f"/api/output?folder={self.folder}&name="
        self.assertEqual(self.request("GET", q + "slide_01.jpg")[0], 200)
        self.assertEqual(self.request("GET", q + "../plan.json")[0], 400)
        self.assertEqual(self.request("GET", q + "..%2F..%2Fsecret.jpg")[0], 400)
        self.assertEqual(self.request("GET", q + "missing.jpg")[0], 404)

    def test_foreign_host_and_origin_rejected(self):
        self.assertEqual(self.request("GET", "/", headers={"Host": "evil.example"})[0], 403)
        status, _ = self.request("POST", "/api/run", {"folder": str(self.folder)},
                                 headers={"Origin": "http://evil.example"})
        self.assertEqual(status, 403)

    def test_post_requires_json(self):
        status, _ = self.request("POST", "/api/run", headers={"Content-Type": "text/plain"})
        self.assertEqual(status, 415)
        status, _ = self.request("POST", "/api/run", body="not an object")
        self.assertEqual(status, 400)

    def test_parse_stats_ignores_noise(self):
        self.assertIsNone(server.parse_stats("hello\nworld"))
        self.assertEqual(server.parse_stats("STATS a=1 b=x\nmore")["a"], 1)


if __name__ == "__main__":
    unittest.main()
