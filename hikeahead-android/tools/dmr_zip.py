"""Pieces of the digital terrain model of Slovakia, read from the national ZIP of 183 GB without downloading it all.

ÚGKK SR, DMR 5.0 (LiDAR), CC BY 4.0, EPSG:3046, heights above the ellipsoid. The ZIP holds one TIFF of 1 m and its overviews of 2, 4, 8 ... m.
An overview consists of tiles of 128 x 128 heights, each of them a zlib stream, and the whole file is deflated once more. A deflate stream
can be read only from its start, but here every bit position in the middle can be tried until one decodes: the data are hard to compress,
so they hardly refer to what came before. The checksum of each tile then tells whether its bytes are right.
"""

from __future__ import annotations

import array
import bisect
import collections
import struct
import sys
import time
import urllib.request
import zipfile
import zlib
from pathlib import Path

URL = "https://opendata.skgeodesy.sk/static/INSPIRE/Elevation/DTM5_0_etrs89-tm34_h.zip"
MEMBER = "dtm5_0/dmr5_etrs89.tif.ovr"
WEST, NORTH = 191148.0, 5497220.0  # corner of the whole raster, from dmr5_etrs89.tfw
SIDE = 128
TILE_BYTES = SIDE * SIDE * 4


def get(first: int, count: int) -> bytes:
    for attempt in range(5):
        try:
            req = urllib.request.Request(URL, headers={"User-Agent": "trail-map-builder/1.0", "Range": f"bytes={first}-{first + count - 1}"})
            with urllib.request.urlopen(req, timeout=60) as resp:
                data = resp.read()
            if resp.status == 206 and len(data) == count:
                return data
            raise ValueError(f"status {resp.status}, {len(data)} bytes")
        except Exception as exc:
            error = exc
            time.sleep(2.0 * (attempt + 1))
    raise RuntimeError(f"{URL}: {error}")


class _Remote:
    """Just enough of a file for zipfile to read the list of contents."""

    def __init__(self) -> None:
        with urllib.request.urlopen(urllib.request.Request(URL, method="HEAD", headers={"User-Agent": "trail-map-builder/1.0"}), timeout=60) as resp:
            self.size = int(resp.headers["Content-Length"])
        self.pos = 0

    def seekable(self) -> bool:
        return True

    def tell(self) -> int:
        return self.pos

    def seek(self, offset: int, whence: int = 0) -> int:
        self.pos = offset + (0, self.pos, self.size)[whence]
        return self.pos

    def read(self, count: int = -1) -> bytes:
        count = self.size - self.pos if count < 0 else min(count, self.size - self.pos)
        data = get(self.pos, count) if count else b""
        self.pos += count
        return data


def synchronize(data: bytes, need: int) -> bytes:
    """Decodes a piece from the middle of a deflate stream; the first bytes may be wrong. Empty when nothing fits."""
    number = int.from_bytes(data, "little")
    turned = [(number >> k).to_bytes(len(data), "little") for k in range(8)]
    blank = bytes(32768)
    for at in range(min(len(data) - 70000, 400000)):
        for bit in range(8):
            head = turned[bit][at] | turned[bit][at + 1] << 8
            kind = head >> 1 & 3
            if kind == 2:
                if head >> 3 & 31 > 29 or head >> 8 & 31 > 29:
                    continue
            elif kind == 0:
                skip = at + (bit + 3 + 7) // 8
                if data[skip] ^ data[skip + 2] != 255 or data[skip + 1] ^ data[skip + 3] != 255:
                    continue
            else:
                continue
            inflate = zlib.decompressobj(-15, blank)
            try:
                if len(inflate.decompress(turned[bit][at : at + 65536])) < 50000:
                    continue
                inflate = zlib.decompressobj(-15, blank)
                out = inflate.decompress(turned[bit][at:])
            except zlib.error:
                continue
            if len(out) >= need:
                return out
    return b""


