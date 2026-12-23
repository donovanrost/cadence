"""Minimal console API client for the AU1 harness: sign in once, GET with timing and the dev cost header."""
import http.cookiejar, json, os, re, time, urllib.request, urllib.error

BASE = os.environ.get("BASE_URL", "http://127.0.0.1:11010")


class Client:
    def __init__(self, email, password, base=BASE, admin_mode=False):
        """`admin_mode=True` (the environment administrator) then takes the audited admin-mode
        step-up with the same password: sign-in never turns admin mode on (#1290)."""
        self.base = base
        self.jar = http.cookiejar.CookieJar()
        self.op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(self.jar))
        html = self.op.open(base + "/console/sign-in").read().decode()
        self.csrf = re.search(r'name="csrf-token"[^>]+content="([^"]+)"', html).group(1)
        status, _, _, _ = self.post("/api/v1/auth/sign-in", {"email": email, "password": password})
        if status != 200:
            raise RuntimeError(f"sign-in failed: HTTP {status}")
        # Sign-in renews the session, and with it the CSRF token.
        self.csrf = self._session()["csrf_token"]
        if admin_mode:
            status, _, _, _ = self.post("/api/v1/session/admin-mode", {"password": password})
            if status != 200 or self._session()["admin_mode"] is not True:
                raise RuntimeError(f"admin-mode step-up failed: HTTP {status}")

    def _session(self):
        status, body, _, _ = self.get("/api/v1/session")
        if status != 200:
            raise RuntimeError(f"GET /api/v1/session: HTTP {status}")
        return json.loads(body)["data"]

    def _do(self, req):
        t0 = time.perf_counter()
        try:
            r = self.op.open(req, timeout=60)
            status, body, headers = r.status, r.read(), r.headers
        except urllib.error.HTTPError as e:
            status, body, headers = e.code, e.read(), e.headers
        ms = (time.perf_counter() - t0) * 1000
        return status, body, headers, ms

    def post(self, path, data):
        req = urllib.request.Request(
            self.base + path, data=json.dumps(data).encode(), method="POST",
            headers={"content-type": "application/json", "accept": "application/json", "x-csrf-token": self.csrf})
        return self._do(req)

    def get(self, path):
        req = urllib.request.Request(self.base + path, headers={"accept": "application/json"})
        return self._do(req)


def cost(headers):
    """Parse `x-cadence-db: queries=..; db_ms=..; queue_ms=..; wall_ms=..; rows=..; repeated=..`."""
    raw = headers.get("x-cadence-db") or ""
    out = {}
    for part in raw.split(";"):
        if "=" in part:
            k, v = part.strip().split("=", 1)
            try:
                out[k] = float(v)
            except ValueError:
                pass
    return out
