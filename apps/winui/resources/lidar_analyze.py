#!/usr/bin/env python3
"""USGS 3DEP lidar for Landscape Logics' Property Capture.

Finds the lidar tiles around a building (The National Map API), downloads them (cached), crops a
circle around it and writes, in the capture's local frame (meters from the building center, x east,
y north, z up from the ground at the house):

  lidar/points.ply         classified point cloud, colored by class
  lidar/terrain_1m.obj     bare-earth surface on a 1 m grid
  lidar/summary.json       ground level, building heights and roof planes, trees, survey info

Input: one JSON object on stdin (lat, lon, radius, footprint [[x, y], ...], buildings, lot, out, cache, and
user_agent, the app's own User-Agent for the USGS requests).
Progress: JSON lines {"progress": "..."} on stdout; the last line is {"result": {...}} or {"error": "..."}.

Landscape Logics for Mac and Landscape Logics for Windows run this same file. Edit the copy in apps/mac
(Sources/LandscapeLogicsCore/Resources/lidar_analyze.py); Landscape Logics for Windows copies it with `npm run lidar:sync`.
"""
import json
import math
import os
import sys
import time
import urllib.parse
import urllib.request

import numpy as np

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8")

UA = "Landscape Logics (landscape design app)"  # replaced by the app's user_agent
TNM = "https://tnmaccess.nationalmap.gov/api/v1/products"


def say(msg):
    print(json.dumps({"progress": msg}), flush=True)


def fail(msg):
    print(json.dumps({"error": msg}), flush=True)
    sys.exit(0)


def http(url, timeout=90, start=None):
    headers = {"User-Agent": UA}
    if start:
        headers["Range"] = f"bytes={start}-"
    req = urllib.request.Request(url, headers=headers)
    for attempt in range(4):
        try:
            return urllib.request.urlopen(req, timeout=timeout)
        except Exception as e:  # noqa: BLE001 - retried, then reported
            code = getattr(e, "code", 0)
            # Missing or forbidden won't change on a retry (S3 answers 403 for a missing key).
            if attempt == 3 or code in (400, 401, 403, 404, 410):
                raise
            # 429: the server asks to slow down.
            time.sleep((20 + attempt * 20) if getattr(e, "code", 0) == 429 else 2 + attempt * 3)


def year(i):
    for k in ("publicationDate", "dateCreated", "lastUpdated"):
        v = i.get(k) or ""
        if v[:4].isdigit():
            return int(v[:4])
    return 0


def survey_name(i):
    t = i.get("title", "")
    return t.split(" ")[4] if t.startswith("USGS Lidar Point Cloud") and len(t.split(" ")) > 4 else t


def url_basename(u):
    return urllib.parse.urlparse(u).path.rsplit("/", 1)[-1]


def survey_year(tiles):
    """The year the lidar was flown, from the tile names (..._2018_D19_..., ..._2023.laz), else the publication year."""
    import re
    years = [int(y) for t in tiles for y in re.findall(r"(?<!\d)(20[0-3]\d|19\d\d)(?!\d)", url_basename(t["downloadURL"]))]
    return max(years) if years else max(year(t) for t in tiles)


def find_surveys(lat, lon, r):
    """The surveys covering the circle, newest first, each a list of its tiles. Tiles of different
    surveys overlap and would double the points, so only one survey is used."""
    dlat = r / 111320.0
    dlon = r / (111320.0 * math.cos(math.radians(lat)))
    q = urllib.parse.urlencode({"datasets": "Lidar Point Cloud (LPC)", "bbox": f"{lon - dlon},{lat - dlat},{lon + dlon},{lat + dlat}",
                                "outputFormat": "JSON", "max": 50})
    with http(f"{TNM}?{q}") as resp:
        items = json.load(resp).get("items", [])
    items = [i for i in items if i.get("downloadURL", "").lower().endswith((".laz", ".las"))]
    groups = {}
    for i in items:
        groups.setdefault(survey_name(i), []).append(i)
    return sorted(groups.values(), key=lambda g: (survey_year(g), max(year(t) for t in g)), reverse=True)


