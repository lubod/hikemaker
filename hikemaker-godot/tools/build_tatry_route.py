#!/usr/bin/env python3
"""Build real 1:1 High Tatras terrain & OSM trail datasets (multi-route).

Pure Python 3 stdlib (no PIL/numpy required).
Sources:
  - Elevation: ÚGKK SR DMR 5.0 (1 m LiDAR, CC BY 4.0) via INSPIRE WCS 2.0.1
  - Trails, water bodies, landmarks: OpenStreetMap contributors (ODbL) via Overpass API

Supported routes:
  - velicka : Tatranská Polianka -> Sliezsky dom -> Velické pleso -> Poľský hrebeň -> Východná Vysoká
  - teryho  : Starý Smokovec -> Hrebienok -> Zamkovského chata -> Téryho chata -> Priečne sedlo -> Zbojnícka chata
  - krivan  : Tri studničky -> Jamské pleso -> Kriváň (preset ready)

Outputs:
  - hikemaker-godot/assets/terrain/<route>_dem_2048.r32  (2048x2048 LE float32, world_y = H_ortho - 920)
  - hikemaker-godot/assets/terrain/<route>_real.json
"""

from __future__ import annotations

import argparse
import array
import concurrent.futures
import json
import math
import os
import struct
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

DEM_SIZE = 2048
VERTEX_SPACING = 3.5
WORLD_SIZE = DEM_SIZE * VERTEX_SPACING  # 7168.0 m
HALF_WORLD = WORLD_SIZE * 0.5  # 3584.0 m
PLAY_LIMIT = 3420.0
ORTHO_BASE_M = 920.0
GEOID_CORRECTION_M = 40.5  # ETRS89 ellipsoidal -> Baltic/EVRS orthometric (High Tatras)
ELEVATION_OFFSET_M = ORTHO_BASE_M + GEOID_CORRECTION_M  # 960.5 m

TILE_SPAN = 1024
TILE_MARGIN = 16
TILES_PER_AXIS = 7  # 7 * 1024 = 7168

WCS_URL = "https://inspirews.skgeodesy.sk/geoserver/el/wcs"
OVERPASS_URLS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
]

CACHE_DIR = Path("/tmp/dmr5_cache")
REPO_ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = REPO_ROOT / "hikemaker-godot" / "assets" / "terrain"

