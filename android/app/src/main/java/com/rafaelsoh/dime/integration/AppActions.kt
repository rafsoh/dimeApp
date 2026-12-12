package com.rafaelsoh.dime.integration

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.MainActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout

internal fun dimeIntent(context: Context, route: String, parameter: String? = null, value: String? = null): Intent {
    val uri = Uri.Builder().scheme("dimeapp").authority(route).apply {
        if (parameter != null && value != null) appendQueryParameter(parameter, value)
    }.build()
    return Intent(Intent.ACTION_VIEW, uri, context, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
}

internal fun launchDime(context: Context, route: String, parameter: String? = null, value: String? = null): PendingIntent =
    PendingIntent.getActivity(context, 0, dimeIntent(context, route, parameter, value), PendingIntent.FLAG_IMMUTABLE)

internal fun BroadcastReceiver.runInBackground(context: Context, block: suspend (DimeApplication) -> Unit) {
    val result = goAsync()
    CoroutineScope(Dispatchers.IO).launch {
        try {
            withTimeout(8_000) { block(context.applicationContext as DimeApplication) }
        } catch (error: Exception) {
            Log.w("Dime", "Could not complete background update", error)
        } finally {
            result.finish()
        }
    }
}
