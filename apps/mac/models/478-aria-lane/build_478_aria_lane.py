"""
478 Aria Lane, Webster NY - re-creation of the house, garage, driveway, road, lawn, slope and trees.

Run (builds the scene, saves the .blend next to this script):
    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python build_478_aria_lane.py
Add "-- --render" to also render the 16 Apple 3D Flyover camera positions into ./renders/.

Units: meters. Axes: x east, y north, z up (Blender default). Origin = the geocoded point
(on the driveway, ~20 m east and ~7 m south of the house center), as the photos are centered there.

How the numbers were obtained (see the notes block at the bottom of this file):
  * Footprint, driveway, road and lawn positions: traced from aerial/esri_top_down.jpg (0.22 m/px,
    scale checked against a 4.5 m car) and aerial/apple_satellite_top_down.jpg (~8 px/m, i.e. ~300 m
    square, NOT the 80 m stated in context.md; checked against the same car and the Esri image).
  * Ground slope: from metadata.json (1.84 % falling toward the north).
  * Heights and roof pitch: NOT measured. Estimated for a two-story house (~3 m per floor) and checked
    against the 3D Flyover photos. Treat them as the least certain numbers.
"""
import bpy
import bmesh
import math
import os
import random
import sys
import numpy as np
from mathutils import Vector

# =====================================================================================
# KEY DIMENSIONS - edit these first
# =====================================================================================
HERE = os.path.dirname(os.path.abspath(__file__))
# Property capture folder (aerial/, 3d-orbit/). Not in git: the imagery is covered by its providers' terms.
PROPERTY_DIR = os.environ.get("PROPERTY_DIR") or os.path.join(
    os.path.expanduser("~"), "Documents", "Landscape Logics Property Captures", "478 aria lane, webster ny.landscapelogics")
RENDER_DIR = os.path.join(HERE, "renders")
BLEND_PATH = os.path.join(HERE, "house_478_aria_lane.blend")

# House reference point (world XY, meters from the geocoded origin) and the house's rotated frame.
# Local frame (u, v): u runs along the house's long axis (HOUSE_HEADING_DEG from east toward north),
# v runs across it. The front (entry + garage) faces the -v side, i.e. south-east.
HOUSE_CENTER = (-19.2, 7.2)
HOUSE_HEADING_DEG = 37.0

# Main body footprints in local (u0, u1, v0, v1), meters. Traced from the Apple satellite view.
CORE = (-12.9, 5.2, -6.2, 5.4)            # two-story main body (hip-ish roof, ridge along u)
NORTH_WING = (-0.3, 5.2, 5.4, 9.0)         # two-story north projection (gable, ridge along v)
GARAGE = (5.2, 11.3, -6.1, 2.0)            # attached two-car garage, front (doors) faces -v
FRONT_PORCH = (-9.0, -6.0, -8.2, -6.2)     # covered entry projecting from the front

# Heights (estimated)
FLOOR_HEIGHT = 2.9                         # per story, used for window placement
MAIN_EAVE = 5.9                            # wall top of two-story parts
CORE_RIDGE = 9.3
NORTH_RIDGE = 8.6
GARAGE_EAVE = 3.2
GARAGE_RIDGE = 6.0
PORCH_EAVE = 4.2
PORCH_RIDGE = 6.6
PLINTH_H = 0.9                             # stone base
ROOF_OVERHANG = 0.5

# Driveway (world XY polyline), from the garage front to the street. Width in meters.
DRIVEWAY_WIDTH = 5.0
DRIVEWAY_PTS = [(-8.9, 7.3), (-6.5, 5.0), (-3.0, 2.5), (-1.5, 0.0), (0.5, -4.0),
                (2.5, -8.0), (3.0, -11.5), (2.9, -14.4)]

# Front walk (house-local u, v), from the front door toward the driveway.
WALK_WIDTH = 1.5
WALK_LOCAL_PTS = [(-7.5, -8.4), (-6.0, -11.0), (-2.5, -13.0), (1.0, -14.0)]  # kept only for the keep-clear zone
# Hardscape traced as polygons (world XY, meters) from the 30 px/m aerial zoom of the front and back grounds.
PAVING = [  # light stone: patio strip beside the house wall, walk south-west, landing at the porch
    [(-14.7, 4.3), (-13.2, 4.0), (-10.0, 0.7), (-10.7, 0.0), (-13.2, -0.3), (-14.7, -0.3)],
    [(-19.7, -0.3), (-14.3, -0.3), (-15.3, -4.7), (-20.0, -5.3)],
    [(-24.7, -4.0), (-20.0, -3.5), (-20.0, -5.5), (-24.7, -5.5)],
]
MULCH = [  # dark bed along the north-west wall where the spa covers sit (estimated; check the blend)
    [(-33.0, 3.5), (-21.5, 12.5), (-24.1, 15.7), (-35.4, 6.7)],
]

# Aria Lane (world XY centerline) and road width. The road is ~15 m from the geocode (metadata).
ROAD_WIDTH = 7.5
# Centerline re-traced from the Apple aerial: midpoints of the north and south curb lines, 1 m grid checked.
ROAD_PTS = [(-19.5, -42.0), (-15.2, -36.5), (-10.25, -30.8), (-5.25, -26.55), (-0.25, -22.6),
            (4.75, -18.6), (11.0, -15.5), (16.0, -13.3), (22.25, -11.0), (28.5, -9.2),
            (34.75, -7.25), (44.0, -5.0)]

# Terrain: 1.84 % grade, falling toward the north (metadata.json: downhillBearingDeg 354.9).
GROUND_GRADE = 0.01837
DOWNHILL_BEARING_DEG = 354.88

