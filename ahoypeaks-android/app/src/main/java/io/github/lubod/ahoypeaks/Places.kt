package io.github.lubod.ahoypeaks

import java.text.Normalizer

enum class Kind(val key: String, val symbol: String, val reach: Double, val weight: Double) {
    PEAK("peak", "▲", 75000.0, 1.0),
    HUT("hut", "⌂", 12000.0, 0.75),
    PASS("pass", "◡", 9000.0, 0.45),
    WATER("water", "≈", 9000.0, 0.45),
    SIGHT("sight", "◆", 8000.0, 0.4),
    START("start", "★", 8000.0, 0.35),
}

/** `ground` is the height of the terrain, `written` the one from the map, `alone` the metres to the nearest higher summit. */
open class Place(val kind: Kind, val name: String, val e: Double, val n: Double, val ground: Double, val written: Int?, val alone: Double, val note: String) {
    val height: Int get() = written ?: ground.toInt()
    val plain: String by lazy { plain(name) }
    open val sign: String get() = kind.symbol

    companion object {
        /** Reads places.tsv made by tools/build_places.py and sights.tsv made by tools/build_facts.py. */
        fun read(text: String): List<Place> {
            val kinds = Kind.entries.associateBy { it.key }
            return text.lineSequence().filter { it.isNotEmpty() }.map { line ->
                val f = line.split('\t')
                Place(
                    kinds.getValue(f[0]), f[1], f[2].toDouble(), f[3].toDouble(), f[4].toDouble(), f[5].toIntOrNull(),
                    (f[6].toDoubleOrNull() ?: 0.0) * 1000, f[7],
                )
            }.toList()
        }

        /** Lower case without accents, for searching. */
        fun plain(text: String): String =
            Normalizer.normalize(text.lowercase(), Normalizer.Form.NFD).filter { it.category != CharCategory.NON_SPACING_MARK }.replace('ł', 'l')
    }
}
