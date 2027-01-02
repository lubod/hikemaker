# HikeAhead, an Android app of the HikeMaker project

*Walk it ahead in 3D, see what is ahead of you outside.*

Point the phone at the mountains and the app writes their names, heights and distances over the camera picture. A hiking map finds the way over marked trails, shows its profile and records the hike, and every route can be walked through in 3D as in a game. All this works in the Western and High Tatras, the Low Tatras, the Slovak Paradise, the Little Carpathians (from Devín to Nové Mesto nad Váhom) and up to 40 km around them, without the internet. The app does not even ask Android for the internet permission, so neither the picture nor the position can leave the phone. Hikes and settings are also left out of the cloud backup of Android.

It is a native app (Kotlin, CameraX) and not a part of the Godot game, but it uses the same heights and trails: Gradle takes them from `hikemaker-godot/assets/terrain` when it builds the app. Only the Little Carpathians, which the game does not have, are kept here in `land/`, with a height every 10 m.

The app is in English and in Slovak. It follows the language of the phone; since Android 13 its language can be chosen in the settings of the app.

## What it can do

- **Camera:** outlines of the ridges and the names of the summits, huts, passes, tarns and sights that no terrain hides. Tap a name for its details.
- **Align:** a phone compass is often wrong by several degrees. Drag the outline until it lies on the real mountains, pinch it to change its size. After that the gyroscope keeps it in place and the compass has almost no say.
- **Position:** height above sea level from the terrain data (more exact than that of GPS), the nearest marked trail and place.
- **Look from…:** the drawn view from any summit, hut or tarn, turned by the phone or by a finger. This works also at home.
- **Map:** a hiking map with contours, forests, rocks, roads, streams, marked trails and guideposts, the position and the direction of the phone. Tap a name or press long on any point.
- **Route:** the quickest way over marked trails, also through several places: kilometres, hours as on the yellow signs, climb, profile, itinerary with the colours of the marks. It warns about chains, rungs and ladders and walks the gorges of the Slovak Paradise only in the allowed direction. On the way it says how much is left, what comes next and when you have left the route.
- **Navigate:** leads along the chosen route also with the screen off: a voice and trembling tell every turn with the colour of the marks, that the person has left the route or walks it the other way, and the goals. The notification shows the next turn on the locked screen, the map turns by the direction of walking and a dashed line leads back to the route. The hike is recorded on the way. The voice is the one of the phone and only such that works without the internet; without it the phone only trembles.
- **3D:** the land of the maps in 3D with forests, rocks, tarns, huts and the names of places. The person walks along the chosen route, a recorded hike or freely by the stick from any place, 1 to 80 times faster than a hiker, seen from behind, by their own eyes or from a drone. The text says the turns as the navigation does, a finger on the profile jumps to another part. While navigating the person stands where the phone is, and one button changes the 3D land for the camera.
- **Record:** records the hike also with the screen off, with its profile and the time in motion. Every point is written at once, so that nothing is lost when the phone goes off. Hikes stay in the phone, each can be saved as GPX.
- **Stories:** the name, history, legends, first climbs and views of more than 2,000 summits, huts, tarns, castles, caves and villages, shortened from the Wikipedia and kept in the app. In English about 200 come from the English Wikipedia and the others are translated from the Slovak one. They open from the map, from the camera picture and from the list of places nearby, and the phone can read them aloud.
- **Info:** what the phone says about its compass and GPS, the corrections and the angle of the lens. Useful with reports about a wrong position of the names.

Not done yet: the release in Google Play. What is ready for it and what is left is in [`PLAY.md`](PLAY.md), the privacy policy in [`PRIVACY.md`](PRIVACY.md).

The routes follow data from OpenStreetMap. The app knows the trails that are closed in winter with their dates, goes around them when it can and warns when it cannot. It knows nothing about snow, the weather and closures of the last days. The turns are those of marked trails; paths without marks that branch off are on the map, but the voice does not mention them. On the Polish side there are no trails on the map.

## Build

Needs JDK 17 and the Android SDK (platform 36, its path in `local.properties` or `ANDROID_HOME`).

```bash
cd hikemaker-android
./gradlew testReleaseUnitTest   # 68 tests; pictures of the screens and of the 3D walk are in app/build/pictures
./gradlew assembleRelease       # app/build/outputs/apk/release/app-release.apk, about 190 MB with all the maps
adb install -r app/build/outputs/apk/release/app-release.apk
```

