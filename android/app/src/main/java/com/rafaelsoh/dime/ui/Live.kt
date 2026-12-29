package com.rafaelsoh.dime.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flow

/**
 * When a page works its figures out again though its data hasn't changed: each minute, so entries join as their time
 * comes and "today" moves on, and when exchange rates arrive. It says when, never the time. Read the clock while working
 * the page out: against an earlier reading, an entry just added is still to come and gets left out.
 */
internal fun ExchangeRates.ticks(): Flow<Int> = combine(
    flow {
        var minute = 0
        while (true) {
            emit(minute++)
            delay(60_000)
        }
    },
    changes,
) { minute, changes -> minute + changes }

@Composable
internal fun rememberTick(rates: ExchangeRates): Int {
    val tick by remember(rates) { rates.ticks() }.collectAsStateWithLifecycle(initialValue = 0)
    return tick
}
