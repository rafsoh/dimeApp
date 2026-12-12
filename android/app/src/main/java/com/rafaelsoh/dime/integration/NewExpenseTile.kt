package com.rafaelsoh.dime.integration

import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class NewExpenseTile : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply { state = Tile.STATE_INACTIVE; updateTile() }
    }

    @Suppress("DEPRECATION")
    override fun onClick() {
        super.onClick()
        unlockAndRun {
            if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(launchDime(this, "newExpense"))
            else startActivityAndCollapse(dimeIntent(this, "newExpense"))
        }
    }
}