ROUTES: dict[str, dict[str, Any]] = {
    "velicka": {
        "region_name": "Velická dolina — Vysoké Tatry (1:1)",
        "e0": 438500.0,
        "n0": 5444500.0,
        "bbox": (49.118, 20.115, 49.182, 20.205),
        "default_spawn": "sliezsky_dom",
        "legacy_tile_cache": True,
        "landmarks": {
            "polianka": {
                "name": "Tatranská Polianka",
                "subtitle": "Štart zelenej značky (1005 m n.m.)",
                "category": "start",
                "lat": 49.1233184,
                "lon": 20.1852463,
                "ele_ref": 1005,
                "look_key": "sliezsky_dom",
            },
            "sliezsky_dom": {
                "name": "Sliezsky dom",
                "subtitle": "Horský hotel pri Velickom plese (1670 m n.m.)",
                "category": "hut",
                "lat": 49.1560871,
                "lon": 20.1571956,
                "ele_ref": 1670,
                "look_key": "velicke_pleso",
            },
            "velicke_pleso": {
                "name": "Velické pleso",
                "subtitle": "Ľadovcové pleso vo Velickej doline (1665 m n.m.)",
                "category": "water",
                "lat": 49.1576554,
                "lon": 20.1560042,
                "ele_ref": 1665,
                "look_key": "gerlach",
            },
            "velicky_vodopad": {
                "name": "Velický vodopád",
                "subtitle": "15 m vysoký skalný vodopád (1730 m n.m.)",
                "category": "water",
                "lat": 49.1606917,
                "lon": 20.1549976,
                "ele_ref": 1730,
                "snap_color": "green",
                "snap_radius": 60.0,
                "look_key": "kvetnica",
            },
            "kvetnica": {
                "name": "Kvetnica",
                "subtitle": "Alpská záhrada — morénová lúka (1820 m n.m.)",
                "category": "sight",
                "lat": 49.16280,
                "lon": 20.15020,
                "ele_ref": 1820,
                "look_key": "dlhe_pleso",
            },
            "dlhe_pleso": {
                "name": "Dlhé pleso",
                "subtitle": "Vyšné pleso pod Poľským hrebeňom (1939 m n.m.)",
                "category": "water",
                "lat": 49.1658587,
                "lon": 20.1441146,
                "ele_ref": 1939,
                "look_key": "polsky_hreben",
            },
            "polsky_hreben": {
                "name": "Poľský hrebeň",
                "subtitle": "Vysokohorské sedlo s reťazami (2200 m n.m.)",
                "category": "pass",
                "lat": 49.1734861,
                "lon": 20.1402944,
                "ele_ref": 2200,
                "look_key": "vychodna_vysoka",
            },
            "vychodna_vysoka": {
                "name": "Východná Vysoká",
                "subtitle": "Vyhliadkový štít nad Tatrami (2429 m n.m.)",
                "category": "peak",
                "lat": 49.1752787,
                "lon": 20.1454588,
                "ele_ref": 2429,
                "look_key": "gerlach",
            },
            "gerlach": {
                "name": "Gerlachovský štít",
                "subtitle": "Najvyšší vrchol Slovenska — výhľad (2655 m n.m.)",
                "category": "peak",
                "lat": 49.1640319,
                "lon": 20.1340595,
                "ele_ref": 2655,
                "look_key": "sliezsky_dom",
            },
            "magistrala_east": {
                "name": "Tatranská magistrála (V)",
                "subtitle": "Červená značka smer Hrebienok",
                "category": "sight",
                "lat": 49.15660,
                "lon": 20.16700,
                "ele_ref": 1685,
                "look_key": "sliezsky_dom",
                "snap_color": "red",
                "snap_box": (400, 1000, -900, 200),
            },
            "magistrala_west": {
                "name": "Tatranská magistrála (Z)",
                "subtitle": "Červená značka smer Batizovské pleso",
                "category": "sight",
                "lat": 49.15180,
                "lon": 20.14450,
                "ele_ref": 1790,
                "look_key": "gerlach",
                "snap_color": "red",
                "snap_box": (-1200, -400, -600, 600),
            },
        },
        "tarn_anchors": ["velicke_pleso", "dlhe_pleso"],
        "tarn_max_dist": 1100.0,
        "tarn_exclude_name_far": ("dlh", "dlhe_pleso", 300.0),
        "tarn_keywords": ("velick", "dlh", "kvetnic"),
        "waterfalls": [
            {
                "id": "velicky_vodopad",
                "name": "Velický vodopád",
                "osm_substr": "velick",
                "width": 10.5,
            }
        ],
        "ferrata_specs": [
            {
                "id": "polsky_hreben_chains",
                "name": "Poľský hrebeň — reťaze",
                "grade": "B",
                "style": "chains",
                "color": "green",
                "anchor": "polsky_hreben",
                "elev_min": 2095.0,
                "elev_max": 2205.0,
                "max_dist": 260.0,
            }
        ],
        "buildings": [
            {"type": "sliezsky_dom", "name": "Horský hotel Sliezsky dom", "lat": 49.1559778, "lon": 20.1565107, "yaw": -1.42},
            {"type": "trailhead", "name": "Tatranská Polianka", "anchor": "polianka", "face": "sliezsky_dom"},
        ],
        "signposts": [
            {
                "anchor": "polianka",
                "title": "Tatranská Polianka • 1005 m",
                "offset": [6.0, -6.0],
                "arrows": [
                    {"text": "Sliezsky dom 1h 45'", "color": "green", "target": "sliezsky_dom"},
                    {"text": "Poľský hrebeň 3h 30'", "color": "green", "target": "polsky_hreben"},
                ],
            },
            {
                "anchor": "sliezsky_dom",
                "title": "Sliezsky dom • 1670 m",
                "offset": [16.0, 22.0],
                "arrows": [
                    {"text": "Poľský hrebeň 1h 45'", "color": "green", "target": "polsky_hreben"},
                    {"text": "Východná Vysoká 2h 30'", "color": "yellow", "target": "vychodna_vysoka"},
                    {"text": "Hrebienok 2h 00'", "color": "red", "target": "magistrala_east"},
                    {"text": "Batizovské pleso 1h 00'", "color": "red", "target": "magistrala_west"},
                    {"text": "Tatr. Polianka 1h 15'", "color": "green", "target": "polianka"},
                ],
            },
            {
                "anchor": "velicky_vodopad",
                "title": "Velický vodopád • 1730 m",
                "offset": [12.0, 14.0],
                "arrows": [
                    {"text": "Kvetnica 0h 20'", "color": "green", "target": "kvetnica"},
                    {"text": "Dlhé pleso 0h 45'", "color": "green", "target": "dlhe_pleso"},
                    {"text": "Sliezsky dom 0h 15'", "color": "green", "target": "sliezsky_dom"},
                ],
            },
            {
                "anchor": "dlhe_pleso",
                "title": "Dlhé pleso • 1939 m",
                "offset": [14.0, 12.0],
                "arrows": [
                    {"text": "Poľský hrebeň 0h 55'", "color": "green", "target": "polsky_hreben"},
                    {"text": "Sliezsky dom 0h 50'", "color": "green", "target": "sliezsky_dom"},
                ],
            },
            {
                "anchor": "polsky_hreben",
                "title": "Poľský hrebeň • 2200 m",
                "offset": [8.0, 10.0],
                "arrows": [
                    {"text": "Východná Vysoká 0h 45'", "color": "yellow", "target": "vychodna_vysoka"},
                    {"text": "Sliezsky dom 1h 25'", "color": "green", "target": "sliezsky_dom"},
                ],
            },
            {
                "anchor": "vychodna_vysoka",
                "title": "Východná Vysoká • 2429 m",
                "offset": [4.0, 6.0],
                "arrows": [
                    {"text": "Poľský hrebeň 0h 35'", "color": "yellow", "target": "polsky_hreben"},
                ],
            },
        ],
    },
    "teryho": {
        "region_name": "Téryho chata & Priečne sedlo — Vysoké Tatry (1:1)",
        "e0": 441300.0,
        "n0": 5446100.0,
        "bbox": (49.130, 20.145, 49.202, 20.255),
        "default_spawn": "teryho_chata",
        "legacy_tile_cache": False,
        "landmarks": {
            "stary_smokovec": {
                "name": "Starý Smokovec",
                "subtitle": "Štart zelenej značky (1010 m n.m.)",
                "category": "start",
                "lat": 49.1404,
                "lon": 20.2215,
                "ele_ref": 1010,
                "look_key": "hrebienok",
            },
            "hrebienok": {
                "name": "Hrebienok",
                "subtitle": "Horské stredisko nad Smokovcom (1285 m n.m.)",
                "category": "hut",
                "lat": 49.1588,
                "lon": 20.2236,
                "ele_ref": 1285,
                "look_key": "rainerova_chata",
            },
            "rainerova_chata": {
                "name": "Rainerova útulňa",
                "subtitle": "Najstaršia chata vo Vysokých Tatrách (1301 m n.m.)",
                "category": "hut",
                "lat": 49.1665,
                "lon": 20.2202,
                "ele_ref": 1301,
                "look_key": "vodopady",
            },
            "vodopady": {
                "name": "Vodopády Studeného potoka",
                "subtitle": "Veľký a Malý vodopád pod Rainerovou útulňou (1230 m n.m.)",
                "category": "water",
                "lat": 49.1652679,
                "lon": 20.2222631,
                "ele_ref": 1230,
                "snap_color": "blue",
                "snap_radius": 60.0,
                "look_key": "zamkovskeho",
            },
            "zamkovskeho": {
                "name": "Zamkovského chata",
                "subtitle": "Chata v ústí Malej Studenej doliny (1475 m n.m.)",
                "category": "hut",
                "lat": 49.1738,
                "lon": 20.2188,
                "ele_ref": 1475,
                "look_key": "teryho_chata",
            },
            "teryho_chata": {
                "name": "Téryho chata",
                "subtitle": "Päť Spišských plies (2015 m n.m.)",
                "category": "hut",
                "lat": 49.1900,
                "lon": 20.1991,
                "ele_ref": 2015,
                "look_key": "priecne_sedlo",
            },
            "priecne_sedlo": {
                "name": "Priečne sedlo",
                "subtitle": "Najťažšie sedlo s reťazami (2352 m n.m.)",
                "category": "pass",
                "lat": 49.1886,
                "lon": 20.1846,
                "ele_ref": 2352,
                "look_key": "zbojnicka_chata",
            },
            "zbojnicka_chata": {
                "name": "Zbojnícka chata",
                "subtitle": "Veľká Studená dolina (1960 m n.m.)",
                "category": "hut",
                "lat": 49.1773,
                "lon": 20.1674,
                "ele_ref": 1960,
                "look_key": "priecne_sedlo",
            },
            "lomnicky_stit": {
                "name": "Lomnický štít",
                "subtitle": "Druhý najvyšší štít Slovenska — výhľad (2634 m n.m.)",
                "category": "peak",
                "lat": 49.1952,
                "lon": 20.2131,
                "ele_ref": 2634,
                "look_key": "teryho_chata",
            },
            "prostredny_hrot": {
                "name": "Prostredný hrot",
                "subtitle": "Dominanta nad oboma dolinami (2441 m n.m.)",
                "category": "peak",
                "lat": 49.1842,
                "lon": 20.1945,
                "ele_ref": 2441,
                "look_key": "teryho_chata",
            },
        },
        "tarn_anchors": ["teryho_chata", "zbojnicka_chata"],
        "tarn_max_dist": 1000.0,
        "tarn_exclude_name_far": None,
        "tarn_keywords": ("spissk", "spišsk", "zbojnick", "sestersk", "starolesnian", "ladov", "ľadov"),
        "waterfalls": [
            {
                "id": "obrovsky_vodopad",
                "name": "Obrovský vodopád",
                "osm_substr": "obrovsk",
                "width": 10.0,
            },
            {
                "id": "velky_studeny_vodopad",
                "name": "Veľký vodopád Studeného potoka",
                "osm_substr": "veľký vodopád",
                "width": 9.0,
            },
            {
                "id": "maly_studeny_vodopad",
                "name": "Malý vodopád Studeného potoka",
                "osm_substr": "malý vodopád",
                "width": 8.0,
            }
        ],
        "ferrata_specs": [
            {
                "id": "priecne_sedlo_chains",
                "name": "Priečne sedlo — reťaze",
                "grade": "B/C",
                "style": "chains",
                "color": "yellow",
                "anchor": "priecne_sedlo",
                "elev_min": 2180.0,
                "elev_max": 2360.0,
                "max_dist": 360.0,
            }
        ],
        "buildings": [
            {"type": "trailhead", "name": "Starý Smokovec", "anchor": "stary_smokovec", "face": "hrebienok"},
            {"type": "chata", "style": "hrebienok", "name": "Hrebienok", "elev": 1285, "anchor": "hrebienok", "face": "rainerova_chata"},
            {"type": "chata", "style": "rainer", "name": "Rainerova útulňa", "elev": 1301, "anchor": "rainerova_chata", "face": "vodopady"},
            {"type": "chata", "style": "zamkovskeho", "name": "Zamkovského chata", "elev": 1475, "anchor": "zamkovskeho", "face": "teryho_chata"},
            {"type": "chata", "style": "teryho", "name": "Téryho chata", "elev": 2015, "anchor": "teryho_chata", "face": "priecne_sedlo"},
            {"type": "chata", "style": "zbojnicka", "name": "Zbojnícka chata", "elev": 1960, "anchor": "zbojnicka_chata", "face": "priecne_sedlo"},
        ],
        "signposts": [
            {
                "anchor": "stary_smokovec",
                "title": "Starý Smokovec • 1010 m",
                "offset": [6.0, -8.0],
                "arrows": [
                    {"text": "Hrebienok 0h 45'", "color": "green", "target": "hrebienok"},
                    {"text": "Téryho chata 3h 45'", "color": "green", "target": "teryho_chata"},
                ],
            },
            {
                "anchor": "hrebienok",
                "title": "Hrebienok • 1285 m",
                "offset": [12.0, -10.0],
                "arrows": [
                    {"text": "Rainerova útulňa 0h 20'", "color": "red", "target": "rainerova_chata"},
                    {"text": "Zamkovského chata 1h 00'", "color": "red", "target": "zamkovskeho"},
                    {"text": "Zbojnícka chata 2h 30'", "color": "blue", "target": "zbojnicka_chata"},
                    {"text": "Starý Smokovec 0h 35'", "color": "green", "target": "stary_smokovec"},
                ],
            },
            {
                "anchor": "rainerova_chata",
                "title": "Rainerova útulňa • 1301 m",
                "offset": [10.0, 8.0],
                "arrows": [
                    {"text": "Zamkovského chata 0h 35'", "color": "red", "target": "zamkovskeho"},
                    {"text": "Zbojnícka chata 2h 15'", "color": "blue", "target": "zbojnicka_chata"},
                    {"text": "Hrebienok 0h 15'", "color": "red", "target": "hrebienok"},
                ],
            },
            {
                "anchor": "zamkovskeho",
                "title": "Zamkovského chata • 1475 m",
                "offset": [12.0, 10.0],
                "arrows": [
                    {"text": "Téryho chata 2h 00'", "color": "green", "target": "teryho_chata"},
                    {"text": "Rainerova útulňa 0h 25'", "color": "red", "target": "rainerova_chata"},
                ],
            },
            {
                "anchor": "teryho_chata",
                "title": "Téryho chata • 2015 m",
                "offset": [14.0, 12.0],
                "arrows": [
                    {"text": "Priečne sedlo 1h 30'", "color": "yellow", "target": "priecne_sedlo"},
                    {"text": "Zbojnícka chata 3h 00'", "color": "yellow", "target": "zbojnicka_chata"},
                    {"text": "Zamkovského chata 1h 30'", "color": "green", "target": "zamkovskeho"},
                ],
            },
            {
                "anchor": "priecne_sedlo",
                "title": "Priečne sedlo • 2352 m",
                "offset": [6.0, 8.0],
                "arrows": [
                    {"text": "Zbojnícka chata 1h 15'", "color": "yellow", "target": "zbojnicka_chata"},
                    {"text": "Téryho chata 1h 00'", "color": "yellow", "target": "teryho_chata"},
                ],
            },
            {
                "anchor": "zbojnicka_chata",
                "title": "Zbojnícka chata • 1960 m",
                "offset": [14.0, 10.0],
                "arrows": [
                    {"text": "Priečne sedlo 1h 45'", "color": "yellow", "target": "priecne_sedlo"},
                    {"text": "Hrebienok 2h 00'", "color": "blue", "target": "hrebienok"},
                ],
            },
        ],
    },
    "tatry_full": {
        "region_name": "Vysoké Tatry — Gerlach až Lomnický štít (1:1)",
        "e0": 440788.0,
        "n0": 5445588.0,
        "vertex_spacing": 5.0,
        "tiles_per_axis": 10,
        "play_limit": 4900.0,
        "max_tarns": 12,
        "bbox": (49.112, 20.105, 49.205, 20.265),
        "default_spawn": "sliezsky_dom",
        "legacy_tile_cache": False,
        "landmarks": {
            "polianka": {
                "name": "Tatranská Polianka",
                "subtitle": "Štart zelenej značky (1005 m n.m.)",
                "category": "start",
                "lat": 49.1233184,
                "lon": 20.1852463,
                "ele_ref": 1005,
                "look_key": "sliezsky_dom",
            },
            "sliezsky_dom": {
                "name": "Sliezsky dom",
                "subtitle": "Horský hotel pri Velickom plese (1670 m n.m.)",
                "category": "hut",
                "lat": 49.1560871,
                "lon": 20.1571956,
                "ele_ref": 1670,
                "look_key": "velicke_pleso",
            },
            "velicke_pleso": {
                "name": "Velické pleso",
                "subtitle": "Ľadovcové pleso vo Velickej doline (1665 m n.m.)",
                "category": "water",
                "lat": 49.1576554,
                "lon": 20.1560042,
                "ele_ref": 1665,
                "look_key": "gerlach",
            },
            "velicky_vodopad": {
                "name": "Velický vodopád",
                "subtitle": "15 m vysoký skalný vodopád (1730 m n.m.)",
                "category": "water",
                "lat": 49.1606917,
                "lon": 20.1549976,
                "ele_ref": 1730,
                "snap_color": "green",
                "snap_radius": 60.0,
                "look_key": "kvetnica",
            },
            "kvetnica": {
                "name": "Kvetnica",
                "subtitle": "Alpská záhrada — morénová lúka (1820 m n.m.)",
                "category": "sight",
                "lat": 49.16280,
                "lon": 20.15020,
                "ele_ref": 1820,
                "look_key": "dlhe_pleso",
            },
            "dlhe_pleso": {
                "name": "Dlhé pleso",
                "subtitle": "Vyšné pleso pod Poľským hrebeňom (1939 m n.m.)",
                "category": "water",
                "lat": 49.1658587,
                "lon": 20.1441146,
                "ele_ref": 1939,
                "look_key": "polsky_hreben",
            },
            "polsky_hreben": {
                "name": "Poľský hrebeň",
                "subtitle": "Vysokohorské sedlo s reťazami (2200 m n.m.)",
                "category": "pass",
                "lat": 49.1734861,
                "lon": 20.1402944,
                "ele_ref": 2200,
                "look_key": "vychodna_vysoka",
            },
            "vychodna_vysoka": {
                "name": "Východná Vysoká",
                "subtitle": "Vyhliadkový štít nad Tatrami (2429 m n.m.)",
                "category": "peak",
                "lat": 49.1752787,
                "lon": 20.1454588,
                "ele_ref": 2429,
                "look_key": "gerlach",
            },
            "gerlach": {
                "name": "Gerlachovský štít",
                "subtitle": "Najvyšší vrchol Slovenska — výhľad (2655 m n.m.)",
                "category": "peak",
                "lat": 49.1640319,
                "lon": 20.1340595,
                "ele_ref": 2655,
                "look_key": "sliezsky_dom",
            },
            "prielom": {
                "name": "Prielom — sedlo",
                "subtitle": "Vysokohorské sedlo medzi dolinami (2290 m n.m.)",
                "category": "pass",
                "lat": 49.1744,
                "lon": 20.1516,
                "ele_ref": 2290,
                "look_key": "zbojnicka_chata",
            },
            "magistrala_east": {
                "name": "Tatranská magistrála (V)",
                "subtitle": "Červená značka smer Hrebienok",
                "category": "sight",
                "lat": 49.15660,
                "lon": 20.16700,
                "ele_ref": 1685,
                "look_key": "sliezsky_dom",
                "snap_color": "red",
                "snap_radius": 400.0,
            },
            "magistrala_west": {
                "name": "Tatranská magistrála (Z)",
                "subtitle": "Červená značka smer Batizovské pleso",
                "category": "sight",
                "lat": 49.15180,
                "lon": 20.14450,
                "ele_ref": 1790,
                "look_key": "gerlach",
                "snap_color": "red",
                "snap_radius": 400.0,
            },
            "stary_smokovec": {
                "name": "Starý Smokovec",
                "subtitle": "Štart zelenej značky (1010 m n.m.)",
                "category": "start",
                "lat": 49.1404,
                "lon": 20.2215,
                "ele_ref": 1010,
                "look_key": "hrebienok",
            },
            "hrebienok": {
                "name": "Hrebienok",
                "subtitle": "Horské stredisko nad Smokovcom (1285 m n.m.)",
                "category": "hut",
                "lat": 49.1588,
                "lon": 20.2236,
                "ele_ref": 1285,
                "look_key": "rainerova_chata",
            },
            "rainerova_chata": {
                "name": "Rainerova útulňa",
                "subtitle": "Najstaršia chata vo Vysokých Tatrách (1301 m n.m.)",
                "category": "hut",
                "lat": 49.1665,
                "lon": 20.2202,
                "ele_ref": 1301,
                "look_key": "vodopady",
            },
            "vodopady": {
                "name": "Vodopády Studeného potoka",
                "subtitle": "Veľký a Malý vodopád pod Rainerovou útulňou (1230 m n.m.)",
                "category": "water",
                "lat": 49.1652679,
                "lon": 20.2222631,
                "ele_ref": 1230,
                "snap_color": "blue",
                "snap_radius": 60.0,
                "look_key": "zamkovskeho",
            },
            "zamkovskeho": {
                "name": "Zamkovského chata",
                "subtitle": "Chata v ústí Malej Studenej doliny (1475 m n.m.)",
                "category": "hut",
                "lat": 49.1738,
                "lon": 20.2188,
                "ele_ref": 1475,
                "look_key": "teryho_chata",
            },
            "teryho_chata": {
                "name": "Téryho chata",
                "subtitle": "Päť Spišských plies (2015 m n.m.)",
                "category": "hut",
                "lat": 49.1900,
                "lon": 20.1991,
                "ele_ref": 2015,
                "look_key": "priecne_sedlo",
            },
            "priecne_sedlo": {
                "name": "Priečne sedlo",
                "subtitle": "Najťažšie sedlo s reťazami (2352 m n.m.)",
                "category": "pass",
                "lat": 49.1886,
                "lon": 20.1846,
                "ele_ref": 2352,
                "look_key": "zbojnicka_chata",
            },
            "zbojnicka_chata": {
                "name": "Zbojnícka chata",
                "subtitle": "Veľká Studená dolina (1960 m n.m.)",
                "category": "hut",
                "lat": 49.1773,
                "lon": 20.1674,
                "ele_ref": 1960,
                "look_key": "priecne_sedlo",
            },
            "lomnicky_stit": {
                "name": "Lomnický štít",
                "subtitle": "Druhý najvyšší štít Slovenska — výhľad (2634 m n.m.)",
                "category": "peak",
                "lat": 49.1952,
                "lon": 20.2131,
                "ele_ref": 2634,
                "look_key": "teryho_chata",
            },
            "prostredny_hrot": {
                "name": "Prostredný hrot",
                "subtitle": "Dominanta nad oboma dolinami (2441 m n.m.)",
                "category": "peak",
                "lat": 49.1842,
                "lon": 20.1945,
                "ele_ref": 2441,
                "look_key": "teryho_chata",
            },
        },
        "tarn_anchors": ["velicke_pleso", "dlhe_pleso", "teryho_chata", "zbojnicka_chata"],
        "tarn_max_dist": 1200.0,
        "tarn_exclude_name_far": None,
        "tarn_keywords": ("velick", "dlh", "kvetnic", "spissk", "spišsk", "zbojnick", "sestersk", "starolesnian", "ladov", "ľadov"),
        "waterfalls": [
            {
                "id": "velicky_vodopad",
                "name": "Velický vodopád",
                "osm_substr": "velick",
                "width": 10.5,
            },
            {
                "id": "obrovsky_vodopad",
                "name": "Obrovský vodopád",
                "osm_substr": "obrovsk",
                "width": 10.0,
            },
            {
                "id": "velky_studeny_vodopad",
                "name": "Veľký vodopád Studeného potoka",
                "osm_substr": "veľký vodopád",
                "width": 9.0,
            },
            {
                "id": "maly_studeny_vodopad",
                "name": "Malý vodopád Studeného potoka",
                "osm_substr": "malý vodopád",
                "width": 8.0,
            },
        ],
        "ferrata_specs": [
            {
                "id": "polsky_hreben_chains",
                "name": "Poľský hrebeň — reťaze",
                "grade": "B",
                "style": "chains",
                "color": "green",
                "anchor": "polsky_hreben",
                "elev_min": 2095.0,
                "elev_max": 2205.0,
                "max_dist": 260.0,
            },
            {
                "id": "priecne_sedlo_chains",
                "name": "Priečne sedlo — reťaze",
                "grade": "B/C",
                "style": "chains",
                "color": "yellow",
                "anchor": "priecne_sedlo",
                "elev_min": 2180.0,
                "elev_max": 2360.0,
                "max_dist": 360.0,
            },
        ],
        "buildings": [
            {"type": "sliezsky_dom", "name": "Horský hotel Sliezsky dom", "lat": 49.1559778, "lon": 20.1565107, "yaw": -1.42},
            {"type": "trailhead", "name": "Tatranská Polianka", "anchor": "polianka", "face": "sliezsky_dom"},
            {"type": "trailhead", "name": "Starý Smokovec", "anchor": "stary_smokovec", "face": "hrebienok"},
            {"type": "chata", "style": "hrebienok", "name": "Hrebienok", "elev": 1285, "anchor": "hrebienok", "face": "rainerova_chata"},
            {"type": "chata", "style": "rainer", "name": "Rainerova útulňa", "elev": 1301, "anchor": "rainerova_chata", "face": "vodopady"},
            {"type": "chata", "style": "zamkovskeho", "name": "Zamkovského chata", "elev": 1475, "anchor": "zamkovskeho", "face": "teryho_chata"},
            {"type": "chata", "style": "teryho", "name": "Téryho chata", "elev": 2015, "anchor": "teryho_chata", "face": "priecne_sedlo"},
            {"type": "chata", "style": "zbojnicka", "name": "Zbojnícka chata", "elev": 1960, "anchor": "zbojnicka_chata", "face": "priecne_sedlo"},
        ],
        "signposts": [
            {
                "anchor": "polianka",
                "title": "Tatranská Polianka • 1005 m",
                "offset": [6.0, -6.0],
                "arrows": [
                    {"text": "Sliezsky dom 1h 45'", "color": "green", "target": "sliezsky_dom"},
                    {"text": "Poľský hrebeň 3h 30'", "color": "green", "target": "polsky_hreben"},
                ],
            },
            {
                "anchor": "sliezsky_dom",
                "title": "Sliezsky dom • 1670 m",
                "offset": [16.0, 22.0],
                "arrows": [
                    {"text": "Poľský hrebeň 1h 45'", "color": "green", "target": "polsky_hreben"},
                    {"text": "Východná Vysoká 2h 30'", "color": "yellow", "target": "vychodna_vysoka"},
                    {"text": "Hrebienok 2h 00'", "color": "red", "target": "hrebienok"},
                    {"text": "Batizovské pleso 1h 00'", "color": "red", "target": "magistrala_west"},
                    {"text": "Tatr. Polianka 1h 15'", "color": "green", "target": "polianka"},
                ],
            },
            {
                "anchor": "velicky_vodopad",
                "title": "Velický vodopád • 1730 m",
                "offset": [12.0, 14.0],
                "arrows": [
                    {"text": "Kvetnica 0h 20'", "color": "green", "target": "kvetnica"},
                    {"text": "Dlhé pleso 0h 45'", "color": "green", "target": "dlhe_pleso"},
                    {"text": "Sliezsky dom 0h 15'", "color": "green", "target": "sliezsky_dom"},
                ],
            },
            {
                "anchor": "dlhe_pleso",
                "title": "Dlhé pleso • 1939 m",
                "offset": [14.0, 12.0],
                "arrows": [
                    {"text": "Poľský hrebeň 0h 55'", "color": "green", "target": "polsky_hreben"},
                    {"text": "Sliezsky dom 0h 50'", "color": "green", "target": "sliezsky_dom"},
                ],
            },
            {
                "anchor": "polsky_hreben",
                "title": "Poľský hrebeň • 2200 m",
                "offset": [8.0, 10.0],
                "arrows": [
                    {"text": "Východná Vysoká 0h 45'", "color": "yellow", "target": "vychodna_vysoka"},
                    {"text": "Zbojnícka chata 1h 45'", "color": "blue", "target": "zbojnicka_chata"},
                    {"text": "Sliezsky dom 1h 25'", "color": "green", "target": "sliezsky_dom"},
                ],
            },
            {
                "anchor": "vychodna_vysoka",
                "title": "Východná Vysoká • 2429 m",
                "offset": [4.0, 6.0],
                "arrows": [
                    {"text": "Poľský hrebeň 0h 35'", "color": "yellow", "target": "polsky_hreben"},
                ],
            },
            {
                "anchor": "stary_smokovec",
                "title": "Starý Smokovec • 1010 m",
                "offset": [6.0, -8.0],
                "arrows": [
                    {"text": "Hrebienok 0h 45'", "color": "green", "target": "hrebienok"},
                    {"text": "Téryho chata 3h 45'", "color": "green", "target": "teryho_chata"},
                ],
            },
            {
                "anchor": "hrebienok",
                "title": "Hrebienok • 1285 m",
                "offset": [12.0, -10.0],
                "arrows": [
                    {"text": "Rainerova útulňa 0h 20'", "color": "red", "target": "rainerova_chata"},
                    {"text": "Zamkovského chata 1h 00'", "color": "red", "target": "zamkovskeho"},
                    {"text": "Zbojnícka chata 2h 30'", "color": "blue", "target": "zbojnicka_chata"},
                    {"text": "Sliezsky dom 2h 15'", "color": "red", "target": "sliezsky_dom"},
                    {"text": "Starý Smokovec 0h 35'", "color": "green", "target": "stary_smokovec"},
                ],
            },
            {
                "anchor": "rainerova_chata",
                "title": "Rainerova útulňa • 1301 m",
                "offset": [10.0, 8.0],
                "arrows": [
                    {"text": "Zamkovského chata 0h 35'", "color": "red", "target": "zamkovskeho"},
                    {"text": "Zbojnícka chata 2h 15'", "color": "blue", "target": "zbojnicka_chata"},
                    {"text": "Hrebienok 0h 15'", "color": "red", "target": "hrebienok"},
                ],
            },
            {
                "anchor": "zamkovskeho",
                "title": "Zamkovského chata • 1475 m",
                "offset": [12.0, 10.0],
                "arrows": [
                    {"text": "Téryho chata 2h 00'", "color": "green", "target": "teryho_chata"},
                    {"text": "Rainerova útulňa 0h 25'", "color": "red", "target": "rainerova_chata"},
                ],
            },
            {
                "anchor": "teryho_chata",
                "title": "Téryho chata • 2015 m",
                "offset": [14.0, 12.0],
                "arrows": [
                    {"text": "Priečne sedlo 1h 30'", "color": "yellow", "target": "priecne_sedlo"},
                    {"text": "Zbojnícka chata 3h 00'", "color": "yellow", "target": "zbojnicka_chata"},
                    {"text": "Zamkovského chata 1h 30'", "color": "green", "target": "zamkovskeho"},
                ],
            },
            {
                "anchor": "priecne_sedlo",
                "title": "Priečne sedlo • 2352 m",
                "offset": [6.0, 8.0],
                "arrows": [
                    {"text": "Zbojnícka chata 1h 15'", "color": "yellow", "target": "zbojnicka_chata"},
                    {"text": "Téryho chata 1h 00'", "color": "yellow", "target": "teryho_chata"},
                ],
            },
            {
                "anchor": "zbojnicka_chata",
                "title": "Zbojnícka chata • 1960 m",
                "offset": [14.0, 10.0],
                "arrows": [
                    {"text": "Priečne sedlo 1h 45'", "color": "yellow", "target": "priecne_sedlo"},
                    {"text": "Poľský hrebeň 1h 55'", "color": "blue", "target": "polsky_hreben"},
                    {"text": "Hrebienok 2h 00'", "color": "blue", "target": "hrebienok"},
                ],
            },
        ],
    },
    "krivan": {
        "region_name": "Kriváň — Vysoké Tatry (1:1)",
        "e0": 427300.0,
        "n0": 5443600.0,
        "bbox": (49.112, 19.965, 49.175, 20.045),
        "default_spawn": "jamske_pleso",
        "legacy_tile_cache": False,
        "landmarks": {
            "tri_studnicky": {
                "name": "Tri studničky",
                "subtitle": "Štart zelenej značky (1140 m n.m.)",
                "category": "start",
                "lat": 49.1190,
                "lon": 19.9975,
                "ele_ref": 1140,
                "look_key": "krivan",
            },
            "jamske_pleso": {
                "name": "Jamské pleso",
                "subtitle": "Pleso pod Kriváňom (1447 m n.m.)",
                "category": "water",
                "lat": 49.1328,
                "lon": 20.0115,
                "ele_ref": 1447,
                "look_key": "krivan",
            },
            "krivan": {
                "name": "Kriváň",
                "subtitle": "Národný vrchol Slovenska (2495 m n.m.)",
                "category": "peak",
                "lat": 49.1626,
                "lon": 19.9999,
                "ele_ref": 2495,
                "look_key": "jamske_pleso",
            },
        },
        "tarn_anchors": ["jamske_pleso"],
        "tarn_max_dist": 600.0,
        "tarn_exclude_name_far": None,
        "tarn_keywords": ("jamsk",),
        "waterfalls": [],
        "ferrata_specs": [],
        "buildings": [
            {"type": "trailhead", "name": "Tri studničky", "anchor": "tri_studnicky", "face": "krivan"},
        ],
        "signposts": [
            {
                "anchor": "tri_studnicky",
                "title": "Tri studničky • 1140 m",
                "offset": [6.0, -6.0],
                "arrows": [
                    {"text": "Kriváň 3h 45'", "color": "green", "target": "krivan"},
                ],
            },
            {
                "anchor": "jamske_pleso",
                "title": "Jamské pleso • 1447 m",
                "offset": [10.0, 10.0],
                "arrows": [
                    {"text": "Kriváň 2h 30'", "color": "blue", "target": "krivan"},
                ],
            },
        ],
    },
}


