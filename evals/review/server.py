#!/usr/bin/env python3
"""Error-discovery review app for Assist eval runs (stdlib only).

    pe eval review            # renders before/after previews, prints the command below
    python3 evals/review/server.py evals/runs/<run>  [--port 8791]

Serves the page, the run's samples and previews, and saves your notes on every change to
<run>/error_discovery_data/{samples,annotations,patterns,suggestions}.json (git-ignored with the run).
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
RUN = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
PORT = int(sys.argv[sys.argv.index("--port") + 1]) if "--port" in sys.argv else 8791
if RUN is None or not (RUN / "traces.jsonl").exists():
    sys.exit("usage: server.py evals/runs/<run> [--port 8791]")
DATA = RUN / "error_discovery_data"
DATA.mkdir(exist_ok=True)
CASES = HERE.parent / "cases"


def load(name, default):
    p = DATA / f"{name}.json"
    return json.loads(p.read_text()) if p.exists() else default


def save(name, value):
    (DATA / f"{name}.json").write_text(json.dumps(value, indent=2, ensure_ascii=False))


def build_samples():
    """Every case of the run (the dataset is small), with its case definition and preview paths."""
    defs = {}
    for f in CASES.glob("*.jsonl"):
        for line in f.read_text().splitlines():
            if line.strip():
                c = json.loads(line)
                defs[c["id"]] = c
    out = []
    for line in (RUN / "traces.jsonl").read_text().splitlines():
        t = json.loads(line)
        d = defs.get(t["id"], {})
        img = RUN / "img" / f"{t['id']}-before.jpg"
        out.append({
            "id": t["id"], "suite": t["suite"], "tuple": t.get("tuple", ""), "passed": t["passed"],
            "photo": d.get("photo"), "turns": d.get("turns") or ([d["text"]] if "text" in d else []),
            "selection": d.get("selection"), "expect": d.get("expect"),
            "answer": t["answer"], "checks": t["checks"], "status": t["status"],
            "images": img.exists(),
        })
    return out


if not (DATA / "samples.json").exists():
    save("samples", build_samples())


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body, ctype="application/json"):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass

    def do_GET(self):
        p = self.path.split("?")[0]
        if p in ("/", "/index.html"):
            return self._send(200, (HERE / "index.html").read_bytes(), "text/html; charset=utf-8")
        if p.startswith("/img/"):
            f = (RUN / "img" / Path(p).name)
            return self._send(200, f.read_bytes(), "image/jpeg") if f.exists() else self._send(404, "{}")
        name = p.removeprefix("/api/")
        if name in ("samples", "annotations", "patterns", "suggestions"):
            return self._send(200, json.dumps(load(name, [] if name != "patterns" else {"modes": []})))
        self._send(404, "{}")

    def do_POST(self):
        name = self.path.removeprefix("/api/")
        if name not in ("samples", "annotations", "patterns", "suggestions"):
            return self._send(404, "{}")
        n = int(self.headers.get("Content-Length", 0))
        save(name, json.loads(self.rfile.read(n) or b"null"))
        self._send(200, "{}")


print(f"Review {RUN.name}: http://localhost:{PORT}  (notes saved in {DATA})")
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
