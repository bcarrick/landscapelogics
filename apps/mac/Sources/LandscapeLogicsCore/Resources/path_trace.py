"""Render a Landscape Logics scene with Blender Cycles, using only files in the render job."""
import json
import math
from pathlib import Path
import random
import sys

import bpy
from mathutils import Quaternion, Vector


def material(name, rgba, roughness):
    result = bpy.data.materials.new(name)
    result.use_nodes = True
    shader = result.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = rgba
    shader.inputs["Roughness"].default_value = roughness
    return result


def make_world(scene, settings):
    world = bpy.data.worlds.new("Landscape Logics sky")
    scene.world = world
    world.use_nodes = True
    nodes = world.node_tree.nodes
    links = world.node_tree.links
    background = nodes.get("Background")
    night = settings["night"]
    overcast = settings["sky"] == "overcast"
    if night > 0.55 or overcast:
        background.inputs["Color"].default_value = (0.19, 0.27, 0.48, 1) if night > 0.55 else (0.72, 0.78, 0.86, 1)
        background.inputs["Strength"].default_value = 0.13 if night > 0.55 else 0.65
    else:
        sky = nodes.new("ShaderNodeTexSky")
        available = {item.identifier for item in sky.bl_rna.properties["sky_type"].enum_items}
        for mode in ("MULTIPLE_SCATTERING", "NISHITA", "HOSEK_WILKIE"):
            if mode in available:
                sky.sky_type = mode
                break
        direction = Vector(settings["sun"])
        if sky.sky_type in ("MULTIPLE_SCATTERING", "NISHITA"):
            sky.sun_disc = False
            sky.sun_elevation = max(-0.04, math.asin(direction.z))
            sky.sun_rotation = math.atan2(direction.y, direction.x)
            sky.air_density = 1.12
            if hasattr(sky, "dust_density"):
                sky.dust_density = 0.6
            elif hasattr(sky, "aerosol_density"):
                sky.aerosol_density = 0.6
        else:
            sky.sun_direction = direction
        background.inputs["Strength"].default_value = 0.28
        links.new(sky.outputs["Color"], background.inputs["Color"])

    if not overcast and night <= 0.55:
        light = bpy.data.lights.new("Sun", type="SUN")
        light.energy = 2.2 * (1 - 0.7 * night)
        light.angle = math.radians(3.5)
        light.color = settings["sunColor"]
        sun = bpy.data.objects.new("Sun", light)
        scene.collection.objects.link(sun)
        sun["landscapelogics_lighting"] = True
        sun.rotation_euler = Vector(settings["sun"]).to_track_quat("Z", "Y").to_euler()

    for fixture in settings["fixtures"] if settings["lightsOn"] else []:
        light = bpy.data.lights.new("Landscape light", type="POINT")
        light.energy = fixture["power"]
        light.color = fixture["color"]
        light.shadow_soft_size = 0.1
        object_ = bpy.data.objects.new("Landscape light", light)
        scene.collection.objects.link(object_)
        object_["landscapelogics_lighting"] = True
        object_.location = fixture["position"]


