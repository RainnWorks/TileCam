package works.rainn.tilecam.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LogicTest {
    @Test fun normalizesServerUrls() {
        assertEquals("http://192.168.1.100:1984", normalizeServerUrl(" 192.168.1.100:1984/ "))
        assertEquals("https://cams.example.com", normalizeServerUrl("https://cams.example.com//"))
        assertEquals("", normalizeServerUrl("   "))
        assertTrue(isUsableServerUrl("http://192.168.96.14:1984"))
        assertFalse(isUsableServerUrl("http://"))
        assertFalse(isUsableServerUrl("ftp://host"))
        assertFalse(isUsableServerUrl(""))
    }

    @Test fun gridColumnsMatchTheAppleApp() {
        val portrait = (1..12).map { tileLayout(it, isLandscape = false).columns }
        val landscape = (1..12).map { tileLayout(it, isLandscape = true).columns }
        assertEquals(listOf(1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3), portrait)
        assertEquals(listOf(1, 2, 2, 2, 3, 3, 3, 3, 3, 4, 4, 4), landscape)
        assertEquals(3, tileLayout(7, false).rows)
        assertEquals(1, tileLayout(0, false).rows)
    }

    @Test fun backoffDoublesAndCaps() {
        assertEquals(listOf(1.0, 2.0, 4.0, 8.0, 16.0, 30.0, 30.0), (1..7).map { backoffSeconds(it) })
        assertEquals(8.0, backoffSeconds(5, cap = 8.0), 0.0)
    }

    @Test fun zoomKeepsThePinchedPointStill() {
        val t = ViewTransform().zoomAndPan(2f, 100f, 50f, 0f, 0f)
        // The content point under (100, 50) is still under it.
        assertEquals(100f, (100f - t.tx) / t.scale * t.scale + t.tx, 0.001f)
        assertEquals(-100f, t.tx, 0.001f)
        assertEquals(-50f, t.ty, 0.001f)
    }

    @Test fun limitKeepsContentOnScreen() {
        val w = 400f
        val h = 300f
        assertEquals(ViewTransform(), ViewTransform(0.5f, 10f, 10f).limited(w, h))
        val panned = ViewTransform(2f, 50f, -1000f).limited(w, h)
        assertEquals(0f, panned.tx, 0f)
        assertEquals(-300f, panned.ty, 0.001f)
        val tooFar = ViewTransform(40f, 0f, 0f).limited(w, h)
        assertEquals(ViewTransform.MAX_ZOOM, tooFar.scale, 0.001f)
        assertEquals(ViewTransform(), ViewTransform(Float.NaN, 0f, 0f).limited(w, h))
    }

    @Test fun doubleTapCyclesOneTwoFourOne() {
        val one = ViewTransform()
        val two = one.doubleTapped(10f, 10f)
        val four = two.doubleTapped(10f, 10f)
        assertEquals(2f, two.scale, 0f)
        assertEquals(4f, four.scale, 0f)
        assertEquals(ViewTransform(), four.doubleTapped(10f, 10f))
    }

    @Test fun savedViewIsSanitised() {
        assertEquals(StreamViewState(), StreamViewState(Double.NaN, 0.0, 0.0).sanitized())
        assertEquals(20.0, StreamViewState(99.0, 1.0, 1.0).sanitized().zoom, 0.0)
        assertTrue(StreamViewState(1.0, 0.5, 0.5).toTransform(400f, 300f).isIdentity)
    }

    @Test fun savedViewScalesWithTheTile() {
        val big = ViewTransform(2f, -200f, -150f)
        val saved = StreamViewState.of(big, 400f, 300f)
        assertEquals(-0.5, saved.panX, 1e-6)
        val small = saved.toTransform(200f, 150f)
        assertEquals(ViewTransform(2f, -100f, -75f), small)
    }

    @Test fun displayNamesUseSpaces() {
        assertEquals("mia room sub", displayName("mia_room_sub"))
    }

    @Test fun videoCoversTheTileWithNoBars() {
        // 16:9 video in a tall portrait tile: full height, cropped at the sides.
        assertEquals(1920 to 1080, coverSize(1000, 1080, 16f / 9f))
        // 16:9 video in a wide tile: full width, cropped top and bottom.
        assertEquals(2000 to 1125, coverSize(2000, 1000, 16f / 9f))
        // Same shape: exact fit.
        assertEquals(1600 to 900, coverSize(1600, 900, 16f / 9f))
        // Unknown size yet: fill the tile.
        assertEquals(800 to 600, coverSize(800, 600, 0f))
    }
}
