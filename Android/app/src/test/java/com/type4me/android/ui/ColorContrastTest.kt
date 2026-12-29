package com.type4me.android.ui

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.math.pow
import org.junit.Assert.assertTrue
import org.junit.Test

class ColorContrastTest {
    private val light = colors("values")
    private val themes = mapOf("light" to light, "dark" to light + colors("values-night"))
    private val surfaces = listOf("screen_bg", "card_bg", "card_alt", "control_bg")

    @Test
    fun `text is readable on every surface in light and dark`() {
        val texts = listOf("ink", "ink_secondary", "ink_tertiary", "danger", "success")
        for (text in texts) for (surface in surfaces) assertContrast(text, surface, 4.5)
    }

    @Test
    fun `switch that is on stands out from its thumb and its card`() {
        assertContrast("switch_on", "switch_thumb_on", 3.0)
        assertContrast("switch_on", "card_bg", 3.0)
    }

    @Test
    fun `switch that is off and field edges are visible`() {
        assertContrast("control_outline", "card_bg", 3.0)
        assertContrast("control_outline", "card_alt", 3.0)
    }

    private fun assertContrast(first: String, second: String, minimum: Double) {
        for ((theme, colors) in themes) {
            val a = luminance(colors.getValue(first))
            val b = luminance(colors.getValue(second))
            val contrast = (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
            assertTrue("$first on $second, $theme: $contrast", contrast >= minimum)
        }
    }

    private fun luminance(hex: String): Double {
        fun linear(start: Int): Double {
            val value = hex.substring(start, start + 2).toInt(16) / 255.0
            return if (value <= 0.04045) value / 12.92 else ((value + 0.055) / 1.055).pow(2.4)
        }
        return 0.2126 * linear(1) + 0.7152 * linear(3) + 0.0722 * linear(5)
    }

    private fun colors(folder: String): Map<String, String> {
        val nodes = DocumentBuilderFactory.newInstance().newDocumentBuilder()
            .parse(File("src/main/res/$folder/colors.xml"))
            .getElementsByTagName("color")
        return (0 until nodes.length).associate { index ->
            val node = nodes.item(index)
            node.attributes.getNamedItem("name").nodeValue to node.textContent
        }
    }
}
