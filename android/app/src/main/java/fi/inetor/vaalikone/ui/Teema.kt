package fi.inetor.vaalikone.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

/** Kuvakkeen kupari ja munakoiso. Värit eivät viittaa mihinkään puolueeseen. */
private val vaalea = lightColorScheme(
    primary = Color(0xFF8A4B1B), onPrimary = Color.White,
    primaryContainer = Color(0xFFF6E0CF), onPrimaryContainer = Color(0xFF341800),
    secondary = Color(0xFF6B5344), onSecondary = Color.White,
    secondaryContainer = Color(0xFFF3DFCF), onSecondaryContainer = Color(0xFF2D1D32),
    background = Color(0xFFFCF9F7), onBackground = Color(0xFF221A24),
    surface = Color(0xFFFCF9F7), onSurface = Color(0xFF221A24),
    surfaceVariant = Color(0xFFEDE4E0), onSurfaceVariant = Color(0xFF5A4E57),
    surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFF8F3F1), surfaceContainer = Color(0xFFF4EEEB),
    surfaceContainerHigh = Color(0xFFEFE8E5), surfaceContainerHighest = Color(0xFFE9E1DE),
    outline = Color(0xFF857780), outlineVariant = Color(0xFFDDD2D3),
)
private val tumma = darkColorScheme(
    primary = Color(0xFFEBAE80), onPrimary = Color(0xFF3D1D05),
    primaryContainer = Color(0xFF6B3A14), onPrimaryContainer = Color(0xFFFFDCC4),
    secondary = Color(0xFFDDC0AE), onSecondary = Color(0xFF3E2D21),
    secondaryContainer = Color(0xFF5A3F31), onSecondaryContainer = Color(0xFFF9E2D3),
    background = Color(0xFF1A121D), onBackground = Color(0xFFEFE6EC),
    surface = Color(0xFF1A121D), onSurface = Color(0xFFEFE6EC),
    surfaceVariant = Color(0xFF4B4049), onSurfaceVariant = Color(0xFFCFC2CB),
    surfaceContainerLowest = Color(0xFF140D17), surfaceContainerLow = Color(0xFF221927), surfaceContainer = Color(0xFF271D2C),
    surfaceContainerHigh = Color(0xFF322737), surfaceContainerHighest = Color(0xFF3D3142),
    outline = Color(0xFF988B95), outlineVariant = Color(0xFF4B4049),
)

/** Jaa ja ei ovat tarkoituksella sininen ja oranssi: vihreä ja punainen näyttäisivät arvioilta. */
class Aanivarit(val jaa: Color, val ei: Color, val osuma: Color)

val LocalAanivarit = staticCompositionLocalOf { Aanivarit(Color.Unspecified, Color.Unspecified, Color.Unspecified) }

@Composable
fun Teema(sisalto: @Composable () -> Unit) {
    val onTumma = isSystemInDarkTheme()
    val varit = if (onTumma) Aanivarit(Color(0xFF3987E5), Color(0xFFD95926), Color(0x59FFD60A))
        else Aanivarit(Color(0xFF2A78D6), Color(0xFFEB6834), Color(0x59FFCC00))
    MaterialTheme(colorScheme = if (onTumma) tumma else vaalea) {
        CompositionLocalProvider(LocalAanivarit provides varit, content = sisalto)
    }
}
