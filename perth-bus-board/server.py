#!/usr/bin/env python3
"""Perth bus stop board — local server.

Downloads the public Transperth GTFS timetable, indexes it into SQLite and
serves a page that locates you, finds the nearest bus stops and shows the
next buses (route, direction, minutes to arrival).

Standard library only. Run:  python3 server.py   then open http://localhost:8000

Environment variables (all optional):
  GTFS_URL           timetable zip to download (default: Transperth's public feed)
  GTFS_ZIP           use a local zip instead of downloading
  GTFS_MAX_AGE_DAYS  rebuild the index when older than this (default 7)
  GTFS_RT_URL        a GTFS-Realtime TripUpdates feed, if you have access to one
  GTFS_RT_HEADER     extra header for that feed, e.g. "x-api-key: abc123"
  PORT               default 8000
"""
import csv
import io
import json
import math
import os
import sqlite3
import sys
import threading
import time
import urllib.request
import zipfile
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

try:
    from zoneinfo import ZoneInfo
    PERTH = ZoneInfo("Australia/Perth")
except Exception:  # no tz database (e.g. some Windows installs); Perth has no DST
    PERTH = timezone(timedelta(hours=8))

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")
DB_PATH = os.path.join(DATA, "gtfs.sqlite")
GTFS_URL = os.environ.get(
    "GTFS_URL",
    "https://www.transperth.wa.gov.au/TimetablePDFs/GoogleTransit/Production/google_transit.zip",
)
MAX_AGE = float(os.environ.get("GTFS_MAX_AGE_DAYS", "7")) * 86400
BUS_TYPES = {3} | set(range(700, 800))  # GTFS basic + extended bus route types


# ---------------------------------------------------------------- import

def _secs(t):
    if not t:
        return None
    h, m, s = t.strip().split(":")
    return int(h) * 3600 + int(m) * 60 + int(s)


def _rows(zf, name):
    try:
        f = zf.open(name)
    except KeyError:
        return
    with io.TextIOWrapper(f, encoding="utf-8-sig", newline="") as text:
        for row in csv.DictReader(text):
            yield {k.strip(): (v or "").strip() for k, v in row.items() if k}


