"""Chrome timing uses a fresh temporary profile and its normal wall clock."""

import json
import os
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from setup import DATA, HERE, OUT

chrome = os.environ.get(
    "CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
)
print(subprocess.check_output([chrome, "--version"], text=True))
files = {"/": HERE / "web.html"}
files.update({"/fixtures/" + p.name: p for p in (OUT / "fixtures").glob("*.png")})
done = threading.Event()
result = []


class Serve(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in files:
            return self.send_error(404)
        blob = files[self.path].read_bytes()
        self.send_response(200)
        self.send_header(
            "Content-Type", "text/html" if self.path == "/" else "image/png"
        )
        self.send_header("Content-Length", str(len(blob)))
        self.end_headers()
        self.wfile.write(blob)

    def do_POST(self):
        if self.path != "/result" or self.headers.get("Origin") != url:
            return self.send_error(403)
        result.append(
            json.loads(
                self.rfile.read(min(100000, int(self.headers["Content-Length"])))
            )
        )
        self.send_response(204)
        self.end_headers()
        done.set()


with (
    ThreadingHTTPServer(("127.0.0.1", 0), Serve) as server,
    tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile,
):
    url = f"http://127.0.0.1:{server.server_port}"
    threading.Thread(target=server.serve_forever, daemon=True).start()
    browser = subprocess.Popen(
        [
            chrome,
            "--headless",
            "--no-first-run",
            "--no-default-browser-check",
            "--user-data-dir=" + profile,
            url,
        ]
    )
    try:
        if not done.wait(120):
            raise TimeoutError("No replay result from Chrome")
        if not isinstance(result[0], list) or len(result[0]) != 8:
            raise ValueError(str(result[0])[:180])
        (DATA / "mac-chrome.json").write_text(json.dumps(result[0]) + "\n")
    finally:
        browser.terminate()
        browser.wait(timeout=15)
        server.shutdown()
