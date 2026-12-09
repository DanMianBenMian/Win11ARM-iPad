#!/usr/bin/env python3
"""Tiny HTTP server the guest calls when unattended install + debloat finished."""
import http.server
import pathlib
import sys

MARKER = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "done.marker")


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/done"):
            MARKER.write_text("done\n", encoding="utf-8")
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, fmt, *args):
        pass


http.server.ThreadingHTTPServer(("0.0.0.0", 8000), Handler).serve_forever()
