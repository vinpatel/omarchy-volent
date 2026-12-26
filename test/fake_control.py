# A fake VOLENT Control for test/hosted.sh: the hosted API (sign-in, volaries,
# approvals, journal), the image API, and a stand-in for the public signed
# release under /release/, over HTTPS on localhost. Behaviour is
# switched by files in $T (mode, images). Every request's path and whether it
# carried a sign-in is logged to $T/requests.log.
import http.server, ssl, json, os, sys, time

T = os.environ["T"]; PORT = int(os.environ["PORT"])
BASE = f"https://localhost:{PORT}"
TOKEN = "tok_" + "a1b2c3d4" * 5
DIST = os.environ.get("DIST", "")
collects = {"n": 0}

def mode():
    try: return open(f"{T}/mode").read().strip()
    except OSError: return ""

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body=None, ctype="application/json", headers=()):
        data = b"" if body is None else (body if isinstance(body, bytes) else json.dumps(body).encode())
        self.send_response(code)
        for k, v in headers: self.send_header(k, v)
        self.send_header("content-type", ctype); self.send_header("content-length", str(len(data)))
        self.end_headers(); self.wfile.write(data)
    def handle_one(self, method):
        auth = self.headers.get("authorization", "")
        host = self.headers.get("host", "")
        with open(f"{T}/requests.log", "a") as f:
            f.write(f"{method} {host} {self.path} auth={'yes' if auth else 'no'} ua={self.headers.get('user-agent','')}\n")
        n = int(self.headers.get("content-length") or 0)
        if n: self.rfile.read(n)
        p = self.path; ok = auth == f"Bearer {TOKEN}"
        if p == "/api/login/start" and method == "POST":
            collects["n"] = 0
            return self.send(200, {"device_code": "dev-123", "user_code": "ABCD-EFGH",
                                   "verify_url": f"{BASE}/device/ABCD-EFGH", "interval": 1, "expires_in": 30})
        if p == "/api/login/collect":
            collects["n"] += 1
            if collects["n"] < 2: return self.send(202, {"status": "pending"})
            return self.send(200, {"status": "ok", "token": TOKEN, "expires_at": "2027-03-22T00:00:00Z",
                                   "email": "pat@example.com", "org": {"name": "Pat's org", "slug": "pat"}, "role": "owner"})
        if p.startswith("/release/"):
            # The public signed release (test/fallback.sh): PREVIEW names the image.
            rd = os.environ.get("RELEASE_DIST", DIST)
            name = p.rsplit("/", 1)[1]
            if not rd: return self.send(404, {"error": "no"})
            if name == "PREVIEW":
                b = [f for f in os.listdir(rd) if f.endswith(".manifest")][0][:-9]
                return self.send(200, (b + "\n").encode(), "text/plain")
            if os.path.isfile(f"{rd}/{name}"):
                return self.send(200, open(f"{rd}/{name}", "rb").read(), "application/octet-stream")
            return self.send(404, {"error": "no"})
        if p.startswith("/api/images/stable"):
            if mode() == "images_blocked": return self.send(403, {"error": "blocked", "code": "images_blocked"})
            if mode() == "img503": return self.send(503, {"error": "no published image yet"})
            if mode() == "img404": return self.send(404, {"error": "not found"})
            if mode() == "img500": return self.send(500, {"error": "boom"})
            if mode() == "nomanifest" and p == "/api/images/stable": return self.send(200, {"channel": "stable", "files": []})
            if p == "/api/images/stable":
                if DIST and mode() != "badsig":
                    b = [f for f in os.listdir(DIST) if f.endswith(".manifest")][0][:-9]
                    man = open(f"{DIST}/{b}.manifest").read(); sig = open(f"{DIST}/{b}.manifest.sig").read()
                    q = f"{b}.qcow2"; size = os.path.getsize(f"{DIST}/{q}")
                else:
                    man = "VOLENT-IMAGE/1\nversion=9.9.9\nraw_name=volent-9.9.9-x86_64.raw\n"; sig = "AAAA\n"
                    q = "volent-9.9.9-x86_64.qcow2"; size = 10
                return self.send(200, {"channel": "stable", "version": "x", "manifest": man, "signature": sig,
                                       "files": [{"name": q, "url": f"{BASE}/api/images/stable/files/{q}", "size": size}]})
            name = p.rsplit("/", 1)[1]
            return self.send(302, b"", headers=[("location", f"https://127.0.0.1:{PORT}/store/{name}")])
        if p.startswith("/store/"):
            name = p.rsplit("/", 1)[1]
            return self.send(200, open(f"{DIST}/{name}", "rb").read(), "application/octet-stream")
        if not p.startswith("/api/v1/"): return self.send(404, {"error": "no"})
        if not ok or mode() == "revoked": return self.send(401, {"error": "signed out", "code": "signed_out"})
        if mode() == "slow": time.sleep(2)
        if p == "/api/v1/me": return self.send(200, {"email": "pat@example.com", "org": {"name": "Pat's org"}})
        if p == "/api/v1/session" and method == "DELETE": return self.send(204)
        if p == "/api/v1/volaries":
            return self.send(200, {"items": [
                {"name": "alpha", "state": "running", "where": "hosted", "online": True, "approvals_waiting": 1,
                 "url": f"{BASE}/computers/alpha"},
                {"name": "beta", "state": "stopped", "where": "own_machine", "online": False, "approvals_waiting": 0,
                 "url": f"{BASE}/computers/beta"}]})
        if p.endswith("/approvals"):
            return self.send(200, {"items": [{"id": "pay:3", "agent": "pay", "step": 3, "artifact_sha256": "ab" * 32,
                                              "what": "send to api.stripe.com (tool charge)\x1b[31m"}]})
        if p.endswith("/agents"): return self.send(200, {"items": [{"name": "pay", "status": "waiting_approval"}]})
        if "/journal" in p:
            return self.send(200, {"items": [{"step": 3, "status": "waiting_approval", "at": 1766400000000,
                                              "meta": {"tool": "charge"}}]})
        if p == "/api/v1/machines/link": return self.send(200, {"token": "mtok_" + "z" * 40, "host": "acer"})
        return self.send(404, {"error": "no such thing"})
    def do_GET(self): self.handle_one("GET")
    def do_POST(self): self.handle_one("POST")
    def do_DELETE(self): self.handle_one("DELETE")

s = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), H)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(f"{T}/cert.pem", f"{T}/key.pem")
s.socket = c.wrap_socket(s.socket, server_side=True)
s.serve_forever()