def latlon_to_utm34n(lat_deg: float, lon_deg: float) -> tuple[float, float]:
    a = 6378137.0
    f = 1.0 / 298.257222101
    e2 = 2 * f - f * f
    ep2 = e2 / (1.0 - e2)
    k0 = 0.9996
    lon0 = math.radians(21.0)
    lat = math.radians(lat_deg)
    lon = math.radians(lon_deg)
    sin_l = math.sin(lat)
    cos_l = math.cos(lat)
    tan_l = math.tan(lat)
    N = a / math.sqrt(1.0 - e2 * sin_l * sin_l)
    T = tan_l * tan_l
    C = ep2 * cos_l * cos_l
    A = cos_l * (lon - lon0)
    M = a * (
        (1.0 - e2 / 4.0 - 3.0 * e2**2 / 64.0 - 5.0 * e2**3 / 256.0) * lat
        - (3.0 * e2 / 8.0 + 3.0 * e2**2 / 32.0 + 45.0 * e2**3 / 1024.0) * math.sin(2.0 * lat)
        + (15.0 * e2**2 / 256.0 + 45.0 * e2**3 / 1024.0) * math.sin(4.0 * lat)
        - (35.0 * e2**3 / 3072.0) * math.sin(6.0 * lat)
    )
    easting = 500000.0 + k0 * N * (
        A
        + (1.0 - T + C) * (A**3) / 6.0
        + (5.0 - 18.0 * T + T * T + 72.0 * C - 58.0 * ep2) * (A**5) / 120.0
    )
    northing = k0 * (
        M
        + N * tan_l * (
            (A * A) / 2.0
            + (5.0 - T + 9.0 * C + 4.0 * C * C) * (A**4) / 24.0
            + (61.0 - 58.0 * T + T * T + 600.0 * C - 330.0 * ep2) * (A**6) / 720.0
        )
    )
    return easting, northing


