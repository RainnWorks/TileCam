package works.rainn.tilecam

import android.app.Application
import works.rainn.tilecam.rtc.WebRtcEngine

class TileCamApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        WebRtcEngine.init(this)
    }
}
