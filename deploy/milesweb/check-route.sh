#!/usr/bin/env bash
# Verifies the running application's Gemini authorization and temporarily
# exposes only a random routing marker on HTTP, never the application.
set -euo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
c=(docker compose --env-file "$HOME/.config/ourclass/milesweb.env" -f deploy/milesweb/compose.yaml)
"${c[@]}" exec -T app node -e '
(async () => {
  try {
    const k = process.env.GOOGLE_API_KEY;
    if (!k) throw new Error("missing");
    const r = await fetch("https://generativelanguage.googleapis.com/v1beta/models?pageSize=1", {
      headers: {"x-goog-api-key": k},
      redirect: "error",
      signal: AbortSignal.timeout(20000)
    });
    console.log("Gemini authorization from VPS: HTTP " + r.status);
    if (!r.ok) process.exitCode = 1;
  } catch {
    console.log("Gemini authorization could not be confirmed from the VPS.");
    process.exitCode = 1;
  }
})();'
python3 -u - <<'PY'
import secrets, time
from http.server import HTTPServer, BaseHTTPRequestHandler
marker = secrets.token_hex(16)
body = ("OurClass VPS route check: " + marker + "\n").encode("ascii")
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/ourclass-route-check":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, fmt, *args):
        pass
try:
    server = HTTPServer(("0.0.0.0", 80), Handler)
except OSError as e:
    print("Cannot start temporary route check on port 80: " + str(e))
    raise SystemExit(1)
server.timeout = 1
print("Open in a new Windows browser tab: http://201.7.16.232/ourclass-route-check")
print("Expected public routing code: " + marker)
print("Only this harmless marker is exposed, for 15 minutes. Press Ctrl+C to stop.")
deadline = time.monotonic() + 900
try:
    while time.monotonic() < deadline:
        server.handle_request()
except KeyboardInterrupt:
    pass
finally:
    server.server_close()
    print("Route check stopped. OurClass remains private.")
PY
