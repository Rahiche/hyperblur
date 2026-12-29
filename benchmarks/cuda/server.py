import http.server
import json
import os
import subprocess
import socketserver

PORT = int(os.environ.get("PORT", "8080"))
VIDEO_PATH = "/app/hyperblur_gcp_gpu_demo.mp4"
LAST_RESULT = None


class BenchHandler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        global LAST_RESULT
        if self.path == "/health":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return

        if self.path == "/run":
            try:
                smi = subprocess.run(
                    ["nvidia-smi", "--query-gpu=name,driver_version,memory.total,clocks.max.sm,clocks.max.mem", "--format=csv,noheader"],
                    capture_output=True, text=True, timeout=15
                )
                proc = subprocess.run(
                    ["/app/hyperblur_cuda_bench"],
                    cwd="/app", capture_output=True, text=True, timeout=240
                )
                payload = {
                    "returncode": proc.returncode,
                    "nvidia_smi": smi.stdout.strip(),
                    "stdout": proc.stdout,
                    "stderr": proc.stderr,
                    "video_bytes": os.path.getsize(VIDEO_PATH) if os.path.exists(VIDEO_PATH) else 0,
                }
                LAST_RESULT = payload
                body = json.dumps(payload, indent=2).encode("utf-8")
                self.send_response(200 if proc.returncode == 0 else 500)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            except Exception as e:
                body = json.dumps({"error": str(e)}).encode("utf-8")
                self.send_response(500)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(body)
            return

        if self.path == "/video":
            if not os.path.exists(VIDEO_PATH):
                self.send_response(404)
                self.end_headers()
                self.wfile.write(b"video not generated yet; call /run first")
                return
            with open(VIDEO_PATH, "rb") as f:
                data = f.read()
            self.send_response(200)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return

        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"HyperBlur Cloud GPU Bench ready. Call /run then /video.")


if __name__ == "__main__":
    with socketserver.ThreadingTCPServer(("0.0.0.0", PORT), BenchHandler) as httpd:
        print(f"HyperBlur GPU Benchmark Server listening on :{PORT}", flush=True)
        httpd.serve_forever()
