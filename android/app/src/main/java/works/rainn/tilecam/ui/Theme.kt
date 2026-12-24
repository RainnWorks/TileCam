package works.rainn.tilecam.ui

import android.os.Build
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

/** TileCam is dark only, like the Apple app. Material You colours where the phone has them. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun TileCamTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val base = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        dynamicDarkColorScheme(context)
    } else {
        darkColorScheme()
    }
    val scheme = base.copy(background = Color.Black, surface = Color(0xFF0E1015))
    MaterialExpressiveTheme(
        colorScheme = scheme,
        motionScheme = MotionScheme.expressive(),
        content = content,
    )
}

/** Status colours shared with the Apple app. */
object TileColors {
    val live = Color(0xFF34C759)
    val connecting = Color(0xFFFFCC00)
    val warning = Color(0xFFFF9500)
    val error = Color(0xFFFF3B30)
    val motion = Color(0xFF32D2F5)
}