class Overview:
    """One overview of the raster; level 1 has a height every 4 metres."""

    def __init__(self, level: int, cache: Path) -> None:
        self.step = 2.0 * 2**level
        self.cache = cache
        cache.mkdir(parents=True, exist_ok=True)
        index = cache / f"dmr5_overview_{level}.bin"
        if not index.exists():
            index.write_bytes(self._index(level))
        raw = index.read_bytes()
        self.data, self.packed, self.length, self.width, self.height, count = struct.unpack_from("<6Q", raw)
        self.offsets, self.sizes = array.array("Q"), array.array("I")
        self.offsets.frombytes(raw[48 : 48 + 8 * count])
        self.sizes.frombytes(raw[48 + 8 * count :])
        self.across = (self.width + SIDE - 1) // SIDE
        self.down = (self.height + SIDE - 1) // SIDE
        # Places where both the position in the ZIP and in the file inside are known
        self.known = [(0, 0), (self.length, self.packed)]
        self._places: dict[tuple[int, int], int] | None = None

    @property
    def places(self) -> dict[tuple[int, int], int]:
        """Tiles by their size and the size of the next one, only where that is unique; tiles without data are all alike."""
        if self._places is None:
            pairs = list(zip(self.sizes, self.sizes[1:]))
            count = collections.Counter(pairs)
            self._places = {pair: i for i, pair in enumerate(pairs) if count[pair] == 1}
        return self._places

    def _index(self, level: int) -> bytes:
        info = zipfile.ZipFile(_Remote()).getinfo(MEMBER)
        name, extra = struct.unpack("<HH", get(info.header_offset + 26, 4))
        start = info.header_offset + 30 + name + extra
        inflate, head, at = zlib.decompressobj(-15), bytearray(), start

        def upto(end: int) -> None:
            nonlocal at
            while len(head) < end:
                head.extend(inflate.decompress(get(at, 2_000_000)))
                at += 2_000_000

        upto(16)
        ifd = struct.unpack_from("<Q", head, 8)[0]
        for k in range(level + 1):
            upto(ifd + 1000)
            n = struct.unpack_from("<Q", head, ifd)[0]
            tags = {}
            for i in range(n):
                tag, kind, count = struct.unpack_from("<HHQ", head, ifd + 8 + 20 * i)
                size = {3: 2, 4: 4, 16: 8}.get(kind, 8)  # more than 8 bytes stand elsewhere, the entry has their position
                tags[tag] = (count, struct.unpack_from({2: "<H", 4: "<I"}.get(size if size * count <= 8 else 8, "<Q"), head, ifd + 20 + 20 * i)[0])
            if k < level:
                ifd = struct.unpack_from("<Q", head, ifd + 8 + 20 * n)[0]
        if (tags[259][1], tags[322][1], tags[323][1], tags[258][1]) != (8, SIDE, SIDE, 32):
            raise RuntimeError("the overview is stored in another way than expected")
        (count, at_offsets), (_, at_sizes) = tags[324], tags[325]
        upto(max(at_offsets + 8 * count, at_sizes + 4 * count))
        return struct.pack("<6Q", start, info.compress_size, info.file_size, tags[256][1], tags[257][1], count) + head[at_offsets : at_offsets + 8 * count] + head[at_sizes : at_sizes + 4 * count]

    def guess(self, offset: int) -> int:
        """Where in the packed stream a byte of the file should be, from the known places around."""
        i = min(len(self.known) - 1, max(1, bisect.bisect(self.known, (offset, 0))))
        (u0, c0), (u1, c1) = self.known[i - 1], self.known[i]
        return int(c0 + (offset - u0) * (c1 - c0) / (u1 - u0))

    def locate(self, out: bytes) -> int | None:
        """Position in the file of the first byte of a decoded piece, found by the sizes of two tiles that follow each other."""
        at = 40000
        while True:
            at = out.find(b"\x78", at)
            if at < 0 or at > len(out) - 2 * TILE_BYTES:
                return None
            pair, end = [], at
            for _ in range(2):
                inflate = zlib.decompressobj()
                try:
                    tile = inflate.decompress(out[end : end + 2 * TILE_BYTES])
                except zlib.error:
                    break
                if not inflate.eof or len(tile) != TILE_BYTES:
                    break
                size = len(out[end : end + 2 * TILE_BYTES]) - len(inflate.unused_data)
                pair.append(size)
                end += size
            if len(pair) == 2 and tuple(pair) in self.places:
                return self.offsets[self.places[tuple(pair)]] - at
            at += 1

    def row(self, r: int, c0: int, c1: int) -> bytes:
        """The packed tiles c0 to c1 of a row of tiles, one after another."""
        first, last = r * self.across + c0, r * self.across + c1
        begin, end = self.offsets[first], self.offsets[last] + self.sizes[last]
        path = self.cache / f"dmr5_{self.step:.0f}m_{r}_{c0}_{c1}.bin"
        if path.exists() and path.stat().st_size == end - begin:
            return path.read_bytes()
        before, after = 400_000, 200_000
        for _ in range(12):
            at = max(0, self.guess(begin) - before)
            out = synchronize(get(self.data + at, self.guess(end) + after - at), 200_000)
            place = self.locate(out) if out else None
            if place is None:
                before += 300_000
                continue
            # The end of the piece is known exactly enough to guess the next ones well
            bisect.insort(self.known, (place, at))
            lead, tail = begin - place, place + len(out) - end
            if lead < 100_000:
                before += 200_000 - lead
            elif tail < 0:
                after += 200_000 - tail
            else:
                part = out[lead : lead + end - begin]
                if self.check(part, first, last):
                    path.with_suffix(".tmp").write_bytes(part)
                    path.with_suffix(".tmp").replace(path)
                    return part
                before += 250_000
        raise RuntimeError(f"row {r} of the overview cannot be read")

    def check(self, part: bytes, first: int, last: int) -> bool:
        begin = self.offsets[first]
        try:
            return all(len(zlib.decompress(part[self.offsets[i] - begin : self.offsets[i] - begin + self.sizes[i]])) == TILE_BYTES for i in range(first, last + 1))
        except zlib.error:
            return False

    def band(self, r: int, c0: int, c1: int) -> list[array.array]:
        """The heights of a row of tiles as 128 lines, 3.4e38 where the country has none."""
        part, first = self.row(r, c0, c1), r * self.across + c0
        begin, lines = self.offsets[first], [array.array("f") for _ in range(SIDE)]
        for i in range(first, first + c1 - c0 + 1):
            at = self.offsets[i] - begin
            tile = zlib.decompress(part[at : at + self.sizes[i]])
            for k, line in enumerate(lines):
                line.frombytes(tile[k * SIDE * 4 : (k + 1) * SIDE * 4])
        if sys.byteorder != "little":
            for line in lines:
                line.byteswap()
        return lines
