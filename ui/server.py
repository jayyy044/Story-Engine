#!/usr/bin/env python3
"""Minimal local UI for story-engine.

Give it a folder, it runs `story <folder>` and shows the rendered slides.
Python stdlib only; never touches pixels.

    python3 ui/server.py            # then open http://127.0.0.1:8765
    STORY_BIN=/path/to/story python3 ui/server.py --port 9000
"""
import argparse
import json
import os
import re
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

UI_DIR = Path(__file__).resolve().parent
DEFAULT_BIN = UI_DIR.parent / "build" / "release" / "story"
OUT_NAME = re.compile(r"^[A-Za-z0-9_]+\.jpg$")
RUN_TIMEOUT_S = 600


class ApiError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def story_bin():
    return Path(os.environ.get("STORY_BIN", DEFAULT_BIN))


def check_folder(folder):
    if not isinstance(folder, str) or not os.path.isabs(folder):
        raise ApiError(400, "bad_folder", "Give the full path to a folder, starting with /.")
    path = Path(folder)
    if not path.is_dir():
        raise ApiError(404, "no_folder", f"There is no folder at {folder}.")
    return path


def parse_stats(stderr):
    """Last 'STATS k=v ...' line from a subcommand -> {k: int}."""
    for line in reversed(stderr.splitlines()):
        if line.startswith("STATS "):
            stats = {}
            for pair in line.split()[1:]:
                key, _, value = pair.partition("=")
                if value.lstrip("-").isdigit():
                    stats[key] = int(value)
            return stats
    return None


def list_outputs(folder):
    out = folder / ".story" / "out"
    if not out.is_dir():
        return []
    return [
        {"name": f.name, "mtime": f.stat().st_mtime}
        for f in sorted(out.iterdir())
        if OUT_NAME.match(f.name) and f.is_file()
    ]


def run_story(folder):
    binary = story_bin()
    if not binary.is_file():
        raise ApiError(
            409,
            "engine_missing",
            f"The engine isn't built yet (looked for {binary}). "
            "Build it with: cmake --preset release && cmake --build --preset release",
        )
    try:
        proc = subprocess.run(
            [str(binary), str(folder)],
            capture_output=True, text=True, timeout=RUN_TIMEOUT_S,
        )
        code, stdout, stderr = proc.returncode, proc.stdout, proc.stderr
    except subprocess.TimeoutExpired:
        code, stdout, stderr = -1, "", f"Stopped after {RUN_TIMEOUT_S} s."
    except OSError as e:
        code, stdout, stderr = -1, "", f"Couldn't start the engine: {e}"
    return {
        "code": code,
        "stdout": stdout[-4000:],
        "stderr": stderr[-4000:],
        "stats": parse_stats(stderr),
        "outputs": list_outputs(folder),
    }


def pick_folder():
    proc = subprocess.run(
        ["osascript", "-e", 'POSIX path of (choose folder with prompt "Choose a folder of photos from one event")'],
        capture_output=True, text=True, timeout=600,
    )
    if proc.returncode != 0:
        return {"cancelled": True}
    return {"path": proc.stdout.strip().rstrip("/") or "/"}


class Handler(BaseHTTPRequestHandler):
    server_version = "story-ui"

    # --- request guards -------------------------------------------------
    def _allowed_origins(self):
        port = self.server.server_address[1]
        return {f"127.0.0.1:{port}", f"localhost:{port}"}

    def _host_ok(self):
        return self.headers.get("Host", "") in self._allowed_origins()

    def _origin_ok(self):
        origin = self.headers.get("Origin")
        if origin is None:
            return True
        return urlparse(origin).netloc in self._allowed_origins()

    # --- responses ------------------------------------------------------
    def _send(self, status, body, content_type):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def _json(self, status, obj):
        self._send(status, json.dumps(obj).encode(), "application/json")

    def _error(self, e):
        self._json(e.status, {"error": e.code, "message": e.message})

    def log_message(self, fmt, *args):  # quiet
        pass

    # --- routes ---------------------------------------------------------
    def do_GET(self):
        if not self._host_ok():
            return self._error(ApiError(403, "bad_host", "Open the UI at 127.0.0.1 or localhost."))
        url = urlparse(self.path)
        try:
            if url.path == "/":
                return self._send(200, (UI_DIR / "index.html").read_bytes(), "text/html; charset=utf-8")
            if url.path == "/api/output":
                q = parse_qs(url.query)
                folder = check_folder(q.get("folder", [""])[0])
                name = q.get("name", [""])[0]
                if not OUT_NAME.match(name):
                    raise ApiError(400, "bad_name", "That isn't an output image name.")
                f = folder / ".story" / "out" / name
                if not f.is_file():
                    raise ApiError(404, "no_output", f"{name} hasn't been made yet.")
                return self._send(200, f.read_bytes(), "image/jpeg")
            raise ApiError(404, "not_found", "Nothing here.")
        except ApiError as e:
            self._error(e)

    def do_POST(self):
        if not self._host_ok():
            return self._error(ApiError(403, "bad_host", "Open the UI at 127.0.0.1 or localhost."))
        if not self._origin_ok():
            return self._error(ApiError(403, "bad_origin", "Requests must come from this page."))
        if self.headers.get("Content-Type", "").split(";")[0].strip() != "application/json":
            return self._error(ApiError(415, "bad_type", "Send JSON."))
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length > 64 * 1024:
                raise ApiError(413, "too_big", "Request too large.")
            try:
                body = json.loads(self.rfile.read(length) or b"{}")
            except ValueError:
                raise ApiError(400, "bad_json", "Request body isn't valid JSON.")
            if not isinstance(body, dict):
                raise ApiError(400, "bad_json", "Request body must be a JSON object.")
            if self.path == "/api/run":
                return self._json(200, run_story(check_folder(body.get("folder"))))
            if self.path == "/api/pick-folder":
                return self._json(200, pick_folder())
            raise ApiError(404, "not_found", "Nothing here.")
        except ApiError as e:
            self._error(e)


def make_server(port):
    return ThreadingHTTPServer(("127.0.0.1", port), Handler)


def main():
    ap = argparse.ArgumentParser(description="Minimal local UI for story-engine.")
    ap.add_argument("--port", type=int, default=8765)
    args = ap.parse_args()
    server = make_server(args.port)
    print(f"story UI on http://127.0.0.1:{args.port}  (engine: {story_bin()})")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
