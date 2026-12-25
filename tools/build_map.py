"""Generează datele offline ale aplicației, în assets/map/.

Utilizare: python build_map.py <dosar_overture> <dosar_dem> <dosar_ieșire>

Intrare: fișierele .parquet de la fetch_overture.py și N47E024.hgt, N47E025.hgt.
Ieșire:
  tiles.bin   dale WebP de 512 px (index + date, vezi write_pack)
  dem.bin     grilă de altitudini (antet + int16)
  trails.json graful de poteci și drumuri
  pois.json   vârfuri, șei, izvoare, lacuri etc.
"""
import json
import math
import multiprocessing as mp
import pathlib
import struct
import sys
import io

import contourpy
import numpy as np
import pyarrow.parquet as pq
import shapely
import shapely.ops
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

WEST, SOUTH, EAST, NORTH = 24.48, 47.40, 25.08, 47.70
ZOOMS = range(10, 15)
TILE = 512
META = 2  # dale pe latura unui bloc randat
SS = 2  # supraeșantionare pentru margini netede
PAD = 32
STEP = 1 / 3600

OV, DEM_DIR, OUT = (pathlib.Path(p) for p in sys.argv[1:4])


# --- Relief ---------------------------------------------------------------

def load_dem():
    a, b = (
        np.frombuffer((DEM_DIR / f"N47E{lon:03}.hgt").read_bytes(), ">i2").reshape(3601, 3601)
        for lon in (24, 25)
    )
    return np.hstack([a[:, :-1], b]).astype(np.float32)


DEM = load_dem()
SMOOTH = ndimage.gaussian_filter(DEM, 1.1)


def sample(grid, lon, lat):
    return ndimage.map_coordinates(
        grid, [(48 - np.asarray(lat)) / STEP, (np.asarray(lon) - 24) / STEP], order=1, mode="nearest"
    )


# --- Proiecție Web Mercator, în pixeli globali ----------------------------

def project(lon, lat, z):
    size = TILE * 2**z
    x = (np.asarray(lon) + 180) / 360 * size
    s = np.sin(np.radians(lat))
    y = (0.5 - np.log((1 + s) / (1 - s)) / (4 * math.pi)) * size
    return x, y


def unproject(x, y, z):
    size = TILE * 2**z
    lon = np.asarray(x) / size * 360 - 180
    lat = np.degrees(np.arctan(np.sinh(math.pi * (1 - 2 * np.asarray(y) / size))))
    return lon, lat


# --- Date vectoriale ------------------------------------------------------

def rows(kind):
    for r in pq.read_table(OV / f"{kind}.parquet").to_pylist():
        r["geom"] = shapely.from_wkb(r["geometry"])
        r["name"] = (r.get("names") or {}).get("primary")
        yield r


def polygons(geom):
    if geom.geom_type == "Polygon":
        return [geom]
    if geom.geom_type == "MultiPolygon":
        return list(geom.geoms)
    return []


AREA_COLORS = {
    "farmland": (240, 234, 208), "meadow": (226, 236, 196), "grass": (226, 236, 196),
    "grassland": (226, 236, 196), "residential": (226, 218, 212),
    "forest": (188, 214, 168), "wood": (188, 214, 168),
    "heath": (208, 220, 170), "scrub": (202, 218, 166), "wetland": (200, 222, 214),
}
AREA_ORDER = list(AREA_COLORS)
WATER = (112, 170, 214)
ROADS = {
    "primary": (5, (240, 190, 90)), "secondary": (5, (240, 190, 90)),
    "tertiary": (4, (250, 224, 140)), "unclassified": (3, (255, 255, 255)),
    "residential": (3, (255, 255, 255)), "living_street": (3, (255, 255, 255)),
    "service": (2, (255, 255, 255)),
}