def prepare_motion(specifications):
    animated = []
    for spec in specifications:
        node = bpy.data.objects.get(spec["name"])
        if node is None:
            raise RuntimeError(f'Scene animation node {spec["name"]} is missing.')
        kind = spec["kind"]
        inputs = []
        if kind in ("texture", "steam", "twinkle", "chase"):
            for mesh in (node, *node.children_recursive):
                for slot in mesh.material_slots:
                    if slot.material is None or slot.material.node_tree is None:
                        continue
                    copied = slot.material.copy()
                    slot.link = "OBJECT"
                    slot.material = copied
                    tree = copied.node_tree
                    if kind == "texture":
                        coords = tree.nodes.new("ShaderNodeTexCoord")
                        offset = tree.nodes.new("ShaderNodeVectorMath")
                        offset.operation = "ADD"
                        tree.links.new(coords.outputs["UV"], offset.inputs[0])
                        for texture in (n for n in tree.nodes if n.type == "TEX_IMAGE"):
                            tree.links.new(offset.outputs[0], texture.inputs["Vector"])
                        inputs.append(offset.inputs[1])
                    else:
                        shader = next((n for n in tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
                        if shader is not None:
                            inputs.append(shader.inputs["Alpha" if kind == "steam" else "Emission Strength"])
        animated.append((spec, node, node.location.copy(), node.scale.copy(), inputs))
    return animated


def apply_motion(animated, seconds, lights_on):
    def xyz(x, y, z):
        return Vector((x, -z, y))

    for spec, node, origin, size, inputs in animated:
        kind, seed, values = spec["kind"], spec["phase"], spec["values"]

        def phase(speed):
            return (seconds * speed + seed) % 1.0

        if kind == "texture":
            for socket in inputs:
                socket.default_value = (seconds * values[0], -seconds * values[1], 0)
        elif kind == "jet":
            x, y, z, dx, dz = values
            t = phase(0.95)
            node.location = xyz(x + dx * t, y + 0.07 + 1.7 * t * (1 - t), z + dz * t)
            node.scale = size * (0.55 + 0.45 * math.sin(math.pi * t))
        elif kind == "steam":
            t = phase(0.45)
            node.location = origin + xyz(0.33 * t + 0.08 * math.sin(seconds + seed * 11), 0.82 * t, 0.08 * math.cos(seconds + seed * 8))
            node.scale = size * (0.55 + 1.8 * t)
            for socket in inputs:
                socket.default_value = 0.17 * math.sin(math.pi * t)
        elif kind == "snowfall":
            t = phase(0.06 + 0.04 * seed)
            node.location = origin + xyz(1.1 * t + 0.26 * math.sin(seconds * 1.2 + seed * 30), 8 * (1 - t), 0.40 * math.sin(seconds + seed * 7))
        elif kind == "flight":
            radius, speed = values
            angle = (seconds * speed + seed) * math.tau
            node.location = origin + xyz(math.sin(angle) * radius, 0.26 * math.sin(angle * 3), math.cos(angle) * radius)
            node.rotation_mode = "QUATERNION"
            node.rotation_quaternion = Quaternion((0, 0, 1), angle + math.pi / 2)
        elif kind == "wing":
            side, speed = values
            angle = math.sin((seconds * speed + seed) * math.tau) * 0.89 * side
            node.rotation_mode = "QUATERNION"
            node.rotation_quaternion = Quaternion((0, -1, 0), angle)
        elif kind in ("twinkle", "chase"):
            t = phase(1.4 if kind == "twinkle" else 0.72)
            strength = (4.5 if t > 0.68 else 0.30) if kind == "twinkle" else max(0.38, 4.5 * math.sin(math.pi * t))
            for socket in inputs:
                socket.default_value = strength if lights_on else 0


def add_grass_detail(scene, settings):
    # Add close-range blade silhouettes only where the scene ray actually touches terrain.
    # Patios, planting beds, paths and buildings naturally mask out the distribution.
    if not settings["grassDetail"]:
        return
    rng = random.Random(4917)
    eye = Vector(settings["eye"])
    forward = Vector(settings["target"]) - eye
    heading = math.atan2(forward.y, forward.x)
    dep = bpy.context.evaluated_depsgraph_get()
    vertices = []
    faces = []
    for _ in range(46_000):
        radius = 15 * math.sqrt(rng.random())
        theta = rng.uniform(-math.pi, math.pi) if settings["panorama"] else heading + rng.uniform(-1.28, 1.28)
        x = eye.x + math.cos(theta) * radius
        y = eye.y + math.sin(theta) * radius
        hit, point, normal, _, surface, _ = scene.ray_cast(dep, Vector((x, y, eye.z + 45)), Vector((0, 0, -1)), distance=110)
        if not hit or not surface.name.startswith("Landscape Logics terrain") or normal.z < 0.68:
            continue
        for _ in range(2):
            center = point + Vector((rng.uniform(-0.045, 0.045), rng.uniform(-0.045, 0.045), 0.002))
            h = rng.uniform(0.035, 0.088)
            blade = rng.uniform(0.004, 0.010)
            angle = rng.random() * math.tau
            dx, dy = math.cos(angle), math.sin(angle)
            index = len(vertices)
            vertices.extend((center + Vector((-blade * dx, -blade * dy, 0)),
                             center + Vector((blade * dx, blade * dy, 0)),
                             center + Vector((-0.25 * h * dy, 0.25 * h * dx, h))))
            faces.append((index, index + 1, index + 2))
    if not faces:
        return
    mesh = bpy.data.meshes.new("Close grass blades")
    mesh.from_pydata(vertices, [], faces)
    turf = bpy.data.objects.new("Close grass blades", mesh)
    scene.collection.objects.link(turf)
    color = settings["groundColor"]
    for mul in (0.80, 1.08, 1.34):
        mesh.materials.append(material("Grass blade", (color[0] * mul, color[1] * mul, color[2] * mul, 1), 0.83))
    for face in mesh.polygons:
        face.material_index = rng.randrange(3)


def stage(settings, folder):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    # Blender applies glTF's Y-up transform when importing.
    bpy.ops.import_scene.gltf(filepath=str(folder / "scene.glb"))
    scene = bpy.context.scene
    make_world(scene, settings)
    add_grass_detail(scene, settings)

    bpy.ops.mesh.primitive_plane_add(size=2400, location=(0, 0, settings["ground"]))
    apron = bpy.context.object
    apron.name = "Distant ground"
    mat = material("Distant ground", (*settings["groundColor"], 1), 0.98)
    apron.data.materials.append(mat)

    data = bpy.data.cameras.new("Landscape Logics camera")
    camera = bpy.data.objects.new("Landscape Logics camera", data)
    scene.collection.objects.link(camera)
    scene.camera = camera
    camera.location = settings["eye"]
    camera.rotation_euler = (Vector(settings["target"]) - camera.location).to_track_quat("-Z", "Y").to_euler()
    data.clip_end = 2200
    if settings["panorama"]:
        data.type = "PANO"
        data.panorama_type = "EQUIRECTANGULAR"
        heading = Vector(settings["target"]) - camera.location
        heading.z = 0
        if heading.length < 1e-6:
            heading = Vector((0, 1, 0))
        camera.rotation_euler = heading.to_track_quat("-Z", "Y").to_euler()
    else:
        data.sensor_fit = "VERTICAL"
        data.lens_unit = "FOV"
        data.angle_y = math.radians(settings["fov"])

    scene.render.engine = "CYCLES"
    scene.cycles.samples = settings["samples"]
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 8
    scene.cycles.transparent_max_bounces = 12
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.exposure = settings["exposure"]
    scene.render.resolution_x = settings["width"]
    scene.render.resolution_y = settings["height"]
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    frames = settings.get("frames")
    if not frames:
        scene.render.filepath = str(folder / "render.png")
        bpy.ops.render.render(write_still=True)
        return
    animated = prepare_motion(settings.get("motion", []))
    scene.render.use_persistent_data = True
    lighting = (settings["sun"], settings["sunColor"], settings["night"], settings["lightsOn"])
    for index, pose in enumerate(frames):
        state = (pose["sun"], pose["sunColor"], pose["night"], pose["lightsOn"])
        if state != lighting:
            for object_ in list(scene.objects):
                if object_.get("landscapelogics_lighting"):
                    light = object_.data
                    bpy.data.objects.remove(object_, do_unlink=True)
                    if not light.users:
                        bpy.data.lights.remove(light)
            old_world = scene.world
            make_world(scene, dict(settings, **pose))
            if old_world and not old_world.users:
                bpy.data.worlds.remove(old_world)
            lighting = state
        camera.location = pose["eye"]
        camera.rotation_euler = (Vector(pose["target"]) - camera.location).to_track_quat("-Z", "Y").to_euler()
        data.angle_y = math.radians(pose["fov"])
        apply_motion(animated, pose["seconds"], pose["lightsOn"])
        scene.render.filepath = str(folder / f"frame-{index:06d}.png")
        bpy.ops.render.render(write_still=True)



def convert_model(source, output):
    import addon_utils

    extension = source.suffix.lower()
    # Keep installed importers and extension repositories registered, without exporting startup objects.
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    available_addons = {module.__name__ for module in addon_utils.modules()}
    # Operators may exist as Python attributes even when the corresponding add-on is absent.
    def importer(*names):
        for name in names:
            namespace, operator = name.split(".", 1)
            candidate = getattr(getattr(bpy.ops, namespace), operator)
            try:
                candidate.get_rna_type()
                return candidate
            except KeyError:
                pass
        return None

    options = {
        ".obj": ("wm.obj_import", "import_scene.obj"),
        ".fbx": ("import_scene.fbx", "wm.fbx_import"),
        ".3ds": ("import_scene.max3ds", "import_scene.autodesk_3ds"),
        ".skp": ("import_scene.skp", "import_scene.sketchup"),
        ".glb": ("import_scene.gltf",),
        ".gltf": ("import_scene.gltf",),
    }
    extensions = {
        ".3ds": ("io_scene_3ds", "autodesk_3ds_format"),
        ".skp": ("io_import_sketchup", "io_scene_skp", "sketchup_importer"),
    }
    candidates = options.get(extension, ())
    loader = importer(*candidates)
    if not loader:
        for module in sorted(available_addons):
            if module.rsplit(".", 1)[-1] in extensions.get(extension, ()):
                addon_utils.enable(module, default_set=False, persistent=False)
                loader = importer(*candidates)
                if loader:
                    break
    if not loader:
        raise RuntimeError(f"No enabled {extension} importer is available in this Blender installation.")
    outcome = loader(filepath=str(source))
    if "FINISHED" not in outcome or not any(obj.type == "MESH" for obj in bpy.context.scene.objects):
        raise RuntimeError("The source file did not yield any meshes.")
    exporter = bpy.ops.wm.usd_export
    properties = exporter.get_rna_type().properties
    options = {"filepath": str(output), "export_materials": True}
    if "export_textures_mode" in properties:
        options["export_textures_mode"] = "NEW"
    elif "export_textures" in properties:
        options["export_textures"] = True
    outcome = exporter(**options)
    if "FINISHED" not in outcome or not output.is_file():
        raise RuntimeError("Blender did not write the USDZ model.")


if __name__ == "__main__":
    arguments = sys.argv[sys.argv.index("--") + 1:]
    if arguments[0] == "convert-model":
        convert_model(Path(arguments[1]), Path(arguments[2]))
    else:
        job = Path(arguments[0])
        with job.open(encoding="utf-8") as handler:
            stage(json.load(handler), job.parent)
