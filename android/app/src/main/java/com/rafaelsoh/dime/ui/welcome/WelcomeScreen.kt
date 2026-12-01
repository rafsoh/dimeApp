package com.rafaelsoh.dime.ui.welcome

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.BuildConfig
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.category.Categories
import com.rafaelsoh.dime.ui.category.CategoriesMode
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.delay

/** iOS `WelcomeSheetFeatureRow`. */
private class Feature(val icon: Int, val header: String, val subtitle: String)

private val Features = listOf(
    Feature(R.drawable.ic_sf_list_bullet_rectangle_fill, "welcome_header_1", "welcome_subtitle_1"),
    Feature(R.drawable.ic_sf_chart_bar_xaxis, "welcome_header_2", "welcome_subtitle_2"),
    Feature(R.drawable.ic_sf_archivebox_fill, "welcome_header_3", "welcome_subtitle_3"),
)

/**
 * iOS `WelcomeSheetView`, which covers the app on the first launch: the welcome page, then the categories to start
 * with. [onFinish] closes it. iOS's accounts step and import link come with accounts and the import screen.
 */
@Composable
fun WelcomeScreen(onFinish: () -> Unit) {
    var started by rememberSaveable { mutableStateOf(false) }
    Crossfade(started, label = "onboarding") { categories ->
        if (categories) Categories(CategoriesMode.Welcome, income = false, onClose = onFinish)
        else WelcomePage(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE.toString(), onStart = { started = true })
    }
}

/** The welcome page: the app, its version, and its three features, which slide in one after another. */
@Composable
fun WelcomePage(version: String, build: String, onStart: () -> Unit) {
    val colors = Dime.colors
    var shown by rememberSaveable { mutableIntStateOf(0) }
    LaunchedEffect(Unit) {
        while (shown < Features.size) {
            delay(160)
            shown++
        }
    }

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(44.dp),
        modifier = Modifier
            .fillMaxSize()
            .background(colors.primaryBackground)
            .padding(WindowInsets.systemBars.asPaddingValues())
            .padding(start = 28.dp, end = 28.dp, top = 30.dp, bottom = 16.dp),
    ) {
        Spacer(Modifier.weight(1f))

        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            val shape = RoundedCornerShape(21.dp)
            Image(
                painterResource(R.drawable.welcome_app_icon),
                contentDescription = null,
                modifier = Modifier
                    .size(92.dp)
                    .dropShadow(shape, Shadow(radius = 16.dp, color = Color.Black.copy(alpha = 0.25f), offset = DpOffset(0.dp, 8.dp)))
                    .clip(shape),
            )
            Text(t("dime_name"), style = appFont(34, FontWeight.Bold), color = colors.primaryText, modifier = Modifier.padding(top = 22.dp))
            Text(t("Version %@ (%@)", version, build), style = appFont(16, FontWeight.Medium), color = colors.subtitleText, modifier = Modifier.padding(top = 4.dp))
        }

        Column(
            verticalArrangement = Arrangement.spacedBy(26.dp),
            modifier = Modifier.fillMaxWidth().heightIn(min = 230.dp).padding(horizontal = 5.dp),
        ) {
            Features.forEachIndexed { index, feature ->
                AnimatedVisibility(index < shown, enter = fadeIn(tween(400)) + slideInHorizontally(tween(400)) { -it }) {
                    Row(horizontalArrangement = Arrangement.spacedBy(15.dp)) {
                        Box(contentAlignment = Alignment.Center, modifier = Modifier.size(48.dp).clearGlass(RoundedCornerShape(14.dp), colors.primaryBackground)) {
                            Icon(painterResource(feature.icon), null, tint = colors.primaryText)
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(t(feature.header), style = appFont(20, FontWeight.SemiBold), color = colors.primaryText)
                            Text(t(feature.subtitle), style = appFont(17), color = colors.subtitleText)
                        }
                    }
                }
            }
        }

        Spacer(Modifier.weight(1f))

        // iOS's white glass button, white in either appearance.
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .fillMaxWidth()
                .height(50.dp)
                .clearGlass(CircleShape, Color.White)
                .clip(CircleShape)
                .clickable(role = Role.Button, onClick = onStart),
        ) {
            Text(t("Get Started"), style = appFont(17, FontWeight.SemiBold), color = Color.Black)
        }
    }
}

/** What untinted iOS glass looks like over a plain page: its [fill], a soft shadow and a faint rim. */
@Composable
private fun Modifier.clearGlass(shape: Shape, fill: Color): Modifier {
    val colors = Dime.colors
    return dropShadow(shape, Shadow(radius = 12.dp, color = Color.Black.copy(alpha = if (colors.isDark) 0.4f else 0.08f), offset = DpOffset(0.dp, 4.dp)))
        .background(fill, shape)
        .border(1.dp, colors.primaryText.copy(alpha = 0.08f), shape)
}
