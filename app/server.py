"""Tiny web app that shows exactly which build is running. Standard library only."""

import html
import json
import os
from datetime import UTC, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

COLOURS = {"dev": "#e46c00", "prod": "#0a7d3b"}
STARTED_AT = datetime.now(UTC).isoformat(timespec="seconds")


def build_info() -> dict[str, str]:
    # GIT_SHA is baked into the image at build time; APP_VERSION and APP_ENV come from the deploy.
    return {
        "version": os.environ.get("APP_VERSION", "local"),
        "environment": os.environ.get("APP_ENV", "local"),
        "git_sha": os.environ.get("GIT_SHA", "unknown"),
        "started_at": STARTED_AT,  # changes on every rollout
    }


def render_page(info: dict[str, str]) -> str:
    esc = {k: html.escape(v) for k, v in info.items()}
    colour = COLOURS.get(info["environment"], "#555")
    return f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>tbd-app {esc["version"]}</title>
<style>body{{margin:0;font:18px/1.5 system-ui,sans-serif}}header{{background:{colour};color:#fff;padding:32px 5vw}}
h1{{margin:0;font-size:44px}}main{{padding:24px 5vw}}code{{font-size:16px}}</style></head><body>
<header><p>Environment: <strong>{esc["environment"]}</strong></p><h1>Version {esc["version"]}</h1></header>
<main><p>Commit <code>{esc["git_sha"]}</code></p><p>Running since {esc["started_at"]}</p><p>JSON: <a href="/version">/version</a></p></main>
</body></html>"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        if self.path == "/version":
            self._send(200, "application/json", json.dumps(build_info()))
        elif self.path == "/healthz":
            self._send(200, "text/plain", "ok")
        elif self.path == "/":
            self._send(200, "text/html; charset=utf-8", render_page(build_info()))
        else:
            self._send(404, "text/plain", "not found")

    def _send(self, status: int, ctype: str, body: str) -> None:
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def main() -> None:
    port = int(os.environ.get("PORT", "8080"))
    print(f"serving {build_info()} on :{port}", flush=True)
    ThreadingHTTPServer(("", port), Handler).serve_forever()


if __name__ == "__main__":
    main()
