# AhoyPeaks for Android

*Walk it ahead in 3D, see what is ahead of you outside.*

Point the phone at the mountains and the app writes their names, heights and distances over the camera picture. A hiking map finds the way over marked trails, shows its profile and records the hike, and every route can be walked through in 3D as in a game. All this works in the Western and High Tatras, the Low Tatras, the Slovak Paradise, the Little Carpathians (from Devín to Nové Mesto nad Váhom) and up to 40 km around them, without a signal. The internet serves only for downloading the detailed map of a range and the weather from `ahoypeaks.org`; the files are the same for everybody and neither the picture nor the position leaves the phone. Hikes and settings are also left out of the cloud backup of Android.

It is a native app (Kotlin, CameraX) and not a part of the Godot game, but it uses the same heights and trails: Gradle takes them from `ahoypeaks-godot/assets/terrain` when it builds the app. Only the Little Carpathians, which the game does not have, are kept here in `land/`, with a height every 10 m.

The app is in English and in Slovak. It follows the language of the phone; since Android 13 its language can be chosen in the settings of the app.

## What it can do

The app opens in the map. Three tabs lead to the **map**, the **camera** and the recorded **hikes**; settings and help are behind the three dots. The first start asks only which mountains somebody goes to, the position and the camera are asked for when they are needed.

- **Detailed maps:** trails, places, stories, routes and the navigation are always in the app, with rough heights every 40 m. The exact shape of the land (15 to 44 MB for a range) is downloaded once: at the first start for the chosen mountains, later from the line under the map or in the menu. Without it everything works too, only the map from near, the 3D and the names in the camera are less exact. An interrupted download goes on where it ended, and over mobile data the app asks first.
- **Weather:** the forecast of MET Norway for four days on the summits and under them, with the wind and the temperature it feels like. The last one stays for the time without a signal.
- **Ideas for hikes:** at the lower edge of the map there are hikes to huts, tarns, castles and summits, with their real times: from where the phone is, or at home from the nearest trailheads of the chosen mountains. Some of them change every day. In winter they leave out trails that are closed, have chains or lead above 1,500 m.
- **Search:** summits, huts, waters and places with a story, each with its height and distance, because there are four Kriváň.
- **Place:** a tap on a name, in the map or in the camera, opens the same card: height, distance, trail, story and two things to do, *Route here* and *View from there*. A finger held on the map chooses any point.
- **Route:** the quickest way over marked trails, also with stops: hours as on the yellow signs, kilometres, climb, profile, itinerary with the colours of the marks. It begins where the phone is, or at the nearest trailhead when the phone is far away; the lines *From* and *To* change it. It warns about chains, rungs and ladders and walks the gorges of the Slovak Paradise only in the allowed direction.
- **Set off:** one button begins the navigation and the recording together, one ends both and saves the hike. A voice and trembling tell every turn with the colour of the marks, that the person has left the route or walks it the other way, and the goals, also with the screen off. The notification shows the next turn on the locked screen, the map turns by the direction of walking and a dashed line leads back to the route. The voice is the one of the phone and only such that works without the internet; without it the phone only trembles. It is possible to set off without a route too, and to choose one on the way.
- **Bike:** the switch at the top of the map (*On foot*, *Bike* and in the winter *Skiing*) turns it into a map of 457 cycle routes with their numbers and colours. A tap on a route shows what it is called and where it leads; one button rides the whole of it, in either direction. A ride to any place prefers marked routes and quiet roads, and a trekking bike also good surfaces; a mountain bike takes what comes. The route says how much of it is asphalt, firm or rough, warns about main roads and about the end of the way where a bike may go, and its itinerary has the numbers from the boards. The voice speaks sooner than on foot and only where somebody could take another way. In national parks and reserves the network has only public roads, marked cycle routes and the forest roads that the parks themselves have opened to bikes; in forests it has only roads, as two Slovak laws say (see `tools/build_bike.py`).
- **Routes from files:** a GPX file from another app or from a friend opens in AhoyPeaks (*Open with*, *Share*, or the button under *Hikes*) and leads like any other route, on foot or on the bike. The app cleans the line from the errors of the satellites and compares it with its map: where it goes along a marked trail or a cycle route, the itinerary and the voice name its colour, elsewhere the kind of the way. A file knows no junctions, so the app finds them itself from all the ways of the map. It says how much of the route is off marked trails, goes against a one-way trail or lies outside the maps, and takes the heights from the map. Files stay in the phone; who stands in the middle of a route goes on from there.
- **Skiing:** between 15 November and 30 April the switch has *Skiing* too, which opens **Jasná** from anywhere. The winter map shows pistes in their colours with their numbers, lifts and stations. The route goes up by lifts and down by pistes that are not harder than the skier wants, with the time of every part. The voice tells where to get on, where to get off and every change of the piste, earlier than on foot; who misses a turn gets another way at once, also with the screen off. No public source says what is open, so the skier marks a closed lift or piste by a tap and the route avoids it until midnight. A day on the skis is saved with the descent only.
- **Walk in 3D:** the land of the maps in 3D with forests, rocks, tarns, huts and the names of places. The person walks along the route, a recorded hike or freely by the stick from any place, 1 to 80 times faster than a hiker, seen by their own eyes, from behind or from a drone. The text says the turns as the navigation does, a finger on the profile jumps to another part. On a hike the person stands where the phone is.
- **Camera:** outlines of the ridges and the names of the summits, huts, passes, tarns and sights that no terrain hides. A phone compass is often wrong by several degrees: after *Names do not fit?* the outline is dragged onto the real mountains, and the gyroscope keeps it in place. On a hike the camera shows the next turn.
- **View from there:** the drawn view from any summit, hut or tarn, turned by the phone or by a finger. This works also at home.
- **Hikes:** every hike with its profile and the time in motion. Every point is written at once, so that nothing is lost when the phone goes off. Hikes stay in the phone, each can be walked again in 3D or saved as GPX.
- **Stories:** the name, history, legends, first climbs and views of more than 2,000 summits, huts, tarns, castles, caves and villages, shortened from the Wikipedia and kept in the app. In English about 200 come from the English Wikipedia and the others are translated from the Slovak one. The phone can read them aloud.
- **Accuracy and sources** in the menu: what the phone says about its compass and GPS, the corrections and the angle of the lens. Useful with reports about a wrong position of the names.

