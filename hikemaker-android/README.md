# HikeMaker for Android (prototype)

Point the phone at the mountains and the app writes their names, heights and distances over the camera picture. It works in the Western and High Tatras, the Low Tatras, the Slovak Paradise, the Little Carpathians (from Devín to Nové Mesto nad Váhom) and up to 40 km around them, without the internet. The app does not even ask Android for the internet permission, so neither the picture nor the position can leave the phone.

It is a native app (Kotlin, CameraX) and not a part of the Godot game, but it uses the same heights and trails: Gradle takes them from `hikemaker-godot/assets/terrain` when it builds the app. Only the Little Carpathians, which the game does not have, are kept here in `land/`, with a height every 10 m.

## What it can do

- **Camera:** outlines of the ridges and the names of the summits, huts, passes, tarns and sights that no terrain hides. Tap a name for its details.
- **Zarovnať (align):** a phone compass is often wrong by several degrees. Drag the outline until it lies on the real mountains, pinch it to change its size. After that the gyroscope keeps it in place and the compass has almost no say.
- **Position:** height above sea level from the terrain data (more exact than that of GPS), the nearest marked trail and place.
- **Pozrieť sa z… (look from):** the drawn view from any summit, hut or tarn, turned by the phone or by a finger. This works also at home.
- **Info:** what the phone says about its compass and GPS, the corrections and the angle of the lens. Useful with reports about a wrong position of the names.

Not done yet: a map, the profile and recording of a hike, facts about the places, the 3D view from the game.

## Build

Needs JDK 17 and the Android SDK (platform 36, its path in `local.properties` or `ANDROID_HOME`).

```bash
cd hikemaker-android
./gradlew testReleaseUnitTest   # 24 tests; pictures of the screens are in app/build/pictures
./gradlew assembleRelease       # app/build/outputs/apk/release/app-release.apk, about 150 MB with all the maps
adb install -r app/build/outputs/apk/release/app-release.apk
```

The prototype is signed with the debug key of the computer that builds it. Android 10 or newer is needed.

## How it works

| File | Purpose |
| --- | --- |
| `Utm.kt` | GPS position to the grid of the maps (EPSG:3046) |
| `Land.kt` | Heights: 2.5 m or 5 m near the hiker, 10 m in the distance, 80 m and 160 m around the maps |
| `Panorama.kt` | What is seen from a point: 7200 directions up to 80 km far, with the curvature of the Earth |
| `Gaze.kt` | Direction of the phone from the gyroscope and the compass, and the angle of the lens |
| `SkyView.kt` | Draws the outlines, the names and the drawn land |
| `MainActivity.kt`, `Camera.kt`, `Senses.kt` | The screen, CameraX, sensors and position |
| `tools/build_land.py` | Makes `land/` from DMR 5.0, AWS Terrain Tiles and OpenStreetMap |
| `tools/dmr_zip.py` | Reads pieces of DMR 5.0 from the national ZIP of 183 GB without downloading it all |
| `tools/build_places.py` | Makes `assets/places.tsv` with about 8,900 names from OpenStreetMap and the maps of the game |

## Data

Heights: ÚGKK SR, DMR 5.0 (CC BY 4.0), and AWS Terrain Tiles. Names and trails: © OpenStreetMap contributors; `places.tsv` and `land/*/map.json` are databases derived from OpenStreetMap and stay under the [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). See [`ATTRIBUTION.md`](../hikemaker-godot/assets/terrain/ATTRIBUTION.md). The code is under the GPL 3.0 or later like the rest of the project.
