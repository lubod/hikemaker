#!/usr/bin/env python3
"""Builds app/src/main/assets/facts.tsv: what there is to know about the places of places.tsv, from the Slovak Wikipedia,
app/src/main/assets/sights.tsv: caves, castles, tarns… which only Wikipedia knows, in the format of places.tsv,
and app/src/main/assets/facts_en.tsv: the same stories from the English Wikipedia, where it has them (about one in nine).

The other ones are in app/src/main/assets/facts_translated.tsv: facts.tsv in English, translated by Claude in January 2027. This script only
says which stories are missing there, or are there but no longer in facts.tsv; they have to be translated and removed by hand.

Usage: build_facts.py [--english] (after build_places.py); with --english only the English stories, from the finished facts.tsv

Wikidata tells which articles lie where. The articles come from the dump of the whole Slovak Wikipedia (370 MB), because its API is not
meant for thousands of texts; the few hundred English ones are asked from the API, 40 at a time. All are kept in ~/.cache/ahoypeaks. Of every article only the interesting parts are taken (the beginning,
the name, history, views, climbs…), without sentences about districts and cadastres that the map shows better.

Lines: title of the article, places it belongs to (category|name|easting|northing, separated by ;), text with paragraphs separated by ¶;
a paragraph may begin with its heading and |.
The texts stay under CC BY-SA 4.0, shortened; the app names the article and leads to it.
"""

from __future__ import annotations

import html
import json
import math
import re
import subprocess
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CACHE = Path.home() / ".cache" / "ahoypeaks"
ASSETS = ROOT / "ahoypeaks-android" / "app" / "src" / "main" / "assets"
DUMP = "https://dumps.wikimedia.org/skwiki/latest/skwiki-latest-pages-articles.xml.bz2"
AGENT = {"User-Agent": "trail-map-builder/1.0"}
BOXES = ((18.5, 48.4, 19.5, 49.75), (19.5, 48.4, 20.3, 49.75), (20.3, 48.4, 21.2, 49.75), (16.15, 47.55, 17.3, 49.25), (17.3, 47.55, 18.75, 49.25))
LONGEST = 1500  # characters of a whole text

sys.path.insert(0, str(ROOT / "ahoypeaks-godot" / "tools"))

import build_places  # noqa: E402
import build_tatry_route as btr  # noqa: E402

# Parts of an article worth telling, in this order
PARTS = (
    (r"zaujímavost|povest|legend|kuriozit", 500),
    (r"názov|pomenovan|etymol|meno", 350),
    (r"dejiny|histór|minulos|výstavb", 800),
    (r"prvovýstup|výstup|horolez|lezeck|alpiniz", 350),
    (r"pamiatk|stavby|architekt", 350),
    (r"prírod|flóra|fauna|rastl|živočí|ochran|geológ|vodný režim|vodopád|jaskyn|lavín", 350),
    (r"výhľad|rozhľad|panorá", 320),
    (r"opis|popis|charakter|polohopis|topograf|rozmery|turisti", 320),
)
# Sentences about the administration and the surroundings that the map shows better
DULL = re.compile(
    r"katastráln|Najbližší(mi|m|e) (sídl|obc)|geomorfologick|v okrese|okresov|okresoch|Banskobystrick\w+ kraj|Prešovsk\w+ kraj|Žilinsk\w+ kraj|Trenčiansk\w+ kraj|Trnavsk\w+ kraj|Košick\w+ kraj|"
    r"^Nachádza sa v [^.]*časti|patrí do (Národného parku|Chránenej krajinnej)|Súradnice|Commons|tabuľk|nasledujúc|Obyvateľstvo|počet obyvateľov|PSČ", re.I)