# Trees and other site objects (world XY)
# Landscape, traced from aerial/apple_satellite_top_down.jpg (8 px/m) with a 1 m metric grid.
# Each tree: (x, y, height, canopy radius, kind). Kinds: deciduous, red (purple-leaf), conifer.
SITE_TREES = [
    (4.0, 5.7, 9.5, 3.6, "deciduous"),     # large shade tree on the lawn right of the driveway (mulch ring)
    (7.0, 9.0, 9.0, 3.8, "deciduous"),     # tree on the lawn north-east of the driveway
    (-11.4, -19.9, 8.0, 3.0, "deciduous"), # dark tree in the front lawn beside the road
    (-20.8, -25.2, 13.0, 5.5, "deciduous"),# large tree on the front lawn, south-west of the walk
    (-24.3, -10.6, 3.6, 2.8, "red"),       # large purple-leaf shrub/small tree south-west of the front walk
    (-5.8, 14.2, 7.0, 1.8, "blue_spruce"), # blue spruce north-east of the house, beside the lawn bed
    (-6.4, 16.2, 2.6, 1.4, "dark"),        # dark evergreen shrub at the north-east corner of the house
    (-38.0, 14.0, 13.0, 4.2, "deciduous"), # large light-green tree west of the house
    (-25.0, -10.5, 11.0, 3.0, "conifer"),  # dark evergreens south-west of the front walk
    (-27.5, -7.0, 10.0, 2.8, "conifer"),
    (-28.5, -12.5, 9.0, 2.5, "conifer"),
    (-33.0, -9.5, 12.0, 3.2, "deciduous"),
    (-35.0, 0.0, 13.0, 3.8, "deciduous"),
    (-39.5, -6.0, 12.0, 3.5, "conifer"),
]
# Foundation and bed shrubs: (x, y, radius, height)
SHRUBS = [  # (x, y, radius, height, color) - positions checked against the 30 px/m aerial zoom
    # front foundation bed beside the entry walk (dark mulch rings in the aerial)
    (-14.5, 1.7, 0.9, 1.2, "dark"), (-11.8, 1.2, 0.8, 1.1, "dark"), (-11.0, 0.5, 0.8, 1.0, "dark"),
    # front-left foundation bed and corner planting beside the walk
    (-16.4, -1.0, 0.9, 1.1, "dark"), (-20.9, -2.3, 0.8, 1.0, "dark"), (-21.8, -3.1, 0.9, 1.2, "dark"),
    (-22.7, -4.2, 0.8, 1.0, "dark"),
    # light-green shrub mass at the south-west corner of the front bed
    (-25.7, -5.7, 2.0, 2.6, "light"),
    # shrub cluster beside the blue spruce on the north-east side of the house
    (-4.0, 13.7, 1.2, 1.5, "light"), (-4.7, 12.0, 0.9, 1.1, "dark"),
    # ornamental shrubs at the base of the large shade tree
    (5.8, 3.2, 0.8, 1.0, "dark"), (6.6, 2.4, 0.7, 0.9, "light"),
]
# Woodlines: polygons (world XY) filled with trees. density = trees per 100 m2, conifer = share of conifers.
WOODS = [
    {"poly": [(-42, 17), (-6, 17), (-6, 60), (-42, 60)], "density": 8.0, "conifer": 0.15},
    {"poly": [(-42, -16), (-30, -16), (-30, 8), (-42, 8)], "density": 8.0, "conifer": 0.25},
    {"poly": [(-30, 8), (-42, 8), (-42, 17), (-30, 17)], "density": 6.0, "conifer": 0.15},
    {"poly": [(-6, 22), (24, 22), (24, 60), (-6, 60)], "density": 6.5, "conifer": 0.15},
]
SPAS = [(-27.0, 13.3, 1.85), (-31.1, 9.9, 2.1)]   # round white covers, read as hot tub / spa covers
MAILBOX = (-3.5, 3.9)                             # mailbox post by the driveway (photo)
FOREST_SEED = 478
TREE_MIN_SPACING = 3.0                      # meters between trunks in the woods
IMAGERY_PATH = os.path.join(PROPERTY_DIR, "aerial", "apple_satellite_top_down.jpg")
TERRAIN_HALF = 130.0                        # terrain covers +/-130 m; the 300 m satellite image covers it
SATELLITE_HALF = 150.0                      # the Apple image spans 300 m centered on the origin
USE_SATELLITE_GROUND = True                 # project the satellite photo onto the ground for beds, drive, patio
SATELLITE_BOX = (-36.0, 4.0, -14.0, 16.0)   # (x0, x1, y0, y1): lot area where the photo is used (avoids neighbor roofs)
SATELLITE_SOFT_EDGE = 3.0                   # meters over which the photo fades into grass at the box edge
GROUND_GRASS_COLOR = (0.30, 0.40, 0.18, 1)  # plain lawn/forest floor outside the photo box

# Materials (sRGB-ish linear values)
COL = {
    "stucco": (0.86, 0.82, 0.73, 1),
    "stone": (0.42, 0.37, 0.32, 1),
    "roof": (0.31, 0.26, 0.22, 1),
    "trim": (0.93, 0.93, 0.91, 1),
    "glass": (0.06, 0.10, 0.14, 1),
    "door": (0.22, 0.13, 0.07, 1),
    "garage_door": (0.90, 0.90, 0.88, 1),
    "grass": (0.20, 0.33, 0.12, 1),
    "asphalt": (0.12, 0.12, 0.13, 1),
    "concrete": (0.62, 0.62, 0.60, 1),
    "paver": (0.60, 0.55, 0.48, 1),
    "mulch": (0.16, 0.11, 0.07, 1),
    "trunk": (0.20, 0.14, 0.09, 1),
    "leaf": (0.14, 0.30, 0.11, 1),
    "leaf_dark": (0.09, 0.22, 0.09, 1),
    "leaf_red": (0.36, 0.12, 0.11, 1),
    "conifer": (0.07, 0.19, 0.12, 1),
    "spruce_blue": (0.25, 0.38, 0.44, 1),
    "white": (0.92, 0.92, 0.93, 1),
}