def build_db(zip_path, db_path):
    tmp = db_path + ".tmp"
    if os.path.exists(tmp):
        os.remove(tmp)
    db = sqlite3.connect(tmp)
    db.executescript("""
      PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF;
      CREATE TABLE stops(id TEXT PRIMARY KEY, code TEXT, name TEXT, lat REAL, lon REAL);
      CREATE TABLE routes(id TEXT PRIMARY KEY, short TEXT, long TEXT, type INT, color TEXT, text TEXT);
      CREATE TABLE trips(id TEXT PRIMARY KEY, route TEXT, service TEXT, headsign TEXT, dir INT, last_seq INT);
      CREATE TABLE st(trip TEXT, stop TEXT, dep INT, seq INT, pickup INT);
      CREATE TABLE cal(service TEXT, days TEXT, start TEXT, end TEXT);
      CREATE TABLE cal_dates(service TEXT, date TEXT, type INT);
      CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT);
    """)
    with zipfile.ZipFile(zip_path) as zf:
        bus_routes = set()
        for r in _rows(zf, "routes.txt"):
            rtype = int(r.get("route_type") or 3)
            if rtype in BUS_TYPES:
                bus_routes.add(r["route_id"])
                db.execute("INSERT INTO routes VALUES(?,?,?,?,?,?)", (
                    r["route_id"], r.get("route_short_name", ""), r.get("route_long_name", ""),
                    rtype, r.get("route_color", ""), r.get("route_text_color", "")))
        bus_trips = set()
        for t in _rows(zf, "trips.txt"):
            if t["route_id"] in bus_routes:
                bus_trips.add(t["trip_id"])
                d = t.get("direction_id", "")
                db.execute("INSERT INTO trips VALUES(?,?,?,?,?,0)", (
                    t["trip_id"], t["route_id"], t["service_id"], t.get("trip_headsign", ""),
                    int(d) if d.isdigit() else None))
        batch = []
        for s in _rows(zf, "stop_times.txt"):
            if s["trip_id"] not in bus_trips:
                continue
            dep = _secs(s.get("departure_time") or s.get("arrival_time"))
            if dep is None:
                continue  # untimed stop; skip rather than interpolate
            pu = s.get("pickup_type", "")
            batch.append((s["trip_id"], s["stop_id"], dep, int(s["stop_sequence"]), int(pu) if pu.isdigit() else 0))
            if len(batch) >= 50000:
                db.executemany("INSERT INTO st VALUES(?,?,?,?,?)", batch)
                batch.clear()
        db.executemany("INSERT INTO st VALUES(?,?,?,?,?)", batch)
        db.execute("CREATE INDEX st_stop ON st(stop, dep)")
        db.execute("UPDATE trips SET last_seq=(SELECT MAX(seq) FROM st WHERE st.trip=trips.id)")
        served = {r[0] for r in db.execute("SELECT DISTINCT stop FROM st")}
        for s in _rows(zf, "stops.txt"):
            if s["stop_id"] in served and s.get("stop_lat"):
                db.execute("INSERT INTO stops VALUES(?,?,?,?,?)", (
                    s["stop_id"], s.get("stop_code", ""), s.get("stop_name", ""),
                    float(s["stop_lat"]), float(s["stop_lon"])))
        db.execute("CREATE INDEX stops_lat ON stops(lat)")
        db.execute("CREATE INDEX stops_code ON stops(code)")
        days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
        for c in _rows(zf, "calendar.txt"):
            db.execute("INSERT INTO cal VALUES(?,?,?,?)", (
                c["service_id"], "".join(c.get(d, "0") or "0" for d in days), c["start_date"], c["end_date"]))
        for c in _rows(zf, "calendar_dates.txt"):
            db.execute("INSERT INTO cal_dates VALUES(?,?,?)", (c["service_id"], c["date"], int(c["exception_type"])))
        db.execute("CREATE INDEX cd_date ON cal_dates(date)")
    db.execute("INSERT INTO meta VALUES('built', ?)", (str(int(time.time())),))
    db.commit()
    db.close()
    os.replace(tmp, db_path)


def ensure_db():
    os.makedirs(DATA, exist_ok=True)
    fresh = os.path.exists(DB_PATH) and time.time() - os.path.getmtime(DB_PATH) < MAX_AGE
    if fresh:
        return
    zip_path = os.environ.get("GTFS_ZIP")
    if not zip_path:
        zip_path = os.path.join(DATA, "google_transit.zip")
        print(f"Downloading timetable from {GTFS_URL} …", flush=True)
        try:
            req = urllib.request.Request(GTFS_URL, headers={"User-Agent": "perth-bus-board/1.0"})
            with urllib.request.urlopen(req, timeout=120) as r, open(zip_path + ".part", "wb") as f:
                while chunk := r.read(1 << 20):
                    f.write(chunk)
            os.replace(zip_path + ".part", zip_path)
        except Exception as e:
            if os.path.exists(DB_PATH):
                print(f"Download failed ({e}); keeping the existing timetable.", flush=True)
                return
            sys.exit(f"Could not download the timetable: {e}\nDownload it yourself and set GTFS_ZIP=/path/to/google_transit.zip")
    print("Building the stop index (first run takes a minute or two) …", flush=True)
    t0 = time.time()
    build_db(zip_path, DB_PATH)
    print(f"Index ready in {time.time() - t0:.0f}s.", flush=True)


# ---------------------------------------------------------------- queries

def connect():
    db = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    return db


_svc_cache = {}


def active_services(db, day):
    key = day.strftime("%Y%m%d")
    if key in _svc_cache:
        return _svc_cache[key]
    wd = day.weekday()
    on = {r["service"] for r in db.execute(
        "SELECT service, days FROM cal WHERE start<=? AND end>=?", (key, key)) if r["days"][wd] == "1"}
    for r in db.execute("SELECT service, type FROM cal_dates WHERE date=?", (key,)):
        (on.add if r["type"] == 1 else on.discard)(r["service"])
    if len(_svc_cache) > 8:
        _svc_cache.clear()
    _svc_cache[key] = on
    return on


