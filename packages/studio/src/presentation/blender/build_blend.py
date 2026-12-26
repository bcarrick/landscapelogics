"""Landscape Logics -> Blender: build an organized .blend from a Landscape Logics "Export for Blender" package.

Run it either way (Blender 4.2 or newer):
  * double-click Build-Blend-File.command (Mac) or Build-Blend-File.bat (Windows), or
  * blender --background --python build_blend.py
  * or in Blender: Scripting tab > Open > build_blend.py > Run Script (builds into a new scene)

It imports design.glb, sets meters, sorts objects into House / Hardscape / Structures / Plants /
Furniture / Lighting / Terrain collections, adds a sun and sky for the design's time of day, a camera
for every saved view plus a "Design Overview" camera framing the new work, the design's landscape lights, drapes the aerial photo on the terrain, and saves
<project>.blend next to this script with every texture packed inside.

Blender axes match the design plan: +X east, +Y north, +Z up, meters, origin at the site center.
"""

import json
import math
import os
import sys

import bpy
from mathutils import Vector

# ----------------------------------------------------------------------------- settings
DRAPE_AERIAL = None      # None = as the design had it in Landscape Logics; True / False to force
ADD_SKY = True           # physical sky matched to the sun
ADD_CAMERAS = True       # one camera per saved view
ADD_OVERVIEW_CAMERA = True  # a "Design Overview" camera framing the landscaping, from the side with the most work
ACTIVE_CAMERA = None     # camera name to render from; None = first view you saved in Landscape Logics, else Design Overview
ADD_LIGHTS = True        # landscape / string lights as Blender lights
LIGHT_POWER_SCALE = 1.0  # multiply every landscape light's power
RENDER_ENGINE = "EEVEE"  # "EEVEE" or "CYCLES"
RESOLUTION = (1920, 1080)
SAVE_BLEND = True
OUTPUT_NAME = None       # None = "<project>.blend"

COLLECTION_ORDER = ["House", "Hardscape", "Structures", "Plants", "Furniture", "Lighting", "Terrain", "Other", "Cameras"]
COLLECTION_COLORS = {"House": "COLOR_01", "Hardscape": "COLOR_02", "Structures": "COLOR_03", "Plants": "COLOR_04",
                     "Furniture": "COLOR_05", "Lighting": "COLOR_06", "Terrain": "COLOR_07", "Cameras": "COLOR_08"}


def log(msg):
    print("[landscapelogics] " + msg)
    sys.stdout.flush()


def package_dir():
    """Folder holding scene.json, whether run from the command line or Blender's text editor."""
    candidates = []
    try:
        sd = bpy.context.space_data
        if sd and sd.type == "TEXT_EDITOR" and sd.text and sd.text.filepath:
            candidates.append(bpy.path.abspath(sd.text.filepath))
    except Exception:
        pass
    f = globals().get("__file__")
    if f:
        candidates.append(f)
    for t in bpy.data.texts:
        if t.filepath and os.path.basename(t.filepath).startswith("build_blend"):
            candidates.append(bpy.path.abspath(t.filepath))
    candidates.append(os.getcwd() + os.sep + "x")
    for c in candidates:
        d = os.path.dirname(os.path.abspath(c))
        if os.path.exists(os.path.join(d, "scene.json")):
            return d
    raise RuntimeError("Can't find scene.json. Keep build_blend.py in the unzipped folder with design.glb and scene.json.")


# ----------------------------------------------------------------------------- scene setup
def prepare_scene(name):
    """Start clean: an empty file from the command line, a new scene when run inside an open Blender."""
    if bpy.app.background:
        bpy.ops.wm.read_homefile(use_empty=True)
        scene = bpy.context.scene
        scene.name = name
    else:
        old = bpy.context.window.scene
        scene = bpy.data.scenes.new(name)
        bpy.context.window.scene = scene
        # in an untouched, never-saved Blender, drop the default cube scene instead of saving it along
        if not bpy.data.filepath and len(bpy.data.scenes) == 2 and {o.name for o in old.objects} <= {"Cube", "Camera", "Light"}:
            for o in list(old.objects):
                bpy.data.objects.remove(o, do_unlink=True)
            bpy.data.scenes.remove(old)
    return scene