# Orbit camera set from context.md: 3D Flyover, distance 144 m, look-down 45 and 25 degrees, 8 headings.
ORBIT_DISTANCE = 144.0
ORBIT_TILTS = (45, 25)
ORBIT_HEADINGS = range(0, 360, 45)
FLYOVER_HFOV_DEG = 46.0                    # estimated from the photos (see notes); tune if overlays drift
RENDER_RES = (1024, 768)                   # photos are 2048 x 1536
RENDER_SAMPLES = 48
# Photo match for the 45-degree flyover views. The model's road position is unchanged (it matches the top-down
# aerial). The 45-degree flyover photos are stretched vertically relative to the pinhole camera: the photo's road
# sits up to ~30 px (2048 px photo scale) further from the projected road, with opposite signs in the south and
# north views, which is what a vertical stretch about the image centre produces. A vertical scale of 1.08 about
# render row 430 fits both views: the median road error drops from 14 px to 3 px (south) and 18 px to 6.5 px
# (north), at 2048 px scale. The 25-degree views need no correction. Set a tilt's entry to None to disable it.
PHOTO_MATCH = {45: (1.08, 430.0)}           # tilt (deg) -> (vertical scale, centre row in the render)


# =====================================================================================
# Helpers
# =====================================================================================
C = math.cos(math.radians(HOUSE_HEADING_DEG))
S = math.sin(math.radians(HOUSE_HEADING_DEG))


def local_to_world(u, v, z=0.0):
    return Vector((HOUSE_CENTER[0] + u * C - v * S, HOUSE_CENTER[1] + u * S + v * C, z))


def ground_z(x, y):
    d = math.radians(DOWNHILL_BEARING_DEG)
    downhill = Vector((math.sin(d), math.cos(d)))
    return -GROUND_GRADE * (downhill.x * x + downhill.y * y)


def make_collection(name):
    col = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(col)
    return col


def make_material(name, rgba, roughness=0.8, metallic=0.0):
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = rgba
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    return mat