def load_features():
    areas, lines = [], []
    for kind in ("land", "land_use"):
        for r in rows(kind):
            if r["class"] in AREA_COLORS:
                for p in polygons(r["geom"]):
                    areas.append((AREA_ORDER.index(r["class"]), p, AREA_COLORS[r["class"]]))
            elif r["class"] == "cliff" and r["geom"].geom_type == "LineString":
                lines.append(("cliff", r["geom"], None))
            elif r["class"] == "national_park":
                for p in polygons(r["geom"]):
                    lines.append(("park", shapely.LineString(p.exterior), None))
    for r in rows("water"):
        for p in polygons(r["geom"]):
            areas.append((99, p, WATER))
        if r["geom"].geom_type == "LineString":
            lines.append(("river" if r["class"] == "river" else "stream", r["geom"], None))
    for r in rows("segment"):
        if r["class"] in ROADS:
            lines.append((r["class"], r["geom"], None))
    for r in rows("infrastructure"):
        if r["class"] == "chair_lift":
            lines.append(("lift", r["geom"], None))
    areas.sort(key=lambda a: a[0])
    return areas, lines


def load_contours():
    r0, r1 = int((48 - NORTH - 0.03) / STEP), int((48 - SOUTH + 0.03) / STEP)
    c0, c1 = int((WEST - 24 - 0.05) / STEP), int((EAST - 24 + 0.05) / STEP)
    z = ndimage.zoom(SMOOTH[r0:r1, c0:c1], 2, order=3, grid_mode=False)
    lat = np.linspace(48 - r0 * STEP, 48 - (r1 - 1) * STEP, z.shape[0])
    lon = np.linspace(24 + c0 * STEP, 24 + (c1 - 1) * STEP, z.shape[1])
    gen = contourpy.contour_generator(lon, lat, z)
    out = []
    for level in range(400, 2320, 20):
        for pts in gen.lines(level):
            if len(pts) > 24:
                out.append((level, shapely.LineString(pts).simplify(0.00002)))
    return out


def contour_labels(contours):
    """Poziții fixe pentru cifre, ca să nu fie tăiate la marginea dalelor."""
    labels = []
    for level, line in contours:
        if level % 100:
            continue
        spacing = 0.035
        for i in range(int(line.length / spacing + 0.5)):
            at = (i + 0.5) * spacing
            p, q = line.interpolate(at - 0.0006), line.interpolate(at + 0.0006)
            c = line.interpolate(at)
            angle = math.degrees(math.atan2((q.y - p.y) / 0.676, q.x - p.x))
            if angle > 90:
                angle -= 180
            elif angle < -90:
                angle += 180
            labels.append((c.x, c.y, angle, str(level)))
    return labels


AREAS, LINES = load_features()
CONTOURS = load_contours()
LABELS = contour_labels(CONTOURS)
AREA_TREE = shapely.STRtree([a[1] for a in AREAS])
LINE_TREE = shapely.STRtree([a[1] for a in LINES])
CONTOUR_TREE = shapely.STRtree([c[1] for c in CONTOURS])


# --- Randare --------------------------------------------------------------

def dashed(draw, pts, dash, gap, fill, width):
    on, left = True, dash
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        length = math.hypot(x1 - x0, y1 - y0)
        at = 0.0
        while length - at > 1e-6:
            step = min(left, length - at)
            if on:
                a, b = at / length, (at + step) / length
                draw.line(
                    [(x0 + (x1 - x0) * a, y0 + (y1 - y0) * a),
                     (x0 + (x1 - x0) * b, y0 + (y1 - y0) * b)], fill=fill, width=width)
            at += step
            left -= step
            if left <= 1e-6:
                on, left = not on, gap if on else dash


