Landscape Logics design for Blender
=============================

This folder turns your Landscape Logics design into a ready-to-render Blender file ({{NAME}}.blend).

Quickest way (Blender 4.2 or newer installed in the usual place):
  Mac:      double-click Build-Blend-File.command
            (the first time macOS may say it can't verify the file: right-click it > Open > Open)
  Windows:  double-click Build-Blend-File.bat

{{NAME}}.blend appears in this folder after a few seconds. Open it in Blender.

Other ways
  Terminal:  blender --background --python build_blend.py
  Blender:   Scripting tab > Open > build_blend.py > Run Script
             (builds into a new scene in the open file and saves it as {{NAME}}.blend)

What you get
  * Meters, with Blender's axes matching the plan: +X east, +Y north, +Z up, origin at the site center
  * Collections: House, Hardscape, Structures, Plants, Furniture, Lighting, Terrain (and Other)
  * Every object named as in Landscape Logics; custom properties hold the Landscape Logics type, id and plant species
  * A sun and sky for the design's date and time of day, matching the Landscape Logics sun
  * A camera for each saved view (the first is the active camera) in the Cameras collection
  * Landscape and string lights as Blender lights (switched on for render if the design is set at night)
  * The aerial photo draped on the terrain (when it was shown in 3D in Landscape Logics)
  * EEVEE, 1920x1080, AgX color, all textures packed into the .blend

Files
  design.glb        the 3D design (also opens directly in Blender: File > Import > glTF 2.0)
  scene.json        cameras, sun, lights and aerial placement used by the script
  aerial.jpg/png    the site's aerial photo, if the design had one
  build_blend.py    the build script; settings at the top (aerial, sky, light power, Cycles, ...)

The lawn's individual grass blades aren't included. For close-up lawns, add a particle or geometry-nodes
grass system to the Terrain object in Blender.