Not done yet: the release in Google Play. What is ready for it and what is left is in [`PLAY.md`](PLAY.md), the privacy policy in [`PRIVACY.md`](PRIVACY.md).

The routes follow data from OpenStreetMap. The app knows the trails that are closed in winter with their dates, goes around them when it can and warns when it cannot. It knows nothing about snow and closures of the last days. Lifts and pistes come from OpenStreetMap too, the times on them are estimates with a few minutes of waiting, and their usual hours may be old. Nine of ten forest tracks say nothing about bikes in OpenStreetMap and many have no surface there, so the app cannot know a ban on a sign or how bad a track is today. The turns of planned hikes are those of marked trails; paths without marks that branch off are on the map, but the voice does not mention them. In a route from a file it does, but where the file is not exact or the map does not know a way, a turn may be missing. On the Polish side there are no trails on the map.

## Build

Needs JDK 17 and the Android SDK (platform 36, its path in `local.properties` or `ANDROID_HOME`).

```bash
cd ahoypeaks-android
./gradlew testReleaseUnitTest   # 148 tests; pictures of the screens and of the 3D walk are in app/build/pictures
./gradlew assembleRelease       # app/build/outputs/apk/release/app-release.apk, about 21 MB
adb install -r app/build/outputs/apk/release/app-release.apk
```

The detailed maps are not in the APK. `./gradlew :app:packLand` makes them in `app/build/packs`; the app knows them by their checksums in `assets/packs.json`. After a change of the heights run it with `-Ppin`, which writes that list anew, and publish the files before the app. The website with the maps and the weather is in [`site/`](../site/README.md). To try another server: `./gradlew assembleRelease -Pserver=http://10.0.2.2:8000`.

The APK is signed with the debug key of the computer that builds it, the bundle for Google Play with a key of its own (see `PLAY.md`). Android 10 or newer is needed. The tests draw the 3D walk really, with the OpenGL ES of this computer (Mesa on Linux, also without a graphics card).

## How it works