def render_meta(job):
    z, tx, ty, nx, ny = job
    x0, y0 = tx * TILE - PAD, ty * TILE - PAD
    w, h = nx * TILE + 2 * PAD, ny * TILE + 2 * PAD
    corner = unproject([x0, x0 + w], [y0 + h, y0], z)
    box = shapely.box(corner[0][0], corner[1][0], corner[0][1], corner[1][1])

    def px(coords):
        c = np.asarray(coords)
        x, y = project(c[:, 0], c[:, 1], z)
        return list(zip(((x - x0) * SS).tolist(), ((y - y0) * SS).tolist()))

    img = Image.new("RGB", (w * SS, h * SS), (238, 236, 218))
    draw = ImageDraw.Draw(img)
    for i in sorted(AREA_TREE.query(box)):
        _, poly, color = AREAS[i]
        if color == WATER:
            continue
        # Golurile din poligon sunt redate cu o mască.
        if poly.interiors:
            mask = Image.new("1", img.size, 0)
            md = ImageDraw.Draw(mask)
            md.polygon(px(poly.exterior.coords), fill=1)
            for hole in poly.interiors:
                md.polygon(px(hole.coords), fill=0)
            img.paste(color, mask=mask)
        else:
            draw.polygon(px(poly.exterior.coords), fill=color)

    # Umbrirea reliefului.
    gx, gy = np.meshgrid(np.arange(w) + x0 + 0.5, np.arange(h) + y0 + 0.5)
    lon, lat = unproject(gx, gy, z)
    ele = sample(SMOOTH, lon, lat)
    metres = 40075016.7 * math.cos(math.radians(47.55)) / (TILE * 2**z)
    dy, dx = np.gradient(ele, metres)
    slope = np.arctan(1.3 * np.hypot(dx, dy))
    aspect = np.arctan2(dy, -dx)
    sun, alt = math.radians(135), math.radians(45)
    shade = math.sin(alt) * np.cos(slope) + math.cos(alt) * np.sin(slope) * np.cos(sun - aspect)
    k = np.clip(0.62 + 0.55 * shade, 0.5, 1.12)
    k_img = Image.fromarray(k.astype(np.float32)).resize(img.size, Image.BILINEAR)
    arr = np.asarray(img, np.float32) * np.asarray(k_img)[..., None]
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    draw = ImageDraw.Draw(img)

    # Curbe de nivel.
    every = {10: 0, 11: 200, 12: 100, 13: 40, 14: 20}[z]
    if every:
        for i in CONTOUR_TREE.query(box):
            level, line = CONTOURS[i]
            if level % every:
                continue
            major = level % (200 if z == 13 else 100) == 0 and z >= 13
            draw.line(px(line.coords), fill=(146, 104, 62) if major else (184, 150, 108),
                      width=3 if major else 1)

    for i in AREA_TREE.query(box):
        _, poly, color = AREAS[i]
        if color == WATER:
            draw.polygon(px(poly.exterior.coords), fill=WATER, outline=(70, 130, 180))

    scale = {10: 0.5, 11: 0.6, 12: 0.8, 13: 1.0, 14: 1.6}[z]
    found = [LINES[i] for i in LINE_TREE.query(box)]
    for kind, line, _ in found:
        if kind == "river" or (kind == "stream" and z >= 12):
            width = 3 if kind == "river" else 1.5
            draw.line(px(line.coords), fill=(84, 146, 200), width=max(1, round(width * scale * SS)),
                      joint="curve")
    roads = [f for f in found if f[0] in ROADS and (z >= 13 or ROADS[f[0]][0] >= 4)]
    for casing in (True, False):
        for kind, line, _ in roads:
            width, color = ROADS[kind]
            draw.line(px(line.coords), fill=(140, 130, 120) if casing else color,
                      width=max(1, round(width * scale * SS)) + (2 * SS if casing else 0),
                      joint="curve")
    for kind, line, _ in found:
        if kind == "cliff" and z >= 13:
            draw.line(px(line.coords), fill=(90, 84, 80), width=2 * SS)
        elif kind == "park":
            dashed(draw, px(line.coords), 14 * SS, 8 * SS, (80, 150, 80), 2 * SS)
        elif kind == "lift" and z >= 13:
            dashed(draw, px(line.coords), 6 * SS, 3 * SS, (60, 60, 60), SS)

    if z == 14:
        font = ImageFont.load_default(size=17 * SS)
        for lx, ly, angle, text in LABELS:
            if not box.contains(shapely.Point(lx, ly)):
                continue
            cx, cy = px([(lx, ly)])[0]
            tag = Image.new("RGBA", (60 * SS, 24 * SS), (0, 0, 0, 0))
            ImageDraw.Draw(tag).text(
                (30 * SS, 12 * SS), text, font=font, anchor="mm", fill=(120, 80, 44, 255),
                stroke_width=2 * SS, stroke_fill=(244, 240, 224, 235))
            tag = tag.rotate(angle, expand=True, resample=Image.BICUBIC)
            img.paste(tag, (round(cx - tag.width / 2), round(cy - tag.height / 2)), tag)

    img = img.resize((w, h), Image.LANCZOS)
    out = []
    for i in range(nx):
        for j in range(ny):
            left, top = PAD + i * TILE, PAD + j * TILE
            buf = io.BytesIO()
            img.crop((left, top, left + TILE, top + TILE)).save(buf, "WEBP", quality=68, method=5)
            out.append((z, tx + i, ty + j, buf.getvalue()))
    return out


