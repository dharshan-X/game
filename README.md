# Handpainted Open World

Godot 4.8 project featuring a high-detail hand-painted open-world terrain, 3D sculpted rock outcrops, three tree species, three bush species, and dense `MultiMeshInstance3D` 3D curved grass & wildflower meadows.

## Environment Setup

The repository includes `.agents/environment.json` and `.agents/install.sh` so remote development environments install the full toolchain automatically:

- **Godot 4.8-stable** (`godot`, `godot4` in `~/.local/bin`)
- **Software Vulkan**: `mesa-vulkan-drivers` (Lavapipe) for headless `Forward+` rendering
- **3D Modeling & Asset Pipeline**: Blender 4.0.2 (headless CLI + system `python3-numpy`/`python3-pil` for glTF 2.0 export), ImageMagick, FFmpeg
- **GDScript & Python Tooling**: `gdtoolkit==4.8.0` (`gdformat`, `gdlint`), Pillow, NumPy, SciPy

Run manually if needed:

```bash
bash .agents/install.sh
```

> **Note:** Godot export templates (~1.35 GB) are intentionally omitted from `.agents/install.sh` to keep startup fast.

## Hand-Painted World Assets & Shaders

### 3D Models (`assets/models/`)
- **Terrain (`assets/models/terrain/terrain_chunk.glb`)**: 240m × 240m (`321×321` vertices, `204,800` triangles) sculpted open-world terrain with rolling meadow hills, a winding Catmull-Rom dirt & pebble trail, an ancient oak overlook knoll, eroded gullies, stratified northern/eastern cliff escarpments, baked RGBA vertex colors (AO, slope, ridge convexity, trail mask), and full trimesh collision.
- **Rock Outcrops (`assets/models/rocks/`)**: `cliff_outcrop.glb`, `mossy_boulder.glb`, and `trail_stones.glb` — Voronoi-sliced chiseled planar rocks with moss-cap and ridge-highlight vertex masks.
- **Trees (`assets/models/trees/`)**:
  - `tree_ancient_oak.glb`: Gnarled S-curved trunk, 6 flared buttress roots, multi-tier boughs, and volumetric leaf-bouquet clouds with transferred spherical canopy normals.
  - `tree_silver_birch.glb`: Twin leaning birch stems + sapling with peeled ivory bark and airy sun-dappled leaf sprays.
  - `tree_highland_pine.glb`: 13 cascading conical whorls of drooping needle-fan boughs on a fluted pine trunk.
- **Bushes (`assets/models/bushes/`)**:
  - `bush_lush_shrub.glb`: Multi-lobe woodland shrub with woody basal stems and hemispherical dome normals.
  - `bush_wildrose.glb`: Flowering shrub crowned with 30 sculpted 3D cupped coral-pink wildrose blossoms.
  - `bush_fern_thicket.glb`: Multi-crown undergrowth fern thicket of 51 arching 4-segment 3D curved pinnate fronds.
- **3D Grass & Meadow Flora (`assets/models/grass/`)**:
  - `grass_tuft_lush.glb`: 20 curved, tapering 4-segment 3D blades with upward-blended meadow normals.
  - `grass_tuft_tall.glb`: 18 taller windswept fescue blades.
  - `grass_wildflower_patch.glb`: 14 curved 3D grass blades interwoven with 7 3D cupped daisies, forget-me-nots, and wildroses.

### Custom Godot 4.8 Shaders (`shaders/`)
- `handpainted_sky.gdshader`: 3-stop cerulean-to-apricot sky dome with sun glow and billowy gouache cumulus clouds.
- `handpainted_terrain.gdshader`: Height-blended 4-layer splat shader (grass, dirt trail, triplanar cliff rock, woodland moss) with dual-scale anti-tiling, macro cloud-dapple tinting, and soft gouache lighting.
- `handpainted_rock.gdshader`: World-space triplanar rock with height-blended velvety moss caps and chiseled ridge highlights.
- `handpainted_bark.gdshader`: Normal-mapped painted bark with organic branch sway and creeping root moss.
- `handpainted_foliage.gdshader`: Double-sided alpha-scissor volumetric canopy shader locking transferred spherical cloud normals across front and back faces, with dual-frequency wind flutter and warm leaf backlight translucency.
- `handpainted_grass.gdshader`: Fuses blade roots directly into the underlying world-space `grass_meadow` terrain brushstrokes, with rolling wind-gust waves, wind sheen, and sun backlight glow.

## Controls (Interactive Camera)

- **`W` `A` `S` `D` / `Q` `E`**: Fly horizontally / vertically (`Shift` to sprint)
- **Hold Right Mouse Button**: Look around
- **`1` – `5`**: Snap to the 5 curated scenic viewpoints (Hero Vista, Ancient Oak Portrait, Bushes & Wildflowers Glade, Low Meadow & Trail, Cliff Escarpment & Highland Pines)

## Regenerating Assets & Running Verification

```bash
# 1. Regenerate all 1024x1024 seamless hand-painted gouache textures & RGBA foliage atlases
python3 tools/generate_handpainted_textures.py

# 2. Sculpt 240m x 240m heightfield, splatmap, macro tint, 16-bit height PNG, and prop layout
python3 tools/generate_terrain_data.py

# 3. Rebuild terrain, rock, tree, bush, and 3D grass .glb models in Blender 4.0
blender --background --python tools/build_terrain_and_rocks_blender.py
blender --background --python tools/build_foliage_models_blender.py

# 4. Import assets and run headless verification suite
godot --headless --import --quit
godot --headless --script res://tests/smoke_test.gd

# 5. Format and lint all GDScript files
gdformat --check scripts tests
gdlint scripts tests

# 6. Render 5 Forward+ Vulkan 1280x720 showcase screenshots via Lavapipe
xvfb-run -a -s "-screen 0 1280x720x24" godot --audio-driver Dummy --rendering-driver vulkan res://tests/render_showcase.tscn
```

## Character & Standalone Weapon Pipeline (Kasumizawa Miyu)

- **Godot Runtime Assets:**
  - `assets/models/characters/miyu/miyu_tpose.glb` — Miyu converted to a true symmetrical horizontal **T-pose Rest Pose** at unit meter scale (`165` character bones, `13` clean character meshes, `28` facial blend shapes, `Halo` positioned upright above `Head`, and all gun/trash-can/thermos props removed).
  - `assets/models/weapons/miyu_rifle.glb` — Separately extracted RABBIT Squad sniper rifle (`1.026 m` length, `1,886` verts / `1,904` faces, `Weapon_Root` + `Wp_Band.01..09` sling armature, `2048x2048` `Weapon.png` texture).
- **Editable Blender 4.0 Source Files (`source_art/`, excluded from Godot scan via `.gdignore`):**
  - `source_art/characters/miyu/miyu_tpose.blend`
  - `source_art/weapons/miyu_rifle.blend`
- **Rebuild & Verify:**
  ```bash
  blender -b --python tools/process_miyu_character_and_gun.py
  godot --headless --import --quit
  godot --headless --script res://tests/verify_miyu_assets.gd
  xvfb-run -a -s "-screen 0 1280x720x24" godot --audio-driver Dummy --rendering-driver vulkan res://tests/render_miyu_showcase.tscn
  ```
