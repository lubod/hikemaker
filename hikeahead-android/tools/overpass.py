"""Downloads from OpenStreetMap by the Overpass API, kept in ~/.cache/hikeahead."""

from __future__ import annotations

import json
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CACHE = Path.home() / ".cache" / "hikeahead"
sys.path.insert(0, str(ROOT / "hikeahead-godot" / "tools"))

import build_tatry_route as btr  # noqa: E402


def fetch(name: str, query: str, bbox: tuple[float, float, float, float]) -> list[dict]:
    """Elements the query finds; {b} in it stands for the bounding box (south, west, north, east)."""
    path = CACHE / f"overpass_{name}.json"
    if not path.exists():
        body = urllib.parse.urlencode({"data": "[out:json][timeout:170];" + query.replace("{b}", ",".join(f"{v:.5f}" for v in bbox))}).encode()
        for attempt in range(6):
            url = btr.OVERPASS_URLS[attempt % len(btr.OVERPASS_URLS)]
            try:
                raw = urllib.request.urlopen(urllib.request.Request(url, data=body, headers={"User-Agent": "trail-map-builder/1.0"}), timeout=190).read()
                answer = json.loads(raw)
                if answer.get("remark") or not answer["elements"]:
                    raise ValueError("incomplete answer")
                CACHE.mkdir(parents=True, exist_ok=True)
                path.write_bytes(raw)
                break
            except Exception as exc:
                print(f"[OSM] {name}, {url}: {exc}", flush=True)
                time.sleep(5 * (attempt + 1))
        else:
            raise RuntimeError("Overpass failed")
    return json.loads(path.read_text(encoding="utf-8"))["elements"]