# The same for the English Wikipedia
ENGLISH_PARTS = (
    (r"legend|myth|trivia|in culture|symbol", 500),
    (r"name|etymology|toponym", 350),
    (r"histor|origin|constru", 800),
    (r"climb|ascent|mountaineer|alpin", 350),
    (r"landmark|monument|sights|architect|attraction|points of interest|culture", 350),
    (r"nature|flora|fauna|wildlife|ecolog|protect|geolog|climate|cave", 350),
    (r"view|panorama", 320),
    (r"descri|character|geograph|topograph|location|touris|hiking|access|recreation", 320),
)
ENGLISH_DULL = re.compile(
    r"population|inhabitants|first mentioned in 19|municipality lies at|covers an area|census|postal|genealog|Roman Catholic Church records|cadastral|ethnic|religio|"
    r"\b(District|Region)\b[^.]*\b(of|in)\b[^.]*Slovakia|Kingdom of Hungary[^.]*until 19|Before the establishment of independent Czechoslovakia|From 1939 to 1945|"
    r"On \d+ \w+ 19(44|45)[^.]*Red Army|once again part of Czechoslovakia|coordinates|twin town|is twinned|see also", re.I)
ENGLISH_GENERIC = re.compile(r"^[^.]{0,120} (is|are) (a|an|the) [^.]{0,60}?(mountain|peak|hill|summit|pass|village|town|municipality)[^.]* (in|of|on|above) [^.]*$")
# Articles about places worth a visit that are not in places.tsv yet
SIGHT = re.compile(
    r"\b(hrad|hrádok|zámok|hradisko|jaskyňa|priepasť|vodopády?|pamätník|pomník|múzeum|tiesňava|roklina|kalvária|mohyla|cintorín|mlyn|štôlňa|pleso|plesá|jazero|skala|skaly|skalky|kameň|kaštieľ|"
    r"kaplnka|observatórium|arborétum|studnička|lanovka|lanová dráha|lesná železnica|skalné okno|mačie diery|kolkáreň|meandre)\b", re.I)
NO_SIGHT = re.compile(r"železničná|trať|ulica|stanica|škola|areál|obec|okres|rieka|tunel|Kostol|K Železnej", re.I)
WATER = re.compile(r"\b(pleso|plesá|jazero|vodopády?)\b", re.I)
# Old spellings of the name year by year: "1773 – Letanowcze." Nobody reads them on a hike
SPELLING = re.compile(r"^(Vývin názv|(Nemeck|Maďarsk|Poľsk)\w+ názov:)|^1\d{3}[\d, –-]*[-–] ?(\([^)]*\) ?|[A-ZÁ-Ž][\w-]*[,/ ]*|seu |[-–] )+\.?$")
# Articles about something else with the same name
OTHER = re.compile(r"\(ulica\)$|^Štrbské Pleso \(Vysoké Tatry\)$")
WEAK = re.compile(r"smeruje|pokračuje|rázsoch|susedn|klesá|oddeľuj|vybieha|hrebe[nň]", re.I)


def plain(text: str) -> str:
    return re.sub(r"[^a-z0-9 ]", "", unicodedata.normalize("NFD", text.lower()).encode("ascii", "ignore").decode()).strip()


def coordinates() -> dict[str, set[tuple[float, float]]]:
    """Articles of the Slovak Wikipedia with their coordinates."""
    found: dict[str, set[tuple[float, float]]] = defaultdict(set)
    for i, (w, s, e, n) in enumerate(BOXES):
        path = CACHE / f"wikidata_facts_{i}.json"
        if not path.exists():
            query = f"""SELECT ?coord ?article WHERE {{
              SERVICE wikibase:box {{ ?item wdt:P625 ?coord . bd:serviceParam wikibase:cornerSouthWest "Point({w} {s})"^^geo:wktLiteral .
                bd:serviceParam wikibase:cornerNorthEast "Point({e} {n})"^^geo:wktLiteral . }}
              ?article schema:about ?item ; schema:isPartOf <https://sk.wikipedia.org/> . }}"""
            body = urllib.parse.urlencode({"query": query, "format": "json"}).encode()
            request = urllib.request.Request("https://query.wikidata.org/sparql", data=body, headers=AGENT | {"Accept": "application/sparql-results+json"})
            raw = urllib.request.urlopen(request, timeout=90).read()
            json.loads(raw)
            CACHE.mkdir(parents=True, exist_ok=True)
            path.write_bytes(raw)
        for b in json.loads(path.read_text(encoding="utf-8"))["results"]["bindings"]:
            title = urllib.parse.unquote(b["article"]["value"].rsplit("/wiki/", 1)[1]).replace("_", " ")
            at = re.match(r"Point\(([-\d.]+) ([-\d.]+)\)", b["coord"]["value"])
            found[title].add((float(at[1]), float(at[2])))
    return found


