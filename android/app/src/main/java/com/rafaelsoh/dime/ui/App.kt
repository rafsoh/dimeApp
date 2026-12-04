package com.rafaelsoh.dime.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.platform.LocalContext
import com.rafaelsoh.dime.DimeApplication

/** The app's singletons, for a screen's ViewModel factory: `viewModel { LogViewModel(dimeApp().dao) }`. */
@Composable
@ReadOnlyComposable
fun dimeApp(): DimeApplication = LocalContext.current.applicationContext as DimeApplication
