package works.rainn.tilecam.rtc

import android.content.Context
import android.graphics.SurfaceTexture
import android.view.TextureView
import org.webrtc.EglBase
import org.webrtc.EglRenderer
import org.webrtc.GlRectDrawer
import org.webrtc.VideoFrame
import org.webrtc.VideoSink
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Draws a WebRTC video track into a TextureView. A TextureView (not a SurfaceView) so the
 * tile can zoom, pan, clip and blur it like any other view.
 */
class VideoTextureView(context: Context) : TextureView(context), TextureView.SurfaceTextureListener, VideoSink {
    private val renderer = EglRenderer("tile")
    @Volatile private var reportedFirstFrame = false
    private var lastWidth = 0
    private var lastHeight = 0

    /** Called on the main thread once a decoded frame has been drawn. */
    var onFirstFrame: (() -> Unit)? = null
    /** Called on the main thread when the video size (after rotation) changes. */
    var onVideoSize: ((Int, Int) -> Unit)? = null

    init {
        surfaceTextureListener = this
        isOpaque = false
        renderer.init(WebRtcEngine.eglBase.eglBaseContext, EglBase.CONFIG_PLAIN, GlRectDrawer())
    }

    /** A new track was attached: its first frame should be reported again. */
    fun resetFirstFrame() {
        reportedFirstFrame = false
    }

    override fun onFrame(frame: VideoFrame) {
        val w = frame.rotatedWidth
        val h = frame.rotatedHeight
        if (w != lastWidth || h != lastHeight) {
            lastWidth = w
            lastHeight = h
            post { onVideoSize?.invoke(w, h) }
        }
        renderer.onFrame(frame)
        if (!reportedFirstFrame && w > 0 && h > 0) {
            reportedFirstFrame = true
            post { onFirstFrame?.invoke() }
        }
    }

    override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
        renderer.createEglSurface(surface)
    }

    override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {}

    override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean {
        val done = CountDownLatch(1)
        renderer.releaseEglSurface { done.countDown() }
        done.await(1, TimeUnit.SECONDS)
        return true
    }

    override fun onSurfaceTextureUpdated(surface: SurfaceTexture) {}

    fun release() {
        onFirstFrame = null
        onVideoSize = null
        renderer.release()
    }
}