def download(item, cache, label):
    os.makedirs(cache, exist_ok=True)
    url = item["downloadURL"]
    path = os.path.join(cache, url_basename(url))
    size = item.get("sizeInBytes") or 0
    if os.path.exists(path) and (not size or os.path.getsize(path) >= size):
        return path
    part = path + ".part"
    have = os.path.getsize(part) if os.path.exists(part) else 0
    with http(url, timeout=180, start=have or None) as resp, open(part, "ab" if have else "wb") as f:
        got, last, t0 = have, 0, time.time()
        while True:
            chunk = resp.read(1 << 20)
            if not chunk:
                break
            f.write(chunk)
            got += len(chunk)
            if time.time() - last > 1:
                rate = (got - have) / max(0.1, time.time() - t0)
                msg = f"Downloading {label}: {got / 1e6:.0f}"
                msg += f" of {size / 1e6:.0f} MB" if size else " MB"
                msg += f" at {rate / 1e6:.1f} MB/s" if rate > 0 else ""
                if size and rate > 0:
                    left = (size - got) / rate
                    msg += f", about {left / 60:.0f} min left" if left >= 90 else f", about {left:.0f} s left"
                say(msg)
                last = time.time()
    os.replace(part, path)
    return path


EPT_BUCKET = "https://s3-us-west-2.amazonaws.com/usgs-lidar-public"


def ept_name(item):
    """The usgs-lidar-public (Entwine) dataset for a TNM tile: its work unit, or else its project."""
    parts = urllib.parse.urlparse(item["downloadURL"]).path.split("/")
    if "Projects" in parts:
        k = parts.index("Projects")
        rest = parts[k + 1:]
        names = [rest[1]] if len(rest) > 2 and rest[2] in ("LAZ", "las", "LAS", "laz") else []
        if rest:
            names.append(rest[0])
        return names
    return []


def http_json(url):
    with http(url, timeout=60) as r:
        return json.load(r)


def read_ept(name, lat, lon, R):
    """Points within R meters of lat/lon from an Entwine (EPT) dataset, as local x, y (meters, true
    east/north), z (meters) and classification. EPT on usgs-lidar-public is in Web Mercator."""
    import io

    import laspy
    base = f"{EPT_BUCKET}/{name}"
    meta = http_json(f"{base}/ept.json")
    if meta.get("srs", {}).get("horizontal") != "3857":
        return None
    x0, y0, z0, x1, y1, z1 = meta["bounds"]
    X0 = 6378137.0 * math.radians(lon)
    Y0 = 6378137.0 * math.log(math.tan(math.pi / 4 + math.radians(lat) / 2))
    k = math.cos(math.radians(lat))  # ground meters per Web Mercator meter
    half = R / k + 2
    qx0, qx1, qy0, qy1 = X0 - half, X0 + half, Y0 - half, Y0 + half
    hierarchy = http_json(f"{base}/ept-hierarchy/0-0-0-0.json")
    xs, ys, zs, cs = [], [], [], []
    stack = [(0, 0, 0, 0)]
    fetched = 0
    while stack:
        d, X, Y, Z = stack.pop()
        key = f"{d}-{X}-{Y}-{Z}"
        count = hierarchy.get(key)
        if count is None:
            continue
        if count == -1:
            hierarchy.update(http_json(f"{base}/ept-hierarchy/{key}.json"))
            count = hierarchy.get(key, 0)
        size = (x1 - x0) / (2 ** d)
        nx0, ny0 = x0 + X * size, y0 + Y * size
        if nx0 > qx1 or nx0 + size < qx0 or ny0 > qy1 or ny0 + size < qy0:
            continue
        if count > 0:
            with http(f"{base}/ept-data/{key}.laz", timeout=120) as r:
                data = r.read()
            fetched += 1
            if fetched % 5 == 0:
                say(f"Reading lidar from the USGS cloud copy ({fetched} pieces)…")
            las = laspy.read(io.BytesIO(data))
            px, py = np.asarray(las.x), np.asarray(las.y)
            sel = (px > qx0) & (px < qx1) & (py > qy0) & (py < qy1)
            if sel.any():
                lx, ly = (px[sel] - X0) * k, (py[sel] - Y0) * k
                keep = lx * lx + ly * ly < R * R
                xs.append(lx[keep])
                ys.append(ly[keep])
                zs.append(np.asarray(las.z)[sel][keep])
                cs.append(np.asarray(las.classification)[sel][keep])
        for dx in (0, 1):
            for dy in (0, 1):
                for dz in (0, 1):
                    stack.append((d + 1, X * 2 + dx, Y * 2 + dy, Z * 2 + dz))
    if not xs:
        return None
    return tuple(np.concatenate(a) for a in (xs, ys, zs, cs))