def set_units(scene, units):
    us = scene.unit_settings
    us.system = "METRIC"
    us.scale_length = 1.0
    us.length_unit = "METERS"
    # geometry is always meters; designers working in feet can switch the display here
    if units == "imperial":
        scene["landscapelogics_units_note"] = "Designed in feet; Scene > Units > Unit System = Imperial to display feet."


def make_collections(scene):
    cols = {}
    for name in COLLECTION_ORDER:
        c = bpy.data.collections.new(name)
        scene.collection.children.link(c)
        if hasattr(c, "color_tag"):
            c.color_tag = COLLECTION_COLORS.get(name, "NONE")
        cols[name] = c
    return cols


def ensure_gltf():
    try:
        import addon_utils
        addon_utils.enable("io_scene_gltf2", default_set=True)
    except Exception:
        pass


# ----------------------------------------------------------------------------- import & organize
def import_design(scene, cols, here):
    ensure_gltf()
    tmp = bpy.data.collections.new("Import")
    scene.collection.children.link(tmp)
    lc = bpy.context.view_layer.layer_collection.children[tmp.name]
    bpy.context.view_layer.active_layer_collection = lc
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=os.path.join(here, "design.glb"))
    new = [o for o in bpy.data.objects if o not in before]
    bpy.context.view_layer.update()

    tagged = [o for o in new if "gw_category" in o.keys()]
    for o in tagged:
        col = cols.get(str(o["gw_category"]), cols["Other"])
        for ob in [o] + list(o.children_recursive):
            for c in list(ob.users_collection):
                c.objects.unlink(ob)
            col.objects.link(ob)
    # lift tagged objects out of the import wrappers, keeping where they are
    for o in tagged:
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = mw
    # what's left in the import collection is the wrapper empties (landscapelogics_root > landscapelogics_design)
    leftovers = sorted(tmp.all_objects, key=lambda ob: -len(list(ob.children_recursive)))
    for ob in reversed(leftovers):  # children first
        if ob.type == "EMPTY" and not ob.children:
            bpy.data.objects.remove(ob, do_unlink=True)
    for ob in list(tmp.all_objects):
        for c in list(ob.users_collection):
            c.objects.unlink(ob)
        cols["Other"].objects.link(ob)
    # name mesh data after its object so the outliner and data menus read well
    for o in tagged:
        for ob in [o] + list(o.children_recursive):
            if ob.type == "MESH" and (ob.data.users == 1 or ob.data.name.startswith("Mesh_")):
                ob.data.name = ob.name
    bpy.data.collections.remove(tmp)
    bpy.context.view_layer.update()
    return tagged


# ----------------------------------------------------------------------------- aerial
def mix_node(nodes):
    """A color mix node that works on Blender 3.4+ (ShaderNodeMix) and older (MixRGB)."""
    try:
        m = nodes.new("ShaderNodeMix")
        m.data_type = "RGBA"
        return m, m.inputs[0], m.inputs[6], m.inputs[7], m.outputs[2]
    except Exception:
        m = nodes.new("ShaderNodeMixRGB")
        return m, m.inputs[0], m.inputs[1], m.inputs[2], m.outputs[0]


def aerial_uv(obj, a):
    """Planar UVs that place the aerial photo where it sits in the plan (rotated clockwise, north up)."""
    me = obj.data
    uv = me.uv_layers.get("Aerial") or me.uv_layers.new(name="Aerial")
    x0, y0 = a["top_left"]
    w, h = a["width_m"], a["height_m"]
    r = math.radians(-a["rotation_deg"])
    c, s = math.cos(r), math.sin(r)
    mw = obj.matrix_world
    verts = me.vertices
    for loop in me.loops:
        p = mw @ verts[loop.vertex_index].co
        dx, dy = p.x - x0, p.y - y0
        u = (dx * c - dy * s) / w
        v = -(dx * s + dy * c) / h
        uv.data[loop.index].uv = (u, 1.0 - v)  # Blender image rows go up
    return uv.name