class GeoTIFFFloat32:
    TYPE_SIZES = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 12: 8}
    TYPE_FMT = {1: "B", 3: "H", 4: "I", 12: "d"}

    def __init__(self, path: Path) -> None:
        self.data = path.read_bytes()
        bom = self.data[:2]
        if bom == b"MM":
            self.endian = ">"
        elif bom == b"II":
            self.endian = "<"
        else:
            raise ValueError(f"Invalid TIFF header {bom!r} in {path}")
        magic, ifd_off = struct.unpack(self.endian + "HI", self.data[2:8])
        if magic != 42:
            raise ValueError(f"Unsupported TIFF magic {magic} in {path}")
        tags = self._read_ifd(ifd_off)
        self.width = int(tags[256][0])
        self.height = int(tags[257][0])
        bps = int(tags.get(258, [32])[0])
        comp = int(tags.get(259, [1])[0])
        sfmt = int(tags.get(339, [3])[0])
        if bps != 32 or comp != 1 or sfmt != 3:
            raise ValueError(f"Unsupported TIFF bps={bps} comp={comp} samplefmt={sfmt}")
        if 34264 in tags:
            mt = tags[34264]
            self.sx = float(mt[0])
            self.sy = abs(float(mt[5]))
            self.origin_e = float(mt[3])
            self.origin_n = float(mt[7])
        elif 33550 in tags and 33922 in tags:
            ps = tags[33550]
            tp = tags[33922]
            self.sx = float(ps[0])
            self.sy = float(ps[1])
            self.origin_e = float(tp[3]) - float(tp[0]) * self.sx
            self.origin_n = float(tp[4]) + float(tp[1]) * self.sy
        else:
            raise ValueError(f"Missing GeoTIFF transform tags in {path}")
        self.is_tiled = 322 in tags and 323 in tags and 324 in tags
        if self.is_tiled:
            self.tile_w = int(tags[322][0])
            self.tile_h = int(tags[323][0])
            self.tiles_x = (self.width + self.tile_w - 1) // self.tile_w
            self.tile_offsets = [int(v) for v in tags[324]]
            self.tile_counts = [int(v) for v in tags[325]]
        else:
            self.rows_per_strip = int(tags.get(278, [self.height])[0])
            self.strip_offsets = [int(v) for v in tags[273]]
            self.strip_counts = [int(v) for v in tags[279]]
        self._tile_cache: dict[int, tuple[float, ...]] = {}

    def _read_vals(self, typ: int, count: int, val_bytes: bytes) -> list[Any]:
        sz = self.TYPE_SIZES.get(typ)
        if sz is None:
            return []
        total = sz * count
        raw = val_bytes[:total] if total <= 4 else self.data[struct.unpack(self.endian + "I", val_bytes)[0] : struct.unpack(self.endian + "I", val_bytes)[0] + total]
        if typ == 5:
            u = struct.unpack(self.endian + f"{count * 2}I", raw)
            return [u[2 * i] / u[2 * i + 1] if u[2 * i + 1] else 0.0 for i in range(count)]
        fmt = self.TYPE_FMT.get(typ)
        return [] if fmt is None else list(struct.unpack(self.endian + f"{count}{fmt}", raw))

    def _read_ifd(self, ifd_off: int) -> dict[int, list[Any]]:
        n = struct.unpack(self.endian + "H", self.data[ifd_off : ifd_off + 2])[0]
        tags: dict[int, list[Any]] = {}
        pos = ifd_off + 2
        for _ in range(n):
            tag, typ, count = struct.unpack(self.endian + "HHI", self.data[pos : pos + 8])
            val_bytes = self.data[pos + 8 : pos + 12]
            pos += 12
            if tag in (256, 257, 258, 259, 273, 278, 279, 322, 323, 324, 325, 339, 33550, 33922, 34264):
                tags[tag] = self._read_vals(typ, count, val_bytes)
        return tags

    def get_pixel(self, col: int, row: int) -> float:
        if col < 0 or row < 0 or col >= self.width or row >= self.height:
            return math.nan
        if self.is_tiled:
            tx = col // self.tile_w
            ty = row // self.tile_h
            tidx = ty * self.tiles_x + tx
            buf = self._tile_cache.get(tidx)
            if buf is None:
                off = self.tile_offsets[tidx]
                cnt = self.tile_counts[tidx]
                buf = struct.unpack(self.endian + f"{cnt // 4}f", self.data[off : off + cnt])
                self._tile_cache[tidx] = buf
            return buf[(row - ty * self.tile_h) * self.tile_w + (col - tx * self.tile_w)]
        sidx = row // self.rows_per_strip
        buf = self._tile_cache.get(sidx)
        if buf is None:
            off = self.strip_offsets[sidx]
            cnt = self.strip_counts[sidx]
            buf = struct.unpack(self.endian + f"{cnt // 4}f", self.data[off : off + cnt])
            self._tile_cache[sidx] = buf
        return buf[(row - sidx * self.rows_per_strip) * self.width + col]

    def sample_avg(self, e: float, n: float, radius_px: int = 1) -> float:
        cc = int(round((e - self.origin_e) / self.sx - 0.5))
        cr = int(round((self.origin_n - n) / self.sy - 0.5))
        acc = 0.0
        cnt = 0
        for dr in range(-radius_px, radius_px + 1):
            r = cr + dr
            if r < 0 or r >= self.height:
                continue
            for dc in range(-radius_px, radius_px + 1):
                c = cc + dc
                if c < 0 or c >= self.width:
                    continue
                v = self.get_pixel(c, r)
                if math.isfinite(v) and 500.0 <= v <= 2800.0:
                    acc += v
                    cnt += 1
        return acc / cnt if cnt > 0 else math.nan


