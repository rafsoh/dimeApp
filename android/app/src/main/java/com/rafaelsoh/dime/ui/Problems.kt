package com.rafaelsoh.dime.ui

import android.util.Log
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.CapsuleButton
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.theme.Dime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

data class Problem(val title: String, val message: String)

/** Something the person has to know wherever they are in the app, such as a change that couldn't be saved. */
object Problems {
    val current = MutableStateFlow<Problem?>(null)

    fun report(title: String, message: String) {
        current.value = Problem(title, message)
    }

    fun reportSave(error: Exception) {
        Log.e("Dime", "Couldn't save", error)
        report("Couldn't save your change", "Nothing else was lost. Your phone may be out of space: free some up, then try again.")
    }
}

/** Writes to the database, telling the person if it fails, where a plain `launch` would crash. */
fun CoroutineScope.saving(block: suspend () -> Unit): Job = launch {
    try {
        block()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: Exception) {
        Problems.reportSave(error)
    }
}

@Composable
fun ProblemSheet() {
    val problem by Problems.current.collectAsStateWithLifecycle()
    problem?.let {
        ConfirmationSheet(it.title, it.message, { Problems.current.value = null }) { dismiss ->
            CapsuleButton(t("OK"), Dime.colors.lightIcon, Dime.colors.darkBackground, dismiss)
        }
    }
}