def match(places: list[list[str]], articles: dict[str, set[tuple[float, float]]]) -> dict[str, list[list[str]]]:
    """Places of every article: the same name not far away, or a part of the name very near."""
    near = defaultdict(list)
    for title, points in articles.items():
        for lon, lat in points if not title.startswith("Železničná") and not OTHER.search(title) else ():
            e, n = btr.latlon_to_utm34n(lat, lon)
            near[(int(e // 2000), int(n // 2000))].append((title, plain(re.sub(r"\(.*", "", title)), e, n))
    found = defaultdict(list)
    for p in places:
        e, n, name = float(p[2]), float(p[3]), plain(p[1])
        best = None
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for title, base, x, y in near[(int(e // 2000) + dx, int(n // 2000) + dy)]:
                    away = math.hypot(x - e, y - n)
                    alike = len(base) > 3 and (re.search(rf"\b{base}\b", name) or re.search(rf"\b{name}\b", base))
                    words = {w for w in base.split() if len(w) > 3}
                    alike = alike or len(words & set(name.split())) >= 2
                    if base == name and away < 1500 or alike and away < 250:
                        beside = bool(re.search(r"rezervácia|pamiatka\)|areál", title))  # an article about the place itself is better
                        best = min(best or (True, True, 1e9, ""), (base != name, beside, away, title))
        if best:
            found[best[3]].append(p)
    return found


def sights(places: list[list[str]], articles: dict[str, set[tuple[float, float]]], known: set[str]) -> dict[str, list[list[str]]]:
    """New places for the articles about sights, as rows of places.tsv."""
    areas = [build_places.Area(m) for m in build_places.MAPS]
    taken = [(float(p[2]), float(p[3])) for p in places if p[0] != "peak"]
    found = {}
    for title, points in sorted(articles.items()):
        if title in known or not SIGHT.search(title) or NO_SIGHT.search(title):
            continue
        lon, lat = sorted(points)[0]
        e, n = btr.latlon_to_utm34n(lat, lon)
        if not any(a.on_map(*a.local(e, n)) for a in areas) or any(math.hypot(x - e, y - n) < 80 for x, y in taken):
            continue
        height = build_places.summit(areas, e, n, False)[2]
        taken.append((e, n))
        name = re.sub(r"\s*\([^)]*\)", "", title)
        found[title] = [["water" if WATER.search(name) else "sight", name, f"{e:.0f}", f"{n:.0f}", f"{height:.0f}", "", "", ""]]
    return found


def dump(wanted: set[str]) -> dict[str, str]:
    """Wikitexts of the wanted articles."""
    path = CACHE / "skwiki-pages-articles.xml.bz2"
    if not path.exists():
        CACHE.mkdir(parents=True, exist_ok=True)
        part = path.with_suffix(".part")
        subprocess.run(["curl", "-fsS", "--retry", "5", "-C", "-", "-A", AGENT["User-Agent"], "-o", str(part), DUMP], check=True)
        part.rename(path)
    texts: dict[str, str] = {}
    lines: list[bytes] = []
    title = None
    with subprocess.Popen(["bzip2", "-dc", str(path)], stdout=subprocess.PIPE) as f:  # twice as fast as the module bz2
        for line in f.stdout:
            if line.startswith(b"  <page>"):
                title, lines = None, []
            elif title is None and line.startswith(b"    <title>"):
                title = html.unescape(line.decode()[11:-9])
            elif title in wanted:
                lines.append(line)
                if line.startswith(b"  </page>"):
                    body = re.search(r"<text[^>]*>(.*)</text>", b"".join(lines).decode(), re.S)
                    texts[title] = html.unescape(body[1]) if body else ""
    return texts


def template(text: str) -> str:
    """What the reader sees instead of a template; empty for boxes and notes."""
    f = [a.strip() for a in text.split("|")]
    name = f[0].lower().replace("\xa0", " ")
    args = [a for a in f[1:] if "=" not in a]
    if name in ("convert", "cvt") and len(args) > 1:
        return f"{args[0]} {args[1]}"
    if name in ("circa", "c.") and args:
        return f"c. {args[0]}"
    if not args:
        return {"--": "–", "·": "·", "mnm": "m n. m.", "m": "m", "km": "km", "ha": "ha"}.get(name, "")
    units = {"mnm": "m n. m.", "m": "m", "km": "km", "ha": "ha", "km2": "km²", "m2": "m²", "m3": "m³", "km²": "km²", "m²": "m²", "m³": "m³"}
    if name in units:
        number = re.sub(r"(?<=\d)\.(?=\d{1,2}$)", ",", args[0])
        return f"{re.sub(r',0+$', '', number)} {units[name]}"
    if name in ("vjz", "v jazyku", "lang", "jazyk"):
        return args[-1]
    if name in ("nowrap", "small", "malé"):
        return args[0]
    return ""


def strip(text: str) -> str:
    """Wikitext to plain text."""
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    text = re.sub(r"<ref[^>/]*/>", "", text)
    text = re.sub(r"<(ref|gallery|math|timeline|imagemap)\b.*?</\1>", "", text, flags=re.S | re.I)
    while True:  # from the innermost one
        text, n = re.subn(r"\{\{([^{}]*)\}\}", lambda m: template(m[1]), text)
        if not n:
            break
    while True:
        text, n = re.subn(r"\{\|(?:(?!\{\||\|\}).)*\|\}", "", text, flags=re.S)
        if not n:
            break
    while True:
        text, n = re.subn(r"\[\[([^\[\]]*)\]\]", lambda m: "" if re.match(r"\s*:?(súbor|file|image|obrázok|kategória|category|[a-z]{2,3}(-[a-z]+)?)\s*:", m[1], re.I) else m[1].split("|")[-1], text)
        if not n:
            break
    text = re.sub(r"\[https?://\S+\s*([^\]]*)\]", r"\1", text)
    text = re.sub(r"<br\s*/?>", " ", text)
    text = re.sub(r"<[^>]+>", "", text)
    text = text.replace("'''", "").replace("''", "").replace("&nbsp;", " ").replace("\xa0", " ").replace("__NOTOC__", "")
    return text


SHORT = r"(?<!\bn)(?<!\bm)(?<!\bsv)(?<!\btzv)(?<!\bnapr)(?<!\br)(?<!\bst)(?<!\bstor)(?<!\bdr)(?<!\bcca)(?<!\bt)(?<!\bj)(?<!\bč)(?<!\bresp)(?<!\btzn)(?<!\bpol)(?<!\bnem)(?<!\bmaď)(?<!\blat)(?<!\b[A-Z])(?<!\d)"


def sentences(text: str) -> list[str]:
    text = " ".join(re.sub(r"\(\s*[,;·–\s]*\)", "", " ".join(text.split())).split())
    text = re.sub(r"\s+([,.;:)])", r"\1", text).replace("..", ".")
    return [s.strip() for s in re.split(SHORT + r"\.\s+(?=[A-ZÁČĎÉÍĽŇÓŠŤÚÝŽ„])|(?<=n\. m)\.\s+(?=[A-ZÁČĎÉÍĽŇÓŠŤÚÝŽ])", text) if s.strip()]


def choose(part: str, most: int, weak: bool, dull: re.Pattern[str]) -> str:
    """Whole sentences up to a length, without the dull ones."""
    kept: list[str] = []
    size = 0
    for paragraph in re.split(r"\n\s*\n|\n(?=[*#:])|\n", part):
        if re.match(r"\s*[|!{}=]", paragraph):
            continue
        for s in sentences(paragraph.strip().lstrip("*#:; ")):
            # Lists of old names and numbers
            if s.count(",") > 7 and len(re.findall(r"\d{4}", s)) > 4:
                continue
            if dull.search(s) or SPELLING.search(s) or weak and WEAK.search(s) or len(s) < 12 or not s[0].isupper() and not s[0].isdigit() and s[0] not in "„\"":
                continue
            s = s.rstrip(".:;, ") + "."
            if size + len(s) > most:
                return " ".join(kept)
            kept.append(s)
            size += len(s) + 1
    return " ".join(kept)


GENERIC = re.compile(r"^[^.]{0,80}(\([^)]*\))?[^.]{0,20} (je|sú) [^.]{0,60}?(vrch|kopec|vrchol|štít|sedlo|obec|veža)[^.]* (v|vo|na|nad|medzi) [^.]*\.?$")


def tell(wikitext: str, kind: str, english: bool = False) -> str:
    """The interesting text of an article, paragraphs separated by ¶; empty when there is nothing that the map does not show."""
    text = strip(wikitext)
    if english:  # what the left out templates leave behind
        text = re.sub(r"\(\s*(?:[,;]\s*|(?:or|also|and|in)\b\s*(?=[,;)]|or\b|in\b))+", "(", re.sub(r",(\s*,)+", ",", text))
        text = re.sub(r"[,;]\s*\)", ")", re.sub(r"\(\s*\)", "", text))
        text = re.sub(r"\(\s+(?:or|also)\s+", "(", text)
    pieces = re.split(r"^(==+)\s*(.*?)\s*==+\s*$", text, flags=re.M)
    parts, dull, generic = (ENGLISH_PARTS, ENGLISH_DULL, ENGLISH_GENERIC) if english else (PARTS, DULL, GENERIC)
    lead = choose(pieces[0], 420, False, dull)
    if english and lead and not sentences(pieces[0])[0].startswith(lead[:12]):
        lead = ""  # the rest of a beginning does not say what it is about
    sections = [(pieces[i + 1], pieces[i + 2]) for i in range(1, len(pieces) - 2, 3)]
    out = [lead] if lead else []
    size = len(lead)
    used: set[int] = set()
    extra = 0
    for pattern, most in parts:
        for i, (head, body) in enumerate(sections):
            if i in used or not re.search(pattern, head, re.I) or size > LONGEST - 120:
                continue
            weak = pattern.startswith(("opis", "výhľad", "descri", "view"))
            got = choose(body, min(most, LONGEST - size), pattern.startswith("opis"), dull)
            used.add(i)
            if len(got) > 40:
                out.append(f"{head.strip().rstrip(':').replace('|', ' ')}|{got}")
                size += len(got)
                extra += len(got) if not weak else len(got) // 2
    # "X is a hill above Y" alone says nothing new
    first = sentences(lead)
    rest = [s for s in first if not generic.match(s + ("" if english else ".")) and not re.match(r"Leží (nad|medzi|približne|v)", s)]
    if kind in ("peak", "pass") and extra < 40 and sum(map(len, rest)) < 60:
        return ""
    if kind == "start" and (size < 80 or english and extra < 60 and sum(map(len, rest)) < 60):
        return ""
    return "¶".join(out)


def english() -> None:
    """The stories of facts.tsv once more, from the English articles about the same things."""
    rows = [line.split("\t") for line in (ASSETS / "facts.tsv").read_text(encoding="utf-8").splitlines()]
    links = {}
    for i, (w, s, e, n) in enumerate(BOXES):
        path = CACHE / f"wikidata_english_{i}.json"
        if not path.exists():
            query = f"""SELECT ?article ?english WHERE {{
              SERVICE wikibase:box {{ ?item wdt:P625 ?coord . bd:serviceParam wikibase:cornerSouthWest "Point({w} {s})"^^geo:wktLiteral .
                bd:serviceParam wikibase:cornerNorthEast "Point({e} {n})"^^geo:wktLiteral . }}
              ?article schema:about ?item ; schema:isPartOf <https://sk.wikipedia.org/> .
              ?english schema:about ?item ; schema:isPartOf <https://en.wikipedia.org/> . }}"""
            path.write_bytes(ask("https://query.wikidata.org/sparql", {"query": query, "format": "json"}))
        for b in json.loads(path.read_text(encoding="utf-8"))["results"]["bindings"]:
            there, here = (urllib.parse.unquote(b[k]["value"].rsplit("/wiki/", 1)[1]).replace("_", " ") for k in ("article", "english"))
            links[there] = here
    kept = CACHE / "enwiki_texts.json"
    texts = json.loads(kept.read_text(encoding="utf-8")) if kept.exists() else {}
    missing = sorted({links[r[0]] for r in rows if r[0] in links} - set(texts))
    for i in range(0, len(missing), 40):
        query = {"action": "query", "format": "json", "formatversion": "2", "prop": "revisions", "rvprop": "content", "rvslots": "main", "maxlag": "5", "titles": "|".join(missing[i:i + 40])}
        for page in json.loads(ask("https://en.wikipedia.org/w/api.php", query))["query"]["pages"]:
            if "revisions" in page:
                texts[page["title"]] = page["revisions"][0]["slots"]["main"]["content"]
        kept.write_text(json.dumps(texts, ensure_ascii=False), encoding="utf-8")
        time.sleep(4)
    out = []
    for title, where, _ in rows:
        text = tell(texts.get(links.get(title, ""), ""), where.split("|")[0], True)
        if text:
            out.append("\t".join((links[title], where, text)))
    (ASSETS / "facts_en.tsv").write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"[FACTS] {len(out)} of {len(rows)} stories also in English")
    told = {line.split("\t")[1] for line in out}
    translated = {tuple(line.split("\t")[:2]) for line in (ASSETS / "facts_translated.tsv").read_text(encoding="utf-8").splitlines()}
    wanted = {(title, where) for title, where, _ in rows if where not in told}
    print("[FACTS] to be translated: " + (", ".join(sorted(title for title, _ in wanted - translated)) or "nothing"))
    print("[FACTS] translated but not needed: " + (", ".join(sorted(title for title, _ in translated - wanted)) or "nothing"))


def ask(url: str, query: dict[str, str]) -> bytes:
    request = urllib.request.Request(url, data=urllib.parse.urlencode(query).encode(), headers=AGENT | {"Accept": "application/json"})
    return urllib.request.urlopen(request, timeout=90).read()


def main() -> int:
    if "--english" in sys.argv[1:]:
        english()
        return 0
    places = [line.split("\t") for line in (ASSETS / "places.tsv").read_text(encoding="utf-8").splitlines()]
    articles = coordinates()
    found = match(places, articles)
    new = sights(places, articles, set(found))
    found.update(new)
    texts = dump(set(found))
    rows = []
    told: Counter[str] = Counter()
    for title in sorted(found):
        kinds = {p[0] for p in found[title]}
        text = tell(texts.get(title, ""), sorted(kinds)[0])
        if not text:
            new.pop(title, None)
            continue
        for p in found[title]:
            told[p[0]] += 1
        rows.append("\t".join((title, ";".join("|".join(p[:4]) for p in found[title]), text)))
    out = ASSETS / "facts.tsv"
    out.write_text("\n".join(rows) + "\n", encoding="utf-8")
    (ASSETS / "sights.tsv").write_text("".join("\t".join(p) + "\n" for rows_of in new.values() for p in rows_of), encoding="utf-8")
    all_kinds = Counter(p[0] for p in places)
    print(f"[FACTS] {len(new)} new places from Wikipedia")
    print(f"[FACTS] {len(rows)} of {len(found)} articles have something to tell, {out.stat().st_size // 1024} KB; " + ", ".join(f"{k} {told[k]} of {all_kinds[k]}" for k in all_kinds))
    english()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