def _is_valid_tif(p: Path) -> bool:
    if not p.exists() or p.stat().st_size < 100_000:
        return False
    return p.read_bytes()[:4] in (b"MM\x00*", b"II*\x00")


def download_tile(e_min: float, n_min: float, ix: int, iz: int, allow_legacy: bool) -> tuple[int, int, Path]:
    e0 = int(round(e_min + ix * TILE_SPAN - TILE_MARGIN))
    e1 = int(round(e_min + (ix + 1) * TILE_SPAN + TILE_MARGIN))
    n0 = int(round(n_min + iz * TILE_SPAN - TILE_MARGIN))
    n1 = int(round(n_min + (iz + 1) * TILE_SPAN + TILE_MARGIN))
    utm_path = CACHE_DIR / f"utm_{e0}_{n0}_{e1}_{n1}.tif"
    if _is_valid_tif(utm_path):
        return ix, iz, utm_path
    if allow_legacy:
        legacy = CACHE_DIR / f"tile_{ix}_{iz}.tif"
        if _is_valid_tif(legacy):
            return ix, iz, legacy

    params = urllib.parse.urlencode(
        {
            "service": "WCS",
            "version": "2.0.1",
            "request": "GetCoverage",
            "coverageId": "el__EL.GridCoverage",
            "format": "image/tiff",
        }
    )
    url = f"{WCS_URL}?{params}&subset=E({e0},{e1})&subset=N({n0},{n1})"
    tmp = utm_path.with_suffix(".tif.tmp")
    last_err: Exception | None = None
    for attempt in range(1, 5):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "HikeMaker3D/1.0"})
            with urllib.request.urlopen(req, timeout=60) as resp:
                data = resp.read()
            if len(data) < 100_000 or data[:4] not in (b"MM\x00*", b"II*\x00"):
                raise ValueError(f"Unexpected WCS payload len={len(data)}")
            tmp.write_bytes(data)
            os.replace(tmp, utm_path)
            return ix, iz, utm_path
        except Exception as exc:
            last_err = exc
            time.sleep(1.5 * attempt)
    raise RuntimeError(f"Failed tile ({ix},{iz}) after 4 attempts: {last_err}")


