import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import java.util.zip.CRC32;
import java.util.zip.DataFormatException;
import java.util.zip.Deflater;
import java.util.zip.Inflater;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * Makes the files with detailed heights that the app downloads, one for a mountain range.
 * A file is a ZIP without compression of its own; in it are the tiles dem_X_Z.bin of every area.
 * A tile has 1024 x 1024 heights in steps of 0.1 m. Each is guessed from its western, northern and north-western neighbour
 * (as in JPEG-LS), the differences are written as low and high bytes and packed by deflate. Area.detailed() in Land.kt reads them.
 */
public class PackLand {
    static final int TILE = 1024;
    public static final double STEP = 0.1;

    /** One file of the list packs.json. */
    public record Pack(String range, long bytes, String sha256) {
        public String file() { return range + "-" + sha256.substring(0, 12) + ".zip"; }
        String json() { return "  {\"range\": \"" + range + "\", \"bytes\": " + bytes + ", \"sha256\": \"" + sha256 + "\"}"; }
    }

    /** `steps` has the height step of the tiles of each area folder. */
    public static List<Pack> make(Map<String, List<File>> ranges, Map<File, Double> steps, File out) throws Exception {
        for (File old : out.listFiles() == null ? new File[0] : out.listFiles()) Files.delete(old.toPath());
        out.mkdirs();
        List<Pack> made = new ArrayList<>();
        for (var range : ranges.entrySet()) {
            List<File> tiles = new ArrayList<>();
            for (File area : range.getValue()) {
                File[] found = area.listFiles((d, n) -> n.matches("dem_\\d+_\\d+\\.bin"));
                Arrays.sort(found);
                tiles.addAll(List.of(found));
            }
            byte[][] packed = new byte[tiles.size()][];
            IntStream.range(0, packed.length).parallel().forEach(i -> {
                try {
                    packed[i] = pack(Files.readAllBytes(tiles.get(i).toPath()), steps.get(tiles.get(i).getParentFile()));
                } catch (IOException | DataFormatException e) {
                    throw new IllegalStateException(tiles.get(i).getPath(), e);
                }
            });
            ByteArrayOutputStream all = new ByteArrayOutputStream();
            try (ZipOutputStream zip = new ZipOutputStream(all)) {
                zip.setMethod(ZipOutputStream.STORED);
                for (int i = 0; i < packed.length; i++) {
                    ZipEntry entry = new ZipEntry(tiles.get(i).getParentFile().getName() + "/" + tiles.get(i).getName());
                    CRC32 crc = new CRC32();
                    crc.update(packed[i]);
                    entry.setCrc(crc.getValue());
                    entry.setSize(packed[i].length);
                    entry.setTimeLocal(LocalDateTime.of(2027, 1, 1, 0, 0)); // the same heights make the same file
                    zip.putNextEntry(entry);
                    zip.write(packed[i]);
                }
            }
            byte[] bytes = all.toByteArray();
            Pack pack = new Pack(range.getKey(), bytes.length, HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes)));
            Files.write(new File(out, pack.file()).toPath(), bytes);
            made.add(pack);
        }
        return made;
    }

    public static String json(List<Pack> packs) {
        return packs.stream().map(Pack::json).collect(Collectors.joining(",\n", "[\n", "\n]\n"));
    }

    private static byte[] pack(byte[] tile, double step) throws DataFormatException {
        int count = TILE * TILE;
        byte[] raw = new byte[2 * count];
        Inflater inflater = new Inflater();
        inflater.setInput(tile);
        for (int got = 0; got < raw.length; ) {
            int n = inflater.inflate(raw, got, raw.length - got);
            if (n == 0) throw new DataFormatException("damaged tile");
            got += n;
        }
        inflater.end();
        // Inverse of pack_u16 in ahoypeaks-godot/tools/range_dem.py
        int[] v = new int[count];
        int first = 0;
        for (int row = 0; row < count; row += TILE) {
            int value = first = first + (raw[row] & 0xFF) + (raw[count + row] & 0xFF) * 256 & 0xFFFF;
            v[row] = value;
            for (int i = row + 1; i < row + TILE; i++) v[i] = value = value + (raw[i] & 0xFF) + (raw[count + i] & 0xFF) * 256 & 0xFFFF;
        }
        for (int i = 0; i < count; i++) v[i] = (int) Math.round(v[i] * step / STEP);
        for (int r = 0; r < TILE; r++) for (int c = 0; c < TILE; c++) {
            int i = r * TILE + c;
            int guess;
            if (r == 0) guess = c == 0 ? 0 : v[i - 1];
            else if (c == 0) guess = v[i - TILE];
            else {
                int west = v[i - 1], north = v[i - TILE], corner = v[i - TILE - 1];
                guess = corner >= Math.max(west, north) ? Math.min(west, north) : corner <= Math.min(west, north) ? Math.max(west, north) : west + north - corner;
            }
            int d = v[i] - guess;
            int z = d >= 0 ? 2 * d : -2 * d - 1;
            if (z > 0xFFFF) throw new DataFormatException("a step of " + d + " does not fit");
            raw[i] = (byte) z;
            raw[count + i] = (byte) (z >> 8);
        }
        Deflater deflater = new Deflater(9);
        deflater.setInput(raw);
        deflater.finish();
        ByteArrayOutputStream out = new ByteArrayOutputStream(count);
        byte[] part = new byte[1 << 16];
        while (!deflater.finished()) out.write(part, 0, deflater.deflate(part));
        deflater.end();
        return out.toByteArray();
    }
}
