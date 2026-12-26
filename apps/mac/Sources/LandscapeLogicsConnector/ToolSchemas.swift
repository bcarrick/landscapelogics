// The tools the Mac connector offers, run by LandscapeLogicsCore/Agent/AgentTools.swift and LandscapeLogicsApp/AgentHost.swift.
// Where the Mac works like the web app, this matches the web connector (landscapelogics/mcp/server.mjs) exactly;
// scripts/check-tool-schemas.mjs compares the two and lists the intended differences, and
// AgentToolSchemaTests checks that the Mac code reads every option offered here.

let toolSchemasJSON = #"""
{
 "instructions": "Landscape Logics is a 3D landscape design app open on the user's Mac (Landscape Logics for Mac). These tools edit the open design in the frontmost project window.\n\nCoordinates and units\n- Plan coordinates use the project's units (feet for imperial, meters for metric). Origin = site center. x = east (right), y = north (up). get_design reports the site's x_range and y_range.\n- Any length or coordinate may be a number (project units) or a string with units, e.g. \"12'6\\\"\", \"18in\", \"3.5m\".\n- Points are [x, y]. In a path, an optional third number is an arc bulge for the segment that starts there (tan(sweep/4); 0.41 \u2248 quarter circle, positive bows to the right of travel).\n- Shapes: {\"rect\": {\"x\", \"y\", \"width\", \"depth\"}} centered on x,y (width along x, depth along y), {\"circle\": {\"x\", \"y\", \"radius\"}}, or {\"points\": [[x,y], ...]}.\n- Heights: hardscape height is the top surface above the ground at its center (0 = at grade; patios usually 0 to 2 in). House height = wall height. Decks: surface height above grade.\n- Object rotation 0 faces south (toward -y); rotation_deg turns counter-clockwise.\n\nRecommended workflow\n1. get_design to see the site and existing objects (or new_project).\n2. For a real property, optionally load_lot_from_address (sends the address to OpenStreetMap; loads aerial imagery, terrain, and building footprints), then render_plan to see the aerial and trace from it.\n3. Add the house first, then hardscapes (patio, walks, driveway), decks, walls/fences, structures, then plants and objects. Use search_catalog to find plant, item, and material ids before using them.\n4. After a few changes, render_plan (top view with dimensions) and render_3d (perspective) to check your work, then fix problems with update_object or delete_objects. For a captured property, compare_view checks each \"Photo: …\" view against its real photo, and ground_point measures positions from the photo's pixels.\n5. get_quantities for areas, materials, plant counts, and a cost estimate. save_project when the user is happy (it saves the document; for a new design macOS asks the user where to save).\n\nEvery change is one undo step in the app; the user can see and adjust everything you do.\n\nNative app notes: fog shows in the live 3D view only, not in render_3d images. export_ar makes a USDZ for AR Quick Look on iPhone, iPad or Vision Pro.",
 "tools": [
  {
   "name": "get_design",
   "description": "Summary of the open design: units, site size and extents, environment, saved views, and every object with id, type, center, size, area and key properties.",
   "inputSchema": {
    "type": "object",
    "properties": {}
   },
   "annotations": {
    "readOnlyHint": true
   }
  },
  {
   "name": "search_catalog",
   "description": "Search the plant (403 species), object (220 items: furniture, kitchen appliances, fire features, lights, decor, play, vehicles...) or material (270) catalogs. Returns ids to pass to other tools.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "catalog": {
      "type": "string",
      "enum": [
       "plants",
       "items",
       "materials"
      ]
     },
     "query": {
      "description": "words to match, e.g. \"japanese maple\", \"fire pit\", \"flagstone\"",
      "type": "string"
     },
     "category": {
      "description": "plants: shade-tree, ornamental-tree, conifer, palm, shrub, flowering-shrub, hedge, perennial, grass, groundcover, succulent... items: lounge, dining, kitchen, fire, lighting, shade, pots, decor, structures, play, utility, rocks... materials: pavers, brick, concrete, natural-stone, tile, wood-decking, composite-decking, wall-stone, block, stucco, siding, roofing, grass, mulch, gravel, countertop...",
      "type": "string"
     },
     "zone": {
      "description": "USDA hardiness zone filter for plants",
      "type": "number"
     },
     "limit": {
      "type": "number"
     }
    },
    "required": [
     "catalog"
    ]
   },
   "annotations": {
    "readOnlyHint": true
   }
  },
  {
   "name": "new_project",
   "description": "Start a new design in a new Landscape Logics window. template \"sample\" opens a complete example backyard.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "name": {
      "type": "string"
     },
     "template": {
      "type": "string",
      "enum": [
       "empty",
       "sample"
      ]
     },
     "width": {
      "description": "lot width (east-west)",
      "type": [
       "number",
       "string"
      ]
     },
     "depth": {
      "description": "lot depth (north-south)",
      "type": [
       "number",
       "string"
      ]
     },
     "units": {
      "type": "string",
      "enum": [
       "imperial",
       "metric"
      ]
     }
    }
   }
  },
  {
   "name": "set_site",
   "description": "Change lot size, north rotation, USDA zone, address, client, or project name.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "width": {
      "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
      "type": [
       "number",
       "string"
      ]
     },
     "depth": {
      "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
      "type": [
       "number",
       "string"
      ]
     },
     "north_deg": {
      "type": "number"
     },
     "usda_zone": {
      "type": "number"
     },
     "address": {
      "type": "string"
     },
     "client": {
      "type": "string"
     },
     "project_name": {
      "type": "string"
     }
    }
   }
  },
  {
   "name": "load_lot_from_address",
   "description": "Load a real property: geocodes the address with OpenStreetMap (the address is sent to that service), then places aerial imagery to scale, terrain elevation, and building footprints (as houses). Ask the user before sending their home address.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "address": {
      "type": "string"
     },
     "imagery": {
      "type": "boolean"
     },
     "terrain": {
      "type": "boolean"
     },
     "buildings": {
      "type": "boolean"
     }
    },
    "required": [
     "address"
    ]
   }
  },
  {
   "name": "add_object",
   "description": "Add a design element. types: house, hardscape (patio/walkway/driveway/step/lawn/bed/gravel/kitchen base), pool, spa, pond, stream, irrigation_pipe, sprinkler, irrigation_valve, deck, wall (garden/seat/retaining/hedge via kind), fence, planter, custom (extruded shape: benches, bars, columns, fire pit surrounds), pergola, kitchen (outdoor kitchen island; shape is the back line as points), steps (position + direction_deg), string_lights (points), terrain_line (contour; elevation_value), property_line, label (position + text).",
   "inputSchema": {
    "type": "object",
    "properties": {
     "type": {
      "type": "string",
      "enum": [
       "house",
       "hardscape",
       "pool",
       "spa",
       "pond",
       "stream",
       "deck",
       "wall",
       "fence",
       "planter",
       "custom",
       "pergola",
       "kitchen",
       "steps",
       "string_lights",
       "terrain_line",
       "property_line",
       "label",
       "irrigation_pipe",
       "sprinkler",
       "irrigation_valve"
      ]
     },
     "water_depth": {"type": ["number", "string"], "description": "Water depth for a pool, spa, pond or stream, in project units or with units."},
     "coverage_radius": {"type": ["number", "string"], "description": "Sprinkler coverage radius, in project units or with units."},
     "bearing_deg": {"type": "number", "description": "Center of sprinkler coverage clockwise from true north."},
     "sweep_deg": {"type": "number", "minimum": 1, "maximum": 360, "description": "Sprinkler coverage angle."},
     "shape": {
      "type": "object",
      "properties": {
       "rect": {
        "description": "rectangle centered on x,y",
        "type": "object",
        "properties": {
         "x": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "y": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "width": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "depth": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         }
        },
        "required": [
         "x",
         "y",
         "width",
         "depth"
        ]
       },
       "circle": {
        "type": "object",
        "properties": {
         "x": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "y": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "radius": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         }
        },
        "required": [
         "x",
         "y",
         "radius"
        ]
       },
       "points": {
        "description": "polygon or polyline points",
        "type": "array",
        "items": {
         "minItems": 2,
         "maxItems": 4,
         "type": "array",
         "items": {
          "type": [
           "number",
           "string"
          ]
         },
         "description": "[x, y] or [x, y, bulge]"
        }
       }
      },
      "description": "exactly one of rect, circle, points"
     },
     "position": {
      "description": "steps: top edge center; label, sprinkler, irrigation_valve: location",
      "minItems": 2,
      "maxItems": 4,
      "type": "array",
      "items": {
       "type": [
        "number",
        "string"
       ]
      }
     },
     "direction_deg": {
      "description": "steps: direction they go down (0 east, 90 north, 180 west, 270 south)",
      "type": "number"
     },
     "width": {
      "description": "steps width",
      "type": [
       "number",
       "string"
      ]
     },
     "elevation_value": {
      "description": "terrain_line elevation",
      "type": [
       "number",
       "string"
      ]
     },
     "name": {
      "type": "string"
     },
     "kind": {
      "description": "hardscape: patio|walkway|driveway|step|lawn|bed|gravel|kitchen|other. wall: wall|retaining|fence|railing|hedge",
      "type": "string"
     },
     "height": {
      "description": "height (house: wall height; steps: total top height)",
      "type": [
       "number",
       "string"
      ]
     },
     "thickness": {
      "description": "wall width, planter wall width, or slab thickness",
      "type": [
       "number",
       "string"
      ]
     },
     "elevation": {
      "description": "base elevation offset (custom shapes, pergolas, kitchens, objects) or house floor height above grade",
      "type": [
       "number",
       "string"
      ]
     },
     "material": {
      "description": "main material id (search_catalog catalog \"materials\"); e.g. hardscape surface, deck boards, wall face, house siding",
      "type": "string"
     },
     "secondary_material": {
      "description": "secondary material id: hardscape coping, planter fill, house roof, wall cap, kitchen countertop, custom shape sides, pergola cover",
      "type": "string"
     },
     "follow_terrain": {
      "description": "hardscape/planter follows the slope (true) or sits level (false)",
      "type": "boolean"
     },
     "coping": {
      "description": "hardscape border/coping on or off",
      "type": "boolean"
     },
     "railing": {
      "description": "deck, hardscape, or steps railing",
      "type": "boolean"
     },
     "roof_style": {
      "type": "string",
      "enum": [
       "hip",
       "gable",
       "shed",
       "flat",
       "none"
      ]
     },
     "roof_pitch": {
      "description": "e.g. \"6/12\"",
      "type": [
       "string",
       "number"
      ]
     },
     "fence_style": {
      "type": "string",
      "enum": [
       "privacy",
       "board-on-board",
       "picket",
       "horizontal",
       "split-rail",
       "wrought-iron",
       "chain-link",
       "vinyl",
       "lattice-top",
       "glass",
       "cable",
       "baluster",
       "ranch"
      ]
     },
     "preset": {
      "description": "wall/fence preset id, e.g. cedar-privacy-6, white-picket-4, black-iron-5, stone-seat-wall, block-retaining, boxwood-hedge",
      "type": "string"
     },
     "closed": {
      "description": "close a wall/fence/terrain line into a loop",
      "type": "boolean"
     },
     "text": {
      "type": "string"
     },
     "steps": {
      "description": "number of steps (steps type)",
      "type": "number"
     },
     "rotation_deg": {
      "type": "number"
     },
     "properties": {
      "description": "advanced: raw object fields (meters) merged into the object, e.g. {\"coping\": {\"width\": 0.4}}",
      "type": "object",
      "propertyNames": {
       "type": "string"
      },
      "additionalProperties": {}
     }
    },
    "required": [
     "type"
    ]
   }
  },
  {
   "name": "add_opening",
   "description": "Add a door, window, or garage door to a house wall. Pick the wall by compass side (north/south/east/west) or edge index (edge i runs from corner i to corner i+1; see get_design corners).",
   "inputSchema": {
    "type": "object",
    "properties": {
     "recess": {"type": ["number", "string"], "description": "how far the opening is set back into the wall (deep-set windows and doors)"},
     "house_id": {
      "type": "string"
     },
     "wall": {
      "type": "string",
      "enum": [
       "north",
       "south",
       "east",
       "west"
      ]
     },
     "edge": {
      "type": "number"
     },
     "kind": {
      "type": "string",
      "enum": [
       "window",
       "picture",
       "door",
       "french",
       "slider",
       "garage",
       "opening"
      ]
     },
     "offset": {
      "description": "distance from the wall start corner to the opening center (default: middle of the wall)",
      "type": [
       "number",
       "string"
      ]
     },
     "width": {
      "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
      "type": [
       "number",
       "string"
      ]
     },
     "height": {
      "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
      "type": [
       "number",
       "string"
      ]
     },
     "sill": {
      "description": "bottom of the opening above the floor",
      "type": [
       "number",
       "string"
      ]
     },
     "color": {
      "type": "string"
     }
    },
    "required": [
     "house_id"
    ]
   }
  },
  {
   "name": "place_plants",
   "description": "Place plants by species id (or common name). Give explicit positions or a straight row with a count. scale 1 = mature size; smaller values show newly planted size.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "species": {
      "type": "string"
     },
     "positions": {
      "type": "array",
      "items": {
       "minItems": 2,
       "maxItems": 4,
       "type": "array",
       "items": {
        "type": [
         "number",
         "string"
        ]
       },
       "description": "[x, y] or [x, y, bulge]"
      }
     },
     "row": {
      "type": "object",
      "properties": {
       "from": {
        "minItems": 2,
        "maxItems": 4,
        "type": "array",
        "items": {
         "type": [
          "number",
          "string"
         ]
        },
        "description": "[x, y] or [x, y, bulge]"
       },
       "to": {
        "minItems": 2,
        "maxItems": 4,
        "type": "array",
        "items": {
         "type": [
          "number",
          "string"
         ]
        },
        "description": "[x, y] or [x, y, bulge]"
       },
       "count": {
        "type": "number"
       }
      },
      "required": [
       "from",
       "to",
       "count"
      ]
     },
     "scale": {
      "type": "number"
     },
     "container": {
      "description": "1gal, 3gal, 5gal, 15gal, 24box, 36box, bb, flat...",
      "type": "string"
     }
    },
    "required": [
     "species"
    ]
   }
  },
  {
   "name": "place_items",
   "description": "Place objects (furniture, grills, fire pits, lights, pots, play equipment, vehicles, people...). Positions are [x, y, rotation_deg]; rotation 0 faces south. Objects sit on patios, decks, and counters automatically.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "item": {
      "type": "string"
     },
     "positions": {
      "type": "array",
      "items": {
       "minItems": 2,
       "maxItems": 4,
       "type": "array",
       "items": {
        "type": [
         "number",
         "string"
        ]
       },
       "description": "[x, y] or [x, y, bulge]"
      }
     },
     "colors": {
      "description": "color slot -> hex, see search_catalog colors",
      "type": "object",
      "propertyNames": {
       "type": "string"
      },
      "additionalProperties": {
       "type": "string"
      }
     },
     "scale": {
      "type": "number"
     }
    },
    "required": [
     "item",
     "positions"
    ]
   }
  },
  {
   "name": "update_object",
   "description": "Change an existing object: any add_object option, a new shape, a new position (plants/objects/labels), move by [dx, dy], or rotate_deg about its center.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "id": {
      "type": "string"
     },
     "shape": {
      "type": "object",
      "properties": {
       "rect": {
        "description": "rectangle centered on x,y",
        "type": "object",
        "properties": {
         "x": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "y": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "width": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "depth": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         }
        },
        "required": [
         "x",
         "y",
         "width",
         "depth"
        ]
       },
       "circle": {
        "type": "object",
        "properties": {
         "x": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "y": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         },
         "radius": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         }
        },
        "required": [
         "x",
         "y",
         "radius"
        ]
       },
       "points": {
        "description": "polygon or polyline points",
        "type": "array",
        "items": {
         "minItems": 2,
         "maxItems": 4,
         "type": "array",
         "items": {
          "type": [
           "number",
           "string"
          ]
         },
         "description": "[x, y] or [x, y, bulge]"
        }
       }
      },
      "description": "exactly one of rect, circle, points"
     },
     "position": {
      "minItems": 2,
      "maxItems": 4,
      "type": "array",
      "items": {
       "type": [
        "number",
        "string"
       ]
      },
      "description": "[x, y] or [x, y, bulge]"
     },
     "move": {
      "description": "[dx, dy]",
      "minItems": 2,
      "maxItems": 4,
      "type": "array",
      "items": {
       "type": [
        "number",
        "string"
       ]
      }
     },
     "rotate_deg": {
      "type": "number"
     },
     "name": {
      "type": "string"
     },
     "kind": {
      "description": "hardscape: patio|walkway|driveway|step|lawn|bed|gravel|kitchen|other. wall: wall|retaining|fence|railing|hedge",
      "type": "string"
     },
     "height": {
      "description": "height (house: wall height; steps: total top height)",
      "type": [
       "number",
       "string"
      ]
     },
     "thickness": {
      "description": "wall width, planter wall width, or slab thickness",
      "type": [
       "number",
       "string"
      ]
     },
     "elevation": {
      "description": "base elevation offset (custom shapes, pergolas, kitchens, objects) or house floor height above grade",
      "type": [
       "number",
       "string"
      ]
     },
     "material": {
      "description": "main material id (search_catalog catalog \"materials\"); e.g. hardscape surface, deck boards, wall face, house siding",
      "type": "string"
     },
     "secondary_material": {
      "description": "secondary material id: hardscape coping, planter fill, house roof, wall cap, kitchen countertop, custom shape sides, pergola cover",
      "type": "string"
     },
     "follow_terrain": {
      "description": "hardscape/planter follows the slope (true) or sits level (false)",
      "type": "boolean"
     },
     "coping": {
      "description": "hardscape border/coping on or off",
      "type": "boolean"
     },
     "railing": {
      "description": "deck, hardscape, or steps railing",
      "type": "boolean"
     },
     "roof_style": {
      "type": "string",
      "enum": [
       "hip",
       "gable",
       "shed",
       "flat",
       "none"
      ]
     },
     "roof_pitch": {
      "description": "e.g. \"6/12\"",
      "type": [
       "string",
       "number"
      ]
     },
     "fence_style": {
      "type": "string",
      "enum": [
       "privacy",
       "board-on-board",
       "picket",
       "horizontal",
       "split-rail",
       "wrought-iron",
       "chain-link",
       "vinyl",
       "lattice-top",
       "glass",
       "cable",
       "baluster",
       "ranch"
      ]
     },
     "preset": {
      "description": "wall/fence preset id, e.g. cedar-privacy-6, white-picket-4, black-iron-5, stone-seat-wall, block-retaining, boxwood-hedge",
      "type": "string"
     },
     "closed": {
      "description": "close a wall/fence/terrain line into a loop",
      "type": "boolean"
     },
     "text": {
      "type": "string"
     },
     "steps": {
      "description": "number of steps (steps type)",
      "type": "number"
     },
     "rotation_deg": {
      "type": "number"
     },
     "properties": {
      "description": "advanced: raw object fields (meters) merged into the object, e.g. {\"coping\": {\"width\": 0.4}}",
      "type": "object",
      "propertyNames": {
       "type": "string"
      },
      "additionalProperties": {}
     }
    },
    "required": [
     "id"
    ]
   }
  },
  {
   "name": "delete_objects",
   "description": "Delete objects by id.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "ids": {
      "type": "array",
      "items": {
       "type": "string"
      }
     }
    },
    "required": [
     "ids"
    ]
   },
   "annotations": {
    "destructiveHint": true
   }
  },
  {
   "name": "set_terrain",
   "description": "Shape the ground: an overall slope (which side is low and the total drop across the lot), elevation points [x, y, elevation, blend_radius?] for mounds and dips, or clear them. ground_material changes the lawn.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "slope": {
      "description": "null turns the slope off",
      "anyOf": [
       {
        "type": "object",
        "properties": {
         "downhill": {
          "type": "string",
          "enum": [
           "north",
           "south",
           "east",
           "west"
          ]
         },
         "drop": {
          "description": "number in project units, or a string with units like \"12'6\\\"\" or \"3.5m\"",
          "type": [
           "number",
           "string"
          ]
         }
        },
        "required": [
         "downhill",
         "drop"
        ]
       },
       {
        "type": "null"
       }
      ]
     },
     "elevation_points": {
      "type": "array",
      "items": {
       "minItems": 2,
       "maxItems": 4,
       "type": "array",
       "items": {
        "type": [
         "number",
         "string"
        ]
       },
       "description": "[x, y] or [x, y, bulge]"
      }
     },
     "clear_points": {
      "type": "boolean"
     },
     "ground_material": {
      "type": "string"
     }
    }
   }
  },
  {
   "name": "set_environment",
   "description": "Time of day (0-24, e.g. 13 day, 19.6 dusk, 22 night), season, sky, surroundings, landscape lights, fire features, fog.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "time": {
      "type": "number"
     },
     "season": {
      "type": "string",
      "enum": [
       "spring",
       "summer",
       "fall",
       "winter"
      ]
     },
     "sky": {
      "type": "string",
      "enum": [
       "clear",
       "partly-cloudy",
       "overcast"
      ]
     },
     "surroundings": {
      "type": "string",
      "enum": [
       "suburban",
       "forest",
       "meadow",
       "mountains",
       "desert",
       "ocean",
       "none"
      ]
     },
     "lights": {
      "type": "string",
      "enum": [
       "auto",
       "on",
       "off"
      ]
     },
     "fire": {
      "type": "boolean"
     },
     "fog": {
      "type": "number",
      "description": "Atmospheric haze, 0 (none) to 1 (thick). Default 0.25. Shows in the app's live 3D view only, not in render_3d images."
     }
    }
   }
  },
  {
   "name": "render_3d",
   "description": "Render a 3D image of the design to check your work. view: overview (default), north/south/east/west/southeast/... (looking from that side), a saved view name, or a custom eye [x, y, height] and target [x, y, height]. Optional fov (horizontal degrees) to match a photo, and time of day just for this render.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "view": {
      "type": "string"
     },
     "eye": {
      "minItems": 2,
      "maxItems": 4,
      "type": "array",
      "items": {
       "type": [
        "number",
        "string"
       ]
      },
      "description": "[x, y] or [x, y, bulge]"
     },
     "target": {
      "minItems": 2,
      "maxItems": 4,
      "type": "array",
      "items": {
       "type": [
        "number",
        "string"
       ]
      },
      "description": "[x, y] or [x, y, bulge]"
     },
     "fov": {
      "type": "number",
      "description": "horizontal field of view in degrees (default about 72 for a 1280×800 render); match a photo's field of view to compare the model with it"
     },
     "time": {
      "type": "number"
     },
     "width": {
      "type": "number"
     },
     "height": {
      "type": "number"
     }
    }
   },
   "annotations": {
    "readOnlyHint": true
   }
  },
  {
   "name": "compare_view",
   "description": "Check the design against the real photo behind a saved photo view (\"Photo: pano1_front\", which Property Capture makes for each Street View photo). Returns one image: the photo with a grid in its own pixels, a render from the same camera, size and field of view, the render over the photo, and the design's outlines drawn onto the photo (houses red, plants green, hardscape orange, lawn light blue, walls cyan, lot lines yellow), with a numbered list of what's in view and each object's photo pixel. Where an outline misses what it stands for in the photo, move the object; use ground_point to measure where things really are. The photo is found in the design's capture folder, or pass photo.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "view": {
      "type": "string",
      "description": "name of a saved photo view, e.g. \"Photo: pano1_front\""
     },
     "photo": {
      "type": "string",
      "description": "path to the photo, if it isn't in the design's folder (absolute, or relative to the design's folder)"
     },
     "outlines": {
      "type": "boolean",
      "description": "draw the design's outlines on the photo (default true)"
     },
     "opacity": {
      "type": "number",
      "description": "how strongly the render shows over the photo in the overlay, 0.1 to 0.9 (default 0.5)"
     }
    },
    "required": [
     "view"
    ]
   },
   "annotations": {
    "readOnlyHint": true
   }
  },
  {
   "name": "ground_point",
   "description": "Measure from a photo: for pixels in the photo behind a saved photo view (origin top left, as on compare_view's grid), returns where each one meets the design's terrain as plan x, y (project units, and in meters as \"4.21m\" strings ready for other tools), with the ground elevation, the distance from the camera and the objects already at that spot. Pick the bottom of what you want: where a trunk meets the ground, a bed's edge on the lawn, a driveway edge. Street View cameras can be a few meters off, so measure the same thing in two photos when it matters.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "view": {
      "type": "string",
      "description": "name of a saved photo view, e.g. \"Photo: pano1_front\""
     },
     "points": {
      "type": "array",
      "minItems": 1,
      "maxItems": 60,
      "items": {
       "type": "array",
       "minItems": 2,
       "maxItems": 2,
       "items": {
        "type": "number"
       }
      },
      "description": "[[px, py], ...] in the photo's pixels, origin top left"
     },
     "photo": {
      "type": "string",
      "description": "path to the photo, if it isn't in the design's folder"
     }
    },
    "required": [
     "view",
     "points"
    ]
   },
   "annotations": {
    "readOnlyHint": true
   }
  },
  {
   "name": "render_plan",
   "description": "Render the 2D site plan (north up, with grid and dimensions) to check positions and layout.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "width": {
      "type": "number"
     },
     "height": {
      "type": "number"
     },
     "dimensions": {
      "type": "boolean"
     },
     "style": {
      "type": "string",
      "enum": [
       "color",
       "bw"
      ]
     }
    }
   },
   "annotations": {
    "readOnlyHint": true
   }
  },
  {
   "name": "get_quantities",
   "description": "Quantities for the design (areas, volumes, wall faces and blocks, deck boards, fence posts, plant schedule, lighting count, cut/fill) plus a rough installed-cost estimate.",
   "inputSchema": {
    "type": "object",
    "properties": {}
   },
   "annotations": {
    "readOnlyHint": true
   }
  },
  {
   "name": "save_project",
   "description": "Save the open design as a .landscapelogics document (Landscape Logics for Mac design; JSON inside). If it has never been saved, macOS shows a Save dialog for the user.",
   "inputSchema": {
    "type": "object",
    "properties": {}
   }
  },
  {
   "name": "export_ar",
   "description": "Export the design as a 3D model: USDZ for AR Quick Look, so the user can place it in the real world on an iPhone, iPad or Apple Vision Pro; GLB for Blender, Unity (with glTFast), Android and the web; or OBJ for Unity without packages and other 3D apps. Lights, sky and the horizon are left out; the ground at the center of the site sits at the model's origin. The file is written next to the saved document (or to Downloads if the design hasn't been saved) and shown in Finder. Returns the file path and size.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "format": {"type": "string", "enum": ["usdz", "glb", "obj"], "description": "usdz (default) for AR Quick Look on Apple devices; glb for Blender (built-in glTF importer), Unity with the glTFast package, Android AR and the web; obj (a folder with .obj, .mtl and textures) for Unity without packages and most other 3D apps."},
     "scale": {"type": "string", "enum": ["full", "tabletop"], "description": "full = real-world size, for walking the actual site. tabletop = the whole site about 0.9 m across, for viewing on a table. Default full."},
     "include_house": {"type": "boolean", "description": "Include the house. Default true."},
     "include_surroundings": {"type": "boolean", "description": "Include neighboring houses and trees beyond the lot. Default false."}
    }
   }
  },
  {
   "name": "undo",
   "description": "Undo the last change(s) in the app.",
   "inputSchema": {
    "type": "object",
    "properties": {
     "steps": {
      "type": "number"
     }
    }
   }
  }
 ]
}
"""#