def mesh_object(name, verts, faces, collection, material=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    me.update()
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.to_mesh(me)
    bm.free()
    if material is not None:
        me.materials.append(material)
    obj = bpy.data.objects.new(name, me)
    collection.objects.link(obj)
    return obj


def box_local(name, uc, vc, z0, z1, su, sv, collection, material, extra_rot=0.0):
    """Axis-aligned (in the house frame) box, centered at local (uc, vc), from z0 to z1."""
    hz = (z1 - z0) / 2
    corners = []
    for dz in (-hz, hz):
        for du, dv in ((-su / 2, -sv / 2), (su / 2, -sv / 2), (su / 2, sv / 2), (-su / 2, sv / 2)):
            p = local_to_world(uc + du, vc + dv, z0 + hz + dz)
            corners.append(p)
    faces = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    return mesh_object(name, corners, faces, collection, material)


def box_world(name, cx, cy, z0, z1, sx, sy, rot_deg, collection, material):
    """Box in world XY, rotated about Z by rot_deg."""
    r = math.radians(rot_deg)
    c, s = math.cos(r), math.sin(r)
    verts = []
    for dz in (z0, z1):
        for dx, dy in ((-sx / 2, -sy / 2), (sx / 2, -sy / 2), (sx / 2, sy / 2), (-sx / 2, sy / 2)):
            verts.append((cx + dx * c - dy * s, cy + dx * s + dy * c, dz))
    faces = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    return mesh_object(name, verts, faces, collection, material)


def gable(name, u0, u1, v0, v1, z_eave, z_ridge, ridge_axis, collection, material):
    """Gable roof over the local rectangle (u0..u1, v0..v1), with overhang. ridge_axis 'u' or 'v'."""
    ov = ROOF_OVERHANG
    U0, U1, V0, V1 = u0 - ov, u1 + ov, v0 - ov, v1 + ov
    if ridge_axis == "u":
        vm = (V0 + V1) / 2
        a0, a1 = (U0, V0), (U1, V0)       # side A eave, start/end
        b0, b1 = (U0, V1), (U1, V1)       # side B eave, start/end
        r0, r1 = (U0, vm), (U1, vm)
    else:
        um = (U0 + U1) / 2
        a0, a1 = (U0, V0), (U0, V1)
        b0, b1 = (U1, V0), (U1, V1)
        r0, r1 = (um, V0), (um, V1)
    P = lambda p, z: local_to_world(p[0], p[1], z)
    verts = [P(a0, z_eave), P(a1, z_eave), P(b0, z_eave), P(b1, z_eave), P(r0, z_ridge), P(r1, z_ridge)]
    # indices: 0=a0 1=a1 2=b0 3=b1 4=r0 5=r1
    faces = [(0, 1, 5, 4), (2, 4, 5, 3), (0, 4, 2), (1, 3, 5)]
    return mesh_object(name, verts, faces, collection, material)


def window_local(name, uc, vc, zc, width, height, axis, outward, collection, material):
    """A thin glass/trim panel on a wall. axis 'v' -> wall at v=vc (spans u); axis 'u' -> wall at u=uc."""
    t = 0.12
    if axis == "v":
        return box_local(name, uc, vc + outward * (t / 2), zc - height / 2, zc + height / 2,
                         width, t, collection, material)
    return box_local(name, uc + outward * (t / 2), vc, zc - height / 2, zc + height / 2,
                     t, width, collection, material)


def ground_polygon(name, pts_xy, z_off, collection, material):
    """Flat-ish polygon that follows the terrain at each vertex (used for paving and mulch beds)."""
    verts = [(x, y, ground_z(x, y) + z_off) for x, y in pts_xy]
    return mesh_object(name, verts, [tuple(range(len(verts)))], collection, material)


def strip(name, pts_xy, width, z_off, collection, material, flat=True):
    """Ribbon of constant width following a polyline on the ground surface."""
    n = len(pts_xy)
    left, right = [], []
    for i, p in enumerate(pts_xy):
        if i == 0:
            d = Vector(pts_xy[1]) - Vector(p)
        elif i == n - 1:
            d = Vector(p) - Vector(pts_xy[i - 1])
        else:
            d = Vector(pts_xy[i + 1]) - Vector(pts_xy[i - 1])
        d.normalize()
        nrm = Vector((-d.y, d.x)) * (width / 2)
        pl = Vector(p) + nrm
        pr = Vector(p) - nrm
        left.append((pl.x, pl.y, ground_z(pl.x, pl.y) + z_off))
        right.append((pr.x, pr.y, ground_z(pr.x, pr.y) + z_off))
    verts = left + right
    faces = []
    for i in range(n - 1):
        faces.append((i, i + 1, n + i + 1, n + i))
    return mesh_object(name, verts, faces, collection, material)


def cylinder(name, x, y, z0, radius, height, segments, collection, material, cap_dome=False):
    verts, faces = [], []
    for i in range(segments):
        a = 2 * math.pi * i / segments
        verts.append((x + radius * math.cos(a), y + radius * math.sin(a), z0))
    for i in range(segments):
        a = 2 * math.pi * i / segments
        verts.append((x + radius * math.cos(a), y + radius * math.sin(a), z0 + height))
    top_c = len(verts)
    verts.append((x, y, z0 + height))
    bottom_c = len(verts)
    verts.append((x, y, z0))
    for i in range(segments):
        j = (i + 1) % segments
        faces.append((i, j, segments + j, segments + i))
        faces.append((segments + i, segments + j, top_c))
        faces.append((j, i, bottom_c))
    return mesh_object(name, verts, faces, collection, material)


# =====================================================================================
# Build
# =====================================================================================
def clear_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for block in (bpy.data.meshes, bpy.data.collections, bpy.data.cameras, bpy.data.lights):
        for item in list(block):
            if item.users == 0:
                block.remove(item)


def build_materials():
    m = {}
    for key, rgba in COL.items():
        rough = 0.35 if key in ("glass", "garage_door", "white", "trim") else 0.8
        m[key] = make_material("M_" + key, rgba, roughness=rough)
    return m


def build_house(m, col_house, col_roof, col_open):
    # walls
    box_local("Core walls", (CORE[0] + CORE[1]) / 2, (CORE[2] + CORE[3]) / 2, 0, MAIN_EAVE,
              CORE[1] - CORE[0], CORE[3] - CORE[2], col_house, m["stucco"])
    box_local("North wing walls", (NORTH_WING[0] + NORTH_WING[1]) / 2, (NORTH_WING[2] + NORTH_WING[3]) / 2,
              0, MAIN_EAVE, NORTH_WING[1] - NORTH_WING[0], NORTH_WING[3] - NORTH_WING[2], col_house, m["stucco"])
    box_local("Garage walls", (GARAGE[0] + GARAGE[1]) / 2, (GARAGE[2] + GARAGE[3]) / 2, 0, GARAGE_EAVE,
              GARAGE[1] - GARAGE[0], GARAGE[3] - GARAGE[2], col_house, m["stucco"])
    box_local("Porch walls", (FRONT_PORCH[0] + FRONT_PORCH[1]) / 2, (FRONT_PORCH[2] + FRONT_PORCH[3]) / 2,
              0, PORCH_EAVE, FRONT_PORCH[1] - FRONT_PORCH[0], FRONT_PORCH[3] - FRONT_PORCH[2], col_house, m["stucco"])
    # stone plinth around the main body and garage
    for name, box in (("Core plinth", CORE), ("North plinth", NORTH_WING), ("Garage plinth", GARAGE)):
        box_local(name, (box[0] + box[1]) / 2, (box[2] + box[3]) / 2, 0, PLINTH_H,
                  box[1] - box[0] + 0.12, box[3] - box[2] + 0.12, col_house, m["stone"])

    # roofs
    gable("Core roof", CORE[0], CORE[1], CORE[2], CORE[3], MAIN_EAVE, CORE_RIDGE, "u", col_roof, m["roof"])
    gable("North wing roof", NORTH_WING[0], NORTH_WING[1], NORTH_WING[2], NORTH_WING[3],
          MAIN_EAVE, NORTH_RIDGE, "v", col_roof, m["roof"])
    gable("Garage roof", GARAGE[0], GARAGE[1], GARAGE[2], GARAGE[3], GARAGE_EAVE, GARAGE_RIDGE, "v",
          col_roof, m["roof"])
    gable("Porch roof", FRONT_PORCH[0], FRONT_PORCH[1], FRONT_PORCH[2], FRONT_PORCH[3],
          PORCH_EAVE, PORCH_RIDGE, "v", col_roof, m["roof"])

    # windows: (axis, fixed, along, z_center, width, height, outward)
    fl1, fl2 = 1.7, FLOOR_HEIGHT + 1.7
    win = []
    # front of core (v = CORE[2]), outward -1; skip the porch zone on the ground floor
    for u in (-11.4, -2.8, 1.8):
        win.append(("v", CORE[2], u, fl2, 1.0, 1.4, -1))
    for u in (-11.4, -2.8, 1.8):
        if not (FRONT_PORCH[0] - 0.8 < u < FRONT_PORCH[1] + 0.8):
            win.append(("v", CORE[2], u, fl1, 1.0, 1.4, -1))
    # back of core (v = CORE[3]), outward +1
    for u in (-11.0, -7.0, -3.0):
        win.append(("v", CORE[3], u, fl1, 1.0, 1.4, 1))
        win.append(("v", CORE[3], u, fl2, 1.0, 1.4, 1))
    # west end of core (u = CORE[0]), outward -1
    for v in (-3.0, 1.0):
        win.append(("u", CORE[0], v, fl1, 1.0, 1.4, -1))
        win.append(("u", CORE[0], v, fl2, 1.0, 1.4, -1))
    # north wing (v = NORTH_WING[3]), outward +1
    win.append(("v", NORTH_WING[3], 2.4, fl1, 1.0, 1.4, 1))
    win.append(("v", NORTH_WING[3], 2.4, fl2, 1.0, 1.4, 1))
    # garage gable window (front, v = GARAGE[2])
    win.append(("v", GARAGE[2], 8.25, GARAGE_EAVE + 1.1, 0.9, 1.1, -1))
    for i, (axis, fixed, along, zc, w, h, outward) in enumerate(win):
        if axis == "v":
            window_local(f"Window {i:02d}", along, fixed, zc, w, h, "v", outward, col_open, m["glass"])
        else:
            window_local(f"Window {i:02d}", fixed, along, zc, w, h, "u", outward, col_open, m["glass"])
        # white trim frame behind each window
    # front door and porch arched/round window
    box_local("Front door", FRONT_PORCH[0] + 1.5, FRONT_PORCH[3] - 0.1, 0, 2.2, 1.0, 0.12, col_open, m["door"])
    window_local("Porch window", FRONT_PORCH[0] + 1.5, FRONT_PORCH[2] - 0.05, 4.9, 0.9, 1.1, "v", -1,
                 col_open, m["glass"])
    # garage doors (two bays on the front face)
    for uc in (6.9, 9.7):
        window_local("Garage door", uc, GARAGE[2], 1.1, 2.5, 2.2, "v", -1, col_open, m["garage_door"])


def build_site(m, col_site):
    # driveway, walk, road and curbs
    strip("Driveway", DRIVEWAY_PTS, DRIVEWAY_WIDTH, 0.03, col_site, m["asphalt"])
    for i, poly in enumerate(PAVING):
        ground_polygon(f"Paving {i:02d}", poly, 0.03, col_site, m["paver"])
    for i, poly in enumerate(MULCH):
        ground_polygon(f"Mulch bed {i:02d}", poly, 0.02, col_site, m["mulch"])
    road_xy = ROAD_PTS
    strip("Aria Lane", road_xy, ROAD_WIDTH, 0.02, col_site, m["asphalt"])
    for side, sign in (("north", 1), ("south", -1)):
        off = ROAD_WIDTH / 2 + 0.2
        pts = []
        for i, (x, y) in enumerate(road_xy):
            if i == 0:
                d = Vector(road_xy[1]) - Vector(road_xy[0])
            elif i == len(road_xy) - 1:
                d = Vector(road_xy[-1]) - Vector(road_xy[-2])
            else:
                d = Vector(road_xy[i + 1]) - Vector(road_xy[i - 1])
            d.normalize()
            n = Vector((-d.y, d.x)) * sign * off
            pts.append((x + n.x, y + n.y))
        strip(f"Curb {side}", pts, 0.35, 0.10, col_site, m["concrete"])
    # spa / hot tub at the back-left: stone-coloured base ring and a white cover
    for i, (x, y, r) in enumerate(SPAS):
        cylinder(f"Spa {i} base", x, y, ground_z(x, y), r + 0.12, 0.35, 24, col_site, m["stone"])
        cylinder(f"Spa {i} cover", x, y, ground_z(x, y) + 0.35, r, 0.55, 24, col_site, m["white"])
    # mailbox at the end of the driveway
    mx, my = MAILBOX
    box_world("Mailbox post", mx, my, ground_z(mx, my), ground_z(mx, my) + 1.1, 0.1, 0.1, 0, col_site, m["trim"])
    box_world("Mailbox", mx, my, ground_z(mx, my) + 1.1, ground_z(mx, my) + 1.3, 0.5, 0.2, 0, col_site, m["trim"])


def build_ground(m, col_site):
    size = 260.0
    n = 130
    verts, faces = [], []
    step = size / n
    for j in range(n + 1):
        for i in range(n + 1):
            x = -size / 2 + i * step
            y = -size / 2 + j * step
            verts.append((x, y, ground_z(x, y)))
    for j in range(n):
        for i in range(n):
            a = j * (n + 1) + i
            faces.append((a, a + 1, a + n + 2, a + n + 1))
    terrain = mesh_object("Terrain", verts, faces, col_site, m["grass"])
    if USE_SATELLITE_GROUND and os.path.exists(IMAGERY_PATH):
        # UV from world XY so the satellite photo lines up with the model (north up, east right)
        uv = terrain.data.uv_layers.new(name="UVMap")
        for loop in terrain.data.loops:
            co = terrain.data.vertices[loop.vertex_index].co
            uv.data[loop.index].uv = ((co.x + SATELLITE_HALF) / (2 * SATELLITE_HALF),
                                      (co.y + SATELLITE_HALF) / (2 * SATELLITE_HALF))
        # The photo only covers the lot (SATELLITE_BOX). Outside it, and under the 3D lawn trees, the
        # ground is plain grass, so neighboring roofs and drives in the photo never show as flat decals.
        mat = bpy.data.materials.new("M_ground")
        mat.use_nodes = True
        nt = mat.node_tree
        bsdf = nt.nodes["Principled BSDF"]
        bsdf.inputs["Roughness"].default_value = 0.9
        img_node = nt.nodes.new("ShaderNodeTexImage")
        img_node.image = bpy.data.images.load(IMAGERY_PATH, check_existing=True)
        img_node.extension = "CLIP"
        geo = nt.nodes.new("ShaderNodeNewGeometry")
        sep = nt.nodes.new("ShaderNodeSeparateXYZ")
        nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])

        def clamp_ramp(src, value_socket_from, const, sign):
            """clamp((value - const) / SOFT, 0, 1) for sign=+1, or clamp((const - value) / SOFT, 0, 1) for -1."""
            sub = nt.nodes.new("ShaderNodeMath")
            sub.operation = "SUBTRACT"
            if sign > 0:
                nt.links.new(value_socket_from, sub.inputs[0])
                sub.inputs[1].default_value = const
            else:
                sub.inputs[0].default_value = const
                nt.links.new(value_socket_from, sub.inputs[1])
            div = nt.nodes.new("ShaderNodeMath")
            div.operation = "DIVIDE"
            div.inputs[1].default_value = SATELLITE_SOFT_EDGE
            nt.links.new(sub.outputs[0], div.inputs[0])
            clp = nt.nodes.new("ShaderNodeMath")
            clp.operation = "MAXIMUM"
            clp.inputs[1].default_value = 0.0
            nt.links.new(div.outputs[0], clp.inputs[0])
            clp2 = nt.nodes.new("ShaderNodeMath")
            clp2.operation = "MINIMUM"
            clp2.inputs[1].default_value = 1.0
            nt.links.new(clp.outputs[0], clp2.inputs[0])
            return clp2.outputs[0]

        x_out, y_out = sep.outputs["X"], sep.outputs["Y"]
        x0, x1, y0, y1 = SATELLITE_BOX
        m1 = clamp_ramp(None, x_out, x0, +1)
        m2 = clamp_ramp(None, x_out, x1, -1)
        m3 = clamp_ramp(None, y_out, y0, +1)
        m4 = clamp_ramp(None, y_out, y1, -1)
        mul1 = nt.nodes.new("ShaderNodeMath"); mul1.operation = "MULTIPLY"
        nt.links.new(m1, mul1.inputs[0]); nt.links.new(m2, mul1.inputs[1])
        mul2 = nt.nodes.new("ShaderNodeMath"); mul2.operation = "MULTIPLY"
        nt.links.new(m3, mul2.inputs[0]); nt.links.new(m4, mul2.inputs[1])
        mask = nt.nodes.new("ShaderNodeMath"); mask.operation = "MULTIPLY"
        nt.links.new(mul1.outputs[0], mask.inputs[0]); nt.links.new(mul2.outputs[0], mask.inputs[1])
        grass = nt.nodes.new("ShaderNodeRGB")
        grass.outputs[0].default_value = GROUND_GRASS_COLOR
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        nt.links.new(mask.outputs[0], mix.inputs["Factor"])
        nt.links.new(grass.outputs[0], mix.inputs[6])          # color A: outside the photo box
        nt.links.new(img_node.outputs["Color"], mix.inputs[7])  # color B: inside the photo box
        nt.links.new(mix.outputs[2], bsdf.inputs["Base Color"])
        terrain.data.materials.clear()
        terrain.data.materials.append(mat)
    return terrain


