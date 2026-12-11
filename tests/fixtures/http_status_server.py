"""Loopback-only HTTP(S) fixture for tests/social/t_http_request.nim.

Prints the plain port on the first stdout line and, with
`--tls <cert> <key>`, `tls <port>` on the second. Exits when stdin closes
or after 60 seconds. Binds 127.0.0.1 only; no network beyond loopback.
"""
import json
import ssl
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STATE = {"target": 0}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, *a):
        pass

    def _reply(self, code, body=b"", headers=()):
        self.send_response(code)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(n) if n else b""

    def _route(self):
        body = self._body()
        path = self.path
        if self.command == "PUT" and path == "/resume":
            return self._reply(308, b"", [("Range", "bytes=0-99")])
        if self.command == "GET" and path == "/redirect":
            return self._reply(302, b"", [("Location", "/target")])
        if self.command == "GET" and path == "/target":
            STATE["target"] += 1
            return self._reply(200, b"target")
        if path == "/echo":
            out = {
                "headers": {k.lower(): v for k, v in self.headers.items()},
                "bodyLength": len(body),
            }
            return self._reply(200, json.dumps(out).encode(),
                               [("Content-Type", "application/json")])
        if self.command == "GET" and path == "/count":
            return self._reply(200, json.dumps(STATE).encode())
        return self._reply(404, b"not found")

    do_GET = do_PUT = do_POST = do_DELETE = _route


class TlsServer(ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        pass  # client rejecting the self-signed cert is expected


def main():
    args = sys.argv[1:]
    plain = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    plain.daemon_threads = True
    print(plain.server_address[1], flush=True)
    servers = [plain]
    if args and args[0] == "--tls":
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(args[1], args[2])
        tls = TlsServer(("127.0.0.1", 0), Handler)
        tls.daemon_threads = True
        tls.socket = ctx.wrap_socket(tls.socket, server_side=True)
        print("tls " + str(tls.server_address[1]), flush=True)
        servers.append(tls)
    for s in servers:
        threading.Thread(target=s.serve_forever, daemon=True).start()

    def watch_stdin():
        try:
            sys.stdin.read()
        finally:
            import os
            os._exit(0)

    threading.Thread(target=watch_stdin, daemon=True).start()
    time.sleep(60)


if __name__ == "__main__":
    main()