def unit_factor(crs, axis=0):
    """Meters per unit for a horizontal (axis 0) or vertical axis of a pyproj CRS."""
    try:
        info = crs.axis_info
        if axis < len(info):
            return float(info[axis].unit_conversion_factor or 1.0)
    except Exception:  # noqa: BLE001
        pass
    return 1.0


def points_in_polygon(x, y, poly):
    inside = np.zeros(x.shape, dtype=bool)
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, yi = poly[i]
        xj, yj = poly[j]
        cond = ((yi > y) != (yj > y)) & (x < (xj - xi) * (y - yi) / ((yj - yi) or 1e-12) + xi)
        inside ^= cond
        j = i
    return inside


def grid_stat(x, y, v, x0, y0, cell, nx, ny, how):
    ix = np.floor((x - x0) / cell).astype(int)
    iy = np.floor((y - y0) / cell).astype(int)
    ok = (ix >= 0) & (ix < nx) & (iy >= 0) & (iy < ny)
    ix, iy, v = ix[ok], iy[ok], v[ok]
    out = np.full((ny, nx), np.nan)
    flat = iy * nx + ix
    if how == "max":
        acc = np.full(nx * ny, -np.inf)
        np.maximum.at(acc, flat, v)
        acc[np.isinf(acc)] = np.nan
        return acc.reshape(ny, nx)
    s = np.bincount(flat, weights=v, minlength=nx * ny)
    c = np.bincount(flat, minlength=nx * ny)
    with np.errstate(invalid="ignore", divide="ignore"):
        out = (s / c).reshape(ny, nx)
    out[c.reshape(ny, nx) == 0] = np.nan
    return out


def fill_holes(g):
    g = g.copy()
    for _ in range(200):
        nan = np.isnan(g)
        if not nan.any():
            break
        p = np.pad(g, 1, constant_values=np.nan)
        stack = np.stack([p[:-2, 1:-1], p[2:, 1:-1], p[1:-1, :-2], p[1:-1, 2:]])
        with np.errstate(invalid="ignore"), np.testing.suppress_warnings() as sup:
            sup.filter(RuntimeWarning)
            m = np.nanmean(stack, axis=0)
        g[nan] = m[nan]
    if np.isnan(g).any():
        g[np.isnan(g)] = np.nanmean(g)
    return g


CLASS_COLORS = {2: (150, 120, 80), 6: (220, 70, 60), 3: (120, 190, 90), 4: (70, 160, 60), 5: (30, 120, 40), 9: (60, 120, 220)}


def write_ply(path, x, y, z, cls):
    n = len(x)
    cols = np.array([CLASS_COLORS.get(int(c), (170, 170, 170)) for c in range(256)], dtype=np.uint8)[cls.astype(np.uint8)]
    with open(path, "wb") as f:
        f.write(("ply\nformat binary_little_endian 1.0\n"
                 f"comment Landscape Logics lidar, meters, x east y north z up\nelement vertex {n}\n"
                 "property float x\nproperty float y\nproperty float z\n"
                 "property uchar red\nproperty uchar green\nproperty uchar blue\nproperty uchar classification\nend_header\n").encode("utf-8"))
        rec = np.zeros(n, dtype=[("x", "<f4"), ("y", "<f4"), ("z", "<f4"), ("r", "u1"), ("g", "u1"), ("b", "u1"), ("c", "u1")])
        rec["x"], rec["y"], rec["z"] = x, y, z
        rec["r"], rec["g"], rec["b"] = cols[:, 0], cols[:, 1], cols[:, 2]
        rec["c"] = cls
        f.write(rec.tobytes())


def write_obj(path, dtm, x0, y0, cell):
    ny, nx = dtm.shape
    with open(path, "w", encoding="utf-8") as f:
        f.write("# Landscape Logics lidar bare earth, 1 m grid, meters, x east y north z up\n")
        for j in range(ny):
            for i in range(nx):
                f.write(f"v {x0 + (i + 0.5) * cell:.2f} {y0 + (j + 0.5) * cell:.2f} {dtm[j, i]:.3f}\n")
        for j in range(ny - 1):
            for i in range(nx - 1):
                a = j * nx + i + 1
                b, c, d = a + 1, a + nx, a + nx + 1
                f.write(f"f {a} {b} {d} {c}\n")