def tree_templates(m):
    """Shared meshes so the forest is cheap (linked duplicates)."""
    tmpl = {}
    # trunk
    tr = bmesh.new()
    bmesh.ops.create_cone(tr, cap_ends=True, segments=6, radius1=0.18, radius2=0.14, depth=1.0)
    tm = bpy.data.meshes.new("TrunkMesh")
    tr.to_mesh(tm)
    tr.free()
    tm.materials.append(m["trunk"])
    tmpl["trunk"] = tm
    # round canopy
    ca = bmesh.new()
    bmesh.ops.create_icosphere(ca, subdivisions=2, radius=1.0)
    cm = bpy.data.meshes.new("CanopyMesh")
    ca.to_mesh(cm)
    ca.free()
    cm.materials.append(m["leaf"])
    tmpl["canopy"] = cm
    for key, mat_key in (("canopy_red", "leaf_red"), ("shrub", "leaf_dark"), ("shrub_light", "leaf")):
        sb = bmesh.new()
        bmesh.ops.create_icosphere(sb, subdivisions=2, radius=1.0)
        sm = bpy.data.meshes.new(key + "Mesh")
        sb.to_mesh(sm)
        sb.free()
        sm.materials.append(m[mat_key])
        tmpl[key] = sm
    # conifer cone
    co = bmesh.new()
    bmesh.ops.create_cone(co, cap_ends=True, segments=12, radius1=1.0, radius2=0.0, depth=1.0)
    km = bpy.data.meshes.new("ConiferMesh")
    co.to_mesh(km)
    co.free()
    km.materials.append(m["conifer"])
    tmpl["conifer"] = km
    bl = bmesh.new()
    bmesh.ops.create_cone(bl, cap_ends=True, segments=12, radius1=1.0, radius2=0.0, depth=1.0)
    bm_ = bpy.data.meshes.new("BlueSpruceMesh")
    bl.to_mesh(bm_)
    bl.free()
    bm_.materials.append(m["spruce_blue"])
    tmpl["blue_spruce"] = bm_
    return tmpl


