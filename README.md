# HikeMaker 3D

Realistic alpine hiking simulator set in the **Vysoké Tatry** (High Tatras), built with **Godot 4.8 (Forward+)** and **Terrain3D v1.1.0**.

## Features

- **Real High Tatras Terrain (DEM + Terrain3D):** 2048×2048 terrain clipmap fused with AWS Terrarium EU-DEM elevation data around Gerlachovský štít & Velická dolina, PBR triplanar shading, snow/wetness transitions, and 53 carved cave portal holes.
- **KST Hiking Trail Network:** ~1,981 m of pre-built Red, Blue, Green, and Yellow marked trails (`Červená magistrála`, `Modrá vodopádová`, `Zelený jaskynný okruh`, `Žltá dolinová trasa`, plus high-mountain ridge connectors), 11 directional wooden signposts (*rázcestníky*), alpine cairns, and 2 timber bridges.
- **7 Wooden Mountain Boardwalks (*drevené lávky*):** Elevated walkways across waterfalls, gorges, cliffs, and tarns.
- **4 Interactive Via Ferratas:** Iron ladders, steel U-rungs, safety cables, Y-lanyard, and 4-point climbing IK (`Ferrata Vodopádová` B/C, `Ferrata Železná stena` C/D, `Ferrata Slnečný hrebeň` B/C, `Ferrata Orlí štít` D).
- **3 Explorable Caves:** `Crystal Grotto Cave`, `Silverveil Echo Cavern` (through-tunnel), and `Frostfang Ice Cavern` with VoxelGI, volumetric shafts, subterranean water pool, and cave-specific landmark discovery.
- **15 Landmarks & Interactive Topographic Map:** Live corner minimap (`N`) and full interactive topographic tourist map (`M`) with zoom, pan, category filters, click-to-navigate waypoints, and international cardinal bearings (`N/NE/E/SE/S/SW/W/NW`).
- **Locomotion & Physics:** First-person and 3rd-person follow-drone camera, walking, running, jumping, automatic rock/cliff/ferrata climbing with 4-point IK, wall-jumping, and automatic swimming & diving with surface ripples and underwater tint.
- **Living World & Dynamic Atmosphere:** Photogrammetric CC0 Poly Haven flora, aquatic plants, 268 submerged fish, rigged wildlife (`stag`, `deer`, `wolf`, `fox`, `eagle`, `goat`), micro-fauna (butterflies, dragonflies, lizards, squirrels, rabbits, fireflies), NPC hikers, volumetric clouds, dynamic day/night cycle, weather modes (`Clear`, `Mist`, `Rain`, `Storm`, `Snow`, `Auto`), and procedural alpine audio.

## Requirements

- **Godot 4.8-stable** (standard GDScript build, not .NET) — https://godotengine.org/download
- **Terrain3D v1.1.0-stable** is already bundled under `hikemaker-godot/addons/terrain_3d/` with native binaries for **Linux**, **macOS**, and **Windows**.

## Quick Start

### Run directly from CLI

```bash
# Recommended for laptops / integrated GPUs (FSR2 + lighter shadows)
godot --path hikemaker-godot -- --quality laptop

# Full quality (SDFGI + SSR + TAA)
godot --path hikemaker-godot -- --quality high

# Maximum FPS
godot --path hikemaker-godot -- --quality low
```

### Open in Godot Editor

```bash
godot -e --path hikemaker-godot
```

Or open the Godot Project Manager → **Import** → select `hikemaker-godot/project.godot` → press **F5**.

## Controls

| Key / Input | Action |
| --- | --- |
| `W A S D` / `↑ ↓` | Move forward/back/strafe / Swim / Climb |
| `← →` / `Q E` | Turn camera left/right (while climbing: `← →` traverse sideways) |
| `PgUp` / `PgDn` | Tilt camera pitch up/down |
| Mouse click / Right-drag | Toggle mouse-look (`Esc` releases cursor) or hold right button to look |
| `Shift` / `R` | Sprint / Toggle run |
| `Space` | Jump / Wall-jump / Swim up |
| `C` | Dive underwater / Drop from climb |
| `F` | Toggle 1st-person / 3rd-person follow camera (Scroll zooms) |
| `M` | Open / close full interactive topographic tourist map |
| `N` | Toggle corner minimap |
| `V` | Cycle weather (`Clear`, `Mist`, `Rain`, `Storm`, `Snow`, `Auto`) |
| `G` | Cycle graphics preset (`High` → `Laptop` → `Low` → `Ultra`) |

### Remote Browser Play (Linux GPU Server)