def roof_planes(bx, by, bz):
    """Dominant roof planes from a 0.5 m max-height grid of building points."""
    if len(bx) < 30:
        return []
    cell = 0.5
    x0, y0 = bx.min(), by.min()
    nx, ny = int((bx.max() - x0) / cell) + 1, int((by.max() - y0) / cell) + 1
    g = grid_stat(bx, by, bz, x0, y0, cell, nx, ny, "max")
    gy, gx = np.gradient(g, cell)
    ok = ~np.isnan(gx) & ~np.isnan(gy)
    slope = np.degrees(np.arctan(np.hypot(gx, gy)))
    aspect = (np.degrees(np.arctan2(-gx, -gy)) + 360) % 360  # direction the slope faces (downhill)
    ok &= (slope > 5) & (slope < 65)
    planes = []
    if not ok.any():
        flat = np.count_nonzero(~np.isnan(g)) * cell * cell
        return [{"pitchDeg": 0.0, "facesDeg": None, "areaM2": round(float(flat), 1)}] if flat > 5 else []
    a, s = aspect[ok], slope[ok]
    for center in range(0, 360, 45):
        d = (a - center + 180) % 360 - 180
        sel = np.abs(d) < 22.5
        area = float(np.count_nonzero(sel)) * cell * cell
        if area < 4:
            continue
        pitch = float(np.median(s[sel]))
        planes.append({"pitchDeg": round(pitch, 1), "pitch12": round(math.tan(math.radians(pitch)) * 12, 1),
                       "facesDeg": float(center), "areaM2": round(area, 1)})
    planes.sort(key=lambda p: -p["areaM2"])
    return planes[:8]


def find_shrubs(x, y, hag, cls, veg_mask, x0, y0, n, cell):
    """Shrubs and hedges: connected patches of low vegetation (0.5-3 m tall) at least 1 m2 in area,
    within 40 m of the house. Lidar can't tell a shrub from a fence or parked car, so treat these as
    places to look in the photos."""
    low = veg_mask & (hag > 0.5) & (hag < 3.0) | (((cls >= 3) & (cls <= 4)) & (hag > 0.5) & (hag < 3.0))
    tall = grid_stat(x[veg_mask & (hag >= 3.0)], y[veg_mask & (hag >= 3.0)], hag[veg_mask & (hag >= 3.0)], x0, y0, cell, n, n, "max")
    g = grid_stat(x[low], y[low], hag[low], x0, y0, cell, n, n, "max")
    occupied = ~np.isnan(g) & np.isnan(tall)  # under a tree canopy it is the tree, not a shrub
    seen = np.zeros_like(occupied)
    out = []
    for j0 in range(n):
        for i0 in range(n):
            if not occupied[j0, i0] or seen[j0, i0]:
                continue
            stack, cells = [(j0, i0)], []
            seen[j0, i0] = True
            while stack:
                j, i = stack.pop()
                cells.append((j, i))
                for dj, di in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    jj, ii = j + dj, i + di
                    if 0 <= jj < n and 0 <= ii < n and occupied[jj, ii] and not seen[jj, ii]:
                        seen[jj, ii] = True
                        stack.append((jj, ii))
            if len(cells) < 2 or len(cells) > 400:
                continue
            js = np.array([c[0] for c in cells])
            is_ = np.array([c[1] for c in cells])
            cx, cy = x0 + (is_.mean() + 0.5) * cell, y0 + (js.mean() + 0.5) * cell
            if math.hypot(cx, cy) > 40:
                continue
            hs = g[js, is_]
            ext = max(is_.max() - is_.min() + 1, js.max() - js.min() + 1) * cell
            out.append({"x": round(float(cx), 1), "y": round(float(cy), 1), "areaM2": round(len(cells) * cell * cell, 1),
                        "heightM": round(float(np.max(hs)), 1), "lengthM": round(float(ext), 1)})
    out.sort(key=lambda s: math.hypot(s["x"], s["y"]))
    return out[:60]