def place_tree(name, x, y, height, radius, kind, tmpl, collection, m):
    """Kinds: deciduous, red (purple-leaf), dark (darker woods canopy), conifer, spruce, blue_spruce.
    Deciduous crowns sit low (they start at ~40 % of the height) and the trunk is short, so the
    woods read as a canopy rather than a field of lollipops."""
    z = ground_z(x, y)
    conifer_like = kind in ("conifer", "spruce", "blue_spruce")
    trunk_h = height * (0.15 if kind in ("spruce", "blue_spruce") else 0.20 if conifer_like else 0.35)
    t = bpy.data.objects.new(name + " trunk", tmpl["trunk"])
    t.scale = (1.0, 1.0, trunk_h)
    t.location = (x, y, z + trunk_h / 2)
    collection.objects.link(t)
    if conifer_like:
        key = {"conifer": "conifer", "spruce": "conifer", "blue_spruce": "blue_spruce"}[kind]
        c = bpy.data.objects.new(name + " crown", tmpl[key])
        c.scale = (radius, radius, height - trunk_h)
        c.location = (x, y, z + trunk_h + (height - trunk_h) / 2)
    else:
        key = {"deciduous": "canopy", "red": "canopy_red", "dark": "shrub"}[kind]
        c = bpy.data.objects.new(name + " crown", tmpl[key])
        c.scale = (radius, radius, radius * 0.95)
        c.location = (x, y, z + height * 0.62)
    collection.objects.link(c)


