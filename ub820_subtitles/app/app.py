"""UB820 Subtitles: search OpenSubtitles and put the chosen subtitle on the USB stick in the
player (folder ub820/) over SSH with ufsput. Runs behind Home Assistant ingress."""
import base64
import json
import os
import re
import shlex
import socket
import subprocess
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

APP = os.path.dirname(os.path.abspath(__file__))
DATA = "/data"
SSH_DIR = os.path.join(DATA, "ssh")
KEY = os.path.join(SSH_DIR, "id_ed25519")
KNOWN = os.path.join(SSH_DIR, "known_hosts")
UFSPUT = os.path.join(APP, "ufsput")
UA = "UB820SubtitleInbox v0.2.0"
API = "https://api.opensubtitles.com/api/v1"
INGRESS_PEER = "172.30.32.2"   # Home Assistant's ingress gateway
MAX_BYTES = 1024 * 1024
LOCK = threading.Lock()        # one transfer to the player at a time


def options():
    try:
        with open(os.path.join(DATA, "options.json"), encoding="utf-8") as f:
            o = json.load(f)
    except OSError:
        o = {}
    o.setdefault("player_port", 2222)
    o.setdefault("languages", "nl,en")
    return o


# ---------- SSH key ----------
def ensure_key():
    os.makedirs(SSH_DIR, mode=0o700, exist_ok=True)
    if not os.path.exists(KEY):
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "ha-ub820-subtitles", "-f", KEY], check=True)
    with open(KEY + ".pub", encoding="ascii") as f:
        return f.read().strip()


def ssh(cmd, stdin_bytes=b"", timeout=30):
    o = options()
    if not o.get("player_ip"):
        raise RuntimeError("Set player_ip (the player's IP address) in the add-on configuration.")
    args = ["ssh", "-p", str(o["player_port"]), "-i", KEY,
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
            "-o", "StrictHostKeyChecking=accept-new", "-o", "UserKnownHostsFile=" + KNOWN,
            "root@" + o.get("player_ip", ""), cmd]
    p = subprocess.run(args, input=stdin_bytes, capture_output=True, timeout=timeout)
    return p.returncode, (p.stdout + p.stderr).decode("utf-8", "replace").strip()


def player_reachable():
    o = options()
    if not o.get("player_ip"):
        return False
    try:
        with socket.create_connection((o.get("player_ip", ""), int(o["player_port"])), timeout=2):
            return True
    except OSError:
        return False


UFSPUT_SIZE = os.path.getsize(UFSPUT)
UFSPUT_RUN = "LD_LIBRARY_PATH=/usr2/dtvrec/lib:/lib:/usr/lib /tmp/ufsput"
NEED_TOOL = 120   # remote exit code: /tmp/ufsput missing or outdated (player restarted, new version)


def explain_ssh(rc, out):
    if "Connection refused" in out or "timed out" in out or "No route" in out:
        return "The player is not reachable. Is it on and was LOADER.MKV started?"
    if "Permission denied" in out:
        return "The player refuses this add-on's key. Add the key (shown at the bottom of the page) to sub/authorized_keys on the stick first."
    return "SSH error (code %s): %s" % (rc, out[-300:])


def push_ufsput():
    with open(UFSPUT, "rb") as f:
        data = f.read()
    rc, out = ssh("cat > /tmp/ufsput.tmp && chmod 755 /tmp/ufsput.tmp && mv /tmp/ufsput.tmp /tmp/ufsput", data)
    if rc != 0:
        raise RuntimeError(explain_ssh(rc, out))