On a headless Linux server with a GPU and [Selkies](https://github.com/selkies-project/selkies), you can stream the game at 60 FPS with VA-API H.264, Opus audio, Pointer Lock, and `--keyboard-keys-only=true|locked` (fixes macOS Press-and-Hold intercepting `WASD`):

```bash
# Tailscale HTTPS mode (for direct browser access / Prod Sites Hub on port 8088)
./hikemaker-godot/tools/play_remote.sh --hub --daemon
./hikemaker-godot/tools/play_remote.sh --hub status
./hikemaker-godot/tools/play_remote.sh --hub stop

# Localhost-only SSH tunnel mode (port 8080)
./hikemaker-godot/tools/play_remote.sh --daemon
ssh -L 8080:127.0.0.1:8080 <user>@<server>
# Then open http://localhost:8080/
```

Useful options: `--quality laptop|low|high|ultra`, `--res WxH`, `--hidpi`, `--fps N`, `--bitrate KBPS`, `--editor`, `--perf-log`.

A web control panel (`web-control/`, served on Prod Sites Hub at `http://100.64.0.7:8080/hikemaker/`) talks to the lightweight host API (`hikemaker-godot/tools/control_server.py` on `100.64.0.7:8087`, managed by `hikemaker-ctl.service`) to start, stop, restart, configure quality/FPS/bitrate/scaling, and inspect recent logs directly from the browser.

CLI flags supported directly by Godot after `--`: `--quality <preset>`, `--fps-cap <N>`, `--perf-log`, `--perf-exit <N>`.

## Automated Verification

### Headless route walk-through (all 14 KST trails, 2 bridges, 7 boardwalks, 4 ferratas, 3 caves, 11 signposts & map)

```bash
godot --headless --path hikemaker-godot --audio-driver Dummy -- --verify-routes /tmp/hikemaker_routes.json
```

### Built-in 24-test suite & screenshot capture

```bash
godot --path hikemaker-godot -- --verify-shots /tmp/hikemaker_verify --quality high
```

Exits with `0` only when all 24 tests pass, otherwise `1` (see the `VERIFY_SUMMARY` line).

On headless Linux systems with a GPU (`/dev/dri/renderD128`), run via `weston` to use hardware Vulkan (RADV) instead of `llvmpipe`:

```bash
mkdir -p /tmp/xdg_runtime && chmod 700 /tmp/xdg_runtime
XDG_RUNTIME_DIR=/tmp/xdg_runtime weston --backend=headless --renderer=gl --width=1440 --height=900 --socket=wayland-gpu --no-config --idle-time=0 &
WESTON_PID=$!
WAYLAND_DISPLAY=wayland-gpu XDG_RUNTIME_DIR=/tmp/xdg_runtime \
  godot --display-driver wayland --rendering-driver vulkan --gpu-index 0 \
  --path hikemaker-godot --audio-driver Dummy -- --verify-shots /tmp/hikemaker_verify --quality high
kill $WESTON_PID
```

## Repository Structure

```text
hikemaker-godot/
├── project.godot          # Godot 4.8 project configuration (Forward+)
├── scenes/main.tscn       # Entry scene
├── scripts/               # Core gameplay, terrain, nature, caves, ferratas, UI, audio
├── shaders/               # 16 custom GDShaders (terrain, water, sky, foliage, caves, NPCs)
├── assets/
│   ├── models/            # Nature, wildlife, hiker & visitor 3D models + ATTRIBUTION.md
│   ├── terrain/           # Vysoké Tatry DEM, Terrain3D cache & ATTRIBUTION.md
│   └── textures/          # Calibrated PBR textures, filmic LUT & ATTRIBUTION.md
├── addons/terrain_3d/     # Bundled Terrain3D v1.1.0-stable GDExtension (MIT)
└── tools/                 # Asset fetching/optimization scripts & route_verifier.gd
```

## Licenses & Attribution

Third-party assets are documented in:
- `hikemaker-godot/assets/textures/ATTRIBUTION.md` — Poly Haven PBR textures (**CC0 1.0**)
- `hikemaker-godot/assets/models/nature/ATTRIBUTION.md` — Poly Haven 3D nature scans (**CC0 1.0**)
- `hikemaker-godot/assets/terrain/ATTRIBUTION.md` — Terrain3D (**MIT**) & AWS Terrarium DEM (EU-DEM / Copernicus)
- `hikemaker-godot/assets/models/wildlife/ATTRIBUTION.md` — wildlife & avatar models:
  - `stag.glb`, `deer.glb`, `wolf.glb`, `fish_pbr.glb`: **CC0**
  - `fox.glb`: **CC-BY 4.0** (attribution required)
  - `hiker_realistic.glb`: Ready Player Me avatar (**CC BY-NC-SA 4.0**, non-commercial — replace before commercial distribution)
  - `eagle.glb`, `hiker_character.glb`, `visitor_human.glb`: see `ATTRIBUTION.md` for provenance notes
