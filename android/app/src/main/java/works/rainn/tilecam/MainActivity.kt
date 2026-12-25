package works.rainn.tilecam

import android.Manifest
import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Rational
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import works.rainn.tilecam.ui.TileCamScreen
import works.rainn.tilecam.ui.TileCamTheme

class MainActivity : ComponentActivity() {
    private val vm: AppViewModel by viewModels()
    private var inPip by mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        hideSystemBars()

        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                vm.resume()
            }

            override fun onResume(owner: LifecycleOwner) {
                BackgroundAudioService.stop(this@MainActivity)
            }

            override fun onPause(owner: LifecycleOwner) {
                // Started while TileCam is still on screen: Android refuses a foreground
                // service started from the background.
                if (vm.settings.backgroundAudioEnabled && vm.isStreaming) {
                    BackgroundAudioService.start(this@MainActivity)
                }
            }

            override fun onStop(owner: LifecycleOwner) {
                // Picture in Picture keeps playing. Closing its window stops the activity and
                // ends here with PiP off, which stops the streams, as on iPhone.
                if (isInPictureInPictureMode) return
                if (!(vm.settings.backgroundAudioEnabled && vm.isStreaming)) vm.suspendAll()
            }
        })

        setContent {
            TileCamTheme {
                val streaming = vm.isStreaming
                val keepAwake = vm.settings.keepScreenAwake
                LaunchedEffect(streaming, keepAwake) {
                    if (streaming && keepAwake) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                LaunchedEffect(streaming) { updatePipParams(streaming) }
                TileCamScreen(vm, inPictureInPicture = inPip, onBackgroundAudioChanged = ::askForNotifications)
            }
        }
    }

    /** Cameras fill the screen; a swipe from the edge brings the system bars back. */
    private fun hideSystemBars() {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.systemBars())
        window.attributes.layoutInDisplayCutoutMode =
            WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
    }

    private fun updatePipParams(streaming: Boolean) {
        val b = PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setAutoEnterEnabled(streaming).setSeamlessResizeEnabled(true)
        }
        setPictureInPictureParams(b.build())
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Before Android 12 there is no auto-enter: go to PiP by hand when leaving.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S && vm.isStreaming) {
            enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).build())
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPip = isInPictureInPictureMode
        // Closing the PiP window: Android stops the activity while it is still in PiP, then
        // leaves PiP. Stopped and out of PiP means the user closed it: stop the streams.
        if (!isInPictureInPictureMode && lifecycle.currentState == Lifecycle.State.CREATED) {
            stopStreamsUnlessBackgroundAudio()
        }
    }

    private fun stopStreamsUnlessBackgroundAudio() {
        if (vm.settings.backgroundAudioEnabled && vm.isStreaming) {
            BackgroundAudioService.start(this)
        } else {
            vm.suspendAll()
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars()
    }

    private fun askForNotifications(enabled: Boolean) {
        // The background-audio notification needs this on Android 13+; playback works without it.
        if (enabled && Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }
}