def find_trees(chm, x0, y0, cell, exclude):
    """Treetops: local maxima of the canopy height model taller than 3 m, at least 3 m apart."""
    ny, nx = chm.shape
    c = np.nan_to_num(chm, nan=0.0)
    p = np.pad(c, 2, constant_values=0)
    win = np.stack([p[2 + dy:2 + dy + ny, 2 + dx:2 + dx + nx] for dy in range(-2, 3) for dx in range(-2, 3)])
    peaks = (c >= win.max(axis=0)) & (c > 3)
    js, is_ = np.nonzero(peaks)
    order = np.argsort(-c[js, is_])
    trees = []
    for k in order:
        j, i = js[k], is_[k]
        x, y, h = x0 + (i + 0.5) * cell, y0 + (j + 0.5) * cell, float(c[j, i])
        if any(math.hypot(x - t["x"], y - t["y"]) < 3 for t in trees):
            continue
        if exclude(x, y):
            continue
        # Crown radius: where the canopy drops below 60 % of the top, averaged over 8 directions.
        radii = []
        for ang in range(0, 360, 45):
            dx, dy = math.cos(math.radians(ang)), math.sin(math.radians(ang))
            r = 0.0
            while r < 15:
                r += cell
                ii, jj = int(i + dx * r / cell), int(j + dy * r / cell)
                if not (0 <= ii < nx and 0 <= jj < ny) or c[jj, ii] < 0.6 * h:
                    break
            radii.append(r)
        trees.append({"x": round(x, 1), "y": round(y, 1), "heightM": round(h, 1), "crownRadiusM": round(float(np.mean(radii)), 1)})
        if len(trees) >= 400:
            break
    return trees