def build_dem(e0: float, n0: float, allow_legacy: bool) -> tuple[array.array, float, float]:
    e_min = e0 - HALF_WORLD
    n_min = n0 - HALF_WORLD
    n_max = n0 + HALF_WORLD
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    jobs = [(ix, iz) for iz in range(TILES_PER_AXIS) for ix in range(TILES_PER_AXIS)]
    print(f"[DEM] Ensuring {len(jobs)} ÚGKK SR DMR 5.0 1m LiDAR tiles...", flush=True)
    t0 = time.monotonic()
    tile_paths: dict[tuple[int, int], Path] = {}
    done = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
        futs = [ex.submit(download_tile, e_min, n_min, ix, iz, allow_legacy) for ix, iz in jobs]
        for fut in concurrent.futures.as_completed(futs):
            ix, iz, p = fut.result()
            tile_paths[(ix, iz)] = p
            done += 1
            if done % 7 == 0 or done == len(jobs):
                print(f"  [DEM] {done}/{len(jobs)} tiles ready ({time.monotonic() - t0:.1f}s)", flush=True)

    print(f"[DEM] Resampling 1m GeoTIFF tiles to {DEM_SIZE}x{DEM_SIZE} @ {VERTEX_SPACING:.1f}m...", flush=True)
    asl = array.array("f", [math.nan]) * (DEM_SIZE * DEM_SIZE)
    t1 = time.monotonic()
    for iz in range(TILES_PER_AXIS):
        n_lo = n_min + iz * TILE_SPAN
        n_hi = n_lo + TILE_SPAN
        oz_start = max(0, int(math.floor((n_max - n_hi) / VERTEX_SPACING)))
        oz_end = min(DEM_SIZE - 1, int(math.ceil((n_max - n_lo) / VERTEX_SPACING)))
        for ix in range(TILES_PER_AXIS):
            e_lo = e_min + ix * TILE_SPAN
            e_hi = e_lo + TILE_SPAN
            ox_start = max(0, int(math.floor((e_lo - e_min) / VERTEX_SPACING)))
            ox_end = min(DEM_SIZE - 1, int(math.ceil((e_hi - e_min) / VERTEX_SPACING)))
            tif = GeoTIFFFloat32(tile_paths[(ix, iz)])
            for oz in range(oz_start, oz_end + 1):
                n = n_max - oz * VERTEX_SPACING
                if n < n_lo or n > n_hi:
                    continue
                row_off = oz * DEM_SIZE
                for ox in range(ox_start, ox_end + 1):
                    e = e_min + ox * VERTEX_SPACING
                    if e < e_lo or e > e_hi:
                        continue
                    v = tif.sample_avg(e, n, radius_px=1)
                    if math.isfinite(v):
                        asl[row_off + ox] = v

    nan_count = sum(1 for v in asl if not math.isfinite(v))
    print(f"  [DEM] Resampled in {time.monotonic() - t1:.1f}s, initial voids={nan_count}", flush=True)
    for _ in range(12):
        still_nan = 0
        fixes: list[tuple[int, float]] = []
        for oz in range(DEM_SIZE):
            ro = oz * DEM_SIZE
            for ox in range(DEM_SIZE):
                idx = ro + ox
                if math.isfinite(asl[idx]):
                    continue
                acc = 0.0
                cnt = 0
                for dz in (-1, 0, 1):
                    nz = oz + dz
                    if nz < 0 or nz >= DEM_SIZE:
                        continue
                    nro = nz * DEM_SIZE
                    for dx in (-1, 0, 1):
                        nx = ox + dx
                        if nx < 0 or nx >= DEM_SIZE or (dx == 0 and dz == 0):
                            continue
                        nv = asl[nro + nx]
                        if math.isfinite(nv):
                            acc += nv
                            cnt += 1
                if cnt > 0:
                    fixes.append((idx, acc / cnt))
                else:
                    still_nan += 1
        for idx, val in fixes:
            asl[idx] = val
        if not fixes:
            break
    if still_nan > 0:
        valid = [v for v in asl if math.isfinite(v)]
        fill_v = sum(valid) / len(valid) if valid else 1200.0
        for i in range(len(asl)):
            if not math.isfinite(asl[i]):
                asl[i] = fill_v
    return asl, min(asl), max(asl)


def sample_dem(asl: array.array, wx: float, wz: float) -> float:
    fx = max(0.0, min(float(DEM_SIZE - 1), (wx + HALF_WORLD) / VERTEX_SPACING))
    fz = max(0.0, min(float(DEM_SIZE - 1), (wz + HALF_WORLD) / VERTEX_SPACING))
    x0 = min(DEM_SIZE - 2, int(fx))
    z0 = min(DEM_SIZE - 2, int(fz))
    tx = fx - x0
    tz = fz - z0
    h00 = asl[z0 * DEM_SIZE + x0]
    h10 = asl[z0 * DEM_SIZE + x0 + 1]
    h01 = asl[(z0 + 1) * DEM_SIZE + x0]
    h11 = asl[(z0 + 1) * DEM_SIZE + x0 + 1]
    return (h00 * (1.0 - tx) + h10 * tx) * (1.0 - tz) + (h01 * (1.0 - tx) + h11 * tx) * tz


def fetch_overpass(route_id: str, bbox: tuple[float, float, float, float]) -> dict[str, Any]:
    cache_path = CACHE_DIR / f"overpass_{route_id}.json"
    if cache_path.exists() and cache_path.stat().st_size > 10_000:
        data = json.loads(cache_path.read_text(encoding="utf-8"))
        if data.get("elements"):
            print(f"[OSM] Loaded cached {cache_path.name} ({len(data['elements'])} elements)", flush=True)
            return data

    s, w, n, e = bbox
    query = f"""
[out:json][timeout:60];
(
  relation["route"="hiking"]({s},{w},{n},{e});
  way["highway"~"^(service|track|unclassified|path|footway)$"]({s},{w},{n},{e});
  way["natural"="water"]({s},{w},{n},{e});
  relation["natural"="water"]({s},{w},{n},{e});
  way["waterway"="stream"]({s},{w},{n},{e});
  node["waterway"="waterfall"]({s},{w},{n},{e});
  node["tourism"~"^(alpine_hut|hotel)$"]({s},{w},{n},{e});
  way["tourism"~"^(alpine_hut|hotel)$"]({s},{w},{n},{e});
  node["natural"~"^(peak|saddle)$"]({s},{w},{n},{e});
  node["information"="guidepost"]({s},{w},{n},{e});
);
out body;
>;
out skel qt;
""".strip()

    body = urllib.parse.urlencode({"data": query}).encode("utf-8")
    last_err: Exception | None = None
    for url in OVERPASS_URLS:
        for attempt in range(1, 3):
            try:
                print(f"[OSM] Querying {url} for {route_id} (attempt {attempt})...", flush=True)
                req = urllib.request.Request(
                    url,
                    data=body,
                    headers={"User-Agent": "HikeMaker3D/1.0", "Content-Type": "application/x-www-form-urlencoded"},
                )
                with urllib.request.urlopen(req, timeout=75) as resp:
                    raw = resp.read()
                data = json.loads(raw.decode("utf-8"))
                if data.get("elements"):
                    cache_path.write_bytes(raw)
                    print(f"[OSM] Fetched {len(data['elements'])} elements", flush=True)
                    return data
            except Exception as exc:
                last_err = exc
                time.sleep(2.5 * attempt)
    raise RuntimeError(f"Overpass API failed for {route_id}: {last_err}")


def chain_ways(way_node_lists: list[list[int]]) -> list[list[int]]:
    remaining = [list(w) for w in way_node_lists if len(w) >= 2]
    chains: list[list[int]] = []
    while remaining:
        chain = remaining.pop(0)
        changed = True
        while changed:
            changed = False
            for i, w in enumerate(remaining):
                if w[0] == chain[-1]:
                    chain.extend(w[1:])
                    remaining.pop(i)
                    changed = True
                    break
                elif w[-1] == chain[-1]:
                    chain.extend(reversed(w[:-1]))
                    remaining.pop(i)
                    changed = True
                    break
                elif w[-1] == chain[0]:
                    chain = w[:-1] + chain
                    remaining.pop(i)
                    changed = True
                    break
                elif w[0] == chain[0]:
                    chain = list(reversed(w[1:])) + chain
                    remaining.pop(i)
                    changed = True
                    break
        chains.append(chain)
    return chains


def resample_polyline(pts: list[tuple[float, float]], target_step: float = 10.0) -> list[list[float]]:
    if len(pts) < 2:
        return []
    out: list[tuple[float, float]] = [pts[0]]
    acc = 0.0
    for i in range(1, len(pts)):
        x0, z0 = pts[i - 1]
        x1, z1 = pts[i]
        d = math.hypot(x1 - x0, z1 - z0)
        if d < 0.1:
            continue
        acc += d
        if acc >= target_step or i == len(pts) - 1:
            out.append((x1, z1))
            acc = 0.0
    return [[round(p[0], 2), round(p[1], 2)] for p in out]


def clip_polyline_to_world(pts: list[tuple[float, float]], margin: float = 120.0) -> list[list[tuple[float, float]]]:
    lim = HALF_WORLD - margin
    segs: list[list[tuple[float, float]]] = []
    cur: list[tuple[float, float]] = []
    for x, z in pts:
        if abs(x) <= lim and abs(z) <= lim:
            cur.append((x, z))
        else:
            if len(cur) >= 2:
                segs.append(cur)
            cur = []
    if len(cur) >= 2:
        segs.append(cur)
    return segs


def point_in_poly(x: float, z: float, poly: list[tuple[float, float]]) -> bool:
    inside = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, zi = poly[i]
        xj, zj = poly[j]
        if ((zi > z) != (zj > z)) and (x < (xj - xi) * (z - zi) / ((zj - zi) or 1e-12) + xi):
            inside = not inside
        j = i
    return inside


def parse_kst_color(tags: dict[str, str]) -> str:
    osmc = tags.get("osmc:symbol", "").lower()
    colour = tags.get("colour", "").lower()
    for c in ("green", "red", "blue", "yellow"):
        if osmc.startswith(c + ":") or colour == c:
            return c
    nl = tags.get("name", "").lower()
    if "zelen" in nl:
        return "green"
    if "červen" in nl or "magistr" in nl:
        return "red"
    if "žlt" in nl:
        return "yellow"
    if "modr" in nl:
        return "blue"
    return "green"


# Hiking relations with no usable name or description in OSM, named after the places at their ends
ROUTE_NAMES = {
    3200639: "Veľká Lomnická veža – Lomnické sedlo",
    3974783: "Poľský hrebeň – Východná Vysoká",
    5442267: "Odbočka k Dlhému vodopádu",
    14599517: "Hrebienok – Rázcestie pod Slavkovským štítom",
}
COLOR_NAMES = {"red": "Červená značka", "blue": "Modrá značka", "green": "Zelená značka", "yellow": "Žltá značka"}


def route_display_name(rid: int, tags: dict[str, str], color: str) -> str:
    """Route name shown to the player. Most KST relations carry only a 'start - end' description."""
    name = ROUTE_NAMES.get(rid) or tags.get("name") or tags.get("description") or COLOR_NAMES[color]
    return name.replace(" - ", " – ")


