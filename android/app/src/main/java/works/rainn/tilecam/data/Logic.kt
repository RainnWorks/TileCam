package works.rainn.tilecam.data

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** Pure rules shared by the screens, ported from the Apple app so both behave the same. */

/** "192.168.1.100:1984/" -> "http://192.168.1.100:1984". Empty in, empty out. */
fun normalizeServerUrl(input: String): String {
    var url = input.trim()
    if (url.isEmpty()) return ""
    if (!url.startsWith("http://") && !url.startsWith("https://")) url = "http://$url"
    while (url.endsWith("/")) url = url.dropLast(1)
    return url
}

/** True for a URL with a scheme and a host we can try. */
fun isUsableServerUrl(url: String): Boolean {
    if (url.isEmpty()) return false
    return try {
        val u = java.net.URI(url)
        (u.scheme == "http" || u.scheme == "https") && !u.host.isNullOrEmpty()
    } catch (_: Exception) {
        false
    }
}

/** go2rtc stream names use underscores; show them with spaces. */
fun displayName(streamName: String): String = streamName.replace('_', ' ')

data class TileLayout(val columns: Int, val rows: Int)

/** Same column rules as the Apple grid (TileGridView.tileLayout). */
fun tileLayout(count: Int, isLandscape: Boolean): TileLayout {
    val columns = when {
        count <= 1 -> 1
        count == 2 -> if (isLandscape) 2 else 1
        count <= 4 -> 2
        count <= 6 -> if (isLandscape) 3 else 2
        count <= 9 -> 3
        else -> if (isLandscape) 4 else 3
    }
    val rows = max(1, ceil(count.toDouble() / columns).toInt())
    return TileLayout(columns, rows)
}

/**
 * The size that fills a [boxW] x [boxH] tile edge to edge with video of [aspect] (width / height),
 * keeping its shape: the overflow on one side is cropped. Unknown aspect fills the box.
 */
fun coverSize(boxW: Int, boxH: Int, aspect: Float): Pair<Int, Int> {
    if (aspect <= 0f || boxW <= 0 || boxH <= 0) return boxW to boxH
    return if (boxW.toFloat() / boxH > aspect) {
        boxW to kotlin.math.ceil(boxW / aspect).toInt()
    } else {
        kotlin.math.ceil(boxH * aspect).toInt() to boxH
    }
}

/** Exponential backoff: 1s, 2s, 4s, ... capped. [attempt] starts at 1. */
fun backoffSeconds(attempt: Int, base: Double = 1.0, cap: Double = 30.0): Double =
    min(base * 2.0.pow(attempt - 1), cap)

/**
 * A tile's zoom and pan: content is scaled by [scale] from the top-left corner, then moved
 * by ([tx], [ty]) pixels. The same model as the Apple app's CGAffineTransform.
 */
data class ViewTransform(val scale: Float = 1f, val tx: Float = 0f, val ty: Float = 0f) {
    val isIdentity: Boolean get() = scale <= 1.0001f && tx == 0f && ty == 0f

    /** Zoom by [factor] around [px],[py] (pixels in the tile), then move by [dx],[dy]. */
    fun zoomAndPan(factor: Float, px: Float, py: Float, dx: Float, dy: Float): ViewTransform {
        val s = scale * factor
        return ViewTransform(
            scale = s,
            tx = px - (px - tx) * factor + dx,
            ty = py - (py - ty) * factor + dy,
        )
    }

    /** Keep the content on screen: zoom in 1..[MAX_ZOOM], no gaps at the edges. */
    fun limited(width: Float, height: Float): ViewTransform {
        if (scale < 1f || !scale.isFinite() || !tx.isFinite() || !ty.isFinite()) return ViewTransform()
        var t = this
        if (t.scale > MAX_ZOOM) {
            t = t.zoomAndPan(MAX_ZOOM / t.scale, width / 2f, height / 2f, 0f, 0f)
        }
        val maxX = width * (t.scale - 1f)
        val maxY = height * (t.scale - 1f)
        return t.copy(tx = t.tx.coerceIn(-maxX, 0f), ty = t.ty.coerceIn(-maxY, 0f))
    }

    /** Double tap: 1x -> 2x -> 4x -> back to 1x, zooming on the tapped point. */
    fun doubleTapped(px: Float, py: Float): ViewTransform = when {
        scale < 1.5f -> ViewTransform().zoomAndPan(2f, px, py, 0f, 0f)
        scale < 3f -> ViewTransform().zoomAndPan(4f, px, py, 0f, 0f)
        else -> ViewTransform()
    }

    companion object {
        const val MAX_ZOOM = 20f
    }
}

/**
 * Saved per-camera view. Pan is kept as a fraction of the tile's size, so a view saved in
 * a big tile still frames the same spot in a smaller one (Picture in Picture, rotation).
 */
data class StreamViewState(val zoom: Double = 1.0, val panX: Double = 0.0, val panY: Double = 0.0) {
    fun sanitized(): StreamViewState {
        if (!zoom.isFinite() || !panX.isFinite() || !panY.isFinite()) return StreamViewState()
        return copy(zoom = zoom.coerceIn(1.0, ViewTransform.MAX_ZOOM.toDouble()))
    }

    /** The transform in pixels for a tile of [width] x [height]. */
    fun toTransform(width: Float, height: Float): ViewTransform =
        if (zoom <= 1.0) ViewTransform()
        else ViewTransform(zoom.toFloat(), (panX * width).toFloat(), (panY * height).toFloat())

    companion object {
        fun of(t: ViewTransform, width: Float, height: Float) = StreamViewState(
            t.scale.toDouble(),
            if (width > 0) (t.tx / width).toDouble() else 0.0,
            if (height > 0) (t.ty / height).toDouble() else 0.0,
        )
    }
}
