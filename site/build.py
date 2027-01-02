#!/usr/bin/env python3
"""Puts the public website together: the page, the detailed maps and the check of the places with a forecast.

  OUT=folder site/build.py      used by the release command, the result goes into that folder

The maps are made by `./gradlew :app:packLand` in ahoypeaks-android. Every file that was ever published stays in site/maps,
because an older app in somebody's phone still asks for the file it knows. The folder is not in Git.
"""
import hashlib, json, os, pathlib, re, shutil, sys

SITE = pathlib.Path(__file__).resolve().parent
APP = SITE.parent / "ahoypeaks-android/app"
FORMAT = re.search(r"const val FORMAT = (\d+)", (APP / "src/main/java/io/github/lubod/ahoypeaks/Packs.kt").read_text())[1]
PAGES = ["index.html", "sk", "pictures", "style.css", "icon.png"]


def digest(file): return hashlib.sha256(file.read_bytes()).hexdigest()


def main():
    out = pathlib.Path(os.environ.get("OUT") or sys.exit(__doc__))
    kept = SITE / "maps" / FORMAT
    kept.mkdir(parents=True, exist_ok=True)
    for pack in json.loads((APP / "src/main/assets/packs.json").read_text()):
        name = f"{pack['range']}-{pack['sha256'][:12]}.zip"
        if not (kept / name).exists():
            made = APP / "build/packs" / name
            if not made.exists(): sys.exit(f"{name} is missing, run ./gradlew :app:packLand in ahoypeaks-android")
            shutil.copyfile(made, kept / name)
        if digest(kept / name) != pack["sha256"]: sys.exit(f"{kept / name} is damaged")
    for file in kept.glob("*.zip"):
        if not digest(file).startswith(file.stem.split("-")[1]): sys.exit(f"{file} is damaged")

    # The server asks MET Norway for the same places as the app knows
    places = [l.split("\t") for l in (APP / "src/main/assets/weather.tsv").read_text().splitlines() if l and l[0] != "#"]
    wanted = "\n".join(f'    /weather/{p[0]}.json "lat={p[4]}&lon={p[5]}&altitude={p[3]}";' for p in places)
    if wanted not in (SITE / "nginx.conf").read_text(): sys.exit(f"nginx.conf has to have these places:\n{wanted}")

    for name in PAGES:
        source = SITE / name
        if source.is_dir(): shutil.copytree(source, out / name, dirs_exist_ok=True)
        else: shutil.copyfile(source, out / name)
    shutil.copytree(kept, out / "maps" / FORMAT, dirs_exist_ok=True)
    print(f"{len(list(kept.glob('*.zip')))} maps, {len(places)} places with a forecast")


if __name__ == "__main__":
    main()