def simplify_poly(pts: list[tuple[float, float]], min_dist: float = 4.0) -> list[tuple[float, float]]:
    if len(pts) <= 6:
        return pts
    out = [pts[0]]
    for p in pts[1:-1]:
        if math.hypot(p[0] - out[-1][0], p[1] - out[-1][1]) >= min_dist:
            out.append(p)
    if math.hypot(pts[-1][0] - out[-1][0], pts[-1][1] - out[-1][1]) >= 1.5:
        out.append(pts[-1])
    return out


def find_fall_line(asl: array.array, wx: float, wz: float, half_len: float = 14.0) -> tuple[list[float], list[float]]:
    """Steepest straight line through a waterfall node, as [x, y, z] ground points: (top, bottom)."""

    def ground(x: float, z: float) -> list[float]:
        return [round(x, 2), round(sample_dem(asl, x, z) - ELEVATION_OFFSET_M, 2), round(z, 2)]

    lines = []
    for deg in range(0, 360, 10):
        dx = math.cos(math.radians(deg)) * half_len
        dz = math.sin(math.radians(deg)) * half_len
        lines.append((ground(wx - dx, wz - dz), ground(wx + dx, wz + dz)))
    return max(lines, key=lambda ln: ln[0][1] - ln[1][1])


def extract_features(route_id: str, cfg: dict[str, Any], osm: dict[str, Any], asl: array.array) -> dict[str, Any]:
    e0 = float(cfg["e0"])
    n0 = float(cfg["n0"])

    def ll2w(lat: float, lon: float) -> tuple[float, float]:
        e, n = latlon_to_utm34n(lat, lon)
        return e - e0, -(n - n0)

    nodes: dict[int, tuple[float, float, dict[str, str]]] = {}
    ways: dict[int, dict[str, Any]] = {}
    rels: list[dict[str, Any]] = []
    for el in osm.get("elements", []):
        t = el.get("type")
        if t == "node":
            # Overpass lists tagged nodes again without tags when a way uses them; keep the tagged copy
            if el["id"] not in nodes or el.get("tags"):
                nodes[el["id"]] = (el["lat"], el["lon"], el.get("tags", {}))
        elif t == "way":
            ways[el["id"]] = el
        elif t == "relation":
            rels.append(el)

    def node_world(nid: int) -> tuple[float, float] | None:
        nd = nodes.get(nid)
        return None if nd is None else ll2w(nd[0], nd[1])

    # 1. Hiking route relations
    trails: list[dict[str, Any]] = []
    chains_by_color: dict[str, list[list[tuple[float, float]]]] = {"red": [], "green": [], "yellow": [], "blue": []}
    for rel in rels:
        tags = rel.get("tags", {})
        if tags.get("route") != "hiking":
            continue
        rid = rel["id"]
        color = parse_kst_color(tags)
        name = route_display_name(rid, tags, color)
        member_ways = [ways[m["ref"]].get("nodes", []) for m in rel.get("members", []) if m.get("type") == "way" and m.get("ref") in ways and len(ways[m["ref"]].get("nodes", [])) >= 2]
        if not member_ways:
            continue
        for c_idx, ch in enumerate(chain_ways(member_ways)):
            wpts = [p for nid in ch if (p := node_world(nid)) is not None]
            for s_idx, seg in enumerate(clip_polyline_to_world(wpts)):
                resamp = resample_polyline(seg, 11.0)
                if len(resamp) < 3:
                    continue
                trails.append({"id": f"kst_{rid}_{c_idx}_{s_idx}", "name": name, "color": color, "surface": "dirt", "points": resamp})
                chains_by_color.setdefault(color, []).append(seg)

    # 2. Asphalt service roads within world center
    road_ways = []
    for w in ways.values():
        wt = w.get("tags", {})
        hw = wt.get("highway", "")
        if hw in ("service", "track", "unclassified"):
            name_l = wt.get("name", "").lower()
            surf = wt.get("surface", "").lower()
            if surf in ("asphalt", "paved") or hw == "service" or "sliezsk" in name_l or "hrebien" in name_l:
                nds = w.get("nodes", [])
                if len(nds) >= 2:
                    wpts = [p for nid in nds if (p := node_world(nid)) is not None]
                    if wpts and any(abs(p[0]) < 2600 and abs(p[1]) < 3100 for p in wpts):
                        road_ways.append(nds)
    for r_idx, ch in enumerate(chain_ways(road_ways)):
        wpts = [p for nid in ch if (p := node_world(nid)) is not None]
        if len(wpts) < 4:
            continue
        tot_len = sum(math.hypot(wpts[i][0] - wpts[i - 1][0], wpts[i][1] - wpts[i - 1][1]) for i in range(1, len(wpts)))
        if tot_len < 120.0:
            continue
        for s_idx, seg in enumerate(clip_polyline_to_world(wpts)):
            resamp = resample_polyline(seg, 12.0)
            if len(resamp) >= 3:
                trails.append({"id": f"road_{r_idx}_{s_idx}", "name": "Horská cesta", "color": "asphalt", "surface": "asphalt", "points": resamp})

    # Precompute raw landmark coords
    lm_coords: dict[str, tuple[float, float]] = {k: ll2w(sp["lat"], sp["lon"]) for k, sp in cfg["landmarks"].items()}

    # 3. Water bodies (tarns) + gentle bathymetry carve
    anchor_pts = [lm_coords[a] for a in cfg["tarn_anchors"] if a in lm_coords]
    max_tarn_d = float(cfg.get("tarn_max_dist", 1000.0))
    kws = cfg.get("tarn_keywords", ())
    excl = cfg.get("tarn_exclude_name_far")
    water_bodies: list[dict[str, Any]] = []
    for wid, w in ways.items():
        wt = w.get("tags", {})
        if wt.get("natural") != "water":
            continue
        nds = w.get("nodes", [])
        if len(nds) < 4:
            continue
        if nds[0] == nds[-1]:
            nds = nds[:-1]
        poly = [p for nid in nds if (p := node_world(nid)) is not None]
        if len(poly) < 4:
            continue
        cx = sum(p[0] for p in poly) / len(poly)
        cz = sum(p[1] for p in poly) / len(poly)
        if abs(cx) > PLAY_LIMIT - 160 or abs(cz) > PLAY_LIMIT - 160:
            continue
        wname = wt.get("name", "")
        nl = wname.lower()
        min_ad = min((math.hypot(cx - ax, cz - az) for ax, az in anchor_pts), default=9999.0)
        if min_ad > max_tarn_d and not any(k in nl for k in kws):
            continue
        if excl is not None:
            ex_kw, ex_anchor, ex_dist = excl
            ex_x, ex_z = lm_coords[ex_anchor]
            if ex_kw in nl and math.hypot(cx - ex_x, cz - ex_z) > ex_dist:
                continue
        rad = max(math.hypot(p[0] - cx, p[1] - cz) for p in poly)
        if rad < 10.0:
            continue
        poly_s = simplify_poly(poly, 4.0)
        rim_hs = sorted(sample_dem(asl, p[0], p[1]) for p in poly_s)
        wy_ellip = rim_hs[len(rim_hs) // 3]
        wy_asl = wy_ellip - GEOID_CORRECTION_M
        water_bodies.append(
            {
                "id": f"tarn_{wid}",
                "name": wname or f"Pleso {len(water_bodies) + 1}",
                "center": [round(cx, 2), round(cz, 2)],
                "radius": round(rad, 2),
                "water_y": round(wy_ellip - ELEVATION_OFFSET_M, 2),
                "elev_asl": round(wy_asl, 1),
                "polygon": [[round(p[0], 2), round(p[1], 2)] for p in poly_s],
            }
        )
    water_bodies.sort(key=lambda wb: wb["radius"], reverse=True)
    max_tarns = int(cfg.get("max_tarns", 6))
    water_bodies = water_bodies[:max_tarns]
    print(f"[OSM] Tarns ({len(water_bodies)}): {[(w['name'], w['elev_asl'], w['radius']) for w in water_bodies]}", flush=True)

    carved_px = 0
    for wb in water_bodies:
        poly = [(p[0], p[1]) for p in wb["polygon"]]
        cx, cz = wb["center"]
        rad = wb["radius"]
        wy_ellip = wb["elev_asl"] + GEOID_CORRECTION_M
        max_depth = min(4.2, max(1.6, rad * 0.045))
        ox0 = max(0, int(math.floor((cx - rad - 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        ox1 = min(DEM_SIZE - 1, int(math.ceil((cx + rad + 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        oz0 = max(0, int(math.floor((cz - rad - 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        oz1 = min(DEM_SIZE - 1, int(math.ceil((cz + rad + 8.0 + HALF_WORLD) / VERTEX_SPACING)))
        edges = list(zip(poly, poly[1:] + poly[:1]))
        for oz in range(oz0, oz1 + 1):
            wz = -HALF_WORLD + oz * VERTEX_SPACING
            ro = oz * DEM_SIZE
            for ox in range(ox0, ox1 + 1):
                wx = -HALF_WORLD + ox * VERTEX_SPACING
                if not point_in_poly(wx, wz, poly):
                    continue
                min_d = 9999.0
                for (ax, az), (bx, bz) in edges:
                    vx, vz = bx - ax, bz - az
                    l2 = vx * vx + vz * vz
                    t = 0.0 if l2 < 1e-6 else max(0.0, min(1.0, ((wx - ax) * vx + (wz - az) * vz) / l2))
                    d = math.hypot(wx - (ax + vx * t), wz - (az + vz * t))
                    if d < min_d:
                        min_d = d
                depth_t = min(1.0, min_d / max(6.0, rad * 0.35))
                target_h = wy_ellip - max_depth * (depth_t * depth_t * (3.0 - 2.0 * depth_t)) - 0.35
                if target_h < asl[ro + ox]:
                    asl[ro + ox] = target_h
                    carved_px += 1
    print(f"[DEM] Carved {carved_px} bathymetry pixels inside {len(water_bodies)} tarns", flush=True)

    # 4. Waterfalls
    waterfalls = []
    for wfs in cfg.get("waterfalls", []):
        node = next((nd for nd in nodes.values() if nd[2].get("waterway") == "waterfall" and wfs["osm_substr"] in nd[2].get("name", "").lower()), None)
        if node is None:
            print(f"[OSM] WARNING: waterfall '{wfs['name']}' not found, skipping it", flush=True)
            continue
        top, bottom = find_fall_line(asl, *ll2w(node[0], node[1]))
        waterfalls.append({"id": wfs["id"], "name": wfs["name"], "top": top, "bottom": bottom, "width": float(wfs.get("width", 9.0))})
        print(f"[DEM] {wfs['name']}: drop {top[1] - bottom[1]:.1f} m", flush=True)

    # 5. Ferrata / iron chains extracted from matching KST color chain
    ferratas = []
    for fs in cfg.get("ferrata_specs", []):
        ax, az = lm_coords[fs["anchor"]]
        best_pts: list[list[float]] = []
        for seg in chains_by_color.get(fs["color"], []):
            cand: list[list[float]] = []
            for px, pz in seg:
                h_asl = sample_dem(asl, px, pz) - GEOID_CORRECTION_M
                if fs["elev_min"] <= h_asl <= fs["elev_max"] and math.hypot(px - ax, pz - az) < fs["max_dist"]:
                    cand.append([round(px, 2), round(pz, 2)])
            if len(cand) > len(best_pts):
                best_pts = cand
        if len(best_pts) >= 2:
            if sample_dem(asl, best_pts[0][0], best_pts[0][1]) > sample_dem(asl, best_pts[-1][0], best_pts[-1][1]):
                best_pts.reverse()
            spaced = resample_polyline([(p[0], p[1]) for p in best_pts], 8.0)
            if len(spaced) >= 3:
                ferratas.append({"id": fs["id"], "name": fs["name"], "grade": fs["grade"], "style": fs["style"], "summit_cross": False, "points": spaced})
        if not any(f["id"] == fs["id"] for f in ferratas):
            ferratas.append(
                {
                    "id": fs["id"],
                    "name": fs["name"],
                    "grade": fs["grade"],
                    "style": fs["style"],
                    "summit_cross": False,
                    "points": [
                        [round(ax + 38.0, 2), round(az + 95.0, 2)],
                        [round(ax + 24.0, 2), round(az + 60.0, 2)],
                        [round(ax + 10.0, 2), round(az + 28.0, 2)],
                        [round(ax, 2), round(az, 2)],
                    ],
                }
            )

    # 6. Snap requested landmarks onto actual trail color vertices
    for key, spec in cfg["landmarks"].items():
        scol = spec.get("snap_color")
        sbox = spec.get("snap_box")
        srad = spec.get("snap_radius")
        if scol and srad is not None:
            tx, tz = lm_coords[key]
            r_lim = float(srad)
            cands = [p for t in trails if t["color"] == scol for p in t["points"] if math.hypot(p[0] - tx, p[1] - tz) <= r_lim]
            if cands:
                best = min(cands, key=lambda p: math.hypot(p[0] - tx, p[1] - tz))
                lm_coords[key] = (best[0], best[1])
        elif scol and sbox:
            xlo, xhi, zlo, zhi = sbox
            cands = [p for t in trails if t["color"] == scol for p in t["points"] if xlo <= p[0] <= xhi and zlo <= p[1] <= zhi]
            if cands:
                tx, tz = lm_coords[key]
                best = min(cands, key=lambda p: math.hypot(p[0] - tx, p[1] - tz))
                lm_coords[key] = (best[0], best[1])

    landmarks = []
    for key, spec in cfg["landmarks"].items():
        lx, lz = lm_coords[key]
        look_x, look_z = lm_coords[spec["look_key"]]
        h_asl = sample_dem(asl, lx, lz) - GEOID_CORRECTION_M
        landmarks.append(
            {
                "id": key,
                "name": spec["name"],
                "subtitle": spec["subtitle"],
                "category": spec["category"],
                "x": round(lx, 2),
                "z": round(lz, 2),
                "elev_asl": round(h_asl, 1),
                "ele_ref": spec["ele_ref"],
                "look_at": [round(look_x, 2), round(look_z, 2)],
            }
        )

    # 7. Buildings
    buildings = []
    for bs in cfg.get("buildings", []):
        # A landmark may be a guidepost on the trail; "lat"/"lon"/"yaw" give the building its own place
        bx, bz = ll2w(bs["lat"], bs["lon"]) if "lat" in bs else lm_coords[bs["anchor"]]
        if "yaw" in bs:
            yaw = bs["yaw"]
        else:
            fx, fz = lm_coords[bs["face"]]
            yaw = math.atan2(fx - bx, fz - bz)
        entry: dict[str, Any] = {
            "type": bs["type"],
            "name": bs["name"],
            "x": round(bx, 2),
            "z": round(bz, 2),
            "yaw": round(yaw, 4),
        }
        if "style" in bs:
            entry["style"] = bs["style"]
        if "elev" in bs:
            entry["elev"] = bs["elev"]
        buildings.append(entry)

    # 8. Curated Slovak KST directional signposts
    signposts = []
    for sp in cfg.get("signposts", []):
        sx, sz = lm_coords[sp["anchor"]]
        ox, oz = sp.get("offset", [8.0, 8.0])
        sx += float(ox)
        sz += float(oz)
        arrows = []
        for ar in sp.get("arrows", []):
            tx, tz = lm_coords[ar["target"]]
            arrows.append(
                {
                    "text": ar["text"],
                    "color": ar["color"],
                    "target": [round(tx, 2), round(tz, 2)],
                }
            )
        signposts.append(
            {
                "title": sp.get("title", ""),
                "x": round(sx, 2),
                "z": round(sz, 2),
                "yaw": 0.25,
                "arrows": arrows,
            }
        )

    # 9. Guideposts (kept empty list if curated signposts cover junctions)
    return {
        "trails": trails,
        "ferratas": ferratas,
        "water_bodies": water_bodies,
        "waterfalls": waterfalls,
        "streams": [],
        "landmarks": landmarks,
        "guideposts": [],
        "signposts": signposts,
        "buildings": buildings,
    }


def build_route(route_id: str) -> int:
    global VERTEX_SPACING, WORLD_SIZE, HALF_WORLD, PLAY_LIMIT, TILES_PER_AXIS
    cfg = ROUTES[route_id]
    VERTEX_SPACING = float(cfg.get("vertex_spacing", 3.5))
    TILES_PER_AXIS = int(cfg.get("tiles_per_axis", 7))
    WORLD_SIZE = DEM_SIZE * VERTEX_SPACING
    HALF_WORLD = WORLD_SIZE * 0.5
    PLAY_LIMIT = float(cfg.get("play_limit", HALF_WORLD - 164.0))
    e0 = float(cfg["e0"])
    n0 = float(cfg["n0"])
    print(f"=== Building High Tatras route: {route_id} ({cfg['region_name']}) | {WORLD_SIZE:.0f}x{WORLD_SIZE:.0f}m @ {VERTEX_SPACING:.1f}m ===", flush=True)

    asl, real_min, real_max = build_dem(e0, n0, bool(cfg.get("legacy_tile_cache", False)))
    osm = fetch_overpass(route_id, cfg["bbox"])
    feat = extract_features(route_id, cfg, osm, asl)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    out_r32 = OUT_DIR / f"{route_id}_dem_2048.r32"
    out_json = OUT_DIR / f"{route_id}_real.json"

    world_y = array.array("f", (v - ELEVATION_OFFSET_M for v in asl))
    if sys.byteorder != "little":
        world_y.byteswap()
    out_r32.write_bytes(world_y.tobytes())

    payload = {
        "meta": {
            "route_id": route_id,
            "region_name": cfg["region_name"],
            "default_spawn": cfg["default_spawn"],
            "source_dem": "ÚGKK SR DMR 5.0 (CC BY 4.0)",
            "source_osm": "OpenStreetMap contributors (ODbL)",
            "crs": "EPSG:3046",
            "dem_size": DEM_SIZE,
            "vertex_spacing": VERTEX_SPACING,
            "world_size": WORLD_SIZE,
            "half_world": HALF_WORLD,
            "play_limit": PLAY_LIMIT,
            "elevation_offset_m": ORTHO_BASE_M,
            "e0": e0,
            "n0": n0,
            "real_min_m": round(real_min - GEOID_CORRECTION_M, 1),
            "real_max_m": round(real_max - GEOID_CORRECTION_M, 1),
        },
        **feat,
    }
    out_json.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    print(f"\n=== SANITY CHECK ({route_id}) ===")
    for lm in feat["landmarks"]:
        diff = lm["elev_asl"] - lm["ele_ref"]
        print(f"  {lm['id']:18s} x={lm['x']:8.1f} z={lm['z']:8.1f}  dem={lm['elev_asl']:6.1f}m  ref={lm['ele_ref']:4d}m  (delta={diff:+.1f}m)")
    print(
        f"Wrote {out_r32.name} ({out_r32.stat().st_size:,} bytes) & {out_json.name} ({out_json.stat().st_size:,} bytes) | "
        f"Trails={len(feat['trails'])} Ferratas={len(feat['ferratas'])} Tarns={len(feat['water_bodies'])} Signposts={len(feat['signposts'])}"
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--route", choices=sorted(ROUTES.keys()), default="velicka")
    args = ap.parse_args(argv)
    return build_route(args.route)


if __name__ == "__main__":
    raise SystemExit(main())