def point_in_poly(x, y, poly):
    inside = False
    j = len(poly) - 1
    for i in range(len(poly)):
        xi, yi = poly[i]
        xj, yj = poly[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi + 1e-12) + xi:
            inside = not inside
        j = i
    return inside


def dist_to_polyline(x, y, pts):
    best = 1e9
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        abx, aby = bx - ax, by - ay
        t = max(0.0, min(1.0, ((x - ax) * abx + (y - ay) * aby) / (abx * abx + aby * aby + 1e-12)))
        best = min(best, math.hypot(x - (ax + t * abx), y - (ay + t * aby)))
    return best


def in_house_zone(x, y, buffer):
    dx, dy = x - HOUSE_CENTER[0], y - HOUSE_CENTER[1]
    u = dx * C + dy * S
    v = -dx * S + dy * C
    for u0, u1, v0, v1 in (CORE, NORTH_WING, GARAGE, FRONT_PORCH):
        if u0 - buffer < u < u1 + buffer and v0 - buffer < v < v1 + buffer:
            return True
    return False


def build_plants(m, col_plants):
    """Trees and shrubs. Lot trees and shrubs are placed from the traced list above; woodlines are
    filled with trees at the stated density, kept clear of the house, drive, road and front lawn."""
    tmpl = tree_templates(m)
    placed = []  # (x, y) for spacing checks
    for i, (x, y, h, r, kind) in enumerate(SITE_TREES):
        place_tree(f"Site tree {i:02d}", x, y, h, r, kind, tmpl, col_plants, m)
        placed.append((x, y))
    for i, (x, y, r, h, color) in enumerate(SHRUBS):
        if color == "dark":  # dark mulch ring under each bed shrub, as seen in the aerial
            cylinder(f"Shrub {i:02d} mulch ring", x, y, ground_z(x, y) + 0.02, r + 0.35, 0.02, 20,
                     col_plants, m["mulch"])
        s = bpy.data.objects.new(f"Shrub {i:02d}", tmpl["shrub" if color == "dark" else "shrub_light"])
        s.scale = (r, r, h / 2)
        s.location = (x, y, ground_z(x, y) + h / 2)
        col_plants.objects.link(s)
        placed.append((x, y))

    def keep_clear(x, y):
        if in_house_zone(x, y, 3.5):
            return True
        if dist_to_polyline(x, y, DRIVEWAY_PTS) < DRIVEWAY_WIDTH / 2 + 2.5:
            return True
        if dist_to_polyline(x, y, ROAD_PTS) < ROAD_WIDTH / 2 + 3.0:
            return True
        walk_xy = [(local_to_world(u, v).x, local_to_world(u, v).y) for u, v in WALK_LOCAL_PTS]
        if dist_to_polyline(x, y, walk_xy) < WALK_WIDTH / 2 + 1.5:
            return True
        return False

    rnd = random.Random(FOREST_SEED)
    total = 0
    for w_i, wood in enumerate(WOODS):
        xs = [p[0] for p in wood["poly"]]
        ys = [p[1] for p in wood["poly"]]
        bbox_area = (max(xs) - min(xs)) * (max(ys) - min(ys))
        target = int(bbox_area / 100.0 * wood["density"])
        n_ok = 0
        tries = 0
        while n_ok < target and tries < target * 60:
            tries += 1
            x = rnd.uniform(min(xs), max(xs))
            y = rnd.uniform(min(ys), max(ys))
            if not point_in_poly(x, y, wood["poly"]) or keep_clear(x, y):
                continue
            if any((x - px) ** 2 + (y - py) ** 2 < TREE_MIN_SPACING ** 2 for px, py in placed):
                continue
            conifer = rnd.random() < wood["conifer"]
            if conifer:
                h, r, kind = rnd.uniform(11, 18), rnd.uniform(1.8, 2.8), "conifer"
            else:
                h = rnd.uniform(14, 21)
                r = rnd.uniform(3.5, 5.0)
                kind = "dark" if rnd.random() < 0.3 else "deciduous"
            place_tree(f"Wood {w_i}-{n_ok:03d}", x, y, h, r, kind, tmpl, col_plants, m)
            placed.append((x, y))
            n_ok += 1
        total += n_ok
    print(f"woodland trees placed: {total}; lot trees: {len(SITE_TREES)}; shrubs: {len(SHRUBS)}")