| File | Purpose |
| --- | --- |
| `Utm.kt` | GPS position to the grid of the maps (EPSG:3046) |
| `Land.kt` | Heights: 2.5 m or 5 m near the hiker, 10 m in the distance, 80 m and 160 m around the maps |
| `Packs.kt`, `buildSrc/PackLand.java` | The files with detailed heights: how they are made, downloaded, checked and kept |
| `Weather.kt`, `Papers.kt` | The forecast; the pages with the maps of the mountains and with the weather |
| `Panorama.kt` | What is seen from a point: 7200 directions up to 80 km far, with the curvature of the Earth |
| `Gaze.kt` | Direction of the phone from the gyroscope and the compass, and the angle of the lens |
| `SkyView.kt` | Draws the outlines, the names and the drawn land |
| `Network.kt`, `Line.kt` | Marked trails, the search for a route, its time, climb and itinerary |
| `Plan.kt` | The route with its goals, stops and turns at the junctions of trails |
| `Track.kt` | Routes from GPX files: reading, cleaning, comparing with the map, looking for junctions; where they are kept |
| `Guide.kt`, `Voice.kt` | The navigation: finds the place on the route (also in serpentines, with a hidden Markov model), decides what to say and says it |
| `Ski.kt` | Lifts, pistes and stations of ski resorts, what is closed today and the hardest piste somebody wants |
| `Bike.kt` | Cycle routes, roads and tracks for the bike, the time on them and what a cyclist prefers |
| `Facts.kt` | Stories of places |
| `Words.kt`, `Tongue.kt` | Numbers, directions and sentences in English and in Slovak, besides `values/strings.xml` and `values-sk/strings.xml` |
| `Maps.kt`, `MapPainter.kt` | Heights, cover and lines for the map, squares of the map drawn in the phone |
| `MapView.kt`, `ProfileView.kt`, `MapPage.kt` | The map under the fingers, the profile and the page around them: tips, a place, the route, the hike on the way, a recorded hike |
| `Tips.kt` | Ideas for hikes and rides and the nearest places where they begin |
| `Pages.kt`, `Sheet.kt` | Search, recorded hikes with routes from files, and the menu; the panel at the lower edge and the card of a place |
| `Hikes.kt`, `RecordService.kt` | Recording and navigation in the background, smoothing of the position, saved hikes, GPX |
| `Walker.kt` | The person in the 3D walk and the camera behind them, without drawing |
| `Scene.kt`, `Gl.kt` | Draws the 3D land, the person and the sky with OpenGL ES 3 |
| `Ground.kt`, `Carpet.kt`, `Plants.kt`, `Things.kt` | The land in squares of several sizes, trails and waters painted on it, trees and grass, huts and the flag of the goal |
| `WalkView.kt`, `WalkPage.kt`, `Signs.kt` | The moving picture with its own thread, the page around it, names and fingers |
| `MainActivity.kt`, `Camera.kt`, `Senses.kt` | The tabs, the camera and the view from a place, CameraX, sensors and position, permissions, sources and licences |
| `StoreTest.kt`, `store/` | Not a test: pictures for Google Play from the real screens; texts of its page |
| `tools/build_land.py` | Makes `land/` from DMR 5.0, AWS Terrain Tiles and OpenStreetMap |
| `tools/dmr_zip.py` | Reads pieces of DMR 5.0 from the national ZIP of 183 GB without downloading it all |
| `tools/build_map.py` | Makes `assets/map/`: the network of trails, roads and waters from OpenStreetMap, rough heights and the cover of the land |
| `tools/build_ski.py` | Makes `assets/map/ski.dat`: lifts and pistes of the resorts in its list as a network, and says what in it nobody can get to |
| `tools/build_bike.py` | Makes `assets/map/bike.dat`: roads, tracks and cycle routes as a network with surfaces and traffic, and for every route the way from one end to the other |
| `tools/build_places.py` | Makes `assets/places.tsv` with about 8,900 names from OpenStreetMap and the maps of the game |
| `tools/build_facts.py` | Makes `assets/facts.tsv` with the stories, `assets/facts_en.tsv` with those that the English Wikipedia has too (the others are translated in `assets/facts_translated.tsv`, the script says what is missing there), and `assets/sights.tsv` with 136 caves, castles, tarns… from Wikidata and the dump of the Slovak Wikipedia |
| `tools/build_walk.py` | Makes `assets/walk/`: pictures of trees, textures of the ground and the walking person from the game |

## Data

Weather: MET Norway (CC BY 4.0). Heights: ÚGKK SR, DMR 5.0 (CC BY 4.0), and AWS Terrain Tiles. Names and trails: © OpenStreetMap contributors; `places.tsv`, `assets/map/` and `land/*/map.json` are databases derived from OpenStreetMap and stay under the [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). See [`ATTRIBUTION.md`](../ahoypeaks-godot/assets/terrain/ATTRIBUTION.md). The stories in `facts.tsv` are shortened articles of the [Slovak Wikipedia](https://sk.wikipedia.org) (dump of 1 January 2027), those in `facts_en.tsv` of the [English Wikipedia](https://en.wikipedia.org) (2 January 2027); `facts_translated.tsv` is the English translation of the rest of `facts.tsv`, made by Claude and not checked by a person. All are under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); the app names the article under every story and leads to it, its authors are in the history of the article. `sights.tsv` comes from Wikidata (CC0). `assets/walk/` is made from the textures of the game (Poly Haven, CC0, and those made by `tools/generate_pbr_assets.gd`) and from its visitor (Quaternius, CC0). The code is under the GPL 3.0 or later like the rest of the project.