def distance_m(lat1, lon1, lat2, lon2):
    p = math.pi / 180
    a = (math.sin((lat2 - lat1) * p / 2) ** 2
         + math.cos(lat1 * p) * math.cos(lat2 * p) * math.sin((lon2 - lon1) * p / 2) ** 2)
    return 12742000 * math.asin(math.sqrt(a))


def bearing(lat1, lon1, lat2, lon2):
    p = math.pi / 180
    y = math.sin((lon2 - lon1) * p) * math.cos(lat2 * p)
    x = math.cos(lat1 * p) * math.sin(lat2 * p) - math.sin(lat1 * p) * math.cos(lat2 * p) * math.cos((lon2 - lon1) * p)
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def nearby(lat, lon, limit=8):
    db = connect()
    rows = []
    for deg in (0.006, 0.015, 0.04, 0.12):  # ~0.7 km, 1.7 km, 4.5 km, 13 km
        dlon = deg / max(math.cos(math.radians(lat)), 0.2)
        rows = db.execute("SELECT * FROM stops WHERE lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?",
                          (lat - deg, lat + deg, lon - dlon, lon + dlon)).fetchall()
        if len(rows) >= limit:
            break
    out = sorted(({"id": r["id"], "code": r["code"], "name": r["name"], "lat": r["lat"], "lon": r["lon"],
                   "dist": round(distance_m(lat, lon, r["lat"], r["lon"])),
                   "bearing": round(bearing(lat, lon, r["lat"], r["lon"]))} for r in rows),
                 key=lambda s: s["dist"])[:limit]
    db.close()
    return out


def find_stop(q):
    db = connect()
    q = q.strip()
    rows = db.execute("SELECT * FROM stops WHERE code=? OR id=? LIMIT 1", (q, q)).fetchall()
    if not rows and len(q) >= 3:
        rows = db.execute("SELECT * FROM stops WHERE name LIKE ? ORDER BY name LIMIT 10", (f"%{q}%",)).fetchall()
    db.close()
    return [{"id": r["id"], "code": r["code"], "name": r["name"], "lat": r["lat"], "lon": r["lon"]} for r in rows]


def departures(stop_id, window_min=90, limit=30):
    now = datetime.now(PERTH)
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    now_s = int((now - midnight).total_seconds())
    db = connect()
    stop = db.execute("SELECT * FROM stops WHERE id=?", (stop_id,)).fetchone()
    if not stop:
        db.close()
        return None
    rt = realtime.get()
    out = []
    # Today's services, plus yesterday's trips that run past midnight (times >= 24:00:00).
    for offset, day in ((0, midnight), (86400, midnight - timedelta(days=1))):
        services = active_services(db, day)
        lo, hi = now_s + offset - 20 * 60, now_s + offset + window_min * 60
        for r in db.execute("""
            SELECT st.dep, st.seq, t.id trip, t.service, t.headsign, t.dir, t.last_seq,
                   r.short, r.long, r.color, r.text
            FROM st JOIN trips t ON t.id=st.trip JOIN routes r ON r.id=t.route
            WHERE st.stop=? AND st.dep BETWEEN ? AND ? AND st.pickup!=1 AND st.seq<t.last_seq""",
                            (stop_id, lo, hi)):
            if r["service"] not in services:
                continue
            sched = day + timedelta(seconds=r["dep"])
            eta, live, cancelled = sched, False, False
            upd = rt.get(r["trip"]) if rt else None
            if upd:
                eta, live, cancelled = apply_update(upd, sched, stop_id, r["seq"], day)
            mins = (eta - now).total_seconds() / 60
            if mins < -1 or mins > window_min:
                continue
            out.append({
                "trip": r["trip"], "route": r["short"] or r["long"], "routeName": r["long"],
                "color": r["color"], "textColor": r["text"],
                "headsign": r["headsign"] or r["long"], "dir": r["dir"],
                "sched": sched.strftime("%H:%M"), "eta": eta.strftime("%H:%M"),
                "mins": max(0, round(mins)), "live": live, "cancelled": cancelled,
                "delay": round((eta - sched).total_seconds() / 60) if live else 0,
            })
    db.close()
    out.sort(key=lambda d: (d["mins"], d["route"]))
    return {"stop": {"id": stop["id"], "code": stop["code"], "name": stop["name"],
                     "lat": stop["lat"], "lon": stop["lon"]},
            "now": now.strftime("%H:%M"), "realtime": rt is not None, "departures": out[:limit]}