The APK is signed with the debug key of the computer that builds it, the bundle for Google Play with a key of its own (see `PLAY.md`). Android 10 or newer is needed. The tests draw the 3D walk really, with the OpenGL ES of this computer (Mesa on Linux, also without a graphics card).

## How it works

| File | Purpose |
| --- | --- |
| `Utm.kt` | GPS position to the grid of the maps (EPSG:3046) |
| `Land.kt` | Heights: 2.5 m or 5 m near the hiker, 10 m in the distance, 80 m and 160 m around the maps |
| `Panorama.kt` | What is seen from a point: 7200 directions up to 80 km far, with the curvature of the Earth |
| `Gaze.kt` | Direction of the phone from the gyroscope and the compass, and the angle of the lens |
| `SkyView.kt` | Draws the outlines, the names and the drawn land |
| `Network.kt`, `Line.kt` | Marked trails, the search for a route, its time, climb and itinerary |
| `Plan.kt` | The route with its goals, stops and turns at the junctions of trails |
| `Guide.kt`, `Voice.kt` | The navigation: finds the place on the route (also in serpentines, with a hidden Markov model), decides what to say and says it |
| `Facts.kt` | Stories of places |
| `Words.kt`, `Tongue.kt` | Numbers, directions and sentences in English and in Slovak, besides `values/strings.xml` and `values-sk/strings.xml` |
| `Maps.kt`, `MapPainter.kt` | Heights, cover and lines for the map, squares of the map drawn in the phone |
| `MapView.kt`, `ProfileView.kt`, `MapPage.kt` | The map under the fingers, the profile and the page around them |
| `Hikes.kt`, `RecordService.kt` | Recording and navigation in the background, smoothing of the position, saved hikes, GPX |
| `Walker.kt` | The person in the 3D walk and the camera behind them, without drawing |
| `Scene.kt`, `Gl.kt` | Draws the 3D land, the person and the sky with OpenGL ES 3 |
| `Ground.kt`, `Carpet.kt`, `Plants.kt`, `Things.kt` | The land in squares of several sizes, trails and waters painted on it, trees and grass, huts and the flag of the goal |
| `WalkView.kt`, `WalkPage.kt`, `Signs.kt` | The moving picture with its own thread, the page around it, names and fingers |
| `MainActivity.kt`, `Camera.kt`, `Senses.kt` | The screen, CameraX, sensors and position, the agreement with the position in the background, sources and licences |
| `StoreTest.kt`, `store/` | Not a test: pictures for Google Play from the real screens; texts of its page |
| `tools/build_land.py` | Makes `land/` from DMR 5.0, AWS Terrain Tiles and OpenStreetMap |
| `tools/dmr_zip.py` | Reads pieces of DMR 5.0 from the national ZIP of 183 GB without downloading it all |
| `tools/build_map.py` | Makes `assets/map/`: the network of trails, roads and waters from OpenStreetMap, rough heights and the cover of the land |
| `tools/build_places.py` | Makes `assets/places.tsv` with about 8,900 names from OpenStreetMap and the maps of the game |
| `tools/build_facts.py` | Makes `assets/facts.tsv` with the stories, `assets/facts_en.tsv` with those that the English Wikipedia has too (the others are translated in `assets/facts_translated.tsv`, the script says what is missing there), and `assets/sights.tsv` with 136 caves, castles, tarns… from Wikidata and the dump of the Slovak Wikipedia |
| `tools/build_walk.py` | Makes `assets/walk/`: pictures of trees, textures of the ground and the walking person from the game |

## Data

Heights: ÚGKK SR, DMR 5.0 (CC BY 4.0), and AWS Terrain Tiles. Names and trails: © OpenStreetMap contributors; `places.tsv`, `assets/map/` and `land/*/map.json` are databases derived from OpenStreetMap and stay under the [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). See [`ATTRIBUTION.md`](../hikemaker-godot/assets/terrain/ATTRIBUTION.md). The stories in `facts.tsv` are shortened articles of the [Slovak Wikipedia](https://sk.wikipedia.org) (dump of 1 January 2027), those in `facts_en.tsv` of the [English Wikipedia](https://en.wikipedia.org) (2 January 2027); `facts_translated.tsv` is the English translation of the rest of `facts.tsv`, made by Claude and not checked by a person. All are under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); the app names the article under every story and leads to it, its authors are in the history of the article. `sights.tsv` comes from Wikidata (CC0). `assets/walk/` is made from the textures of the game (Poly Haven, CC0, and those made by `tools/generate_pbr_assets.gd`) and from its visitor (Quaternius, CC0). The code is under the GPL 3.0 or later like the rest of the project.