def build_lights_world():
    scene = bpy.context.scene
    world = bpy.data.worlds.new("Sky")
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.62, 0.74, 0.92, 1)
    bg.inputs["Strength"].default_value = 0.9
    scene.world = world
    sun_data = bpy.data.lights.new("Sun", type="SUN")
    sun_data.energy = 3.2
    sun = bpy.data.objects.new("Sun", sun_data)
    sun.rotation_euler = (math.radians(50), 0, math.radians(135))
    scene.collection.objects.link(sun)


def orbit_camera_positions():
    out = []
    for tilt in ORBIT_TILTS:
        r = ORBIT_DISTANCE * math.cos(math.radians(tilt))
        z = ORBIT_DISTANCE * math.sin(math.radians(tilt))
        for h in ORBIT_HEADINGS:
            hr = math.radians(h)
            pos = Vector((-math.sin(hr) * r, -math.cos(hr) * r, z))
            name = f"orbit_d144_tilt{tilt:02d}_h{h:03d}"
            out.append((name, pos))
    return out


def look_at(obj, target):
    direction = Vector(target) - obj.location
    obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()


def add_orbit_cameras(col_cams):
    cams = []
    for name, pos in orbit_camera_positions():
        cd = bpy.data.cameras.new(name)
        cd.sensor_fit = "HORIZONTAL"
        cd.sensor_width = 36.0
        cd.lens = 18.0 / math.tan(math.radians(FLYOVER_HFOV_DEG / 2))
        cd.clip_start, cd.clip_end = 0.5, 2000
        co = bpy.data.objects.new(name, cd)
        co.location = pos
        look_at(co, (0, 0, 0))
        col_cams.objects.link(co)
        cams.append((name, co))
    return cams


def add_topdown_camera(col_cams, extent=300.0):
    cd = bpy.data.cameras.new("topdown")
    cd.type = "ORTHO"
    cd.ortho_scale = extent
    co = bpy.data.objects.new("topdown", cd)
    co.location = (0, 0, 500)
    co.rotation_euler = (0, 0, 0)
    col_cams.objects.link(co)
    return co


def photo_match_jpg(path, scale, centre_row):
    """Resample a render vertically about centre_row so it matches the flyover photo's projection (see PHOTO_MATCH)."""
    img = bpy.data.images.load(path, check_existing=False)
    img.colorspace_settings.name = "Non-Color"
    w, h = img.size
    A = np.array(img.pixels[:], dtype=np.float32).reshape(h, w, 4)[::-1]    # top-down rows
    rows = np.arange(h, dtype=np.float32)
    src = np.clip(centre_row + (rows - centre_row) / scale, 0, h - 1)       # photo row -> render row
    i0 = np.floor(src).astype(int)
    i1 = np.minimum(i0 + 1, h - 1)
    t = (src - i0)[:, None, None]
    out = (A[i0] * (1.0 - t) + A[i1] * t).astype(np.float32)[::-1].copy()   # back to bottom-up
    img.pixels.foreach_set(out.ravel())
    img.filepath_raw = path
    img.file_format = "JPEG"
    img.save()
    bpy.data.images.remove(img)


def render_all(cams):
    scene = bpy.context.scene
    os.makedirs(RENDER_DIR, exist_ok=True)
    scene.render.resolution_x, scene.render.resolution_y = RENDER_RES
    scene.render.image_settings.file_format = "JPEG"
    scene.render.image_settings.quality = 92
    for name, co in cams:
        scene.camera = co
        path = os.path.join(RENDER_DIR, name + ".jpg")
        scene.render.filepath = path
        bpy.ops.render.render(write_still=True)
        tilt = int(name.split("tilt")[1][:2])
        if PHOTO_MATCH.get(tilt):
            photo_match_jpg(path, *PHOTO_MATCH[tilt])
        print("rendered", name)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    clear_scene()
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = RENDER_SAMPLES
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0

    m = build_materials()
    col_house = make_collection("House")
    col_roof = make_collection("Roof")
    col_open = make_collection("Openings")
    col_site = make_collection("Site")
    col_plants = make_collection("Plants")
    col_cams = make_collection("Cameras")

    build_lights_world()
    build_ground(m, col_site)
    build_house(m, col_house, col_roof, col_open)
    build_site(m, col_site)
    build_plants(m, col_plants)
    cams = add_orbit_cameras(col_cams)
    add_topdown_camera(col_cams)

    bpy.context.scene.camera = cams[0][1]
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)
    print("saved", BLEND_PATH)
    if "--render" in argv or "render" in argv:
        render_all(cams)


main()


# =====================================================================================
# Notes on accuracy (what is measured vs estimated)
# -------------------------------------------------------------------------------------
# Measured from the aerials (checked against a ~4.5 m car on the driveway):
#   - House footprint outline (local frame, +u NE-ward along 37 deg, +v NW-ward)
#   - Garage at the south-east end; front entry on the south-east face; driveway from the garage to Aria Lane
#   - Aria Lane centerline and its ~7.3 m width; origin (geocode) sits on the driveway
# Estimated:
#   - Two-story height (eave 5.9 m, ridges 8.6-9.3 m), garage 3.2 m / 6.0 m, porch
#   - Roof pitch and hip/gable arrangement (the real roof is a more complex hip/gable mix)
#   - Window and door positions (generic pattern), colors (from photos)
#   - Forest, trees, and the two white round objects (type not identified)
# Not modeled: neighboring houses, pool and other yard objects, interior, chimneys/dormers.
# =====================================================================================
