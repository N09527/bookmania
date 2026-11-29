#!/usr/bin/env python3
"""The test server of Bookmania's test extension (docs/extensions-and-sync/design.md, E-2 to E-4): an HTTPS server on
127.0.0.1 that serves the test repo (index.json and test.jar from build.sh) and the fixed test data that the extension
reads (BookmaniaTestSource.java): three works, their chapters, and generated page images; the third work is behind a
check like Cloudflare's (CHECKED). Nothing here is a real website. Each request is logged on stdout.

  server.py OUT CERT KEY [PORT]
    OUT        build.sh's folder (index.json, test.jar)
    CERT, KEY  the server's certificate and key (PEM), for 127.0.0.1
    PORT       default 8443
"""
import http.server
import os
import ssl
import struct
import sys
import urllib.parse
import zlib

BASE = "https://127.0.0.1:{port}"

# url, title, author, description, status (1 ongoing, 2 completed), chapter count
WORKS = [
    ("w1", "Bookmania Test One", "Test Author", "The first test work of Bookmania's test extension.", 1, 3),
    ("w2", "Bookmania Test Two", "Another Author", "The second test work.", 2, 2),
    ("w3", "Third Test Work", "Test Author", "A third work, found by searching for 'third'.", 2, 1),
]
PAGES = 3

# The third work is behind a check like Cloudflare's (E-2): its details, chapters and pages need the clearance cookie
# that the check page's script sets. Without it the answer is a 403 with Cloudflare's marks and a "Just a moment..."
# page, as Cloudflare's; the app shows it, takes the cookie, gives it to the extension host and asks again.
CHECKED = ("/manga/w3", "/chapters/w3", "/pages/w3-")
CLEARANCE = "cf_clearance=bookmania-test"
CHECK_PAGE = b"""<!DOCTYPE html><html><head><title>Just a moment...</title></head><body>
<p>Bookmania's test check (it only looks like Cloudflare's)</p>
<script>
document.cookie = "cf_clearance=bookmania-test; path=/; max-age=3600; secure";
setTimeout(function () { location.reload(); }, 500);
</script></body></html>"""


def png(width, height, rgb):
    """A plain PNG of one colour."""
    raw = b"".join(b"\x00" + bytes(rgb) * width for _ in range(height))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


class Handler(http.server.BaseHTTPRequestHandler):
    # Keep-alive, as clients expect (OkHttp and URLSession reuse connections; with HTTP/1.0 every reuse fails once).
    protocol_version = "HTTP/1.1"
    out = "."
    base = ""

    def log_message(self, fmt, *args):
        sys.stdout.write("%s %s\n" % (self.command, self.path))
        sys.stdout.flush()

    def send(self, status, body, kind="text/plain; charset=utf-8"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def text(self, lines):
        self.send(200, ("\n".join(lines) + "\n").encode())

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(url.query)
        path = url.path
        page = int(query.get("page", ["1"])[0] or 1)
        if path.startswith(CHECKED):
            if CLEARANCE not in (self.headers.get("Cookie") or ""):
                sys.stdout.write("check %s (no clearance cookie)\n" % path)
                sys.stdout.flush()
                # (send_response_only: no Server header of the Python server's own besides Cloudflare's.)
                self.send_response_only(403)
                self.send_header("Server", "cloudflare")
                self.send_header("cf-mitigated", "challenge")
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(CHECK_PAGE)))
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(CHECK_PAGE)
                return
            sys.stdout.write("cleared %s\n" % path)
            sys.stdout.flush()
        if path in ("/index.json", "/test.jar"):
            name = path.lstrip("/")
            with open(os.path.join(self.out, name), "rb") as f:
                return self.send(200, f.read(), "application/json" if name.endswith(".json") else "application/java-archive")
        if path == "/popular":
            # Two pages: the first two works, then the third.
            works = WORKS[:2] if page == 1 else WORKS[2:]
            lines = ["%s\t%s\t%s/cover/%s.png" % (w[0], w[1], self.base, w[0]) for w in works]
            return self.text(lines + (["next"] if page == 1 else []))
        if path == "/search":
            q = query.get("q", [""])[0].lower()
            works = [w for w in WORKS if q in w[1].lower()]
            return self.text(["%s\t%s\t%s/cover/%s.png" % (w[0], w[1], self.base, w[0]) for w in works])
        if path.startswith("/manga/"):
            work = next((w for w in WORKS if w[0] == path.split("/")[2]), None)
            if work:
                return self.text(["%s\t%s\t%s\t%d" % (work[1], work[2], work[3], work[4])])
        if path.startswith("/chapters/"):
            work = next((w for w in WORKS if w[0] == path.split("/")[2]), None)
            if work:
                # Newest first, as sources list them; dates one day apart (milliseconds).
                return self.text(["%s-c%d\tChapter %d\t%d\t%d" % (work[0], n, n, n, 1_700_000_000_000 + n * 86_400_000)
                                  for n in range(work[5], 0, -1)])
        if path.startswith("/pages/"):
            chapter = path.split("/")[2]
            return self.text(["%s/image/%s-p%d.png" % (self.base, chapter, n) for n in range(1, PAGES + 1)])
        if path.startswith("/image/") or path.startswith("/cover/"):
            seed = zlib.crc32(path.encode())
            return self.send(200, png(80, 120, (seed & 0xFF, (seed >> 8) & 0xFF, (seed >> 16) & 0xFF)), "image/png")
        self.send(404, b"not found\n")


def main():
    out, cert, key = sys.argv[1], sys.argv[2], sys.argv[3]
    port = int(sys.argv[4]) if len(sys.argv) > 4 else 8443
    Handler.out = out
    Handler.base = BASE.format(port=port)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert, key)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    print("test server on %s" % Handler.base, flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
