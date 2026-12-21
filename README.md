# Handpainted Open World

Godot 4.8 project starter for a hand-painted open-world game.

## Environment Setup

The repo includes `.agents/environment.json` and `.agents/install.sh` so remote development environments install the toolchain automatically:

- **Godot 4.8-stable** (`godot`, `godot4` in `~/.local/bin`)
- **Software Vulkan**: `mesa-vulkan-drivers` (Lavapipe) for headless Forward+ checks
- **Asset pipeline**: Blender 4.0.2 (headless CLI + system `python3-numpy`/`python3-pil` for glTF export), ImageMagick, FFmpeg
- **GDScript & Python tooling**: `gdtoolkit==4.8.0` (`gdformat`, `gdlint`), Pillow, NumPy

Run manually if needed:

```bash
bash .agents/install.sh
```

> **Note:** Godot export templates (~1.35 GB) are intentionally omitted from the automatic setup script to keep startup fast. Install them manually when setting up release exports.

## Project Layout

```text
.agents/       Environment bootstrap config and script
assets/
  audio/       Music, ambience, and SFX (.ogg, .wav)
  models/      glTF / .glb meshes exported from Blender
  textures/    Hand-painted albedo, roughness, normal, and mask textures
scenes/world/  World and level scenes
scripts/world/ GDScript gameplay and world logic
shaders/       Custom painterly, terrain, and stylized shaders
tests/         Headless verification scripts
```

## Common Commands

```bash
# Import assets and warm project cache
godot --headless --import --quit

# Run the headless smoke test
godot --headless --script res://tests/smoke_test.gd

# Check GDScript formatting and linting
gdformat --check scripts tests
gdlint scripts tests

# Render a few Forward+ frames headlessly via Lavapipe (software Vulkan)
xvfb-run -a godot --audio-driver Dummy --rendering-driver vulkan --quit-after 3
```

> Ubuntu's Blender 4.0.2 package does not bundle Draco compression (`libextern_draco.so`); standard uncompressed glTF/GLB export works directly with Godot.