def drape_aerial(obj, img, a):
    uv_name = aerial_uv(obj, a)
    mats = [s.material for s in obj.material_slots if s.material] or [bpy.data.materials.new("Terrain")]
    if not obj.material_slots:
        obj.data.materials.append(mats[0])
    for mat in mats:
        if bpy.app.version < (5, 0, 0):
            mat.use_nodes = True
        nt = mat.node_tree
        bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if not bsdf:
            continue
        base = bsdf.inputs["Base Color"]
        uvn = nt.nodes.new("ShaderNodeUVMap")
        uvn.uv_map = uv_name
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = img
        tex.extension = "CLIP"
        tex.label = "Aerial photo"
        nt.links.new(uvn.outputs[0], tex.inputs[0])
        opacity = nt.nodes.new("ShaderNodeMath")
        opacity.operation = "MULTIPLY"
        opacity.label = "Aerial opacity"
        opacity.inputs[1].default_value = float(a.get("opacity", 1.0))
        nt.links.new(tex.outputs["Alpha"], opacity.inputs[0])
        mix, fac, ca, cb, out = mix_node(nt.nodes)
        mix.label = "Aerial over ground"
        if base.is_linked:
            nt.links.new(base.links[0].from_socket, ca)
        else:
            ca.default_value = base.default_value
        nt.links.new(tex.outputs["Color"], cb)
        nt.links.new(opacity.outputs[0], fac)
        nt.links.new(out, base)
        x = bsdf.location.x - 700
        for i, n in enumerate((uvn, tex, opacity, mix)):
            n.location = (x + i * 180, bsdf.location.y - 420)


def add_aerial(scene, cols, here, a, terrain_objs):
    path = os.path.join(here, a["file"])
    if not os.path.exists(path):
        return
    img = bpy.data.images.load(path, check_existing=True)
    img.name = "Aerial photo"
    terrains = [o for o in terrain_objs if o.type == "MESH" and o.name.startswith("Terrain")]
    if terrains:
        for t in terrains:
            drape_aerial(t, img, a)
        return
    # no terrain in the design: lay the photo on a flat plane
    me = bpy.data.meshes.new("Aerial")
    me.from_pydata([(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)], [], [(0, 1, 2, 3)])
    ob = bpy.data.objects.new("Aerial photo", me)
    cols["Terrain"].objects.link(ob)
    x0, y0 = a["top_left"]
    w, h = a["width_m"], a["height_m"]
    r = math.radians(-a["rotation_deg"])
    c, s = math.cos(r), math.sin(r)
    # corners in image space (u right, v down) -> plan
    for i, (u, v) in enumerate([(0, 1), (1, 1), (1, 0), (0, 0)]):
        px, py = u * w, -v * h
        me.vertices[i].co = (x0 + px * c + py * s, y0 - px * s + py * c, -0.01)
    me.update()
    mat = bpy.data.materials.new("Aerial photo")
    if bpy.app.version < (5, 0, 0):
        mat.use_nodes = True
    me.materials.append(mat)
    drape_aerial(ob, img, a)


# ----------------------------------------------------------------------------- sun, sky, lights, cameras
def add_sun(scene, cols, sun):
    d = Vector(sun["direction"]).normalized()
    data = bpy.data.lights.new("Sun", "SUN")
    elev = sun["elevation_deg"]
    data.energy = 4.0 * max(0.0, math.sin(math.radians(max(elev, 0.0)))) ** 0.35 if elev > 0 else 0.0
    data.angle = math.radians(0.53)
    warm = max(0.0, min(1.0, (15.0 - elev) / 15.0))
    data.color = (1.0, 1.0 - 0.18 * warm, 1.0 - 0.45 * warm)
    ob = bpy.data.objects.new("Sun", data)
    ob.location = d * 40.0
    ob.rotation_euler = d.to_track_quat("Z", "Y").to_euler()  # light shines down its -Z, away from the sun
    ob["landscapelogics_time"] = "%s %02d:%02d" % (sun.get("date", ""), int(sun["time"]), round((sun["time"] % 1) * 60))
    cols["Lighting"].objects.link(ob)
    return ob


