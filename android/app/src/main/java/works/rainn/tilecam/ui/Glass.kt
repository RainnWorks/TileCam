package works.rainn.tilecam.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import dev.chrisbanes.haze.HazeInput
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.blur.HazeBlurStyle
import dev.chrisbanes.haze.blur.HazeColorEffect
import dev.chrisbanes.haze.blur.hazeBlur

/** The video behind the controls; glass surfaces blur whatever this state captured. */
val LocalVideoHaze = compositionLocalOf<HazeState?> { null }

private val glassStyle = HazeBlurStyle {
    blurRadius(24.dp)
    noiseFactor(0.04f)
    colorEffects(listOf(HazeColorEffect.tint(Color.Black.copy(alpha = 0.28f))))
    // Where blur isn't available, a plain smoky fill.
    fallbackColorEffect(HazeColorEffect.tint(Color.Black.copy(alpha = 0.55f)))
}

private val rim = Brush.verticalGradient(
    listOf(Color.White.copy(alpha = 0.30f), Color.White.copy(alpha = 0.06f))
)

/**
 * Frosted glass for controls that sit over the camera image: the video behind is blurred
 * and darkened, with a light rim. Used only over video; panels elsewhere are Material.
 */
fun Modifier.glass(state: HazeState?, shape: Shape): Modifier {
    val base = this.clip(shape)
    val blurred = if (state != null) base.hazeBlur(HazeInput.Sources(state), glassStyle) else base
    return blurred.border(0.75.dp, rim, shape)
}

@Composable
fun GlassBox(
    shape: Shape,
    modifier: Modifier = Modifier,
    state: HazeState? = LocalVideoHaze.current,
    content: @Composable BoxScope.() -> Unit,
) {
    Box(modifier.glass(state, shape), contentAlignment = Alignment.Center, content = content)
}

/** A round glass button, the Android take on the Apple app's liquidGlassCircle. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun GlassIconButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color = Color.White,
    state: HazeState? = LocalVideoHaze.current,
) {
    GlassBox(CircleShape, modifier.size(44.dp), state) {
        IconButton(
            onClick = onClick,
            shapes = IconButtonDefaults.shapes(),
            colors = IconButtonDefaults.iconButtonColors(contentColor = tint),
        ) {
            Icon(icon, contentDescription)
        }
    }
}