def ufs(args, data=None):
    """Run ufsput on the player with these arguments (quoted for the remote shell).
    With data: it is uploaded to a temp file in RAM first, whose path replaces the
    placeholder "@IN" in args. Uploads ufsput itself only when it is missing or outdated.
    Returns stdout; raises RuntimeError with ufsput's own message on failure."""
    quoted = " ".join("\"$IN\"" if a == "@IN" else shlex.quote(a) for a in args)
    check = 'test "$(wc -c < /tmp/ufsput 2>/dev/null)" = "%d" || exit %d; ' % (UFSPUT_SIZE, NEED_TOOL)
    if data is None:
        cmd = check + UFSPUT_RUN + " " + quoted
    else:
        cmd = (check + "IN=/tmp/ub_in.$$; cat > \"$IN\" && " + UFSPUT_RUN + " " + quoted +
               '; rc=$?; rm -f "$IN"; exit $rc')
    with LOCK:
        rc, out = ssh(cmd, data or b"", timeout=60)
        if rc == NEED_TOOL:
            push_ufsput()
            rc, out = ssh(cmd, data or b"", timeout=60)
    if rc == 0:
        return out
    if rc == 255:
        raise RuntimeError(explain_ssh(rc, out))
    msg = [l.split("ufsput:", 1)[1].strip() for l in out.splitlines() if "ufsput:" in l]
    raise RuntimeError(msg[0] if msg else "Stick operation failed (code %s): %s" % (rc, out[-300:]))


PART_RE = re.compile(r'[^\x00-\x1f\x7f\\:*?"<>|]+')


def check_path(rel, allow_root=False):
    """Same rules as ufsput: relative to ub820/, '/'-separated, no '.'/'..', FAT-safe."""
    rel = (rel or "").strip("/")
    if not rel:
        if allow_root:
            return ""
        raise ValueError("A name is needed.")
    parts = rel.split("/")
    if len(rel) > 200 or len(parts) > 6:
        raise ValueError("Path too long.")
    for p in parts:
        if (not PART_RE.fullmatch(p) or p in (".", "..") or p[0] == " " or p[-1] in " ."):
            raise ValueError("Not allowed as a name: %r" % p)
    return rel


def list_dir(rel):
    out = ufs(["ls", rel] if rel else ["ls"])
    entries = []
    for line in out.splitlines():
        f = line.split("\t")
        if f[0] == "d" and len(f) >= 2:
            entries.append({"type": "dir", "name": f[1]})
        elif f[0] == "f" and len(f) >= 3:
            entries.append({"type": "file", "name": f[2], "size": int(f[1]) if f[1].isdigit() else 0})
    entries.sort(key=lambda e: (e["type"] != "dir", e["name"].lower()))
    return entries


def join(dir_rel, name):
    return check_path((dir_rel + "/" if dir_rel else "") + name)


# ---------- naming ----------
def safe_name(text, lang):
    t = unicodedata.normalize("NFKD", text)
    t = "".join(c for c in t if not unicodedata.combining(c))
    t = t.replace(":", " -").replace("/", "-")
    t = re.sub(r"[^A-Za-z0-9._ ()-]", "", t)
    t = re.sub(r"\s+", " ", t).strip(" ._")
    t = t[:110] or "subtitle"
    return "%s.%s.srt" % (t, lang.lower()[:5] or "xx")


# ---------- OpenSubtitles ----------
_token = {"value": None, "base": None, "at": 0}
_quota = {"remaining": None, "reset": None}