def add_world(scene, sun):
    world = bpy.data.worlds.new("Sky")
    scene.world = world
    if bpy.app.version < (5, 0, 0):
        world.use_nodes = True
    nt = world.node_tree
    bg = next(n for n in nt.nodes if n.type == "BACKGROUND")
    elev = sun["elevation_deg"]
    if not ADD_SKY:
        bg.inputs[0].default_value = (0.55, 0.7, 0.9, 1)
        return
    sky = nt.nodes.new("ShaderNodeTexSky")
    types = [i.identifier for i in sky.bl_rna.properties["sky_type"].enum_items]
    for t in ("MULTIPLE_SCATTERING", "NISHITA", "SINGLE_SCATTERING", "HOSEK_WILKIE"):
        if t in types:
            sky.sky_type = t
            break
    d = Vector(sun["direction"])
    if hasattr(sky, "sun_elevation"):
        sky.sun_elevation = math.radians(max(elev, -5.0))
        # the sky's sun rotation is a compass bearing: 0 = +Y (north), 90 degrees = +X (east)
        sky.sun_rotation = math.atan2(d.x, d.y) % (2 * math.pi)
        sky.sun_disc = False  # the Sun lamp provides the sun itself
    if hasattr(sky, "sun_direction"):
        sky.sun_direction = d.normalized()
    nt.links.new(sky.outputs[0], bg.inputs[0])
    strength = 0.25 if sky.sky_type in ("MULTIPLE_SCATTERING", "NISHITA", "SINGLE_SCATTERING") else 1.0
    bg.inputs[1].default_value = strength if elev > 0 else 0.02
    sky.location = (bg.location.x - 250, bg.location.y)


def add_lights(cols, lights, on):
    for L in lights:
        kind = "SPOT" if L["kind"] == "spot" else "POINT"
        data = bpy.data.lights.new(L["name"], kind)
        data.color = L["color"][:3]
        # three.js candela -> Blender watts (683 lm/W, 4π sr), with a little extra for EEVEE/Cycles exposure
        data.energy = max(0.5, L["intensity"] * 4 * math.pi / 683 * 60) * LIGHT_POWER_SCALE
        data.shadow_soft_size = 0.05
        if kind == "SPOT":
            data.spot_size = min(math.pi, max(0.05, 2 * L["angle"]))
            data.spot_blend = max(0.0, min(1.0, L["penumbra"]))
        ob = bpy.data.objects.new(L["name"], data)
        ob.location = L["position"]
        if kind == "SPOT" and L.get("target"):
            v = Vector(L["target"]) - Vector(L["position"])
            if v.length > 1e-6:
                ob.rotation_euler = v.to_track_quat("-Z", "Y").to_euler()
        ob.hide_render = not on
        cols["Lighting"].objects.link(ob)


def add_cameras(scene, cols, cams):
    """One camera per saved view. Returns (camera, auto) pairs; auto = added by Landscape Logics, not the designer."""
    made = []
    for c in cams:
        data = bpy.data.cameras.new(c["name"])
        data.sensor_fit = "VERTICAL"
        data.lens_unit = "FOV"
        data.angle_y = math.radians(c["fov"])
        data.clip_start = 0.05
        data.clip_end = 5000
        ob = bpy.data.objects.new(c["name"], data)
        ob.location = c["position"]
        v = Vector(c["target"]) - Vector(c["position"])
        if v.length > 1e-6:
            ob.rotation_euler = v.to_track_quat("-Z", "Y").to_euler()
        if c.get("time") is not None:
            ob["landscapelogics_time_of_day"] = c["time"]
        cols["Cameras"].objects.link(ob)
        made.append((ob, bool(c.get("auto"))))
    return made


WORK_COLLECTIONS = ("Hardscape", "Structures", "Plants", "Furniture", "Lighting")


def add_overview_camera(scene, cols):
    """Frame everything in the landscaping collections, looking at it from the side of the house it is on."""
    pts = []
    for name in WORK_COLLECTIONS:
        col = cols.get(name)
        if not col:
            continue
        for ob in col.all_objects:
            if ob.type == "MESH":
                pts += [ob.matrix_world @ Vector(c) for c in ob.bound_box]
    if not pts:
        return None
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    center = (lo + hi) / 2
    size = max(hi.x - lo.x, hi.y - lo.y, 6.0)
    # bounding-box centers: glTF meshes often keep their origin at the site center
    house = [sum((ob.matrix_world @ Vector(c) for c in ob.bound_box), Vector()) / 8
             for ob in (cols["House"].all_objects if cols.get("House") else []) if ob.type == "MESH"]
    away = Vector((center.x, center.y, 0)) - (sum(house, Vector()) / len(house) if house else Vector())
    away.z = 0
    if away.length < 0.5:
        away = Vector((0.55, -0.9, 0))  # nothing to go by: Landscape Logics' own overview angle (from the south-east)
    away.normalize()
    side = Vector((-away.y, away.x, 0)) * 0.45  # a little off-axis so it reads as 3D
    data = bpy.data.cameras.new("Design Overview")
    data.sensor_fit = "VERTICAL"
    data.lens_unit = "FOV"
    data.angle_y = math.radians(50)
    data.clip_start = 0.05
    data.clip_end = 5000
    ob = bpy.data.objects.new("Design Overview", data)
    target = Vector((center.x, center.y, lo.z + 1.0))
    ob.location = target + (away + side).normalized() * size * 0.95 + Vector((0, 0, size * 0.55))
    ob.rotation_euler = (target - ob.location).to_track_quat("-Z", "Y").to_euler()
    cols["Cameras"].objects.link(ob)
    return ob


