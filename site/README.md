# ahoypeaks.org

The public website of AhoyPeaks: a short page in English and Slovak, the detailed maps for the Android app and the weather. It has no scripts, no cookies and no program of its own, everything is done by nginx.

| Address | What it is |
| --- | --- |
| `/`, `/sk/` | The page of the app |
| `/maps/1/RANGE-CHECKSUM.zip` | Detailed heights of a mountain range. The app knows the names and the checksums from `assets/packs.json`. |
| `/weather/PLACE.json` | The forecast of [MET Norway](https://api.met.no/) for one of the places in `assets/weather.tsv`. nginx asks for it at most once until it expires and gives the same answer to all phones; nothing about a phone goes further. |

`build.py` puts the files together into the folder `OUT` and checks the maps and the places. Every map that was ever published stays in `site/maps/` (not in Git), because older apps still ask for it.

After a change of the heights: `./gradlew :app:packLand -Ppin` in `ahoypeaks-android`, publish the website, and only then the app. A new place with a forecast belongs into `weather.tsv` and `nginx.conf`.

`nginx.conf` is for the official image `nginx:alpine`, as `/etc/nginx/conf.d/default.conf`; the container has to be in a network made by Docker (not the default one), which gives it a resolver at 127.0.0.11. MET Norway wants a contact in the `User-Agent`, it is the page with the questions of this project.