def os_request(url, body=None, token=None, method=None):
    o = options()
    if not o.get("os_api_key"):
        raise RuntimeError("Enter your OpenSubtitles API key in the add-on configuration first.")
    headers = {"Api-Key": o["os_api_key"], "User-Agent": UA, "Accept": "application/json"}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.loads(r.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")[:300]
        if e.code in (401, 403):
            raise RuntimeError("OpenSubtitles refused the login (%s). Check the API key / username / password. %s" % (e.code, detail))
        if e.code == 406:
            raise RuntimeError("OpenSubtitles daily download limit reached. %s" % detail)
        if e.code == 429:
            raise RuntimeError("Too many requests to OpenSubtitles, try again in a moment.")
        raise RuntimeError("OpenSubtitles error %s: %s" % (e.code, detail))
    except urllib.error.URLError as e:
        raise RuntimeError("Cannot reach OpenSubtitles: %s" % e.reason)


def login():
    if _token["value"] and time.time() - _token["at"] < 12 * 3600:
        return _token["value"], _token["base"]
    o = options()
    if not o.get("os_username") or not o.get("os_password"):
        raise RuntimeError("Enter your OpenSubtitles username and password in the add-on configuration.")
    r = os_request(API + "/login", {"username": o["os_username"], "password": o["os_password"]})
    base = r.get("base_url") or "api.opensubtitles.com"
    _token.update(value=r["token"], base="https://%s/api/v1" % base, at=time.time())
    user = r.get("user") or {}
    if user.get("allowed_downloads") is not None and _quota["remaining"] is None:
        _quota["remaining"] = user.get("allowed_downloads")
    return _token["value"], _token["base"]


def find_features(query):
    """Films/series matching the name: [{id, title, year, type, count}].
    A year in the query (e.g. 'dune part two 2024') is passed as a filter; titles that
    contain every query word come first."""
    q = query.strip().lower()
    year = None
    m = re.search(r"\b(19[0-9]{2}|20[0-9]{2})\b", q)
    if m and q != m.group(1):
        year = m.group(1)
        q = (q[:m.start()] + q[m.end():]).strip()
    params = [("query", q)]
    if year:
        params.append(("year", year))
    r = os_request(API + "/features?" + urllib.parse.urlencode(params))
    words = [w for w in re.findall(r"[a-z0-9]+", q) if w not in ("the", "a", "an")]
    out = []
    for i, d in enumerate(r.get("data", [])):
        a = d.get("attributes", {})
        if (a.get("feature_type") or "").lower() not in ("", "movie", "tvshow"):
            continue
        title = a.get("title") or a.get("original_title") or ""
        tl = title.lower()
        hit = sum(1 for w in words if w in tl)
        out.append({"id": a.get("feature_id") or d.get("id"), "title": title,
                    "year": a.get("year") or "", "type": (a.get("feature_type") or "").lower(),
                    "count": a.get("subtitles_count") or 0, "_rank": (-hit, i)})
    out.sort(key=lambda x: x["_rank"])
    for x in out:
        x.pop("_rank")
    return out[:30]


IMDB_RE = re.compile(r"tt(\d{5,10})")


def subtitles(feature_id=None, query=None, imdb_id=None):
    o = options()
    langs = ",".join(l.strip().lower() for l in o["languages"].split(",") if l.strip()) or "nl,en"
    # Parameters lowercase and alphabetical, as the API asks (otherwise it redirects).
    params = [("id", str(int(feature_id)))] if feature_id else []
    if imdb_id:
        params.append(("imdb_id", str(int(imdb_id))))
    params.append(("languages", langs))
    params.append(("order_by", "download_count"))
    if not feature_id and not imdb_id:
        params.append(("query", (query or "").strip().lower()))
    r = os_request(API + "/subtitles?" + urllib.parse.urlencode(params))
    order = langs.split(",")
    items = []
    for d in r.get("data", []):
        a = d.get("attributes", {})
        files = a.get("files") or []
        if not files:
            continue
        fd = a.get("feature_details") or {}
        lang = (a.get("language") or "").lower()
        items.append({
            "file_id": files[0].get("file_id"),
            "file_name": files[0].get("file_name") or a.get("release") or "",
            "release": a.get("release") or "",
            "language": lang,
            "downloads": a.get("download_count") or 0,
            "hi": bool(a.get("hearing_impaired")),
            "machine": bool(a.get("machine_translated") or a.get("ai_translated")),
            "title": fd.get("title") or fd.get("movie_name") or "",
            "year": fd.get("year") or "",
            "files": len(files),
        })
    # Within one film: preferred language first, then most downloaded.
    items.sort(key=lambda x: (order.index(x["language"]) if x["language"] in order else 99, -x["downloads"]))
    return items[:40]


def download(file_id):
    token, base = login()
    r = os_request(base + "/download", {"file_id": int(file_id), "sub_format": "srt"}, token=token)
    _quota["remaining"] = r.get("remaining")
    _quota["reset"] = r.get("reset_time")
    link = r.get("link")
    if not link:
        raise RuntimeError("OpenSubtitles returned no download link: %s" % (r.get("message") or r))
    req = urllib.request.Request(link, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as f:
        data = f.read(MAX_BYTES + 1)
    return data


# ---------- web ----------
class Handler(BaseHTTPRequestHandler):
    server_version = "UB820SubtitleInbox"

    def log_message(self, fmt, *args):
        print("%s %s" % (self.address_string(), fmt % args))

    def allowed(self):
        if self.client_address[0] != INGRESS_PEER:
            self.send_error(403)
            return False
        return True

    def reply(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}") if n else {}

    def do_GET(self):
        if not self.allowed():
            return
        u = urllib.parse.urlparse(self.path)
        path = u.path.rstrip("/").rsplit("/", 1)[-1] if u.path not in ("", "/") else ""
        try:
            if path in ("", "index.html"):
                with open(os.path.join(APP, "index.html"), "rb") as f:
                    b = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(b)))
                self.end_headers()
                self.wfile.write(b)
            elif path == "status":
                o = options()
                self.reply(200, {"pubkey": ensure_key(), "player": o.get("player_ip"),
                                 "reachable": player_reachable(), "quota": _quota,
                                 "configured": bool(o.get("os_api_key"))})
            elif path == "files":
                d = check_path(urllib.parse.parse_qs(u.query).get("dir", [""])[0], allow_root=True)
                self.reply(200, {"dir": d, "entries": list_dir(d)})
            elif path == "search":
                q = urllib.parse.parse_qs(u.query).get("q", [""])[0]
                if len(q.strip()) < 2:
                    return self.reply(400, {"error": "Type at least 2 characters."})
                m = IMDB_RE.search(q)
                if m:   # an IMDb code or link: straight to that film's subtitles
                    return self.reply(200, {"features": [], "imdb": m.group(1)})
                self.reply(200, {"features": find_features(q)})
            elif path == "subs":
                qd = urllib.parse.parse_qs(u.query)
                fid = qd.get("id", [""])[0]
                if qd.get("imdb", [""])[0]:
                    self.reply(200, {"items": subtitles(imdb_id=qd["imdb"][0])})
                elif fid:
                    self.reply(200, {"items": subtitles(feature_id=fid)})
                else:
                    self.reply(200, {"items": subtitles(query=qd.get("q", [""])[0])})
            else:
                self.send_error(404)
        except ValueError as e:
            self.reply(400, {"error": str(e)})
        except Exception as e:  # noqa: BLE001 - report to the page
            self.reply(500, {"error": str(e)})

    def do_POST(self):
        if not self.allowed():
            return
        path = urllib.parse.urlparse(self.path).path.rstrip("/").rsplit("/", 1)[-1]
        try:
            b = self.body()
            if path == "send":
                label = b.get("title") or ""
                if b.get("year"):
                    label += " (%s)" % b["year"]
                if b.get("release"):
                    label += " - " + b["release"][:60]
                name = safe_name(label.strip(" -") or b.get("file_name", ""), b.get("language", ""))
                target = join(check_path(b.get("dir", ""), allow_root=True), name)
                data = download(b["file_id"])
                if len(data) > MAX_BYTES:
                    raise RuntimeError("Subtitle is larger than 1 MB.")
                ufs(["put", "@IN", target], data)
                self.reply(200, {"ok": True, "name": target, "quota": _quota})
            elif path == "upload":
                name = b.get("name", "")
                if not re.search(r"\.(srt|sup|txt)$", name, re.I):
                    return self.reply(400, {"error": "Only .srt, .sup or .txt files."})
                data = base64.b64decode(b.get("data", ""))
                if not data or len(data) > MAX_BYTES:
                    return self.reply(400, {"error": "File is empty or larger than 1 MB."})
                target = join(check_path(b.get("dir", ""), allow_root=True), name)
                ufs(["put", "@IN", target], data)
                self.reply(200, {"ok": True, "name": target})
            elif path in ("rm", "rmdir", "mkdir"):
                ufs([path, check_path(b.get("path", ""))])
                self.reply(200, {"ok": True})
            elif path == "mv":
                ufs(["mv", check_path(b.get("from", "")), check_path(b.get("to", ""))])
                self.reply(200, {"ok": True})
            else:
                self.send_error(404)
        except ValueError as e:
            self.reply(400, {"error": str(e)})
        except Exception as e:  # noqa: BLE001
            self.reply(500, {"error": str(e)})


if __name__ == "__main__":
    print("Public key of this add-on:", ensure_key())
    ThreadingHTTPServer(("0.0.0.0", 8099), Handler).serve_forever()
