#!/usr/bin/env python3
"""Serve a Tests/*Pages folder for the e2e suites, with nothing cacheable.

    python3 -I scripts/serve-test-pages.py Tests/HangPages 8791

Like `python3 -m http.server --bind :: PORT` (IPv4 and IPv6, so `localhost`
reaches it too), but on loopback only, and every response says
`Cache-Control: no-store` and carries no Last-Modified. Several suites share
ports (8791: hang, bookmark, private); with plain http.server, WebKit's disk
cache kept one suite's pages and the server answered its If-Modified-Since
with 304, so the next suite on that port got the wrong index.html or
other.html. Only 127.0.0.1 and ::1 are bound, never the network
(http.server's `--bind ::` listens on every interface). A POST to any path
answers with a page counting the POSTs that reached that path.
"""
import errno
import functools
import html
import http.server
import socket
import sys
import threading

POSTS = {}
POSTS_LOCK = threading.Lock()


class NoStoreHandler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def send_header(self, keyword, value):
        # No validators: nothing for a cache to revalidate with.
        if keyword.lower() in ("last-modified", "etag"):
            return
        super().send_header(keyword, value)

    def send_head(self):
        # Never 304: an entry WebKit cached from an older server (with
        # Last-Modified) is revalidated with If-Modified-Since, and a 304
        # would hand another suite's page back. Always send the file.
        for h in ("If-Modified-Since", "If-None-Match"):
            del self.headers[h]
        return super().send_head()

    def do_POST(self):
        # A form result page that says how many POSTs reached this path, so
        # a suite can see whether a form was sent again (--form-test).
        length = min(int(self.headers.get("Content-Length") or 0), 65536)
        self.rfile.read(length)
        path = self.path.split("?", 1)[0]
        with POSTS_LOCK:
            POSTS[path] = POSTS.get(path, 0) + 1
            n = POSTS[path]
        body = (f"<!doctype html><title>Form result</title>"
                f"<p>POST <span id=n>{n}</span> to {html.escape(path)}</p>"
                f"<p><a id=other href=/other.html>Other page</a></p>").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class V6Server(http.server.ThreadingHTTPServer):
    address_family = socket.AF_INET6


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: serve-test-pages.py DIR PORT")
    directory, port = sys.argv[1], int(sys.argv[2])
    handler = functools.partial(NoStoreHandler, directory=directory)
    # One listener per loopback address: 127.0.0.1 for the suites' URLs,
    # ::1 for `localhost` (the media test's second site).
    servers = [http.server.ThreadingHTTPServer(("127.0.0.1", port), handler)]
    bound = ["127.0.0.1"]
    try:
        servers.append(V6Server(("::1", port), handler))
        bound.append("::1")
    except OSError as e:
        # Only a machine without IPv6 loopback is fine; a port in use is not
        # (another server would answer `localhost`).
        if e.errno not in (errno.EADDRNOTAVAIL, errno.EAFNOSUPPORT):
            raise
    for s in servers[1:]:
        threading.Thread(target=s.serve_forever, daemon=True).start()
    print(f"serving {directory} on {' and '.join(bound)} port {port} (no-store)", flush=True)
    servers[0].serve_forever()


if __name__ == "__main__":
    main()