def tile_jobs():
    for z in ZOOMS:
        x0, y0 = (int(v // TILE) for v in project(WEST, NORTH, z))
        x1, y1 = (int(v // TILE) for v in project(EAST, SOUTH, z))
        for tx in range(x0, x1 + 1, META):
            for ty in range(y0, y1 + 1, META):
                yield z, tx, ty, min(META, x1 + 1 - tx), min(META, y1 + 1 - ty)


def write_pack(tiles, path):
    """Little-endian: "RDN1", număr dale, apoi (z, x, y, offset, lungime) uint32 și datele."""
    tiles.sort(key=lambda t: t[:3])
    offset = 8 + 20 * len(tiles)
    index, blobs = [], []
    for z, x, y, data in tiles:
        index.append(struct.pack("<5I", z, x, y, offset, len(data)))
        blobs.append(data)
        offset += len(data)
    path.write_bytes(b"RDN1" + struct.pack("<I", len(tiles)) + b"".join(index + blobs))


def write_dem(path):
    """Little-endian: lățime, înălțime (int32), vest, nord, pas (float64), apoi int16."""
    r0, r1 = round((48 - NORTH) / STEP), round((48 - SOUTH) / STEP)
    c0, c1 = round((WEST - 24) / STEP), round((EAST - 24) / STEP)
    grid = DEM[r0:r1 + 1:2, c0:c1 + 1:2].astype("<i2")
    head = struct.pack("<2i3d", grid.shape[1], grid.shape[0], WEST, NORTH, 2 * STEP)
    path.write_bytes(head + grid.tobytes())


# --- Graful de poteci -----------------------------------------------------

TRAIL_CLASSES = {"path", "footway", "steps", "bridleway", "track"}
MARK_SHAPES = {"bandă": "banda", "banda": "banda", "cruce": "cruce", "punct": "punct",
               "triunghi": "triunghi"}
MARK_COLORS = {"roș": "rosu", "ros": "rosu", "albastr": "albastru", "galben": "galben"}


def parse_marks(name):
    """Marcajele turistice menționate în numele potecii, de ex. "Bandă Roșie"."""
    words = (name or "").lower().replace("(", " ").replace(")", " ").replace("/", " ").split()
    marks = []
    for a, b in zip(words, words[1:]):
        color = next((v for k, v in MARK_COLORS.items() if b.startswith(k)), None)
        if a in MARK_SHAPES and color:
            marks.append(f"{MARK_SHAPES[a]}_{color}")
    # "Intersecție Punct Roșu - ... (Bandă Roșie)": marcajul potecii este ultimul.
    if len(marks) > 1 and "intersecție" in words:
        marks = marks[-1:]
    return sorted(set(marks))


def write_trails(path):
    nodes, coords, edges = {}, [], []

    def node(key, pt):
        if key not in nodes:
            nodes[key] = len(coords)
            coords.append([round(pt.x, 6), round(pt.y, 6)])
        return nodes[key]

    for r in rows("segment"):
        cls = r["class"]
        if r["subtype"] != "road" or not (cls in TRAIL_CLASSES or cls in ROADS or cls == "unknown"):
            continue
        line = r["geom"]
        name = r["name"]
        low = (name or "").lower()
        winter = "winter" in low or "iarn" in low
        stops = sorted({(c["at"], c["connector_id"]) for c in r["connectors"]})
        for (a, ka), (b, kb) in zip(stops, stops[1:]):
            if b - a <= 0:
                continue
            part = shapely.ops.substring(line, a, b, normalized=True)
            if part.geom_type != "LineString":
                continue
            i, j = node(ka, part.interpolate(0)), node(kb, part.interpolate(1, normalized=True))
            pts = [[round(x, 6), round(y, 6)] for x, y in part.simplify(0.00001).coords]
            edge = {"a": i, "b": j, "k": cls if cls in TRAIL_CLASSES else "road", "p": pts}
            if name:
                edge["n"] = name
            marks = parse_marks(name)
            if marks:
                edge["m"] = marks
            if winter:
                edge["w"] = 1
            edges.append(edge)
    path.write_text(json.dumps({"nodes": coords, "edges": edges}, ensure_ascii=False,
                               separators=(",", ":")))
    return edges


def write_pois(path):
    pois = []

    def add(kind, r, geom=None):
        p = (geom or r["geom"]).representative_point()
        if not (WEST <= p.x <= EAST and SOUTH <= p.y <= NORTH):
            return
        ele = r.get("elevation")
        poi = {"k": kind, "x": round(p.x, 6), "y": round(p.y, 6)}
        if r["name"]:
            poi["n"] = r["name"]
        if ele:
            poi["e"] = int(ele)
        pois.append(poi)

    for r in rows("land"):
        if r["class"] in ("peak", "saddle") and r["name"]:
            add(r["class"], r)
        elif r["class"] == "cave_entrance":
            add("cave", r)
    for r in rows("water"):
        if r["class"] == "spring":
            add("spring", r)
        elif r["class"] == "waterfall":
            add("waterfall", r)
        elif r["name"] and polygons(r["geom"]) and r["class"] != "swimming_pool":
            add("lake", r)
    for r in rows("infrastructure"):
        tags = dict(r["source_tags"] or [])
        if r["class"] == "drinking_water":
            add("spring", r)
        elif r["class"] == "camp_site":
            add("camp", r)
        elif r["class"] == "parking":
            add("parking", r)
        elif r["class"] in ("alpine_hut", "wilderness_hut", "shelter"):
            add("hut", r)
        elif r["class"] == "information" and tags.get("information") == "guidepost":
            add("guidepost", r)
    for r in rows("building"):
        # Doar adăposturile din munte; pensiunile din sate nu sunt refugii.
        low = (r["name"] or "").lower()
        c = r["geom"].centroid
        high = float(sample(DEM, [c.x], [c.y])[0]) > 1200
        if low.startswith("refugiu") or (r["class"] == "shelter" and high):
            add("hut", r)
        elif low.startswith(("fosta caban", "stâna", "stația meteo")):
            add("building", r)
    for r in rows("division"):
        if r["subtype"] == "locality" and r["geom"].geom_type == "Point":
            add("village", r)
    path.write_text(json.dumps(pois, ensure_ascii=False, separators=(",", ":")))
    return pois


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    write_dem(OUT / "dem.bin")
    edges = write_trails(OUT / "trails.json")
    pois = write_pois(OUT / "pois.json")
    print(len(edges), "muchii,", len(pois), "repere", flush=True)
    with mp.get_context("fork").Pool() as pool:
        tiles = [t for group in pool.imap_unordered(render_meta, list(tile_jobs())) for t in group]
    write_pack(tiles, OUT / "tiles.bin")
    print(len(tiles), "dale,", (OUT / "tiles.bin").stat().st_size // 1024, "KB")


if __name__ == "__main__":
    main()
