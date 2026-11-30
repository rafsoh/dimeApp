package com.rafaelsoh.dime

import android.app.Application
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.prefs.SettingsStore

/** Holds the app's singletons. Small enough for manual wiring; no DI framework. */
class DimeApplication : Application() {
    val database: DimeDatabase by lazy { DimeDatabase.build(this) }
    val settings: SettingsStore by lazy { SettingsStore(this) }
}
