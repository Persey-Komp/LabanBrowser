#!/usr/bin/env python3
"""HTTPS helper for Browser.HC: the VM asks in plain HTTP, this fetches the page."""
import http.client, http.server, sys
from urllib.parse import urljoin, urlsplit

LIMIT = 1024 * 1024

def bare(url):
    return url.split("://", 1)[1]

def fetch(url):
    for _ in range(8):
        u = urlsplit(url)
        if u.scheme not in ("http", "https"):
            raise ValueError("unsupported address")
        cls = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
        conn = cls(u.netloc, timeout=15)
        try:
            path = (u.path or "/") + ("?" + u.query if u.query else "")
            conn.request("GET", path, headers={"User-Agent": "ShrineBrowser/1.0",
                                               "Accept-Encoding": "identity"})
            r = conn.getresponse()
            loc = r.getheader("Location")
            if 300 <= r.status < 400 and loc:
                new = urljoin(url, loc)
                if bare(new) == bare(url):   # only http <-> https changed
                    url = new
                    continue
                return r.status, {"Location": new}, b""
            kind = r.getheader("Content-Type", "text/html")
            return r.status, {"Content-Type": kind}, r.read(LIMIT)
        finally:
            conn.close()
    raise ValueError("too many redirects")

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        try:
            status, headers, body = fetch(self.path)
        except Exception as e:
            status, headers = 502, {"Content-Type": "text/plain"}
            body = f"Proxy error: {e}".encode()
        self.send_response(status)
        for k, v in headers.items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

if __name__ == "__main__":
    host = sys.argv[1] if len(sys.argv) > 1 else "192.168.122.1"
    print(f"Proxy on {host}:8080 (Ctrl+C to stop)")
    http.server.ThreadingHTTPServer((host, 8080), Handler).serve_forever()