def pick_camera(scene, saved, overview):
    """ACTIVE_CAMERA if set, else the first view the designer saved, else the overview, else any camera."""
    every = [ob for ob, _ in saved] + ([overview] if overview else [])
    chosen = None
    if ACTIVE_CAMERA:
        chosen = next((ob for ob in every if ob.name == ACTIVE_CAMERA), None)
        if not chosen:
            log("No camera named %r; using the default" % ACTIVE_CAMERA)
    chosen = chosen or next((ob for ob, auto in saved if not auto), None) or overview or (every[0] if every else None)
    if chosen:
        scene.camera = chosen
        log("Active camera: " + chosen.name)


def render_settings(scene):
    engines = [i.identifier for i in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
    if RENDER_ENGINE.upper() == "CYCLES" and "CYCLES" in engines:
        scene.render.engine = "CYCLES"
    else:
        for e in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
            if e in engines:
                scene.render.engine = e
                break
    scene.render.resolution_x, scene.render.resolution_y = RESOLUTION
    scene.render.resolution_percentage = 100
    try:
        scene.view_settings.view_transform = "AgX"
    except TypeError:
        try:
            scene.view_settings.view_transform = "Filmic"
        except TypeError:
            pass
    ee = getattr(scene, "eevee", None)
    if ee is not None:
        for attr, val in (("use_shadows", True), ("use_raytracing", True), ("use_gtao", True)):
            if hasattr(ee, attr):
                try:
                    setattr(ee, attr, val)
                except Exception:
                    pass


def remove_empty_collections(cols):
    for name, c in cols.items():
        if not c.all_objects:
            bpy.data.collections.remove(c)


# ----------------------------------------------------------------------------- main
def main():
    here = package_dir()
    with open(os.path.join(here, "scene.json"), "r", encoding="utf-8") as f:
        info = json.load(f)
    name = info.get("project") or "Landscape Logics design"
    log("Building '%s' from %s" % (name, here))

    scene = prepare_scene(name)
    set_units(scene, info.get("units"))
    cols = make_collections(scene)
    tagged = import_design(scene, cols, here)
    log("Imported %d objects" % len(tagged))

    a = info.get("aerial")
    drape = a and (a.get("drape") if DRAPE_AERIAL is None else DRAPE_AERIAL)
    if drape:
        add_aerial(scene, cols, here, a, list(cols["Terrain"].objects))
        log("Draped aerial photo")

    add_sun(scene, cols, info["sun"])
    add_world(scene, info["sun"])
    if ADD_LIGHTS and info.get("lights"):
        add_lights(cols, info["lights"], bool(info.get("lights_on")))
    saved = add_cameras(scene, cols, info.get("cameras", [])) if ADD_CAMERAS else []
    overview = add_overview_camera(scene, cols) if ADD_OVERVIEW_CAMERA else None
    pick_camera(scene, saved, overview)
    render_settings(scene)
    remove_empty_collections(cols)

    scene["landscapelogics_project"] = name
    scene["landscapelogics_site_center_plan_m"] = info.get("site_center", [0, 0])
    site = info.get("site") or {}
    if site.get("lat") is not None:
        scene["landscapelogics_lat_lon"] = [site["lat"], site["lon"]]

    summary = ", ".join("%s %d" % (c.name, len(c.all_objects)) for c in scene.collection.children)
    log("Collections: " + summary)

    if SAVE_BLEND:
        out = os.path.join(here, (OUTPUT_NAME or info.get("blend_name") or "design") + ".blend")
        try:
            bpy.ops.file.pack_all()
        except Exception as e:
            log("Couldn't pack textures (%s); they stay next to the .blend" % e)
        bpy.ops.wm.save_as_mainfile(filepath=out)
        log("Saved " + out)


if __name__ == "__main__":
    main()