# ---------------------------------------------------------------- optional realtime

class Realtime:
    """Reads a GTFS-Realtime TripUpdates feed when GTFS_RT_URL is set.

    Needs:  pip install gtfs-realtime-bindings
    Transperth does not publish an open realtime feed; this is for one you have access to.
    """

    def __init__(self):
        self.url = os.environ.get("GTFS_RT_URL")
        self.header = os.environ.get("GTFS_RT_HEADER")
        self.data, self.at, self.lock = None, 0, threading.Lock()
        self.pb = None
        if self.url:
            try:
                from google.transit import gtfs_realtime_pb2
                self.pb = gtfs_realtime_pb2
            except ImportError:
                print("GTFS_RT_URL is set but gtfs-realtime-bindings is not installed; showing timetable only.")
                self.url = None

    def get(self):
        if not self.url:
            return None
        with self.lock:
            if time.time() - self.at > 20:
                self.at = time.time()
                try:
                    req = urllib.request.Request(self.url)
                    if self.header and ":" in self.header:
                        k, v = self.header.split(":", 1)
                        req.add_header(k.strip(), v.strip())
                    with urllib.request.urlopen(req, timeout=10) as r:
                        feed = self.pb.FeedMessage()
                        feed.ParseFromString(r.read())
                    data = {}
                    for e in feed.entity:
                        if not e.HasField("trip_update"):
                            continue
                        tu = e.trip_update
                        data[tu.trip.trip_id] = {
                            "cancelled": tu.trip.schedule_relationship == 3,
                            "stops": [(u.stop_sequence if u.HasField("stop_sequence") else None, u.stop_id,
                                       (u.departure if u.HasField("departure") else u.arrival))
                                      for u in tu.stop_time_update],
                        }
                    self.data = data
                except Exception as e:
                    print(f"Realtime feed error: {e}", flush=True)
            return self.data


def apply_update(upd, sched, stop_id, seq, day):
    if upd["cancelled"]:
        return sched, True, True
    delay = None
    for u_seq, u_stop, ev in upd["stops"]:
        if u_stop == stop_id or (u_seq is not None and u_seq == seq):
            if ev.time:
                return datetime.fromtimestamp(ev.time, PERTH), True, False
            return sched + timedelta(seconds=ev.delay), True, False
        if u_seq is not None and u_seq < seq and ev.HasField("delay"):
            delay = ev.delay  # latest known delay upstream of this stop
    if delay is not None:
        return sched + timedelta(seconds=delay), True, False
    return sched, False, False


realtime = Realtime()


# ---------------------------------------------------------------- http

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body, ctype="application/json; charset=utf-8"):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        try:
            if u.path in ("/", "/index.html"):
                with open(os.path.join(HERE, "static", "index.html"), "rb") as f:
                    return self.send(200, f.read(), "text/html; charset=utf-8")
            if u.path == "/api/nearby":
                return self.send(200, {"stops": nearby(float(q["lat"]), float(q["lon"]))})
            if u.path == "/api/departures":
                res = departures(q["stop"], int(q.get("window", 90)))
                return self.send(200 if res else 404, res or {"error": "stop not found"})
            if u.path == "/api/search":
                return self.send(200, {"stops": find_stop(q.get("q", ""))})
            self.send(404, {"error": "not found"})
        except (KeyError, ValueError) as e:
            self.send(400, {"error": f"bad request: {e}"})
        except Exception as e:
            self.send(500, {"error": str(e)})


def main():
    ensure_db()
    port = int(os.environ.get("PORT", "8000"))
    print(f"Open http://localhost:{port}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()


if __name__ == "__main__":
    main()
