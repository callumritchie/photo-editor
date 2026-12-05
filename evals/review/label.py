#!/usr/bin/env python3
"""Label the judge items by hand (stdlib only).

    pe eval judge items               # builds evals/judges/<judge>/items.jsonl and the images
    python3 evals/review/label.py     # then open http://localhost:8792

Shows one item at a time, as the judge will see it. Each Pass / Fail / Unsure is saved at once to
evals/judges/<judge>/labels.json. The page never shows the judge's answer or which items are
deliberate fails, so the labels stay blind.
"""
import json
import sys
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
JUDGES_DIR = HERE.parent / "judges"
PORT = int(sys.argv[sys.argv.index("--port") + 1]) if "--port" in sys.argv else 8792
JUDGES = ["match", "pins", "coach"]
HIDDEN = {"synthetic", "source", "case", "photo"}  # never sent to the page

if not (JUDGES_DIR / "match" / "items.jsonl").exists():
    sys.exit("no items yet: run `pe eval judge items` first")


def items(judge):
    path = JUDGES_DIR / judge / "items.jsonl"
    rows = [json.loads(l) for l in path.read_text().splitlines() if l.strip()]
    return [{k: v for k, v in r.items() if k not in HIDDEN} for r in rows]


def labels(judge):
    p = JUDGES_DIR / judge / "labels.json"
    return json.loads(p.read_text()) if p.exists() else {}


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
            return self._send(200, (HERE / "label.html").read_bytes(), "text/html; charset=utf-8")
        if p.startswith("/img/"):
            f = JUDGES_DIR / "img" / Path(p).name
            return self._send(200, f.read_bytes(), "image/jpeg") if f.is_file() else self._send(404, "{}")
        if p == "/api/data":
            return self._send(200, json.dumps({
                j: {"items": items(j), "labels": labels(j),
                    "split": (JUDGES_DIR / j / "splits.json").exists()} for j in JUDGES
            }))
        self._send(404, "{}")

    def do_POST(self):
        p = self.path.split("?")[0]
        judge = p.removeprefix("/api/labels/")
        if judge not in JUDGES:
            return self._send(404, "{}")
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        item_id, label = body.get("id"), body.get("label")
        valid = {i["id"] for i in items(judge)}
        if item_id not in valid or label not in ("pass", "fail", "skip", None):
            return self._send(400, '{"error": "bad label"}')
        current = labels(judge)
        if label is None:
            current.pop(item_id, None)
        else:
            current[item_id] = {"label": label, "reason": (body.get("reason") or "").strip(),
                                "at": datetime.now(timezone.utc).isoformat(timespec="seconds")}
        out = JUDGES_DIR / judge / "labels.json"
        out.write_text(json.dumps(dict(sorted(current.items())), indent=1, ensure_ascii=False) + "\n")
        self._send(200, json.dumps({"ok": True, "count": len(current)}))


if __name__ == "__main__":
    print(f"labelling at http://localhost:{PORT}  (labels in {JUDGES_DIR}/<judge>/labels.json)")
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