def main():
    global UA
    raw_in = sys.stdin.buffer.read().decode("utf-8")
    args = json.loads(raw_in)
    UA = str(args.get("user_agent") or UA)
    lat, lon, R = args["lat"], args["lon"], float(args.get("radius", 60))
    out = os.path.join(args["out"], "lidar")
    os.makedirs(out, exist_ok=True)
    fp = [tuple(p) for p in args.get("footprint") or []]

    import laspy
    from pyproj import CRS, Transformer

    say("Finding USGS lidar surveys…")
    try:
        surveys = find_surveys(lat, lon, R)
    except Exception as e:  # noqa: BLE001
        fail(f"The National Map lidar search failed: {e}")
    if not surveys:
        fail("USGS has no lidar point cloud here.")
    xs, ys, zs, cs = [], [], [], []
    paths = []
    notes = []
    # The Entwine copy on AWS sends only the pieces around the house, in seconds. The tile server
    # (rockyweb) sends whole tiles of 20-180 MB and rate-limits, so a survey that is only there is
    # used only when no survey here is on the cloud copy.
    ept, survey = None, ""
    skipped = []
    for tiles in surveys:
        for name in ept_name(tiles[0]):
            try:
                say(f"Reading lidar survey {name} from the USGS cloud copy…")
                ept = read_ept(name, lat, lon, R)
                if ept is not None:
                    survey = name
                    break
            except Exception as e:  # noqa: BLE001
                say(f"{name} isn't on the USGS cloud copy ({type(e).__name__})")
        if ept is not None:
            break
        skipped.append(tiles)
    if ept is not None:
        xs, ys, zs, cs = [ept[0]], [ept[1]], [ept[2]], [ept[3]]
        if skipped:
            newer = skipped[0]
            notes.append(f"A newer survey, {survey_name(newer[0])} ({survey_year(newer)}), covers this spot, but USGS offers it only as whole-tile downloads "
                         f"({sum((t.get('sizeInBytes') or 0) for t in newer) / 1e6:.0f} MB here), so this capture used {survey} ({survey_year(tiles)}), "
                         f"which reads in seconds. Anything built or planted since then won't be in the lidar.")
    else:
        tiles = surveys[0]
        survey = survey_name(tiles[0])
        total = sum((t.get("sizeInBytes") or 0) for t in tiles)
        say(f"No survey here is on the USGS cloud copy; downloading {len(tiles)} tile{'s' if len(tiles) != 1 else ''} of {survey}"
            + (f" ({total / 1e6:.0f} MB)" if total else "") + "…")
        for k, it in enumerate(tiles):
            try:
                paths.append(download(it, args["cache"], f"lidar tile {k + 1} of {len(tiles)}"))
            except Exception as e:  # noqa: BLE001
                fail(f"Downloading {it['downloadURL']} failed: {e}")
    for path in paths:
        say(f"Reading {os.path.basename(path)}…")
        with laspy.open(path) as f:
            crs = f.header.parse_crs()
            if crs is None:
                continue
            horiz = crs.sub_crs_list[0] if crs.is_compound else crs
            hu = unit_factor(horiz, 0)
            vu = unit_factor(crs.sub_crs_list[1], 0) if crs.is_compound and len(crs.sub_crs_list) > 1 else hu
            tr = Transformer.from_crs(CRS.from_epsg(4326), horiz, always_xy=True)
            e0, n0 = tr.transform(lon, lat)
            e1, n1 = tr.transform(lon, lat + 0.001)
            conv = math.atan2(e1 - e0, n1 - n0)  # grid north vs true north
            ca, sa = math.cos(conv), math.sin(conv)
            r_units = R / hu
            for pts in f.chunk_iterator(3_000_000):
                X = np.asarray(pts.x)
                Y = np.asarray(pts.y)
                near = (np.abs(X - e0) < r_units) & (np.abs(Y - n0) < r_units)
                if not near.any():
                    continue
                dx = (X[near] - e0) * hu
                dy = (Y[near] - n0) * hu
                keep = dx * dx + dy * dy < R * R
                dx, dy = dx[keep], dy[keep]
                # Rotate grid axes onto true east/north.
                xs.append(dx * ca - dy * sa)
                ys.append(dx * sa + dy * ca)
                zs.append(np.asarray(pts.z)[near][keep] * vu)
                cs.append(np.asarray(pts.classification)[near][keep])
    if not xs:
        fail("The lidar tiles don't cover this point.")
    x, y, z, cls = (np.concatenate(a) for a in (xs, ys, zs, cs))
    withheld_noise = (cls == 7) | (cls == 18)
    x, y, z, cls = x[~withheld_noise], y[~withheld_noise], z[~withheld_noise], cls[~withheld_noise]
    say(f"{len(x):,} lidar points within {R:.0f} m")

    ground = cls == 2
    if ground.sum() < 50:
        fail("The lidar has too few ground points here.")
    cell = 1.0
    x0 = y0 = -R
    n = int(2 * R / cell)
    dtm = fill_holes(grid_stat(x[ground], y[ground], z[ground], x0, y0, cell, n, n, "mean"))

    def ground_at(px, py):
        i = np.clip(((px - x0) / cell).astype(int), 0, n - 1)
        j = np.clip(((py - y0) / cell).astype(int), 0, n - 1)
        return dtm[j, i]

    # Ground level at the house: median of the bare earth just around the footprint.
    if fp:
        fx, fy = np.array([p[0] for p in fp]), np.array([p[1] for p in fp])
        ring = []
        cx, cy = fx.mean(), fy.mean()
        for px, py in fp:
            d = math.hypot(px - cx, py - cy) or 1
            ring.append((px + (px - cx) / d * 2.5, py + (py - cy) / d * 2.5))
        z0 = float(np.median(ground_at(np.array([p[0] for p in ring]), np.array([p[1] for p in ring]))))
    else:
        z0 = float(np.median(dtm[n // 2 - 3:n // 2 + 3, n // 2 - 3:n // 2 + 3]))

    hag = z - ground_at(x, y)  # height above ground
    building = None
    if len(fp) >= 3:
        inside = points_in_polygon(x, y, fp)
        roof = inside & (hag > 2.0) & ((cls == 6) | (cls == 1) | (cls >= 3) & (cls <= 5))
        if (inside & (cls == 6)).sum() > 30:
            roof = inside & (cls == 6) & (hag > 1.5)
        if roof.sum() > 20:
            rz = z[roof] - z0
            # Eaves: roof points within 1.2 m of the outline's edges.
            edge_d = np.full(roof.sum(), np.inf)
            rx, ry = x[roof], y[roof]
            for k in range(len(fp)):
                ax, ay = fp[k]
                bx, by = fp[(k + 1) % len(fp)]
                vx, vy = bx - ax, by - ay
                L2 = vx * vx + vy * vy or 1e-9
                t = np.clip(((rx - ax) * vx + (ry - ay) * vy) / L2, 0, 1)
                edge_d = np.minimum(edge_d, np.hypot(rx - (ax + t * vx), ry - (ay + t * vy)))
            eave_pts = rz[edge_d < 1.2]
            building = {
                "groundZ": round(z0, 2),
                "ridgeM": round(float(np.percentile(rz, 99.5)), 2),
                "eaveM": round(float(np.percentile(eave_pts, 25)), 2) if len(eave_pts) > 10 else None,
                "meanRoofM": round(float(np.mean(rz)), 2),
                "roofPoints": int(roof.sum()),
                "roofPlanes": roof_planes(rx, ry, rz),
            }

    # Canopy: vegetation (or unclassified non-building) points above 2 m, outside buildings.
    veg = ((cls >= 3) & (cls <= 5)) | ((cls == 1) & (hag > 2))
    others = [[tuple(p) for p in b] for b in args.get("buildings") or [] if len(b) >= 3]
    # Grow outlines so eaves, porches and gutters don't read as canopy: more for the house itself,
    # whose recorded outline often leaves out the entry and porch roofs.
    for poly, grow in ([(fp, 2.5)] if len(fp) >= 3 else []) + [(o, 1.5) for o in others]:
        cx = sum(p[0] for p in poly) / len(poly)
        cy = sum(p[1] for p in poly) / len(poly)
        grown = [(px + (px - cx) / (math.hypot(px - cx, py - cy) or 1) * grow, py + (py - cy) / (math.hypot(px - cx, py - cy) or 1) * grow) for px, py in poly]
        veg &= ~points_in_polygon(x, y, grown)
    chm = grid_stat(x[veg], y[veg], hag[veg], x0, y0, cell, n, n, "max")
    bld_mask = cls == 6

    def near_building(px, py):
        if not bld_mask.any():
            return False
        d2 = (x[bld_mask] - px) ** 2 + (y[bld_mask] - py) ** 2
        return bool((d2 < 1.0).any())

    trees = find_trees(chm, x0, y0, cell, near_building)
    lot = [tuple(p) for p in args.get("lot") or []]
    canopy_on_lot = None
    if len(lot) >= 3:
        for t in trees:
            t["onLot"] = bool(points_in_polygon(np.array([t["x"]]), np.array([t["y"]]), lot)[0])
        gx = x0 + (np.arange(n) + 0.5) * cell
        GX, GY = np.meshgrid(gx, gx)
        in_lot = points_in_polygon(GX.ravel(), GY.ravel(), lot).reshape(n, n)
        if in_lot.any():
            canopy = np.count_nonzero((np.nan_to_num(chm, nan=0) > 3) & in_lot)
            canopy_on_lot = round(canopy / float(np.count_nonzero(in_lot)) * 100, 1)
    shrubs = find_shrubs(x, y, hag, cls, veg_mask=veg, x0=x0, y0=y0, n=n, cell=cell)
    say(f"Found {len(trees)} trees and {len(shrubs)} shrub masses")

    # Files, in the local frame with z from the ground at the house.
    keep = np.ones(len(x), dtype=bool)
    if len(x) > 1_500_000:
        keep = np.random.default_rng(1).random(len(x)) < 1_500_000 / len(x)
    write_ply(os.path.join(out, "points.ply"), x[keep], y[keep], z[keep] - z0, cls[keep])
    write_obj(os.path.join(out, "terrain_1m.obj"), dtm - z0, x0, y0, cell)

    classes = {str(int(k)): int(v) for k, v in zip(*np.unique(cls, return_counts=True))}
    result = {"survey": survey, "tiles": [os.path.basename(p) for p in paths] or ["usgs-lidar-public (Entwine)"], "radiusM": R, "pointCount": int(len(x)),
              "classes": classes, "groundZ": round(z0, 2), "terrainRangeM": round(float(np.nanmax(dtm) - np.nanmin(dtm)), 2),
              "building": building, "trees": trees, "shrubs": shrubs, "canopyOnLotPercent": canopy_on_lot, "files": ["lidar/points.ply", "lidar/terrain_1m.obj", "lidar/summary.json"],
              "notes": notes}
    with open(os.path.join(out, "summary.json"), "w", encoding="utf-8") as f:
        json.dump(result, f, indent=1)
    print(json.dumps({"result": result}), flush=True)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as e:  # noqa: BLE001
        fail(f"{type(e).__name__}: {e}")
