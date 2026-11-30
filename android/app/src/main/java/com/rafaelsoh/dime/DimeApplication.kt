package com.rafaelsoh.dime

import android.app.Application
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.prefs.SettingsStore

/** Holds the app's singletons. Small enough for manual wiring; no DI framework. */
class DimeApplication : Application() {
    private val database by lazy { DimeDatabase.build(this) }
    val dao: DimeDao get() = database.dao()
    val settings by lazy { SettingsStore(this) }
}
